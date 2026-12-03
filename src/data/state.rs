//! Device-local state in SQLite (`state.db`).
//! Stores recent folders, open tabs, and the note or book on screen last.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use rusqlite::{Connection, OptionalExtension, params};

use super::TabKind;

const SCHEMA_VERSION: i32 = 2;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SavedTab {
    pub kind: TabKind,
    pub key: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SavedTabs {
    pub tabs: Vec<SavedTab>,
    pub current: SavedTab,
    pub last: SavedTab,
}

pub struct StateDb {
    conn: Option<Connection>,
}

impl StateDb {
    pub fn open_default() -> Self {
        let path = default_state_file();
        migrate_legacy_windows_state(&path);
        Self::open(&path)
    }

    pub fn memory() -> Self {
        Self { conn: None }
    }

    pub fn open(path: &Path) -> Self {
        if let Some(parent) = path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let Ok(conn) = Connection::open(path) else {
            return Self { conn: None };
        };
        if init_schema(&conn).is_err() {
            return Self { conn: None };
        }
        Self { conn: Some(conn) }
    }

    pub fn recent_folders(&self) -> Vec<String> {
        let Some(conn) = &self.conn else {
            return Vec::new();
        };
        let Ok(mut stmt) = conn.prepare(
            "SELECT path FROM recent_folder ORDER BY opened_at DESC",
        ) else {
            return Vec::new();
        };
        stmt.query_map([], |row| row.get::<_, String>(0))
            .map(|rows| rows.flatten().collect())
            .unwrap_or_default()
    }

    pub fn touch_folder(&self, path: &str) {
        let Some(conn) = &self.conn else {
            return;
        };
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs_f64())
            .unwrap_or(0.0);
        let existing: Option<i64> = conn
            .query_row(
                "SELECT id FROM recent_folder WHERE path = ?1",
                params![path],
                |row| row.get(0),
            )
            .optional()
            .unwrap_or(None);
        if let Some(id) = existing {
            let _ = conn.execute(
                "UPDATE recent_folder SET opened_at = ?1 WHERE id = ?2",
                params![now, id],
            );
        } else {
            let _ = conn.execute(
                "INSERT INTO recent_folder (path, opened_at, current_note, current_kind, last_note, last_kind)
                 VALUES (?1, ?2, '', 'home', '', 'home')",
                params![path, now],
            );
        }
    }

    pub fn forget_folder(&self, path: &str) {
        let Some(conn) = &self.conn else {
            return;
        };
        let existing: Option<i64> = conn
            .query_row(
                "SELECT id FROM recent_folder WHERE path = ?1",
                params![path],
                |row| row.get(0),
            )
            .optional()
            .unwrap_or(None);
        if let Some(id) = existing {
            let _ = conn.execute("DELETE FROM open_tab WHERE folder_id = ?1", params![id]);
            let _ = conn.execute("DELETE FROM recent_folder WHERE id = ?1", params![id]);
        }
    }

    pub fn saved_tabs(&self, path: &str) -> Option<SavedTabs> {
        let conn = self.conn.as_ref()?;
        let row: (i64, String, String, String, String) = conn
            .query_row(
                "SELECT id, COALESCE(current_note, ''), COALESCE(current_kind, ''),
                        COALESCE(last_note, ''), COALESCE(last_kind, '')
                 FROM recent_folder WHERE path = ?1",
                params![path],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
            )
            .optional()
            .ok()??;
        let (folder_id, cur_note, cur_kind, last_note, last_kind) = row;
        let mut stmt = conn
            .prepare(
                "SELECT COALESCE(note, ''), COALESCE(kind, '')
                 FROM open_tab WHERE folder_id = ?1 ORDER BY position",
            )
            .ok()?;
        let tabs: Vec<SavedTab> = stmt
            .query_map(params![folder_id], |r| {
                let key: String = r.get(0)?;
                let kind: String = r.get(1)?;
                Ok(parse_saved_tab(&kind, &key))
            })
            .ok()?
            .flatten()
            .collect();
        Some(SavedTabs {
            tabs,
            current: parse_saved_tab(&cur_kind, &cur_note),
            last: parse_saved_tab(&last_kind, &last_note),
        })
    }

    pub fn save_tabs(&self, path: &str, tabs: &SavedTabs) {
        let Some(conn) = &self.conn else {
            return;
        };
        let existing: Option<i64> = conn
            .query_row(
                "SELECT id FROM recent_folder WHERE path = ?1",
                params![path],
                |row| row.get(0),
            )
            .optional()
            .unwrap_or(None);
        let Some(folder_id) = existing else {
            return;
        };
        let Ok(tx) = conn.unchecked_transaction() else {
            return;
        };
        let _ = tx.execute("DELETE FROM open_tab WHERE folder_id = ?1", params![folder_id]);
        for (pos, tab) in tabs.tabs.iter().enumerate() {
            let _ = tx.execute(
                "INSERT INTO open_tab (folder_id, note, kind, position) VALUES (?1, ?2, ?3, ?4)",
                params![folder_id, tab.key, tab.kind.as_str(), pos as i64],
            );
        }
        let _ = tx.execute(
            "UPDATE recent_folder
             SET current_note = ?1, current_kind = ?2, last_note = ?3, last_kind = ?4
             WHERE id = ?5",
            params![
                tabs.current.key,
                tabs.current.kind.as_str(),
                tabs.last.key,
                tabs.last.kind.as_str(),
                folder_id,
            ],
        );
        let _ = tx.commit();
    }
}

fn parse_saved_tab(kind: &str, key: &str) -> SavedTab {
    if key.is_empty() {
        SavedTab {
            kind: TabKind::Home,
            key: String::new(),
        }
    } else {
        let kind = match kind {
            "home" => TabKind::Home,
            "book" => TabKind::Book,
            _ => TabKind::Note,
        };
        SavedTab {
            kind,
            key: key.to_string(),
        }
    }
}

fn init_schema(conn: &Connection) -> rusqlite::Result<()> {
    let _ = conn.execute_batch("PRAGMA journal_mode = WAL;");
    let version: i32 = conn.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if version > SCHEMA_VERSION {
        return Err(rusqlite::Error::InvalidQuery);
    }
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS recent_folder (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            path TEXT NOT NULL,
            opened_at REAL NOT NULL,
            current_note TEXT,
            current_kind TEXT NOT NULL DEFAULT 'home',
            last_note TEXT,
            last_kind TEXT
        );
        CREATE TABLE IF NOT EXISTS open_tab (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            folder_id INTEGER NOT NULL,
            note TEXT,
            kind TEXT NOT NULL DEFAULT 'note',
            position INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_open_tab_folder_id ON open_tab(folder_id);",
    )?;
    if version < SCHEMA_VERSION {
        let _ = conn.execute_batch(&format!("PRAGMA user_version = {SCHEMA_VERSION};"));
    }
    Ok(())
}

#[cfg(target_os = "windows")]
fn migrate_legacy_windows_state(target: &Path) {
    if target.exists() {
        return;
    }
    let Some(local) = std::env::var_os("LOCALAPPDATA").map(PathBuf::from) else {
        return;
    };
    let legacy = local.join("Azoth").join("state.db");
    if legacy.is_file() {
        if let Some(parent) = target.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let _ = fs::copy(&legacy, target);
    }
}

#[cfg(not(target_os = "windows"))]
fn migrate_legacy_windows_state(_target: &Path) {}

pub fn default_state_file() -> PathBuf {
    // Store Windows user state in %APPDATA%\Azoth (Roaming) rather than
    // %LOCALAPPDATA%\Azoth, which Velopack owns as the application install dir.
    #[cfg(target_os = "windows")]
    let base = std::env::var_os("APPDATA")
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join("AppData").join("Roaming"))
        .join("Azoth");

    #[cfg(target_os = "macos")]
    let base = home_dir()
        .join("Library")
        .join("Application Support")
        .join("Azoth");

    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    let base = std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local").join("state"))
        .join("azoth");

    base.join("state.db")
}

pub fn home_dir() -> PathBuf {
    #[cfg(target_os = "windows")]
    if let Some(p) = std::env::var_os("USERPROFILE") {
        return PathBuf::from(p);
    }
    if let Some(p) = std::env::var_os("HOME") {
        return PathBuf::from(p);
    }
    PathBuf::new()
}
