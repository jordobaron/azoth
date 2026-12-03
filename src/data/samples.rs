//! Deterministic sample workspaces for headless `--scene` snapshots and tests.

use std::cell::RefCell;
use std::path::PathBuf;

use crate::book::epub::{EpubBook, TocEntry};
use crate::book::reader::{BookReader, Position, ReaderLayoutSettings};

use super::state::StateDb;
use super::{BookData, BookFile, BookId, Highlight, Note, NoteId, ReaderPanel, Tab, Workspace};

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
            "Melville turns absence of colour into a catalogue of dread, piling up albatrosses, polar bears, and marble tombs until the blank page itself feels haunted.\n\n## Passages\n\n> Is it that by its indefiniteness it shadows forth the heartless voids and immensities of the universe?\n\nFrom [Chapter 42 · The Whiteness of the Whale](Moby-Dick.epub#ch2.xhtml@0) and linked from [[On Illuminated Manuscripts]]."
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
                size: 1_240_000,
                path: "Reading/Moby-Dick.epub".to_string(),
                title: "Moby-Dick; or, The Whale".to_string(),
                authors: "Herman Melville".to_string(),
                section: "ch2.xhtml".to_string(),
                offset: 0,
                progress: 0.34,
                page: 246,
                pages: 724,
                chapter: "XLII: The Whiteness of the Whale".to_string(),
                added_at: SAMPLE_NOW - 30.0 * 86400.0,
                opened_at: SAMPLE_NOW - 1800.0,
                finished_at: 0.0,
                highlights: Vec::new(),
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
                size: 840_000,
                path: "The Elements of Typographic Style.epub".to_string(),
                title: "The Elements of Typographic Style".to_string(),
                authors: "Robert Bringhurst".to_string(),
                section: String::new(),
                offset: 0,
                progress: 0.68,
                page: 214,
                pages: 315,
                chapter: "Chapter 4: Structural Forms & Devices".to_string(),
                added_at: SAMPLE_NOW - 18.0 * 86400.0,
                opened_at: SAMPLE_NOW - 2.0 * 86400.0,
                finished_at: 0.0,
                highlights: Vec::new(),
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
                size: 420_000,
                path: "Reading/Invisible Cities.epub".to_string(),
                title: "Invisible Cities".to_string(),
                authors: "Italo Calvino".to_string(),
                section: String::new(),
                offset: 0,
                progress: 0.12,
                page: 19,
                pages: 165,
                chapter: "I: Cities & Memory".to_string(),
                added_at: SAMPLE_NOW - 22.0 * 86400.0,
                opened_at: SAMPLE_NOW - 5.0 * 86400.0,
                finished_at: 0.0,
                highlights: Vec::new(),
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
                size: 510_000,
                path: "Meditations.epub".to_string(),
                title: "Meditations".to_string(),
                authors: "Marcus Aurelius".to_string(),
                section: String::new(),
                offset: 0,
                progress: 1.0,
                page: 204,
                pages: 204,
                chapter: "XII: Book Twelve".to_string(),
                added_at: SAMPLE_NOW - 40.0 * 86400.0,
                opened_at: SAMPLE_NOW - 12.0 * 86400.0,
                finished_at: SAMPLE_NOW - 12.0 * 86400.0,
                highlights: Vec::new(),
            },
        },
    ];

    ws.next_book_id = ws.books.len();
    attach_sample_moby_dick(&mut ws);

    let home = ws.new_home_tab();
    ws.tabs = vec![home];
    ws.on_screen = home;
    ws.last_opened = last;
    ws
}

fn attach_sample_moby_dick(ws: &mut Workspace) {
    let ch1 = r#"<html><body>
<h1>I. Loomings</h1>
<p>Call me Ishmael. Some years ago&#8212;never mind how long precisely&#8212;having little or no money in my purse, and nothing particular to interest me on shore, I thought I would sail about a little and see the watery part of the world. It is a way I have of driving off the spleen and regulating the circulation.</p>
<p>Whenever I find myself growing grim about the mouth; whenever it is a damp, drizzly November in my soul; whenever I find myself involuntarily pausing before coffin warehouses, and bringing up the rear of every funeral I meet; then, I account it high time to get to sea as soon as I can.</p>
<p>There now is your insular city of the Manhattoes, belted round by wharves as Indian isles by coral reefs&#8212;commerce surrounds it with her surf. Right and left, the streets take you waterward. Its extreme downtown is the battery, where that noble mole is washed by waves, and cooled by breezes, which a few hours previous were out of sight of land. Look at the crowds of water-gazers there.</p>
<p>Circumambulate the city of a dreamy Sabbath afternoon. Go from Corlears Hook to Coenties Slip, and from thence, by Whitehall, northward. What do you see?&#8212;Posted like silent sentinels all around the town, stand thousands upon thousands of mortal men fixed in ocean reveries. Some leaning against the spiles; some seated upon the pier-heads; some looking over the bulwarks of ships from China; some high aloft in the rigging, as if striving to get a still better seaward peep.</p>
</body></html>"#;

    let ch2 = r#"<html><body>
<h1>XLII. The Whiteness of the Whale</h1>
<p>What the white whale was to Ahab, has been hinted; what, at times, he was to me, as yet remains unsaid. Aside from those more obvious considerations touching Moby Dick, which could not but occasionally awaken in any man&#8217;s soul some alarm, there was another thought, or rather vague, nameless horror concerning him, which at times by its intensity completely overpowered all the rest; and yet so mystical and well nigh ineffable was it, that I almost despair of putting it in a comprehensible form. It was the <em>whiteness</em> of the whale that above all things appalled me.</p>
<p>Though in many natural objects, whiteness refiningly enhances beauty, as if imparting some special virtue of its own, as in marbles, japonicas, and pearls; and though various nations have in some way recognised a certain royal preeminence in this hue; yet for all these accumulated associations, with whatever is sweet, and honorable, and sublime, there yet lurks an elusive something in the innermost idea of this hue, which strikes more of panic to the soul than that redness which affrights in blood.</p>
<blockquote><p>Is it that by its indefiniteness it shadows forth the heartless voids and immensities of the universe, and thus stabs us from behind with the thought of annihilation, when beholding the white depths of the milky way?</p></blockquote>
<p>Or is it, that as in essence whiteness is not so much a color as the visible absence of color; and at the same time the concrete of all colors; is it for these reasons that there is such a dumb blankness, full of meaning, in a wide landscape of snows&#8212;a colorless, all-color of atheism from which we shrink?</p>
<hr/>
<p>And when we consider that other theory of the natural philosophers, that all other earthly hues&#8212;every stately or lovely emblazoning&#8212;are but subtle deceits, not actually inherent in substances, but only laid on from without; so that all deified Nature absolutely paints like the harlot, whose allurements cover nothing but the charnel-house within; and when we proceed further, and consider that the mystical cosmetic which produces every one of her hues, the great principle of light, for ever remains white or colorless in itself, the palsied universe lies before us a leper.</p>
<p>And of all these things the Albino whale was the symbol. Wonder ye then at the fiery hunt? See also <a href="ch1.xhtml">Loomings</a> for the opening voyage.</p>
</body></html>"#;

    let ch3 = r#"<html><body>
<h1>XCVI. The Try-Works</h1>
<p>Besides her hoisted boats, an American whaler is outwardly distinguished by her try-works. She presents the curious anomaly of the most solid masonry joining with oak and hemp in constituting the completed ship. It is as if from the open field a brick-kiln were transported to her planks.</p>
<p>Look not too long in the face of the fire, O man! Never dream with thy hand on the helm! Turn not thy back to the compass; accept the first hint of the hitching tiller; believe not the artificial fire, when its redness makes all things look ghastly. To-morrow, in the natural sun, the skies will be bright; those who glared like devils in the forking flames, the morn will show in far other, at least gentler, relief; the glorious, golden, glad sun, the only true lamp&#8212;all others but liars!</p>
</body></html>"#;

    let epub = EpubBook::from_sample(
        "Moby-Dick; or, The Whale".to_string(),
        vec!["Herman Melville".to_string()],
        vec![
            TocEntry {
                title: "I: Loomings".to_string(),
                target: "ch1.xhtml".to_string(),
                children: Vec::new(),
            },
            TocEntry {
                title: "XLII: The Whiteness of the Whale".to_string(),
                target: "ch2.xhtml".to_string(),
                children: Vec::new(),
            },
            TocEntry {
                title: "XCVI: The Try-Works".to_string(),
                target: "ch3.xhtml".to_string(),
                children: Vec::new(),
            },
        ],
        vec![
            ("ch1.xhtml".to_string(), ch1.to_string()),
            ("ch2.xhtml".to_string(), ch2.to_string()),
            ("ch3.xhtml".to_string(), ch3.to_string()),
        ],
    );

    let mut reader = BookReader::new(epub, ReaderLayoutSettings::from_settings(&ws.settings));
    reader.position = Position {
        section: 1,
        offset: 0,
    };

    let quote_one = "It was the whiteness of the whale that above all things appalled me.";
    let (f1, s1) = reader.anchor_highlight(1, 0, 0, quote_one);
    let quote_two = "Is it that by its indefiniteness it shadows forth the heartless voids and immensities of the universe";
    let (f2, s2) = reader.anchor_highlight(1, 0, 0, quote_two);

    if let Some(book) = ws.book_mut(BookId(0)) {
        book.data.highlights = vec![
            Highlight {
                section: "ch2.xhtml".to_string(),
                first: f1,
                stop: s1,
                words: quote_one.to_string(),
                chapter: "XLII: The Whiteness of the Whale".to_string(),
                page: 3,
                created_at: SAMPLE_NOW - 7200.0,
            },
            Highlight {
                section: "ch2.xhtml".to_string(),
                first: f2,
                stop: s2,
                words: quote_two.to_string(),
                chapter: "XLII: The Whiteness of the Whale".to_string(),
                page: 3,
                created_at: SAMPLE_NOW - 3600.0,
            },
        ];
    }

    ws.readers.insert(BookId(0), RefCell::new(reader));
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

pub fn apply_reader(ws: &mut Workspace) {
    *ws = sample_workspace(14, Some(Tab::Book(BookId(0))));
    ws.open_book(BookId(0));
}

pub fn apply_reader_contents(ws: &mut Workspace) {
    apply_reader(ws);
    ws.reader_panel = ReaderPanel::Contents;
}

pub fn apply_reader_notes(ws: &mut Workspace) {
    apply_reader(ws);
    ws.reader_panel = ReaderPanel::Notes;
}

pub fn apply_reader_display(ws: &mut Workspace) {
    apply_reader(ws);
    ws.reader_panel = ReaderPanel::Display;
}

pub fn apply_settings(ws: &mut Workspace) {
    apply_home_book(ws);
    ws.open_settings();
    ws.settings_ui.section = super::SettingsSection::Editor;
}

pub fn apply_settings_about_update(ws: &mut Workspace) {
    apply_home_book(ws);
    ws.open_settings();
    ws.settings_ui.section = super::SettingsSection::About;
    let mut info = velopack::UpdateInfo::default();
    info.TargetFullRelease.Version = "0.4.0-beta".to_string();
    ws.update_status = crate::update::UpdateStatus::Available {
        version: "0.4.0-beta".to_string(),
        info: Box::new(info),
    };
}

pub fn apply_palette_commands(ws: &mut Workspace) {
    apply_editor(ws);
    ws.open_palette(super::PaletteKind::Commands);
}

pub fn apply_palette_files(ws: &mut Workspace) {
    apply_home_book(ws);
    ws.open_palette(super::PaletteKind::Files);
}
