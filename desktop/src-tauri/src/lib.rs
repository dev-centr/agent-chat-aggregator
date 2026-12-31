//! Agent Chat Aggregator desktop: thin Tauri v2 host over the detached D + tgc engine.

mod engine;
mod window_focus;

use std::net::SocketAddr;
use std::time::Duration;

use serde::Serialize;
use serde_json::{json, Value};
use tauri_plugin_opener::OpenerExt;

pub(crate) const CLIENT: &str = "agent-chat-aggregator-desktop";

pub(crate) fn port() -> u16 {
    std::env::var("ACA_HTTP_PORT")
        .ok()
        .and_then(|v| v.parse().ok())
        .filter(|p| *p != 0)
        .unwrap_or(17395)
}

pub(crate) fn base() -> String {
    format!("http://127.0.0.1:{}", port())
}

pub(crate) fn agent_with_timeouts(connect_timeout: Duration, read_timeout: Duration) -> ureq::Agent {
    ureq::AgentBuilder::new()
        .max_idle_connections(0)
        .max_idle_connections_per_host(0)
        .timeout_connect(connect_timeout)
        .timeout_read(read_timeout)
        .timeout_write(Duration::from_secs(5))
        .build()
}

pub(crate) fn agent(read_timeout: Duration) -> ureq::Agent {
    agent_with_timeouts(Duration::from_millis(800), read_timeout)
}

fn send_once(method: &str, path: &str, body: &Option<Value>, timeout: Duration) -> Result<ureq::Response, ureq::Error> {
    let url = format!("{}{}", base(), path);
    let req = agent(timeout)
        .request(method, &url)
        .set("X-ACA-Client", CLIENT)
        .set("Connection", "close");
    match method {
        "POST" => req
            .set("Content-Type", "application/json")
            .send_string(&body.clone().unwrap_or_else(|| json!({})).to_string()),
        "GET" => req.call(),
        _ => unreachable!(),
    }
}

fn api_blocking(method: &str, path: &str, body: Option<Value>) -> Result<Value, String> {
    if !path.starts_with("/v1/") {
        return Err("API paths start with /v1/".into());
    }
    if method != "GET" && method != "POST" {
        return Err(format!("unsupported method {method}"));
    }
    let timeout = if path.starts_with("/v1/sync") || path.starts_with("/v1/ingest") {
        Duration::from_secs(60)
    } else {
        Duration::from_secs(15)
    };
    let mut res = send_once(method, path, &body, timeout);
    if let Err(ureq::Error::Transport(_)) = res {
        if engine::ensure_engine(None) {
            res = send_once(method, path, &body, timeout);
        }
    }
    match res {
        Ok(r) => r.into_json::<Value>().map_err(|e| format!("bad engine response: {e}")),
        Err(ureq::Error::Status(code, r)) => {
            let v: Value = r.into_json().unwrap_or(Value::Null);
            Err(v
                .pointer("/error/message")
                .and_then(|m| m.as_str())
                .map(String::from)
                .unwrap_or_else(|| format!("engine answered HTTP {code}")))
        }
        Err(e) => Err(format!("Agent Chat Aggregator engine is not reachable ({e}).")),
    }
}

#[tauri::command]
async fn api(method: String, path: String, body: Option<Value>) -> Result<Value, String> {
    tauri::async_runtime::spawn_blocking(move || api_blocking(&method, &path, body))
        .await
        .map_err(|e| e.to_string())?
}

fn is_web_url(u: &str) -> bool {
    let l = u.to_ascii_lowercase();
    l.starts_with("http://") || l.starts_with("https://")
}

#[tauri::command]
fn open_url(app: tauri::AppHandle, url: String) -> Result<(), String> {
    if !is_web_url(&url) {
        return Err(format!("not a web address: {url}"));
    }
    app.opener().open_url(url, None::<&str>).map_err(|e| e.to_string())
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct AppInfo {
    version: String,
    build_id: String,
}

#[tauri::command]
fn app_info() -> AppInfo {
    AppInfo {
        version: env!("CARGO_PKG_VERSION").to_string(),
        build_id: option_env!("ACA_BUILD_ID").unwrap_or("dev").to_string(),
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let mut builder = tauri::Builder::default();
    #[cfg(desktop)]
    {
        builder = builder.plugin(tauri_plugin_single_instance::init(|app, _argv, _cwd| {
            use tauri::Manager;
            if let Some(win) = app.get_webview_window("main") {
                window_focus::focus_and_pulse(&win, 0x38BDF8);
            }
        }));
    }
    builder
        .plugin(tauri_plugin_opener::init())
        .setup(|app| {
            app_essentials::tauri_commands::setup_app_essentials(
                app.handle(),
                app_essentials::AppEssentialsConfig {
                    app_id: "agent-chat-aggregator".to_string(),
                    app_name: "Agent Chat Aggregator".to_string(),
                    version: env!("CARGO_PKG_VERSION").to_string(),
                    build_id: option_env!("ACA_BUILD_ID").map(str::to_string),
                    commit_sha: option_env!("ACA_COMMIT_SHA").map(str::to_string),
                    repo_slug: "dev-centr/agent-chat-aggregator".to_string(),
                    feed_url: None,
                    toolkit: "Tauri v2 / SolidJS v2".to_string(),
                    winget_id: Some("DevCentr.AgentChatAggregator".to_string()),
                    ms_store_url: None,
                    homebrew_cask: None,
                    logs_dir: None,
                    config_dir: None,
                    data_dir: None,
                    executable_path: None,
                    daemon_status_provider: Some(std::sync::Arc::new(|| {
                        let addr = SocketAddr::from(([127, 0, 0, 1], port()));
                        if std::net::TcpStream::connect_timeout(&addr, Duration::from_millis(150)).is_ok() {
                            format!("listening on 127.0.0.1:{}", port())
                        } else {
                            "stopped".to_string()
                        }
                    })),
                    extra_fields_provider: None,
                    on_before_apply_update: Some(std::sync::Arc::new(|| {
                        engine::request_shutdown();
                    })),
                    on_request_quit: None,
                    quiet_installer_args: vec![],
                    relaunch_after_install: true,
                    ..Default::default()
                },
            );
            engine::prewarm(app.handle().clone());
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            api,
            open_url,
            app_info,
            app_essentials::tauri_commands::app_essentials_get_snapshot,
            app_essentials::tauri_commands::app_essentials_check_for_updates,
            app_essentials::tauri_commands::app_essentials_install_update,
            app_essentials::tauri_commands::app_essentials_set_auto_check,
            app_essentials::tauri_commands::app_essentials_set_verbose_logging,
            app_essentials::tauri_commands::app_essentials_copy_debug_info,
            app_essentials::tauri_commands::app_essentials_export_debug_dump,
            app_essentials::tauri_commands::app_essentials_open_log_file,
            app_essentials::tauri_commands::app_essentials_open_logs_folder,
            app_essentials::tauri_commands::app_essentials_read_log_tail,
            app_essentials::tauri_commands::app_essentials_log_client_event
        ])
        .run(tauri::generate_context!())
        .expect("error while running Agent Chat Aggregator");
}
