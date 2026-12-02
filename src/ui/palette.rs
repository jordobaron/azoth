//! Command palette (`Ctrl+K` / `Cmd+K`) and file picker (`Ctrl+O` / `Cmd+O`,
//! "Search notes and books"). Both share a keyboard-first modal overlay with
//! Unicode/accent-folded ranked filtering, `rune_kit::Keybind` shortcut caps,
//! and automatic focus trapping & restoration.

use rune::{
    Align, Color, Cursor, El, Icon, Key, KeyEvent, ScrollSpec, Tx, col, el, row, text, text_input,
};
use rune_kit::search::Fold;
use rune_kit::{Keybind, scroll_bar};

use crate::data::{BookId, DeleteTarget, NoteId, PaletteKind, Workspace};
use crate::icons;
use crate::theme::{self, sans};
use crate::ui::{editor, sidebar};

const PALETTE_WIDTH: f32 = 540.0;
const ROW_HEIGHT: f32 = 38.0;
const MAX_LIST_HEIGHT: f32 = ROW_HEIGHT * 9.0 + 12.0;

#[cfg(target_os = "macos")]
const MOD_CAP: &str = "⌘";
#[cfg(not(target_os = "macos"))]
const MOD_CAP: &str = "Ctrl";

#[cfg(target_os = "macos")]
const SHIFT_CAP: &str = "⇧";
#[cfg(not(target_os = "macos"))]
const SHIFT_CAP: &str = "Shift";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PaletteAction {
    OpenFilePicker,
    ToggleSidebar,
    NewNote,
    NewFolder,
    OpenFolder,
    AddBooks,
    OpenSettings,
    RenameNote(NoteId),
    RenameBook(BookId),
    DeleteNote(NoteId),
    DeleteBook(BookId),
    InsertLink(NoteId),
    NewTab,
    CloseTab,
    NextTab,
    PrevTab,
    OpenNote(NoteId),
    OpenBook(BookId),
}

pub struct PaletteItem {
    pub title: String,
    pub detail: String,
    pub icon: Option<&'static Icon>,
    pub shortcut: &'static [&'static str],
    pub action: PaletteAction,
}

fn command_items(ws: &Workspace) -> Vec<PaletteItem> {
    let mut items = Vec::with_capacity(14);
    items.push(PaletteItem {
        title: "Search notes and books".to_string(),
        detail: String::new(),
        icon: Some(&icons::SEARCH),
        shortcut: &[MOD_CAP, "O"],
        action: PaletteAction::OpenFilePicker,
    });
    items.push(PaletteItem {
        title: "Toggle sidebar".to_string(),
        detail: String::new(),
        icon: None,
        shortcut: &[MOD_CAP, SHIFT_CAP, "B"],
        action: PaletteAction::ToggleSidebar,
    });
    if !ws.dir.is_empty() {
        items.push(PaletteItem {
            title: "New note".to_string(),
            detail: String::new(),
            icon: Some(&icons::FILE_PLUS),
            shortcut: &[MOD_CAP, "N"],
            action: PaletteAction::NewNote,
        });
        items.push(PaletteItem {
            title: "New folder".to_string(),
            detail: String::new(),
            icon: Some(&icons::FOLDER_PLUS),
            shortcut: &[],
            action: PaletteAction::NewFolder,
        });
    }
    items.push(PaletteItem {
        title: "Open folder…".to_string(),
        detail: String::new(),
        icon: Some(&icons::FOLDER),
        shortcut: &[],
        action: PaletteAction::OpenFolder,
    });
    if !ws.dir.is_empty() {
        items.push(PaletteItem {
            title: "Add books…".to_string(),
            detail: "EPUB".to_string(),
            icon: Some(&icons::BOOK),
            shortcut: &[],
            action: PaletteAction::AddBooks,
        });
    }
    items.push(PaletteItem {
        title: "Settings".to_string(),
        detail: String::new(),
        icon: Some(&icons::SETTINGS),
        shortcut: &[MOD_CAP, ","],
        action: PaletteAction::OpenSettings,
    });
    if let Some(id) = ws.current_note() {
        items.push(PaletteItem {
            title: "Rename note".to_string(),
            detail: String::new(),
            icon: Some(&icons::PENCIL),
            shortcut: &["F2"],
            action: PaletteAction::RenameNote(id),
        });
        items.push(PaletteItem {
            title: "Delete note".to_string(),
            detail: String::new(),
            icon: Some(&icons::TRASH),
            shortcut: &[],
            action: PaletteAction::DeleteNote(id),
        });
        items.push(PaletteItem {
            title: "Insert link".to_string(),
            detail: String::new(),
            icon: None,
            shortcut: &[MOD_CAP, "L"],
            action: PaletteAction::InsertLink(id),
        });
    } else if let Some(id) = ws.current_book() {
        items.push(PaletteItem {
            title: "Rename book".to_string(),
            detail: String::new(),
            icon: Some(&icons::PENCIL),
            shortcut: &["F2"],
            action: PaletteAction::RenameBook(id),
        });
        items.push(PaletteItem {
            title: "Delete book".to_string(),
            detail: String::new(),
            icon: Some(&icons::TRASH),
            shortcut: &[],
            action: PaletteAction::DeleteBook(id),
        });
    }
    items.push(PaletteItem {
        title: "New tab".to_string(),
        detail: String::new(),
        icon: Some(&icons::PLUS),
        shortcut: &[MOD_CAP, "T"],
        action: PaletteAction::NewTab,
    });
    items.push(PaletteItem {
        title: "Close tab".to_string(),
        detail: String::new(),
        icon: Some(&icons::CLOSE),
        shortcut: &[MOD_CAP, "W"],
        action: PaletteAction::CloseTab,
    });
    items.push(PaletteItem {
        title: "Next tab".to_string(),
        detail: String::new(),
        icon: None,
        shortcut: &["Ctrl", "Tab"],
        action: PaletteAction::NextTab,
    });
    items.push(PaletteItem {
        title: "Previous tab".to_string(),
        detail: String::new(),
        icon: None,
        shortcut: &["Ctrl", SHIFT_CAP, "Tab"],
        action: PaletteAction::PrevTab,
    });
    items
}

fn file_items(ws: &Workspace) -> Vec<PaletteItem> {
    let mut notes: Vec<_> = ws.notes.iter().collect();
    notes.sort_by(|a, b| b.modified.total_cmp(&a.modified));

    let mut books: Vec<_> = ws.books.iter().collect();
    books.sort_by(|a, b| {
        a.shown_title()
            .to_lowercase()
            .cmp(&b.shown_title().to_lowercase())
    });

    let mut items = Vec::with_capacity(notes.len() + books.len());
    for note in notes {
        items.push(PaletteItem {
            title: note.title.clone(),
            detail: note.folder.clone(),
            icon: Some(&icons::FILE),
            shortcut: &[],
            action: PaletteAction::OpenNote(note.id),
        });
    }
    for book in books {
        items.push(PaletteItem {
            title: book.shown_title().to_string(),
            detail: book.folder.clone(),
            icon: Some(&icons::BOOK),
            shortcut: &[],
            action: PaletteAction::OpenBook(book.id),
        });
    }
    items
}

/// Scores a candidate against `query` using Unicode/accent folding plus fuzzy
/// subsequence fallback. Higher scores rank earlier.
pub fn match_score(query: &str, title: &str, detail: &str) -> Option<i32> {
    let trimmed = query.trim();
    if trimmed.is_empty() {
        return Some(0);
    }
    let fold = Fold::default();

    let title_hits = fold.find(title, trimmed);
    if let Some(first) = title_hits.first() {
        let len_penalty = (title.len() as i32).min(400);
        if first.start == 0 {
            return Some(3000 - len_penalty);
        }
        let prev_is_sep = title[..first.start]
            .chars()
            .next_back()
            .is_some_and(|c| !c.is_alphanumeric());
        if prev_is_sep {
            return Some(2200 - (first.start as i32).min(400));
        }
        return Some(1600 - (first.start as i32).min(400));
    }

    if !detail.is_empty() {
        let detail_hits = fold.find(detail, trimmed);
        if let Some(first) = detail_hits.first() {
            return Some(1100 - (first.start as i32).min(400));
        }
    }

    // Subsequence fallback across title, then "detail/title".
    if let Some(score) = subsequence_score(trimmed, title) {
        return Some(700 + score);
    }
    if !detail.is_empty() {
        let combined = format!("{detail}/{title}");
        if let Some(score) = subsequence_score(trimmed, &combined) {
            return Some(400 + score);
        }
    }
    None
}

fn subsequence_score(query: &str, haystack: &str) -> Option<i32> {
    let needle: Vec<char> = query
        .chars()
        .filter(|c| !c.is_whitespace())
        .flat_map(char::to_lowercase)
        .collect();
    if needle.is_empty() {
        return Some(0);
    }
    let hay: Vec<char> = haystack.chars().flat_map(char::to_lowercase).collect();
    let mut qi = 0usize;
    let mut first = None;
    for (i, &ch) in hay.iter().enumerate() {
        if ch == needle[qi] {
            if first.is_none() {
                first = Some(i);
            }
            qi += 1;
            if qi == needle.len() {
                let start = first.unwrap_or(0);
                let span = (i + 1).saturating_sub(start);
                return Some(200 - (span as i32).min(150) - (start as i32).min(50));
            }
        }
    }
    None
}

pub fn filtered_items(ws: &Workspace, kind: PaletteKind) -> Vec<PaletteItem> {
    let all = match kind {
        PaletteKind::Commands => command_items(ws),
        PaletteKind::Files => file_items(ws),
    };
    let query = ws.palette.query.text.trim();
    if query.is_empty() {
        return all;
    }
    let mut scored: Vec<(i32, usize, PaletteItem)> = all
        .into_iter()
        .enumerate()
        .filter_map(|(idx, item)| {
            let score = match_score(query, &item.title, &item.detail)?;
            Some((score, idx, item))
        })
        .collect();
    scored.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
    scored.into_iter().map(|(_, _, item)| item).collect()
}

pub fn open_and_focus(ws: &mut Workspace, kind: PaletteKind, tx: &mut Tx) {
    tx.instant();
    if ws.palette.open == Some(kind) {
        ws.close_palette();
    } else {
        ws.open_palette(kind);
        tx.focus("palette-input", false);
    }
}

pub fn execute_action(ws: &mut Workspace, action: PaletteAction, tx: &mut Tx) {
    ws.close_palette();
    match action {
        PaletteAction::OpenFilePicker => {
            open_and_focus(ws, PaletteKind::Files, tx);
        }
        PaletteAction::ToggleSidebar => {
            ws.sidebar_open = !ws.sidebar_open;
        }
        PaletteAction::NewNote => {
            let folder = ws.active_note_folder();
            ws.new_note("Untitled", &folder);
            editor::apply_pending_focus(ws, tx);
        }
        PaletteAction::NewFolder => {
            ws.sidebar_open = true;
            ws.start_new_folder("");
            tx.focus("sidebar-name-input", false);
        }
        PaletteAction::OpenFolder => {
            sidebar::trigger_open_folder(ws, tx);
        }
        PaletteAction::AddBooks => {
            sidebar::trigger_add_books(String::new(), ws, tx);
        }
        PaletteAction::OpenSettings => {
            ws.open_settings();
        }
        PaletteAction::RenameNote(id) => {
            ws.sidebar_open = true;
            ws.start_rename_note(id);
            tx.focus("sidebar-name-input", false);
        }
        PaletteAction::RenameBook(id) => {
            ws.sidebar_open = true;
            ws.start_rename_book(id);
            tx.focus("sidebar-name-input", false);
        }
        PaletteAction::DeleteNote(id) => {
            ws.delete_confirm = Some(DeleteTarget::Note(id));
        }
        PaletteAction::DeleteBook(id) => {
            ws.delete_confirm = Some(DeleteTarget::Book(id));
        }
        PaletteAction::InsertLink(id) => {
            editor::insert_link(ws, id, tx);
        }
        PaletteAction::NewTab => {
            tx.instant();
            ws.open_home_tab();
        }
        PaletteAction::CloseTab => {
            tx.instant();
            ws.close_tab(ws.on_screen);
        }
        PaletteAction::NextTab => {
            tx.instant();
            ws.cycle_tab(1);
        }
        PaletteAction::PrevTab => {
            tx.instant();
            ws.cycle_tab(-1);
        }
        PaletteAction::OpenNote(id) => {
            tx.instant();
            ws.open_note(id);
        }
        PaletteAction::OpenBook(id) => {
            tx.instant();
            ws.open_book(id);
        }
    }
}

fn handle_palette_key(ws: &mut Workspace, ev: &KeyEvent, tx: &mut Tx) -> bool {
    let Some(kind) = ws.palette.open else {
        return false;
    };
    if !ev.mods.alt && !ev.mods.shift {
        if ev.is_command('k') {
            open_and_focus(ws, PaletteKind::Commands, tx);
            return true;
        }
        if ev.is_command('o') {
            open_and_focus(ws, PaletteKind::Files, tx);
            return true;
        }
    }
    match ev.key {
        Key::Escape => {
            ws.close_palette();
            true
        }
        Key::Down => {
            let count = filtered_items(ws, kind).len();
            if count > 0 {
                let next = (ws.palette.selected + 1) % count;
                ws.palette.selected = next;
                tx.scroll_into_view(format!("palette-item:{next}"));
            }
            true
        }
        Key::Up => {
            let count = filtered_items(ws, kind).len();
            if count > 0 {
                let cur = ws.palette.selected.min(count - 1);
                let next = if cur == 0 { count - 1 } else { cur - 1 };
                ws.palette.selected = next;
                tx.scroll_into_view(format!("palette-item:{next}"));
            }
            true
        }
        Key::Home => {
            let count = filtered_items(ws, kind).len();
            if count > 0 {
                ws.palette.selected = 0;
                tx.scroll_into_view("palette-item:0");
            }
            true
        }
        Key::End => {
            let count = filtered_items(ws, kind).len();
            if count > 0 {
                let last = count - 1;
                ws.palette.selected = last;
                tx.scroll_into_view(format!("palette-item:{last}"));
            }
            true
        }
        Key::Enter => {
            let items = filtered_items(ws, kind);
            let idx = ws.palette.selected.min(items.len().saturating_sub(1));
            if let Some(item) = items.get(idx) {
                execute_action(ws, item.action, tx);
            }
            true
        }
        _ => false,
    }
}

/// Root-level Command Palette (`Ctrl+K`) or File Picker (`Ctrl+O`) modal.
pub fn palette_modal(ws: &Workspace) -> Option<El> {
    let kind = ws.palette.open?;
    let p = theme::palette();
    let kit = theme::kit();
    let items = filtered_items(ws, kind);
    let active_idx = if items.is_empty() {
        0
    } else {
        ws.palette.selected.min(items.len() - 1)
    };

    let (title_label, placeholder, empty_text) = match kind {
        PaletteKind::Commands => ("Command palette", "Run a command…", "No matching commands"),
        PaletteKind::Files => (
            "Search notes and books",
            "Search notes and books",
            "Nothing matches",
        ),
    };

    let input_row = row()
        .w_full()
        .h(48.0)
        .px(16.0)
        .gap(10.0)
        .items_center()
        .border_sides([0.0, 0.0, 1.0, 0.0], p.line)
        .child(icons::glyph(&icons::SEARCH, 16.0, p.ink_faint))
        .child(
            text_input(&ws.palette.query, sans(14.5, 400.0, 1.3))
                .key("palette-input")
                .label(title_label)
                .single_line()
                .autofocus()
                .grow(1.0)
                .min_w(0.0)
                .h(32.0)
                .align_y(Align::Center)
                .color(p.ink_strong)
                .placeholder(placeholder, p.ink_faint)
                .caret(p.gilt, p.gilt.alpha(0.25))
                .on_edit(|ws: &mut Workspace| &mut ws.palette.query)
                .on_input_change(|ws: &mut Workspace, _| ws.palette.selected = 0)
                .on_input_key(handle_palette_key),
        );

    let list_body = if items.is_empty() {
        el().key("palette-empty")
            .w_full()
            .py(28.0)
            .center()
            .child(
                text(empty_text)
                    .font(sans(13.0, 400.0, 1.4))
                    .color(p.ink_faint),
            )
    } else {
        let count = items.len();
        let list_h = ((count as f32) * ROW_HEIGHT + 12.0).min(MAX_LIST_HEIGHT);
        let mut rows_col = col().w_full().py(6.0).px(6.0);
        for (idx, item) in items.into_iter().enumerate() {
            let active = idx == active_idx;
            let action = item.action;
            let mut r = row()
                .key(format!("palette-item:{idx}"))
                .role("option")
                .label(item.title.clone())
                .position_in_set(idx + 1, count)
                .focus_selected(active)
                .w_full()
                .h(ROW_HEIGHT)
                .px(10.0)
                .gap(10.0)
                .items_center()
                .radius(7.0)
                .cursor(Cursor::Pointer)
                .fill(if active {
                    p.surface_active
                } else {
                    Color::TRANSPARENT
                })
                .hover_fill(if active {
                    p.surface_active
                } else {
                    p.surface_5
                })
                .on_hover(move |ws: &mut Workspace| {
                    ws.palette.selected = idx;
                })
                .on_press_tx(move |ws: &mut Workspace, tx| {
                    execute_action(ws, action, tx);
                });

            let icon_slot = el().size(16.0, 16.0).center();
            let icon_slot = if let Some(ic) = item.icon {
                let ink = if active { p.ink_strong } else { p.ink_muted };
                icon_slot.child(icons::glyph(ic, 15.0, ink))
            } else {
                icon_slot
            };
            r = r.child(icon_slot);

            if item.detail.is_empty() {
                r = r.child(
                    text(item.title)
                        .font(sans(13.5, if active { 500.0 } else { 400.0 }, 1.3))
                        .color(if active { p.ink_strong } else { p.ink })
                        .grow(1.0)
                        .shrink()
                        .min_w(0.0)
                        .truncate(),
                );
            } else {
                r = r
                    .child(
                        text(item.title)
                            .font(sans(13.5, if active { 500.0 } else { 400.0 }, 1.3))
                            .color(if active { p.ink_strong } else { p.ink })
                            .shrink()
                            .truncate(),
                    )
                    .child(
                        text(item.detail)
                            .font(sans(12.5, 400.0, 1.3))
                            .color(p.ink_faint)
                            .grow(1.0)
                            .shrink()
                            .min_w(0.0)
                            .truncate(),
                    );
            }

            if !item.shortcut.is_empty() {
                r = r.child(Keybind::new(item.shortcut).build(kit));
            }

            rows_col = rows_col.child(r);
        }

        let viewport = el()
            .key("palette-viewport")
            .role("listbox")
            .label(title_label)
            .w_full()
            .h(list_h)
            .scroll(ScrollSpec::default())
            .preserve_focus_on_press(true)
            .child(rows_col);
        scroll_bar(kit, "palette-scroll", "palette-viewport", viewport).w_full()
    };

    let dialog = col()
        .key("palette-modal")
        .role("dialog")
        .label(title_label)
        .w_full()
        .max_w(PALETTE_WIDTH)
        .radius(12.0)
        .clip_rounded(12.0)
        .fill(p.surface_4)
        .border(1.0, p.line_popover)
        .box_shadow(theme::popover_shadow())
        .modal(true, Workspace::close_palette)
        .on_key_preview(handle_palette_key)
        .child(input_row)
        .child(list_body);

    Some(
        el().key("palette-modal-layer")
            .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
            .child(
                el().key("palette-modal-scrim")
                    .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                    .fill(kit.c.scrim)
                    .a11y_hidden(),
            )
            .child(
                col()
                    .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                    .items_center()
                    .pt(84.0)
                    .px(24.0)
                    .child(dialog),
            ),
    )
}
