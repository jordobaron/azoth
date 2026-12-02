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
        Note {
            id: NoteId(0),
            title: "On Illuminated Manuscripts".to_string(),
            folder: "Essays".to_string(),
            key: "Essays/On Illuminated Manuscripts".to_string(),
            path: PathBuf::new(),
            modified: SAMPLE_NOW - 2.0 * 3600.0,
            created: SAMPLE_NOW - 10.0 * 86400.0,
            excerpt: Some(
                "# On Illuminated Manuscripts\n\nThe Limbourg brothers painted **February** with an economy of white snow and dark woodsmoke that still reads cleanly when reduced to halftone dots on dark vellum. Marginalia were never decoration; they were a reader's conversation across centuries."
                    .to_string(),
            ),
        },
        Note {
            id: NoteId(1),
            title: "Whiteness of the Whale".to_string(),
            folder: "Reading".to_string(),
            key: "Reading/Whiteness of the Whale".to_string(),
            path: PathBuf::new(),
            modified: SAMPLE_NOW - 5.0 * 3600.0,
            created: SAMPLE_NOW - 3.0 * 86400.0,
            excerpt: Some(
                "Melville turns absence of colour into a catalogue of dread, piling up albatrosses, polar bears, and marble tombs until the blank page itself feels haunted."
                    .to_string(),
            ),
        },
        Note {
            id: NoteId(2),
            title: "Typography & Optical Size".to_string(),
            folder: String::new(),
            key: "Typography & Optical Size".to_string(),
            path: PathBuf::new(),
            modified: SAMPLE_NOW - 86400.0,
            created: SAMPLE_NOW - 5.0 * 86400.0,
            excerpt: Some(
                "Variable fonts allow a single typeface to breathe at 30 px display sizes while tightening subtly for dense marginalia."
                    .to_string(),
            ),
        },
        Note {
            id: NoteId(3),
            title: "B-Trees and Cache Lines".to_string(),
            folder: "Uni/Algorithms".to_string(),
            key: "Uni/Algorithms/B-Trees and Cache Lines".to_string(),
            path: PathBuf::new(),
            modified: SAMPLE_NOW - 4.0 * 86400.0,
            created: SAMPLE_NOW - 14.0 * 86400.0,
            excerpt: Some(
                "Branching factor should match the memory hierarchy rather than pointer-chasing binary nodes."
                    .to_string(),
            ),
        },
        Note {
            id: NoteId(4),
            title: "Commonplace Index".to_string(),
            folder: String::new(),
            key: "Commonplace Index".to_string(),
            path: PathBuf::new(),
            modified: SAMPLE_NOW - 10.0 * 86400.0,
            created: SAMPLE_NOW - 20.0 * 86400.0,
            excerpt: Some("Index of active notebooks and reading threads.".to_string()),
        },
    ];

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
