//! File logging and log export for Azoth (About -> Export logs).

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

use chrono::Local;

use crate::data::state::{default_state_file, home_dir};

const MAX_LOG_SIZE: u64 = 256 * 1024;

static LOG_PATH: OnceLock<Mutex<Option<PathBuf>>> = OnceLock::new();

fn slot() -> &'static Mutex<Option<PathBuf>> {
    LOG_PATH.get_or_init(|| Mutex::new(None))
}

/// Initializes file logging at `<state_dir>/azoth.log`.
pub fn init_default() {
    let path = default_state_file()
        .parent()
        .map(|p| p.join("azoth.log"))
        .unwrap_or_else(|| PathBuf::from("azoth.log"));
    init_at(path);
}

/// Initializes file logging at a specific path (also useful in tests).
pub fn init_at(path: PathBuf) {
    if let Ok(mut guard) = slot().lock() {
        *guard = Some(path);
    }
    info(&format!("Azoth {} started", env!("CARGO_PKG_VERSION")));
}

fn current_path() -> Option<PathBuf> {
    slot().lock().ok().and_then(|g| g.clone())
}

fn write_line(level: &str, message: &str) {
    let Some(path) = current_path() else {
        return;
    };
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let truncate = fs::metadata(&path)
        .map(|m| m.len() > MAX_LOG_SIZE)
        .unwrap_or(false);
    let file = OpenOptions::new()
        .create(true)
        .write(true)
        .truncate(truncate)
        .append(!truncate)
        .open(&path);
    if let Ok(mut f) = file {
        let stamp = Local::now().format("%Y-%m-%d %H:%M:%S");
        let _ = writeln!(f, "{stamp} [azoth:{level}] {message}");
    }
}

pub fn info(message: &str) {
    write_line("info", message);
}

#[allow(dead_code)]
pub fn warn(message: &str) {
    eprintln!("[azoth] {message}");
    write_line("warn", message);
}

/// User's Downloads directory (XDG on Linux, `~/Downloads` elsewhere).
pub fn downloads_dir() -> PathBuf {
    let fallback = home_dir().join("Downloads");
    #[cfg(target_os = "linux")]
    {
        let cfg = std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .unwrap_or_else(|| home_dir().join(".config"))
            .join("user-dirs.dirs");
        if let Ok(text) = fs::read_to_string(cfg) {
            for line in text.lines() {
                if let Some(rest) = line.strip_prefix("XDG_DOWNLOAD_DIR=") {
                    let trimmed = rest.trim().trim_matches('"');
                    let expanded = trimmed.replace("$HOME", &home_dir().to_string_lossy());
                    if !expanded.is_empty() {
                        return PathBuf::from(expanded);
                    }
                }
            }
        }
    }
    fallback
}

/// Copies the active log file into `downloads_dir()` as `azoth-YYYY-MM-DD-HHMMSS.log`.
pub fn export_log() -> Result<PathBuf, String> {
    export_log_to(&downloads_dir())
}

/// Copies the active log file into `dir` as `azoth-YYYY-MM-DD-HHMMSS.log`.
pub fn export_log_to(dir: &Path) -> Result<PathBuf, String> {
    let Some(src) = current_path() else {
        return Err("Azoth has no log yet".to_string());
    };
    if !src.is_file() {
        return Err("Azoth has no log yet".to_string());
    }
    fs::create_dir_all(dir).map_err(|e| format!("Could not create folder: {e}"))?;
    let name = format!("azoth-{}.log", Local::now().format("%Y-%m-%d-%H%M%S"));
    let dst = dir.join(name);
    fs::copy(&src, &dst).map_err(|e| format!("Could not export log: {e}"))?;
    info(&format!("exported log to {}", dst.display()));
    Ok(dst)
}
