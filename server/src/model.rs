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
    pub fn validate(&self) -> Result<(), String> {
        if self.id.is_empty() || self.id.len() > 128 {
            return Err("id must be 1..=128 chars".into());
        }
        if self.device_id.is_empty() || self.device_id.len() > 128 {
            return Err("deviceId must be 1..=128 chars".into());
        }
        if !RECORD_KINDS.contains(&self.kind.as_str()) {
            return Err(format!("unknown kind: {}", self.kind));
        }
        if self.updated_at < 0 {
            return Err("updatedAt must be >= 0".into());
        }
        if !self.data.is_object() {
            return Err("data must be an object".into());
        }
        Ok(())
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
