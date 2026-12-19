use std::path::PathBuf;

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "panel_server=info".into()),
        )
        .init();

    let path = std::env::args()
        .nth(1)
        .or_else(|| std::env::var("PANEL_CONFIG").ok())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/etc/panel/config.toml"));

    let config = match panel_server::config::Config::load(&path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("failed to load {}: {e}", path.display());
            std::process::exit(2);
        }
    };

    if let Err(e) = panel_server::run(config).await {
        eprintln!("panel-server exited: {e}");
        std::process::exit(1);
    }
}
