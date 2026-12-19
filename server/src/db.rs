use rusqlite::{params, Connection, OptionalExtension};
use std::path::Path;
use std::sync::Mutex;

use crate::model::{PullResponse, PushResponse, Record, SeqEntry, SeqRecord};

pub struct Db {
    conn: Mutex<Connection>,
}

impl Db {
    pub fn open(path: &str) -> Result<Db, String> {
        if path != ":memory:" {
            if let Some(parent) = Path::new(path).parent() {
                std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
        }
        let conn = Connection::open(path).map_err(|e| e.to_string())?;
        let db = Db { conn: Mutex::new(conn) };
        db.migrate()?;
        Ok(db)
    }

    fn migrate(&self) -> Result<(), String> {
        let c = self.conn.lock().unwrap();
        c.execute_batch(
            r#"
            PRAGMA journal_mode = WAL;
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
            CREATE TABLE IF NOT EXISTS notices (
                id TEXT PRIMARY KEY,
                level TEXT NOT NULL,
                title TEXT NOT NULL,
                body TEXT NOT NULL,
                rule TEXT,
                created_at INTEGER NOT NULL,
                seq INTEGER NOT NULL
            );
            "#,
        )
        .map_err(|e| e.to_string())
    }

    pub fn next_seq(c: &Connection) -> Result<i64, String> {
        let cur: i64 = c
            .query_row("SELECT CAST(value AS INTEGER) FROM meta WHERE key='seq'", [], |r| r.get(0))
            .map_err(|e| e.to_string())?;
        let next = cur + 1;
        c.execute("UPDATE meta SET value=?1 WHERE key='seq'", params![next.to_string()])
            .map_err(|e| e.to_string())?;
        Ok(next)
    }

    /// Merge records with LWW. Returns accepted seqs, rejected ids and accepted seq-records.
    pub fn push(&self, records: Vec<Record>) -> Result<(PushResponse, Vec<SeqRecord>), String> {
        let mut c = self.conn.lock().unwrap();
        let tx = c.transaction().map_err(|e| e.to_string())?;
        let mut resp = PushResponse::default();
        let mut accepted = Vec::new();
        for rec in records {
            let existing = tx
                .query_row(
                    "SELECT id, kind, updated_at, deleted, device_id, data FROM records WHERE id=?1",
                    params![rec.id],
                    |r| {
                        Ok(Record {
                            id: r.get(0)?,
                            kind: r.get(1)?,
                            updated_at: r.get(2)?,
                            deleted: r.get::<_, i64>(3)? != 0,
                            device_id: r.get(4)?,
                            data: serde_json::from_str(&r.get::<_, String>(5)?).unwrap_or(serde_json::json!({})),
                        })
                    },
                )
                .optional()
                .map_err(|e| e.to_string())?;
            if let Some(old) = &existing {
                if !rec.wins_over(old) {
                    resp.rejected.push(rec.id);
                    continue;
                }
            }
            let seq = Self::next_seq(&tx)?;
            tx.execute(
                "INSERT INTO records(id, kind, updated_at, deleted, device_id, data, seq)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                 ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, updated_at=excluded.updated_at,
                   deleted=excluded.deleted, device_id=excluded.device_id, data=excluded.data, seq=excluded.seq",
                params![
                    rec.id,
                    rec.kind,
                    rec.updated_at,
                    rec.deleted as i64,
                    rec.device_id,
                    serde_json::to_string(&rec.data).unwrap_or_else(|_| "{}".into()),
                    seq
                ],
            )
            .map_err(|e| e.to_string())?;
            resp.seqs.push(SeqEntry { id: rec.id.clone(), seq });
            accepted.push(SeqRecord { seq, record: rec });
        }
        tx.commit().map_err(|e| e.to_string())?;
        Ok((resp, accepted))
    }

    pub fn cursor(&self) -> Result<i64, String> {
        let c = self.conn.lock().unwrap();
        c.query_row("SELECT CAST(value AS INTEGER) FROM meta WHERE key='seq'", [], |r| r.get(0))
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
                    record: Record {
                        id: r.get(1)?,
                        kind: r.get(2)?,
                        updated_at: r.get(3)?,
                        deleted: r.get::<_, i64>(4)? != 0,
                        device_id: r.get(5)?,
                        data: serde_json::from_str(&r.get::<_, String>(6)?).unwrap_or(serde_json::json!({})),
                    },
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
            .query_map(params![kind], |r| {
                Ok(Record {
                    id: r.get(0)?,
                    kind: r.get(1)?,
                    updated_at: r.get(2)?,
                    deleted: r.get::<_, i64>(3)? != 0,
                    device_id: r.get(4)?,
                    data: serde_json::from_str(&r.get::<_, String>(5)?).unwrap_or(serde_json::json!({})),
                })
            })
            .map_err(|e| e.to_string())?;
        rows.collect::<Result<Vec<_>, _>>().map_err(|e| e.to_string())
    }
}

impl Db {
    pub fn insert_notice(&self, n: &crate::notices::Notice) -> Result<crate::notices::Notice, String> {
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
        rows.collect::<Result<Vec<_>, _>>().map_err(|e| e.to_string())
    }
}
