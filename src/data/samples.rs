//! Deterministic sample workspaces for headless `--scene` snapshots and tests.

use std::path::PathBuf;

use super::state::StateDb;
use super::{BookData, BookFile, BookId, Note, NoteId, Tab, Workspace};

const SAMPLE_NOW: f64 = 1_764_620_000.0;

fn sample_workspace(hour: u32, last: Option<Tab>) -> Workspace {
    let mut ws = Workspace::empty(StateDb::memory());
    ws.dir = "/Users/jorda/Notes/Commonplace".to_string();
    ws.folders = vec![
        "/Users/jorda/Notes/Commonplace".to_string(),
        "/Users/jorda/Notes/University".to_string(),
        "/Users/jorda/Notes/Reading Log".to_string(),
    ];
    ws.subfolders = vec![
        "Essays".to_string(),
        "Reading".to_string(),
        "Uni".to_string(),
        "Uni/Algorithms".to_string(),
    ];
    ws.expanded.insert("Reading".to_string());
    ws.fixed_now = Some(SAMPLE_NOW);
    ws.fixed_hour = Some(hour);

    ws.notes = vec![
        Note::new_loaded(
            NoteId(0),
            "On Illuminated Manuscripts".to_string(),
            "Essays".to_string(),
            "# Marginalia & Halftones\n\nThe Limbourg brothers painted **February** with an economy of white snow and dark woodsmoke that still reads cleanly when reduced to halftone dots on dark vellum. Marginalia were never decoration; they were a reader's conversation across centuries.\n\n## Craft & Materials\n\n- [x] Prepare vellum and oak-gall ink\n- [ ] Compare *Tres Riches Heures* with [[Whiteness of the Whale]]\n- [ ] Check ~~lead white~~ chalk ground notes in [Typography & Optical Size](../Typography%20%26%20Optical%20Size.md)\n\n> A margin is an invitation to answer the text, not merely an empty border.\n\nSee also <u>rubricated initials</u>, inline `halftone(luma)`, and [[Missing Note]].\n\n```rust\nfn dither(luma: f32, threshold: f32) -> bool {\n    // Classic ordered halftone dot\n    luma > threshold\n}\n```"
                .to_string(),
            SAMPLE_NOW - 2.0 * 3600.0,
            SAMPLE_NOW - 10.0 * 86400.0,
        ),
        Note::new_loaded(
            NoteId(1),
            "Whiteness of the Whale".to_string(),
            "Reading".to_string(),
            "Melville turns absence of colour into a catalogue of dread, piling up albatrosses, polar bears, and marble tombs until the blank page itself feels haunted.\n\n## Passages\n\n> Is it that by its indefiniteness it shadows forth the heartless voids and immensities of the universe?\n\nLinked from [[On Illuminated Manuscripts]]."
                .to_string(),
            SAMPLE_NOW - 5.0 * 3600.0,
            SAMPLE_NOW - 3.0 * 86400.0,
        ),
        Note::new_loaded(
            NoteId(2),
            "Typography & Optical Size".to_string(),
            String::new(),
            "Variable fonts allow a single typeface to breathe at 30 px display sizes while tightening subtly for dense marginalia."
                .to_string(),
            SAMPLE_NOW - 86400.0,
            SAMPLE_NOW - 5.0 * 86400.0,
        ),
        Note::new_loaded(
            NoteId(3),
            "B-Trees and Cache Lines".to_string(),
            "Uni/Algorithms".to_string(),
            "Branching factor should match the memory hierarchy rather than pointer-chasing binary nodes."
                .to_string(),
            SAMPLE_NOW - 4.0 * 86400.0,
            SAMPLE_NOW - 14.0 * 86400.0,
        ),
        Note::new_loaded(
            NoteId(4),
            "Commonplace Index".to_string(),
            String::new(),
            "Index of active notebooks and reading threads.".to_string(),
            SAMPLE_NOW - 10.0 * 86400.0,
            SAMPLE_NOW - 20.0 * 86400.0,
        ),
    ];
    ws.next_note_id = ws.notes.len();

    ws.books = vec![
        BookFile {
            id: BookId(0),
            title: "Moby-Dick".to_string(),
            folder: "Reading".to_string(),
            key: "Reading/Moby-Dick.epub".to_string(),
            path: PathBuf::new(),
            created: SAMPLE_NOW - 30.0 * 86400.0,
            data: BookData {
                hash: "1a2b3c4d5e6f7081".to_string(),
                path: "Reading/Moby-Dick.epub".to_string(),
                title: "Moby-Dick; or, The Whale".to_string(),
                authors: "Herman Melville".to_string(),
                progress: 0.34,
                page: 246,
                pages: 724,
                chapter: "XLII: The Whiteness of the Whale".to_string(),
                added_at: SAMPLE_NOW - 30.0 * 86400.0,
                opened_at: SAMPLE_NOW - 1800.0,
                finished_at: 0.0,
            },
        },
        BookFile {
            id: BookId(1),
            title: "The Elements of Typographic Style".to_string(),
            folder: String::new(),
            key: "The Elements of Typographic Style.epub".to_string(),
            path: PathBuf::new(),
            created: SAMPLE_NOW - 18.0 * 86400.0,
            data: BookData {
                hash: "9f8e7d6c5b4a3210".to_string(),
                path: "The Elements of Typographic Style.epub".to_string(),
                title: "The Elements of Typographic Style".to_string(),
                authors: "Robert Bringhurst".to_string(),
                progress: 0.68,
                page: 214,
                pages: 315,
                chapter: "Chapter 4: Structural Forms & Devices".to_string(),
                added_at: SAMPLE_NOW - 18.0 * 86400.0,
                opened_at: SAMPLE_NOW - 2.0 * 86400.0,
                finished_at: 0.0,
            },
        },
        BookFile {
            id: BookId(2),
            title: "Invisible Cities".to_string(),
            folder: "Reading".to_string(),
            key: "Reading/Invisible Cities.epub".to_string(),
            path: PathBuf::new(),
            created: SAMPLE_NOW - 22.0 * 86400.0,
            data: BookData {
                hash: "a1b2c3d4e5f60718".to_string(),
                path: "Reading/Invisible Cities.epub".to_string(),
                title: "Invisible Cities".to_string(),
                authors: "Italo Calvino".to_string(),
                progress: 0.12,
                page: 19,
                pages: 165,
                chapter: "I: Cities & Memory".to_string(),
                added_at: SAMPLE_NOW - 22.0 * 86400.0,
                opened_at: SAMPLE_NOW - 5.0 * 86400.0,
                finished_at: 0.0,
            },
        },
        BookFile {
            id: BookId(3),
            title: "Meditations".to_string(),
            folder: String::new(),
            key: "Meditations.epub".to_string(),
            path: PathBuf::new(),
            created: SAMPLE_NOW - 40.0 * 86400.0,
            data: BookData {
                hash: "0011223344556677".to_string(),
                path: "Meditations.epub".to_string(),
                title: "Meditations".to_string(),
                authors: "Marcus Aurelius".to_string(),
                progress: 1.0,
                page: 204,
                pages: 204,
                chapter: "XII: Book Twelve".to_string(),
                added_at: SAMPLE_NOW - 40.0 * 86400.0,
                opened_at: SAMPLE_NOW - 12.0 * 86400.0,
                finished_at: SAMPLE_NOW - 12.0 * 86400.0,
            },
        },
    ];

    let home = ws.new_home_tab();
    ws.tabs = vec![home];
    ws.on_screen = home;
    ws.last_opened = last;
    ws
}

pub fn apply_home_book(ws: &mut Workspace) {
    *ws = sample_workspace(14, Some(Tab::Book(BookId(0))));
}

pub fn apply_home_note(ws: &mut Workspace) {
    *ws = sample_workspace(20, Some(Tab::Note(NoteId(0))));
}

pub fn apply_home_morning(ws: &mut Workspace) {
    *ws = sample_workspace(8, Some(Tab::Book(BookId(0))));
}

pub fn apply_empty_folder(ws: &mut Workspace) {
    *ws = Workspace::empty(StateDb::memory());
    let home = ws.new_home_tab();
    ws.tabs = vec![home];
    ws.on_screen = home;
    ws.dir = "/Users/jorda/Notes/Fresh".to_string();
    ws.folders = vec![ws.dir.clone()];
    ws.fixed_now = Some(SAMPLE_NOW);
    ws.fixed_hour = Some(14);
}

pub fn apply_no_folder(ws: &mut Workspace) {
    *ws = Workspace::empty(StateDb::memory());
}

pub fn apply_recents_popover(ws: &mut Workspace) {
    *ws = sample_workspace(14, Some(Tab::Book(BookId(0))));
    ws.recents_open = true;
}

pub fn apply_editor(ws: &mut Workspace) {
    *ws = sample_workspace(14, Some(Tab::Note(NoteId(0))));
    ws.open_note(NoteId(0));
}

pub fn apply_editor_picker(ws: &mut Workspace) {
    *ws = sample_workspace(14, Some(Tab::Note(NoteId(0))));
    ws.open_note(NoteId(0));
    if let Some(note) = ws.note_mut(NoteId(0)) {
        let mut text = note.body_edit.text.clone();
        text.push_str("\n\nSee also [](/");
        let end = text.len();
        note.body_edit.replace_text(text);
        note.body_edit.set_caret(end);
        note.body_edit.focused = true;
    }
    let notes = ws.suggest_notes("", NoteId(0), 8);
    let slash = ws
        .note(NoteId(0))
        .map(|n| n.body_edit.text.len().saturating_sub(1));
    ws.link_picker = super::LinkList {
        slash,
        query: String::new(),
        notes,
        chosen: 0,
        closed: None,
    };
}

pub fn apply_editor_error(ws: &mut Workspace) {
    *ws = sample_workspace(14, Some(Tab::Note(NoteId(0))));
    ws.open_note(NoteId(0));
    if let Some(note) = ws.note_mut(NoteId(0)) {
        note.error = "Permission denied while writing Essays/On Illuminated Manuscripts.md"
            .to_string();
    }
}
