// Core sync types shared with protocol/schema.json.

use serde::{Deserialize, Serialize};
use serde_json::Value;

pub const RECORD_KINDS: &[&str] = &[
    "task",
    "note",
    "clip",
    "focus_session",
    "usage_day",
    "ai_usage",
    "setting",
    "shelf_item",
    "device",
    "notice_ack",
];

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Record {
    pub id: String,
    pub kind: String,
    #[serde(rename = "updatedAt")]
    pub updated_at: i64,
    pub deleted: bool,
    #[serde(rename = "deviceId")]
    pub device_id: String,
    pub data: Value,
}

impl Record {
    pub fn validate(&self) -> Result<(), &'static str> {
        if self.id.is_empty() || self.id.len() > 128 {
            return Err("invalid_record_id");
        }
        if self.device_id.is_empty() || self.device_id.len() > 128 {
            return Err("invalid_device_id");
        }
        if !RECORD_KINDS.contains(&self.kind.as_str()) {
            return Err("unknown_record_kind");
        }
        if self.updated_at < 0 {
            return Err("invalid_updated_at");
        }
        if !self.data.is_object() {
            return Err("invalid_record_data");
        }
        if self.kind == "clip" {
            return crate::clipboard::validate(self);
        }
        if self.deleted {
            return Ok(());
        }
        let data = &self.data;
        if ["task", "note"].contains(&self.kind.as_str())
            && (data.get("title").is_some_and(|v| !v.is_string())
                || data.get("pinned").is_some_and(|v| !v.is_boolean()))
        {
            return Err("invalid_title_or_pin");
        }
        match self.kind.as_str() {
            "task"
                if data.get("done").is_some_and(|v| !v.is_boolean())
                    || data.get("due").is_some_and(|v| {
                        !v.is_null() && !v.as_i64().is_some_and(|time| time >= 0)
                    })
                    || data.get("priority").is_some_and(|v| {
                        !matches!(v.as_str(), Some("low" | "normal" | "high"))
                    }) =>
            {
                Err("invalid_task")
            }
            "note" if data.get("body").is_some_and(|v| !v.is_string()) => Err("invalid_note"),
            _ => Ok(()),
        }
    }

    /// Last-write-wins: higher updatedAt wins; ties broken by deviceId.
    pub fn wins_over(&self, existing: &Record) -> bool {
        (self.updated_at, &self.device_id) > (existing.updated_at, &existing.device_id)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PushRequest {
    #[serde(rename = "deviceId")]
    pub device_id: String,
    pub records: Vec<Record>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct PushResponse {
    #[serde(rename = "seqs")]
    pub seqs: Vec<SeqEntry>,
    pub rejected: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SeqEntry {
    pub id: String,
    pub seq: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PullResponse {
    pub cursor: i64,
    pub records: Vec<Record>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SeqRecord {
    pub seq: i64,
    #[serde(flatten)]
    pub record: Record,
}
