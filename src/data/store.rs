//! Reads and writes notes (`.md`), books (`.epub`), subfolders, and `.azoth/*.json`
//! metadata in a notes folder on disk.

use std::collections::{BTreeMap, HashMap};
use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use rune::TextEdit;
use serde::{Deserialize, Serialize};

use super::{
    BookData, BookFile, BookId, BookSize, BookSpacing, BookWidth, EditorWidth, Highlight, Note,
    NoteId, Settings,
};

const DATA_DIR: &str = ".azoth";
pub const ATTACHMENTS_DIR: &str = "attachments";
const NOTE_EXT: &str = ".md";
const BOOK_EXT: &str = ".epub";
const PICTURE_EXTS: [&str; 7] = ["png", "jpg", "jpeg", "gif", "bmp", "svg", "webp"];
const CREATED_MIN_MS: i64 = -62_135_596_800_000;
const CREATED_MAX_MS: i64 = 253_402_300_799_999;
const LATEST_TIME_SECS: f64 = 253_402_300_800.0;

pub const MIN_FONT_SIZE: f32 = 14.0;
pub const MAX_FONT_SIZE: f32 = 24.0;
pub const MIN_LINE_HEIGHT: f32 = 1.0;
pub const MAX_LINE_HEIGHT: f32 = 3.0;

pub struct FolderListing {
    pub notes: Vec<Note>,
    pub books: Vec<BookFile>,
    pub loose_books: Vec<BookData>,
    pub folders: Vec<String>,
    pub settings: Settings,
    pub created_ms: BTreeMap<String, i64>,
}

pub fn system_time_to_unix(t: SystemTime) -> f64 {
    match t.duration_since(UNIX_EPOCH) {
        Ok(d) => d.as_secs_f64(),
        Err(e) => -(e.duration().as_secs_f64()),
    }
}

pub fn unix_to_ms(secs: f64) -> i64 {
    (secs * 1000.0).round() as i64
}

pub fn ms_to_unix(ms: i64) -> f64 {
    ms as f64 / 1000.0
}

fn file_times(path: &Path) -> (f64, Option<SystemTime>, f64) {
    let Ok(meta) = fs::metadata(path) else {
        return (0.0, None, 0.0);
    };
    let mod_time = meta.modified().ok();
    let modified = mod_time.map(system_time_to_unix).unwrap_or(0.0);
    let created = meta
        .created()
        .map(system_time_to_unix)
        .map(|b| if b < modified { b } else { modified })
        .unwrap_or(modified);
    (modified, mod_time, created)
}

fn is_hidden(name: &str, folder: &str) -> bool {
    name.starts_with('.') || (folder.is_empty() && name.eq_ignore_ascii_case(ATTACHMENTS_DIR))
}

pub fn is_hidden_folder(folder: &str) -> bool {
    if folder.is_empty() {
        return false;
    }
    let mut parent = String::new();
    for name in folder.split('/') {
        if is_hidden(&name.to_lowercase(), &parent) {
            return true;
        }
        parent = join_folder(&parent, name);
    }
    false
}

fn is_note_file(name: &str) -> bool {
    name.len() > 3 && name[name.len() - 3..].eq_ignore_ascii_case(NOTE_EXT)
}

fn is_book_file(name: &str) -> bool {
    name.len() > 5 && name[name.len() - 5..].eq_ignore_ascii_case(BOOK_EXT)
}

pub fn is_note_path(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| e.eq_ignore_ascii_case("md") || e.eq_ignore_ascii_case("markdown"))
}

pub fn is_book_path(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| e.eq_ignore_ascii_case("epub"))
}

pub fn is_picture_path(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .is_some_and(|e| PICTURE_EXTS.iter().any(|p| e.eq_ignore_ascii_case(p)))
}

/// Finds a non-colliding file path `<title><ext>`, `<title> 2<ext>`, … inside `root / folder`.
pub fn free_file_path(root: &Path, folder: &str, title: &str, ext: &str) -> PathBuf {
    let base = file_title(title);
    let dir = if folder.is_empty() {
        root.to_path_buf()
    } else {
        root.join(folder)
    };
    let mut candidate = dir.join(format!("{base}{ext}"));
    let mut n = 2usize;
    while candidate.exists() {
        candidate = dir.join(format!("{base} {n}{ext}"));
        n += 1;
    }
    candidate
}

/// Finds a non-colliding filename `name`, `stem-2.ext`, … inside `dir`.
pub fn free_attachment_name(dir: &Path, name: &str) -> String {
    let p = Path::new(name);
    let stem = p
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_else(|| "image".to_string());
    let ext = p
        .extension()
        .map(|e| format!(".{}", e.to_string_lossy()))
        .unwrap_or_default();
    let mut candidate = format!("{stem}{ext}");
    let mut n = 2usize;
    while dir.join(&candidate).exists() {
        candidate = format!("{stem}-{n}{ext}");
        n += 1;
    }
    candidate
}

pub fn join_folder(parent: &str, name: &str) -> String {
    if parent.is_empty() {
        name.to_string()
    } else {
        format!("{parent}/{name}")
    }
}

pub fn file_title(title: &str) -> String {
    let mut out = String::with_capacity(title.len());
    for ch in title.trim().chars() {
        if matches!(ch, '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|') {
            out.push('-');
        } else {
            out.push(ch);
        }
    }
    let trimmed = out.trim_start_matches('.');
    if trimmed.is_empty() {
        "Untitled".to_string()
    } else {
        trimmed.to_string()
    }
}

fn has_title(notes: &[Note], title: &str, folder: &str, id: NoteId) -> bool {
    let wanted = title.to_lowercase();
    notes
        .iter()
        .any(|n| n.id != id && n.folder == folder && n.title.to_lowercase() == wanted)
}

pub fn unique_title(notes: &[Note], title: &str, id: NoteId, folder: &str) -> String {
    let mut candidate = title.to_string();
    let mut n = 2usize;
    while has_title(notes, &candidate, folder, id) {
        candidate = format!("{title} {n}");
        n += 1;
    }
    candidate
}

pub fn note_file(note: &Note, title: &str) -> String {
    let ext = note
        .path
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| format!(".{e}"))
        .unwrap_or_else(|| NOTE_EXT.to_string());
    format!("{title}{ext}")
}

pub fn note_disk_path(root: &Path, folder: &str, file_name: &str) -> PathBuf {
    if folder.is_empty() {
        root.join(file_name)
    } else {
        root.join(folder).join(file_name)
    }
}

pub fn temp_path(path: &Path) -> PathBuf {
    let name = path
        .file_name()
        .map(|n| format!(".{}.tmp", n.to_string_lossy()))
        .unwrap_or_else(|| ".azoth.tmp".to_string());
    match path.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent.join(name),
        _ => PathBuf::from(name),
    }
}

fn write_atomic(path: &Path, contents: &str) -> Result<(), String> {
    if let Some(parent) = path.parent()
        && !parent.as_os_str().is_empty()
    {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let tmp = temp_path(path);
    fs::write(&tmp, contents).map_err(|e| e.to_string())?;
    if let Err(err) = fs::rename(&tmp, path) {
        // On Windows `fs::rename` can fail if target exists on some filesystems;
        // fallback cleanly by removing target after temp is synced.
        if path.exists() {
            let _ = fs::remove_file(path);
            fs::rename(&tmp, path).map_err(|_| err.to_string())?;
        } else {
            return Err(err.to_string());
        }
    }
    Ok(())
}

pub fn load_note(note: &mut Note) -> Result<(), String> {
    let meta = fs::metadata(&note.path).map_err(|e| e.to_string())?;
    let mod_time = meta.modified().ok();
    let raw = fs::read_to_string(&note.path).map_err(|e| e.to_string())?;
    let body = raw.trim_end().to_string();
    note.modified_time = mod_time;
    note.modified = mod_time.map(system_time_to_unix).unwrap_or(note.modified);
    note.body_edit.replace_text(body);
    note.body_edit.set_caret(0);
    note.title_edit.replace_text(note.title.clone());
    note.excerpt = None;
    note.loaded = true;
    note.error.clear();
    Ok(())
}

pub fn unload_note(note: &mut Note) {
    if note.dirty || note.path.as_os_str().is_empty() {
        return;
    }
    note.body_edit = TextEdit::default();
    note.loaded = false;
}

pub fn changed_outside(note: &Note) -> bool {
    if note.path.as_os_str().is_empty() || !note.path.exists() {
        return false;
    }
    let Ok(meta) = fs::metadata(&note.path) else {
        return false;
    };
    let Ok(on_disk) = meta.modified() else {
        return false;
    };
    match note.modified_time {
        Some(recorded) => on_disk != recorded,
        None => (system_time_to_unix(on_disk) - note.modified).abs() > 0.001,
    }
}

fn write_note_body(note: &mut Note, path: PathBuf) -> Result<(), String> {
    let mut out = note.body_edit.text.trim_end().to_string();
    out.push('\n');
    write_atomic(&path, &out)?;
    let mod_time = fs::metadata(&path).and_then(|m| m.modified()).ok();
    note.path = path;
    note.key = join_folder(&note.folder, &note.title);
    note.modified_time = mod_time;
    if let Some(t) = mod_time {
        note.modified = system_time_to_unix(t);
    }
    note.dirty = false;
    Ok(())
}

pub fn save_note(note: &mut Note, dir: &Path) -> Result<(), String> {
    let file_name = note_file(note, &note.title);
    let target = note_disk_path(dir, &note.folder, &file_name);
    if !note.path.as_os_str().is_empty() && note.path != target && note.path.exists() {
        if let Some(parent) = target.parent() {
            let _ = fs::create_dir_all(parent);
        }
        fs::rename(&note.path, &target).map_err(|e| e.to_string())?;
    }
    write_note_body(note, target)
}

pub fn save_note_text(note: &mut Note) -> Result<(), String> {
    let path = note.path.clone();
    write_note_body(note, path)
}

pub fn write_created(dir: &Path, created: &BTreeMap<String, i64>) {
    let path = dir.join(DATA_DIR).join("notes.json");
    let mut map = serde_json::Map::new();
    for (k, &v) in created {
        map.insert(k.clone(), serde_json::Value::from(v));
    }
    let doc = serde_json::json!({ "created": map });
    if let Ok(mut json) = serde_json::to_string_pretty(&doc) {
        json.push('\n');
        let _ = write_atomic(&path, &json);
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
                let (modified, modified_time, created) = file_times(&path);
                let id = NoteId(notes.len());
                notes.push(Note::new_unloaded(
                    id,
                    title,
                    folder.to_string(),
                    key,
                    path,
                    modified,
                    modified_time,
                    created,
                ));
            } else if is_book_file(&name) {
                let title = name[..name.len() - 5].to_string();
                let key = join_folder(folder, &name);
                let (_, _, created) = file_times(&path);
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

fn read_created(root: &Path) -> BTreeMap<String, i64> {
    let path = root.join(DATA_DIR).join("notes.json");
    let Ok(text) = fs::read_to_string(path) else {
        return BTreeMap::new();
    };
    let Ok(parsed) = serde_json::from_str::<NotesJson>(&text) else {
        return BTreeMap::new();
    };
    let mut out = BTreeMap::new();
    for (k, v) in parsed.created {
        if let Some(ms) = v.as_i64()
            && (CREATED_MIN_MS..=CREATED_MAX_MS).contains(&ms)
        {
            out.insert(k, ms);
        }
    }
    out
}

#[derive(Deserialize, Serialize, Default)]
#[serde(rename_all = "camelCase")]
struct RawSettings {
    font_size: Option<f32>,
    line_height: Option<f32>,
    typeface: Option<String>,
    show_title: Option<bool>,
    width: Option<String>,
    book_size: Option<String>,
    book_width: Option<String>,
    book_spacing: Option<String>,
    show_highlights: Option<bool>,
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
        if let Some(v) = raw.font_size
            && v.is_finite()
            && (MIN_FONT_SIZE..=MAX_FONT_SIZE).contains(&v)
        {
            settings.font_size = v;
        }
        if let Some(v) = raw.line_height
            && v.is_finite()
            && (MIN_LINE_HEIGHT..=MAX_LINE_HEIGHT).contains(&v)
        {
            settings.line_height = v;
        }
        if let Some(v) = raw.typeface {
            settings.typeface = v;
        }
        if let Some(v) = raw.show_title {
            settings.show_title = v;
        }
        if let Some(w) = raw.width {
            settings.width = match w.as_str() {
                "Wide" => EditorWidth::Wide,
                "Full" => EditorWidth::Full,
                _ => EditorWidth::Normal,
            };
        }
        if let Some(bs) = raw.book_size {
            settings.book_size = match bs.as_str() {
                "Small" => BookSize::Small,
                "Large" => BookSize::Large,
                _ => BookSize::Medium,
            };
        }
        if let Some(bw) = raw.book_width {
            settings.book_width = match bw.as_str() {
                "Narrow" => BookWidth::Narrow,
                "Wide" => BookWidth::Wide,
                _ => BookWidth::Normal,
            };
        }
        if let Some(sp) = raw.book_spacing {
            settings.book_spacing = match sp.as_str() {
                "Tight" => BookSpacing::Tight,
                "Loose" => BookSpacing::Loose,
                _ => BookSpacing::Normal,
            };
        }
        if let Some(v) = raw.show_highlights {
            settings.show_highlights = v;
        }
        if let Some(v) = raw.show_progress {
            settings.show_progress = v;
        }
        if let Some(v) = raw.show_counts {
            settings.show_counts = v;
        }
    }
    settings
}

pub fn save_settings(dir: &Path, settings: &Settings) {
    let raw = RawSettings {
        font_size: Some(settings.font_size),
        line_height: Some(settings.line_height),
        typeface: Some(settings.typeface.clone()),
        show_title: Some(settings.show_title),
        width: Some(
            match settings.width {
                EditorWidth::Normal => "Normal",
                EditorWidth::Wide => "Wide",
                EditorWidth::Full => "Full",
            }
            .to_string(),
        ),
        book_size: Some(
            match settings.book_size {
                BookSize::Small => "Small",
                BookSize::Medium => "Medium",
                BookSize::Large => "Large",
            }
            .to_string(),
        ),
        book_width: Some(
            match settings.book_width {
                BookWidth::Narrow => "Narrow",
                BookWidth::Normal => "Normal",
                BookWidth::Wide => "Wide",
            }
            .to_string(),
        ),
        book_spacing: Some(
            match settings.book_spacing {
                BookSpacing::Tight => "Tight",
                BookSpacing::Normal => "Normal",
                BookSpacing::Loose => "Loose",
            }
            .to_string(),
        ),
        show_highlights: Some(settings.show_highlights),
        show_progress: Some(settings.show_progress),
        show_counts: Some(settings.show_counts),
    };
    let path = dir.join(DATA_DIR).join("settings.json");
    if let Ok(mut json) = serde_json::to_string_pretty(&raw) {
        json.push('\n');
        let _ = write_atomic(&path, &json);
    }
}

#[derive(Deserialize, Serialize, Default)]
#[serde(rename_all = "camelCase")]
struct RawHighlight {
    #[serde(default)]
    section: String,
    #[serde(default)]
    first: usize,
    #[serde(default)]
    stop: usize,
    #[serde(default)]
    words: String,
    #[serde(default)]
    chapter: String,
    #[serde(default)]
    page: usize,
    #[serde(default)]
    created_at: f64,
}

#[derive(Deserialize, Serialize, Default)]
#[serde(rename_all = "camelCase")]
struct RawBookData {
    #[serde(default)]
    hash: String,
    #[serde(default)]
    size: i64,
    #[serde(default)]
    path: String,
    #[serde(default)]
    title: String,
    #[serde(default)]
    authors: String,
    #[serde(default)]
    section: String,
    #[serde(default)]
    offset: usize,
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
    #[serde(default)]
    highlights: Vec<RawHighlight>,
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

/// 64-bit FNV-1a hash of a byte slice (matches `read_book_hash` byte-for-byte).
pub fn hash_bytes(bytes: &[u8]) -> String {
    const FNV_BASIS: u64 = 0xcbf2_9ce4_8422_2325;
    const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;
    let mut hash = FNV_BASIS;
    for &b in bytes {
        hash = (hash ^ u64::from(b)).wrapping_mul(FNV_PRIME);
    }
    format!("{hash:016x}")
}

/// 64-bit FNV-1a streaming file hash (matches Nim Azoth's `readHash` byte-for-byte).
pub fn read_book_hash(path: &Path) -> Result<(String, i64), String> {
    const FNV_BASIS: u64 = 0xcbf2_9ce4_8422_2325;
    const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;
    let mut file = File::open(path).map_err(|e| e.to_string())?;
    let mut hash = FNV_BASIS;
    let mut size: i64 = 0;
    let mut buf = vec![0u8; 64 * 1024];
    loop {
        let n = file.read(&mut buf).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        for &b in &buf[..n] {
            hash = (hash ^ u64::from(b)).wrapping_mul(FNV_PRIME);
        }
        size += n as i64;
    }
    Ok((format!("{hash:016x}"), size))
}

pub fn remove_book_data(dir: &Path, hash: &str) {
    if !is_valid_hash(hash) {
        return;
    }
    let path = dir.join(DATA_DIR).join("books").join(format!("{hash}.json"));
    let _ = fs::remove_file(path);
}

pub fn write_book_data(dir: &Path, data: &BookData) {
    if !is_valid_hash(&data.hash) {
        return;
    }
    let raw = RawBookData {
        hash: data.hash.clone(),
        size: data.size,
        path: data.path.clone(),
        title: data.title.clone(),
        authors: data.authors.clone(),
        section: data.section.clone(),
        offset: data.offset,
        progress: data.progress,
        page: data.page,
        pages: data.pages,
        chapter: data.chapter.clone(),
        added_at: data.added_at,
        opened_at: data.opened_at,
        finished_at: data.finished_at,
        highlights: data
            .highlights
            .iter()
            .map(|h| RawHighlight {
                section: h.section.clone(),
                first: h.first,
                stop: h.stop,
                words: h.words.clone(),
                chapter: h.chapter.clone(),
                page: h.page,
                created_at: h.created_at,
            })
            .collect(),
    };
    let path = dir
        .join(DATA_DIR)
        .join("books")
        .join(format!("{}.json", data.hash));
    if let Ok(mut json) = serde_json::to_string_pretty(&raw) {
        json.push('\n');
        let _ = write_atomic(&path, &json);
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
        let highlights = raw
            .highlights
            .into_iter()
            .filter(|h| h.first <= h.stop)
            .map(|h| Highlight {
                section: h.section,
                first: h.first,
                stop: h.stop,
                words: h.words,
                chapter: h.chapter,
                page: h.page,
                created_at: safe_time(h.created_at),
            })
            .collect();
        out.push(BookData {
            hash: raw.hash,
            size: raw.size,
            path: raw.path,
            title: raw.title,
            authors: raw.authors,
            section: raw.section,
            offset: raw.offset,
            progress,
            page: raw.page,
            pages: raw.pages,
            chapter: raw.chapter,
            added_at: safe_time(raw.added_at),
            opened_at: safe_time(raw.opened_at),
            finished_at: safe_time(raw.finished_at),
            highlights,
        });
    }
    out
}

pub fn read_folder(root: &Path) -> FolderListing {
    let mut notes = Vec::new();
    let mut books = Vec::new();
    let mut folders = Vec::new();
    walk_dir(root, "", &mut notes, &mut books, &mut folders);

    let created_ms = read_created(root);
    for note in &mut notes {
        if let Some(&ms) = created_ms.get(&note.key) {
            note.created = ms_to_unix(ms);
        }
    }

    let mut book_by_key: HashMap<String, usize> = HashMap::new();
    for (idx, book) in books.iter().enumerate() {
        book_by_key.insert(book.key.to_lowercase(), idx);
    }
    let mut loose_books = Vec::new();
    for data in read_book_data(root) {
        if let Some(&idx) = book_by_key.get(&data.path.to_lowercase())
            && books[idx].data.hash.is_empty()
        {
            if data.added_at > 0.0 {
                books[idx].created = data.added_at;
            }
            books[idx].data = data;
        } else {
            loose_books.push(data);
        }
    }

    let settings = read_settings(root);
    FolderListing {
        notes,
        books,
        loose_books,
        folders,
        settings,
        created_ms,
    }
}

/// Reads a note's text from disk when needed for the Home Continue card excerpt.
pub fn read_note_text(path: &Path) -> String {
    if path.as_os_str().is_empty() {
        return String::new();
    }
    fs::read_to_string(path).unwrap_or_default()
}
