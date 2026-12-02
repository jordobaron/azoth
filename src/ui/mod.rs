//! Top-level Azoth application view: sidebar, divider, tab bar, main page,
//! and root-level popover overlays.

pub mod home;
pub mod sidebar;
pub mod tabbar;

use rune::{Color, Cx, El, Key, KeyEvent, Tx, col, el, row, text};

use crate::data::Workspace;
use crate::icons;
use crate::theme::{self, sans};

fn no_folder_page() -> El {
    let p = theme::palette();
    col()
        .key("no-folder")
        .grow(1.0)
        .w_full()
        .h_full()
        .center()
        .gap(16.0)
        .child(
            text("No folder open")
                .font(sans(15.0, 400.0, 1.4))
                .color(p.ink_faint),
        )
        .child(home::page_button(
            "open-folder-btn",
            &icons::FOLDER,
            "Open folder…",
            sidebar::trigger_open_folder,
        ))
}

fn main_column(ws: &Workspace) -> El {
    let page = if ws.dir.is_empty() {
        no_folder_page()
    } else {
        home::home_page(ws)
    };

    col()
        .key("main-column")
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .min_h(0.0)
        .h_full()
        .child(tabbar::tab_bar(ws))
        .child(page)
}

pub fn view(ws: &Workspace, _cx: &mut Cx<Workspace>) -> El {
    let p = theme::palette();

    let mut shell = row().w_full().h_full().items_stretch();
    if ws.sidebar_open {
        shell = shell
            .child(sidebar::sidebar(ws))
            .child(el().w(1.0).h_full().fill(p.line_edge));
    }
    shell = shell.child(main_column(ws));

    let mut root = el()
        .key("azoth-root")
        .w_full()
        .h_full()
        .fill(p.bg_base)
        .child(shell);

    if ws.recents_open || ws.new_menu_open {
        root = root.child(
            el().key("popover-scrim")
                .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                .fill(Color::TRANSPARENT)
                .on_background_press(|ws: &mut Workspace| ws.close_popovers()),
        );
        if ws.recents_open {
            root = root.child(sidebar::recent_folders_popover(ws));
        }
        if ws.new_menu_open {
            root = root.child(sidebar::new_menu_popover());
        }
    }

    root
}

pub fn on_key(ws: &mut Workspace, event: &KeyEvent, _tx: &mut Tx) -> bool {
    let mods = event.mods;
    match &event.key {
        Key::Escape if ws.recents_open || ws.new_menu_open => {
            ws.close_popovers();
            true
        }
        Key::Tab if mods.ctrl && !mods.alt => {
            ws.cycle_tab(if mods.shift { -1 } else { 1 });
            true
        }
        Key::Text(s) if mods.primary() && !mods.alt => {
            if s.eq_ignore_ascii_case("b") && mods.shift {
                ws.sidebar_open = !ws.sidebar_open;
                return true;
            }
            if s.eq_ignore_ascii_case("t") && !mods.shift {
                ws.open_home_tab();
                return true;
            }
            if s.eq_ignore_ascii_case("w") && !mods.shift {
                ws.close_tab(ws.on_screen);
                return true;
            }
            false
        }
        _ => false,
    }
}
