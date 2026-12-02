//! EPUB reader view: paginated 1- or 2-page spread, inline highlight rendering,
//! cross-block text selection toolbar, reading footer, right tool rail, and
//! collapsible Contents, Notes, and Display side panels.

use rune::{
    Color, Cursor, Cx, El, Icon, Link, PointerPress, ScrollSpec, SelectionChange, Span, SurfaceFit,
    TextHighlight, Tx, WheelEvent, col, el, row, spacer, text,
};

use crate::book::epub::{BlockKind, FlowBlock};
use crate::book::reader::{
    BookPage, BookSelection, PAGE_BOTTOM, PAGE_TOP, PageSlice, Position, ReaderLayoutSettings,
    SPREAD_GAP,
};
use crate::data::{
    self, BookId, BookSize, BookSpacing, BookWidth, Highlight, ReaderPanel, Workspace, links,
};
use crate::icons;
use crate::theme::{self, SIDEBAR_WIDTH, mono, sans};

const PANEL_WIDTH: f32 = 380.0;
const RAIL_WIDTH: f32 = 72.0;
const TAB_BAR_HEIGHT: f32 = 40.0;
const FOOTER_HEIGHT: f32 = 61.0;

pub fn book_page(ws: &Workspace, id: BookId, cx: &mut Cx<Workspace>) -> El {
    let p = theme::palette();

    let Some(book) = ws.book(id) else {
        return el().grow(1.0).fill(p.bg_base);
    };

    let main_col = if ws.readers.contains_key(&id) {
        reader_main_column(ws, id, cx)
    } else {
        failure_view(ws.book_failures.get(&id).map(String::as_str))
    };

    let mut page = row()
        .key(format!("book-reader:{}", id.0))
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .min_h(0.0)
        .w_full()
        .h_full()
        .items_stretch()
        .fill(p.bg_base)
        .child(main_col);

    if ws.reader_panel != ReaderPanel::None {
        page = page.child(side_panel(ws, id, book.shown_title()));
    }
    page = page.child(tool_rail(ws));
    page
}

fn failure_view(reason: Option<&str>) -> El {
    let p = theme::palette();
    let msg = reason
        .filter(|s| !s.is_empty())
        .unwrap_or("This EPUB file could not be read.");
    col()
        .key("book-failure")
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .h_full()
        .center()
        .gap(10.0)
        .padding(32.0)
        .child(
            text("Azoth cannot open this book")
                .font(sans(16.0, 500.0, 1.4))
                .color(p.ink_strong),
        )
        .child(
            text(msg)
                .font(sans(13.5, 400.0, 1.55))
                .color(p.ink_muted)
                .max_w(440.0)
                .wrap(),
        )
}

fn reader_main_column(ws: &Workspace, id: BookId, cx: &mut Cx<Workspace>) -> El {
    let (win_w, win_h) = cx.window_size();
    let win_w = if win_w > 0.0 { win_w } else { 1280.0 };
    let win_h = if win_h > 0.0 { win_h } else { 820.0 };
    let sidebar_w = if ws.sidebar_open {
        SIDEBAR_WIDTH + 1.0
    } else {
        0.0
    };
    let panel_w = if ws.reader_panel != ReaderPanel::None {
        PANEL_WIDTH
    } else {
        0.0
    };
    let avail_w = (win_w - sidebar_w - panel_w - RAIL_WIDTH).max(320.0);
    let avail_h = (win_h - TAB_BAR_HEIGHT - FOOTER_HEIGHT).max(240.0);
    let layout_settings = ReaderLayoutSettings::from_settings(&ws.settings);

    let highlights: Vec<Highlight> = ws
        .book(id)
        .map(|b| b.data.highlights.clone())
        .unwrap_or_default();

    let (
        sec,
        sec_href,
        page_w,
        page_h,
        side_margin,
        pages_el,
        chapter_title,
        page_num,
        total_pages,
        pages_known,
        progress,
        at_start,
        at_end,
    ) = {
        let cell = ws.readers.get(&id).expect("checked above");
        let mut reader = cell.borrow_mut();
        reader.sync_viewport(avail_w, avail_h, layout_settings);

        let shown_indices = reader.shown_page_indices();
        let sec = reader.position.section;
        let sec_href = reader
            .book
            .sections
            .get(sec)
            .map(|s| s.href.clone())
            .unwrap_or_default();
        let page_w = reader.page_w;
        let page_h = reader.page_h;
        let side_margin = reader.settings.side_margin;

        let shown_pages: Vec<BookPage> = shown_indices
            .iter()
            .filter_map(|&pi| reader.page(sec, pi).cloned())
            .collect();

        let flow = reader.ensure_flow(sec).clone();
        let mut decoded_images = std::collections::HashMap::new();
        for page in &shown_pages {
            for slice in &page.slices {
                if let Some(block) = flow.blocks.get(slice.block_idx)
                    && let BlockKind::Image { href, .. } = &block.kind
                    && !decoded_images.contains_key(href)
                    && let Some(img) = reader.image_pixels(href)
                {
                    decoded_images.insert(href.clone(), img);
                }
            }
        }

        let sec_highlights: Vec<&Highlight> = if ws.settings.show_highlights {
            highlights
                .iter()
                .filter(|h| h.section == sec_href)
                .collect()
        } else {
            Vec::new()
        };

        let mut pages_row = row().gap(SPREAD_GAP).items_start();
        for (idx, page) in shown_pages.iter().enumerate() {
            pages_row = pages_row.child(render_book_page(
                id,
                sec,
                idx,
                page,
                &flow.blocks,
                &flow.links,
                &sec_highlights,
                &decoded_images,
                layout_settings,
                page_w,
                page_h,
            ));
        }

        let chapter_title = reader.chapter_title();
        let (page_num, total_pages, pages_known) = reader.page_info();
        let progress = reader.progress();
        let at_start = reader.at_start();
        let at_end = reader.at_end();

        (
            sec,
            sec_href,
            page_w,
            page_h,
            side_margin,
            pages_row,
            chapter_title,
            page_num,
            total_pages,
            pages_known,
            progress,
            at_start,
            at_end,
        )
    };

    let _ = (sec, sec_href, page_w, page_h);

    let stage = el()
        .key(format!("reader-stage:{}", id.0))
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .min_h(0.0)
        .w_full()
        .clip_rounded(0.0)
        .on_selection_change(move |ws: &mut Workspace, change: &SelectionChange, _tx| {
            handle_selection_change(ws, id, change);
        })
        .on_wheel(move |ws: &mut Workspace, e: WheelEvent, tx| {
            if e.momentum {
                return false;
            }
            if e.dy <= -4.0 {
                tx.clear_text_selection();
                ws.turn_page(id, true);
                true
            } else if e.dy >= 4.0 {
                tx.clear_text_selection();
                ws.turn_page(id, false);
                true
            } else {
                false
            }
        })
        .child(
            row()
                .w_full()
                .h_full()
                .justify_center()
                .items_start()
                .pt(PAGE_TOP)
                .pb(PAGE_BOTTOM)
                .px(side_margin)
                .child(pages_el),
        );

    col()
        .key(format!("reader-main:{}", id.0))
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .min_h(0.0)
        .h_full()
        .child(stage)
        .child(reader_footer(
            id,
            &chapter_title,
            if pages_known { page_num } else { 0 },
            if pages_known { total_pages } else { 0 },
            progress,
            at_start,
            at_end,
        ))
}

#[allow(clippy::too_many_arguments)]
fn render_book_page(
    book_id: BookId,
    section: usize,
    page_slot: usize,
    page: &BookPage,
    blocks: &[FlowBlock],
    flow_links: &[String],
    highlights: &[&Highlight],
    images: &std::collections::HashMap<String, (rune::Pixels, f32, f32)>,
    settings: ReaderLayoutSettings,
    page_w: f32,
    page_h: f32,
) -> El {
    let mut page_col = col()
        .key(format!("book-page:{section}:{page_slot}"))
        .w(page_w)
        .h(page_h)
        .clip_rounded(0.0)
        .items_stretch()
        .selection_group(true);

    for slice in &page.slices {
        if let Some(block) = blocks.get(slice.block_idx) {
            page_col = page_col.child(render_slice(
                book_id,
                section,
                block,
                flow_links,
                slice,
                highlights,
                images,
                settings,
                page_w,
                page_h,
            ));
        }
    }
    page_col
}

#[allow(clippy::too_many_arguments)]
fn render_slice(
    book_id: BookId,
    section: usize,
    block: &FlowBlock,
    flow_links: &[String],
    slice: &PageSlice,
    highlights: &[&Highlight],
    images: &std::collections::HashMap<String, (rune::Pixels, f32, f32)>,
    settings: ReaderLayoutSettings,
    page_w: f32,
    page_h: f32,
) -> El {
    let p = theme::palette();
    let (mt_full, mb_full) = slice_margins(&block.kind, settings.font_size);
    let mt = if slice.is_first { mt_full } else { 0.0 };
    let mb = if slice.is_last { mb_full } else { 0.0 };

    match &block.kind {
        BlockKind::Rule => row()
            .w_full()
            .pt(mt)
            .pb(mb)
            .justify_center()
            .child(el().w_frac(0.25).h(1.0).fill(p.line_strong)),

        BlockKind::Image { href, alt } => {
            if let Some((pixels, iw, ih)) = images.get(href) {
                let max_h = (page_h * 0.72).max(120.0);
                let scale = (page_w / iw.max(1.0)).min(max_h / ih.max(1.0)).min(1.0);
                let dw = (iw * scale).max(24.0);
                let dh = (ih * scale).max(24.0);
                row().w_full().pt(mt).pb(mb).justify_center().child(
                    el().size(dw, dh)
                        .pixels_fit(pixels, SurfaceFit::Fill),
                )
            } else if !alt.is_empty() {
                el().w_full().pt(mt).pb(mb).child(
                    text(alt.as_str())
                        .font(sans(settings.font_size * 0.88, 400.0, 1.4).italic())
                        .color(p.ink_faint)
                        .wrap(),
                )
            } else {
                el().h(0.0)
            }
        }

        _ => {
            let start = slice.text_start.min(block.text.len());
            let end = slice.text_end.min(block.text.len());
            if start >= end {
                return el().h(0.0);
            }
            let piece = &block.text[start..end];
            let global_start = block.byte_start + start;
            let global_end = block.byte_start + end;

            let fs = settings.font_size;
            let lh = settings.line_height;
            let (base_font, base_color) = match block.kind {
                BlockKind::Heading(1) => (sans(fs * 1.65, 600.0, 1.25), p.ink_strong),
                BlockKind::Heading(2) => (sans(fs * 1.35, 600.0, 1.3), p.ink_strong),
                BlockKind::Heading(3) => (sans(fs * 1.15, 600.0, 1.35), p.ink_strong),
                BlockKind::Heading(_) => (sans(fs * 1.05, 600.0, 1.35), p.ink_strong),
                BlockKind::Quote => (sans(fs, 400.0, lh).italic(), p.ink_soft),
                BlockKind::Code => (mono(fs * 0.88, 400.0, 1.5), p.ink_soft),
                BlockKind::Paragraph | BlockKind::ListItem => (sans(fs, 400.0, lh), p.ink),
                BlockKind::Rule | BlockKind::Image { .. } => unreachable!(),
            };

            let mut spans: Vec<Span> = Vec::new();
            let mut strikes: Vec<(usize, usize, Option<Color>)> = Vec::new();
            let mut link_ranges: Vec<Link> = Vec::new();

            for span in &block.spans {
                let a = span.start.max(start);
                let b = span.end.min(end);
                if a >= b {
                    continue;
                }
                let local_a = a - start;
                let local_b = b - start;
                if span.strike {
                    strikes.push((local_a, local_b, Some(p.ink_faint)));
                }
                let mut ts = Span::new(local_a, local_b);
                let mut has_style = false;
                if span.bold {
                    ts = ts.weight(600.0);
                    has_style = true;
                }
                if span.italic {
                    ts = ts.italic();
                    has_style = true;
                }
                if span.code {
                    ts = ts.mono().size(fs * 0.88).color(p.ink_soft);
                    has_style = true;
                }
                if span.underline {
                    ts = ts.underline(base_color);
                    has_style = true;
                }
                if let Some(link_idx) = span.link
                    && let Some(href) = flow_links.get(link_idx)
                    && !href.is_empty()
                {
                    ts = ts.color(p.gilt);
                    has_style = true;
                    link_ranges.push(Link::new(local_a..local_b, href.clone()));
                }
                if has_style {
                    spans.push(ts);
                }
            }

            let mut text_hls: Vec<TextHighlight> = Vec::new();
            for h in highlights {
                let a = h.first.max(global_start);
                let b = h.stop.min(global_end);
                if a < b {
                    text_hls.push(
                        TextHighlight::new(
                            (a - global_start)..(b - global_start),
                            p.gilt.alpha(0.24),
                        )
                        .radius(2.0)
                        .pad(1.0)
                        .vpad(0.5),
                    );
                }
            }

            let mut t = text(piece)
                .key(format!("bk:{section}:{global_start}"))
                .w_full()
                .wrap()
                .selectable(true)
                .font(base_font)
                .color(base_color);

            if !spans.is_empty() {
                t = t.decorations(spans);
            }
            if !strikes.is_empty() {
                t = t.strikes(strikes);
            }
            if !text_hls.is_empty() {
                t = t.text_highlights(text_hls);
            }
            if !link_ranges.is_empty() {
                for link in link_ranges {
                    t = t.link(link);
                }
                t = t.on_link(move |ws: &mut Workspace, target: &str, tx: &mut Tx| {
                    if links::opens_outside(target) {
                        let _ = tx.open_url(target);
                    } else {
                        ws.go_to_book_target(book_id, target);
                    }
                });
            }

            match block.kind {
                BlockKind::Quote => row()
                    .w_full()
                    .pt(mt)
                    .pb(mb)
                    .pl(14.0)
                    .border_sides([0.0, 0.0, 0.0, 2.0], p.line_control)
                    .child(t.grow(1.0).shrink().min_w(0.0)),

                BlockKind::Code => el()
                    .w_full()
                    .pt(mt)
                    .pb(mb)
                    .child(
                        el().w_full()
                            .px(12.0)
                            .py(8.0)
                            .radius(6.0)
                            .fill(p.surface_1)
                            .child(t),
                    ),

                BlockKind::ListItem => {
                    let marker = if slice.is_first {
                        text("•")
                            .w(14.0)
                            .font(sans(fs, 400.0, lh))
                            .color(p.ink_faint)
                    } else {
                        el().w(14.0)
                    };
                    row()
                        .w_full()
                        .pt(mt)
                        .pb(mb)
                        .pl(6.0)
                        .gap(4.0)
                        .items_start()
                        .child(marker)
                        .child(t.grow(1.0).shrink().min_w(0.0))
                }

                _ => el().w_full().pt(mt).pb(mb).child(t),
            }
        }
    }
}

fn slice_margins(kind: &BlockKind, font_size: f32) -> (f32, f32) {
    match kind {
        BlockKind::Heading(1) => (font_size * 0.6, font_size * 0.8),
        BlockKind::Heading(2) => (font_size * 0.9, font_size * 0.6),
        BlockKind::Heading(_) => (font_size * 0.7, font_size * 0.45),
        BlockKind::Quote => (font_size * 0.45, font_size * 0.65),
        BlockKind::Code => (font_size * 0.4, font_size * 0.6),
        BlockKind::ListItem => (font_size * 0.12, font_size * 0.25),
        BlockKind::Rule => (font_size * 0.8, font_size * 0.8),
        BlockKind::Image { .. } => (font_size * 0.5, font_size * 0.6),
        BlockKind::Paragraph => (0.0, font_size * 0.65),
    }
}

fn handle_selection_change(ws: &mut Workspace, id: BookId, change: &SelectionChange) {
    let Some(cell) = ws.readers.get(&id) else {
        return;
    };
    let mut reader = cell.borrow_mut();
    if change.dragging() {
        reader.selection = None;
        return;
    }
    let Some(sel) = change.selection() else {
        reader.selection = None;
        return;
    };
    let mut chosen_sec: Option<usize> = None;
    let mut min_first = usize::MAX;
    let mut max_stop = 0usize;
    for st in sel.texts() {
        if !st.is_selected() {
            continue;
        }
        let Some(key) = st.key() else {
            continue;
        };
        let Some((sec, base)) = parse_slice_key(key) else {
            continue;
        };
        if let Some(prev) = chosen_sec
            && prev != sec
        {
            continue;
        }
        chosen_sec = Some(sec);
        let r = st.range();
        min_first = min_first.min(base + r.start);
        max_stop = max_stop.max(base + r.end);
    }
    let Some(sec) = chosen_sec else {
        reader.selection = None;
        return;
    };
    if min_first >= max_stop {
        reader.selection = None;
        return;
    }
    let words = {
        let flow = reader.ensure_flow(sec);
        if max_stop <= flow.full_text.len()
            && flow.full_text.is_char_boundary(min_first)
            && flow.full_text.is_char_boundary(max_stop)
        {
            flow.full_text[min_first..max_stop].trim().to_string()
        } else {
            sel.text().trim().to_string()
        }
    };
    if words.is_empty() {
        reader.selection = None;
    } else {
        reader.selection = Some(BookSelection {
            section: sec,
            first: min_first,
            stop: max_stop,
            words,
        });
    }
}

fn parse_slice_key(key: &str) -> Option<(usize, usize)> {
    let rest = key.strip_prefix("bk:")?;
    let (sec_str, off_str) = rest.split_once(':')?;
    Some((sec_str.parse().ok()?, off_str.parse().ok()?))
}

/// Root-level floating toolbar positioned above the active EPUB text selection.
pub fn selection_menu_popover(ws: &Workspace, cx: &Cx<Workspace>) -> Option<El> {
    let book_id = ws.current_book()?;
    let sel = ws.readers.get(&book_id)?.borrow().selection.clone()?;
    let rects = cx.selection_rects();
    if rects.is_empty() {
        return None;
    }

    let mut min_x = f32::INFINITY;
    let mut min_y = f32::INFINITY;
    let mut max_x = f32::NEG_INFINITY;
    let mut max_y = f32::NEG_INFINITY;
    for r in &rects {
        min_x = min_x.min(r[0]);
        min_y = min_y.min(r[1]);
        max_x = max_x.max(r[0] + r[2]);
        max_y = max_y.max(r[1] + r[3]);
    }

    let (win_w, win_h) = cx.window_size();
    let win_w = if win_w > 0.0 { win_w } else { 1280.0 };
    let win_h = if win_h > 0.0 { win_h } else { 820.0 };
    let menu_w = 156.0_f32;
    let menu_h = 38.0_f32;
    let center_x = (min_x + max_x) * 0.5;
    let x = (center_x - menu_w * 0.5).clamp(8.0, (win_w - menu_w - 8.0).max(8.0));
    let above_y = min_y - menu_h - 8.0;
    let y = if above_y >= TAB_BAR_HEIGHT + 4.0 {
        above_y
    } else {
        (max_y + 8.0).min((win_h - menu_h - 8.0).max(8.0))
    };

    let p = theme::palette();
    let copy_words = sel.words;

    let hl_btn = row()
        .key("selection-highlight-btn")
        .h(30.0)
        .px(10.0)
        .gap(6.0)
        .items_center()
        .radius(7.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label("Highlight")
        .keeps_text_selection()
        .fill(Color::TRANSPARENT)
        .hover_fill(p.surface_6)
        .press_fill(p.surface_7)
        .on_press_tx(move |ws: &mut Workspace, tx: &mut Tx| {
            ws.add_highlight(book_id);
            tx.clear_text_selection();
            tx.wake_after(std::time::Duration::from_millis(16));
        })
        .child(icons::glyph_stroke(&icons::PEN, 13.0, p.gilt, 1.8))
        .child(
            text("Highlight")
                .font(sans(12.5, 500.0, 1.2))
                .color(p.ink_strong),
        );

    let copy_btn = row()
        .key("selection-copy-btn")
        .h(30.0)
        .px(10.0)
        .items_center()
        .radius(7.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label("Copy")
        .keeps_text_selection()
        .fill(Color::TRANSPARENT)
        .hover_fill(p.surface_6)
        .press_fill(p.surface_7)
        .on_press_tx(move |ws: &mut Workspace, tx: &mut Tx| {
            tx.copy(copy_words.clone());
            if let Some(cell) = ws.readers.get(&book_id) {
                cell.borrow_mut().selection = None;
            }
            tx.clear_text_selection();
        })
        .child(text("Copy").font(sans(12.5, 500.0, 1.2)).color(p.ink));

    Some(
        row()
            .key("selection-menu")
            .pin(Some(x), Some(y), None, None)
            .keeps_text_selection()
            .padding(4.0)
            .gap(2.0)
            .items_center()
            .radius(10.0)
            .fill(p.surface_4)
            .border(1.0, p.line_popover)
            .box_shadow(theme::popover_shadow())
            .child(hl_btn)
            .child(el().w(1.0).h(18.0).mx(2.0).fill(p.line))
            .child(copy_btn),
    )
}

fn reader_footer(
    book_id: BookId,
    chapter_title: &str,
    page: usize,
    pages: usize,
    progress: f64,
    at_start: bool,
    at_end: bool,
) -> El {
    let p = theme::palette();

    let prev_btn = page_turn_button("reader-prev", &icons::CHEVRON_LEFT, "Previous page", at_start, move |ws| {
        ws.turn_page(book_id, false);
    });
    let next_btn = page_turn_button("reader-next", &icons::CHEVRON_RIGHT, "Next page", at_end, move |ws| {
        ws.turn_page(book_id, true);
    });

    let page_label = if pages > 0 {
        format!("p. {page} of {pages} · {}", data::percent_text(progress))
    } else {
        data::percent_text(progress)
    };
    let frac = progress.clamp(0.0, 1.0) as f32;

    let middle = col()
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .gap(6.0)
        .child(
            row()
                .w_full()
                .items_center()
                .gap(12.0)
                .child(
                    text(chapter_title)
                        .font(sans(12.5, 500.0, 1.3))
                        .color(p.ink_muted)
                        .grow(1.0)
                        .truncate(),
                )
                .child(
                    text(page_label)
                        .key("reader-page-info")
                        .font(mono(12.0, 400.0, 1.3))
                        .color(p.ink_faint),
                ),
        )
        .child(
            row()
                .w_full()
                .h(4.0)
                .radius(999.0)
                .fill(p.surface_5)
                .clip_rounded(999.0)
                .child(el().w_frac(frac).h(4.0).radius(999.0).fill(p.gilt)),
        );

    row()
        .key("reader-footer")
        .w_full()
        .py(12.0)
        .px(16.0)
        .gap(16.0)
        .items_center()
        .border_sides([1.0, 0.0, 0.0, 0.0], p.line)
        .child(prev_btn)
        .child(middle)
        .child(next_btn)
}

fn page_turn_button(
    key: &str,
    ic: &'static Icon,
    label: &str,
    disabled: bool,
    on_press: impl Fn(&mut Workspace) + 'static,
) -> El {
    let p = theme::palette();
    let mut btn = el()
        .key(key)
        .size(44.0, 36.0)
        .center()
        .radius(8.0)
        .role("button")
        .label(label.to_string())
        .fill(p.surface_5)
        .border(1.0, p.line_soft)
        .child(icons::glyph_stroke(
            ic,
            16.0,
            if disabled { p.ink.alpha(0.35) } else { p.ink },
            1.8,
        ));
    if !disabled {
        btn = btn
            .cursor(Cursor::Pointer)
            .focusable(true)
            .hover_fill(p.surface_6)
            .press_fill(p.surface_7)
            .on_press(on_press);
    }
    btn
}

fn tool_rail(ws: &Workspace) -> El {
    let p = theme::palette();
    col()
        .key("reader-rail")
        .w(RAIL_WIDTH)
        .h_full()
        .fill(p.bg_base)
        .border_sides([0.0, 0.0, 0.0, 1.0], p.line_faint)
        .py(12.0)
        .px(8.0)
        .gap(6.0)
        .items_stretch()
        .child(rail_button(
            "rail-contents",
            &icons::LIST,
            "Contents",
            ws.reader_panel == ReaderPanel::Contents,
            ReaderPanel::Contents,
        ))
        .child(rail_button(
            "rail-notes",
            &icons::PEN,
            "Notes",
            ws.reader_panel == ReaderPanel::Notes,
            ReaderPanel::Notes,
        ))
        .child(rail_button(
            "rail-display",
            &icons::SETTINGS,
            "Display",
            ws.reader_panel == ReaderPanel::Display,
            ReaderPanel::Display,
        ))
}

fn rail_button(
    key: &str,
    ic: &'static Icon,
    label: &str,
    active: bool,
    panel: ReaderPanel,
) -> El {
    let p = theme::palette();
    let fg = if active { p.gilt } else { p.ink_muted };
    col()
        .key(key)
        .w_full()
        .h(52.0)
        .center()
        .gap(4.0)
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(label.to_string())
        .focusable(true)
        .fill(if active {
            p.surface_6
        } else {
            Color::TRANSPARENT
        })
        .hover_fill(if active { p.surface_6 } else { p.surface_3 })
        .press_fill(p.surface_6)
        .on_press_tx(move |ws: &mut Workspace, tx| {
            ws.toggle_reader_panel(panel);
            tx.wake_after(std::time::Duration::from_millis(16));
        })
        .child(icons::glyph_stroke(ic, 16.0, fg, 1.7))
        .child(
            text(label)
                .font(sans(11.0, if active { 500.0 } else { 400.0 }, 1.2))
                .color(fg),
        )
}

fn side_panel(ws: &Workspace, id: BookId, _book_title: &str) -> El {
    let p = theme::palette();
    let heading = match ws.reader_panel {
        ReaderPanel::Contents => "Contents",
        ReaderPanel::Notes => "Notes",
        ReaderPanel::Display => "Display",
        ReaderPanel::None => return el().w(0.0),
    };

    let header = row()
        .w_full()
        .pt(14.0)
        .pr(10.0)
        .pb(12.0)
        .pl(18.0)
        .items_center()
        .border_sides([0.0, 0.0, 1.0, 0.0], p.line_card)
        .child(
            text(heading)
                .font(sans(19.0, 500.0, 1.25))
                .color(p.ink_strong),
        )
        .child(spacer())
        .child(
            el().key("reader-panel-close")
                .size(36.0, 36.0)
                .center()
                .radius(8.0)
                .cursor(Cursor::Pointer)
                .role("button")
                .label("Close panel")
                .focusable(true)
                .fill(Color::TRANSPARENT)
                .hover_fill(p.surface_6)
                .press_fill(p.surface_7)
                .on_press(|ws: &mut Workspace| ws.toggle_reader_panel(ws.reader_panel))
                .child(icons::glyph_stroke(&icons::CLOSE, 15.0, p.ink_muted, 1.8)),
        );

    let body = match ws.reader_panel {
        ReaderPanel::Contents => contents_panel(ws, id),
        ReaderPanel::Notes => notes_panel(ws, id),
        ReaderPanel::Display => display_panel(ws),
        ReaderPanel::None => el(),
    };

    col()
        .key("reader-panel")
        .w(PANEL_WIDTH)
        .min_w(300.0)
        .h_full()
        .fill(p.bg_panel)
        .border_sides([0.0, 0.0, 0.0, 1.0], p.line)
        .child(header)
        .child(
            el().grow(1.0)
                .shrink()
                .min_h(0.0)
                .w_full()
                .scroll(ScrollSpec::default())
                .child(body),
        )
}

fn contents_panel(ws: &Workspace, id: BookId) -> El {
    let p = theme::palette();
    let Some(cell) = ws.readers.get(&id) else {
        return el();
    };

    struct TocRow {
        title: String,
        target: String,
        depth: usize,
        page: usize,
    }

    let (entries, active_idx) = {
        let mut reader = cell.borrow_mut();
        let pos = reader.position;
        let active_idx = reader.active_toc_index_at(pos);
        let rows_data: Vec<TocRow> = reader
            .flat_toc
            .iter()
            .map(|entry| {
                let page = entry
                    .section
                    .map_or(0, |sec| reader.known_page_of(Position { section: sec, offset: 0 }));
                TocRow {
                    title: entry.title.clone(),
                    target: entry.target.clone(),
                    depth: entry.depth,
                    page,
                }
            })
            .collect();
        (rows_data, active_idx)
    };

    if entries.is_empty() {
        return el().padding(20.0).child(
            text("No table of contents.")
                .font(sans(13.5, 400.0, 1.4))
                .color(p.ink_faint),
        );
    }

    let mut list = col().w_full().py(10.0).px(10.0).gap(2.0);
    for (idx, row_entry) in entries.into_iter().enumerate() {
        let TocRow {
            title,
            target,
            depth,
            page,
        } = row_entry;
        let active = active_idx == Some(idx);
        let indent = 10.0 + (depth.min(4) as f32) * 14.0;
        let target_owned = target.clone();
        let mut item = row()
            .key(format!("toc-item:{idx}"))
            .w_full()
            .items_center()
            .gap(10.0)
            .py(8.0)
            .pr(10.0)
            .pl(indent)
            .radius(8.0)
            .cursor(Cursor::Pointer)
            .role("button")
            .label(title.clone())
            .fill(if active {
                p.surface_6
            } else {
                Color::TRANSPARENT
            })
            .hover_fill(if active { p.surface_6 } else { p.surface_3 })
            .press_fill(p.surface_6)
            .on_press(move |ws: &mut Workspace| ws.go_to_book_target(id, &target_owned))
            .child(
                text(title)
                    .font(sans(13.5, if active { 500.0 } else { 400.0 }, 1.4))
                    .color(if active { p.ink_strong } else { p.ink_muted })
                    .grow(1.0)
                    .truncate(),
            );
        if page > 0 {
            item = item.child(
                text(page.to_string())
                    .font(mono(12.0, 400.0, 1.3))
                    .color(if active { p.gilt } else { p.ink_faint }),
            );
        }
        list = list.child(item);
    }
    list
}

fn notes_panel(ws: &Workspace, id: BookId) -> El {
    let p = theme::palette();
    let highlights: Vec<Highlight> = ws
        .book(id)
        .map(|b| b.data.highlights.clone())
        .unwrap_or_default();
    let mentions = ws.book_mentions(id);

    let mut container = col().w_full().py(16.0).px(16.0).gap(16.0);

    // Highlights section
    let mut hl_col = col().w_full().gap(10.0);
    if highlights.is_empty() {
        hl_col = hl_col.child(
            text("Select text in the book to highlight it.")
                .font(sans(13.5, 400.0, 1.5))
                .color(p.ink_faint)
                .wrap(),
        );
    } else {
        for (idx, mark) in highlights.iter().enumerate() {
            hl_col = hl_col.child(highlight_card(id, idx, mark));
        }
    }
    container = container.child(hl_col);

    // Mentions section
    let mut mentions_col = col()
        .w_full()
        .pt(14.0)
        .gap(8.0)
        .border_sides([1.0, 0.0, 0.0, 0.0], p.line_card)
        .child(
            text("Notes that mention this book")
                .font(sans(12.5, 500.0, 1.3))
                .color(p.ink_muted),
        );

    if mentions.is_empty() {
        mentions_col = mentions_col.child(
            text("No notes mention this book yet.")
                .font(sans(13.0, 400.0, 1.4))
                .color(p.ink_faint),
        );
    } else {
        for nid in mentions {
            if let Some(note) = ws.note(nid) {
                mentions_col = mentions_col.child(
                    row()
                        .key(format!("book-mention:{}", nid.0))
                        .w_full()
                        .items_center()
                        .gap(10.0)
                        .py(8.0)
                        .px(10.0)
                        .radius(8.0)
                        .cursor(Cursor::Pointer)
                        .role("button")
                        .label(note.title.clone())
                        .fill(Color::TRANSPARENT)
                        .hover_fill(p.surface_3)
                        .press_fill(p.surface_6)
                        .on_press(move |ws: &mut Workspace| ws.open_note(nid))
                        .child(icons::glyph_stroke(&icons::FILE, 15.0, p.ink_faint, 1.6))
                        .child(
                            col()
                                .grow(1.0)
                                .shrink()
                                .min_w(0.0)
                                .gap(2.0)
                                .child(
                                    text(note.title.as_str())
                                        .font(sans(13.5, 500.0, 1.35))
                                        .color(p.ink)
                                        .truncate(),
                                )
                                .child(
                                    text(note.where_of())
                                        .font(mono(11.5, 400.0, 1.3))
                                        .color(p.ink_faint)
                                        .truncate(),
                                ),
                        ),
                );
            }
        }
    }
    container = container.child(mentions_col);
    container
}

fn highlight_card(book_id: BookId, idx: usize, mark: &Highlight) -> El {
    let p = theme::palette();
    let place = data::highlight_place_label(&mark.chapter);

    let create_note_btn = row()
        .key(format!("highlight-note:{idx}"))
        .h(26.0)
        .px(8.0)
        .gap(5.0)
        .items_center()
        .radius(6.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label("Create note")
        .fill(Color::TRANSPARENT)
        .hover_fill(p.surface_6)
        .press_fill(p.surface_7)
        .on_press(move |ws: &mut Workspace| {
            ws.turn_highlight_into_note(book_id, idx);
        })
        .child(icons::glyph_stroke(&icons::PENCIL, 12.0, p.ink_muted, 1.7))
        .child(
            text("Create note")
                .font(sans(12.0, 500.0, 1.2))
                .color(p.ink_muted),
        );

    col()
        .key(format!("highlight-card:{idx}"))
        .w_full()
        .py(14.0)
        .px(16.0)
        .gap(10.0)
        .radius(10.0)
        .cursor(Cursor::Pointer)
        .fill(p.surface_1)
        .border(1.0, p.line_raised)
        .hover_border(p.line_strong)
        .on_press(move |ws: &mut Workspace| ws.go_to_highlight(book_id, idx))
        .on_secondary_press(move |ws: &mut Workspace, press: PointerPress, _tx| {
            ws.mark_menu = Some((idx, [press.x, press.y]));
        })
        .child(
            row()
                .w_full()
                .min_w(0.0)
                .pl(10.0)
                .border_sides([0.0, 0.0, 0.0, 2.0], p.line_control)
                .child(
                    text(mark.words.as_str())
                        .grow(1.0)
                        .shrink()
                        .min_w(0.0)
                        .wrap()
                        .font(sans(14.5, 400.0, 1.55).italic())
                        .color(p.ink_soft)
                        .max_lines(5),
                ),
        )
        .child(
            row()
                .w_full()
                .items_center()
                .gap(8.0)
                .child(
                    text(place)
                        .font(mono(11.5, 400.0, 1.3))
                        .color(p.ink_faint)
                        .grow(1.0)
                        .truncate(),
                )
                .child(create_note_btn),
        )
}

fn display_panel(ws: &Workspace) -> El {
    let p = theme::palette();
    let s = &ws.settings;

    col()
        .key("display-panel")
        .w_full()
        .py(18.0)
        .px(18.0)
        .gap(20.0)
        .child(display_section(
            "Text size",
            segmented_control(
                "display-size",
                &[
                    ("Small", s.book_size == BookSize::Small, BookSize::Small),
                    ("Medium", s.book_size == BookSize::Medium, BookSize::Medium),
                    ("Large", s.book_size == BookSize::Large, BookSize::Large),
                ],
                |ws, val| ws.set_book_display(|s| s.book_size = val),
            ),
        ))
        .child(display_section(
            "Line width",
            segmented_control(
                "display-width",
                &[
                    ("Narrow", s.book_width == BookWidth::Narrow, BookWidth::Narrow),
                    ("Normal", s.book_width == BookWidth::Normal, BookWidth::Normal),
                    ("Wide", s.book_width == BookWidth::Wide, BookWidth::Wide),
                ],
                |ws, val| ws.set_book_display(|s| s.book_width = val),
            ),
        ))
        .child(display_section(
            "Line height",
            segmented_control(
                "display-spacing",
                &[
                    ("Tight", s.book_spacing == BookSpacing::Tight, BookSpacing::Tight),
                    ("Normal", s.book_spacing == BookSpacing::Normal, BookSpacing::Normal),
                    ("Loose", s.book_spacing == BookSpacing::Loose, BookSpacing::Loose),
                ],
                |ws, val| ws.set_book_display(|s| s.book_spacing = val),
            ),
        ))
        .child(
            row()
                .w_full()
                .pt(16.0)
                .items_center()
                .border_sides([1.0, 0.0, 0.0, 0.0], p.line_card)
                .child(
                    text("Show highlights")
                        .font(sans(13.5, 500.0, 1.35))
                        .color(p.ink)
                        .grow(1.0),
                )
                .child(toggle_switch(
                    "display-show-highlights",
                    s.show_highlights,
                    |ws| ws.set_book_display(|s| s.show_highlights = !s.show_highlights),
                )),
        )
}

fn display_section(label: &str, control: El) -> El {
    let p = theme::palette();
    col()
        .w_full()
        .gap(8.0)
        .child(
            text(label)
                .font(sans(12.5, 500.0, 1.3))
                .color(p.ink_muted),
        )
        .child(control)
}

fn segmented_control<T: Copy + 'static>(
    group_key: &str,
    items: &[(&str, bool, T)],
    on_select: fn(&mut Workspace, T),
) -> El {
    let p = theme::palette();
    let mut bar = row()
        .key(group_key)
        .w_full()
        .padding(3.0)
        .gap(2.0)
        .radius(8.0)
        .fill(p.surface_4)
        .border(1.0, p.line);

    for &(label, active, val) in items {
        bar = bar.child(
            el().key(format!("{group_key}:{label}"))
                .grow(1.0)
                .h(30.0)
                .center()
                .radius(6.0)
                .cursor(Cursor::Pointer)
                .role("button")
                .label(label.to_string())
                .focusable(true)
                .fill(if active {
                    p.surface_7
                } else {
                    Color::TRANSPARENT
                })
                .hover_fill(if active { p.surface_7 } else { p.surface_5 })
                .on_press_tx(move |ws: &mut Workspace, tx| {
                    on_select(ws, val);
                    tx.wake_after(std::time::Duration::from_millis(16));
                })
                .child(
                    text(label)
                        .font(sans(12.5, if active { 500.0 } else { 400.0 }, 1.2))
                        .color(if active { p.ink_strong } else { p.ink_quiet }),
                ),
        );
    }
    bar
}

fn toggle_switch(key: &str, on: bool, on_toggle: fn(&mut Workspace)) -> El {
    let p = theme::palette();
    let mut track = row()
        .key(key)
        .size(36.0, 20.0)
        .px(3.0)
        .items_center()
        .radius(999.0)
        .cursor(Cursor::Pointer)
        .role("switch")
        .label("Show highlights")
        .focusable(true)
        .fill(if on { p.gilt } else { p.surface_6 })
        .on_press(on_toggle);
    if on {
        track = track.justify_end();
    } else {
        track = track.justify_start();
    }
    track.child(
        el().size(14.0, 14.0)
            .radius(999.0)
            .fill(if on { p.on_accent } else { p.ink_muted }),
    )
}

/// Root-level context menu shown when right-clicking a highlight card.
pub fn mark_menu_popover(ws: &Workspace, cx: &Cx<Workspace>) -> Option<El> {
    let (idx, [raw_x, raw_y]) = ws.mark_menu?;
    let book_id = ws.current_book()?;
    let p = theme::palette();
    let (win_w, win_h) = cx.window_size();
    let menu_w = 168.0_f32;
    let menu_h = 44.0_f32;
    let x = raw_x.min((win_w - menu_w - 8.0).max(8.0)).max(8.0);
    let y = raw_y.min((win_h - menu_h - 8.0).max(8.0)).max(8.0);

    Some(
        el().key("mark-menu-layer")
            .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
            .child(
                el().key("mark-menu-scrim")
                    .pin(Some(0.0), Some(0.0), Some(0.0), Some(0.0))
                    .fill(Color::TRANSPARENT)
                    .on_background_press(|ws: &mut Workspace| ws.mark_menu = None),
            )
            .child(
                col()
                    .key("mark-menu")
                    .pin(Some(x), Some(y), None, None)
                    .w(menu_w)
                    .padding(4.0)
                    .radius(10.0)
                    .fill(p.surface_4)
                    .border(1.0, p.line_popover)
                    .box_shadow(theme::popover_shadow())
                    .on_background_press(|_: &mut Workspace| {})
                    .child(
                        row()
                            .key("mark-menu-delete")
                            .w_full()
                            .h(34.0)
                            .px(10.0)
                            .gap(8.0)
                            .items_center()
                            .radius(6.0)
                            .cursor(Cursor::Pointer)
                            .role("button")
                            .label("Delete highlight")
                            .fill(Color::TRANSPARENT)
                            .hover_fill(p.surface_6)
                            .press_fill(p.surface_7)
                            .on_press(move |ws: &mut Workspace| ws.delete_highlight(book_id, idx))
                            .child(icons::glyph_stroke(&icons::TRASH, 14.0, p.madder, 1.7))
                            .child(
                                text("Delete highlight")
                                    .font(sans(13.0, 500.0, 1.3))
                                    .color(p.madder),
                            ),
                    ),
            ),
    )
}
