use serde::Deserialize;
use std::path::Path;

#[derive(Debug, Clone, Deserialize)]
pub struct Config {
    #[serde(default = "default_bind")]
    pub bind: String,
    #[serde(default = "default_db")]
    pub db_path: String,
    /// sha256 hex of the bearer token(s). Any one matches.
    #[serde(default)]
    pub token_hash: String,
    #[serde(default)]
    pub token_hashes: Vec<String>,
    #[serde(default)]
    pub alerts: AlertConfig,
    #[serde(default)]
    pub monitor: MonitorConfig,
    #[serde(default)]
    pub releases_dir: Option<String>,
    #[serde(default)]
    pub nginx_access_log: Option<String>,
    #[serde(default)]
    pub auth_log: Option<String>,
    /// Advertised HTTP(S) origin reachable from phones. Enables Phone Drop.
    #[serde(default)]
    pub phone_drop_origin: Option<String>,
    #[serde(default)]
    pub focus_timezone: chrono_tz::Tz,
}

fn default_bind() -> String {
    "127.0.0.1:8787".into()
}
fn default_db() -> String {
    "/var/lib/panel/panel.db".into()
}

#[derive(Debug, Clone, Deserialize)]
pub struct AlertConfig {
    #[serde(default = "d_conn")]
    pub new_conn_burst: f64,
    #[serde(default = "d_req")]
    pub req_spike: f64,
    #[serde(default = "d_ssh")]
    pub ssh_fail_burst: u32,
    #[serde(default = "d_cpu")]
    pub cpu_percent: f64,
    #[serde(default = "d_disk")]
    pub disk_percent: f64,
    #[serde(default = "d_ai")]
    pub ai_percent_used: f64,
    #[serde(default = "d_active")]
    pub active_hours_target: f64,
    #[serde(default = "d_debounce")]
    pub debounce_secs: u64,
    #[serde(default = "d_keep")]
    pub keep_notices: usize,
}

impl Default for AlertConfig {
    fn default() -> Self {
        toml::from_str("").unwrap_or(AlertConfig {
            new_conn_burst: d_conn(),
            req_spike: d_req(),
            ssh_fail_burst: d_ssh(),
            cpu_percent: d_cpu(),
            disk_percent: d_disk(),
            ai_percent_used: d_ai(),
            active_hours_target: d_active(),
            debounce_secs: d_debounce(),
            keep_notices: d_keep(),
        })
    }
}

fn d_conn() -> f64 {
    200.0
}
fn d_req() -> f64 {
    500.0
}
fn d_ssh() -> u32 {
    20
}
fn d_cpu() -> f64 {
    90.0
}
fn d_disk() -> f64 {
    90.0
}
fn d_ai() -> f64 {
    85.0
}
fn d_active() -> f64 {
    10.0
}
fn d_debounce() -> u64 {
    300
}
fn d_keep() -> usize {
    50
}

impl Config {
    pub fn load(path: &Path) -> Result<Config, String> {
        let text = std::fs::read_to_string(path).map_err(|e| format!("read config: {e}"))?;
        toml::from_str(&text).map_err(|e| format!("parse config: {e}"))
    }

    pub fn hashes(&self) -> Vec<String> {
        let mut v = self.token_hashes.clone();
        if !self.token_hash.is_empty() {
            v.push(self.token_hash.clone());
        }
        v
    }
}

pub fn sha256_hex(input: &str) -> String {
    use sha2::{Digest, Sha256};
    let mut h = Sha256::new();
    h.update(input.as_bytes());
    hex::encode(h.finalize())
}

pub fn hash_token(token: &str) -> String {
    sha256_hex(token)
}

#[derive(Debug, Clone, Default, Deserialize)]
pub struct MonitorConfig {
    #[serde(default, deserialize_with = "deserialize_units")]
    pub systemd_units: Vec<String>,
}

pub(crate) fn valid_unit_name(name: &str) -> bool {
    (1..=128).contains(&name.len())
        && name != "."
        && !name.contains("..")
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"@._:-".contains(&b))
}

fn deserialize_units<'de, D: serde::Deserializer<'de>>(
    deserializer: D,
) -> Result<Vec<String>, D::Error> {
    let units = Vec::<String>::deserialize(deserializer)?;
    if units.len() > 20 || units.iter().any(|unit| !valid_unit_name(unit)) {
        return Err(serde::de::Error::custom(
            "monitor.systemd_units must contain at most 20 valid unit names",
        ));
    }
    let mut seen = std::collections::HashSet::new();
    if units.iter().any(|unit| !seen.insert(unit)) {
        return Err(serde::de::Error::custom(
            "monitor.systemd_units must contain unique unit names",
        ));
    }
    Ok(units)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn systemd_units_are_opt_in_and_strictly_validated() {
        let defaults: Config = toml::from_str("").unwrap();
        assert!(defaults.monitor.systemd_units.is_empty());
        for unit in ["caddy.service", "worker@a-b_c:1.service"] {
            assert!(valid_unit_name(unit), "{unit}");
        }
        for unit in [
            "",
            ".",
            "..",
            "a..b",
            "a;b",
            "a|b",
            "a b",
            "a\nb",
            "a/b",
            "a*b",
            "é.service",
            &"a".repeat(129),
        ] {
            assert!(!valid_unit_name(unit), "{unit:?}");
        }

        let units = |n| (0..n).map(|i| format!("u{i}.service")).collect::<Vec<_>>();
        let parse =
            |names| toml::from_str::<Config>(&format!("[monitor]\nsystemd_units = {names:?}"));
        assert!(parse(units(20)).is_ok());
        assert!(parse(units(21)).is_err());
        assert!(parse(vec!["a|b".to_owned()]).is_err());
        assert!(parse(vec!["a.service".to_owned(); 2]).is_err());
    }
}
