//! Azoth: Markdown notes and EPUB reader, built on Rune.

#![forbid(unsafe_code)]
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod art;
mod book;
mod covers;
mod data;
mod editor;
mod icons;
mod log;
mod theme;
mod ui;
mod update;

use rune::{App, AppSpec, ColorScheme, Tx};

use crate::data::Workspace;
use crate::data::samples;

fn poll_workspace(ws: &mut Workspace, _time_s: f64, tx: &mut Tx) -> bool {
    let mut changed = ws.save_due();
    changed |= ws.work_book_ahead(std::time::Duration::from_millis(4));
    changed |= ws.poll_updates();
    if let Some(wait) = ws.next_save_wait() {
        tx.wake_after(wait);
    }
    if ws.update_status.is_busy() {
        tx.wake_after(std::time::Duration::from_millis(100));
    }
    changed
}

fn app_spec() -> AppSpec<Workspace> {
    AppSpec {
        min_size: Some(theme::MIN_WINDOW_SIZE),
        fonts: theme::FONTS,
        families: theme::FAMILIES,
        poll: Some(poll_workspace),
        on_key: Some(ui::on_key),
        scenes: &[
            ("home-book", samples::apply_home_book),
            ("home-note", samples::apply_home_note),
            ("home-morning", samples::apply_home_morning),
            ("empty", samples::apply_empty_folder),
            ("no-folder", samples::apply_no_folder),
            ("recents", samples::apply_recents_popover),
            ("editor", samples::apply_editor),
            ("editor-picker", samples::apply_editor_picker),
            ("editor-error", samples::apply_editor_error),
            ("reader", samples::apply_reader),
            ("reader-contents", samples::apply_reader_contents),
            ("reader-notes", samples::apply_reader_notes),
            ("reader-display", samples::apply_reader_display),
            ("settings", samples::apply_settings),
            ("settings-about", samples::apply_settings_about_update),
            ("palette-commands", samples::apply_palette_commands),
            ("palette-files", samples::apply_palette_files),
        ],
        ..AppSpec::new("Azoth", theme::WINDOW_SIZE, Workspace::blank, ui::view)
    }
}

fn main() {
    log::init_default();
    if let Err(err) = rune::set_app_icon(art::APP_ICON_BYTES) {
        log::warn(&format!("failed to set app icon: {err}"));
    }
    rune::prewarm_gpu();
    let app = App::new(app_spec())
        .color_scheme(ColorScheme::Dark)
        .on_quit(|ws, _| ws.save_all());
    let handle = app.handle();
    let mut started = false;
    app.on_ready(move |_| {
        if started {
            return;
        }
        started = true;
        let handle = handle.clone();
        std::thread::spawn(move || {
            let loaded = Workspace::startup();
            handle.update(move |ws, tx| {
                tx.instant();
                *ws = loaded;
            });
        });
    })
    .run();
}

#[cfg(test)]
mod tests {
    use super::*;
    use rune::{Env, Runtime};

    fn runtime_for(scene: fn(&mut Workspace)) -> Runtime<Workspace> {
        let mut ws = Workspace::empty(data::state::StateDb::memory());
        scene(&mut ws);
        let mut rt = Runtime::new(ws, ui::view, theme::WINDOW_SIZE, Env::new(true, 1.0));
        rt.frame(0.0);
        rt
    }

    #[test]
    fn home_and_sidebar_open_notes_and_books() {
        let mut rt = runtime_for(samples::apply_home_book);

        // Clicking Continue reading opens Moby-Dick in the EPUB reader.
        let (bx, by) = rt.find("continue-card").expect("continue-card");
        rt.pointer_down(bx, by);
        rt.pointer_up(bx, by);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.on_screen, data::Tab::Book(data::BookId(0)));
        assert!(rt.find("book-reader:0").is_some());
        assert!(rt.find("reader-footer").is_some());
        assert!(rt.find("reader-rail").is_some());

        // Open a fresh Home tab and click a recent note to open the editor.
        let (tx, ty) = rt.find("new-tab").expect("new-tab");
        rt.pointer_down(tx, ty);
        rt.pointer_up(tx, ty);
        rt.frame(1.0 / 60.0);
        let (nx, ny) = rt.find("recent-note:0").expect("recent-note:0");
        rt.pointer_down(nx, ny);
        rt.pointer_up(nx, ny);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.on_screen, data::Tab::Note(data::NoteId(0)));
        assert!(rt.find("note-editor:0").is_some());
        assert!(rt.find("note-title:0").is_some());
        assert!(rt.find("note-body:0").is_some());

        // Clicking the book in the sidebar switches back to the reader tab.
        let (sx, sy) = rt.find("sidebar-book:0").expect("sidebar-book:0");
        rt.pointer_down(sx, sy);
        rt.pointer_up(sx, sy);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.on_screen, data::Tab::Book(data::BookId(0)));
        assert!(rt.find("book-reader:0").is_some());
    }

    #[test]
    fn reader_turns_pages_navigates_toc_and_creates_highlight_note() {
        let mut rt = runtime_for(samples::apply_reader);
        let book_id = data::BookId(0);
        assert_eq!(rt.state.on_screen, data::Tab::Book(book_id));

        let start_pos = rt.state.readers.get(&book_id).unwrap().borrow().position;
        let (nx, ny) = rt.find("reader-next").expect("reader-next");
        rt.pointer_down(nx, ny);
        rt.pointer_up(nx, ny);
        rt.frame(1.0 / 60.0);
        let after_next = rt.state.readers.get(&book_id).unwrap().borrow().position;
        assert_ne!(after_next, start_pos, "next page button should advance position");

        // Open Contents panel and jump to Chapter 1 ("I: Loomings").
        let (cx, cy) = rt.find("rail-contents").expect("rail-contents");
        rt.pointer_down(cx, cy);
        rt.pointer_up(cx, cy);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.reader_panel, data::ReaderPanel::Contents);
        let (tx, ty) = rt.find("toc-item:0").expect("toc-item:0");
        rt.pointer_down(tx, ty);
        rt.pointer_up(tx, ty);
        rt.frame(1.0 / 60.0);
        assert_eq!(
            rt.state.readers.get(&book_id).unwrap().borrow().position.section,
            0,
            "clicking first TOC entry should jump to section 0"
        );

        // Switch to Notes panel, verify mention exists, and create a note from highlight 0.
        let (mx, my) = rt.find("rail-notes").expect("rail-notes");
        rt.pointer_down(mx, my);
        rt.pointer_up(mx, my);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.reader_panel, data::ReaderPanel::Notes);
        assert!(rt.find("highlight-card:0").is_some());
        assert!(
            rt.find("book-mention:1").is_some(),
            "Whiteness of the Whale note links to Moby-Dick and should appear in mentions"
        );

        let notes_before = rt.state.notes.len();
        let (hx, hy) = rt.find("highlight-note:0").expect("highlight-note:0");
        rt.pointer_down(hx, hy);
        rt.pointer_up(hx, hy);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.notes.len(), notes_before + 1);
        let created_id = rt.state.current_note().expect("created highlight note opened");
        let body = &rt.state.note(created_id).unwrap().body_edit.text;
        assert!(body.contains("> It was the whiteness of the whale"));
        assert!(body.contains("Moby-Dick.epub#ch2.xhtml@"));
    }

    fn elem_rect(rt: &Runtime<Workspace>, key: &str) -> [f32; 4] {
        rt.elements()
            .into_iter()
            .find(|e| e.key.as_deref() == Some(key))
            .unwrap_or_else(|| panic!("missing {key}"))
            .rect
    }

    #[test]
    fn reader_display_panel_updates_settings_and_toggles_highlights() {
        let mut rt = runtime_for(samples::apply_reader_display);
        assert_eq!(rt.state.reader_panel, data::ReaderPanel::Display);

        for key in ["display-size", "display-width", "display-spacing"] {
            let [x, y, w, h] = elem_rect(&rt, key);
            // Click the 3rd segment (Large / Wide / Loose).
            let cx = x + w * (2.5 / 3.0);
            let cy = y + h * 0.5;
            rt.pointer_down(cx, cy);
            rt.pointer_up(cx, cy);
            rt.frame(1.0 / 60.0);
        }
        let (x, y) = rt
            .find("display-show-highlights")
            .expect("missing display-show-highlights");
        rt.pointer_down(x, y);
        rt.pointer_up(x, y);
        rt.frame(1.0 / 60.0);

        assert_eq!(rt.state.settings.book_size, data::BookSize::Large);
        assert_eq!(rt.state.settings.book_width, data::BookWidth::Wide);
        assert_eq!(rt.state.settings.book_spacing, data::BookSpacing::Loose);
        assert!(!rt.state.settings.show_highlights);
    }

    #[test]
    fn epub_book_persists_place_highlights_and_rejects_drm() {
        let dir = std::env::temp_dir().join(format!(
            "azoth-epub-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();

        let container = r#"<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#;
        let opf = r#"<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Test Treatise</dc:title><dc:creator>A. Reader</dc:creator></metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/><item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>"#;
        let nav = r#"<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol><li><a href="ch1.xhtml">Chapter 1: Dawn</a></li><li><a href="ch2.xhtml">Chapter 2: Noon</a></li></ol></nav></body></html>"#;
        let ch1 = r#"<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Chapter 1: Dawn</h1><p>First morning paragraph of the test treatise.</p></body></html>"#;
        let ch2 = r#"<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Chapter 2: Noon</h1><p>Second midday paragraph with memorable words to highlight.</p></body></html>"#;

        let good_zip = book::zip::build_test_zip(&[
            ("META-INF/container.xml", container.as_bytes()),
            ("OEBPS/content.opf", opf.as_bytes()),
            ("OEBPS/nav.xhtml", nav.as_bytes()),
            ("OEBPS/ch1.xhtml", ch1.as_bytes()),
            ("OEBPS/ch2.xhtml", ch2.as_bytes()),
        ]);
        std::fs::write(dir.join("Treatise.epub"), &good_zip).unwrap();

        let drm_zip = book::zip::build_test_zip(&[
            ("META-INF/container.xml", container.as_bytes()),
            ("META-INF/rights.xml", b"<rights/>"),
            ("OEBPS/content.opf", opf.as_bytes()),
        ]);
        std::fs::write(dir.join("Locked.epub"), &drm_zip).unwrap();

        let mut ws = Workspace::empty(data::state::StateDb::memory());
        ws.open_folder(&dir.to_string_lossy());
        let good_id = ws.find_book_key("Treatise.epub").expect("Treatise.epub");
        let drm_id = ws.find_book_key("Locked.epub").expect("Locked.epub");

        ws.open_book(good_id);
        assert!(ws.readers.contains_key(&good_id));
        ws.go_to_book_target(good_id, "OEBPS/ch2.xhtml");
        {
            let mut r = ws.readers.get(&good_id).unwrap().borrow_mut();
            let flow = r.ensure_flow(1).clone();
            let needle = "memorable words";
            let start = flow.full_text.find(needle).unwrap();
            r.selection = Some(book::reader::BookSelection {
                section: 1,
                first: start,
                stop: start + needle.len(),
                words: needle.to_string(),
            });
        }
        assert!(ws.add_highlight(good_id));
        let hash = ws.book(good_id).unwrap().data.hash.clone();
        assert_eq!(hash.len(), 16);
        assert!(dir.join(".azoth").join("books").join(format!("{hash}.json")).exists());

        // DRM book records failure without panicking.
        ws.open_book(drm_id);
        assert!(!ws.readers.contains_key(&drm_id));
        assert!(ws.book_failures.get(&drm_id).is_some_and(|e| e.contains("DRM")));

        // Reopening the folder restores section, highlights, and metadata.
        let mut ws2 = Workspace::empty(data::state::StateDb::memory());
        ws2.open_folder(&dir.to_string_lossy());
        let reopened = ws2.find_book_key("Treatise.epub").expect("reopened book");
        ws2.open_book(reopened);
        let data = &ws2.book(reopened).unwrap().data;
        assert_eq!(data.title, "Test Treatise");
        assert_eq!(data.authors, "A. Reader");
        assert_eq!(data.section, "OEBPS/ch2.xhtml");
        assert_eq!(data.highlights.len(), 1);
        assert_eq!(data.highlights[0].words, "memorable words");

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn editor_clicks_task_box_and_wiki_link() {
        let mut ws = Workspace::empty(data::state::StateDb::memory());
        samples::apply_editor(&mut ws);
        let note_id = data::NoteId(0);
        ws.note_mut(note_id)
            .unwrap()
            .body_edit
            .replace_text("- [x] Prepare vellum\n- [ ] Compare with [[Whiteness of the Whale]]");
        let mut rt = Runtime::new(ws, ui::view, theme::WINDOW_SIZE, Env::new(true, 1.0));
        rt.frame(0.0);

        // Click the custom checkbox pill at the top-left of the body field.
        let (bx, by) = rt.find("note-body:0").expect("note-body:0");
        let rect = rt.element_at(bx, by).expect("body rect").rect();
        let (tx, ty) = (rect[0] + 8.0, rect[1] + 12.0);
        rt.pointer_move(tx, ty);
        rt.pointer_down(tx, ty);
        rt.frame(1.0 / 60.0);
        rt.pointer_up(tx, ty);
        rt.frame(1.0 / 60.0);
        assert!(
            rt.state
                .note(note_id)
                .unwrap()
                .body_edit
                .text
                .starts_with("- [ ] Prepare vellum"),
            "clicking custom checked checkbox pill should uncheck it"
        );

        // Click the wiki link [[Whiteness of the Whale]] to open NoteId(1).
        let (lx, ly) = rt
            .find("azoth:Whiteness of the Whale")
            .expect("wiki link");
        rt.pointer_move(lx, ly);
        rt.pointer_down(lx, ly);
        rt.frame(1.0 / 60.0);
        rt.pointer_up(lx, ly);
        rt.frame(1.0 / 60.0);
        assert_eq!(
            rt.state.on_screen,
            data::Tab::Note(data::NoteId(1)),
            "clicking wiki link should open target note"
        );
    }

    #[test]
    fn editor_link_picker_inserts_relative_note_link() {
        let mut rt = runtime_for(samples::apply_editor_picker);
        assert!(rt.find("link-picker-popover").is_some());
        let first_choice = rt.state.link_picker.notes[0];
        let (x, y) = rt
            .find(&format!("link-choice:{}", first_choice.0))
            .expect("link choice row");
        rt.pointer_down(x, y);
        rt.pointer_up(x, y);
        rt.frame(1.0 / 60.0);
        assert!(rt.state.link_picker.notes.is_empty());
        let body = &rt.state.note(data::NoteId(0)).unwrap().body_edit.text;
        assert!(
            body.contains(".md)"),
            "choosing a note from link picker should insert a .md link, got: {body}"
        );
    }

    #[test]
    fn new_tab_and_close_tab_keep_home() {
        let mut rt = runtime_for(samples::apply_home_book);
        assert_eq!(rt.state.tabs.len(), 1);

        let (x, y) = rt.find("new-tab").expect("new-tab button");
        rt.pointer_down(x, y);
        rt.pointer_up(x, y);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.tabs.len(), 2);

        let close_key = format!("close:{}", rt.state.on_screen.key());
        let (cx, cy) = rt.find(&close_key).expect("close button");
        rt.pointer_down(cx, cy);
        rt.pointer_up(cx, cy);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.tabs.len(), 1);
    }

    #[test]
    fn sidebar_folder_toggles_open_and_closed() {
        let mut rt = runtime_for(samples::apply_home_book);
        assert!(!rt.state.expanded.contains("Essays"));
        let (x, y) = rt.find("sidebar-folder:Essays").expect("Essays folder");
        rt.pointer_down(x, y);
        rt.pointer_up(x, y);
        rt.frame(1.0 / 60.0);
        assert!(rt.state.expanded.contains("Essays"));
    }

    #[test]
    fn recents_popover_opens_and_closes() {
        let mut rt = runtime_for(samples::apply_home_book);
        assert!(!rt.state.recents_open);
        let (x, y) = rt.find("sidebar-folder-btn").expect("folder button");
        rt.pointer_down(x, y);
        rt.pointer_up(x, y);
        rt.frame(1.0 / 60.0);
        assert!(rt.state.recents_open);
        assert!(rt.find("recent-folders-popover").is_some());
    }

    #[test]
    fn editor_keyboard_shortcuts_format_and_continue_lists() {
        let mut ws = Workspace::empty(data::state::StateDb::memory());
        samples::apply_editor(&mut ws);
        let note_id = data::NoteId(0);
        ws.note_mut(note_id)
            .unwrap()
            .body_edit
            .replace_text("- First item");
        let mut rt = Runtime::new(ws, ui::view, theme::WINDOW_SIZE, Env::new(true, 1.0));
        rt.frame(0.0);

        let (bx, by) = rt.find("note-body:0").expect("note body");
        rt.pointer_down(bx, by);
        rt.pointer_up(bx, by);
        rt.frame(1.0 / 60.0);
        assert!(
            rt.state.note(note_id).unwrap().body_edit.focused,
            "clicking note body should focus it"
        );

        let plain = |key| rune::KeyEvent {
            key,
            mods: rune::Mods::default(),
        };

        let end = rt.state.note(note_id).unwrap().body_edit.text.len();
        rt.state
            .note_mut(note_id)
            .unwrap()
            .body_edit
            .set_caret(end);
        rt.key(plain(rune::Key::Enter));
        rt.frame(1.0 / 60.0);
        assert_eq!(
            rt.state.note(note_id).unwrap().body_edit.text,
            "- First item\n- "
        );

        rt.state
            .note_mut(note_id)
            .unwrap()
            .body_edit
            .set_selection(2, 7);
        rt.key(rune::KeyEvent {
            key: rune::Key::Command('b'),
            mods: rune::Mods {
                cmd: true,
                ctrl: !cfg!(target_os = "macos"),
                ..Default::default()
            },
        });
        rt.frame(1.0 / 60.0);
        assert_eq!(
            rt.state.note(note_id).unwrap().body_edit.text,
            "- **First** item\n- "
        );

        // Typing `[]` right after `- ` turns the list item into a task `- [ ] `.
        let end = rt.state.note(note_id).unwrap().body_edit.text.len();
        rt.state
            .note_mut(note_id)
            .unwrap()
            .body_edit
            .set_caret(end);
        for ch in ["[", "]"] {
            rt.key(plain(rune::Key::Text(ch.into())));
            rt.frame(1.0 / 60.0);
        }
        assert_eq!(
            rt.state.note(note_id).unwrap().body_edit.text,
            "- **First** item\n- [ ] "
        );

        // Typing `See [](/` opens the link picker and Enter inserts the top suggestion.
        for ch in ["S", "e", "e", " ", "[", "]", "(", "/"] {
            rt.key(plain(rune::Key::Text(ch.into())));
            rt.frame(1.0 / 60.0);
        }
        assert!(
            !rt.state.link_picker.notes.is_empty(),
            "typing [](/ should open link picker suggestions"
        );
        assert!(rt.find("link-picker-popover").is_some());
        rt.key(plain(rune::Key::Enter));
        rt.frame(1.0 / 60.0);
        assert!(rt.state.link_picker.notes.is_empty());
        assert!(
            rt.state
                .note(note_id)
                .unwrap()
                .body_edit
                .text
                .contains(".md)")
        );
    }

    #[test]
    fn tab_add_and_switch_have_zero_animations() {
        let mut rt = runtime_for(samples::apply_home_book);
        let click_and_check_settled = |rt: &mut Runtime<Workspace>, key: &str| -> bool {
            let (x, y) = rt.find(key).unwrap_or_else(|| panic!("missing {key}"));
            rt.pointer_down(x, y);
            rt.pointer_up(x, y);
            // Frame 1 commits the click (and snaps layout/hover); frame 2 must be at rest
            // (any fade-in/fade-out or spring would still be running at 33 ms).
            rt.frame(1.0 / 60.0);
            rt.frame(1.0 / 60.0)
        };

        assert!(
            !click_and_check_settled(&mut rt, "new-tab"),
            "adding a new tab should not animate"
        );
        assert!(
            !click_and_check_settled(&mut rt, "recent-note:0"),
            "opening a note tab should not animate"
        );
        assert!(
            !click_and_check_settled(&mut rt, "sidebar-book:0"),
            "opening a book tab should not animate"
        );
        let note_tab_key = format!("tab:{}", data::Tab::Note(data::NoteId(0)).key());
        assert!(
            !click_and_check_settled(&mut rt, &note_tab_key),
            "switching back to note tab should not animate"
        );
        let close_key = format!("close:{}", data::Tab::Book(data::BookId(0)).key());
        assert!(
            !click_and_check_settled(&mut rt, &close_key),
            "closing a tab should not animate"
        );
    }

    #[test]
    fn folder_create_rename_and_delete_on_disk() {
        let dir = std::env::temp_dir().join(format!(
            "azoth-folder-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();

        let mut ws = Workspace::empty(data::state::StateDb::memory());
        ws.open_folder(&dir.to_string_lossy());
        let mut rt = Runtime::new(ws, ui::view, theme::WINDOW_SIZE, Env::new(true, 1.0));
        rt.frame(0.0);

        // Create a folder via the "+" menu -> "New folder" inline input.
        let (nx, ny) = rt.find("sidebar-new-btn").expect("sidebar-new-btn");
        rt.pointer_down(nx, ny);
        rt.pointer_up(nx, ny);
        rt.frame(1.0 / 60.0);
        let (fx, fy) = rt.find("new-menu-folder").expect("new-menu-folder");
        rt.pointer_down(fx, fy);
        rt.pointer_up(fx, fy);
        rt.frame(1.0 / 60.0);
        assert!(rt.find("sidebar-name-input").is_some());

        let plain = |key| rune::KeyEvent {
            key,
            mods: rune::Mods::default(),
        };
        for ch in ["D", "r", "a", "f", "t", "s"] {
            rt.key(plain(rune::Key::Text(ch.into())));
            rt.frame(1.0 / 60.0);
        }
        rt.key(plain(rune::Key::Enter));
        rt.frame(1.0 / 60.0);
        assert!(dir.join("Drafts").is_dir());
        assert!(rt.state.subfolders.iter().any(|f| f == "Drafts"));

        // Create a note inside Drafts, then rename Drafts -> Essays and verify relocation.
        let note_id = rt.state.new_note("Outline", "Drafts").expect("new note");
        rt.state.rename_folder("Drafts", "Essays");
        assert!(!dir.join("Drafts").exists());
        assert!(dir.join("Essays").join("Outline.md").is_file());
        assert_eq!(rt.state.note(note_id).unwrap().folder, "Essays");

        // Open delete modal for Essays and confirm deletion.
        rt.state.delete_confirm = Some(data::DeleteTarget::Folder("Essays".to_string()));
        rt.invalidate();
        rt.frame(1.0 / 60.0);
        let (dx, dy) = rt.find("delete-confirm-btn").expect("delete-confirm-btn");
        rt.pointer_down(dx, dy);
        rt.pointer_up(dx, dy);
        rt.frame(1.0 / 60.0);
        assert!(!dir.join("Essays").exists());
        assert!(rt.state.subfolders.is_empty());
        assert!(rt.state.notes.is_empty());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn drag_and_drop_imports_epub_markdown_images_and_folders() {
        let base = std::env::temp_dir().join(format!(
            "azoth-drop-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let ws_dir = base.join("vault");
        let ext_dir = base.join("external");
        let bundle_dir = ext_dir.join("ReadingPack");
        std::fs::create_dir_all(&ws_dir).unwrap();
        std::fs::create_dir_all(&bundle_dir).unwrap();

        let container = r#"<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#;
        let opf = r#"<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Dropped Book</dc:title><dc:creator>J. Author</dc:creator></metadata><manifest><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/></spine></package>"#;
        let ch1 = r#"<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>One</h1><p>Hello from dropped EPUB.</p></body></html>"#;
        let epub_bytes = book::zip::build_test_zip(&[
            ("META-INF/container.xml", container.as_bytes()),
            ("OEBPS/content.opf", opf.as_bytes()),
            ("OEBPS/ch1.xhtml", ch1.as_bytes()),
        ]);
        let epub_path = ext_dir.join("sample.epub");
        std::fs::write(&epub_path, &epub_bytes).unwrap();

        let md_path = ext_dir.join("Field Notes.md");
        std::fs::write(&md_path, "# Field Notes\n\nObserved on the coast.").unwrap();

        let png_path = ext_dir.join("sketch.png");
        std::fs::write(&png_path, b"\x89PNG\r\n\x1a\n").unwrap();

        std::fs::write(bundle_dir.join("Packed.md"), "Inside dropped folder.").unwrap();

        // 1. Dropping a folder when no folder is open opens it as the workspace.
        let mut rt = Runtime::new(
            Workspace::empty(data::state::StateDb::memory()),
            ui::view,
            theme::WINDOW_SIZE,
            Env::new(true, 1.0),
        );
        rt.frame(0.0);
        rt.drop_files(vec![ws_dir.clone()], Some((640.0, 400.0)));
        rt.frame(1.0 / 60.0);
        assert!(!rt.state.dir.is_empty(), "dropping a folder on empty app should open it");

        // Create a target folder "Shelf" in the sidebar.
        rt.state.new_folder("", "Shelf");
        rt.frame(1.0 / 60.0);

        // 2. Drop an EPUB onto the main window -> imports, opens it, and shows notice.
        rt.drag_files(vec![epub_path.clone()], Some((760.0, 400.0)));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.drop_hover, Some(data::DropTarget::Window));
        assert!(rt.find("window-drop-overlay").is_some());

        rt.drop_files(vec![epub_path.clone()], Some((760.0, 400.0)));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.books.len(), 1);
        assert_eq!(rt.state.books[0].shown_title(), "Dropped Book");
        assert!(rt.state.current_book().is_some());
        assert!(rt.state.notice.contains("Added Dropped Book"));

        // Dropping the same EPUB again deduplicates cleanly.
        rt.drop_files(vec![epub_path], Some((760.0, 400.0)));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.books.len(), 1);
        assert!(rt.state.notice.contains("already in your library"));

        // 3. Drop a Markdown file directly onto the "Shelf" folder in the sidebar.
        let (sx, sy) = rt
            .find("sidebar-folder-node:Shelf")
            .expect("sidebar-folder-node:Shelf");
        rt.drop_files(vec![md_path], Some((sx, sy)));
        rt.frame(1.0 / 60.0);
        let note = rt
            .state
            .notes
            .iter()
            .find(|n| n.title == "Field Notes")
            .expect("dropped markdown note");
        assert_eq!(note.folder, "Shelf");
        assert!(ws_dir.join("Shelf").join("Field Notes.md").is_file());

        // 4. Open that note and drop a PNG image onto the window -> attaches into attachments/ and appends.
        let note_id = note.id;
        rt.state.open_note(note_id);
        rt.frame(1.0 / 60.0);
        rt.drop_files(vec![png_path], Some((760.0, 400.0)));
        rt.frame(1.0 / 60.0);
        assert!(ws_dir.join("attachments").join("sketch.png").is_file());
        assert!(
            rt.state
                .note(note_id)
                .unwrap()
                .body_edit
                .text
                .contains("![](attachments/sketch.png)")
        );

        // 5. Drop an external directory onto the window -> imports subfolder & nested note.
        rt.drop_files(vec![bundle_dir], Some((760.0, 400.0)));
        rt.frame(1.0 / 60.0);
        assert!(
            rt.state
                .notes
                .iter()
                .any(|n| n.title == "Packed" && n.folder.ends_with("ReadingPack"))
        );

        let _ = std::fs::remove_dir_all(&base);
    }

    #[test]
    fn live_notes_epubs_open_quickly_without_hanging() {
        let dir = std::path::Path::new(r"C:\notes");
        if !dir.is_dir() {
            return;
        }
        for entry in std::fs::read_dir(dir).unwrap().flatten() {
            let path = entry.path();
            if path.extension().and_then(|e| e.to_str()) != Some("epub") {
                continue;
            }
            let t0 = std::time::Instant::now();
            let epub = book::epub::EpubBook::open_file(&path)
                .unwrap_or_else(|e| panic!("failed to open {}: {e}", path.display()));
            let open_ms = t0.elapsed().as_millis();
            let sec_count = epub.sections.len();
            let toc_count = epub.toc.len();

            let mut reader = book::reader::BookReader::new(
                epub,
                book::reader::ReaderLayoutSettings::from_settings(&data::Settings::default()),
            );
            let t1 = std::time::Instant::now();
            reader.sync_viewport(900.0, 720.0, reader.settings);
            let shown = reader.shown_page_indices();
            let _ = reader.chapter_title();
            let _ = reader.page_info();
            let first_frame_ms = t1.elapsed().as_millis();
            assert!(!shown.is_empty(), "{}", path.display());
            assert!(
                open_ms + first_frame_ms < 2000,
                "{} took too long to open: open={}ms frame1={}ms",
                path.display(),
                open_ms,
                first_frame_ms
            );

            // Jump to a middle chapter (e.g., dummy_split_010 in CS:APP) and turn pages.
            let t2 = std::time::Instant::now();
            let mid = (sec_count / 4).min(sec_count.saturating_sub(1));
            reader.go_to_position(mid, 0);
            let _ = reader.shown_page_indices();
            let _ = reader.next();
            let _ = reader.chapter_title();
            let mid_ms = t2.elapsed().as_millis();

            // Run incremental background counting to completion and verify total time.
            let t3 = std::time::Instant::now();
            let mut slices = 0usize;
            while reader.has_pending_work() && slices < 5000 {
                reader.work_ahead(std::time::Duration::from_millis(4));
                slices += 1;
            }
            let (_, total_pages, known) = reader.page_info();
            let bg_ms = t3.elapsed().as_millis();
            eprintln!(
                "EPUB {}: {} sections, {} top TOC -> open={}ms, frame1={}ms, mid={}ms, bg_count={}ms ({} slices, {} pages, known={})",
                path.file_name().unwrap().to_string_lossy(),
                sec_count,
                toc_count,
                open_ms,
                first_frame_ms,
                mid_ms,
                bg_ms,
                slices,
                total_pages,
                known
            );
            assert!(known, "background count should complete for {}", path.display());
            assert!(total_pages > 0);
        }

        // Also test full Rune UI rendering (Reader + Contents + Chapter 2 + page turns)
        // against the real C:\notes EPUB using a disposable temp dir for any writes.
        let cs_path = dir.join("Computer Systems- A Programmer's Perspective (2nd Edition).epub");
        if cs_path.is_file() {
            let scratch = std::env::temp_dir().join(format!(
                "azoth-live-epub-test-{}",
                std::process::id()
            ));
            let _ = std::fs::create_dir_all(&scratch);
            let mut ws = Workspace::empty(data::state::StateDb::memory());
            ws.dir = scratch.to_string_lossy().into_owned();
            ws.books.push(data::BookFile {
                id: data::BookId(0),
                title: "Computer Systems".to_string(),
                folder: String::new(),
                key: "Computer Systems- A Programmer's Perspective (2nd Edition).epub".to_string(),
                path: cs_path,
                created: 0.0,
                data: data::BookData::default(),
            });
            let t_open = std::time::Instant::now();
            assert!(ws.ensure_reader(data::BookId(0)));
            ws.tabs = vec![data::Tab::Book(data::BookId(0))];
            ws.on_screen = data::Tab::Book(data::BookId(0));
            let mut rt = Runtime::new(ws, ui::view, theme::WINDOW_SIZE, Env::new(true, 1.0));
            rt.frame(0.0);
            let open_ui_ms = t_open.elapsed().as_millis();
            assert!(rt.find("book-reader:0").is_some());

            // Open Contents panel (hundreds of TOC items) and jump to dummy_split_010.html.
            let t_toc = std::time::Instant::now();
            rt.state.reader_panel = data::ReaderPanel::Contents;
            rt.invalidate();
            rt.frame(1.0 / 60.0);
            let toc_ui_ms = t_toc.elapsed().as_millis();
            assert!(rt.find("reader-panel").is_some());

            let t_ch2 = std::time::Instant::now();
            rt.state.go_to_book_target(data::BookId(0), "dummy_split_010.html");
            rt.invalidate();
            rt.frame(1.0 / 60.0);
            for _ in 0..5 {
                rt.state.turn_page(data::BookId(0), true);
                rt.invalidate();
                rt.frame(1.0 / 60.0);
            }
            let ch2_ui_ms = t_ch2.elapsed().as_millis();
            eprintln!(
                "CS:APP full Rune UI: open+frame={open_ui_ms}ms, contents_panel={toc_ui_ms}ms, ch2+5turns={ch2_ui_ms}ms"
            );
            assert!(open_ui_ms < 2000, "open UI too slow: {open_ui_ms}ms");
            assert!(toc_ui_ms < 1000, "TOC UI too slow: {toc_ui_ms}ms");
            assert!(ch2_ui_ms < 2000, "Ch2+5turns UI too slow: {ch2_ui_ms}ms");
            let _ = std::fs::remove_dir_all(&scratch);
        }
    }

    #[test]
    fn reader_two_page_selection_toolbar_and_deselect() {
        let dir = std::env::temp_dir().join(format!(
            "azoth-reader-sel-test-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();

        let container = r#"<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>"#;
        let opf = r#"<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Spread Selection Test</dc:title>
    <dc:creator>Test Author</dc:creator>
  </metadata>
  <manifest>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/></spine>
</package>"#;

        let mut body = String::from("<h1>Chapter One</h1>");
        for i in 1..=24 {
            body.push_str(&format!(
                "<p>Paragraph {i:02} alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega.</p>"
            ));
        }
        let ch1 = format!(r#"<html xmlns="http://www.w3.org/1999/xhtml"><body>{body}</body></html>"#);
        let epub = book::zip::build_test_zip(&[
            ("META-INF/container.xml", container.as_bytes()),
            ("OEBPS/content.opf", opf.as_bytes()),
            ("OEBPS/ch1.xhtml", ch1.as_bytes()),
        ]);
        std::fs::write(dir.join("Spread.epub"), &epub).unwrap();

        let mut ws = Workspace::empty(data::state::StateDb::memory());
        ws.open_folder(&dir.to_string_lossy());
        ws.sidebar_open = false;
        let book_id = ws.find_book_key("Spread.epub").expect("Spread.epub");
        ws.open_book(book_id);

        let mut rt = Runtime::new(ws, ui::view, (1800.0, 900.0), Env::new(true, 1.0));
        rt.frame(0.0);

        let rect_of = |rt: &Runtime<Workspace>, key: &str| -> Option<[f32; 4]> {
            rt.elements()
                .into_iter()
                .find(|e| e.key.as_deref() == Some(key))
                .map(|e| e.rect)
        };

        let left_page = rect_of(&rt, "book-page:0:0").expect("left page");
        let right_page = rect_of(&rt, "book-page:0:1").expect("right page");
        assert!(
            right_page[0] > left_page[0] + left_page[2],
            "expected side-by-side 2-page spread: left={left_page:?} right={right_page:?}"
        );

        // Pick a paragraph in the lower half of the right page (not the top block).
        let right_slice_keys: Vec<String> = {
            let mut reader = rt.state.readers.get(&book_id).unwrap().borrow_mut();
            let flow = reader.ensure_flow(0).clone();
            let page1 = reader.page(0, 1).expect("page 1").clone();
            page1
                .slices
                .iter()
                .filter_map(|s| {
                    let b = flow.blocks.get(s.block_idx)?;
                    Some(format!("bk:0:{}", b.byte_start + s.text_start))
                })
                .collect()
        };
        let right_slices: Vec<(String, [f32; 4])> = right_slice_keys
            .into_iter()
            .filter_map(|key| Some((key.clone(), rect_of(&rt, &key)?)))
            .collect();
        assert!(
            right_slices.len() >= 4,
            "expected >=4 paragraphs on right page, got {}",
            right_slices.len()
        );
        let (target_key, target_rect) = &right_slices[right_slices.len() / 2];

        // Drag across ~90px on the first line of the target paragraph.
        let y = target_rect[1] + 12.0;
        let x0 = target_rect[0] + 20.0;
        let x1 = target_rect[0] + 115.0;
        rt.pointer_down(x0, y);
        rt.pointer_move(x1, y);
        rt.pointer_up(x1, y);
        rt.frame(1.0 / 60.0);
        rt.frame(1.0 / 60.0);

        let selected = rt
            .selected_text()
            .unwrap_or_else(|| panic!("expected selection in {target_key}"));
        assert!(
            !selected.contains('\n') && selected.len() < 50,
            "drag on right page should select only a short span, got ({} chars): {selected:?}",
            selected.len()
        );

        let menu = rect_of(&rt, "selection-menu").expect("selection-menu should mount");
        assert!(
            menu[3] < 50.0,
            "selection-menu should be compact height, not full-height: {menu:?}"
        );
        assert!(
            menu[0] > left_page[0] + left_page[2],
            "selection-menu should be positioned over the right page, not left margin: menu={menu:?} left={left_page:?}"
        );
        assert!(
            menu[1] + menu[3] <= target_rect[1] + 2.0,
            "selection-menu should sit above the selection: menu={menu:?} target={target_rect:?}"
        );

        // Single click on another paragraph (even with a 1px pointer jitter) must deselect cleanly.
        let other_rect = right_slices[0].1;
        let cx = other_rect[0] + 40.0;
        let cy = other_rect[1] + 10.0;
        rt.pointer_down(cx, cy);
        rt.pointer_move(cx + 1.0, cy);
        rt.pointer_up(cx + 1.0, cy);
        rt.frame(1.0 / 60.0);
        rt.frame(1.0 / 60.0);

        assert!(
            rt.selected_text().is_none(),
            "single click should clear text selection, still got: {:?}",
            rt.selected_text()
        );
        assert!(
            rt.state.readers.get(&book_id).unwrap().borrow().selection.is_none(),
            "reader.selection should clear after deselect click"
        );
        assert!(
            rt.find("selection-menu").is_none(),
            "selection-menu should hide after deselect click"
        );

        // Re-select across two adjacent paragraphs on the right page, then click empty margin to deselect.
        let next_rect = &right_slices[right_slices.len() / 2 + 1].1;
        rt.pointer_down(x0, y);
        rt.pointer_move(next_rect[0] + 80.0, next_rect[1] + 12.0);
        rt.pointer_up(next_rect[0] + 80.0, next_rect[1] + 12.0);
        rt.frame(1.0 / 60.0);
        rt.frame(1.0 / 60.0);
        let two_para = rt.selected_text().expect("expected 2-paragraph selection");
        assert!(
            two_para.contains('\n') && two_para.lines().count() == 2,
            "expected exactly 2 selected paragraphs, got: {two_para:?}"
        );
        // Click in the blank gap between left and right pages to deselect.
        let gap_x = (left_page[0] + left_page[2] + right_page[0]) * 0.5;
        let gap_y = right_page[1] + 120.0;
        rt.pointer_down(gap_x, gap_y);
        rt.pointer_up(gap_x, gap_y);
        rt.frame(1.0 / 60.0);
        rt.frame(1.0 / 60.0);
        assert!(rt.selected_text().is_none(), "clicking empty spread gap should deselect");
        assert!(rt.find("selection-menu").is_none());

        // Re-select and click Highlight button; highlight saves and selection clears.
        rt.pointer_down(x0, y);
        rt.pointer_move(x1, y);
        rt.pointer_up(x1, y);
        rt.frame(1.0 / 60.0);
        rt.frame(1.0 / 60.0);

        let (hx, hy) = rt.find("selection-highlight-btn").expect("highlight button");
        rt.pointer_down(hx, hy);
        rt.pointer_up(hx, hy);
        rt.frame(1.0 / 60.0);
        rt.frame(1.0 / 60.0);

        assert_eq!(rt.state.book(book_id).unwrap().data.highlights.len(), 1);
        assert!(rt.selected_text().is_none());
        assert!(rt.find("selection-menu").is_none());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn reader_highlight_reflow_keeps_highlight_on_screen_and_hides_pg() {
        assert_eq!(data::highlight_place_label("1. Overview"), "Ch. 1");
        assert_eq!(data::highlight_place_label("Preface"), "Preface");
        assert_eq!(data::highlight_place_label(""), "");

        let dir = std::env::temp_dir().join(format!(
            "azoth-reflow-hl-test-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();

        let container = r#"<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>"#;
        let opf = r#"<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Reflow Test</dc:title>
    <dc:creator>Test Author</dc:creator>
  </metadata>
  <manifest>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/></spine>
</package>"#;

        let mut body = String::from("<h1>1. Reflow Chapter</h1>");
        for i in 1..=28 {
            body.push_str(&format!(
                "<p>Paragraph {i:02} alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega.</p>"
            ));
        }
        let ch1 = format!(r#"<html xmlns="http://www.w3.org/1999/xhtml"><body>{body}</body></html>"#);
        let epub = book::zip::build_test_zip(&[
            ("META-INF/container.xml", container.as_bytes()),
            ("OEBPS/content.opf", opf.as_bytes()),
            ("OEBPS/ch1.xhtml", ch1.as_bytes()),
        ]);
        std::fs::write(dir.join("Reflow.epub"), &epub).unwrap();

        let rect_of = |rt: &Runtime<Workspace>, key: &str| -> Option<[f32; 4]> {
            rt.elements()
                .into_iter()
                .find(|e| e.key.as_deref() == Some(key))
                .map(|e| e.rect)
        };

        let highlight_is_visible = |rt: &Runtime<Workspace>, book_id: data::BookId, first: usize, stop: usize| -> bool {
            let mut reader = rt.state.readers.get(&book_id).unwrap().borrow_mut();
            let sec = reader.position.section;
            let flow = reader.ensure_flow(sec).clone();
            let shown = reader.shown_page_indices();
            shown.into_iter().any(|pi| {
                reader.page(sec, pi).is_some_and(|page| {
                    page.slices.iter().any(|slice| {
                        flow.blocks.get(slice.block_idx).is_some_and(|b| {
                            let gs = b.byte_start + slice.text_start;
                            let ge = b.byte_start + slice.text_end;
                            first.max(gs) < stop.min(ge)
                        })
                    })
                })
            })
        };

        // Case 1: Small window with sidebar hidden; opening Notes panel narrows page width and reflows.
        {
            let mut ws = Workspace::empty(data::state::StateDb::memory());
            ws.open_folder(&dir.to_string_lossy());
            ws.sidebar_open = false;
            let book_id = ws.find_book_key("Reflow.epub").expect("Reflow.epub");
            ws.open_book(book_id);

            let mut rt = Runtime::new(ws, ui::view, (960.0, 720.0), Env::new(true, 1.0));
            rt.frame(0.0);
            let width_before = rt.state.readers.get(&book_id).unwrap().borrow().page_w;

            // Select text in the last slice on page 0.
            let last_key = {
                let mut reader = rt.state.readers.get(&book_id).unwrap().borrow_mut();
                let flow = reader.ensure_flow(0).clone();
                let page0 = reader.page(0, 0).expect("page 0").clone();
                let last = page0.slices.last().expect("last slice");
                let b = &flow.blocks[last.block_idx];
                format!("bk:0:{}", b.byte_start + last.text_start)
            };
            let r = rect_of(&rt, &last_key).expect("last slice rect");
            rt.pointer_down(r[0] + 18.0, r[1] + 10.0);
            rt.pointer_move(r[0] + 110.0, r[1] + 10.0);
            rt.pointer_up(r[0] + 110.0, r[1] + 10.0);
            rt.frame(1.0 / 60.0);
            rt.frame(1.0 / 60.0);

            let (hx, hy) = rt.find("selection-highlight-btn").expect("highlight btn");
            rt.pointer_down(hx, hy);
            rt.pointer_up(hx, hy);
            rt.frame(1.0 / 60.0);
            rt.frame(1.0 / 60.0);

            let width_after = rt.state.readers.get(&book_id).unwrap().borrow().page_w;
            assert!(
                width_after < width_before,
                "opening Notes panel in small window should reflow narrower: before={width_before} after={width_after}"
            );
            assert_eq!(rt.state.reader_panel, data::ReaderPanel::Notes);
            let hl = &rt.state.book(book_id).unwrap().data.highlights[0];
            assert!(
                highlight_is_visible(&rt, book_id, hl.first, hl.stop),
                "highlight [{}, {}) must remain visible on screen after reflow",
                hl.first,
                hl.stop
            );
            let has_pg_text = rt.elements().into_iter().any(|e| {
                e.text.as_deref().is_some_and(|t| t.contains("pg."))
            });
            assert!(!has_pg_text, "highlight card must not display 'pg.'");
        }

        // Case 2: 2-page spread collapses to 1-page when Notes panel opens after highlighting right page.
        {
            let mut ws = Workspace::empty(data::state::StateDb::memory());
            ws.open_folder(&dir.to_string_lossy());
            ws.sidebar_open = false;
            let book_id = ws.find_book_key("Reflow.epub").expect("Reflow.epub");
            ws.open_book(book_id);

            let mut rt = Runtime::new(ws, ui::view, (1680.0, 820.0), Env::new(true, 1.0));
            rt.frame(0.0);
            assert_eq!(rt.state.readers.get(&book_id).unwrap().borrow().spread, 2);

            let right_key = {
                let mut reader = rt.state.readers.get(&book_id).unwrap().borrow_mut();
                let flow = reader.ensure_flow(0).clone();
                let page1 = reader.page(0, 1).expect("right page").clone();
                let mid = &page1.slices[page1.slices.len() / 2];
                let b = &flow.blocks[mid.block_idx];
                format!("bk:0:{}", b.byte_start + mid.text_start)
            };
            let r = rect_of(&rt, &right_key).expect("right slice rect");
            rt.pointer_down(r[0] + 18.0, r[1] + 10.0);
            rt.pointer_move(r[0] + 110.0, r[1] + 10.0);
            rt.pointer_up(r[0] + 110.0, r[1] + 10.0);
            rt.frame(1.0 / 60.0);
            rt.frame(1.0 / 60.0);

            let (hx, hy) = rt.find("selection-highlight-btn").expect("highlight btn");
            rt.pointer_down(hx, hy);
            rt.pointer_up(hx, hy);
            rt.frame(1.0 / 60.0);
            rt.frame(1.0 / 60.0);

            assert_eq!(
                rt.state.readers.get(&book_id).unwrap().borrow().spread,
                1,
                "opening Notes panel should collapse 2-page spread to 1-page"
            );
            let hls = &rt.state.book(book_id).unwrap().data.highlights;
            assert_eq!(hls.len(), 2, "second highlight should be added");
            let hl = hls.last().expect("new right-page highlight");
            assert!(
                highlight_is_visible(&rt, book_id, hl.first, hl.stop),
                "right-page highlight [{}, {}) must remain visible after spread collapse",
                hl.first,
                hl.stop
            );
        }

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn sidebar_shift_click_multiselect_drag_between_folders_and_multi_delete() {
        let dir = std::env::temp_dir().join(format!(
            "azoth-sidebar-drag-test-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("Archive")).unwrap();
        std::fs::create_dir_all(dir.join("Inbox")).unwrap();
        std::fs::write(dir.join("Alpha.md"), "Alpha body").unwrap();
        std::fs::write(dir.join("Beta.md"), "Beta body").unwrap();
        std::fs::write(dir.join("Gamma.md"), "Gamma body").unwrap();

        let container = r#"<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>"#;
        let opf = r#"<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Guide</dc:title>
  </metadata>
  <manifest><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
  <spine><itemref idref="c1"/></spine>
</package>"#;
        let ch1 = r#"<html xmlns="http://www.w3.org/1999/xhtml"><body><p>Hello</p></body></html>"#;
        let epub = book::zip::build_test_zip(&[
            ("META-INF/container.xml", container.as_bytes()),
            ("OEBPS/content.opf", opf.as_bytes()),
            ("OEBPS/ch1.xhtml", ch1.as_bytes()),
        ]);
        std::fs::write(dir.join("Guide.epub"), &epub).unwrap();

        let mut ws = Workspace::empty(data::state::StateDb::memory());
        ws.open_folder(&dir.to_string_lossy());

        let mut rt = Runtime::new(ws, ui::view, theme::WINDOW_SIZE, Env::new(true, 1.0));
        rt.on_key = Some(ui::on_key);
        rt.frame(0.0);
        rt.frame(1.0 / 60.0);

        let shown = rt.state.shown_entries();
        assert_eq!(shown.len(), 4, "expected 3 notes + 1 book at root");
        let first_entry = shown[0];
        let third_entry = shown[2];

        let key_of = |e: data::Entry| match e {
            data::Entry::Note(id) => format!("sidebar-note:{}", id.0),
            data::Entry::Book(id) => format!("sidebar-book:{}", id.0),
        };

        // Click first entry to open it.
        let (x0, y0) = rt.find(&key_of(first_entry)).expect("first entry");
        rt.pointer_down(x0, y0);
        rt.pointer_up(x0, y0);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.entry_on_screen(), Some(first_entry));
        assert!(rt.state.selected_entries().is_empty());

        // Shift+click third entry selects the contiguous range [0..=2] while keeping first open.
        rt.physical_input(rune::PhysicalInput::Modifiers(rune::Mods {
            shift: true,
            ..Default::default()
        }));
        rt.frame(1.0 / 60.0);
        let (x2, y2) = rt.find(&key_of(third_entry)).expect("third entry");
        rt.pointer_down(x2, y2);
        rt.pointer_up(x2, y2);
        rt.frame(1.0 / 60.0);
        rt.physical_input(rune::PhysicalInput::Modifiers(rune::Mods::default()));
        rt.frame(1.0 / 60.0);

        assert_eq!(rt.state.entry_on_screen(), Some(first_entry));
        assert_eq!(rt.state.selected_entries(), shown[0..=2].to_vec());

        // Drag one of the selected rows onto Archive folder; all 3 move into Archive on disk.
        let (ax, ay) = rt.find("sidebar-folder:Archive").expect("Archive folder");
        rt.pointer_down(x2, y2);
        rt.pointer_move(ax, ay);
        rt.frame(1.0 / 60.0);
        assert!(
            rt.find("sidebar-drag-ghost").is_some(),
            "drag ghost should appear while dragging"
        );
        rt.pointer_up(ax, ay);
        rt.frame(1.0 / 60.0);
        rt.frame(1.0 / 60.0);

        assert!(rt.find("sidebar-drag-ghost").is_none());
        for &e in &shown[0..=2] {
            assert_eq!(
                rt.state.entry_folder(e),
                "Archive",
                "selected item {e:?} should have moved into Archive"
            );
        }
        assert!(rt.state.expanded.contains("Archive"));

        // Drag the first item OUT of Archive onto the blank bottom area of sidebar-tree (root).
        let (fx, fy) = rt.find(&key_of(first_entry)).expect("first entry in Archive");
        let tree_rect = rt
            .elements()
            .into_iter()
            .find(|e| e.key.as_deref() == Some("sidebar-tree"))
            .expect("sidebar-tree")
            .rect;
        let root_x = tree_rect[0] + tree_rect[2] * 0.5;
        let root_y = tree_rect[1] + tree_rect[3] - 24.0;
        rt.pointer_down(fx, fy);
        rt.pointer_move(root_x, root_y);
        rt.pointer_up(root_x, root_y);
        rt.frame(1.0 / 60.0);
        rt.frame(1.0 / 60.0);

        assert_eq!(
            rt.state.entry_folder(first_entry),
            "",
            "dragging onto empty tree area should move back to root"
        );

        // Drag Archive folder into Inbox folder.
        let (ax, ay) = rt.find("sidebar-folder:Archive").expect("Archive folder");
        let (ix, iy) = rt.find("sidebar-folder:Inbox").expect("Inbox folder");
        rt.pointer_down(ax, ay);
        rt.pointer_move(ix, iy);
        rt.pointer_up(ix, iy);
        rt.frame(1.0 / 60.0);
        rt.frame(1.0 / 60.0);

        assert!(rt.state.has_folder("Inbox/Archive"));
        assert!(!rt.state.has_folder("Archive"));
        assert!(dir.join("Inbox").join("Archive").is_dir());

        // Attempting to drag Inbox into its own child Inbox/Archive is rejected.
        assert!(!rt.state.can_move_folder("Inbox", "Inbox/Archive"));
        let (ix2, iy2) = rt.find("sidebar-folder:Inbox").expect("Inbox");
        let (child_x, child_y) = rt
            .find("sidebar-folder:Inbox/Archive")
            .expect("Inbox/Archive");
        rt.pointer_down(ix2, iy2);
        rt.pointer_move(child_x, child_y);
        rt.pointer_up(child_x, child_y);
        rt.frame(1.0 / 60.0);
        assert!(rt.state.has_folder("Inbox"));
        assert!(rt.state.has_folder("Inbox/Archive"));

        // Shift-select 2 items and right-click -> context menu omits Rename and deletes both.
        let shown2 = rt.state.shown_entries();
        let a = shown2[0];
        let b = shown2[1];
        let (ax, ay) = rt.find(&key_of(a)).expect("row a");
        rt.pointer_down(ax, ay);
        rt.pointer_up(ax, ay);
        rt.frame(1.0 / 60.0);
        rt.physical_input(rune::PhysicalInput::Modifiers(rune::Mods {
            shift: true,
            ..Default::default()
        }));
        rt.frame(1.0 / 60.0);
        let (bx, by) = rt.find(&key_of(b)).expect("row b");
        rt.pointer_down(bx, by);
        rt.pointer_up(bx, by);
        rt.frame(1.0 / 60.0);
        rt.physical_input(rune::PhysicalInput::Modifiers(rune::Mods::default()));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.selected_entries().len(), 2);

        rt.secondary_down(bx, by);
        rt.secondary_up(bx, by);
        rt.frame(1.0 / 60.0);
        assert!(
            rt.find("ctx-rename").is_none(),
            "multi-selection menu must omit Rename"
        );
        let (dx, dy) = rt.find("ctx-delete").expect("ctx-delete");
        rt.pointer_down(dx, dy);
        rt.pointer_up(dx, dy);
        rt.frame(1.0 / 60.0);
        assert!(rt.find("delete-dialog").is_some());

        let (cx, cy) = rt.find("delete-confirm-btn").expect("delete-confirm-btn");
        rt.pointer_down(cx, cy);
        rt.pointer_up(cx, cy);
        rt.frame(1.0 / 60.0);

        assert!(!rt.state.has_entry(a));
        assert!(!rt.state.has_entry(b));
        assert!(rt.state.selected_entries().is_empty());

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn settings_modal_general_editor_and_about_work_and_persist() {
        let dir = std::env::temp_dir().join(format!(
            "azoth-settings-test-{}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("Notes")).unwrap();
        std::fs::write(dir.join("Notes").join("Sample.md"), "Body text").unwrap();

        let log_file = dir.join("test-azoth.log");
        let export_dir = dir.join("exports");
        log::init_at(log_file);

        let mut ws = Workspace::empty(data::state::StateDb::memory());
        ws.open_folder(&dir.to_string_lossy());
        let note_id = ws.notes[0].id;
        ws.open_note(note_id);

        let mut rt = Runtime::new(ws, ui::view, theme::WINDOW_SIZE, Env::new(true, 1.0));
        rt.on_key = Some(ui::on_key);
        rt.frame(0.0);
        assert!(rt.find(&format!("note-title:{}", note_id.0)).is_some());

        // Click gear button in sidebar footer to open Settings modal.
        let (sx, sy) = rt.find("sidebar-settings-btn").expect("settings btn");
        rt.pointer_down(sx, sy);
        rt.pointer_up(sx, sy);
        rt.frame(1.0 / 60.0);
        assert!(rt.find("settings-modal").is_some());
        assert_eq!(rt.state.settings_ui.section, data::SettingsSection::General);

        // Clicking empty non-interactive space inside the modal must NOT close it.
        let modal_rect = rt
            .elements()
            .into_iter()
            .find(|e| e.key.as_deref() == Some("settings-modal"))
            .expect("settings-modal rect")
            .rect;
        let inside_x = modal_rect[0] + modal_rect[2] - 40.0;
        let inside_y = modal_rect[1] + modal_rect[3] - 40.0;
        rt.pointer_down(inside_x, inside_y);
        rt.pointer_up(inside_x, inside_y);
        rt.frame(1.0 / 60.0);
        assert!(
            rt.find("settings-modal").is_some(),
            "clicking blank space inside settings modal must keep it open"
        );

        // General: toggle progress and folder counts off.
        let (px, py) = rt.find("settings-show-progress").expect("show-progress");
        rt.pointer_down(px, py);
        rt.pointer_up(px, py);
        rt.frame(1.0 / 60.0);
        let (cx, cy) = rt.find("settings-show-counts").expect("show-counts");
        rt.pointer_down(cx, cy);
        rt.pointer_up(cx, cy);
        rt.frame(1.0 / 60.0);
        assert!(!rt.state.settings.show_progress);
        assert!(!rt.state.settings.show_counts);

        // Switch to Editor section.
        let (ex, ey) = rt.find("settings-tab-editor").expect("editor tab");
        rt.pointer_down(ex, ey);
        rt.pointer_up(ex, ey);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.settings_ui.section, data::SettingsSection::Editor);

        // Drag font-size slider to the right end (24px).
        let slider_rect = rt
            .elements()
            .into_iter()
            .find(|e| e.key.as_deref() == Some("settings-font-size-slider"))
            .expect("slider")
            .rect;
        let sl_y = slider_rect[1] + slider_rect[3] * 0.5;
        rt.pointer_down(slider_rect[0] + slider_rect[2] - 2.0, sl_y);
        rt.pointer_up(slider_rect[0] + slider_rect[2] - 2.0, sl_y);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.settings.font_size, 24.0);

        // Update line height (valid) and verify invalid input does not corrupt setting.
        rt.state.settings_ui.line_height_edit.replace_text("2.1".to_string());
        rt.state.set_line_height_from_field();
        assert!((rt.state.settings.line_height - 2.1).abs() < 0.001);
        rt.state.settings_ui.line_height_edit.replace_text("99".to_string());
        rt.state.set_line_height_from_field();
        assert!((rt.state.settings.line_height - 2.1).abs() < 0.001);
        rt.state.reset_line_height_field();
        assert_eq!(rt.state.settings_ui.line_height_edit.text, "2.1");

        // Set typeface and verify Family::Named resolution.
        rt.state.settings_ui.typeface_edit.replace_text("Georgia".to_string());
        rt.state.set_typeface_from_field();
        assert_eq!(rt.state.settings.typeface, "Georgia");
        assert!(matches!(
            rt.state.settings.body_family(),
            rune::Family::Named("Georgia")
        ));

        // Width segmented control & Display title switch.
        let [wx, wy, ww, wh] = elem_rect(&rt, "settings-width");
        rt.pointer_down(wx + ww * 0.5, wy + wh * 0.5);
        rt.pointer_up(wx + ww * 0.5, wy + wh * 0.5);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.settings.width, data::EditorWidth::Wide);

        let (tx, ty) = rt.find("settings-show-title").expect("show title");
        rt.pointer_down(tx, ty);
        rt.pointer_up(tx, ty);
        rt.frame(1.0 / 60.0);
        assert!(!rt.state.settings.show_title);
        assert!(rt.find(&format!("note-title:{}", note_id.0)).is_none());

        // Switch to About section and export logs.
        let (abx, aby) = rt.find("settings-tab-about").expect("about tab");
        rt.pointer_down(abx, aby);
        rt.pointer_up(abx, aby);
        rt.frame(1.0 / 60.0);
        assert!(rt.find("settings-export-logs-btn").is_some());
        rt.state.export_logs_to(&export_dir);
        rt.invalidate();
        rt.frame(1.0 / 60.0);
        assert!(!rt.state.settings_ui.exported_path.is_empty());
        assert!(std::path::Path::new(&rt.state.settings_ui.exported_path).is_file());
        assert!(rt.find("settings-export-status").is_some());

        // Close settings via Escape; section stays on About when reopened.
        rt.key(rune::KeyEvent::from(rune::Key::Escape));
        rt.frame(1.0 / 60.0);
        assert!(rt.find("settings-modal").is_none());
        assert_eq!(rt.state.settings_ui.section, data::SettingsSection::About);

        // Reopen and verify clicking outside the modal (on the scrim) closes it.
        rt.pointer_down(sx, sy);
        rt.pointer_up(sx, sy);
        rt.frame(1.0 / 60.0);
        assert!(rt.find("settings-modal").is_some());
        rt.pointer_down(10.0, 10.0);
        rt.pointer_up(10.0, 10.0);
        rt.frame(1.0 / 60.0);
        assert!(
            rt.find("settings-modal").is_none(),
            "clicking outside settings modal should close it"
        );

        // Reopening the folder reloads all persisted settings from .azoth/settings.json.
        let mut ws2 = Workspace::empty(data::state::StateDb::memory());
        ws2.open_folder(&dir.to_string_lossy());
        assert!(!ws2.settings.show_progress);
        assert!(!ws2.settings.show_counts);
        assert_eq!(ws2.settings.font_size, 24.0);
        assert!((ws2.settings.line_height - 2.1).abs() < 0.001);
        assert_eq!(ws2.settings.typeface, "Georgia");
        assert_eq!(ws2.settings.width, data::EditorWidth::Wide);
        assert!(!ws2.settings.show_title);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn command_palette_and_ctrl_o_file_picker_work() {
        let mut rt = runtime_for(samples::apply_editor);
        rt.on_key = Some(ui::on_key);
        let cmd = |ch: char| rune::KeyEvent {
            key: rune::Key::Command(ch),
            mods: rune::Mods {
                cmd: true,
                ..Default::default()
            },
        };

        // Focus the note body first and verify Mod+K still opens the command palette.
        let (bx, by) = rt.find("note-body:0").expect("note-body:0");
        rt.pointer_down(bx, by);
        rt.pointer_up(bx, by);
        rt.frame(1.0 / 60.0);

        rt.key(cmd('k'));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.palette.open, Some(data::PaletteKind::Commands));
        assert!(rt.find("palette-modal").is_some());
        assert!(rt.find("palette-input").is_some());

        // Clicking blank interior space inside the palette must NOT close it.
        let p_rect = elem_rect(&rt, "palette-modal");
        rt.pointer_down(p_rect[0] + p_rect[2] - 8.0, p_rect[1] + 6.0);
        rt.pointer_up(p_rect[0] + p_rect[2] - 8.0, p_rect[1] + 6.0);
        rt.frame(1.0 / 60.0);
        assert!(rt.find("palette-modal").is_some());

        // Filter commands via fuzzy/folded query ("tgl sdb" -> "Toggle sidebar") and press Enter.
        rt.state.palette.query.replace_text("toggle side".to_string());
        rt.state.palette.selected = 0;
        rt.invalidate();
        rt.frame(1.0 / 60.0);
        assert_eq!(
            ui::palette::filtered_items(&rt.state, data::PaletteKind::Commands)
                .first()
                .map(|i| i.title.as_str()),
            Some("Toggle sidebar")
        );
        assert!(rt.state.sidebar_open);
        rt.key(rune::KeyEvent::from(rune::Key::Enter));
        rt.frame(1.0 / 60.0);
        assert!(!rt.state.sidebar_open);
        assert!(rt.find("palette-modal").is_none());

        // Open command palette again, switch directly to Ctrl+O file picker, and verify items.
        rt.key(cmd('k'));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.palette.open, Some(data::PaletteKind::Commands));
        rt.key(cmd('o'));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.palette.open, Some(data::PaletteKind::Files));

        // Non-matching query shows empty state.
        rt.state
            .palette
            .query
            .replace_text("zzzz-no-match-999".to_string());
        rt.invalidate();
        rt.frame(1.0 / 60.0);
        assert!(rt.find("palette-empty").is_some());

        // Search by book title ("moby") and open Moby-Dick with Enter.
        rt.state.palette.query.replace_text("moby".to_string());
        rt.state.palette.selected = 0;
        rt.invalidate();
        rt.frame(1.0 / 60.0);
        let matches = ui::palette::filtered_items(&rt.state, data::PaletteKind::Files);
        assert_eq!(
            matches.first().map(|m| m.title.as_str()),
            Some("Moby-Dick; or, The Whale")
        );
        rt.key(rune::KeyEvent::from(rune::Key::Enter));
        rt.frame(1.0 / 60.0);
        assert!(rt.find("palette-modal").is_none());
        assert_eq!(rt.state.on_screen, data::Tab::Book(data::BookId(0)));

        // Open Ctrl+O again, arrow down, verify selection wraps/moves, and dismiss via outside click.
        rt.key(cmd('o'));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.palette.selected, 0);
        rt.key(rune::KeyEvent::from(rune::Key::Down));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.palette.selected, 1);
        rt.key(rune::KeyEvent::from(rune::Key::Up));
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.palette.selected, 0);
        rt.pointer_down(10.0, 10.0);
        rt.pointer_up(10.0, 10.0);
        rt.frame(1.0 / 60.0);
        assert!(rt.find("palette-modal").is_none());

        // F2 starts renaming the currently open book and opens the sidebar.
        rt.key(rune::KeyEvent::from(rune::Key::Function(2)));
        rt.frame(1.0 / 60.0);
        assert!(rt.state.sidebar_open);
        assert_eq!(
            rt.state.sidebar_edit,
            Some(data::SidebarEdit::RenameBook(data::BookId(0)))
        );
    }

    #[test]
    fn sidebar_context_menu_expands_for_multi_delete_label() {
        let mut rt = runtime_for(samples::apply_home_book);
        let note0 = data::Entry::Note(data::NoteId(0));
        let note1 = data::Entry::Note(data::NoteId(1));
        let book0 = data::Entry::Book(data::BookId(0));
        let book1 = data::Entry::Book(data::BookId(1));
        rt.state.open_note(data::NoteId(0));
        rt.state.sidebar_selection = vec![note0, note1, book0, book1];
        rt.state.sidebar_menu = Some((
            data::SidebarMenuTarget::Note(data::NoteId(0)),
            [120.0, 220.0],
        ));
        rt.invalidate();
        rt.frame(1.0 / 60.0);

        let menu_rect = elem_rect(&rt, "sidebar-context-menu");
        let del_rect = elem_rect(&rt, "ctx-delete");
        assert!(
            menu_rect[2] > 205.0,
            "context menu should expand past 188px to fit 'Delete 2 notes and 2 books', got width {}",
            menu_rect[2]
        );
        assert!(
            del_rect[0] + del_rect[2] <= menu_rect[0] + menu_rect[2] + 0.5,
            "ctx-delete must fit inside sidebar-context-menu"
        );
    }

    #[test]
    fn settings_about_shows_check_and_update_buttons_across_states() {
        let mut rt = runtime_for(samples::apply_home_book);
        rt.state.open_settings();
        rt.state.settings_ui.section = data::SettingsSection::About;
        rt.invalidate();
        rt.frame(1.0 / 60.0);

        let assert_fits = |rt: &Runtime<Workspace>, key: &str| {
            let modal = elem_rect(rt, "settings-modal");
            let r = elem_rect(rt, key);
            assert!(
                r[0] + r[2] <= modal[0] + modal[2] - 20.0,
                "{key} overflows settings-modal right edge: elem={r:?} modal={modal:?}"
            );
        };

        // Idle: Check for updates button shown, Update button hidden.
        assert_fits(&rt, "settings-check-updates-btn");
        assert!(rt.find("settings-update-btn").is_none());

        // Available: shows version status + Check + Update button, all inside modal.
        rt.state.update_status = update::UpdateStatus::Available {
            version: "0.4.0-beta".to_string(),
        };
        rt.invalidate();
        rt.frame(1.0 / 60.0);
        assert_fits(&rt, "settings-update-status");
        assert_fits(&rt, "settings-check-updates-btn");
        assert_fits(&rt, "settings-update-btn");

        // Downloading: shows progress status + disabled Updating button, no overflow.
        rt.state.update_status = update::UpdateStatus::Downloading {
            version: "0.4.0-beta".to_string(),
            progress: 96,
        };
        rt.invalidate();
        rt.frame(1.0 / 60.0);
        assert_fits(&rt, "settings-update-status");
        assert!(rt.find("settings-check-updates-btn").is_none());
        assert_fits(&rt, "settings-update-btn");

        // ReadyToRestart: shows ready status + Restart to update button, no overflow.
        rt.state.update_status = update::UpdateStatus::ReadyToRestart {
            version: "0.4.0-beta".to_string(),
        };
        rt.invalidate();
        rt.frame(1.0 / 60.0);
        assert_fits(&rt, "settings-update-status");
        assert!(rt.find("settings-check-updates-btn").is_none());
        assert_fits(&rt, "settings-update-btn");

        // UpToDate & Error render cleanly inside modal without Update button.
        for status in [
            update::UpdateStatus::UpToDate,
            update::UpdateStatus::Error(
                "Update failed: Permission denied replacing binary. Download the new installer from GitHub."
                    .to_string(),
            ),
        ] {
            let is_err = matches!(status, update::UpdateStatus::Error(_));
            rt.state.update_status = status;
            rt.invalidate();
            rt.frame(1.0 / 60.0);
            assert_fits(&rt, "settings-check-updates-btn");
            assert!(rt.find("settings-update-btn").is_none());
            if is_err {
                assert_fits(&rt, "settings-update-error");
            } else {
                assert_fits(&rt, "settings-update-status");
            }
        }
    }

    #[test]
    fn app_icon_registers_with_rune() {
        assert!(
            rune::set_app_icon(art::APP_ICON_BYTES).is_ok(),
            "embedded app icon should decode and register with Rune"
        );
    }
}
