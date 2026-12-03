//! Workspace model, notes/books data structures, note persistence, and Home formatting.

pub mod links;
pub mod samples;
pub mod state;
pub mod store;

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{Receiver, TryRecvError};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant, SystemTime};

use chrono::{DateTime, Local, NaiveDate, TimeZone, Timelike};
use rune::{Family, TextEdit};

use crate::book::epub::EpubBook;
use crate::book::reader::{BookReader, Position, ReaderLayoutSettings};
use crate::update::{UpdateEvent, UpdateStatus};

use self::links::{
    BookPlace, WIKI_SCHEME, book_target, link_targets, opens_outside, parts_of, path_of, place_in,
    resolved,
};
use self::state::{SavedTab, SavedTabs, StateDb};

pub const RECENT_ROWS: usize = 4;
pub const SAVE_DELAY: Duration = Duration::from_secs(1);
pub const NOTICE_DURATION: Duration = Duration::from_secs(3);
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

    /// Resolves the configured editor typeface to a Rune font family,
    /// falling back to the bundled sans slot when blank.
    pub fn body_family(&self) -> Family {
        let trimmed = self.typeface.trim();
        if trimmed.is_empty() {
            return Family::Sans;
        }
        static INTERNED: OnceLock<Mutex<HashMap<String, &'static str>>> = OnceLock::new();
        let map = INTERNED.get_or_init(|| Mutex::new(HashMap::new()));
        if let Ok(mut guard) = map.lock() {
            if let Some(&s) = guard.get(trimmed) {
                return Family::Named(s);
            }
            if guard.len() < 64 {
                let leaked: &'static str = Box::leak(trimmed.to_string().into_boxed_str());
                guard.insert(trimmed.to_string(), leaked);
                return Family::Named(leaked);
            }
        }
        Family::Sans
    }

    pub fn parse_line_height(text: &str) -> Option<f32> {
        let v = text.trim().parse::<f32>().ok()?;
        (v.is_finite() && (store::MIN_LINE_HEIGHT..=store::MAX_LINE_HEIGHT).contains(&v)).then_some(v)
    }

    pub fn format_line_height(value: f32) -> String {
        let rounded = (value * 100.0).round() / 100.0;
        let s = format!("{rounded:.2}");
        let trimmed = s.trim_end_matches('0').trim_end_matches('.');
        if trimmed.is_empty() {
            "1.7".to_string()
        } else {
            trimmed.to_string()
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Entry {
    Note(NoteId),
    Book(BookId),
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum SidebarItem {
    Note(NoteId),
    Book(BookId),
    Folder(String),
}

impl SidebarItem {
    pub fn as_entry(&self) -> Option<Entry> {
        match *self {
            Self::Note(id) => Some(Entry::Note(id)),
            Self::Book(id) => Some(Entry::Book(id)),
            Self::Folder(_) => None,
        }
    }
}

#[derive(Clone, Debug)]
pub struct SidebarDrag {
    pub item: SidebarItem,
    pub pos: [f32; 2],
    pub active: bool,
    pub target: Option<String>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum SettingsSection {
    #[default]
    General,
    Editor,
    About,
}

#[derive(Clone, Debug, Default)]
pub struct SettingsUiState {
    pub open: bool,
    pub section: SettingsSection,
    pub line_height_edit: TextEdit,
    pub typeface_edit: TextEdit,
    pub exported_path: String,
    pub export_error: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PaletteKind {
    Commands,
    Files,
}

#[derive(Clone, Debug, Default)]
pub struct PaletteState {
    pub open: Option<PaletteKind>,
    pub query: TextEdit,
    pub selected: usize,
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

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SidebarEdit {
    NewFolder { parent: String },
    RenameFolder(String),
    RenameNote(NoteId),
    RenameBook(BookId),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SidebarMenuTarget {
    Empty,
    Folder(String),
    Note(NoteId),
    Book(BookId),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum DeleteTarget {
    Note(NoteId),
    Book(BookId),
    Folder(String),
    Items(Vec<Entry>),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum DropTarget {
    Window,
    Folder(String),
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
    pub sidebar_edit: Option<SidebarEdit>,
    pub sidebar_draft: TextEdit,
    pub sidebar_menu: Option<(SidebarMenuTarget, [f32; 2])>,
    pub sidebar_selection: Vec<Entry>,
    pub sidebar_drag: Option<SidebarDrag>,
    pub sidebar_drop_rects: RefCell<Vec<(String, [f32; 4])>>,
    pub settings_ui: SettingsUiState,
    pub update_status: UpdateStatus,
    update_rx: Option<Receiver<UpdateEvent>>,
    pub palette: PaletteState,
    pub delete_confirm: Option<DeleteTarget>,
    pub drop_hover: Option<DropTarget>,
    pub notice: String,
    pub notice_until: Option<Instant>,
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
    next_book_id: usize,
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
        if let Some((version, asset)) = crate::update::pending_restart() {
            ws.update_status = UpdateStatus::ReadyToRestart {
                version,
                asset: Box::new(asset),
            };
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
            sidebar_edit: None,
            sidebar_draft: TextEdit::default(),
            sidebar_menu: None,
            sidebar_selection: Vec::new(),
            sidebar_drag: None,
            sidebar_drop_rects: RefCell::new(Vec::new()),
            settings_ui: SettingsUiState::default(),
            update_status: UpdateStatus::default(),
            update_rx: None,
            palette: PaletteState::default(),
            delete_confirm: None,
            drop_hover: None,
            notice: String::new(),
            notice_until: None,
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
            next_book_id: 0,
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

    pub fn active_note_folder(&self) -> String {
        self.current_note()
            .and_then(|id| self.note(id))
            .map_or_default(|n| n.folder.clone())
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
        self.next_book_id = self.books.len();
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
        self.sidebar_edit = None;
        self.sidebar_draft = TextEdit::default();
        self.sidebar_menu = None;
        self.sidebar_selection.clear();
        self.sidebar_drag = None;
        self.sidebar_drop_rects.borrow_mut().clear();
        self.sync_settings_fields();
        self.delete_confirm = None;
        self.drop_hover = None;
        self.notice.clear();
        self.notice_until = None;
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
        crate::log::info(&format!("opened folder {}", self.dir));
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

    pub fn show_notice(&mut self, msg: impl Into<String>) {
        let text = msg.into();
        if text.is_empty() {
            return;
        }
        self.notice = text;
        self.notice_until = Some(Instant::now() + NOTICE_DURATION);
    }

    pub fn clear_notice(&mut self) {
        self.notice.clear();
        self.notice_until = None;
    }

    pub fn hide_old_notice(&mut self, now: Instant) -> bool {
        if let Some(until) = self.notice_until
            && now >= until
        {
            self.notice.clear();
            self.notice_until = None;
            return true;
        }
        false
    }

    pub fn save_due_at(&mut self, now: Instant) -> bool {
        let mut changed = self.hide_old_notice(now);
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

    /// How soon the next dirty note, expiring notice, or background book page count needs a wake-up.
    pub fn next_save_wait(&self) -> Option<Duration> {
        let now = Instant::now();
        let mut soonest: Option<Duration> = self
            .notice_until
            .map(|until| until.saturating_duration_since(now));
        if let Some(book_id) = self.current_book()
            && let Some(cell) = self.readers.get(&book_id)
            && cell.borrow().has_pending_work()
        {
            let step = Duration::from_millis(16);
            soonest = Some(match soonest {
                Some(cur) => cur.min(step),
                None => step,
            });
        }
        if !self.dir.is_empty() {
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
        }
        soonest
    }

    /// Runs a bounded slice of background page counting for the open book.
    /// Returns `true` when page counts updated and the UI should refresh.
    pub fn work_book_ahead(&mut self, budget: Duration) -> bool {
        let Some(book_id) = self.current_book() else {
            return false;
        };
        let Some(cell) = self.readers.get(&book_id) else {
            return false;
        };
        let (worked, finished) = {
            let mut reader = cell.borrow_mut();
            let worked = reader.work_ahead(budget);
            let finished = worked && !reader.has_pending_work();
            (worked, finished)
        };
        if finished {
            self.save_book_place(book_id);
        }
        worked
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

    pub fn set_title(&mut self, id: NoteId, title: &str) {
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

    pub fn has_folder(&self, folder: &str) -> bool {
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
        self.sidebar_menu = None;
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
                    data.path = key;
                    data.size = size;
                    if data.added_at > 0.0 {
                        book.created = data.added_at;
                    }
                    book.data = data;
                } else {
                    book.data.hash = hash;
                    book.data.size = size;
                    book.data.path = key;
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
        let (sec_href, offset, progress, page, pages, all_known, chapter, at_end) = {
            let mut reader = cell.borrow_mut();
            let pos = reader.position;
            let sec_href = reader
                .book
                .sections
                .get(pos.section)
                .map(|s| s.href.clone())
                .unwrap_or_default();
            let progress = reader.progress();
            let (page, pages, all_known) = reader.page_info();
            let chapter = reader.chapter_title();
            let at_end = reader.at_end();
            (
                sec_href, pos.offset, progress, page, pages, all_known, chapter, at_end,
            )
        };
        let now = self.now_unix();
        let data_to_write = if let Some(book) = self.book_mut(id) {
            book.data.section = sec_href;
            book.data.offset = offset;
            book.data.progress = progress;
            if all_known && pages > 0 {
                book.data.page = page;
                book.data.pages = pages;
            }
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
            // Anchor reading position to the new highlight so any reflow when
            // opening the Notes panel lands on the page holding the highlight.
            reader.position = pos;
            let chapter = reader.title_at(pos);
            let page = reader.known_page_of(pos);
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
            book.data.section = sec_href.clone();
            book.data.offset = first;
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
        self.notes_inside(folder) + self.books_inside(folder)
    }

    pub fn notes_inside(&self, folder: &str) -> usize {
        self.notes
            .iter()
            .filter(|n| is_inside(&n.folder, folder))
            .count()
    }

    pub fn books_inside(&self, folder: &str) -> usize {
        self.books
            .iter()
            .filter(|b| is_inside(&b.folder, folder))
            .count()
    }

    fn unique_folder(&self, parent: &str, name: &str, skip: Option<&str>) -> String {
        let mut base = store::file_title(name);
        if parent.is_empty() && store::is_hidden_folder(&base) {
            base = format!("{base} 2");
        }
        let mut candidate = store::join_folder(parent, &base);
        let mut n = 2usize;
        while (self.has_folder(&candidate)
            || (!self.dir.is_empty() && Path::new(&self.dir).join(&candidate).exists()))
            && skip.is_none_or(|s| !s.eq_ignore_ascii_case(&candidate))
        {
            candidate = store::join_folder(parent, &format!("{base} {n}"));
            n += 1;
        }
        candidate
    }

    pub fn new_folder(&mut self, parent: &str, name: &str) -> Option<String> {
        if self.dir.is_empty() || name.trim().is_empty() {
            return None;
        }
        let folder = self.unique_folder(parent, name, None);
        if !self.make_folder(&folder) {
            self.show_notice(format!("Could not create folder {}", folder_leaf(&folder)));
            return None;
        }
        self.reveal(parent);
        Some(folder)
    }

    fn drop_readers_in(&mut self, folder: &str) {
        let ids: Vec<BookId> = self
            .books
            .iter()
            .filter(|b| is_inside(&b.folder, folder))
            .map(|b| b.id)
            .collect();
        for id in ids {
            self.save_book_place(id);
            self.readers.remove(&id);
        }
    }

    fn relocate_folder(&mut self, before: &str, after: &str) {
        let moved = |path: &str| -> String {
            let suffix = &path[before.len()..];
            format!("{after}{suffix}")
        };
        for f in &mut self.subfolders {
            if is_inside(f, before) {
                *f = moved(f);
            }
        }
        let expanded: HashSet<String> = self
            .expanded
            .iter()
            .map(|f| if is_inside(f, before) { moved(f) } else { f.clone() })
            .collect();
        self.expanded = expanded;

        let dir = PathBuf::from(&self.dir);
        for note in &mut self.notes {
            if is_inside(&note.folder, before) {
                note.folder = moved(&note.folder);
                note.key = store::join_folder(&note.folder, &note.title);
                if let Some(name) = note.path.file_name().map(|n| n.to_string_lossy().into_owned()) {
                    note.path = store::note_disk_path(&dir, &note.folder, &name);
                }
            }
        }
        self.keep_created();

        for book in &mut self.books {
            if is_inside(&book.folder, before) {
                book.folder = moved(&book.folder);
                if let Some(name) = book.path.file_name().map(|n| n.to_string_lossy().into_owned()) {
                    book.key = store::join_folder(&book.folder, &name);
                    book.path = store::note_disk_path(&dir, &book.folder, &name);
                }
                book.data.path = book.key.clone();
                store::write_book_data(&dir, &book.data);
            }
        }
        self.save_tabs();
    }

    fn move_folder_to(&mut self, folder: &str, target: &str) {
        if self.dir.is_empty() || folder == target {
            return;
        }
        self.drop_readers_in(folder);
        let from = Path::new(&self.dir).join(folder);
        let to = Path::new(&self.dir).join(target);
        if let Some(parent) = to.parent() {
            let _ = fs::create_dir_all(parent);
        }
        if fs::rename(&from, &to).is_err() {
            crate::log::warn(&format!("could not move folder {folder} to {target}"));
            self.show_notice(format!("Could not move folder {}", folder_leaf(folder)));
            return;
        }
        self.relocate_folder(folder, target);
        if let Some(id) = self.current_book()
            && !self.readers.contains_key(&id)
        {
            self.ensure_reader(id);
        }
    }

    pub fn rename_folder(&mut self, folder: &str, name: &str) {
        if name.trim().is_empty() || !self.has_folder(folder) {
            return;
        }
        let target = self.unique_folder(parent_folder(folder), name, Some(folder));
        if target != folder {
            self.move_folder_to(folder, &target);
        }
    }

    pub fn can_move_folder(&self, folder: &str, parent: &str) -> bool {
        self.has_folder(folder)
            && parent_folder(folder) != parent
            && !is_inside(parent, folder)
            && (parent.is_empty() || self.has_folder(parent))
    }

    pub fn move_folder(&mut self, folder: &str, parent: &str) -> bool {
        if !self.can_move_folder(folder, parent) {
            return false;
        }
        let target = self.unique_folder(parent, folder_leaf(folder), None);
        self.move_folder_to(folder, &target);
        self.reveal(parent);
        true
    }

    pub fn move_note(&mut self, id: NoteId, folder: &str) -> bool {
        let Some(pos) = self.find_note_index(id) else {
            return false;
        };
        if self.notes[pos].folder == folder {
            return false;
        }
        if !folder.is_empty() && !self.has_folder(folder) {
            return false;
        }
        if self.is_unsaved(pos) {
            self.save_now(pos, false);
        }
        if self.notes[pos].dirty {
            return false;
        }
        let unique = store::unique_title(&self.notes, &self.notes[pos].title, id, folder);
        if !self.dir.is_empty() {
            let dir = PathBuf::from(&self.dir);
            let file_name = store::note_file(&self.notes[pos], &unique);
            let target = store::note_disk_path(&dir, folder, &file_name);
            if let Some(parent) = target.parent() {
                let _ = fs::create_dir_all(parent);
            }
            if !self.notes[pos].path.as_os_str().is_empty()
                && self.notes[pos].path.exists()
                && self.notes[pos].path != target
                && fs::rename(&self.notes[pos].path, &target).is_err()
            {
                self.show_notice(format!("Could not move {}", self.notes[pos].title));
                return false;
            }
            self.notes[pos].path = target;
        }
        self.notes[pos].folder = folder.to_string();
        if self.notes[pos].title != unique {
            self.notes[pos].title = unique.clone();
            self.notes[pos].title_edit.replace_text(unique.clone());
        }
        self.notes[pos].key = store::join_folder(folder, &unique);
        self.keep_created();
        self.reveal(folder);
        self.save_tabs();
        true
    }

    pub fn move_book(&mut self, id: BookId, folder: &str) -> bool {
        let Some((old_folder, old_path, old_title)) = self
            .book(id)
            .map(|b| (b.folder.clone(), b.path.clone(), b.title.clone()))
        else {
            return false;
        };
        if old_folder == folder {
            return false;
        }
        if !folder.is_empty() && !self.has_folder(folder) {
            return false;
        }
        let was_open = self.current_book() == Some(id);
        self.save_book_place(id);
        self.readers.remove(&id);
        if !self.dir.is_empty() {
            let dir = PathBuf::from(&self.dir);
            let target = store::free_file_path(&dir, folder, &old_title, ".epub");
            if let Some(parent) = target.parent() {
                let _ = fs::create_dir_all(parent);
            }
            if !old_path.as_os_str().is_empty()
                && old_path.exists()
                && fs::rename(&old_path, &target).is_err()
            {
                self.show_notice(format!("Could not move {old_title}"));
                if was_open {
                    self.ensure_reader(id);
                }
                return false;
            }
            let new_name = target
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default();
            let new_title = target
                .file_stem()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or(old_title);
            let data_to_write = if let Some(book) = self.book_mut(id) {
                book.folder = folder.to_string();
                book.title = new_title;
                book.key = store::join_folder(folder, &new_name);
                book.path = target;
                book.data.path = book.key.clone();
                Some(book.data.clone())
            } else {
                None
            };
            if let Some(data) = data_to_write {
                store::write_book_data(&dir, &data);
            }
        } else if let Some(book) = self.book_mut(id) {
            book.folder = folder.to_string();
            let file_name = format!("{}.epub", store::file_title(&book.title));
            book.key = store::join_folder(folder, &file_name);
            book.data.path = book.key.clone();
        }
        if was_open {
            self.ensure_reader(id);
        }
        self.reveal(folder);
        self.save_tabs();
        true
    }

    pub fn shown_entries(&self) -> Vec<Entry> {
        if self.searching() {
            return self.search_entries();
        }
        let mut out = Vec::new();
        self.collect_shown_entries("", &mut out);
        out
    }

    fn collect_shown_entries(&self, folder: &str, out: &mut Vec<Entry>) {
        let folders: Vec<String> = self
            .folders_in(folder)
            .into_iter()
            .map(str::to_owned)
            .collect();
        for inner in folders {
            if self.expanded.contains(&inner) {
                self.collect_shown_entries(&inner, out);
            }
        }
        out.extend(self.entries_in(folder));
    }

    pub fn entry_on_screen(&self) -> Option<Entry> {
        self.current_note()
            .map(Entry::Note)
            .or_else(|| self.current_book().map(Entry::Book))
    }

    /// Active Shift-click selection; clears automatically if the active tab changes away.
    pub fn selected_entries(&self) -> Vec<Entry> {
        let Some(cur) = self.entry_on_screen() else {
            return Vec::new();
        };
        if self.sidebar_selection.contains(&cur) {
            self.sidebar_selection
                .iter()
                .copied()
                .filter(|&e| self.has_entry(e))
                .collect()
        } else {
            Vec::new()
        }
    }

    pub fn has_entry(&self, entry: Entry) -> bool {
        match entry {
            Entry::Note(id) => self.note(id).is_some(),
            Entry::Book(id) => self.book(id).is_some(),
        }
    }

    pub fn entry_folder(&self, entry: Entry) -> &str {
        match entry {
            Entry::Note(id) => self.note(id).map_or("", |n| n.folder.as_str()),
            Entry::Book(id) => self.book(id).map_or("", |b| b.folder.as_str()),
        }
    }

    pub fn entry_title(&self, entry: Entry) -> &str {
        match entry {
            Entry::Note(id) => self.note(id).map_or("", |n| n.title.as_str()),
            Entry::Book(id) => self.book(id).map_or("", |b| b.title.as_str()),
        }
    }

    /// Items acted upon when dragging or deleting `entry`: the active selection
    /// when `entry` belongs to it, otherwise just `[entry]`.
    pub fn taken_with(&self, entry: Entry) -> Vec<Entry> {
        let selected = self.selected_entries();
        if selected.contains(&entry) {
            selected
        } else if self.has_entry(entry) {
            vec![entry]
        } else {
            Vec::new()
        }
    }

    /// Click opens the note/book and ends any multi-selection. Shift-click selects
    /// all visible notes and books from the open item to `entry`, keeping the open tab.
    pub fn click_sidebar_entry(&mut self, entry: Entry, shift: bool) {
        if shift {
            let shown = self.shown_entries();
            if let Some(cur) = self.entry_on_screen()
                && let Some(first) = shown.iter().position(|&e| e == cur)
                && let Some(last) = shown.iter().position(|&e| e == entry)
            {
                let (lo, hi) = (first.min(last), first.max(last));
                self.sidebar_selection = shown[lo..=hi].to_vec();
                return;
            }
        }
        self.sidebar_selection.clear();
        match entry {
            Entry::Note(id) => self.open_note(id),
            Entry::Book(id) => self.open_book(id),
        }
    }

    pub fn can_drop_sidebar_item(&self, item: &SidebarItem, folder: &str) -> bool {
        match item.as_entry() {
            Some(entry) => self
                .taken_with(entry)
                .iter()
                .any(|&e| self.entry_folder(e) != folder),
            None => match item {
                SidebarItem::Folder(f) => self.can_move_folder(f, folder),
                _ => false,
            },
        }
    }

    pub fn drop_sidebar_item(&mut self, item: &SidebarItem, folder: &str) -> bool {
        if !self.can_drop_sidebar_item(item, folder) {
            return false;
        }
        match item.as_entry() {
            Some(entry) => {
                let mut moved = false;
                for taken in self.taken_with(entry) {
                    moved |= match taken {
                        Entry::Note(nid) => self.move_note(nid, folder),
                        Entry::Book(bid) => self.move_book(bid, folder),
                    };
                }
                moved
            }
            None => match item {
                SidebarItem::Folder(f) => self.move_folder(f, folder),
                _ => false,
            },
        }
    }

    /// Resolves which folder (or `""` for root) sits under window point `pos`
    /// during an internal sidebar drag, returning `None` if outside the tree or
    /// if the drop would be a no-op / invalid (e.g. dropping a folder into itself).
    pub fn sidebar_drop_target_at(&self, item: &SidebarItem, pos: [f32; 2]) -> Option<String> {
        let rects = self.sidebar_drop_rects.borrow();
        let in_rect = |r: [f32; 4]| {
            pos[0] >= r[0] && pos[0] <= r[0] + r[2] && pos[1] >= r[1] && pos[1] <= r[1] + r[3]
        };
        let tree_rect = rects.iter().find(|(k, _)| k.is_empty()).map(|(_, r)| *r)?;
        if !in_rect(tree_rect) {
            return None;
        }
        // Check folders in reverse tree order so nested children win over their parent.
        let hit = rects
            .iter()
            .rev()
            .find(|(_, r)| in_rect(*r))
            .map(|(k, _)| k.clone())?;
        self.can_drop_sidebar_item(item, &hit).then_some(hit)
    }

    pub fn sidebar_drag_title(&self, item: &SidebarItem) -> String {
        match item.as_entry() {
            Some(entry) => {
                let taken = self.taken_with(entry);
                match taken.len() {
                    0 => String::new(),
                    1 => self.entry_title(taken[0]).to_string(),
                    _ => count_entries_label(&taken),
                }
            }
            None => match item {
                SidebarItem::Folder(f) => folder_leaf(f).to_string(),
                _ => String::new(),
            },
        }
    }

    pub fn save_settings(&self) {
        if !self.dir.is_empty() {
            store::save_settings(Path::new(&self.dir), &self.settings);
        }
    }

    pub fn sync_settings_fields(&mut self) {
        self.settings_ui
            .line_height_edit
            .replace_text(Settings::format_line_height(self.settings.line_height));
        self.settings_ui
            .typeface_edit
            .replace_text(self.settings.typeface.clone());
    }

    pub fn open_settings(&mut self) {
        self.close_popovers();
        self.close_palette();
        self.settings_ui.open = true;
        self.settings_ui.exported_path.clear();
        self.settings_ui.export_error.clear();
        self.sync_settings_fields();
    }

    pub fn close_settings(&mut self) {
        self.settings_ui.open = false;
        self.settings_ui.exported_path.clear();
        self.settings_ui.export_error.clear();
    }

    pub fn check_for_updates(&mut self) {
        if self.update_status.is_busy() {
            return;
        }
        self.update_status = UpdateStatus::Checking;
        self.update_rx = Some(crate::update::spawn_check());
    }

    pub fn start_update_download(&mut self) {
        if let UpdateStatus::Available { version, info } = &self.update_status {
            let version = version.clone();
            let info = (**info).clone();
            self.update_status = UpdateStatus::Downloading {
                version,
                progress: 0,
            };
            self.update_rx = Some(crate::update::spawn_download(info));
        }
    }

    pub fn apply_ready_update(&mut self) {
        if let UpdateStatus::ReadyToRestart { asset, .. } = &self.update_status {
            let asset = (**asset).clone();
            self.save_all();
            if let Err(err) = crate::update::apply_and_restart(&asset) {
                self.update_status = UpdateStatus::Error(err);
            }
        }
    }

    pub fn poll_updates(&mut self) -> bool {
        let Some(rx) = self.update_rx.as_ref() else {
            return false;
        };
        let mut changed = false;
        let mut done = false;
        loop {
            match rx.try_recv() {
                Ok(UpdateEvent::Checked(status)) => {
                    self.update_status = status;
                    changed = true;
                    done = true;
                }
                Ok(UpdateEvent::DownloadProgress { version, progress }) => {
                    self.update_status = UpdateStatus::Downloading { version, progress };
                    changed = true;
                }
                Ok(UpdateEvent::Downloaded { version, asset }) => {
                    self.update_status = UpdateStatus::ReadyToRestart { version, asset };
                    changed = true;
                    done = true;
                }
                Ok(UpdateEvent::Failed(err)) => {
                    self.update_status = UpdateStatus::Error(err);
                    changed = true;
                    done = true;
                }
                Err(TryRecvError::Empty) => break,
                Err(TryRecvError::Disconnected) => {
                    done = true;
                    break;
                }
            }
        }
        if done {
            self.update_rx = None;
        }
        changed
    }

    pub fn open_palette(&mut self, kind: PaletteKind) {
        self.close_popovers();
        self.close_settings();
        self.delete_confirm = None;
        self.palette.open = Some(kind);
        self.palette.query.replace_text(String::new());
        self.palette.selected = 0;
    }

    pub fn close_palette(&mut self) {
        self.palette.open = None;
        self.palette.query.replace_text(String::new());
        self.palette.selected = 0;
    }

    pub fn set_font_size(&mut self, size: f32) {
        let clamped = size
            .round()
            .clamp(store::MIN_FONT_SIZE, store::MAX_FONT_SIZE);
        if (self.settings.font_size - clamped).abs() > f32::EPSILON {
            self.settings.font_size = clamped;
            self.save_settings();
        }
    }

    pub fn set_line_height_from_field(&mut self) {
        if let Some(v) = Settings::parse_line_height(&self.settings_ui.line_height_edit.text) {
            self.settings.line_height = v;
            self.save_settings();
        }
    }

    pub fn reset_line_height_field(&mut self) {
        self.settings_ui
            .line_height_edit
            .replace_text(Settings::format_line_height(self.settings.line_height));
    }

    pub fn set_typeface_from_field(&mut self) {
        self.settings.typeface = self.settings_ui.typeface_edit.text.clone();
        self.save_settings();
    }

    pub fn set_editor_width(&mut self, width: EditorWidth) {
        if self.settings.width != width {
            self.settings.width = width;
            self.save_settings();
        }
    }

    pub fn toggle_show_title(&mut self) {
        self.settings.show_title = !self.settings.show_title;
        self.save_settings();
    }

    pub fn toggle_show_progress(&mut self) {
        self.settings.show_progress = !self.settings.show_progress;
        self.save_settings();
    }

    pub fn toggle_show_counts(&mut self) {
        self.settings.show_counts = !self.settings.show_counts;
        self.save_settings();
    }

    pub fn export_logs(&mut self) {
        match crate::log::export_log() {
            Ok(path) => {
                self.settings_ui.exported_path = path.to_string_lossy().into_owned();
                self.settings_ui.export_error.clear();
            }
            Err(err) => {
                self.settings_ui.exported_path.clear();
                self.settings_ui.export_error = err;
            }
        }
    }

    #[cfg(test)]
    pub fn export_logs_to(&mut self, dir: &Path) {
        match crate::log::export_log_to(dir) {
            Ok(path) => {
                self.settings_ui.exported_path = path.to_string_lossy().into_owned();
                self.settings_ui.export_error.clear();
            }
            Err(err) => {
                self.settings_ui.exported_path.clear();
                self.settings_ui.export_error = err;
            }
        }
    }

    pub fn delete_folder(&mut self, folder: &str) {
        if self.dir.is_empty() || !self.has_folder(folder) {
            return;
        }
        for pos in 0..self.notes.len() {
            if is_inside(&self.notes[pos].folder, folder) && self.is_unsaved(pos) {
                self.save_now(pos, false);
            }
        }
        self.drop_readers_in(folder);
        let disk = Path::new(&self.dir).join(folder);
        if disk.exists() && fs::remove_dir_all(&disk).is_err() {
            self.show_notice(format!("Could not delete folder {}", folder_leaf(folder)));
            return;
        }
        let gone_notes: Vec<NoteId> = self
            .notes
            .iter()
            .filter(|n| is_inside(&n.folder, folder))
            .map(|n| n.id)
            .collect();
        for id in gone_notes {
            self.close_tab(Tab::Note(id));
            self.notes.retain(|n| n.id != id);
        }
        self.keep_created();

        let dir = PathBuf::from(&self.dir);
        let gone_books: Vec<(BookId, String)> = self
            .books
            .iter()
            .filter(|b| is_inside(&b.folder, folder))
            .map(|b| (b.id, b.data.hash.clone()))
            .collect();
        for (id, hash) in gone_books {
            self.close_tab(Tab::Book(id));
            self.books.retain(|b| b.id != id);
            store::remove_book_data(&dir, &hash);
        }
        self.subfolders.retain(|f| !is_inside(f, folder));
        self.expanded.retain(|f| !is_inside(f, folder));
        self.save_tabs();
    }

    pub fn rename_note(&mut self, id: NoteId, title: &str) {
        let Some(pos) = self.find_note_index(id) else {
            return;
        };
        if title.trim().is_empty() {
            return;
        }
        let folder = self.notes[pos].folder.clone();
        let unique = store::unique_title(&self.notes, &store::file_title(title), id, &folder);
        if unique == self.notes[pos].title {
            return;
        }
        self.notes[pos].title = unique.clone();
        self.notes[pos].key = store::join_folder(&folder, &unique);
        self.notes[pos].title_edit.replace_text(unique);
        if self.dir.is_empty() {
            return;
        }
        if self.is_unsaved(pos) {
            self.save_now(pos, false);
        } else {
            let dir = PathBuf::from(&self.dir);
            let file_name = store::note_file(&self.notes[pos], &self.notes[pos].title);
            let target = store::note_disk_path(&dir, &folder, &file_name);
            if !self.notes[pos].path.as_os_str().is_empty()
                && self.notes[pos].path != target
                && self.notes[pos].path.exists()
                && fs::rename(&self.notes[pos].path, &target).is_ok()
            {
                self.notes[pos].path = target;
                self.keep_created();
            }
        }
        self.save_tabs();
    }

    pub fn delete_note(&mut self, id: NoteId) {
        let Some(pos) = self.find_note_index(id) else {
            return;
        };
        if self.is_unsaved(pos) {
            self.save_now(pos, false);
        }
        let path = self.notes[pos].path.clone();
        if !path.as_os_str().is_empty() && path.exists() && fs::remove_file(&path).is_err() {
            self.show_notice(format!("Could not delete {}", self.notes[pos].title));
            return;
        }
        self.close_tab(Tab::Note(id));
        self.notes.retain(|n| n.id != id);
        self.keep_created();
        self.save_tabs();
    }

    pub fn rename_book(&mut self, id: BookId, title: &str) {
        if self.dir.is_empty() || title.trim().is_empty() {
            return;
        }
        let Some((folder, old_path, old_title)) = self
            .book(id)
            .map(|b| (b.folder.clone(), b.path.clone(), b.title.clone()))
        else {
            return;
        };
        if store::file_title(title) == old_title {
            return;
        }
        let dir = PathBuf::from(&self.dir);
        let target = store::free_file_path(&dir, &folder, title, ".epub");
        self.save_book_place(id);
        self.readers.remove(&id);
        if !old_path.as_os_str().is_empty()
            && old_path.exists()
            && fs::rename(&old_path, &target).is_err()
        {
            self.show_notice(format!("Could not rename {old_title}"));
            return;
        }
        let new_name = target
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_default();
        let new_title = target
            .file_stem()
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_else(|| store::file_title(title));
        let data_to_write = if let Some(book) = self.book_mut(id) {
            book.title = new_title;
            book.key = store::join_folder(&folder, &new_name);
            book.path = target;
            book.data.path = book.key.clone();
            Some(book.data.clone())
        } else {
            None
        };
        if let Some(data) = data_to_write {
            store::write_book_data(&dir, &data);
        }
        if self.current_book() == Some(id) {
            self.ensure_reader(id);
        }
        self.save_tabs();
    }

    pub fn delete_book(&mut self, id: BookId) {
        let Some((path, hash, title)) = self
            .book(id)
            .map(|b| (b.path.clone(), b.data.hash.clone(), b.title.clone()))
        else {
            return;
        };
        self.readers.remove(&id);
        self.book_failures.remove(&id);
        if !path.as_os_str().is_empty() && path.exists() && fs::remove_file(&path).is_err() {
            self.show_notice(format!("Could not delete {title}"));
            return;
        }
        self.close_tab(Tab::Book(id));
        self.books.retain(|b| b.id != id);
        if !self.dir.is_empty() {
            store::remove_book_data(Path::new(&self.dir), &hash);
        }
        self.save_tabs();
    }

    pub fn start_new_folder(&mut self, parent: &str) {
        self.close_popovers();
        self.sidebar_open = true;
        self.reveal(parent);
        self.sidebar_draft = TextEdit::default();
        self.sidebar_edit = Some(SidebarEdit::NewFolder {
            parent: parent.to_string(),
        });
    }

    pub fn start_rename_folder(&mut self, folder: &str) {
        self.close_popovers();
        let mut draft = TextEdit::new(folder_leaf(folder).to_string());
        let end = draft.text.len();
        draft.set_selection(0, end);
        self.sidebar_draft = draft;
        self.sidebar_edit = Some(SidebarEdit::RenameFolder(folder.to_string()));
    }

    pub fn start_rename_note(&mut self, id: NoteId) {
        self.close_popovers();
        let Some(title) = self.note(id).map(|n| n.title.clone()) else {
            return;
        };
        let mut draft = TextEdit::new(title);
        let end = draft.text.len();
        draft.set_selection(0, end);
        self.sidebar_draft = draft;
        self.sidebar_edit = Some(SidebarEdit::RenameNote(id));
    }

    pub fn start_rename_book(&mut self, id: BookId) {
        self.close_popovers();
        let Some(title) = self.book(id).map(|b| b.title.clone()) else {
            return;
        };
        let mut draft = TextEdit::new(title);
        let end = draft.text.len();
        draft.set_selection(0, end);
        self.sidebar_draft = draft;
        self.sidebar_edit = Some(SidebarEdit::RenameBook(id));
    }

    pub fn cancel_sidebar_edit(&mut self) {
        self.sidebar_edit = None;
        self.sidebar_draft = TextEdit::default();
    }

    pub fn commit_sidebar_edit(&mut self) {
        let Some(edit) = self.sidebar_edit.take() else {
            return;
        };
        let draft = self.sidebar_draft.text.trim().to_string();
        self.sidebar_draft = TextEdit::default();
        if draft.is_empty() {
            return;
        }
        match edit {
            SidebarEdit::NewFolder { parent } => {
                self.new_folder(&parent, &draft);
            }
            SidebarEdit::RenameFolder(folder) => {
                self.rename_folder(&folder, &draft);
            }
            SidebarEdit::RenameNote(id) => {
                self.rename_note(id, &draft);
            }
            SidebarEdit::RenameBook(id) => {
                self.rename_book(id, &draft);
            }
        }
    }

    pub fn confirm_delete(&mut self) {
        let Some(target) = self.delete_confirm.take() else {
            return;
        };
        match target {
            DeleteTarget::Note(id) => self.delete_note(id),
            DeleteTarget::Book(id) => self.delete_book(id),
            DeleteTarget::Folder(folder) => self.delete_folder(&folder),
            DeleteTarget::Items(items) => {
                self.sidebar_selection.clear();
                for entry in items {
                    match entry {
                        Entry::Note(id) => self.delete_note(id),
                        Entry::Book(id) => self.delete_book(id),
                    }
                }
            }
        }
    }

    fn book_hash_at(&self, idx: usize) -> String {
        if !self.books[idx].data.hash.is_empty() {
            return self.books[idx].data.hash.clone();
        }
        store::read_book_hash(&self.books[idx].path)
            .map(|(h, _)| h)
            .unwrap_or_default()
    }

    fn book_file_size(&self, idx: usize) -> i64 {
        if !self.books[idx].data.hash.is_empty() {
            return self.books[idx].data.size;
        }
        fs::metadata(&self.books[idx].path)
            .map(|m| m.len() as i64)
            .unwrap_or(-1)
    }

    fn find_duplicate_book(&self, size: i64, hash: &str) -> Option<usize> {
        (0..self.books.len())
            .find(|&idx| self.book_file_size(idx) == size && self.book_hash_at(idx) == hash)
    }

    /// Validates, deduplicates, and copies EPUB files into `folder`, returning
    /// the newly added `BookId`s and showing a notice toast.
    pub fn add_books(&mut self, paths: &[PathBuf], folder: &str) -> Vec<BookId> {
        let (added_ids, added_titles, known_titles, problems) =
            self.add_books_quiet(paths, folder);
        let notice = format_add_notice(&added_titles, &known_titles, &problems, folder, "book");
        if !notice.is_empty() {
            self.show_notice(notice);
        }
        if !added_ids.is_empty() {
            self.reveal(folder);
        }
        added_ids
    }

    fn add_books_quiet(
        &mut self,
        paths: &[PathBuf],
        folder: &str,
    ) -> (Vec<BookId>, Vec<String>, Vec<String>, Vec<String>) {
        let mut added_ids = Vec::new();
        let mut added_titles = Vec::new();
        let mut known_titles = Vec::new();
        let mut problems = Vec::new();
        if self.dir.is_empty() {
            return (added_ids, added_titles, known_titles, problems);
        }
        let dir = PathBuf::from(&self.dir);
        let now = self.now_unix();
        let mut sorted: Vec<&PathBuf> = paths.iter().collect();
        sorted.sort();

        for path in sorted {
            let name = path
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default();
            if !store::is_book_path(path) {
                problems.push(format!("{name} is not an EPUB book"));
                continue;
            }
            let Ok(bytes) = fs::read(path) else {
                problems.push(format!("cannot read {name}"));
                continue;
            };
            let size = bytes.len() as i64;
            let hash = store::hash_bytes(&bytes);
            if let Some(existing_idx) = self.find_duplicate_book(size, &hash) {
                known_titles.push(self.books[existing_idx].shown_title().to_string());
                continue;
            }
            if !bytes.starts_with(b"PK") {
                problems.push(format!("{name} is not an EPUB book"));
                continue;
            }
            let epub = match EpubBook::from_bytes(bytes) {
                Ok(b) => b,
                Err(err) => {
                    problems.push(format!("{name}: {err}"));
                    continue;
                }
            };
            let title = if !epub.title.trim().is_empty() {
                epub.title.trim().to_string()
            } else {
                path.file_stem()
                    .map(|s| s.to_string_lossy().into_owned())
                    .unwrap_or_else(|| "Untitled".to_string())
            };
            let target = store::free_file_path(&dir, folder, &title, ".epub");
            if let Some(parent) = target.parent() {
                let _ = fs::create_dir_all(parent);
            }
            if fs::copy(path, &target).is_err() {
                problems.push(format!("cannot copy {name}"));
                continue;
            }
            let file_name = target
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default();
            let file_stem = target
                .file_stem()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_else(|| title.clone());
            let key = store::join_folder(folder, &file_name);

            let mut data = self
                .loose_books
                .iter()
                .position(|d| d.hash == hash)
                .map(|i| self.loose_books.remove(i))
                .unwrap_or_default();
            data.hash = hash;
            data.size = size;
            data.path = key.clone();
            data.title = title.clone();
            data.authors = epub.authors.join(", ");
            if data.added_at <= 0.0 {
                data.added_at = now;
            }
            store::write_book_data(&dir, &data);

            let id = BookId(self.next_book_id);
            self.next_book_id += 1;
            self.books.push(BookFile {
                id,
                title: file_stem,
                folder: folder.to_string(),
                key,
                path: target,
                created: data.added_at,
                data,
            });
            added_ids.push(id);
            added_titles.push(title);
        }

        (added_ids, added_titles, known_titles, problems)
    }

    fn import_note_file(&mut self, path: &Path, folder: &str) -> Result<(NoteId, String), String> {
        let name = path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "Untitled.md".to_string());
        let raw_title = path
            .file_stem()
            .map(|s| s.to_string_lossy().into_owned())
            .unwrap_or_else(|| "Untitled".to_string());

        // If the dropped file is already inside the open workspace, open it directly.
        if let Ok(canon) = path.canonicalize().map(strip_windows_verbatim)
            && let Some(existing) = self.notes.iter().find(|n| {
                n.path
                    .canonicalize()
                    .map(strip_windows_verbatim)
                    .is_ok_and(|p| p == canon)
            })
        {
            return Ok((existing.id, existing.title.clone()));
        }

        let contents = fs::read_to_string(path).map_err(|_| format!("cannot read {name}"))?;
        let id = NoteId(self.next_note_id);
        self.next_note_id += 1;
        let safe = store::file_title(&raw_title);
        let unique = store::unique_title(&self.notes, &safe, id, folder);
        let now = self.now_unix();
        let mut note = Note::new_loaded(
            id,
            unique.clone(),
            folder.to_string(),
            contents.trim_end().to_string(),
            now,
            now,
        );
        note.dirty = true;
        self.notes.push(note);
        let pos = self.notes.len() - 1;
        self.save_now(pos, false);
        self.keep_created();
        Ok((id, unique))
    }

    fn attach_picture_file(&self, path: &Path) -> Result<String, String> {
        let dir = Path::new(&self.dir);
        let name = path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "image.png".to_string());
        if let Ok(canon) = path.canonicalize().map(strip_windows_verbatim)
            && let Ok(root_canon) = dir.canonicalize().map(strip_windows_verbatim)
            && let Ok(rel) = canon.strip_prefix(&root_canon)
        {
            return Ok(links::link_target(&rel.to_string_lossy()));
        }
        let att_dir = dir.join(store::ATTACHMENTS_DIR);
        fs::create_dir_all(&att_dir).map_err(|_| format!("cannot create attachments for {name}"))?;
        let free = store::free_attachment_name(&att_dir, &name);
        fs::copy(path, att_dir.join(&free)).map_err(|_| format!("cannot copy {name}"))?;
        Ok(links::link_target(&format!(
            "{}/{free}",
            store::ATTACHMENTS_DIR
        )))
    }

    fn import_dropped_dir(
        &mut self,
        src_dir: &Path,
        parent: &str,
        added_notes: &mut Vec<NoteId>,
        added_books: &mut Vec<BookId>,
        problems: &mut Vec<String>,
    ) {
        let dir_name = src_dir
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "Imported".to_string());
        let Some(target_folder) = self.new_folder(parent, &dir_name) else {
            problems.push(format!("cannot create folder {dir_name}"));
            return;
        };
        let Ok(entries) = fs::read_dir(src_dir) else {
            return;
        };
        let mut child_paths: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
        child_paths.sort();
        let mut child_books = Vec::new();
        for child in child_paths {
            let Some(name) = child.file_name().map(|n| n.to_string_lossy().into_owned()) else {
                continue;
            };
            if name.starts_with('.') {
                continue;
            }
            if child.is_dir() {
                self.import_dropped_dir(&child, &target_folder, added_notes, added_books, problems);
            } else if store::is_book_path(&child) {
                child_books.push(child);
            } else if store::is_note_path(&child) {
                match self.import_note_file(&child, &target_folder) {
                    Ok((id, _)) => added_notes.push(id),
                    Err(err) => problems.push(err),
                }
            }
        }
        if !child_books.is_empty() {
            let (ids, _, _, probs) = self.add_books_quiet(&child_books, &target_folder);
            added_books.extend(ids);
            problems.extend(probs);
        }
    }

    /// Handles OS files/folders dropped onto the window or a specific sidebar folder.
    pub fn drop_files(&mut self, paths: &[PathBuf], explicit_folder: Option<&str>) {
        self.drop_hover = None;
        if paths.is_empty() {
            return;
        }
        if self.dir.is_empty() {
            if let Some(dir) = paths.iter().find(|p| p.is_dir()) {
                self.open_folder(&dir.to_string_lossy());
            } else {
                self.show_notice("Open a folder first to drop notes or books");
            }
            return;
        }

        let target_folder = match explicit_folder {
            Some(f) => f.to_string(),
            None => self
                .current_note()
                .and_then(|id| self.note(id))
                .map(|n| n.folder.clone())
                .unwrap_or_default(),
        };

        let mut book_paths = Vec::new();
        let mut note_paths = Vec::new();
        let mut pic_paths = Vec::new();
        let mut dir_paths = Vec::new();
        let mut problems = Vec::new();

        for path in paths {
            if path.is_dir() {
                dir_paths.push(path.clone());
            } else if store::is_book_path(path) {
                book_paths.push(path.clone());
            } else if store::is_note_path(path) {
                note_paths.push(path.clone());
            } else if store::is_picture_path(path) {
                pic_paths.push(path.clone());
            } else if let Some(name) = path.file_name().map(|n| n.to_string_lossy().into_owned()) {
                problems.push(format!("{name} is not supported"));
            }
        }

        let mut added_book_ids = Vec::new();
        let mut added_book_titles = Vec::new();
        let mut known_book_titles = Vec::new();
        if !book_paths.is_empty() {
            let (ids, titles, known, probs) = self.add_books_quiet(&book_paths, &target_folder);
            added_book_ids.extend(ids);
            added_book_titles.extend(titles);
            known_book_titles.extend(known);
            problems.extend(probs);
        }

        let mut added_note_ids = Vec::new();
        let mut added_note_titles = Vec::new();
        for path in &note_paths {
            match self.import_note_file(path, &target_folder) {
                Ok((id, title)) => {
                    added_note_ids.push(id);
                    added_note_titles.push(title);
                }
                Err(err) => problems.push(err),
            }
        }

        let mut attached_lines = Vec::new();
        for path in &pic_paths {
            match self.attach_picture_file(path) {
                Ok(target) => attached_lines.push(format!("![]({target})")),
                Err(err) => problems.push(err),
            }
        }
        if !attached_lines.is_empty()
            && let Some(note_id) = self.current_note()
        {
            let addition = attached_lines.join("\n");
            if let Some(note) = self.note_mut(note_id) {
                let mut text = note.body_edit.text.clone();
                if !text.is_empty() && !text.ends_with('\n') {
                    text.push('\n');
                }
                if !text.is_empty() && !text.ends_with("\n\n") {
                    text.push('\n');
                }
                text.push_str(&addition);
                let end = text.len();
                note.body_edit.replace_text(text);
                note.body_edit.set_caret(end);
            }
            self.mark_body_dirty(note_id);
        }

        let mut dir_notes = Vec::new();
        let mut dir_books = Vec::new();
        for dir in &dir_paths {
            self.import_dropped_dir(
                dir,
                &target_folder,
                &mut dir_notes,
                &mut dir_books,
                &mut problems,
            );
        }

        if !added_book_ids.is_empty()
            || !added_note_ids.is_empty()
            || !dir_paths.is_empty()
        {
            self.reveal(&target_folder);
        }

        // Open a single dropped note or book right away when dropped directly on the window.
        if explicit_folder.is_none() && dir_paths.is_empty() {
            if added_note_ids.len() == 1 && added_book_ids.is_empty() && attached_lines.is_empty() {
                self.open_note(added_note_ids[0]);
            } else if added_book_ids.len() == 1
                && added_note_ids.is_empty()
                && attached_lines.is_empty()
                && self.current_note().is_none()
            {
                self.open_book(added_book_ids[0]);
            }
        }

        let mut parts = Vec::new();
        let into = if target_folder.is_empty() {
            String::new()
        } else {
            format!(" to {}", folder_leaf(&target_folder))
        };
        let total_books = added_book_titles.len() + dir_books.len();
        let total_notes = added_note_titles.len() + dir_notes.len();
        if total_books == 1 && added_book_titles.len() == 1 {
            parts.push(format!("Added {}{into}", added_book_titles[0]));
        } else if total_books > 0 {
            parts.push(format!("Added {}{into}", plural(total_books as i64, "book")));
        }
        if total_notes == 1 && added_note_titles.len() == 1 {
            parts.push(format!("Added {}{into}", added_note_titles[0]));
        } else if total_notes > 0 {
            parts.push(format!("Added {}{into}", plural(total_notes as i64, "note")));
        }
        if !attached_lines.is_empty() {
            parts.push(format!(
                "Attached {}",
                plural(attached_lines.len() as i64, "image")
            ));
        }
        if known_book_titles.len() == 1 {
            parts.push(format!("{} is already in your library", known_book_titles[0]));
        } else if known_book_titles.len() > 1 {
            parts.push(format!(
                "{} are already in your library",
                plural(known_book_titles.len() as i64, "book")
            ));
        }
        parts.extend(problems);
        if !parts.is_empty() {
            self.show_notice(parts.join(" · "));
        }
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

fn format_add_notice(
    added: &[String],
    known: &[String],
    problems: &[String],
    folder: &str,
    noun: &str,
) -> String {
    let mut parts = Vec::new();
    let into = if folder.is_empty() {
        String::new()
    } else {
        format!(" to {}", folder_leaf(folder))
    };
    match added.len() {
        0 => {}
        1 => parts.push(format!("Added {}{into}", added[0])),
        n => parts.push(format!("Added {}{into}", plural(n as i64, noun))),
    }
    match known.len() {
        0 => {}
        1 => parts.push(format!("{} is already in your library", known[0])),
        n => parts.push(format!("{} are already in your library", plural(n as i64, noun))),
    }
    parts.extend(problems.iter().cloned());
    parts.join(" · ")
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

/// Formats relative elapsed time (`"Just now"`, `"5m ago"`, `"Yesterday"`, …).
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

/// `"3 notes"`, `"2 books"`, or `"2 notes and 1 book"`.
pub fn count_entries_label(items: &[Entry]) -> String {
    let notes = items
        .iter()
        .filter(|e| matches!(e, Entry::Note(_)))
        .count();
    let books = items.len() - notes;
    let fmt = |n: usize, noun: &str| {
        if n == 1 {
            format!("1 {noun}")
        } else {
            format!("{n} {noun}s")
        }
    };
    match (notes, books) {
        (n, 0) => fmt(n, "note"),
        (0, b) => fmt(b, "book"),
        (n, b) => format!("{} and {}", fmt(n, "note"), fmt(b, "book")),
    }
}

/// Chapter label (`"Ch. 1"` or chapter title) for highlight cards in the Notes panel.
pub fn highlight_place_label(chapter: &str) -> String {
    let (num, _) = numbered(chapter);
    if !num.is_empty() {
        format!("Ch. {num}")
    } else {
        chapter.trim().to_string()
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
        ws.set_title(id, "Renamed Note");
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
