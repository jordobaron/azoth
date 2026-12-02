//! Workspace model, notes/books data structures, note persistence, and Home formatting.

pub mod links;
pub mod samples;
pub mod state;
pub mod store;

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant, SystemTime};

use chrono::{DateTime, Local, NaiveDate, TimeZone, Timelike};
use rune::TextEdit;

use crate::book::epub::EpubBook;
use crate::book::reader::{BookReader, Position, ReaderLayoutSettings};

use self::links::{
    BookPlace, WIKI_SCHEME, book_target, link_targets, opens_outside, parts_of, path_of, place_in,
    resolved,
};
use self::state::{SavedTab, SavedTabs, StateDb};

pub const RECENT_ROWS: usize = 4;
pub const SAVE_DELAY: Duration = Duration::from_secs(1);
pub const SAVE_TRIES: usize = 3;
pub const READING_WIDTH: f32 = 900.0;
pub const WIDE_READING_WIDTH: f32 = 1300.0;
pub const BODY_SIZE: f32 = 16.0;
pub const BODY_LINE_HEIGHT: f32 = 1.7;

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

impl TabKind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Home => "home",
            Self::Note => "note",
            Self::Book => "book",
        }
    }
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

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum EditorWidth {
    #[default]
    Normal,
    Wide,
    Full,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum BookSize {
    Small,
    #[default]
    Medium,
    Large,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum BookWidth {
    Narrow,
    #[default]
    Normal,
    Wide,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum BookSpacing {
    Tight,
    #[default]
    Normal,
    Loose,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum ReaderPanel {
    #[default]
    None,
    Contents,
    Notes,
    Display,
}

#[derive(Clone, Debug)]
pub struct Note {
    pub id: NoteId,
    pub title: String,
    pub folder: String,
    pub key: String,
    pub path: PathBuf,
    pub modified: f64,
    pub modified_time: Option<SystemTime>,
    pub created: f64,
    /// Cached excerpt (or sample markdown text) for the Home Continue card.
    pub excerpt: Option<String>,
    /// Live body text, selection, and undo history while open.
    pub body_edit: TextEdit,
    /// Live title text while editing.
    pub title_edit: TextEdit,
    pub loaded: bool,
    pub dirty: bool,
    pub edited_at: Option<Instant>,
    pub failures: usize,
    pub error: String,
}

impl Note {
    #[allow(clippy::too_many_arguments)]
    pub fn new_unloaded(
        id: NoteId,
        title: String,
        folder: String,
        key: String,
        path: PathBuf,
        modified: f64,
        modified_time: Option<SystemTime>,
        created: f64,
    ) -> Self {
        let title_edit = TextEdit::new(title.clone());
        Self {
            id,
            title,
            folder,
            key,
            path,
            modified,
            modified_time,
            created,
            excerpt: None,
            body_edit: TextEdit::default(),
            title_edit,
            loaded: false,
            dirty: false,
            edited_at: None,
            failures: 0,
            error: String::new(),
        }
    }

    pub fn new_loaded(
        id: NoteId,
        title: String,
        folder: String,
        body: String,
        modified: f64,
        created: f64,
    ) -> Self {
        let key = store::join_folder(&folder, &title);
        let mut body_edit = TextEdit::new(body);
        body_edit.set_caret(0);
        let title_edit = TextEdit::new(title.clone());
        Self {
            id,
            title,
            folder,
            key,
            path: PathBuf::new(),
            modified,
            modified_time: None,
            created,
            excerpt: None,
            body_edit,
            title_edit,
            loaded: true,
            dirty: false,
            edited_at: None,
            failures: 0,
            error: String::new(),
        }
    }

    pub fn where_of(&self) -> &str {
        if self.folder.is_empty() {
            "Notes"
        } else {
            &self.folder
        }
    }

    pub fn first_paragraph_text(&self) -> String {
        if self.loaded {
            return first_paragraph(&self.body_edit.text);
        }
        if let Some(raw) = &self.excerpt {
            return first_paragraph(raw);
        }
        first_paragraph(&store::read_note_text(&self.path))
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Highlight {
    pub section: String,
    pub first: usize,
    pub stop: usize,
    pub words: String,
    pub chapter: String,
    pub page: usize,
    pub created_at: f64,
}

#[derive(Clone, Debug, Default)]
pub struct BookData {
    pub hash: String,
    pub size: i64,
    pub path: String,
    pub title: String,
    pub authors: String,
    pub section: String,
    pub offset: usize,
    pub progress: f64,
    pub page: usize,
    pub pages: usize,
    pub chapter: String,
    pub added_at: f64,
    pub opened_at: f64,
    pub finished_at: f64,
    pub highlights: Vec<Highlight>,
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
    pub font_size: f32,
    pub line_height: f32,
    pub typeface: String,
    pub show_title: bool,
    pub width: EditorWidth,
    pub book_size: BookSize,
    pub book_width: BookWidth,
    pub book_spacing: BookSpacing,
    pub show_highlights: bool,
    pub show_progress: bool,
    pub show_counts: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            font_size: BODY_SIZE,
            line_height: BODY_LINE_HEIGHT,
            typeface: String::new(),
            show_title: true,
            width: EditorWidth::Normal,
            book_size: BookSize::Medium,
            book_width: BookWidth::Normal,
            book_spacing: BookSpacing::Normal,
            show_highlights: true,
            show_progress: true,
            show_counts: true,
        }
    }
}

impl Settings {
    pub fn text_scale(&self) -> f32 {
        self.font_size / BODY_SIZE
    }

    pub fn reading_max_width(&self) -> Option<f32> {
        match self.width {
            EditorWidth::Normal => Some(READING_WIDTH),
            EditorWidth::Wide => Some(WIDE_READING_WIDTH),
            EditorWidth::Full => None,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub enum Entry {
    Note(NoteId),
    Book(BookId),
}

#[derive(Clone, Debug, Default)]
pub struct LinkList {
    pub slash: Option<usize>,
    pub query: String,
    pub notes: Vec<NoteId>,
    pub chosen: usize,
    pub closed: Option<usize>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FocusTarget {
    Title(NoteId),
    Body(NoteId, usize),
}

pub struct Workspace {
    pub dir: String,
    pub folders: Vec<String>,
    pub state: StateDb,
    pub notes: Vec<Note>,
    pub books: Vec<BookFile>,
    pub readers: HashMap<BookId, RefCell<BookReader>>,
    pub book_failures: HashMap<BookId, String>,
    pub loose_books: Vec<BookData>,
    pub reader_panel: ReaderPanel,
    pub mark_menu: Option<(usize, [f32; 2])>,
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
    pub title_editing: Option<NoteId>,
    pub link_picker: LinkList,
    pub pending_focus: Option<FocusTarget>,
    pub hovered_link: Option<String>,
    /// Freezes markup reveal at the previous selection while clicking a link/task.
    pub freeze_reveal: Option<(usize, usize)>,
    /// Last non-pressing selection of the active body field, used to freeze on link press.
    pub last_body_sel: (usize, usize),
    /// Optional fixed clock (unix seconds) and hour override for deterministic scenes/tests.
    pub fixed_now: Option<f64>,
    pub fixed_hour: Option<u32>,
    next_home: usize,
    next_note_id: usize,
    shown_note: Option<NoteId>,
    created_map: BTreeMap<String, i64>,
    saved_tabs: Option<SavedTabs>,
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
            readers: HashMap::new(),
            book_failures: HashMap::new(),
            loose_books: Vec::new(),
            reader_panel: ReaderPanel::None,
            mark_menu: None,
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
            title_editing: None,
            link_picker: LinkList::default(),
            pending_focus: None,
            hovered_link: None,
            freeze_reveal: None,
            last_body_sel: (0, 0),
            fixed_now: None,
            fixed_hour: None,
            next_home: 1,
            next_note_id: 0,
            shown_note: None,
            created_map: BTreeMap::new(),
            saved_tabs: None,
        }
    }

    pub fn new_home_tab(&mut self) -> Tab {
        self.next_home += 1;
        Tab::Home(self.next_home)
    }

    pub fn current_note(&self) -> Option<NoteId> {
        match self.on_screen {
            Tab::Note(id) => Some(id),
            _ => None,
        }
    }

    pub fn current_book(&self) -> Option<BookId> {
        match self.on_screen {
            Tab::Book(id) => Some(id),
            _ => None,
        }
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
        if !Path::new(&normalized).is_dir() {
            self.forget_folder(&normalized);
            return;
        }
        self.save_all();

        let saved = self.state.saved_tabs(&normalized);
        self.state.touch_folder(&normalized);

        let listing = store::read_folder(Path::new(&normalized));
        self.dir = normalized.clone();
        self.notes = listing.notes;
        self.next_note_id = self.notes.len();
        self.books = listing.books;
        self.readers.clear();
        self.book_failures.clear();
        self.loose_books = listing.loose_books;
        self.reader_panel = ReaderPanel::None;
        self.mark_menu = None;
        self.subfolders = listing.folders;
        self.settings = listing.settings;
        self.created_map = listing.created_ms;
        self.keep_created();
        self.expanded.clear();
        self.search = TextEdit::default();
        self.recents_open = false;
        self.new_menu_open = false;
        self.title_editing = None;
        self.shown_note = None;
        self.link_picker = LinkList::default();
        self.pending_focus = None;
        self.hovered_link = None;
        self.freeze_reveal = None;

        self.folders.retain(|f| f != &normalized);
        self.folders.insert(0, normalized.clone());

        let home = self.new_home_tab();
        self.tabs = vec![home];
        self.on_screen = home;
        self.last_opened = None;

        if let Some(saved) = saved {
            self.restore_tabs(&saved);
        }
        if let Some(id) = self.current_note() {
            let folder = self.note(id).map(|n| n.folder.clone()).unwrap_or_default();
            self.reveal(&folder);
            self.show_current();
        } else if let Some(id) = self.current_book() {
            let folder = self.book(id).map(|b| b.folder.clone()).unwrap_or_default();
            self.reveal(&folder);
            self.ensure_reader(id);
        }
        let now_tabs = self.tabs_now();
        self.state.save_tabs(&self.dir, &now_tabs);
        self.saved_tabs = Some(now_tabs);
    }

    fn restore_tabs(&mut self, saved: &SavedTabs) {
        let mut restored = Vec::new();
        for tab in &saved.tabs {
            match tab.kind {
                TabKind::Home => restored.push(self.new_home_tab()),
                TabKind::Note | TabKind::Book => {
                    if let Some(t) = self.resolve_saved_tab(tab)
                        && !restored.contains(&t)
                    {
                        restored.push(t);
                    }
                }
            }
        }
        if !restored.is_empty() {
            self.tabs = restored;
            let active = match saved.current.kind {
                TabKind::Home => self.tabs.iter().copied().find(|t| matches!(t, Tab::Home(_))),
                TabKind::Note | TabKind::Book => self
                    .resolve_saved_tab(&saved.current)
                    .filter(|t| self.tabs.contains(t)),
            };
            let chosen = active.unwrap_or(self.tabs[0]);
            self.put_on_screen(chosen);
        }
        if let Some(last) = self.resolve_saved_tab(&saved.last) {
            self.last_opened = Some(last);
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

    pub fn reveal(&mut self, folder: &str) {
        let mut at = folder;
        while !at.is_empty() {
            self.expanded.insert(at.to_string());
            at = parent_folder(at);
        }
    }

    fn put_on_screen(&mut self, tab: Tab) {
        if let Some(editing) = self.title_editing
            && tab != Tab::Note(editing)
        {
            self.end_title_edit(editing);
        }
        self.on_screen = tab;
        if !matches!(tab, Tab::Home(_)) {
            self.last_opened = Some(tab);
        }
        self.link_picker = LinkList::default();
        self.hovered_link = None;
        self.freeze_reveal = None;
        self.mark_menu = None;
        if let Tab::Book(id) = tab {
            self.ensure_reader(id);
        }
        self.show_current();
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
        self.put_on_screen(tab);
        self.save_tabs();
    }

    pub fn open_note(&mut self, id: NoteId) {
        if self.note(id).is_none() {
            return;
        }
        let tab = Tab::Note(id);
        if !self.tabs.contains(&tab) {
            if let Some(idx) = self.tabs.iter().position(|&t| t == self.on_screen) {
                if matches!(self.on_screen, Tab::Home(_)) {
                    self.tabs[idx] = tab;
                } else {
                    self.tabs.insert(idx + 1, tab);
                }
            } else {
                self.tabs.push(tab);
            }
        }
        let folder = self.note(id).map(|n| n.folder.clone()).unwrap_or_default();
        self.reveal(&folder);
        self.put_on_screen(tab);
        self.save_tabs();
    }

    pub fn select_tab(&mut self, tab: Tab) {
        if self.tabs.contains(&tab) {
            self.put_on_screen(tab);
            self.save_tabs();
        }
    }

    pub fn close_tab(&mut self, tab: Tab) {
        let Some(idx) = self.tabs.iter().position(|&t| t == tab) else {
            return;
        };
        if let Tab::Note(id) = tab
            && let Some(pos) = self.find_note_index(id)
            && self.is_unsaved(pos)
        {
            self.save_now(pos, false);
        }
        if let Tab::Book(id) = tab {
            self.save_book_place(id);
            self.readers.remove(&id);
            self.book_failures.remove(&id);
            self.mark_menu = None;
        }
        self.tabs.remove(idx);
        if let Tab::Note(id) = tab
            && let Some(note) = self.note_mut(id)
        {
            store::unload_note(note);
        }
        if self.tabs.is_empty() {
            let home = self.new_home_tab();
            self.tabs.push(home);
        }
        if self.on_screen == tab {
            let next = idx.min(self.tabs.len() - 1);
            let target = self.tabs[next];
            self.put_on_screen(target);
        }
        self.save_tabs();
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
        let target = self.tabs[next];
        self.put_on_screen(target);
        self.save_tabs();
    }

    pub fn show_current(&mut self) {
        let Some(id) = self.current_note() else {
            self.shown_note = None;
            return;
        };
        let Some(pos) = self.find_note_index(id) else {
            self.shown_note = None;
            return;
        };
        if self.shown_note == Some(id)
            && (self.notes[pos].loaded || !self.notes[pos].error.is_empty())
        {
            return;
        }
        self.shown_note = Some(id);
        if self.notes[pos].dirty || self.notes[pos].path.as_os_str().is_empty() {
            return;
        }
        if !self.notes[pos].loaded || store::changed_outside(&self.notes[pos]) {
            self.read_note(pos);
        }
    }

    fn read_note(&mut self, pos: usize) {
        if let Err(err) = store::load_note(&mut self.notes[pos]) {
            self.notes[pos].error = err;
        }
    }

    fn keep_created(&mut self) {
        if self.dir.is_empty() {
            return;
        }
        let mut times = BTreeMap::new();
        for note in &mut self.notes {
            let ms = store::unix_to_ms(note.created);
            times.insert(note.key.clone(), ms);
            note.created = store::ms_to_unix(ms);
        }
        if times == self.created_map {
            return;
        }
        store::write_created(Path::new(&self.dir), &times);
        self.created_map = times;
    }

    fn is_unsaved(&self, pos: usize) -> bool {
        self.notes[pos].dirty || self.title_editing == Some(self.notes[pos].id)
    }

    fn save_now(&mut self, pos: usize, keep_name: bool) -> bool {
        if self.dir.is_empty() {
            self.notes[pos].dirty = false;
            return false;
        }
        if !self.notes[pos].loaded {
            self.read_note(pos);
        }
        if !self.notes[pos].loaded {
            self.notes[pos].failures = SAVE_TRIES;
            return true;
        }
        if store::changed_outside(&self.notes[pos]) {
            self.keep_both(pos);
            return true;
        }
        let rename = !keep_name || self.notes[pos].path.as_os_str().is_empty();
        let mut ui_changed = false;
        if rename {
            let id = self.notes[pos].id;
            if self.title_editing == Some(id) {
                self.title_editing = None;
            }
            let folder = self.notes[pos].folder.clone();
            let safe = store::file_title(&self.notes[pos].title);
            let unique = store::unique_title(&self.notes, &safe, id, &folder);
            if self.notes[pos].title != unique {
                self.notes[pos].title = unique.clone();
                self.notes[pos].title_edit.replace_text(unique);
                ui_changed = true;
            }
        }
        let before = self.notes[pos]
            .path
            .file_stem()
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_default();
        let dir = PathBuf::from(&self.dir);
        let res = if rename {
            store::save_note(&mut self.notes[pos], &dir)
        } else {
            store::save_note_text(&mut self.notes[pos])
        };
        match res {
            Ok(()) => {
                if !self.notes[pos].error.is_empty() {
                    ui_changed = true;
                }
                self.notes[pos].failures = 0;
                self.notes[pos].error.clear();
                self.notes[pos].edited_at = None;
                if rename && !before.is_empty() && before != self.notes[pos].title {
                    self.keep_created();
                }
            }
            Err(err) => {
                self.notes[pos].failures += 1;
                if self.notes[pos].failures >= SAVE_TRIES {
                    self.notes[pos].error = err;
                    ui_changed = true;
                } else {
                    self.notes[pos].edited_at = Some(Instant::now());
                }
            }
        }
        ui_changed
    }

    fn keep_both(&mut self, pos: usize) {
        let orig_id = self.notes[pos].id;
        if self.title_editing == Some(orig_id) {
            self.title_editing = None;
        }
        let mine = self.notes[pos].body_edit.text.clone();
        let folder = self.notes[pos].folder.clone();
        let new_id = NoteId(self.next_note_id);
        self.next_note_id += 1;
        let now = self.now_unix();
        let base_conflict = store::file_title(&format!("{} (conflict)", self.notes[pos].title));
        let conflict_title = store::unique_title(&self.notes, &base_conflict, new_id, &folder);

        if let Some(stem) = self.notes[pos]
            .path
            .file_stem()
            .map(|s| s.to_string_lossy().into_owned())
        {
            self.notes[pos].title = stem.clone();
            self.notes[pos].key = store::join_folder(&self.notes[pos].folder, &stem);
            self.notes[pos].title_edit.replace_text(stem);
        }
        self.notes[pos].dirty = false;
        self.notes[pos].edited_at = None;
        self.read_note(pos);

        let mut conflict = Note::new_loaded(new_id, conflict_title, folder, mine, now, now);
        conflict.dirty = true;
        self.notes.push(conflict);
        let new_pos = self.notes.len() - 1;
        self.save_now(new_pos, false);
        self.keep_created();

        let tab_pos = self
            .tabs
            .iter()
            .position(|&t| t == Tab::Note(orig_id))
            .map_or(self.tabs.len(), |i| i + 1);
        self.tabs.insert(tab_pos, Tab::Note(new_id));
    }

    pub fn end_title_edit(&mut self, id: NoteId) {
        if self.title_editing != Some(id) {
            return;
        }
        self.title_editing = None;
        if let Some(pos) = self.find_note_index(id) {
            self.save_now(pos, false);
            self.save_tabs();
        }
    }

    fn saved_tab_of(&self, tab: Tab) -> SavedTab {
        match tab {
            Tab::Home(_) => SavedTab {
                kind: TabKind::Home,
                key: String::new(),
            },
            Tab::Note(id) => SavedTab {
                kind: TabKind::Note,
                key: self.note(id).map(|n| n.key.clone()).unwrap_or_default(),
            },
            Tab::Book(id) => SavedTab {
                kind: TabKind::Book,
                key: self.book(id).map(|b| b.key.clone()).unwrap_or_default(),
            },
        }
    }

    fn tabs_now(&self) -> SavedTabs {
        SavedTabs {
            tabs: self.tabs.iter().map(|&t| self.saved_tab_of(t)).collect(),
            current: self.saved_tab_of(self.on_screen),
            last: self
                .last_opened
                .map(|t| self.saved_tab_of(t))
                .unwrap_or(SavedTab {
                    kind: TabKind::Home,
                    key: String::new(),
                }),
        }
    }

    pub fn save_tabs(&mut self) {
        if self.dir.is_empty() {
            return;
        }
        for &tab in &self.tabs {
            if let Tab::Note(id) = tab
                && let Some(pos) = self.find_note_index(id)
                && self.is_unsaved(pos)
            {
                return;
            }
        }
        let now = self.tabs_now();
        if self.saved_tabs.as_ref() != Some(&now) {
            self.state.save_tabs(&self.dir, &now);
            self.saved_tabs = Some(now);
        }
    }

    /// Saves notes whose last edit is at least `SAVE_DELAY` old. Returns `true`
    /// only if visible UI state changed (so resting windows do zero work).
    pub fn save_due(&mut self) -> bool {
        self.save_due_at(Instant::now())
    }

    pub fn save_due_at(&mut self, now: Instant) -> bool {
        let mut changed = false;
        if let Some(editing) = self.title_editing
            && self.current_note() != Some(editing)
        {
            self.end_title_edit(editing);
            changed = true;
        }
        let count = self.notes.len();
        for pos in 0..count {
            if self.notes[pos].dirty
                && self.notes[pos].failures < SAVE_TRIES
                && self.notes[pos]
                    .edited_at
                    .is_some_and(|at| now.saturating_duration_since(at) >= SAVE_DELAY)
            {
                let keep_name = self.title_editing == Some(self.notes[pos].id);
                if self.save_now(pos, keep_name) {
                    changed = true;
                }
            }
        }
        self.save_tabs();
        changed
    }

    /// How soon the next dirty note will become due for saving, if any.
    pub fn next_save_wait(&self) -> Option<Duration> {
        if self.dir.is_empty() {
            return None;
        }
        let now = Instant::now();
        let mut soonest: Option<Duration> = None;
        for note in &self.notes {
            if note.dirty && note.failures < SAVE_TRIES {
                let rem = match note.edited_at {
                    Some(at) => SAVE_DELAY.saturating_sub(now.saturating_duration_since(at)),
                    None => Duration::ZERO,
                };
                soonest = Some(match soonest {
                    Some(cur) => cur.min(rem),
                    None => rem,
                });
            }
        }
        soonest
    }

    pub fn save_all(&mut self) {
        let count = self.notes.len();
        for pos in 0..count {
            if self.is_unsaved(pos) {
                self.save_now(pos, false);
            }
        }
        let open_books: Vec<BookId> = self.readers.keys().copied().collect();
        for id in open_books {
            self.save_book_place(id);
        }
        self.save_tabs();
    }

    pub fn retry_note(&mut self, id: NoteId) {
        let Some(pos) = self.find_note_index(id) else {
            return;
        };
        if self.is_unsaved(pos) {
            self.save_now(pos, false);
        } else if !self.notes[pos].loaded {
            self.read_note(pos);
        }
    }

    pub fn touch_note(&mut self, id: NoteId) {
        let now = self.now_unix();
        if let Some(note) = self.note_mut(id) {
            note.dirty = true;
            note.edited_at = Some(Instant::now());
            note.failures = note.failures.min(SAVE_TRIES - 1);
            note.modified = now;
        }
    }

    pub fn set_title(&mut self, id: NoteId, title: String) {
        let clean = title.replace('\n', " ");
        if let Some(note) = self.note_mut(id) {
            if note.title_edit.text != clean {
                let caret = note.title_edit.focus.min(clean.len());
                note.title_edit.replace_text(clean.clone());
                note.title_edit.set_caret(caret);
            }
            note.title = clean;
            note.key = store::join_folder(&note.folder, &note.title);
        }
        self.title_editing = Some(id);
        self.touch_note(id);
    }

    pub fn mark_body_dirty(&mut self, id: NoteId) {
        if let Some(note) = self.note_mut(id) {
            note.loaded = true;
            note.excerpt = None;
        }
        self.touch_note(id);
    }

    pub fn focus_title(&mut self, id: NoteId) {
        if !self.settings.show_title {
            self.focus_body(id, 0);
            return;
        }
        if let Some(note) = self.note_mut(id) {
            let end = note.title_edit.text.len();
            note.title_edit.set_caret(end);
        }
        self.pending_focus = Some(FocusTarget::Title(id));
    }

    pub fn focus_body(&mut self, id: NoteId, caret: usize) {
        if let Some(note) = self.note_mut(id) {
            let clamped = note.body_edit.text.floor_char_boundary(caret.min(note.body_edit.text.len()));
            note.body_edit.set_caret(clamped);
        }
        self.pending_focus = Some(FocusTarget::Body(id, caret));
    }

    fn has_folder(&self, folder: &str) -> bool {
        let wanted = folder.to_lowercase();
        self.subfolders.iter().any(|f| f.to_lowercase() == wanted)
    }

    fn make_folder(&mut self, folder: &str) -> bool {
        if self.dir.is_empty() {
            return false;
        }
        if fs::create_dir_all(Path::new(&self.dir).join(folder)).is_err() {
            return false;
        }
        let mut at = folder;
        while !at.is_empty() {
            if !self.has_folder(at) {
                self.subfolders.push(at.to_string());
            }
            at = parent_folder(at);
        }
        true
    }

    pub fn new_note(&mut self, title: &str, folder: &str) -> Option<NoteId> {
        if self.dir.is_empty() {
            return None;
        }
        let id = NoteId(self.next_note_id);
        self.next_note_id += 1;
        let now = self.now_unix();
        let safe = store::file_title(title);
        let unique = store::unique_title(&self.notes, &safe, id, folder);
        let mut note = Note::new_loaded(id, unique, folder.to_string(), String::new(), now, now);
        note.dirty = true;
        self.notes.push(note);
        let pos = self.notes.len() - 1;
        self.save_now(pos, false);
        self.keep_created();
        self.reveal(folder);
        self.open_note(id);
        self.focus_title(id);
        Some(id)
    }

    pub fn find_key(&self, key: &str) -> Option<NoteId> {
        let wanted = key.to_lowercase();
        self.notes
            .iter()
            .find(|n| n.key.to_lowercase() == wanted)
            .map(|n| n.id)
    }

    /// Resolves `[[link]]`: a link with `/` is a key; otherwise prefers a note in
    /// the folder of `near`, then the note nearest to the root folder.
    pub fn find_link(&self, link: &str, near: Option<NoteId>) -> Option<NoteId> {
        if link.contains('/') {
            return self.find_key(link);
        }
        let near_folder = near
            .and_then(|id| self.note(id))
            .map(|n| n.folder.as_str())
            .unwrap_or("");
        let wanted = link.to_lowercase();
        let mut best_id = None;
        let mut best_rank: Option<(usize, &str)> = None;
        for note in &self.notes {
            if note.title.to_lowercase() != wanted {
                continue;
            }
            if note.folder == near_folder {
                return Some(note.id);
            }
            let depth = if note.folder.is_empty() {
                0
            } else {
                note.folder.matches('/').count() + 1
            };
            let rank = (depth, note.folder.as_str());
            if best_rank.is_none_or(|cur| rank < cur) {
                best_rank = Some(rank);
                best_id = Some(note.id);
            }
        }
        best_id
    }

    /// Resolves a Markdown link target like `Hash%20maps.md` or `../Guide.md`
    /// relative to `near`'s folder, falling back to the root folder.
    pub fn linked_note(&self, link: &str, near: Option<NoteId>) -> Option<NoteId> {
        if link.contains(':') {
            return None;
        }
        let before_hash = link.split('#').next().unwrap_or("");
        let decoded = path_of(before_hash).replace('\\', "/");
        if decoded.len() <= 3 || !decoded[decoded.len() - 3..].eq_ignore_ascii_case(".md") {
            return None;
        }
        let stem = &decoded[..decoded.len() - 3];
        let mut bases: Vec<&str> = Vec::new();
        if !stem.starts_with('/')
            && let Some(id) = near
            && let Some(note) = self.note(id)
        {
            bases.push(&note.folder);
        }
        bases.push("");
        for base in bases {
            let mut parts = parts_of(base);
            parts.extend(stem.split('/'));
            let key = resolved(&parts).join("/");
            if let Some(found) = self.find_key(&key) {
                return Some(found);
            }
        }
        None
    }

    /// Opens the note named by `[[link]]`, creating it (and any missing folder) if absent.
    pub fn open_wiki_link(&mut self, link: &str) {
        let near = self.current_note();
        if let Some(id) = self.find_link(link, near) {
            self.open_note(id);
            return;
        }
        let mut folder = near
            .and_then(|id| self.note(id))
            .map(|n| n.folder.clone())
            .unwrap_or_default();
        if link.contains('/') {
            folder.clear();
            for name in parent_folder(link).split('/') {
                if !name.trim().is_empty() {
                    folder = store::join_folder(&folder, &store::file_title(name));
                }
            }
            if store::is_hidden_folder(&folder) {
                return;
            }
            if !folder.is_empty() && !self.make_folder(&folder) {
                return;
            }
        }
        if let Some(created) = self.new_note(folder_leaf(link), &folder) {
            self.focus_body(created, 0);
        }
    }

    /// Handles clicking a link inside a note: wiki links open/create notes,
    /// Markdown `.md` links open notes, `.epub` links open books at the linked place,
    /// and safe external URLs open via `tx.open_url`.
    pub fn follow_link(&mut self, from: NoteId, link: &str, tx: &mut rune::Tx) {
        if let Some(target) = link.strip_prefix(WIKI_SCHEME) {
            self.open_wiki_link(target);
            return;
        }
        if let Some(note_id) = self.linked_note(link, Some(from)) {
            self.open_note(note_id);
            return;
        }
        if let Some(book_id) = self.linked_book(link, Some(from)) {
            let place = place_in(link);
            self.open_book_at(book_id, &place);
            return;
        }
        if opens_outside(link) {
            let _ = tx.open_url(link);
        }
    }

    /// Ranked note suggestions for `/` link completion, excluding `near`.
    pub fn suggest_notes(&self, query: &str, near: NoteId, limit: usize) -> Vec<NoteId> {
        let search = query.trim().to_lowercase();
        let mut found: Vec<(u8, f64, String, NoteId)> = Vec::new();
        for note in &self.notes {
            if note.id == near {
                continue;
            }
            let title_low = note.title.to_lowercase();
            let rank = if title_low.starts_with(&search) {
                0
            } else if title_low.contains(&format!(" {search}")) {
                1
            } else if title_low.contains(&search) {
                2
            } else if note.key.to_lowercase().contains(&search) {
                3
            } else {
                continue;
            };
            found.push((rank, note.modified, title_low, note.id));
        }
        found.sort_by(|a, b| {
            a.0.cmp(&b.0)
                .then_with(|| b.1.total_cmp(&a.1))
                .then_with(|| a.2.cmp(&b.2))
        });
        found.into_iter().take(limit).map(|x| x.3).collect()
    }

    pub fn toggle_folder(&mut self, folder: &str) {
        if !self.expanded.remove(folder) {
            self.expanded.insert(folder.to_string());
        }
    }

    pub fn close_popovers(&mut self) {
        self.recents_open = false;
        self.new_menu_open = false;
        self.mark_menu = None;
        self.close_link_picker();
    }

    pub fn close_link_picker(&mut self) {
        self.link_picker.closed = self.link_picker.slash;
        self.link_picker.notes.clear();
    }

    fn find_note_index(&self, id: NoteId) -> Option<usize> {
        self.notes.iter().position(|n| n.id == id)
    }

    pub fn note(&self, id: NoteId) -> Option<&Note> {
        self.notes.iter().find(|n| n.id == id)
    }

    pub fn note_mut(&mut self, id: NoteId) -> Option<&mut Note> {
        self.notes.iter_mut().find(|n| n.id == id)
    }

    pub fn book(&self, id: BookId) -> Option<&BookFile> {
        self.books.iter().find(|b| b.id == id)
    }

    pub fn book_mut(&mut self, id: BookId) -> Option<&mut BookFile> {
        self.books.iter_mut().find(|b| b.id == id)
    }

    pub fn find_book_key(&self, key: &str) -> Option<BookId> {
        let wanted = key.to_lowercase();
        self.books
            .iter()
            .find(|b| b.key.to_lowercase() == wanted)
            .map(|b| b.id)
    }

    /// Resolves a Markdown `.epub` link target relative to `near`'s folder,
    /// falling back to the root folder.
    pub fn linked_book(&self, link: &str, near: Option<NoteId>) -> Option<BookId> {
        if link.contains(':') {
            return None;
        }
        let before_hash = link.split('#').next().unwrap_or("");
        let decoded = path_of(before_hash).replace('\\', "/");
        if decoded.len() <= 5 || !decoded[decoded.len() - 5..].eq_ignore_ascii_case(".epub") {
            return None;
        }
        let mut bases: Vec<&str> = Vec::new();
        if !decoded.starts_with('/')
            && let Some(id) = near
            && let Some(note) = self.note(id)
        {
            bases.push(&note.folder);
        }
        bases.push("");
        for base in bases {
            let mut parts = parts_of(base);
            parts.extend(decoded.split('/'));
            let key = resolved(&parts).join("/");
            if let Some(found) = self.find_book_key(&key) {
                return Some(found);
            }
        }
        None
    }

    pub fn ensure_reader(&mut self, id: BookId) -> bool {
        if self.readers.contains_key(&id) {
            return true;
        }
        let Some((path, key, created, existing_hash)) = self
            .book(id)
            .map(|b| (b.path.clone(), b.key.clone(), b.created, b.data.hash.clone()))
        else {
            return false;
        };
        if path.as_os_str().is_empty() {
            return false;
        }
        let epub = match EpubBook::open_file(&path) {
            Ok(book) => book,
            Err(err) => {
                self.book_failures.insert(id, err);
                return false;
            }
        };

        // Compute file hash & adopt matching loose book data if the file moved on disk.
        if existing_hash.is_empty()
            && let Ok((hash, size)) = store::read_book_hash(&path)
        {
            let adopted = self
                .loose_books
                .iter()
                .position(|d| d.hash == hash)
                .map(|i| self.loose_books.remove(i));
            if let Some(book) = self.book_mut(id) {
                if let Some(mut data) = adopted {
                    data.path = key.clone();
                    data.size = size;
                    if data.added_at > 0.0 {
                        book.created = data.added_at;
                    }
                    book.data = data;
                } else {
                    book.data.hash = hash;
                    book.data.size = size;
                    book.data.path = key.clone();
                    if book.data.added_at <= 0.0 {
                        book.data.added_at = created;
                    }
                }
            }
        }

        if let Some(book) = self.book_mut(id) {
            if book.data.title.is_empty() && !epub.title.is_empty() {
                book.data.title = epub.title.clone();
            }
            if book.data.authors.is_empty() && !epub.authors.is_empty() {
                book.data.authors = epub.authors.join(", ");
            }
        }

        let mut reader = BookReader::new(epub, ReaderLayoutSettings::from_settings(&self.settings));
        if let Some(book) = self.book_mut(id) {
            if !book.data.section.is_empty()
                && let Some(sec) = reader.book.section_of(&book.data.section)
            {
                reader.position = Position {
                    section: sec,
                    offset: book.data.offset,
                };
            }
            for h in &mut book.data.highlights {
                if let Some(sec) = reader.book.section_of(&h.section) {
                    let (first, stop) = reader.anchor_highlight(sec, h.first, h.stop, &h.words);
                    h.first = first;
                    h.stop = stop;
                }
            }
        }

        self.book_failures.remove(&id);
        self.readers.insert(id, RefCell::new(reader));
        true
    }

    pub fn open_book(&mut self, id: BookId) {
        if self.book(id).is_none() {
            return;
        }
        let tab = Tab::Book(id);
        if !self.tabs.contains(&tab) {
            if let Some(idx) = self.tabs.iter().position(|&t| t == self.on_screen) {
                if matches!(self.on_screen, Tab::Home(_)) {
                    self.tabs[idx] = tab;
                } else {
                    self.tabs.insert(idx + 1, tab);
                }
            } else {
                self.tabs.push(tab);
            }
        }
        let folder = self.book(id).map(|b| b.folder.clone()).unwrap_or_default();
        self.reveal(&folder);
        self.put_on_screen(tab);

        let now = self.now_unix();
        if let Some(book) = self.book_mut(id) {
            book.data.opened_at = now;
        }
        self.save_book_place(id);
        self.save_tabs();
    }

    pub fn open_book_at(&mut self, id: BookId, place: &BookPlace) {
        self.open_book(id);
        if place.href.is_empty() {
            return;
        }
        let moved = if let Some(cell) = self.readers.get(&id) {
            let mut reader = cell.borrow_mut();
            if let Some(off) = place.offset {
                let sec = reader
                    .book
                    .section_of(&place.href)
                    .or_else(|| reader.book.section_ending_in(&place.href));
                if let Some(sec) = sec {
                    reader.go_to_position(sec, off);
                    true
                } else {
                    false
                }
            } else if reader.go(&place.href) {
                true
            } else if let Some(sec) = reader.book.section_ending_in(&place.href) {
                reader.go_to_position(sec, 0);
                true
            } else {
                false
            }
        } else {
            false
        };
        if moved {
            self.save_book_place(id);
        }
    }

    pub fn save_book_place(&mut self, id: BookId) {
        let Some(cell) = self.readers.get(&id) else {
            return;
        };
        let (sec_href, offset, progress, page, pages, chapter, at_end) = {
            let mut reader = cell.borrow_mut();
            let pos = reader.position;
            let sec_href = reader
                .book
                .sections
                .get(pos.section)
                .map(|s| s.href.clone())
                .unwrap_or_default();
            let progress = reader.progress();
            let (page, pages) = reader.page_info();
            let chapter = reader.chapter_title();
            let at_end = reader.at_end();
            (sec_href, pos.offset, progress, page, pages, chapter, at_end)
        };
        let now = self.now_unix();
        let data_to_write = if let Some(book) = self.book_mut(id) {
            book.data.section = sec_href;
            book.data.offset = offset;
            book.data.progress = progress;
            book.data.page = page;
            book.data.pages = pages;
            book.data.chapter = chapter;
            if at_end && book.data.finished_at <= 0.0 {
                book.data.finished_at = now;
            }
            Some(book.data.clone())
        } else {
            None
        };
        if !self.dir.is_empty()
            && let Some(data) = data_to_write
        {
            store::write_book_data(Path::new(&self.dir), &data);
        }
    }

    pub fn turn_page(&mut self, id: BookId, forward: bool) {
        let turned = if let Some(cell) = self.readers.get(&id) {
            let mut reader = cell.borrow_mut();
            if forward {
                reader.next()
            } else {
                reader.previous()
            }
        } else {
            false
        };
        if turned {
            self.mark_menu = None;
            self.save_book_place(id);
        }
    }

    pub fn go_to_book_target(&mut self, id: BookId, target: &str) {
        let moved = self
            .readers
            .get(&id)
            .is_some_and(|cell| cell.borrow_mut().go(target));
        if moved {
            self.mark_menu = None;
            self.save_book_place(id);
        }
    }

    pub fn go_to_highlight(&mut self, id: BookId, index: usize) {
        let Some((sec_href, first)) = self
            .book(id)
            .and_then(|b| b.data.highlights.get(index))
            .map(|h| (h.section.clone(), h.first))
        else {
            return;
        };
        let moved = if let Some(cell) = self.readers.get(&id) {
            let mut reader = cell.borrow_mut();
            if let Some(sec) = reader.book.section_of(&sec_href) {
                reader.go_to_position(sec, first);
                true
            } else {
                false
            }
        } else {
            false
        };
        if moved {
            self.mark_menu = None;
            self.save_book_place(id);
        }
    }

    pub fn add_highlight(&mut self, id: BookId) -> bool {
        let Some(cell) = self.readers.get(&id) else {
            return false;
        };
        let info = {
            let mut reader = cell.borrow_mut();
            let Some(sel) = reader.selection.take() else {
                return false;
            };
            if sel.words.trim().is_empty() || sel.first >= sel.stop {
                return false;
            }
            let sec_href = reader
                .book
                .sections
                .get(sel.section)
                .map(|s| s.href.clone())
                .unwrap_or_default();
            let pos = Position {
                section: sel.section,
                offset: sel.first,
            };
            let chapter = reader.title_at(pos);
            let page = reader.page_of(pos);
            let section_order: HashMap<String, usize> = reader
                .book
                .sections
                .iter()
                .enumerate()
                .map(|(i, s)| (s.href.clone(), i))
                .collect();
            (sec_href, sel.first, sel.stop, sel.words, chapter, page, section_order)
        };
        let (sec_href, first, stop, words, chapter, page, section_order) = info;
        let now = self.now_unix();
        let data_to_write = if let Some(book) = self.book_mut(id) {
            book.data.highlights.push(Highlight {
                section: sec_href,
                first,
                stop,
                words,
                chapter,
                page,
                created_at: now,
            });
            book.data.highlights.sort_by_key(|h| {
                (
                    section_order.get(&h.section).copied().unwrap_or(usize::MAX),
                    h.first,
                    h.stop,
                )
            });
            Some(book.data.clone())
        } else {
            None
        };
        if !self.dir.is_empty()
            && let Some(data) = data_to_write
        {
            store::write_book_data(Path::new(&self.dir), &data);
        }
        self.reader_panel = ReaderPanel::Notes;
        true
    }

    pub fn delete_highlight(&mut self, id: BookId, index: usize) {
        self.mark_menu = None;
        let data_to_write = if let Some(book) = self.book_mut(id)
            && index < book.data.highlights.len()
        {
            book.data.highlights.remove(index);
            Some(book.data.clone())
        } else {
            None
        };
        if !self.dir.is_empty()
            && let Some(data) = data_to_write
        {
            store::write_book_data(Path::new(&self.dir), &data);
        }
    }

    pub fn toggle_reader_panel(&mut self, panel: ReaderPanel) {
        self.mark_menu = None;
        if self.reader_panel == panel {
            self.reader_panel = ReaderPanel::None;
        } else {
            self.reader_panel = panel;
        }
    }

    pub fn set_book_display(&mut self, update: impl FnOnce(&mut Settings)) {
        update(&mut self.settings);
        let layout = ReaderLayoutSettings::from_settings(&self.settings);
        for cell in self.readers.values() {
            cell.borrow_mut().settings = layout;
        }
        if !self.dir.is_empty() {
            store::save_settings(Path::new(&self.dir), &self.settings);
        }
    }

    pub fn book_mentions(&self, id: BookId) -> Vec<NoteId> {
        let mut found: Vec<(f64, NoteId)> = Vec::new();
        for note in &self.notes {
            let text = if note.loaded {
                note.body_edit.text.clone()
            } else if let Some(raw) = &note.excerpt {
                raw.clone()
            } else {
                store::read_note_text(&note.path)
            };
            let mentions = link_targets(&text)
                .into_iter()
                .any(|target| self.linked_book(target, Some(note.id)) == Some(id));
            if mentions {
                found.push((note.modified, note.id));
            }
        }
        found.sort_by(|a, b| b.0.total_cmp(&a.0));
        found.into_iter().map(|(_, nid)| nid).collect()
    }

    pub fn turn_highlight_into_note(&mut self, id: BookId, index: usize) -> Option<NoteId> {
        let (book_clone, mark) = {
            let book = self.book(id)?;
            let mark = book.data.highlights.get(index)?.clone();
            (book.clone(), mark)
        };
        let raw_title: String = mark
            .words
            .split_whitespace()
            .take(6)
            .collect::<Vec<_>>()
            .join(" ");
        let base_title = if raw_title.is_empty() {
            "Highlight".to_string()
        } else {
            raw_title
        };
        let safe = store::file_title(&base_title);
        let note_id = NoteId(self.next_note_id);
        self.next_note_id += 1;
        let unique = store::unique_title(&self.notes, &safe, note_id, &book_clone.folder);
        let now = self.now_unix();

        let quote = mark
            .words
            .lines()
            .map(|l| format!("> {}", l.trim()))
            .collect::<Vec<_>>()
            .join("\n");
        let label = if mark.chapter.is_empty() {
            book_clone.shown_title().to_string()
        } else {
            chapter_line(&mark.chapter)
        };
        let mut note = Note::new_loaded(
            note_id,
            unique,
            book_clone.folder.clone(),
            String::new(),
            now,
            now,
        );
        let target = book_target(
            &note,
            &book_clone,
            &BookPlace {
                href: mark.section.clone(),
                offset: Some(mark.first),
            },
        );
        let body = format!("{quote}\n\n[{label}]({target})\n\n");
        let end = body.len();
        note.body_edit.replace_text(body);
        note.body_edit.set_caret(end);
        note.dirty = !self.dir.is_empty();

        self.notes.push(note);
        let pos = self.notes.len() - 1;
        if !self.dir.is_empty() {
            self.save_now(pos, false);
            self.keep_created();
        }
        self.reveal(&book_clone.folder);
        self.open_note(note_id);
        self.focus_body(note_id, end);
        Some(note_id)
    }

    pub fn now_unix(&self) -> f64 {
        self.fixed_now.unwrap_or_else(|| {
            SystemTime::now()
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

/// `"Ch. 1 · pg. 12"` for highlight cards in the Notes panel.
pub fn highlight_place_label(chapter: &str, page: usize) -> String {
    let (num, _) = numbered(chapter);
    let head = if !num.is_empty() {
        format!("Ch. {num}")
    } else {
        chapter.trim().to_string()
    };
    match (head.is_empty(), page > 0) {
        (false, true) => format!("{head} · pg. {page}"),
        (false, false) => head,
        (true, true) => format!("pg. {page}"),
        (true, false) => String::new(),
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

    #[test]
    fn link_targets_and_url_safety() {
        assert_eq!(
            links::file_target("Essays", "Uni/Algorithms", "Hash maps.md"),
            "../Uni/Algorithms/Hash%20maps.md"
        );
        assert_eq!(links::path_of("Hash%20maps.md"), "Hash maps.md");
        assert!(links::opens_outside("https://example.com"));
        assert!(links::opens_outside("zotero://select/123"));
        assert!(!links::opens_outside("file:///etc/passwd"));
        assert!(!links::opens_outside("C:\\Windows\\notepad.exe"));
        assert!(!links::opens_outside("relative.md"));
    }

    #[test]
    fn saves_renames_and_protects_conflicts_on_disk() {
        let tmp = std::env::temp_dir().join(format!(
            "azoth_editor_test_{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp).expect("create temp folder");

        let db_path = tmp.join("state.db");
        let mut ws = Workspace::empty(StateDb::open(&db_path));
        ws.open_folder(&tmp.to_string_lossy());

        let id = ws.new_note("Draft", "").expect("create note");
        ws.note_mut(id)
            .unwrap()
            .body_edit
            .replace_text("First version");
        ws.mark_body_dirty(id);
        ws.set_title(id, "Renamed Note".to_string());
        ws.end_title_edit(id);

        assert!(tmp.join("Renamed Note.md").is_file());
        assert!(!tmp.join("Draft.md").exists());
        assert_eq!(
            fs::read_to_string(tmp.join("Renamed Note.md")).unwrap(),
            "First version\n"
        );
        assert!(tmp.join(".azoth").join("notes.json").is_file());

        // Simulate an external edit while Azoth also has unsaved changes.
        ws.note_mut(id)
            .unwrap()
            .body_edit
            .replace_text("My unsaved local edits");
        ws.mark_body_dirty(id);
        std::thread::sleep(Duration::from_millis(25));
        fs::write(tmp.join("Renamed Note.md"), "Synced remote edits\n").unwrap();
        // Force conflict detection even on coarse-mtime filesystems.
        ws.note_mut(id).unwrap().modified_time = Some(std::time::UNIX_EPOCH);

        ws.save_all();
        assert_eq!(ws.notes.len(), 2, "conflict copy should be created");
        assert_eq!(ws.note(id).unwrap().body_edit.text, "Synced remote edits");
        let conflict = ws
            .notes
            .iter()
            .find(|n| n.title.contains("(conflict)"))
            .expect("conflict note");
        assert_eq!(conflict.body_edit.text, "My unsaved local edits");
        assert!(ws.tabs.contains(&Tab::Note(conflict.id)));

        // Reopen folder from SQLite state and confirm tabs restore.
        let mut ws2 = Workspace::empty(StateDb::open(&db_path));
        ws2.open_folder(&tmp.to_string_lossy());
        assert!(ws2.tabs.len() >= 2, "saved note tabs should restore");

        let _ = fs::remove_dir_all(&tmp);
    }
}
