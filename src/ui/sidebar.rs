//! The sidebar: wordmark, search field, "+" menu, collapsible tree of folders,
//! notes, and books, halftone artwork fading at top and bottom, and the folder
//! switcher / settings footer.

use std::f32::consts::PI;

use rune::{
    Align, Color, Cursor, El, FileDialogOptions, ScrollSpec, Side, SurfaceFit, col, el, row,
    spacer, text, text_input,
};

use crate::art;
use crate::covers;
use crate::data::{self, BookFile, Entry, Note, Workspace};
use crate::icons;
use crate::theme::{self, BOTTOM_ART_HEIGHT, SIDEBAR_ART_OPACITY, SIDEBAR_WIDTH, TOP_ART_HEIGHT, display, mono, sans};

const INDENT_STEP: f32 = 20.0;
const CHEVRON_SIZE: f32 = 12.0;
const KIND_SIZE: f32 = 15.0;
const ROW_GAP: f32 = 8.0;

fn indent(depth: usize) -> f32 {
    10.0 + depth as f32 * INDENT_STEP
}

pub fn trigger_open_folder(ws: &mut Workspace, tx: &mut rune::Tx) {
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

fn meta_badge(label: String) -> El {
    let p = theme::palette();
    text(label)
        .font(mono(11.5, 400.0, 1.3))
        .color(p.ink_faint)
}

fn item_label(title: &str, folder: &str, searching: bool, selected: bool) -> El {
    let p = theme::palette();
    let title_weight = if selected { 500.0 } else { 400.0 };
    let title_color = if selected { p.ink_strong } else { p.ink_muted };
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
    let selected = ws.current_note() == Some(id);
    row()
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
        .on_press(move |ws: &mut Workspace| ws.open_note(id))
        .child(el().w(CHEVRON_SIZE))
        .child(icons::glyph(
            &icons::FILE,
            KIND_SIZE,
            if selected { p.ink_subtle } else { p.ink_faint },
        ))
        .child(item_label(&note.title, &note.folder, searching, selected))
}

fn book_item(ws: &Workspace, book: &BookFile, depth: usize, searching: bool) -> El {
    let p = theme::palette();
    let id = book.id;
    let selected = ws.current_book() == Some(id);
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
        .on_press(move |ws: &mut Workspace| ws.open_book(id))
        .child(el().w(CHEVRON_SIZE))
        .child(covers::tree_cover(book))
        .child(item_label(&book.title, &book.folder, searching, selected));

    if book.data.reading() && ws.settings.show_progress {
        row_el = row_el.child(meta_badge(data::percent_text(book.data.progress)));
    }
    row_el
}

fn folder_node(ws: &Workspace, folder: &str, depth: usize) -> El {
    let p = theme::palette();
    let open = ws.expanded.contains(folder);
    let folder_owned = folder.to_string();
    let leaf = data::folder_leaf(folder);

    let mut header = row()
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
                .color(p.ink_muted)
                .grow(1.0)
                .truncate(),
        );

    if ws.settings.show_counts {
        header = header.child(meta_badge(ws.count_inside(folder).to_string()));
    }

    let mut node = col().w_full().gap(2.0).child(header);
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
    let searching = ws.searching();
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
    } else if ws.notes.is_empty() && ws.books.is_empty() && ws.subfolders.is_empty() {
        content = content.child(placeholder("No notes yet."));
    } else {
        content = content.child(folder_contents(ws, "", 0));
    }

    col()
        .key("sidebar-tree")
        .grow(1.0)
        .min_h(0.0)
        .w_full()
        .scroll(ScrollSpec::default())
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
        .on_press(|_: &mut Workspace| {})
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

pub fn sidebar(ws: &Workspace) -> El {
    let p = theme::palette();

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
            |ws, _| ws.close_popovers(),
        ))
        .child(menu_divider())
        .child(menu_item(
            "new-menu-books",
            &icons::BOOK,
            "Add books…",
            Some("EPUB"),
            |ws, _| ws.close_popovers(),
        ))
}
