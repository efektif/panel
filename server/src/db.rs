use rusqlite::{params, Connection, OptionalExtension, Transaction, TransactionBehavior};
use serde::{de::DeserializeOwned, Serialize};
use std::path::Path;
use std::sync::Mutex;

use crate::model::{PullResponse, PushResponse, Record, SeqEntry, SeqRecord};
use crate::security::ApiError;

pub struct Db {
    conn: Mutex<Connection>,
}

impl Db {
    pub fn open(path: &str) -> Result<Db, String> {
        if let Some(parent) = Path::new(path)
            .parent()
            .filter(|p| !p.as_os_str().is_empty())
        {
            std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let conn = Connection::open(path).map_err(|e| e.to_string())?;
        conn.busy_timeout(std::time::Duration::from_secs(5))
            .map_err(|e| e.to_string())?;
        let db = Db {
            conn: Mutex::new(conn),
        };
        db.migrate()?;
        Ok(db)
    }

    fn migrate(&self) -> Result<(), String> {
        let c = self.conn.lock().unwrap();
        c.execute_batch(
            r#"
            PRAGMA journal_mode = WAL;
            PRAGMA secure_delete = ON;
            BEGIN IMMEDIATE;
            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            INSERT OR IGNORE INTO meta(key, value) VALUES ('seq', '0');
            CREATE TABLE IF NOT EXISTS records (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                updated_at INTEGER NOT NULL,
                deleted INTEGER NOT NULL,
                device_id TEXT NOT NULL,
                data TEXT NOT NULL,
                seq INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS records_seq ON records(seq);
            CREATE INDEX IF NOT EXISTS records_kind_live ON records(kind, deleted);
            UPDATE records SET data = '{}' WHERE kind = 'clip' AND deleted = 1 AND data <> '{}';
            CREATE TABLE IF NOT EXISTS notices (
                id TEXT PRIMARY KEY,
                level TEXT NOT NULL,
                title TEXT NOT NULL,
                body TEXT NOT NULL,
                rule TEXT,
                created_at INTEGER NOT NULL,
                seq INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS snoozes (
                rule TEXT PRIMARY KEY,
                until_ms INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS workspace_state (
                key TEXT PRIMARY KEY,
                data TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS phone_drop_tokens (
                digest BLOB PRIMARY KEY,
                expires_at INTEGER NOT NULL,
                remaining INTEGER NOT NULL CHECK (remaining > 0)
            );
            CREATE TABLE IF NOT EXISTS shelf_files (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                mime_type TEXT NOT NULL,
                size INTEGER NOT NULL,
                uploaded_at INTEGER NOT NULL,
                expires_at INTEGER NOT NULL,
                contents BLOB NOT NULL CHECK (size = length(contents))
            );
            CREATE INDEX IF NOT EXISTS shelf_files_expiry ON shelf_files(expires_at);
            COMMIT;
            "#,
        )
        .map_err(|e| e.to_string())
    }

    pub(crate) fn transaction<T>(
        &self,
        operation: impl FnOnce(&Transaction<'_>) -> Result<T, ApiError>,
    ) -> Result<T, ApiError> {
        let mut conn = self.conn.lock().unwrap();
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        let result = operation(&tx)?;
        tx.commit()?;
        Ok(result)
    }

    pub(crate) fn read<T>(
        &self,
        operation: impl FnOnce(&Connection) -> Result<T, ApiError>,
    ) -> Result<T, ApiError> {
        operation(&self.conn.lock().unwrap())
    }

    pub(crate) fn state<T: DeserializeOwned>(
        conn: &Connection,
        key: &str,
    ) -> Result<Option<T>, ApiError> {
        let data: Option<String> = conn
            .query_row(
                "SELECT data FROM workspace_state WHERE key = ?1",
                [key],
                |row| row.get(0),
            )
            .optional()?;
        Ok(data.map(|data| serde_json::from_str(&data)).transpose()?)
    }

    pub(crate) fn save_state(
        conn: &Connection,
        key: &str,
        value: &impl Serialize,
    ) -> Result<(), ApiError> {
        conn.execute(
            "INSERT INTO workspace_state(key, data) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET data = excluded.data",
            params![key, serde_json::to_string(value)?],
        )?;
        Ok(())
    }

    pub(crate) fn checkpoint(&self) -> Result<(), ApiError> {
        self.read(|conn| {
            conn.execute_batch("PRAGMA wal_checkpoint(TRUNCATE)")?;
            Ok(())
        })
    }

    pub fn next_seq(c: &Connection) -> Result<i64, String> {
        let cur: i64 = c
            .query_row(
                "SELECT CAST(value AS INTEGER) FROM meta WHERE key='seq'",
                [],
                |r| r.get(0),
            )
            .map_err(|e| e.to_string())?;
        let next = cur + 1;
        c.execute(
            "UPDATE meta SET value=?1 WHERE key='seq'",
            params![next.to_string()],
        )
        .map_err(|e| e.to_string())?;
        Ok(next)
    }

    fn record_at(row: &rusqlite::Row<'_>, offset: usize) -> rusqlite::Result<Record> {
        let raw: String = row.get(offset + 5)?;
        let data = serde_json::from_str(&raw).map_err(|error| {
            rusqlite::Error::FromSqlConversionFailure(
                offset + 5,
                rusqlite::types::Type::Text,
                Box::new(error),
            )
        })?;
        Ok(Record {
            id: row.get(offset)?,
            kind: row.get(offset + 1)?,
            updated_at: row.get(offset + 2)?,
            deleted: row.get::<_, i64>(offset + 3)? != 0,
            device_id: row.get(offset + 4)?,
            data,
        })
    }

    fn write_record(tx: &Transaction<'_>, record: Record) -> Result<SeqRecord, ApiError> {
        let seq = Self::next_seq(tx).map_err(ApiError::internal)?;
        tx.execute(
            "INSERT INTO records(id, kind, updated_at, deleted, device_id, data, seq)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
             ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, updated_at=excluded.updated_at,
               deleted=excluded.deleted, device_id=excluded.device_id, data=excluded.data, seq=excluded.seq",
            params![record.id, record.kind, record.updated_at, record.deleted, record.device_id,
                serde_json::to_string(&record.data)?, seq],
        )?;
        Ok(SeqRecord { record, seq })
    }

    pub(crate) fn capture(&self, record: Record) -> Result<(SeqRecord, bool), ApiError> {
        self.transaction(|tx| {
            let existing = tx.query_row(
                "SELECT id, kind, updated_at, deleted, device_id, data, seq FROM records WHERE id = ?1",
                [&record.id],
                |row| Ok(SeqRecord { record: Self::record_at(row, 0)?, seq: row.get(6)? }),
            ).optional()?;
            if let Some(existing) = existing {
                if existing.record.kind != record.kind {
                    return Err(ApiError(axum::http::StatusCode::CONFLICT, "capture_kind_conflict"));
                }
                return Ok((existing, false));
            }
            Ok((Self::write_record(tx, record)?, true))
        })
    }

    /// The write, cursor allocation and clipboard retention use one transaction.
    pub fn push(
        &self,
        records: Vec<Record>,
        now: i64,
        clip_limit: usize,
    ) -> Result<(PushResponse, Vec<SeqRecord>), ApiError> {
        self.transaction(|tx| {
            let mut response = PushResponse::default();
            let mut accepted = Vec::new();
            for mut record in records {
                let private = record.kind == "clip" && crate::clipboard::private(&record.data);
                if record.kind == "clip" {
                    crate::clipboard::sanitize(&mut record, now);
                }
                let existing = tx.query_row(
                    "SELECT id, kind, updated_at, deleted, device_id, data FROM records WHERE id=?1",
                    [&record.id], |row| Self::record_at(row, 0),
                ).optional()?;
                if let Some(old) = existing {
                    let forbidden = record.kind != old.kind || (old.kind == "clip" && old.deleted);
                    if forbidden || !private && !record.wins_over(&old) {
                        response.rejected.push(record.id);
                        continue;
                    }
                    if private && !record.wins_over(&old) {
                        record.updated_at = now.max(old.updated_at.saturating_add(1));
                        record.device_id = "panel-server".into();
                    }
                }
                let changed = Self::write_record(tx, record)?;
                response.seqs.push(SeqEntry { id: changed.record.id.clone(), seq: changed.seq });
                accepted.push(changed);
            }
            accepted.extend(Self::prune(tx, now, clip_limit, None)?);
            Ok((response, accepted))
        })
    }

    fn prune(
        tx: &Transaction<'_>,
        now: i64,
        limit: usize,
        clear: Option<bool>,
    ) -> Result<Vec<SeqRecord>, ApiError> {
        let mut query = tx.prepare(
            "WITH live AS (
                SELECT id, updated_at,
                    json_type(data, '$.pinned') IS 'true' AS pinned,
                    (coalesce(json_type(data, '$.expiresAt') = 'integer'
                        AND json_extract(data, '$.expiresAt') <= ?1, 0)
                    OR json_type(data, '$.sensitive') IS 'true'
                    OR json_type(data, '$.redacted') IS 'true') AS expired_or_private
                FROM records WHERE kind = 'clip' AND deleted = 0
             ), ranked AS (
                SELECT *, row_number() OVER (ORDER BY expired_or_private, pinned DESC, updated_at DESC, id) AS rank
                FROM live
             )
             SELECT id, updated_at FROM ranked
             WHERE expired_or_private OR rank > ?2 OR (?3 AND (?4 OR NOT pinned))
             ORDER BY rank DESC"
        )?;
        let entries = query
            .query_map(
                params![now, limit, clear.is_some(), clear.unwrap_or(false)],
                |row| Ok((row.get::<_, String>(0)?, row.get::<_, i64>(1)?)),
            )?
            .collect::<Result<Vec<_>, _>>()?;
        entries
            .into_iter()
            .map(|(id, updated_at)| {
                Self::write_record(
                    tx,
                    Record {
                        id,
                        kind: "clip".into(),
                        updated_at: now.max(updated_at.saturating_add(1)),
                        deleted: true,
                        device_id: "panel-server".into(),
                        data: serde_json::json!({}),
                    },
                )
            })
            .collect()
    }

    pub(crate) fn prune_clips(
        &self,
        now: i64,
        limit: usize,
        clear: Option<bool>,
    ) -> Result<Vec<SeqRecord>, ApiError> {
        self.transaction(|tx| Self::prune(tx, now, limit, clear))
    }

    pub(crate) fn live_clip_event(&self, change: &SeqRecord, now: i64) -> Result<bool, ApiError> {
        self.read(|conn| {
            let live = conn.query_row(
                "SELECT 1 FROM records WHERE id = ?1 AND seq = ?2 AND deleted = 0
                 AND (json_type(data, '$.expiresAt') IS NOT 'integer' OR json_extract(data, '$.expiresAt') > ?3)",
                params![change.record.id, change.seq, now], |_| Ok(()),
            ).optional()?;
            Ok(live.is_some())
        })
    }

    pub fn cursor(&self) -> Result<i64, String> {
        let c = self.conn.lock().unwrap();
        c.query_row(
            "SELECT CAST(value AS INTEGER) FROM meta WHERE key='seq'",
            [],
            |r| r.get(0),
        )
        .map_err(|e| e.to_string())
    }

    pub fn pull(&self, since: i64) -> Result<PullResponse, String> {
        let c = self.conn.lock().unwrap();
        let mut stmt = c
            .prepare("SELECT seq, id, kind, updated_at, deleted, device_id, data FROM records WHERE seq > ?1 ORDER BY seq ASC")
            .map_err(|e| e.to_string())?;
        let rows = stmt
            .query_map(params![since], |r| {
                Ok(SeqRecord {
                    seq: r.get(0)?,
                    record: Self::record_at(r, 1)?,
                })
            })
            .map_err(|e| e.to_string())?;
        let mut records = Vec::new();
        let mut cursor = since;
        for row in rows {
            let sr = row.map_err(|e| e.to_string())?;
            cursor = cursor.max(sr.seq);
            records.push(sr.record);
        }
        Ok(PullResponse { cursor, records })
    }

    /// Live (non-deleted) records of one kind, ordered by id.
    pub fn records_of_kind(&self, kind: &str) -> Result<Vec<Record>, String> {
        let c = self.conn.lock().unwrap();
        let mut stmt = c
            .prepare("SELECT id, kind, updated_at, deleted, device_id, data FROM records WHERE kind=?1 AND deleted=0 ORDER BY id ASC")
            .map_err(|e| e.to_string())?;
        let rows = stmt
            .query_map(params![kind], |row| Self::record_at(row, 0))
            .map_err(|e| e.to_string())?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| e.to_string())
    }
}

impl Db {
    pub fn insert_notice(
        &self,
        n: &crate::notices::Notice,
    ) -> Result<crate::notices::Notice, String> {
        let mut c = self.conn.lock().unwrap();
        let tx = c.transaction().map_err(|e| e.to_string())?;
        let seq = Self::next_seq(&tx)?;
        let mut saved = n.clone();
        saved.id = format!("n-{seq}-{}", n.created_at);
        tx.execute(
            "INSERT INTO notices(id, level, title, body, rule, created_at, seq) VALUES (?1,?2,?3,?4,?5,?6,?7)",
            params![saved.id, saved.level, saved.title, saved.body, saved.rule, saved.created_at, seq],
        )
        .map_err(|e| e.to_string())?;
        tx.commit().map_err(|e| e.to_string())?;
        Ok(saved)
    }

    pub fn recent_notices(&self, limit: usize) -> Result<Vec<crate::notices::Notice>, String> {
        let c = self.conn.lock().unwrap();
        let mut stmt = c
            .prepare("SELECT id, level, title, body, rule, created_at FROM notices ORDER BY seq DESC LIMIT ?1")
            .map_err(|e| e.to_string())?;
        let rows = stmt
            .query_map(params![limit as i64], |r| {
                Ok(crate::notices::Notice {
                    id: r.get(0)?,
                    level: r.get(1)?,
                    title: r.get(2)?,
                    body: r.get(3)?,
                    rule: r.get(4)?,
                    created_at: r.get(5)?,
                })
            })
            .map_err(|e| e.to_string())?;
        rows.collect::<Result<Vec<_>, _>>()
            .map_err(|e| e.to_string())
    }
}
