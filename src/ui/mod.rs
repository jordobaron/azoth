//! Top-level Azoth application view: sidebar, divider, tab bar, main page,
//! and root-level popover overlays.

pub mod editor;
pub mod home;
pub mod palette;
pub mod reader;
pub mod settings;
pub mod sidebar;
pub mod tabbar;

use rune::{Anim, Color, Cx, El, Key, KeyEvent, Spring, Tx, col, el, row, text};
use rune_kit::{ControlSize, IconButton, IconButtonVariant};

use crate::data::{DropTarget, PaletteKind, Tab, Workspace};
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

fn main_column(ws: &Workspace, cx: &Cx<Workspace>) -> El {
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
            .child(sidebar::sidebar(ws, cx))
            .child(el().w(1.0).h_full().fill(p.line_edge));
    }
    shell = shell.child(main_column(ws, cx));

    let mut root = el()
        .key("azoth-root")
        .w_full()
        .h_full()
        .fill(p.bg_base)
        .motion(Spring::NONE)
        .instant_changes()
        .instant_entrances()
        .hover_motion_within(Anim::INSTANT, Anim::INSTANT)
        .on_drop_hover(|ws: &mut Workspace, over, _| {
            if over {
                ws.drop_hover = Some(DropTarget::Window);
            } else if ws.drop_hover == Some(DropTarget::Window) {
                ws.drop_hover = None;
            }
        })
        .on_drop_files(|ws: &mut Workspace, files, tx| {
            ws.drop_files(files, None);
            if let Some(wait) = ws.next_save_wait() {
                tx.wake_after(wait);
            }
        })
        .child(shell);

    if ws.drop_hover == Some(DropTarget::Window) {
        let hint = if ws.dir.is_empty() {
            "Drop a folder to open it"
        } else {
            "Drop Markdown, EPUB, images, or folders to add"
        };
        root = root.child(
            el().key("window-drop-overlay")
                .pin(Some(12.0), Some(12.0), Some(12.0), Some(12.0))
                .radius(12.0)
                .fill(p.gilt.alpha(0.06))
                .border(2.0, p.gilt.alpha(0.55))
                .center()
                .a11y_hidden()
                .child(
                    row()
                        .px(18.0)
                        .py(10.0)
                        .radius(10.0)
                        .fill(p.surface_4)
                        .border(1.0, p.line_popover)
                        .box_shadow(theme::popover_shadow())
                        .child(
                            text(hint)
                                .font(sans(13.5, 500.0, 1.35))
                                .color(p.ink_strong),
                        ),
                ),
        );
    }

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

    if let Some(menu) = sidebar::context_menu_popover(ws, cx) {
        root = root.child(menu);
    }

    if let Some(menu) = reader::selection_menu_popover(ws, cx) {
        root = root.child(menu);
    }

    if let Some(menu) = reader::mark_menu_popover(ws, cx) {
        root = root.child(menu);
    }

    if let Some(picker) = editor::link_picker_popover(ws, cx) {
        root = root.child(picker);
    }

    let mut overlays = Vec::new();
    sidebar::push_delete_confirm_dialog(ws, &mut overlays);
    for overlay in overlays {
        root = root.child(overlay);
    }

    if let Some(modal) = settings::settings_modal(ws, cx) {
        root = root.child(modal);
    }

    if let Some(modal) = palette::palette_modal(ws) {
        root = root.child(modal);
    }

    if let Some(ghost) = sidebar::drag_ghost_overlay(ws) {
        root = root.child(ghost);
    }

    if !ws.notice.is_empty() {
        root = root.child(notice_toast(ws));
    }

    root
}

fn notice_toast(ws: &Workspace) -> El {
    let p = theme::palette();
    row()
        .key("notice-toast")
        .pin(None, None, Some(16.0), Some(16.0))
        .max_w(360.0)
        .items_center()
        .gap(8.0)
        .pt(8.0)
        .pr(8.0)
        .pb(8.0)
        .pl(12.0)
        .radius(10.0)
        .fill(p.surface_4)
        .border(1.0, p.line_popover)
        .box_shadow(theme::popover_shadow())
        .child(
            text(ws.notice.as_str())
                .grow(1.0)
                .shrink()
                .min_w(0.0)
                .wrap()
                .font(sans(12.5, 400.0, 1.4))
                .color(p.ink_muted),
        )
        .child(
            IconButton::new(&icons::CLOSE)
                .variant(IconButtonVariant::GhostMuted)
                .control_size(ControlSize::Small)
                .label("Dismiss notice")
                .on_press(|ws: &mut Workspace| ws.clear_notice())
                .build(theme::kit())
                .key("notice-close"),
        )
}

pub fn on_key(ws: &mut Workspace, event: &KeyEvent, tx: &mut Tx) -> bool {
    let mods = event.mods;
    if ws.delete_confirm.is_some() {
        if matches!(event.key, Key::Escape) {
            ws.delete_confirm = None;
            return true;
        }
        if matches!(event.key, Key::Enter) {
            ws.confirm_delete();
            return true;
        }
        return false;
    }
    if ws.settings_ui.open {
        if matches!(event.key, Key::Escape) {
            ws.close_settings();
            return true;
        }
        return false;
    }
    if ws.palette.open.is_some() {
        if !mods.alt && !mods.shift {
            if event.is_command('k') {
                palette::open_and_focus(ws, PaletteKind::Commands, tx);
                return true;
            }
            if event.is_command('o') {
                palette::open_and_focus(ws, PaletteKind::Files, tx);
                return true;
            }
        }
        if matches!(event.key, Key::Escape) {
            ws.close_palette();
            return true;
        }
        return false;
    }
    if matches!(event.key, Key::Escape) {
        if ws.sidebar_edit.is_some() {
            ws.cancel_sidebar_edit();
            return true;
        }
        if ws.recents_open
            || ws.new_menu_open
            || ws.mark_menu.is_some()
            || ws.sidebar_menu.is_some()
            || !ws.link_picker.notes.is_empty()
        {
            ws.close_popovers();
            return true;
        }
        if !ws.sidebar_selection.is_empty() {
            ws.sidebar_selection.clear();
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
        tx.instant();
        ws.cycle_tab(if mods.shift { -1 } else { 1 });
        return true;
    }
    if !mods.ctrl
        && !mods.alt
        && !mods.cmd
        && !mods.logo
        && !ws.search.focused
        && ws.sidebar_edit.is_none()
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
        if event.is_command('k') && !mods.shift {
            palette::open_and_focus(ws, PaletteKind::Commands, tx);
            return true;
        }
        if event.is_command('o') && !mods.shift {
            palette::open_and_focus(ws, PaletteKind::Files, tx);
            return true;
        }
        if matches!(event.key, Key::Function(2))
            && !mods.ctrl
            && !mods.cmd
            && !mods.shift
            && !mods.logo
        {
            if let Some(id) = ws.current_note() {
                ws.sidebar_open = true;
                ws.start_rename_note(id);
                tx.focus("sidebar-name-input", false);
                return true;
            }
            if let Some(id) = ws.current_book() {
                ws.sidebar_open = true;
                ws.start_rename_book(id);
                tx.focus("sidebar-name-input", false);
                return true;
            }
        }
        if event.is_command('b') && mods.shift {
            ws.sidebar_open = !ws.sidebar_open;
            return true;
        }
        if event.is_command(',') && !mods.shift {
            ws.open_settings();
            return true;
        }
        if event.is_command('n') && !mods.shift {
            let folder = ws.active_note_folder();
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
            tx.instant();
            ws.open_home_tab();
            return true;
        }
        if event.is_command('w') && !mods.shift {
            tx.instant();
            ws.close_tab(ws.on_screen);
            return true;
        }
    }
    false
}
