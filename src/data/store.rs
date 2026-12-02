//! Reads notes (`.md`), books (`.epub`), subfolders, and `.azoth/*.json`
//! metadata from a notes folder on disk.

use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use serde::Deserialize;

use super::{BookData, BookFile, BookId, Note, NoteId, Settings};

const DATA_DIR: &str = ".azoth";
const ATTACHMENTS_DIR: &str = "attachments";
const CREATED_MIN_MS: i64 = -62_135_596_800_000;
const CREATED_MAX_MS: i64 = 253_402_300_799_999;
const LATEST_TIME_SECS: f64 = 253_402_300_800.0;

pub struct FolderListing {
    pub notes: Vec<Note>,
    pub books: Vec<BookFile>,
    pub folders: Vec<String>,
    pub settings: Settings,
}

fn system_time_to_unix(t: SystemTime) -> f64 {
    match t.duration_since(UNIX_EPOCH) {
        Ok(d) => d.as_secs_f64(),
        Err(e) => -(e.duration().as_secs_f64()),
    }
}

fn file_times(path: &Path) -> (f64, f64) {
    let Ok(meta) = fs::metadata(path) else {
        return (0.0, 0.0);
    };
    let modified = meta.modified().map(system_time_to_unix).unwrap_or(0.0);
    let created = meta
        .created()
        .map(system_time_to_unix)
        .map(|b| if b < modified { b } else { modified })
        .unwrap_or(modified);
    (modified, created)
}

fn is_hidden(name: &str, folder: &str) -> bool {
    name.starts_with('.') || (folder.is_empty() && name.eq_ignore_ascii_case(ATTACHMENTS_DIR))
}

fn is_note_file(name: &str) -> bool {
    name.len() > 3 && name[name.len() - 3..].eq_ignore_ascii_case(".md")
}

fn is_book_file(name: &str) -> bool {
    name.len() > 5 && name[name.len() - 5..].eq_ignore_ascii_case(".epub")
}

pub fn join_folder(parent: &str, name: &str) -> String {
    if parent.is_empty() {
        name.to_string()
    } else {
        format!("{parent}/{name}")
    }
}

fn walk_dir(
    root: &Path,
    folder: &str,
    notes: &mut Vec<Note>,
    books: &mut Vec<BookFile>,
    folders: &mut Vec<String>,
) {
    let dir = if folder.is_empty() {
        root.to_path_buf()
    } else {
        root.join(folder)
    };
    let Ok(entries) = fs::read_dir(&dir) else {
        return;
    };
    for entry in entries.flatten() {
        let Ok(file_type) = entry.file_type() else {
            continue;
        };
        let path = entry.path();
        let name = entry.file_name().to_string_lossy().into_owned();
        if file_type.is_dir() {
            if !is_hidden(&name, folder) {
                let inner = join_folder(folder, &name);
                folders.push(inner.clone());
                walk_dir(root, &inner, notes, books, folders);
            }
        } else if file_type.is_file() || file_type.is_symlink() {
            if file_type.is_symlink() && !path.is_file() {
                continue;
            }
            if is_note_file(&name) {
                let title = name[..name.len() - 3].to_string();
                let key = join_folder(folder, &title);
                let (modified, created) = file_times(&path);
                let id = NoteId(notes.len());
                notes.push(Note {
                    id,
                    title,
                    folder: folder.to_string(),
                    key,
                    path,
                    modified,
                    created,
                    excerpt: None,
                });
            } else if is_book_file(&name) {
                let title = name[..name.len() - 5].to_string();
                let key = join_folder(folder, &name);
                let (_, created) = file_times(&path);
                let id = BookId(books.len());
                books.push(BookFile {
                    id,
                    title,
                    folder: folder.to_string(),
                    key,
                    path,
                    created,
                    data: BookData::default(),
                });
            }
        }
    }
}

#[derive(Deserialize, Default)]
struct NotesJson {
    #[serde(default)]
    created: HashMap<String, serde_json::Value>,
}

fn read_created(root: &Path) -> HashMap<String, f64> {
    let path = root.join(DATA_DIR).join("notes.json");
    let Ok(text) = fs::read_to_string(path) else {
        return HashMap::new();
    };
    let Ok(parsed) = serde_json::from_str::<NotesJson>(&text) else {
        return HashMap::new();
    };
    let mut out = HashMap::new();
    for (k, v) in parsed.created {
        if let Some(ms) = v.as_i64()
            && (CREATED_MIN_MS..=CREATED_MAX_MS).contains(&ms)
        {
            out.insert(k, ms as f64 / 1000.0);
        }
    }
    out
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct RawSettings {
    show_progress: Option<bool>,
    show_counts: Option<bool>,
}

fn read_settings(root: &Path) -> Settings {
    let mut settings = Settings::default();
    let path = root.join(DATA_DIR).join("settings.json");
    let Ok(text) = fs::read_to_string(path) else {
        return settings;
    };
    if let Ok(raw) = serde_json::from_str::<RawSettings>(&text) {
        if let Some(v) = raw.show_progress {
            settings.show_progress = v;
        }
        if let Some(v) = raw.show_counts {
            settings.show_counts = v;
        }
    }
    settings
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct RawBookData {
    #[serde(default)]
    hash: String,
    #[serde(default)]
    path: String,
    #[serde(default)]
    title: String,
    #[serde(default)]
    authors: String,
    #[serde(default)]
    progress: f64,
    #[serde(default)]
    page: usize,
    #[serde(default)]
    pages: usize,
    #[serde(default)]
    chapter: String,
    #[serde(default)]
    added_at: f64,
    #[serde(default)]
    opened_at: f64,
    #[serde(default)]
    finished_at: f64,
}

fn is_valid_hash(s: &str) -> bool {
    s.len() == 16 && s.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

fn safe_time(t: f64) -> f64 {
    if t.is_finite() && (0.0..LATEST_TIME_SECS).contains(&t) {
        t
    } else {
        0.0
    }
}

fn read_book_data(root: &Path) -> Vec<BookData> {
    let dir = root.join(DATA_DIR).join("books");
    let Ok(entries) = fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("json") {
            continue;
        }
        let Ok(text) = fs::read_to_string(&path) else {
            continue;
        };
        let Ok(raw) = serde_json::from_str::<RawBookData>(&text) else {
            continue;
        };
        if !is_valid_hash(&raw.hash) {
            continue;
        }
        let progress = if raw.progress.is_finite() {
            raw.progress.clamp(0.0, 1.0)
        } else {
            0.0
        };
        out.push(BookData {
            hash: raw.hash,
            path: raw.path,
            title: raw.title,
            authors: raw.authors,
            progress,
            page: raw.page,
            pages: raw.pages,
            chapter: raw.chapter,
            added_at: safe_time(raw.added_at),
            opened_at: safe_time(raw.opened_at),
            finished_at: safe_time(raw.finished_at),
        });
    }
    out
}

pub fn read_folder(root: &Path) -> FolderListing {
    let mut notes = Vec::new();
    let mut books = Vec::new();
    let mut folders = Vec::new();
    walk_dir(root, "", &mut notes, &mut books, &mut folders);

    let created_map = read_created(root);
    for note in &mut notes {
        if let Some(&ts) = created_map.get(&note.key) {
            note.created = ts;
        }
    }

    let mut book_by_key: HashMap<String, usize> = HashMap::new();
    for (idx, book) in books.iter().enumerate() {
        book_by_key.insert(book.key.to_lowercase(), idx);
    }
    for data in read_book_data(root) {
        if let Some(&idx) = book_by_key.get(&data.path.to_lowercase())
            && books[idx].data.hash.is_empty()
        {
            if data.added_at > 0.0 {
                books[idx].created = data.added_at;
            }
            books[idx].data = data;
        }
    }

    let settings = read_settings(root);
    FolderListing {
        notes,
        books,
        folders,
        settings,
    }
}

/// Reads a note's text from disk when needed for the Home Continue card excerpt.
pub fn read_note_text(path: &PathBuf) -> String {
    if path.as_os_str().is_empty() {
        return String::new();
    }
    fs::read_to_string(path).unwrap_or_default()
}
