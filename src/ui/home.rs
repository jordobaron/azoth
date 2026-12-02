//! Home: the start page of an open notes folder. Greets the user for the time
//! of day with rising sun, sun, or moon artwork, then shows Continue reading or
//! Continue writing, Recent notes, and Recent books.

use rune::{Color, Cursor, El, Icon, ScrollSpec, col, el, row, spacer, text};

use crate::art::TimeOfDay;
use crate::covers;
use crate::data::{self, BookFile, Note, Tab, Workspace};
use crate::icons;
use crate::theme::{self, HOME_ART_OPACITY, mono, sans};

const PAGE_WIDTH: f32 = 1080.0;
const PAGE_GAP: f32 = 40.0;
const LIST_BASIS: f32 = 360.0;
const ROW_BLEED: f32 = 12.0;

fn section_title(label: &str) -> El {
    let p = theme::palette();
    text(label)
        .font(sans(13.5, 500.0, 1.35))
        .color(p.ink_strong)
}

fn progress_bar(progress: f64, height: f32, ground: Color, fill: Color) -> El {
    let frac = progress.clamp(0.0, 1.0) as f32;
    row()
        .grow(1.0)
        .h(height)
        .radius(999.0)
        .fill(ground)
        .clip_rounded(999.0)
        .child(el().w_frac(frac).h(height).radius(999.0).fill(fill))
}

fn accent_label(label: &str) -> El {
    let p = theme::palette();
    row()
        .h(34.0)
        .px(14.0)
        .items_center()
        .radius(8.0)
        .fill(p.gilt)
        .child(text(label).font(sans(13.0, 500.0, 1.3)).color(p.on_accent))
}

/// Centered button used on empty Home and No-Folder pages.
pub fn page_button(
    key: &str,
    ic: &'static Icon,
    label: &str,
    on_press: impl Fn(&mut Workspace, &mut rune::Tx) + 'static,
) -> El {
    let p = theme::palette();
    row()
        .key(key)
        .h(34.0)
        .px(14.0)
        .gap(6.0)
        .items_center()
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(label.to_string())
        .focusable(true)
        .fill(p.surface_1)
        .hover_fill(p.surface_6)
        .press_fill(p.surface_1)
        .border(1.0, p.line_raised)
        .on_press_tx(on_press)
        .child(icons::glyph_stroke(ic, 14.0, p.ink, 2.0))
        .child(text(label).font(sans(13.0, 500.0, 1.3)).color(p.ink))
}

fn reading_card(book: &BookFile) -> El {
    let p = theme::palette();
    let d = &book.data;

    let info_col = col()
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .child(
            text(data::chapter_line(&d.chapter))
                .font(mono(12.0, 400.0, 1.3))
                .color(p.ink_faint)
                .truncate(),
        )
        .child(
            el().pt(8.0).child(
                text(book.shown_title())
                    .font(sans(22.0, 600.0, 1.25))
                    .color(p.ink_strong)
                    .max_lines(2),
            ),
        )
        .child(
            el().pt(2.0).child(
                text(d.authors.as_str())
                    .font(sans(13.5, 400.0, 1.4))
                    .color(p.ink_subtle)
                    .truncate(),
            ),
        )
        .child(spacer())
        .child(
            row()
                .w_full()
                .flex_wrap()
                .items_center()
                .gap(16.0)
                .child(
                    row()
                        .grow(1.0)
                        .min_w(200.0)
                        .items_center()
                        .gap(12.0)
                        .child(progress_bar(d.progress, 4.0, p.surface_5, p.gilt))
                        .child(
                            text(d.read_label())
                                .font(mono(12.0, 400.0, 1.3))
                                .color(p.ink_faint),
                        ),
                )
                .child(accent_label("Resume")),
        );

    let id = book.id;
    row()
        .key("continue-card")
        .w_full()
        .items_stretch()
        .gap(24.0)
        .padding(20.0)
        .radius(10.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(format!("Continue reading {}", book.shown_title()))
        .focusable(true)
        .fill(p.surface_1)
        .border(1.0, p.line_raised)
        .hover_border(p.line_strong)
        .on_press_tx(move |ws: &mut Workspace, tx| {
            tx.instant();
            ws.open_book(id);
            tx.wake_after(std::time::Duration::from_millis(16));
        })
        .child(covers::titled_cover(book, 104.0, 156.0, 13.0))
        .child(info_col)
}

fn writing_card(note: &Note, now: f64) -> El {
    let p = theme::palette();
    let ago = data::in_sentence(&data::time_ago(note.modified, now, false));
    let edited = format!("{} · edited {ago}", note.where_of());
    let excerpt = note.first_paragraph_text();

    let mut body = col()
        .grow(1.0)
        .shrink()
        .min_w(0.0)
        .gap(10.0)
        .child(
            text(edited)
                .font(mono(12.0, 400.0, 1.3))
                .color(p.ink_faint)
                .truncate(),
        )
        .child(
            text(note.title.as_str())
                .font(sans(22.0, 600.0, 1.25))
                .color(p.ink_strong)
                .max_lines(2),
        );

    if !excerpt.is_empty() {
        body = body.child(
            text(excerpt)
                .max_w(680.0)
                .font(sans(15.0, 400.0, 1.65))
                .color(p.ink_subtle)
                .max_lines(3),
        );
    }

    body = body.child(
        row()
            .grow(1.0)
            .w_full()
            .justify_end()
            .items_end()
            .child(accent_label("Keep writing")),
    );

    let id = note.id;
    row()
        .key("continue-card")
        .w_full()
        .items_stretch()
        .min_h(198.0)
        .pt(22.0)
        .pr(24.0)
        .pb(20.0)
        .pl(24.0)
        .radius(10.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(format!("Continue writing {}", note.title))
        .focusable(true)
        .fill(p.surface_1)
        .border(1.0, p.line_raised)
        .hover_border(p.line_strong)
        .on_press(move |ws: &mut Workspace| ws.open_note(id))
        .child(body)
}

fn continue_section(ws: &Workspace, tab: Tab, now: f64) -> Option<El> {
    let (heading, card) = match tab {
        Tab::Book(id) => {
            let book = ws.book(id)?;
            ("Continue reading", reading_card(book))
        }
        Tab::Note(id) => {
            let note = ws.note(id)?;
            ("Continue writing", writing_card(note, now))
        }
        Tab::Home(_) => return None,
    };

    Some(
        col()
            .w_full()
            .px(ROW_BLEED)
            .gap(14.0)
            .child(section_title(heading))
            .child(card),
    )
}

fn note_row(note: &Note, now: f64) -> El {
    let p = theme::palette();
    let id = note.id;
    row()
        .key(format!("recent-note:{}", id.0))
        .w_full()
        .min_h(56.0)
        .items_center()
        .gap(14.0)
        .py(7.0)
        .px(ROW_BLEED)
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(note.title.clone())
        .focusable(true)
        .fill(Color::TRANSPARENT)
        .hover_fill(p.surface_3)
        .press_fill(p.surface_3)
        .on_press(move |ws: &mut Workspace| ws.open_note(id))
        .child(
            row()
                .w(24.0)
                .justify_center()
                .items_center()
                .child(icons::glyph_stroke(&icons::FILE, 18.0, p.ink, 1.6)),
        )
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
                        .font(mono(12.0, 400.0, 1.3))
                        .color(p.ink_faint)
                        .truncate(),
                ),
        )
        .child(
            text(data::time_ago(note.modified, now, true))
                .font(sans(12.0, 400.0, 1.3))
                .color(p.ink_faint),
        )
}

fn book_row(book: &BookFile) -> El {
    let p = theme::palette();
    let id = book.id;
    row()
        .key(format!("recent-book:{}", id.0))
        .w_full()
        .min_h(56.0)
        .items_center()
        .gap(14.0)
        .py(7.0)
        .px(ROW_BLEED)
        .radius(8.0)
        .cursor(Cursor::Pointer)
        .role("button")
        .label(book.shown_title().to_string())
        .focusable(true)
        .fill(Color::TRANSPARENT)
        .hover_fill(p.surface_3)
        .press_fill(p.surface_3)
        .on_press_tx(move |ws: &mut Workspace, tx| {
            tx.instant();
            ws.open_book(id);
            tx.wake_after(std::time::Duration::from_millis(16));
        })
        .child(covers::list_cover(book))
        .child(
            col()
                .grow(1.0)
                .shrink()
                .min_w(0.0)
                .gap(2.0)
                .child(
                    text(book.shown_title())
                        .font(sans(13.5, 500.0, 1.35))
                        .color(p.ink)
                        .truncate(),
                )
                .child(
                    text(book.data.authors.as_str())
                        .font(sans(12.5, 400.0, 1.35))
                        .color(p.ink_faint)
                        .truncate(),
                ),
        )
        .child(
            col()
                .w(64.0)
                .items_end()
                .gap(6.0)
                .child(
                    text(data::percent_text(book.data.progress))
                        .font(mono(12.0, 400.0, 1.3))
                        .color(p.ink_faint),
                )
                .child(
                    row()
                        .w(64.0)
                        .child(progress_bar(book.data.progress, 2.0, p.surface_7, p.ink_muted)),
                ),
        )
}

fn recent_list(title: &str, rows: Vec<El>) -> El {
    let mut column = col().w_full().min_w(0.0).child(
        el().pt(0.0)
            .px(ROW_BLEED)
            .pb(8.0)
            .child(section_title(title)),
    );
    for r in rows {
        column = column.child(r);
    }
    column
}

fn empty_home() -> El {
    let p = theme::palette();
    col()
        .key("home")
        .grow(1.0)
        .w_full()
        .h_full()
        .center()
        .gap(16.0)
        .child(
            text("Nothing here yet")
                .font(sans(15.0, 400.0, 1.4))
                .color(p.ink_faint),
        )
        .child(
            row()
                .gap(8.0)
                .child(page_button(
                    "empty-new-note",
                    &icons::PLUS,
                    "New note",
                    |ws, tx| {
                        ws.new_note("Untitled", "");
                        crate::ui::editor::apply_pending_focus(ws, tx);
                    },
                ))
                .child(page_button(
                    "empty-add-books",
                    &icons::BOOK,
                    "Add books…",
                    |ws, tx| crate::ui::sidebar::trigger_add_books(String::new(), ws, tx),
                )),
        )
}

fn time_art(tod: TimeOfDay) -> El {
    let (w, h) = tod.art_size();
    row()
        .pin(Some(0.0), Some(0.0), Some(0.0), None)
        .justify_end()
        .items_start()
        .a11y_hidden()
        .child(
            el().size(w, h)
                .pixels(tod.art_pixels())
                .opacity(HOME_ART_OPACITY),
        )
}

pub fn home_page(ws: &Workspace) -> El {
    if ws.notes.is_empty() && ws.books.is_empty() {
        return empty_home();
    }

    let p = theme::palette();
    let now = ws.now_unix();
    let tod = TimeOfDay::from_hour(ws.current_hour());
    let last = ws.continue_tab();
    let notes = ws.recent_notes();
    let books = ws.recent_books();

    let mut sections = col()
        .w_full()
        .max_w(PAGE_WIDTH)
        .pt(56.0)
        .px(PAGE_GAP - ROW_BLEED)
        .pb(64.0)
        .gap(PAGE_GAP)
        .child(
            el().px(ROW_BLEED).child(
                text(tod.greeting())
                    .font(sans(30.0, 600.0, 1.15))
                    .color(p.ink_strong),
            ),
        );

    if let Some(tab) = last
        && let Some(block) = continue_section(ws, tab, now)
    {
        sections = sections.child(block);
    }

    if !notes.is_empty() || !books.is_empty() {
        let mut grid = el()
            .w_full()
            .auto_fit_columns(LIST_BASIS + 2.0 * ROW_BLEED)
            .gaps(PAGE_GAP, PAGE_GAP - 2.0 * ROW_BLEED)
            .items_start();
        if !notes.is_empty() {
            let rows = notes.into_iter().map(|n| note_row(n, now)).collect();
            grid = grid.child(recent_list("Recent notes", rows));
        }
        if !books.is_empty() {
            let rows = books.into_iter().map(book_row).collect();
            grid = grid.child(recent_list("Recent books", rows));
        }
        sections = sections.child(grid);
    }

    // TimeArt lies behind the sections and scrolls with the page.
    let page_stack = el()
        .w_full()
        .child(time_art(tod))
        .child(col().w_full().items_center().child(sections));

    col()
        .key("home")
        .grow(1.0)
        .min_h(0.0)
        .w_full()
        .scroll(ScrollSpec::default())
        .child(page_stack)
}
