//! The tab bar: open Home pages, notes, and books. The active tab joins the
//! page below it by covering the bottom hairline of the bar.

use rune::{Anim, Color, Cursor, El, ScrollSpec, col, el, row, text};

use crate::data::{Tab, Workspace};
use crate::icons;
use crate::theme::{self, sans};

fn tab_title(ws: &Workspace, tab: Tab) -> String {
    match tab {
        Tab::Home(_) => "Home".to_string(),
        Tab::Note(id) => ws
            .note(id)
            .map_or_else(|| "Note".to_string(), |n| n.title.clone()),
        Tab::Book(id) => ws
            .book(id)
            .map_or_else(|| "Book".to_string(), |b| b.title.clone()),
    }
}

fn tab_item(ws: &Workspace, tab: Tab) -> El {
    let p = theme::palette();
    let selected = tab == ws.on_screen;
    let title = tab_title(ws, tab);
    let key = format!("tab:{}", tab.key());

    let title_btn = row()
        .grow(1.0)
        .shrink()
        .h(36.0)
        .items_center()
        .pl(14.0)
        .pr(6.0)
        .cursor(Cursor::Pointer)
        .role("tab")
        .label(title.clone())
        .focusable(true)
        .on_press_tx(move |ws: &mut Workspace, tx| {
            tx.instant();
            ws.select_tab(tab);
        })
        .child({
            let label = text(title)
                .font(sans(13.0, if selected { 500.0 } else { 400.0 }, 1.3))
                .color(if selected { p.ink_strong } else { p.ink_muted })
                .truncate();
            if selected {
                label
            } else {
                label.group_color(p.ink_strong)
            }
        });

    let close_icon = icons::glyph(&icons::CLOSE, 12.0, p.ink_muted);
    let close_btn = el()
        .key(format!("close:{}", tab.key()))
        .size(24.0, 24.0)
        .center()
        .radius(6.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label("Close tab")
        .hover_fill(p.surface_6)
        .press_fill(p.surface_6)
        .hover_motion(Anim::INSTANT, Anim::INSTANT)
        .press_motion(Anim::INSTANT, Anim::INSTANT)
        .hover_alone()
        .on_press_tx(move |ws: &mut Workspace, tx| {
            tx.instant();
            ws.close_tab(tab);
        })
        .child(if selected {
            close_icon
        } else {
            close_icon.group_opacity(0.0, 1.0)
        });

    let mut tab_el = row()
        .key(key)
        .w(200.0)
        .min_w(112.0)
        .shrink()
        .h(36.0)
        .items_center()
        .gap(2.0)
        .pr(6.0)
        .corners([8.0, 8.0, 0.0, 0.0])
        .hover_group()
        .hover_motion(Anim::INSTANT, Anim::INSTANT)
        .press_motion(Anim::INSTANT, Anim::INSTANT)
        .group_motion(Anim::INSTANT, Anim::INSTANT)
        .on_middle_press(move |ws: &mut Workspace, tx| {
            tx.instant();
            ws.close_tab(tab);
        })
        .child(title_btn)
        .child(close_btn);

    if selected {
        tab_el = tab_el
            .fill(p.bg_base)
            .border_sides([1.0, 1.0, 0.0, 1.0], p.line);
    } else {
        tab_el = tab_el
            .fill(Color::TRANSPARENT)
            .hover_fill(p.thread_hover);
    }

    tab_el
}

pub fn tab_bar(ws: &Workspace) -> El {
    let p = theme::palette();

    let mut strip = row().items_end().gap(2.0).h_full();
    for &tab in &ws.tabs {
        strip = strip.child(tab_item(ws, tab));
    }

    if !ws.dir.is_empty() {
        let new_tab = row().h(36.0).ml(4.0).items_center().child(
            el().key("new-tab")
                .size(28.0, 28.0)
                .center()
                .radius(6.0)
                .cursor(Cursor::Pointer)
                .role("button")
                .label("New tab")
                .focusable(true)
                .fill(Color::TRANSPARENT)
                .hover_fill(p.surface_6)
                .press_fill(p.surface_6)
                .hover_motion(Anim::INSTANT, Anim::INSTANT)
                .press_motion(Anim::INSTANT, Anim::INSTANT)
                .on_press_tx(|ws: &mut Workspace, tx| {
                    tx.instant();
                    ws.open_home_tab();
                })
                .child(icons::glyph(&icons::PLUS, 14.0, p.ink_muted)),
        );
        strip = strip.child(new_tab);
    }

    let bar_row = row()
        .w_full()
        .h_full()
        .items_end()
        .px(12.0)
        .child(
            row()
                .key("tab-strip")
                .grow(1.0)
                .shrink()
                .min_w(0.0)
                .h_full()
                .scroll_x()
                .child(strip),
        );

    // Bottom hairline sits underneath the tab strip so the active tab covers it cleanly.
    let _ = ScrollSpec::default();
    el().key("tab-bar")
        .w_full()
        .h(44.0)
        .fill(p.bg_panel)
        .child(
            col()
                .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                .justify_end()
                .a11y_hidden()
                .child(el().w_full().h(1.0).fill(p.line)),
        )
        .child(bar_row)
}
