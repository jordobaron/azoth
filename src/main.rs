//! Azoth: Markdown notes and EPUB reader, built on Rune.

#![forbid(unsafe_code)]

mod art;
mod covers;
mod data;
mod icons;
mod theme;
mod ui;

use rune::{App, AppSpec, ColorScheme};

use crate::data::Workspace;
use crate::data::samples;

fn app_spec() -> AppSpec<Workspace> {
    AppSpec {
        min_size: Some(theme::MIN_WINDOW_SIZE),
        fonts: theme::FONTS,
        families: theme::FAMILIES,
        on_key: Some(ui::on_key),
        scenes: &[
            ("home-book", samples::apply_home_book),
            ("home-note", samples::apply_home_note),
            ("home-morning", samples::apply_home_morning),
            ("empty", samples::apply_empty_folder),
            ("no-folder", samples::apply_no_folder),
            ("recents", samples::apply_recents_popover),
        ],
        ..AppSpec::new("Azoth", theme::WINDOW_SIZE, Workspace::blank, ui::view)
    }
}

fn main() {
    rune::prewarm_gpu();
    let app = App::new(app_spec()).color_scheme(ColorScheme::Dark);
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
    fn home_book_renders_and_click_is_noop() {
        let mut rt = runtime_for(samples::apply_home_book);
        let initial_tab = rt.state.on_screen;
        let initial_tabs = rt.state.tabs.len();

        for key in [
            "continue-card",
            "recent-note:0",
            "recent-book:0",
            "sidebar-note:1",
            "sidebar-note:2",
            "sidebar-book:0",
        ] {
            let (x, y) = rt.find(key).unwrap_or_else(|| panic!("missing {key}"));
            rt.pointer_down(x, y);
            rt.pointer_up(x, y);
            rt.frame(1.0 / 60.0);
            assert_eq!(rt.state.on_screen, initial_tab);
            assert_eq!(rt.state.tabs.len(), initial_tabs);
        }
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
}
