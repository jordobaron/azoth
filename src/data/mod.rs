//! Workspace model, notes/books data structures, and Home page text formatting.

pub mod samples;
pub mod state;
pub mod store;

use std::collections::HashSet;
use std::path::{Path, PathBuf};

use chrono::{DateTime, Local, NaiveDate, TimeZone, Timelike};
use rune::TextEdit;

use self::state::{SavedTab, StateDb};

pub const RECENT_ROWS: usize = 4;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct NoteId(pub usize);

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct BookId(pub usize);

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum TabKind {
    Home,
    Note,
    Book,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Tab {
    Home(usize),
    Note(NoteId),
    Book(BookId),
}

impl Tab {
    pub fn key(self) -> String {
        match self {
            Self::Home(n) => format!("home:{n}"),
            Self::Note(NoteId(id)) => format!("note:{id}"),
            Self::Book(BookId(id)) => format!("book:{id}"),
        }
    }
}

#[derive(Clone, Debug)]
pub struct Note {
    pub id: NoteId,
    pub title: String,
    pub folder: String,
    pub key: String,
    #[allow(dead_code)]
    pub path: PathBuf,
    pub modified: f64,
    pub created: f64,
    /// Cached excerpt (or sample markdown text) for the Home Continue card.
    pub excerpt: Option<String>,
}

impl Note {
    pub fn where_of(&self) -> &str {
        if self.folder.is_empty() {
            "Notes"
        } else {
            &self.folder
        }
    }

    pub fn first_paragraph_text(&self) -> String {
        if let Some(raw) = &self.excerpt {
            return first_paragraph(raw);
        }
        first_paragraph(&store::read_note_text(&self.path))
    }
}

#[derive(Clone, Debug, Default)]
pub struct BookData {
    pub hash: String,
    pub path: String,
    pub title: String,
    pub authors: String,
    pub progress: f64,
    pub page: usize,
    pub pages: usize,
    pub chapter: String,
    pub added_at: f64,
    pub opened_at: f64,
    pub finished_at: f64,
}

impl BookData {
    pub fn reading(&self) -> bool {
        self.opened_at > 0.0 && self.finished_at <= 0.0
    }

    pub fn read_label(&self) -> String {
        let mut s = percent_text(self.progress);
        if self.pages > 0 {
            s.push_str(&format!(" · p. {} of {}", self.page, self.pages));
        }
        s
    }
}

#[derive(Clone, Debug)]
pub struct BookFile {
    pub id: BookId,
    pub title: String,
    pub folder: String,
    pub key: String,
    #[allow(dead_code)]
    pub path: PathBuf,
    pub created: f64,
    pub data: BookData,
}

impl BookFile {
    pub fn shown_title(&self) -> &str {
        if !self.data.title.is_empty() {
            &self.data.title
        } else {
            &self.title
        }
    }

    pub fn recent_at(&self) -> f64 {
        self.data.opened_at.max(self.created)
    }
}

#[derive(Clone, Debug)]
pub struct Settings {
    pub show_progress: bool,
    pub show_counts: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            show_progress: true,
            show_counts: true,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub enum Entry {
    Note(NoteId),
    Book(BookId),
}

pub struct Workspace {
    pub dir: String,
    pub folders: Vec<String>,
    pub state: StateDb,
    pub notes: Vec<Note>,
    pub books: Vec<BookFile>,
    pub subfolders: Vec<String>,
    pub expanded: HashSet<String>,
    pub tabs: Vec<Tab>,
    pub on_screen: Tab,
    pub last_opened: Option<Tab>,
    pub settings: Settings,
    pub sidebar_open: bool,
    pub search: TextEdit,
    pub recents_open: bool,
    pub new_menu_open: bool,
    /// Optional fixed clock (unix seconds) and hour override for deterministic scenes/tests.
    pub fixed_now: Option<f64>,
    pub fixed_hour: Option<u32>,
    next_home: usize,
}

impl Workspace {
    pub fn blank() -> Self {
        Self::empty(StateDb::memory())
    }

    /// Loads device state and the most recent folder off the UI thread.
    pub fn startup() -> Self {
        let state = StateDb::open_default();
        let folders = state.recent_folders();
        let mut ws = Self::empty(state);
        ws.folders = folders;
        if let Some(first) = ws.folders.first().cloned()
            && Path::new(&first).is_dir()
        {
            ws.open_folder(&first);
        }
        ws
    }

    pub fn empty(state: StateDb) -> Self {
        Self {
            dir: String::new(),
            folders: Vec::new(),
            state,
            notes: Vec::new(),
            books: Vec::new(),
            subfolders: Vec::new(),
            expanded: HashSet::new(),
            tabs: Vec::new(),
            on_screen: Tab::Home(0),
            last_opened: None,
            settings: Settings::default(),
            sidebar_open: true,
            search: TextEdit::default(),
            recents_open: false,
            new_menu_open: false,
            fixed_now: None,
            fixed_hour: None,
            next_home: 1,
        }
    }

    pub fn new_home_tab(&mut self) -> Tab {
        self.next_home += 1;
        Tab::Home(self.next_home)
    }

    pub fn open_folder(&mut self, dir: &str) {
        let path = PathBuf::from(dir);
        let normalized = path
            .canonicalize()
            .ok()
            .map(strip_windows_verbatim)
            .unwrap_or(path)
            .to_string_lossy()
            .into_owned();
        let listing = store::read_folder(Path::new(&normalized));
        self.dir = normalized.clone();
        self.notes = listing.notes;
        self.books = listing.books;
        self.subfolders = listing.folders;
        self.settings = listing.settings;
        self.expanded.clear();
        self.search = TextEdit::default();
        self.recents_open = false;
        self.new_menu_open = false;

        self.folders.retain(|f| f != &normalized);
        self.folders.insert(0, normalized.clone());
        self.state.touch_folder(&normalized);

        let home = self.new_home_tab();
        self.tabs = vec![home];
        self.on_screen = home;
        self.last_opened = None;

        if let Some(saved) = self.state.saved_tabs(&normalized) {
            self.last_opened = self.resolve_saved_tab(&saved.last);
        }
    }

    fn resolve_saved_tab(&self, saved: &SavedTab) -> Option<Tab> {
        match saved.kind {
            TabKind::Home => None,
            TabKind::Note => self
                .notes
                .iter()
                .find(|n| n.key.eq_ignore_ascii_case(&saved.key))
                .map(|n| Tab::Note(n.id)),
            TabKind::Book => self
                .books
                .iter()
                .find(|b| b.key.eq_ignore_ascii_case(&saved.key))
                .map(|b| Tab::Book(b.id)),
        }
    }

    pub fn forget_folder(&mut self, dir: &str) {
        if dir == self.dir {
            return;
        }
        self.folders.retain(|f| f != dir);
        self.state.forget_folder(dir);
    }

    pub fn open_home_tab(&mut self) {
        if self.dir.is_empty() {
            return;
        }
        let tab = self.new_home_tab();
        let idx = self
            .tabs
            .iter()
            .position(|&t| t == self.on_screen)
            .map_or(self.tabs.len(), |i| i + 1);
        self.tabs.insert(idx, tab);
        self.on_screen = tab;
    }

    pub fn select_tab(&mut self, tab: Tab) {
        if self.tabs.contains(&tab) {
            self.on_screen = tab;
        }
    }

    pub fn close_tab(&mut self, tab: Tab) {
        let Some(idx) = self.tabs.iter().position(|&t| t == tab) else {
            return;
        };
        self.tabs.remove(idx);
        if self.tabs.is_empty() {
            let home = self.new_home_tab();
            self.tabs.push(home);
        }
        if self.on_screen == tab {
            let next = idx.min(self.tabs.len() - 1);
            self.on_screen = self.tabs[next];
        }
    }

    pub fn cycle_tab(&mut self, step: isize) {
        if self.tabs.is_empty() {
            return;
        }
        let cur = self
            .tabs
            .iter()
            .position(|&t| t == self.on_screen)
            .unwrap_or(0) as isize;
        let n = self.tabs.len() as isize;
        let next = (cur + step).rem_euclid(n) as usize;
        self.on_screen = self.tabs[next];
    }

    pub fn toggle_folder(&mut self, folder: &str) {
        if !self.expanded.remove(folder) {
            self.expanded.insert(folder.to_string());
        }
    }

    pub fn close_popovers(&mut self) {
        self.recents_open = false;
        self.new_menu_open = false;
    }

    pub fn note(&self, id: NoteId) -> Option<&Note> {
        self.notes.iter().find(|n| n.id == id)
    }

    pub fn book(&self, id: BookId) -> Option<&BookFile> {
        self.books.iter().find(|b| b.id == id)
    }

    pub fn now_unix(&self) -> f64 {
        self.fixed_now.unwrap_or_else(|| {
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_secs_f64())
                .unwrap_or(0.0)
        })
    }

    pub fn current_hour(&self) -> u32 {
        self.fixed_hour.unwrap_or_else(|| Local::now().hour())
    }

    /// The note or book opened last, or before the first open, the newer of
    /// the book read last and the note changed last.
    pub fn continue_tab(&self) -> Option<Tab> {
        if let Some(tab) = self.last_opened {
            match tab {
                Tab::Note(id) if self.note(id).is_some() => return Some(tab),
                Tab::Book(id) if self.book(id).is_some() => return Some(tab),
                _ => {}
            }
        }
        let mut newest = 0.0_f64;
        let mut best = None;
        for book in &self.books {
            if book.data.opened_at > newest {
                newest = book.data.opened_at;
                best = Some(Tab::Book(book.id));
            }
        }
        for note in &self.notes {
            if note.modified > newest {
                newest = note.modified;
                best = Some(Tab::Note(note.id));
            }
        }
        best
    }

    pub fn recent_notes(&self) -> Vec<&Note> {
        let mut list: Vec<&Note> = self.notes.iter().collect();
        list.sort_by(|a, b| b.modified.total_cmp(&a.modified));
        list.truncate(RECENT_ROWS);
        list
    }

    pub fn recent_books(&self) -> Vec<&BookFile> {
        let mut list: Vec<&BookFile> = self.books.iter().collect();
        list.sort_by(|a, b| b.recent_at().total_cmp(&a.recent_at()));
        list.truncate(RECENT_ROWS);
        list
    }

    pub fn searching(&self) -> bool {
        !self.search.text.trim().is_empty()
    }

    pub fn folders_in(&self, parent: &str) -> Vec<&str> {
        let mut out: Vec<&str> = self
            .subfolders
            .iter()
            .filter(|f| parent_folder(f) == parent)
            .map(String::as_str)
            .collect();
        out.sort_by_key(|a| a.to_lowercase());
        out
    }

    pub fn entries_in(&self, folder: &str) -> Vec<Entry> {
        let mut items: Vec<(f64, Entry)> = Vec::new();
        for note in &self.notes {
            if note.folder == folder {
                items.push((note.created, Entry::Note(note.id)));
            }
        }
        for book in &self.books {
            if book.folder == folder {
                items.push((book.created, Entry::Book(book.id)));
            }
        }
        items.sort_by(|a, b| b.0.total_cmp(&a.0));
        items.into_iter().map(|(_, e)| e).collect()
    }

    pub fn search_entries(&self) -> Vec<Entry> {
        let needle = self.search.text.trim().to_lowercase();
        if needle.is_empty() {
            return Vec::new();
        }
        let mut items: Vec<(f64, Entry)> = Vec::new();
        for note in &self.notes {
            if note.title.to_lowercase().contains(&needle)
                || note.folder.to_lowercase().contains(&needle)
            {
                items.push((note.created, Entry::Note(note.id)));
            }
        }
        for book in &self.books {
            if book.title.to_lowercase().contains(&needle)
                || book.shown_title().to_lowercase().contains(&needle)
                || book.data.authors.to_lowercase().contains(&needle)
                || book.folder.to_lowercase().contains(&needle)
            {
                items.push((book.created, Entry::Book(book.id)));
            }
        }
        items.sort_by(|a, b| b.0.total_cmp(&a.0));
        items.into_iter().map(|(_, e)| e).collect()
    }

    pub fn count_inside(&self, folder: &str) -> usize {
        let notes = self
            .notes
            .iter()
            .filter(|n| is_inside(&n.folder, folder))
            .count();
        let books = self
            .books
            .iter()
            .filter(|b| is_inside(&b.folder, folder))
            .count();
        notes + books
    }
}

fn strip_windows_verbatim(path: PathBuf) -> PathBuf {
    let s = path.to_string_lossy();
    if let Some(rest) = s.strip_prefix(r"\\?\") {
        PathBuf::from(rest)
    } else {
        path
    }
}

pub fn parent_folder(folder: &str) -> &str {
    match folder.rfind('/') {
        Some(i) => &folder[..i],
        None => "",
    }
}

pub fn folder_leaf(folder: &str) -> &str {
    match folder.rfind('/') {
        Some(i) => &folder[i + 1..],
        None => folder,
    }
}

pub fn is_inside(folder: &str, parent: &str) -> bool {
    if parent.is_empty() || folder == parent {
        return true;
    }
    folder
        .strip_prefix(parent)
        .is_some_and(|rest| rest.starts_with('/'))
}

pub fn folder_name(path: &str) -> String {
    let trimmed = path.trim_end_matches(['/', '\\']);
    Path::new(trimmed)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| path.to_string())
}

pub fn short_path(path: &str) -> String {
    let home = state::home_dir();
    let home_str = home.to_string_lossy();
    let home_trimmed = home_str.trim_end_matches(['/', '\\']);
    if home_trimmed.is_empty() {
        return path.to_string();
    }
    if path == home_trimmed {
        "~".to_string()
    } else if let Some(rest) = path.strip_prefix(home_trimmed)
        && (rest.starts_with('/') || rest.starts_with('\\'))
    {
        format!("~{rest}")
    } else {
        path.to_string()
    }
}

pub fn percent_text(progress: f64) -> String {
    format!("{}%", (progress.clamp(0.0, 1.0) * 100.0).round() as i64)
}

fn plural(count: i64, noun: &str) -> String {
    if count == 1 {
        format!("{count} {noun}")
    } else {
        format!("{count} {noun}s")
    }
}

fn local_datetime(unix: f64) -> DateTime<Local> {
    let secs = unix.floor() as i64;
    let nanos = ((unix - unix.floor()) * 1e9).clamp(0.0, 999_999_999.0) as u32;
    Local
        .timestamp_opt(secs, nanos)
        .single()
        .unwrap_or_else(Local::now)
}

fn days_between(time_dt: DateTime<Local>, now_dt: DateTime<Local>) -> i64 {
    let a: NaiveDate = time_dt.date_naive();
    let b: NaiveDate = now_dt.date_naive();
    (b - a).num_days()
}

/// Formats relative elapsed time identically to Nim Azoth's `timeAgo`.
pub fn time_ago(time_unix: f64, now_unix: f64, short: bool) -> String {
    let age_secs = (now_unix - time_unix).max(0.0);
    let mins = (age_secs / 60.0).floor() as i64;
    let hours = (age_secs / 3600.0).floor() as i64;
    let time_dt = local_datetime(time_unix);
    let now_dt = local_datetime(now_unix);
    let days = days_between(time_dt, now_dt);

    if mins < 1 {
        "Just now".to_string()
    } else if hours < 1 {
        format!("{mins} min ago")
    } else if days == 0 {
        if short {
            format!("{hours}h ago")
        } else {
            format!("{} ago", plural(hours, "hour"))
        }
    } else if days == 1 {
        "Yesterday".to_string()
    } else if days < 7 {
        format!("{days} days ago")
    } else if days < 14 {
        "Last week".to_string()
    } else if days < 31 {
        format!("{} ago", plural(days / 7, "week"))
    } else if time_dt.format("%Y").to_string() == now_dt.format("%Y").to_string() {
        time_dt.format("%b %-d").to_string()
    } else {
        time_dt.format("%b %-d, %Y").to_string()
    }
}

pub fn in_sentence(ago: &str) -> String {
    match ago {
        "Just now" | "Yesterday" | "Last week" => ago.to_ascii_lowercase(),
        _ => ago.to_string(),
    }
}

fn fence_of(line: &str) -> &str {
    let trimmed = line.trim_start();
    for mark in *b"`~" {
        let n = trimmed.bytes().take_while(|&b| b == mark).count();
        if n >= 3 && !(mark == b'`' && trimmed[n..].contains('`')) {
            return &trimmed[..n];
        }
    }
    ""
}

fn is_prose(line: &str) -> bool {
    !line.is_empty()
        && !line.starts_with('#')
        && !line.starts_with("![")
        && fence_of(line).is_empty()
}

fn without_task_box(item: &str) -> &str {
    let bytes = item.as_bytes();
    if bytes.len() >= 3
        && bytes[0] == b'['
        && matches!(bytes[1], b' ' | b'x' | b'X')
        && bytes[2] == b']'
        && (bytes.len() == 3 || bytes[3] == b' ')
    {
        item[3..].trim_start()
    } else {
        item
    }
}

fn plain_text(line: &str) -> String {
    let mut out = String::with_capacity(line.len());
    let bytes = line.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if matches!(bytes[i], b'`' | b'*') {
            i += 1;
            continue;
        }
        if line[i..].starts_with("[[") || line[i..].starts_with("]]") {
            i += 2;
            continue;
        }
        if bytes[i] == b']'
            && line[i..].starts_with("](")
            && let Some(rel) = line[i..].find(')')
        {
            i += rel + 1;
            continue;
        }
        if bytes[i] != b'['
            && let Some(ch) = line[i..].chars().next()
        {
            out.push(ch);
            i += ch.len_utf8();
            continue;
        }
        i += 1;
    }
    out
}

/// First paragraph of Markdown prose as plain text on one line.
pub fn first_paragraph(text: &str) -> String {
    let mut out = String::new();
    let mut in_code = false;
    for line in text.lines() {
        let s = line.trim();
        if !fence_of(s).is_empty() {
            in_code = !in_code;
        }
        if in_code || !is_prose(s) {
            if !out.is_empty() {
                break;
            }
            continue;
        }
        if !out.is_empty() {
            out.push(' ');
        }
        let cleaned = s.trim_start_matches(['-', '*', '>', ' ']);
        out.push_str(&plain_text(without_task_box(cleaned)));
    }
    out
}

fn roman_value(s: &str) -> Option<u32> {
    if s.is_empty() {
        return None;
    }
    let val = |c: char| -> Option<i32> {
        match c.to_ascii_uppercase() {
            'I' => Some(1),
            'V' => Some(5),
            'X' => Some(10),
            'L' => Some(50),
            'C' => Some(100),
            'D' => Some(500),
            'M' => Some(1000),
            _ => None,
        }
    };
    let nums: Vec<i32> = s.chars().map(val).collect::<Option<Vec<_>>>()?;
    let mut total = 0_i32;
    for i in 0..nums.len() {
        if i + 1 < nums.len() && nums[i] < nums[i + 1] {
            total -= nums[i];
        } else {
            total += nums[i];
        }
    }
    (total > 0).then_some(total as u32)
}

/// Splits a leading chapter number (`"1. Loomings"`, `"I: Loomings"`, `"Chapter 1: Loomings"`).
pub fn numbered(title: &str) -> (String, String) {
    let mut words: Vec<&str> = title.split_whitespace().collect();
    if words.len() > 1 && words[0].eq_ignore_ascii_case("chapter") {
        words.remove(0);
    }
    if words.len() < 2 {
        return (String::new(), title.to_string());
    }
    let trimmed = words[0].trim_end_matches(['.', ':', ')']);
    let marked = trimmed.len() < words[0].len();
    if !trimmed.is_empty() && trimmed.chars().all(|c| c.is_ascii_digit()) {
        return (trimmed.to_string(), words[1..].join(" "));
    }
    if marked && let Some(num) = roman_value(trimmed) {
        return (num.to_string(), words[1..].join(" "));
    }
    (String::new(), title.to_string())
}

/// `"Chapter 1 · Loomings"` from `"I: Loomings"`.
pub fn chapter_line(chapter: &str) -> String {
    let (num, rest) = numbered(chapter);
    if num.is_empty() {
        chapter.to_string()
    } else {
        format!("Chapter {num} · {rest}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_chapter_numbers() {
        assert_eq!(chapter_line("I: Loomings"), "Chapter 1 · Loomings");
        assert_eq!(chapter_line("IV. Dawn"), "Chapter 4 · Dawn");
        assert_eq!(
            chapter_line("XLII: The Whiteness of the Whale"),
            "Chapter 42 · The Whiteness of the Whale"
        );
        assert_eq!(chapter_line("1. Loomings"), "Chapter 1 · Loomings");
        assert_eq!(chapter_line("Chapter 12: Dawn"), "Chapter 12 · Dawn");
        assert_eq!(chapter_line("Epilogue"), "Epilogue");
    }

    #[test]
    fn extracts_first_paragraph() {
        let md = "# Title\n\n```rust\nlet x = 1;\n```\n\n![](img.png)\n\n- [ ] Read **Moby-Dick** and [notes](a.md) with `code`.\nSecond line.\n\nAnother paragraph.";
        assert_eq!(
            first_paragraph(md),
            "Read Moby-Dick and notes with code. Second line."
        );
    }

    #[test]
    fn formats_relative_times() {
        let now = 1_760_000_000.0;
        assert_eq!(time_ago(now - 20.0, now, false), "Just now");
        assert_eq!(time_ago(now - 600.0, now, false), "10 min ago");
        assert_eq!(time_ago(now - 7200.0, now, false), "2 hours ago");
        assert_eq!(time_ago(now - 7200.0, now, true), "2h ago");
        assert_eq!(in_sentence("Just now"), "just now");
        assert_eq!(in_sentence("Yesterday"), "yesterday");
        assert_eq!(in_sentence("2 hours ago"), "2 hours ago");
    }
}
