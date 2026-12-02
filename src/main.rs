//! Azoth: Markdown notes and EPUB reader, built on Rune.

#![forbid(unsafe_code)]

mod art;
mod covers;
mod data;
mod editor;
mod icons;
mod theme;
mod ui;

use rune::{App, AppSpec, ColorScheme, Tx};

use crate::data::Workspace;
use crate::data::samples;

fn poll_workspace(ws: &mut Workspace, _time_s: f64, tx: &mut Tx) -> bool {
    let changed = ws.save_due();
    if let Some(wait) = ws.next_save_wait() {
        tx.wake_after(wait);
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
        ],
        ..AppSpec::new("Azoth", theme::WINDOW_SIZE, Workspace::blank, ui::view)
    }
}

fn main() {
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
    fn books_remain_noops_and_notes_open_in_editor() {
        let mut rt = runtime_for(samples::apply_home_book);
        let initial_tab = rt.state.on_screen;
        let initial_tabs = rt.state.tabs.len();

        for key in ["continue-card", "recent-book:0", "sidebar-book:0"] {
            let (x, y) = rt.find(key).unwrap_or_else(|| panic!("missing {key}"));
            rt.pointer_down(x, y);
            rt.pointer_up(x, y);
            rt.frame(1.0 / 60.0);
            assert_eq!(rt.state.on_screen, initial_tab);
            assert_eq!(rt.state.tabs.len(), initial_tabs);
        }

        // Clicking a recent note opens it in the editor, replacing the Home tab.
        let (nx, ny) = rt.find("recent-note:0").expect("recent-note:0");
        rt.pointer_down(nx, ny);
        rt.pointer_up(nx, ny);
        rt.frame(1.0 / 60.0);
        assert_eq!(rt.state.on_screen, data::Tab::Note(data::NoteId(0)));
        assert!(rt.find("note-editor:0").is_some());
        assert!(rt.find("note-title:0").is_some());
        assert!(rt.find("note-body:0").is_some());
    }

    #[test]
    fn editor_clicks_task_box_and_wiki_link() {
        let mut rt = runtime_for(samples::apply_editor);
        assert!(rt
            .state
            .note(data::NoteId(0))
            .unwrap()
            .body_edit
            .text
            .contains("- [x] Prepare vellum"));

        // Click the first task checkbox link to uncheck it.
        let (tx, ty) = rt.find("azoth-task:305").or_else(|| {
            let text = &rt.state.note(data::NoteId(0)).unwrap().body_edit.text;
            let pos = text.find("[x]").unwrap();
            rt.find(&format!("azoth-task:{pos}"))
        }).expect("task checkbox link");
        rt.pointer_move(tx, ty);
        rt.pointer_down(tx, ty);
        rt.frame(1.0 / 60.0);
        rt.pointer_up(tx, ty);
        rt.frame(1.0 / 60.0);
        assert!(
            rt.state
                .note(data::NoteId(0))
                .unwrap()
                .body_edit
                .text
                .contains("- [ ] Prepare vellum"),
            "clicking checked task box should uncheck it"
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
}
