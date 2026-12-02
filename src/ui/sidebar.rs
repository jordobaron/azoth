//! The sidebar: wordmark, search field, "+" menu, collapsible tree of folders,
//! notes, and books, halftone artwork fading at top and bottom, and the folder
//! switcher / settings footer.

use std::f32::consts::PI;

use rune::{
    Align, Color, Cursor, Cx, Drag, El, FileDialogOptions, Key, KeyEvent, Phase, PointerPress,
    ScrollSpec, Side, SurfaceFit, Tx, col, el, row, spacer, text, text_input,
};

use crate::art;
use crate::covers;
use crate::data::{
    self, BookFile, DeleteTarget, DropTarget, Entry, Note, SidebarDrag, SidebarEdit, SidebarItem,
    SidebarMenuTarget, Workspace,
};
use crate::icons;
use crate::theme::{
    self, BOTTOM_ART_HEIGHT, SIDEBAR_ART_OPACITY, SIDEBAR_WIDTH, TOP_ART_HEIGHT, display, mono,
    sans,
};

const INDENT_STEP: f32 = 20.0;
const CHEVRON_SIZE: f32 = 12.0;
const KIND_SIZE: f32 = 15.0;
const ROW_GAP: f32 = 8.0;
const DRAG_SLOP: f32 = 4.0;

fn indent(depth: usize) -> f32 {
    10.0 + depth as f32 * INDENT_STEP
}

fn handle_sidebar_drag(ws: &mut Workspace, item: SidebarItem, d: &mut Drag) {
    match d.phase {
        Phase::Down => {
            ws.sidebar_drag = Some(SidebarDrag {
                item,
                pos: d.window_point(),
                active: false,
                target: None,
            });
        }
        Phase::Move => {
            let pos = d.window_point();
            let dist = d.dx.hypot(d.dy);
            let mut active = ws.sidebar_drag.as_ref().is_some_and(|s| s.active);
            if !active && dist >= DRAG_SLOP {
                active = true;
                ws.close_popovers();
            }
            let target = if active {
                ws.sidebar_drop_target_at(&item, pos)
            } else {
                None
            };
            ws.sidebar_drag = Some(SidebarDrag {
                item,
                pos,
                active,
                target,
            });
        }
        Phase::Up => {
            let drag = ws.sidebar_drag.take();
            if d.cancelled() {
                return;
            }
            if let Some(drag) = drag
                && drag.active
            {
                let target = ws
                    .sidebar_drop_target_at(&drag.item, d.window_point())
                    .or(drag.target);
                if let Some(folder) = target {
                    ws.drop_sidebar_item(&drag.item, &folder);
                }
            }
        }
    }
}

fn is_entry_dragged(ws: &Workspace, entry: Entry) -> bool {
    let Some(drag) = &ws.sidebar_drag else {
        return false;
    };
    if !drag.active {
        return false;
    }
    match &drag.item {
        SidebarItem::Note(id) => ws.taken_with(Entry::Note(*id)).contains(&entry),
        SidebarItem::Book(id) => ws.taken_with(Entry::Book(*id)).contains(&entry),
        SidebarItem::Folder(_) => false,
    }
}

fn is_folder_dragged(ws: &Workspace, folder: &str) -> bool {
    ws.sidebar_drag
        .as_ref()
        .is_some_and(|d| d.active && matches!(&d.item, SidebarItem::Folder(f) if f == folder))
}

fn is_drag_drop_target(ws: &Workspace, folder: &str) -> bool {
    ws.sidebar_drag
        .as_ref()
        .is_some_and(|d| d.active && d.target.as_deref() == Some(folder))
}

pub fn trigger_open_folder(ws: &mut Workspace, tx: &mut Tx) {
    ws.close_popovers();
    let opts = FileDialogOptions {
        title: "Open folder".to_string(),
        directory: (!ws.dir.is_empty()).then(|| ws.dir.clone().into()),
        ..Default::default()
    };
    tx.open_folder(opts, |ws: &mut Workspace, res, _| {
        if let Ok(Some(path)) = res {
            ws.open_folder(&path.to_string_lossy());
        }
    });
}

pub fn trigger_add_books(folder: String, ws: &mut Workspace, tx: &mut Tx) {
    ws.close_popovers();
    let opts = FileDialogOptions {
        title: "Add books".to_string(),
        directory: (!ws.dir.is_empty()).then(|| ws.dir.clone().into()),
        ..Default::default()
    }
    .filter("EPUB books", &["epub"]);
    tx.open_files(opts, move |ws: &mut Workspace, res, tx| {
        if let Ok(Some(paths)) = res
            && !paths.is_empty()
        {
            let ids = ws.add_books(&paths, &folder);
            if ids.len() == 1 {
                ws.open_book(ids[0]);
            }
            if let Some(wait) = ws.next_save_wait() {
                tx.wake_after(wait);
            }
        }
    });
}

fn sidebar_name_field(ws: &Workspace, placeholder: &str, left: f32) -> El {
    let p = theme::palette();
    row()
        .key("sidebar-name-row")
        .w_full()
        .pl(left.max(4.0))
        .pr(4.0)
        .py(2.0)
        .child(
            row()
                .grow(1.0)
                .shrink()
                .min_w(0.0)
                .h(34.0)
                .px(9.0)
                .items_center()
                .radius(8.0)
                .fill(p.bg_field)
                .border(1.0, p.line_strong)
                .child(
                    text_input(&ws.sidebar_draft, sans(13.5, 400.0, 1.35))
                        .key("sidebar-name-input")
                        .label(placeholder.to_string())
                        .single_line()
                        .autofocus()
                        .grow(1.0)
                        .min_w(0.0)
                        .h(30.0)
                        .align_y(Align::Center)
                        .color(p.ink_strong)
                        .placeholder(placeholder, p.ink_faint)
                        .caret(p.gilt, p.gilt.alpha(0.25))
                        .on_edit(|ws: &mut Workspace| &mut ws.sidebar_draft)
                        .on_submit(|ws: &mut Workspace, _| ws.commit_sidebar_edit())
                        .on_focus_change(|ws: &mut Workspace, focused, _| {
                            if !focused {
                                ws.commit_sidebar_edit();
                            }
                        })
                        .on_input_key(|ws: &mut Workspace, ev: &KeyEvent, _| {
                            if matches!(ev.key, Key::Escape) {
                                ws.cancel_sidebar_edit();
                                true
                            } else {
                                false
                            }
                        }),
                ),
        )
}

fn meta_badge(label: String) -> El {
    let p = theme::palette();
    text(label)
        .font(mono(11.5, 400.0, 1.3))
        .color(p.ink_faint)
}

fn item_label(title: &str, folder: &str, searching: bool, selected: bool, faded: bool) -> El {
    let p = theme::palette();
    let title_weight = if selected { 500.0 } else { 400.0 };
    let title_color = if faded {
        p.ink_faint
    } else if selected {
        p.ink_strong
    } else {
        p.ink_muted
    };
    if searching && !folder.is_empty() {
        col()
            .grow(1.0)
            .shrink()
            .min_w(0.0)
            .gap(2.0)
            .child(
                text(title)
                    .font(sans(13.5, title_weight, 1.35))
                    .color(title_color)
                    .truncate(),
            )
            .child(
                text(folder)
                    .font(sans(12.0, 400.0, 1.3))
                    .color(p.ink_faint)
                    .truncate(),
            )
    } else {
        text(title)
            .font(sans(13.5, title_weight, 1.35))
            .color(title_color)
            .grow(1.0)
            .truncate()
    }
}

fn note_item(ws: &Workspace, note: &Note, depth: usize, searching: bool) -> El {
    let p = theme::palette();
    let id = note.id;
    let entry = Entry::Note(id);
    if ws.sidebar_edit == Some(SidebarEdit::RenameNote(id)) {
        return sidebar_name_field(ws, "Title", indent(depth) + CHEVRON_SIZE + ROW_GAP);
    }
    let selected = ws.current_note() == Some(id) || ws.selected_entries().contains(&entry);
    let faded = is_entry_dragged(ws, entry);
    let mut item = row()
        .key(format!("sidebar-note:{}", id.0))
        .w_full()
        .items_center()
        .gap(ROW_GAP)
        .pt(7.0)
        .pr(10.0)
        .pb(7.0)
        .pl(indent(depth))
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(note.title.clone())
        .fill(if selected {
            p.thread_selected
        } else {
            Color::TRANSPARENT
        })
        .hover_fill(if selected {
            p.thread_selected_hover
        } else {
            p.thread_hover
        })
        .press_fill(p.thread_selected)
        .on_press_tx(move |ws: &mut Workspace, tx: &mut Tx| {
            let shift = tx.mods().shift;
            ws.click_sidebar_entry(entry, shift);
        })
        .on_secondary_press(move |ws: &mut Workspace, press: PointerPress, _| {
            ws.close_popovers();
            ws.sidebar_menu = Some((SidebarMenuTarget::Note(id), [press.x, press.y]));
        })
        .child(el().w(CHEVRON_SIZE))
        .child(icons::glyph(
            &icons::FILE,
            KIND_SIZE,
            if selected && !faded {
                p.ink_subtle
            } else {
                p.ink_faint
            },
        ))
        .child(item_label(&note.title, &note.folder, searching, selected, faded));
    if !searching {
        item = item.on_drag(move |ws: &mut Workspace, d: &mut Drag, _| {
            handle_sidebar_drag(ws, SidebarItem::Note(id), d);
        });
    }
    item
}

fn book_item(ws: &Workspace, book: &BookFile, depth: usize, searching: bool) -> El {
    let p = theme::palette();
    let id = book.id;
    let entry = Entry::Book(id);
    if ws.sidebar_edit == Some(SidebarEdit::RenameBook(id)) {
        return sidebar_name_field(ws, "Title", indent(depth) + CHEVRON_SIZE + ROW_GAP);
    }
    let selected = ws.current_book() == Some(id) || ws.selected_entries().contains(&entry);
    let faded = is_entry_dragged(ws, entry);
    let mut row_el = row()
        .key(format!("sidebar-book:{}", id.0))
        .w_full()
        .items_center()
        .gap(ROW_GAP)
        .pt(7.0)
        .pr(10.0)
        .pb(7.0)
        .pl(indent(depth))
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(book.title.clone())
        .fill(if selected {
            p.thread_selected
        } else {
            Color::TRANSPARENT
        })
        .hover_fill(if selected {
            p.thread_selected_hover
        } else {
            p.thread_hover
        })
        .press_fill(p.thread_selected)
        .on_press_tx(move |ws: &mut Workspace, tx: &mut Tx| {
            let shift = tx.mods().shift;
            if !shift {
                tx.instant();
            }
            ws.click_sidebar_entry(entry, shift);
            if !shift {
                tx.wake_after(std::time::Duration::from_millis(16));
            }
        })
        .on_secondary_press(move |ws: &mut Workspace, press: PointerPress, _| {
            ws.close_popovers();
            ws.sidebar_menu = Some((SidebarMenuTarget::Book(id), [press.x, press.y]));
        })
        .child(el().w(CHEVRON_SIZE))
        .child(covers::tree_cover(book))
        .child(item_label(&book.title, &book.folder, searching, selected, faded));

    if book.data.reading() && ws.settings.show_progress {
        row_el = row_el.child(meta_badge(data::percent_text(book.data.progress)));
    }
    if !searching {
        row_el = row_el.on_drag(move |ws: &mut Workspace, d: &mut Drag, _| {
            handle_sidebar_drag(ws, SidebarItem::Book(id), d);
        });
    }
    row_el
}

fn folder_node(ws: &Workspace, folder: &str, depth: usize) -> El {
    let p = theme::palette();
    let open = ws.expanded.contains(folder);
    let folder_owned = folder.to_string();
    let drag_folder = folder.to_string();
    let menu_folder = folder.to_string();
    let drop_folder = folder.to_string();
    let hover_folder = folder.to_string();
    let leaf = data::folder_leaf(folder);
    let drop_hot = ws.drop_hover.as_ref() == Some(&DropTarget::Folder(folder.to_string()))
        || is_drag_drop_target(ws, folder);
    let faded = is_folder_dragged(ws, folder);

    let header = if ws.sidebar_edit.as_ref() == Some(&SidebarEdit::RenameFolder(folder.to_string()))
    {
        sidebar_name_field(ws, "Folder name", indent(depth))
    } else {
        let mut h = row()
            .key(format!("sidebar-folder:{folder}"))
            .w_full()
            .items_center()
            .gap(ROW_GAP)
            .pt(7.0)
            .pr(10.0)
            .pb(7.0)
            .pl(indent(depth))
            .radius(8.0)
            .cursor(Cursor::Pointer)
            .role("button")
            .label(leaf.to_string())
            .fill(Color::TRANSPARENT)
            .hover_fill(p.thread_hover)
            .press_fill(p.thread_selected)
            .on_press(move |ws: &mut Workspace| ws.toggle_folder(&folder_owned))
            .on_drag(move |ws: &mut Workspace, d: &mut Drag, _| {
                handle_sidebar_drag(ws, SidebarItem::Folder(drag_folder.clone()), d);
            })
            .on_secondary_press(move |ws: &mut Workspace, press: PointerPress, _| {
                ws.close_popovers();
                ws.sidebar_menu = Some((
                    SidebarMenuTarget::Folder(menu_folder.clone()),
                    [press.x, press.y],
                ));
            })
            .child(icons::glyph(
                if open {
                    &icons::CHEVRON_DOWN
                } else {
                    &icons::CHEVRON_RIGHT
                },
                CHEVRON_SIZE,
                p.ink_faint,
            ))
            .child(icons::glyph(&icons::FOLDER, KIND_SIZE, p.ink_muted))
            .child(
                text(leaf)
                    .font(sans(13.5, 400.0, 1.35))
                    .color(if faded { p.ink_faint } else { p.ink_muted })
                    .grow(1.0)
                    .truncate(),
            );

        if ws.settings.show_counts {
            h = h.child(meta_badge(ws.count_inside(folder).to_string()));
        }
        h
    };

    let mut node = col()
        .key(format!("sidebar-folder-node:{folder}"))
        .w_full()
        .gap(2.0)
        .radius(8.0)
        .fill(if drop_hot {
            p.gilt.alpha(0.10)
        } else {
            Color::TRANSPARENT
        })
        .on_drop_hover(move |ws: &mut Workspace, over, _| {
            let target = DropTarget::Folder(hover_folder.clone());
            if over {
                ws.drop_hover = Some(target);
            } else if ws.drop_hover.as_ref() == Some(&target) {
                ws.drop_hover = None;
            }
        })
        .on_drop_files(move |ws: &mut Workspace, files, tx| {
            ws.drop_files(files, Some(&drop_folder));
            if let Some(wait) = ws.next_save_wait() {
                tx.wake_after(wait);
            }
        })
        .child(header);
    if open {
        node = node.child(folder_contents(ws, folder, depth + 1));
    }
    node
}

fn entry_item(ws: &Workspace, entry: Entry, depth: usize, searching: bool) -> El {
    match entry {
        Entry::Note(id) => ws
            .note(id)
            .map_or_else(el, |n| note_item(ws, n, depth, searching)),
        Entry::Book(id) => ws
            .book(id)
            .map_or_else(el, |b| book_item(ws, b, depth, searching)),
    }
}

fn folder_contents(ws: &Workspace, folder: &str, depth: usize) -> El {
    let mut list = col().w_full().gap(2.0);
    if let Some(SidebarEdit::NewFolder { parent }) = &ws.sidebar_edit
        && parent == folder
    {
        list = list.child(sidebar_name_field(ws, "Folder name", indent(depth)));
    }
    for inner in ws.folders_in(folder) {
        list = list.child(folder_node(ws, inner, depth));
    }
    for entry in ws.entries_in(folder) {
        list = list.child(entry_item(ws, entry, depth, false));
    }
    list
}

fn placeholder(msg: &str) -> El {
    let p = theme::palette();
    el().padding(10.0)
        .child(text(msg).font(sans(13.0, 400.0, 1.35)).color(p.ink_faint))
}

fn search_field(ws: &Workspace) -> El {
    let p = theme::palette();
    row()
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .h(30.0)
        .px(10.0)
        .gap(7.0)
        .items_center()
        .fill(p.bg_field)
        .border(1.0, p.line_faint)
        .radius(8.0)
        .child(icons::glyph_stroke(&icons::SEARCH, 14.0, p.ink_faint, 1.7))
        .child(
            text_input(&ws.search, sans(12.5, 400.0, 1.3))
                .key("sidebar-search")
                .label("Search notes and books")
                .single_line()
                .grow(1.0)
                .min_w(0.0)
                .h(28.0)
                .align_y(Align::Center)
                .color(p.ink)
                .placeholder("Search", p.ink_faint)
                .caret(p.gilt, p.gilt.alpha(0.25))
                .on_edit(|ws: &mut Workspace| &mut ws.search),
        )
}

fn new_button(ws: &Workspace) -> El {
    let p = theme::palette();
    let open = ws.new_menu_open;
    el().key("sidebar-new-btn")
        .size(30.0, 30.0)
        .center()
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label("New")
        .focusable(true)
        .fill(if open { p.surface_6 } else { p.bg_field })
        .hover_fill(p.surface_6)
        .press_fill(p.bg_field)
        .border(1.0, if open { p.line_strong } else { p.line_faint })
        .on_press(|ws: &mut Workspace| {
            let next = !ws.new_menu_open;
            ws.close_popovers();
            ws.new_menu_open = next;
        })
        .child(icons::glyph_stroke(
            &icons::PLUS,
            15.0,
            if open { p.ink_strong } else { p.ink_muted },
            2.0,
        ))
}

fn notes_tree(ws: &Workspace) -> El {
    let p = theme::palette();
    let searching = ws.searching();
    let creating_root = matches!(
        &ws.sidebar_edit,
        Some(SidebarEdit::NewFolder { parent }) if parent.is_empty()
    );
    let drop_hot = ws.drop_hover.as_ref() == Some(&DropTarget::Folder(String::new()))
        || is_drag_drop_target(ws, "");
    let mut content = col().w_full().pt(6.0).px(10.0).pb(12.0).gap(2.0);
    if searching {
        let found = ws.search_entries();
        if found.is_empty() {
            content = content.child(placeholder("Nothing matches."));
        } else {
            for entry in found {
                content = content.child(entry_item(ws, entry, 0, true));
            }
        }
    } else if ws.notes.is_empty()
        && ws.books.is_empty()
        && ws.subfolders.is_empty()
        && !creating_root
    {
        content = content.child(placeholder("No notes yet."));
    } else {
        content = content.child(folder_contents(ws, "", 0));
    }

    col()
        .key("sidebar-tree")
        .grow(1.0)
        .min_h(0.0)
        .w_full()
        .fill(if drop_hot {
            p.gilt.alpha(0.10)
        } else {
            Color::TRANSPARENT
        })
        .scroll(ScrollSpec::default())
        .on_secondary_press(|ws: &mut Workspace, press: PointerPress, _| {
            ws.close_popovers();
            ws.sidebar_menu = Some((SidebarMenuTarget::Empty, [press.x, press.y]));
        })
        .on_drop_hover(|ws: &mut Workspace, over, _| {
            let target = DropTarget::Folder(String::new());
            if over {
                ws.drop_hover = Some(target);
            } else if ws.drop_hover.as_ref() == Some(&target) {
                ws.drop_hover = None;
            }
        })
        .on_drop_files(|ws: &mut Workspace, files, tx| {
            ws.drop_files(files, Some(""));
            if let Some(wait) = ws.next_save_wait() {
                tx.wake_after(wait);
            }
        })
        .child(content)
}

fn footer(ws: &Workspace) -> El {
    let p = theme::palette();
    let recents_open = ws.recents_open;
    let folder_label = if ws.dir.is_empty() {
        "No folder".to_string()
    } else {
        data::short_path(&ws.dir)
    };
    let folder_ink = if recents_open { p.ink_strong } else { p.ink_muted };

    let folder_btn = row()
        .key("sidebar-folder-btn")
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .h(40.0)
        .px(10.0)
        .gap(10.0)
        .items_center()
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(folder_label.clone())
        .focusable(true)
        .hover_group()
        .fill(if recents_open {
            p.thread_selected
        } else {
            Color::TRANSPARENT
        })
        .hover_fill(if recents_open {
            p.thread_selected
        } else {
            p.thread_hover
        })
        .press_fill(p.thread_selected)
        .on_press(|ws: &mut Workspace| {
            let next = !ws.recents_open;
            ws.close_popovers();
            ws.recents_open = next;
        })
        .child(icons::glyph(&icons::FOLDER, 17.0, folder_ink).group_color(p.ink_strong))
        .child(
            text(folder_label)
                .font(sans(13.0, 400.0, 1.35))
                .color(folder_ink)
                .group_color(p.ink_strong)
                .text_shadows(theme::art_text_shadows())
                .grow(1.0)
                .truncate(),
        )
        .child(
            icons::glyph(
                if recents_open {
                    &icons::CHEVRON_UP
                } else {
                    &icons::CHEVRON_DOWN
                },
                14.0,
                folder_ink,
            )
            .group_color(p.ink_strong),
        );

    let settings_btn = el()
        .key("sidebar-settings-btn")
        .size(36.0, 36.0)
        .center()
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label("Settings")
        .focusable(true)
        .hover_group()
        .fill(Color::TRANSPARENT)
        .hover_fill(p.thread_hover)
        .press_fill(p.thread_selected)
        .on_press(|ws: &mut Workspace| ws.open_settings())
        .child(icons::glyph(&icons::SETTINGS, 18.0, p.ink_muted).group_color(p.ink_strong));

    row()
        .w_full()
        .items_center()
        .gap(8.0)
        .py(12.0)
        .px(14.0)
        .border_sides([1.0, 0.0, 0.0, 0.0], p.line_faint)
        .child(folder_btn)
        .child(settings_btn)
}

fn background_art() -> El {
    let p = theme::palette();
    let clear = p.bg_sunken.alpha(0.0);

    let top = el()
        .w_full()
        .h(TOP_ART_HEIGHT)
        .child(
            el().w_full()
                .h_full()
                .pixels_fit(art::top_sidebar_art(), SurfaceFit::Fill)
                .surface_anchor(Align::Center, Align::Start)
                .opacity(SIDEBAR_ART_OPACITY),
        )
        .child(
            el().pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                .linear_gradient(PI, [(0.0, clear), (0.25, clear), (1.0, p.bg_sunken)]),
        );

    let bottom = el()
        .w_full()
        .h(BOTTOM_ART_HEIGHT)
        .child(
            el().w_full()
                .h_full()
                .pixels_fit(art::bottom_sidebar_art(), SurfaceFit::Fill)
                .surface_anchor(Align::Center, Align::End)
                .opacity(SIDEBAR_ART_OPACITY),
        )
        .child(
            el().pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                .linear_gradient(0.0, [(0.0, clear), (0.3, clear), (1.0, p.bg_sunken)]),
        );

    col()
        .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
        .a11y_hidden()
        .child(top)
        .child(spacer())
        .child(bottom)
}

fn collect_folder_drop_rects(
    ws: &Workspace,
    cx: &Cx<Workspace>,
    parent: &str,
    out: &mut Vec<(String, [f32; 4])>,
) {
    for inner in ws.folders_in(parent) {
        if let Some(rect) = cx.window_layout(&format!("sidebar-folder-node:{inner}")) {
            out.push((inner.to_string(), rect));
        }
        if ws.expanded.contains(inner) {
            collect_folder_drop_rects(ws, cx, inner, out);
        }
    }
}

pub fn sidebar(ws: &Workspace, cx: &Cx<Workspace>) -> El {
    let p = theme::palette();

    {
        let mut rects = ws.sidebar_drop_rects.borrow_mut();
        rects.clear();
        if !ws.dir.is_empty() && !ws.searching() {
            if let Some(tree_rect) = cx.window_layout("sidebar-tree") {
                rects.push((String::new(), tree_rect));
            }
            collect_folder_drop_rects(ws, cx, "", &mut rects);
        }
    }

    let mut foreground = col()
        .w_full()
        .h_full()
        .min_h(0.0)
        .child(
            el().pt(18.0)
                .pr(14.0)
                .pb(14.0)
                .pl(16.0)
                .child(text("Azoth").font(display(32.0)).color(p.ink_strong)),
        );

    if ws.dir.is_empty() {
        foreground = foreground.child(
            col()
                .grow(1.0)
                .pt(6.0)
                .px(10.0)
                .pb(12.0)
                .child(placeholder("No folder open.")),
        );
    } else {
        foreground = foreground
            .child(
                row()
                    .w_full()
                    .items_center()
                    .gap(6.0)
                    .px(14.0)
                    .pb(10.0)
                    .child(search_field(ws))
                    .child(new_button(ws)),
            )
            .child(notes_tree(ws));
    }

    foreground = foreground.child(footer(ws));

    el().key("sidebar")
        .w(SIDEBAR_WIDTH - 1.0)
        .h_full()
        .fill(p.bg_sunken)
        .child(background_art())
        .child(foreground)
}

fn menu_divider() -> El {
    let p = theme::palette();
    el().w_full()
        .py(6.0)
        .px(4.0)
        .child(el().w_full().h(1.0).fill(p.line_popover))
}

fn menu_item(
    key: &str,
    ic: &'static rune::Icon,
    label: &str,
    detail: Option<&str>,
    on_press: impl Fn(&mut Workspace, &mut rune::Tx) + 'static,
) -> El {
    let p = theme::palette();
    let mut text_col = col().grow(1.0).gap(2.0).child(
        text(label)
            .font(sans(13.0, 500.0, 1.3))
            .color(p.ink),
    );
    if let Some(d) = detail {
        text_col = text_col.child(
            text(d)
                .font(sans(12.0, 400.0, 1.4))
                .color(p.ink_subtle),
        );
    }

    row()
        .key(key)
        .w_full()
        .items_center()
        .gap(10.0)
        .py(8.0)
        .px(10.0)
        .radius(6.0)
        .cursor(Cursor::Pointer)
        .role("menuitem")
        .label(label.to_string())
        .fill(Color::TRANSPARENT)
        .hover_fill(p.surface_active)
        .press_fill(p.surface_active)
        .on_press_tx(on_press)
        .child(icons::glyph(ic, 15.0, p.ink_muted))
        .child(text_col)
}

pub fn recent_folders_popover(ws: &Workspace) -> El {
    let p = theme::palette();
    let mut content = col()
        .key("recent-folders-popover")
        .w(SIDEBAR_WIDTH - 21.0)
        .padding(6.0)
        .fill(p.surface_4)
        .border(1.0, p.line_popover)
        .radius(12.0)
        .box_shadow(theme::popover_shadow())
        .on_background_press(|_: &mut Workspace| {})
        .anchored("sidebar-folder-btn", Side::Top, Align::Center, 6.0)
        .on_escape(|ws: &mut Workspace, _| ws.close_popovers());

    if !ws.folders.is_empty() {
        content = content.child(
            el().py(6.0)
                .px(10.0)
                .child(text("Recent folders").font(sans(13.0, 400.0, 1.3)).color(p.ink_faint)),
        );
        let mut rows = col().w_full().gap(2.0);
        for path in &ws.folders {
            let is_open = path == &ws.dir;
            let open_path = path.clone();
            let forget_path = path.clone();

            let mut pick_btn = row()
                .grow(1.0)
                .shrink()
                .min_w(0.0)
                .items_center()
                .gap(10.0)
                .pt(8.0)
                .pr(6.0)
                .pb(8.0)
                .pl(10.0)
                .cursor(Cursor::Pointer)
                .role("button")
                .label(data::folder_name(path))
                .on_press(move |ws: &mut Workspace| {
                    ws.recents_open = false;
                    if !is_open {
                        ws.open_folder(&open_path);
                    }
                })
                .child(icons::glyph(&icons::FOLDER, 16.0, p.ink_muted))
                .child(
                    col()
                        .grow(1.0)
                        .shrink()
                        .min_w(0.0)
                        .gap(1.0)
                        .child(
                            text(data::folder_name(path))
                                .font(sans(13.5, 500.0, 1.3))
                                .color(p.ink_strong)
                                .truncate(),
                        )
                        .child(
                            text(data::short_path(path))
                                .font(mono(12.0, 400.0, 1.4))
                                .color(p.ink_subtle)
                                .truncate(),
                        ),
                );
            if is_open {
                pick_btn = pick_btn.child(icons::glyph(&icons::CHECK, 16.0, p.gilt));
            }

            let mut item = row()
                .key(format!("recent-folder:{path}"))
                .w_full()
                .items_center()
                .gap(2.0)
                .pr(4.0)
                .radius(8.0)
                .hover_group()
                .fill(if is_open {
                    p.surface_option
                } else {
                    Color::TRANSPARENT
                })
                .hover_fill(if is_open {
                    p.surface_option
                } else {
                    p.surface_active
                })
                .child(pick_btn);

            if !is_open {
                item = item.child(
                    el().size(30.0, 30.0)
                        .center()
                        .radius(6.0)
                        .cursor(Cursor::Pointer)
                        .role("button")
                        .label("Remove recent folder")
                        .on_press(move |ws: &mut Workspace| ws.forget_folder(&forget_path))
                        .child(
                            icons::glyph(&icons::CLOSE, 12.0, p.ink_muted)
                                .group_color(p.ink_strong),
                        ),
                );
            }
            rows = rows.child(item);
        }
        content = content.child(rows).child(menu_divider());
    }

    content.child(
        row()
            .key("open-folder-menu-item")
            .w_full()
            .items_center()
            .gap(10.0)
            .py(9.0)
            .px(10.0)
            .radius(8.0)
            .cursor(Cursor::Pointer)
            .role("button")
            .label("Open folder…")
            .fill(Color::TRANSPARENT)
            .hover_fill(p.surface_active)
            .press_fill(p.surface_active)
            .on_press_tx(trigger_open_folder)
            .child(icons::glyph(&icons::PLUS, 16.0, p.ink))
            .child(text("Open folder…").font(sans(13.0, 500.0, 1.3)).color(p.ink)),
    )
}

pub fn new_menu_popover() -> El {
    let p = theme::palette();
    col()
        .key("new-menu-popover")
        .w(232.0)
        .padding(6.0)
        .fill(p.surface_4)
        .border(1.0, p.line_popover)
        .radius(12.0)
        .box_shadow(theme::popover_shadow())
        .on_background_press(|_: &mut Workspace| {})
        .anchored("sidebar-new-btn", Side::Bottom, Align::End, 6.0)
        .on_escape(|ws: &mut Workspace, _| ws.close_popovers())
        .child(menu_item(
            "new-menu-note",
            &icons::FILE_PLUS,
            "New note",
            None,
            |ws, tx| {
                ws.close_popovers();
                let folder = ws
                    .current_note()
                    .and_then(|id| ws.note(id))
                    .map(|n| n.folder.clone())
                    .unwrap_or_default();
                ws.new_note("Untitled", &folder);
                crate::ui::editor::apply_pending_focus(ws, tx);
            },
        ))
        .child(menu_item(
            "new-menu-folder",
            &icons::FOLDER_PLUS,
            "New folder",
            None,
            |ws, tx| {
                ws.start_new_folder("");
                tx.focus("sidebar-name-input", false);
            },
        ))
        .child(menu_divider())
        .child(menu_item(
            "new-menu-books",
            &icons::BOOK,
            "Add books…",
            Some("EPUB"),
            |ws, tx| trigger_add_books(String::new(), ws, tx),
        ))
}

fn danger_menu_item(
    key: &str,
    ic: &'static rune::Icon,
    label: &str,
    on_press: impl Fn(&mut Workspace, &mut Tx) + 'static,
) -> El {
    let p = theme::palette();
    row()
        .key(key)
        .w_full()
        .items_center()
        .gap(10.0)
        .py(8.0)
        .px(10.0)
        .radius(6.0)
        .cursor(Cursor::Pointer)
        .role("menuitem")
        .label(label.to_string())
        .fill(Color::TRANSPARENT)
        .hover_fill(p.surface_active)
        .press_fill(p.surface_active)
        .on_press_tx(on_press)
        .child(icons::glyph(ic, 15.0, p.madder))
        .child(text(label).font(sans(13.0, 500.0, 1.3)).color(p.madder))
}

/// Root-level context menu opened by right-clicking a folder, note, book, or empty sidebar area.
pub fn context_menu_popover(ws: &Workspace, cx: &Cx<Workspace>) -> Option<El> {
    let (target, [raw_x, raw_y]) = ws.sidebar_menu.as_ref()?;
    let target = target.clone();
    let p = theme::palette();

    let folder = match &target {
        SidebarMenuTarget::Empty => String::new(),
        SidebarMenuTarget::Folder(f) => f.clone(),
        SidebarMenuTarget::Note(id) => ws.note(*id)?.folder.clone(),
        SidebarMenuTarget::Book(id) => ws.book(*id)?.folder.clone(),
    };

    let (win_w, win_h) = cx.window_size();
    let menu_w = 188.0_f32;
    let menu_h = if matches!(target, SidebarMenuTarget::Empty) {
        132.0
    } else {
        220.0
    };
    let x = raw_x.min((win_w - menu_w - 8.0).max(8.0)).max(8.0);
    let y = raw_y.min((win_h - menu_h - 8.0).max(8.0)).max(8.0);

    let note_folder = folder.clone();
    let new_folder_parent = folder.clone();
    let books_folder = folder;

    let mut menu = col()
        .key("sidebar-context-menu")
        .pin(Some(x), Some(y), None, None)
        .w(menu_w)
        .padding(6.0)
        .fill(p.surface_4)
        .border(1.0, p.line_popover)
        .radius(12.0)
        .box_shadow(theme::popover_shadow())
        .on_background_press(|_: &mut Workspace| {})
        .child(menu_item(
            "ctx-new-note",
            &icons::FILE_PLUS,
            "New note",
            None,
            move |ws, tx| {
                ws.close_popovers();
                ws.new_note("Untitled", &note_folder);
                crate::ui::editor::apply_pending_focus(ws, tx);
            },
        ))
        .child(menu_item(
            "ctx-new-folder",
            &icons::FOLDER_PLUS,
            "New folder",
            None,
            move |ws, tx| {
                ws.start_new_folder(&new_folder_parent);
                tx.focus("sidebar-name-input", false);
            },
        ))
        .child(menu_item(
            "ctx-add-books",
            &icons::BOOK,
            "Add books…",
            None,
            move |ws, tx| trigger_add_books(books_folder.clone(), ws, tx),
        ));

    match target {
        SidebarMenuTarget::Empty => {}
        SidebarMenuTarget::Folder(f) => {
            let ren = f.clone();
            let del = f;
            menu = menu
                .child(menu_divider())
                .child(menu_item(
                    "ctx-rename",
                    &icons::PENCIL,
                    "Rename",
                    None,
                    move |ws, tx| {
                        ws.start_rename_folder(&ren);
                        tx.focus("sidebar-name-input", false);
                    },
                ))
                .child(danger_menu_item(
                    "ctx-delete",
                    &icons::TRASH,
                    "Delete",
                    move |ws, _| {
                        ws.close_popovers();
                        ws.delete_confirm = Some(DeleteTarget::Folder(del.clone()));
                    },
                ));
        }
        SidebarMenuTarget::Note(id) => {
            let taken = ws.taken_with(Entry::Note(id));
            if taken.len() > 1 {
                let label = format!("Delete {}", data::count_entries_label(&taken));
                menu = menu
                    .child(menu_divider())
                    .child(danger_menu_item(
                        "ctx-delete",
                        &icons::TRASH,
                        &label,
                        move |ws, _| {
                            ws.close_popovers();
                            ws.delete_confirm = Some(DeleteTarget::Items(taken.clone()));
                        },
                    ));
            } else {
                menu = menu
                    .child(menu_divider())
                    .child(menu_item(
                        "ctx-rename",
                        &icons::PENCIL,
                        "Rename",
                        None,
                        move |ws, tx| {
                            ws.start_rename_note(id);
                            tx.focus("sidebar-name-input", false);
                        },
                    ))
                    .child(danger_menu_item(
                        "ctx-delete",
                        &icons::TRASH,
                        "Delete",
                        move |ws, _| {
                            ws.close_popovers();
                            ws.delete_confirm = Some(DeleteTarget::Note(id));
                        },
                    ));
            }
        }
        SidebarMenuTarget::Book(id) => {
            let taken = ws.taken_with(Entry::Book(id));
            if taken.len() > 1 {
                let label = format!("Delete {}", data::count_entries_label(&taken));
                menu = menu
                    .child(menu_divider())
                    .child(danger_menu_item(
                        "ctx-delete",
                        &icons::TRASH,
                        &label,
                        move |ws, _| {
                            ws.close_popovers();
                            ws.delete_confirm = Some(DeleteTarget::Items(taken.clone()));
                        },
                    ));
            } else {
                menu = menu
                    .child(menu_divider())
                    .child(menu_item(
                        "ctx-rename",
                        &icons::PENCIL,
                        "Rename",
                        None,
                        move |ws, tx| {
                            ws.start_rename_book(id);
                            tx.focus("sidebar-name-input", false);
                        },
                    ))
                    .child(danger_menu_item(
                        "ctx-delete",
                        &icons::TRASH,
                        "Delete",
                        move |ws, _| {
                            ws.close_popovers();
                            ws.delete_confirm = Some(DeleteTarget::Book(id));
                        },
                    ));
            }
        }
    }

    Some(
        el().key("sidebar-context-layer")
            .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
            .child(
                el().key("sidebar-context-scrim")
                    .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                    .fill(Color::TRANSPARENT)
                    .on_background_press(|ws: &mut Workspace| ws.sidebar_menu = None),
            )
            .child(menu),
    )
}

/// Root-level modal asking for confirmation before deleting a note, book, or folder.
pub fn delete_confirm_modal(ws: &Workspace) -> Option<El> {
    let target = ws.delete_confirm.as_ref()?;
    let p = theme::palette();
    let (title, body) = match target {
        DeleteTarget::Note(id) => {
            let note = ws.note(*id)?;
            (
                "Delete note?".to_string(),
                format!("“{}” will be permanently deleted from disk.", note.title),
            )
        }
        DeleteTarget::Book(id) => {
            let book = ws.book(*id)?;
            (
                "Delete book?".to_string(),
                format!(
                    "“{}” and its reading place and highlights will be deleted from disk.",
                    book.shown_title()
                ),
            )
        }
        DeleteTarget::Folder(folder) => {
            let notes = ws.notes_inside(folder);
            let books = ws.books_inside(folder);
            let mut inside = Vec::new();
            if notes > 0 {
                inside.push(if notes == 1 {
                    "1 note".to_string()
                } else {
                    format!("{notes} notes")
                });
            }
            if books > 0 {
                inside.push(if books == 1 {
                    "1 book".to_string()
                } else {
                    format!("{books} books")
                });
            }
            let detail = if inside.is_empty() {
                format!("“{}” will be permanently deleted.", data::folder_leaf(folder))
            } else {
                format!(
                    "“{}” and its {} will be permanently deleted from disk.",
                    data::folder_leaf(folder),
                    inside.join(" and ")
                )
            };
            ("Delete folder?".to_string(), detail)
        }
        DeleteTarget::Items(items) => {
            let live: Vec<Entry> = items.iter().copied().filter(|&e| ws.has_entry(e)).collect();
            if live.is_empty() {
                return None;
            }
            let label = data::count_entries_label(&live);
            let has_books = live.iter().any(|e| matches!(e, Entry::Book(_)));
            let extra = if has_books {
                " along with their reading places and highlights"
            } else {
                ""
            };
            (
                format!("Delete {label}?"),
                format!("{label} will be permanently deleted from disk{extra}."),
            )
        }
    };

    let cancel_btn = row()
        .key("delete-cancel-btn")
        .h(34.0)
        .px(14.0)
        .items_center()
        .radius(7.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label("Cancel")
        .focusable(true)
        .fill(p.surface_5)
        .hover_fill(p.surface_6)
        .border(1.0, p.line_control)
        .on_press(|ws: &mut Workspace| ws.delete_confirm = None)
        .child(text("Cancel").font(sans(12.5, 500.0, 1.3)).color(p.ink));

    let delete_btn = row()
        .key("delete-confirm-btn")
        .h(34.0)
        .px(14.0)
        .items_center()
        .radius(7.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label("Delete")
        .focusable(true)
        .autofocus()
        .fill(p.madder)
        .hover_fill(p.madder.alpha(0.88))
        .border(1.0, p.madder)
        .on_press(|ws: &mut Workspace| ws.confirm_delete())
        .child(text("Delete").font(sans(12.5, 500.0, 1.3)).color(p.on_accent));

    Some(
        el().key("delete-modal-layer")
            .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
            .center()
            .child(
                el().key("delete-modal-scrim")
                    .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                    .fill(Color::BLACK.alpha(0.55))
                    .on_background_press(|ws: &mut Workspace| ws.delete_confirm = None),
            )
            .child(
                col()
                    .key("delete-modal")
                    .w(400.0)
                    .padding(22.0)
                    .gap(16.0)
                    .radius(14.0)
                    .fill(p.surface_4)
                    .border(1.0, p.line_popover)
                    .box_shadow(theme::popover_shadow())
                    .on_background_press(|_: &mut Workspace| {})
                    .child(
                        text(title)
                            .font(sans(18.0, 600.0, 1.2))
                            .color(p.ink_strong),
                    )
                    .child(
                        text(body)
                            .font(sans(13.5, 400.0, 1.5))
                            .color(p.ink_muted)
                            .wrap(),
                    )
                    .child(
                        row()
                            .w_full()
                            .justify_end()
                            .gap(8.0)
                            .child(cancel_btn)
                            .child(delete_btn),
                    ),
            ),
    )
}

/// Floating drag ghost chip following the pointer during an internal sidebar drag.
pub fn drag_ghost_overlay(ws: &Workspace) -> Option<El> {
    let drag = ws.sidebar_drag.as_ref()?;
    if !drag.active {
        return None;
    }
    let title = ws.sidebar_drag_title(&drag.item);
    if title.is_empty() {
        return None;
    }
    let p = theme::palette();
    let icon = match &drag.item {
        SidebarItem::Folder(_) => &icons::FOLDER,
        SidebarItem::Book(_) => &icons::BOOK,
        SidebarItem::Note(_) => &icons::FILE,
    };
    let x = (drag.pos[0] + 14.0).max(4.0);
    let y = (drag.pos[1] + 10.0).max(4.0);
    Some(
        row()
            .key("sidebar-drag-ghost")
            .pin(Some(x), Some(y), None, None)
            .py(7.0)
            .px(12.0)
            .gap(8.0)
            .items_center()
            .radius(8.0)
            .fill(p.surface_4)
            .border(1.0, p.line_popover)
            .box_shadow(theme::popover_shadow())
            .a11y_hidden()
            .child(icons::glyph(icon, 14.0, p.ink_muted))
            .child(
                text(title)
                    .font(sans(13.0, 400.0, 1.3))
                    .color(p.ink_strong)
                    .max_w(220.0)
                    .truncate(),
            ),
    )
}
