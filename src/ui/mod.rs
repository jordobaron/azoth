//! Top-level Azoth application view: sidebar, divider, tab bar, main page,
//! and root-level popover overlays.

pub mod editor;
pub mod home;
pub mod reader;
pub mod sidebar;
pub mod tabbar;

use rune::{Color, Cx, El, Key, KeyEvent, Spring, Tx, col, el, row, text};

use crate::data::{Tab, Workspace};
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

fn main_column(ws: &Workspace, cx: &mut Cx<Workspace>) -> El {
    let page = if ws.dir.is_empty() {
        no_folder_page()
    } else {
        match ws.on_screen {
            Tab::Note(id) => editor::note_page(ws, id),
            Tab::Book(id) => reader::book_page(ws, id, cx),
            Tab::Home(_) => home::home_page(ws),
        }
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

pub fn view(ws: &Workspace, cx: &mut Cx<Workspace>) -> El {
    let p = theme::palette();

    let mut shell = row().w_full().h_full().items_stretch();
    if ws.sidebar_open {
        shell = shell
            .child(sidebar::sidebar(ws))
            .child(el().w(1.0).h_full().fill(p.line_edge));
    }
    shell = shell.child(main_column(ws, cx));

    let mut root = el()
        .key("azoth-root")
        .w_full()
        .h_full()
        .fill(p.bg_base)
        .motion(Spring::NONE)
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

    if let Some(menu) = reader::mark_menu_popover(ws, cx) {
        root = root.child(menu);
    }

    if let Some(picker) = editor::link_picker_popover(ws, cx) {
        root = root.child(picker);
    }

    root
}

pub fn on_key(ws: &mut Workspace, event: &KeyEvent, tx: &mut Tx) -> bool {
    let mods = event.mods;
    if matches!(event.key, Key::Escape) {
        if ws.recents_open
            || ws.new_menu_open
            || ws.mark_menu.is_some()
            || !ws.link_picker.notes.is_empty()
        {
            ws.close_popovers();
            return true;
        }
        if let Some(book_id) = ws.current_book()
            && let Some(cell) = ws.readers.get(&book_id)
            && cell.borrow().selection.is_some()
        {
            cell.borrow_mut().selection = None;
            tx.clear_text_selection();
            return true;
        }
    }
    if matches!(event.key, Key::Tab) && mods.ctrl && !mods.alt {
        ws.cycle_tab(if mods.shift { -1 } else { 1 });
        return true;
    }
    if !mods.ctrl
        && !mods.alt
        && !mods.cmd
        && !mods.logo
        && !ws.search.focused
        && let Some(book_id) = ws.current_book()
    {
        match &event.key {
            Key::Right | Key::PageDown => {
                ws.turn_page(book_id, true);
                tx.clear_text_selection();
                return true;
            }
            Key::Left | Key::PageUp => {
                ws.turn_page(book_id, false);
                tx.clear_text_selection();
                return true;
            }
            Key::Text(s) if s == " " => {
                ws.turn_page(book_id, !mods.shift);
                tx.clear_text_selection();
                return true;
            }
            _ => {}
        }
    }
    if !mods.alt {
        if event.is_command('b') && mods.shift {
            ws.sidebar_open = !ws.sidebar_open;
            return true;
        }
        if event.is_command('n') && !mods.shift {
            let folder = ws
                .current_note()
                .and_then(|id| ws.note(id))
                .map(|n| n.folder.clone())
                .unwrap_or_default();
            ws.new_note("Untitled", &folder);
            editor::apply_pending_focus(ws, tx);
            return true;
        }
        if event.is_command('l')
            && !mods.shift
            && let Some(id) = ws.current_note()
        {
            editor::insert_link(ws, id, tx);
            return true;
        }
        if event.is_command('t') && !mods.shift {
            ws.open_home_tab();
            return true;
        }
        if event.is_command('w') && !mods.shift {
            ws.close_tab(ws.on_screen);
            return true;
        }
    }
    false
}
