use std::io::{BufRead, BufReader};
use std::net::{SocketAddr, TcpStream};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use tauri::{AppHandle, Emitter, Manager};

pub(crate) fn engine_alive() -> bool {
    let addr = SocketAddr::from(([127, 0, 0, 1], crate::port()));
    if TcpStream::connect_timeout(&addr, Duration::from_millis(120)).is_err() {
        return false;
    }
    let url = format!("{}/v1/health", crate::base());
    crate::agent(Duration::from_millis(600))
        .get(&url)
        .set("Connection", "close")
        .call()
        .ok()
        .filter(|r| r.status() == 200)
        .and_then(|r| r.into_json::<serde_json::Value>().ok())
        .map(|v| v.get("service").and_then(|s| s.as_str()) == Some("agent-chat-aggregator"))
        .unwrap_or(false)
}

pub(crate) fn locate_engine_exe(app: Option<&AppHandle>) -> Option<PathBuf> {
    if let Ok(env_p) = std::env::var("ACA_ENGINE_EXE") {
        let p = PathBuf::from(env_p);
        if p.is_file() {
            return Some(p);
        }
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let bundled = dir.join("engine").join(engine_name());
            if bundled.is_file() {
                return Some(bundled);
            }
            let beside = dir.join(engine_name());
            if beside.is_file() {
                return Some(beside);
            }
        }
    }
    if let Some(h) = app {
        if let Ok(res_dir) = h.path().resource_dir() {
            let bundled = res_dir.join("engine").join(engine_name());
            if bundled.is_file() {
                return Some(bundled);
            }
        }
    }
    let dev_candidate = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .join(engine_name());
    if dev_candidate.is_file() {
        return Some(dev_candidate);
    }
    Some(PathBuf::from(engine_name()))
}

fn engine_name() -> &'static str {
    if cfg!(windows) {
        "agent-chat-aggregator.exe"
    } else {
        "agent-chat-aggregator"
    }
}

pub(crate) fn spawn_engine(app: Option<&AppHandle>) -> bool {
    let Some(exe) = locate_engine_exe(app) else {
        return false;
    };
    let mut cmd = Command::new(exe);
    cmd.args(["engine", "run", "--port", &crate::port().to_string()])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
        const CREATE_BREAKAWAY_FROM_JOB: u32 = 0x0100_0000;
        cmd.creation_flags(CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP | CREATE_BREAKAWAY_FROM_JOB);
    }
    if cmd.spawn().is_err() {
        // Retry without breakaway flag if parent job forbids breakaway
        let mut fallback = Command::new(locate_engine_exe(app).unwrap_or_else(|| PathBuf::from(engine_name())));
        fallback
            .args(["engine", "run", "--port", &crate::port().to_string()])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            fallback.creation_flags(0x0800_0000 | 0x0000_0200);
        }
        return fallback.spawn().is_ok();
    }
    true
}

pub(crate) fn ensure_engine(app: Option<&AppHandle>) -> bool {
    if engine_alive() {
        return true;
    }
    if !spawn_engine(app) {
        return false;
    }
    let deadline = Instant::now() + Duration::from_secs(6);
    while Instant::now() < deadline {
        if engine_alive() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(120));
    }
    false
}

pub(crate) fn prewarm(app: AppHandle) {
    std::thread::spawn(move || {
        let _ = ensure_engine(Some(&app));
        start_event_relay(app);
    });
}

pub(crate) fn start_event_relay(app: AppHandle) {
    std::thread::spawn(move || loop {
        let url = format!("{}/v1/events", crate::base());
        let resp = crate::agent_with_timeouts(Duration::from_secs(2), Duration::from_secs(60))
            .get(&url)
            .call();
        if let Ok(r) = resp {
            let reader = BufReader::new(r.into_reader());
            for line_res in reader.lines() {
                let Ok(line) = line_res else { break };
                if let Some(json_str) = line.strip_prefix("data: ") {
                    if let Ok(v) = serde_json::from_str::<serde_json::Value>(json_str) {
                        let _ = app.emit("aca://event", v);
                    }
                }
            }
        }
        std::thread::sleep(Duration::from_secs(2));
    });
}

pub(crate) fn request_shutdown() {
    let url = format!("{}/v1/engine/shutdown", crate::base());
    let _ = crate::agent(Duration::from_millis(800)).post(&url).call();
}
