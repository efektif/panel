use axum::extract::State;
use axum::Json;
use serde::Serialize;
use std::sync::Arc;
use url::Url;

use crate::AppState;

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "snake_case")]
enum Tier {
    Free,
    Pro,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct License {
    tier: Tier,
    planned_pro_features: [&'static str; 2],
    #[serde(flatten)]
    capabilities: Capabilities,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Capabilities {
    multi_device_sync: bool,
    clipboard_limit: usize,
    extended_history: bool,
    custom_alert_webhooks: bool,
    team_server_monitoring: bool,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Checkout {
    options: Vec<CheckoutOption>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct CheckoutOption {
    provider: &'static str,
    method: &'static str,
    url: String,
}

pub struct Billing {
    license: License,
    checkout: Checkout,
}

impl Billing {
    pub fn from_env() -> Self {
        let tier = match std::env::var("PANEL_LICENSE_TIER").as_deref() {
            Ok("pro") => Tier::Pro,
            Ok("free") | Err(_) => Tier::Free,
            Ok(_) => {
                tracing::warn!("invalid PANEL_LICENSE_TIER, falling back to free");
                Tier::Free
            }
        };
        let options = [
            ("PANEL_CHECKOUT_QRIS_URL", "piti.id", "qris"),
            ("PANEL_CHECKOUT_VA_URL", "piti.id", "virtual_account"),
            ("PANEL_CHECKOUT_GLOBAL_URL", "global", "global"),
            ("PANEL_CHECKOUT_TELEGRAM_URL", "telegram", "telegram"),
        ]
        .into_iter()
        .filter_map(|(key, provider, method)| {
            let value = std::env::var(key).ok()?;
            let url = Url::parse(&value).ok().filter(|url| {
                url.scheme() == "https"
                    && url.has_host()
                    && url.username().is_empty()
                    && url.password().is_none()
                    && (provider != "telegram" || url.host_str() == Some("t.me"))
            });
            if url.is_none() {
                tracing::warn!(variable = key, "ignoring invalid checkout URL");
            }
            url.map(|url| CheckoutOption {
                provider,
                method,
                url: url.to_string(),
            })
        })
        .collect();
        Self::new(tier, options)
    }

    fn new(tier: Tier, options: Vec<CheckoutOption>) -> Self {
        let pro = matches!(tier, Tier::Pro);
        Self {
            license: License {
                tier,
                planned_pro_features: ["custom_alert_webhooks", "team_server_monitoring"],
                capabilities: Capabilities {
                    multi_device_sync: true,
                    clipboard_limit: if pro { 2000 } else { 500 },
                    extended_history: pro,
                    custom_alert_webhooks: false,
                    team_server_monitoring: false,
                },
            },
            checkout: Checkout { options },
        }
    }

    pub fn clipboard_limit(&self) -> usize {
        self.license.capabilities.clipboard_limit
    }
}

pub async fn license(State(state): State<Arc<AppState>>) -> Json<serde_json::Value> {
    Json(serde_json::json!(&state.billing.license))
}

pub async fn checkout(State(state): State<Arc<AppState>>) -> Json<serde_json::Value> {
    Json(serde_json::json!(&state.billing.checkout))
}
