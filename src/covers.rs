//! Typographic book covers. Each book keeps a deterministic muted tone and a
//! darker spine; in the tree and lists a gilt notched ribbon hangs over it.

use rune::{Color, El, Shape, canvas, col, el, row, text};

use crate::data::BookFile;
use crate::theme::{self, sans};

const COVER_TONES: [&str; 13] = [
    "#1f2a33", "#3a2620", "#262b1f", "#2c2a26", "#242424", "#2a2230", "#1e2a26", "#33261f",
    "#1d2530", "#2e2a20", "#2b2026", "#2a1c1c", "#222a2c",
];

fn fnv1a_u64(s: &str) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for &b in s.as_bytes() {
        hash ^= b as u64;
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

pub fn cover_color(book: &BookFile) -> Color {
    let seed = if !book.data.hash.is_empty() {
        book.data.hash.as_str()
    } else {
        book.key.as_str()
    };
    let idx = (fnv1a_u64(seed) as usize) % COVER_TONES.len();
    theme::hex(COVER_TONES[idx])
}

fn book_shape(book: &BookFile, width: f32, height: f32, corners: [f32; 4], spine: f32) -> El {
    row()
        .size(width, height)
        .corners(corners)
        .fill(cover_color(book))
        .border(1.0, theme::rgba(255, 255, 255, 0.14))
        .clip_rounded(corners[1])
        .child(
            el().w(spine)
                .h_full()
                .corners([corners[0], 0.0, 0.0, corners[3]])
                .fill(theme::rgba(0, 0, 0, 0.35)),
        )
}

fn ribbon(width: f32, height: f32, notch: f32) -> El {
    let p = theme::palette();
    let shape = Shape::new().fill(
        [
            [0.0, 0.0],
            [width, 0.0],
            [width, height],
            [width / 2.0, notch],
            [0.0, height],
        ],
        p.gilt,
    );
    canvas(shape).size(width, height)
}

/// 12×16 book for the sidebar tree, with a 3×19 gilt ribbon.
pub fn tree_cover(book: &BookFile) -> El {
    el().size(15.0, 19.0)
        .child(
            col()
                .pt(1.0)
                .pl(1.5)
                .child(book_shape(book, 12.0, 16.0, [1.5, 3.0, 3.0, 1.5], 2.0)),
        )
        .child(ribbon(3.0, 19.0, 17.1).absolute(4.5, 0.0))
}

/// 24×32 book for the Home recent-books list, with a 5×37 gilt ribbon inside a 24×42 box.
pub fn list_cover(book: &BookFile) -> El {
    el().size(24.0, 42.0)
        .child(
            col()
                .pt(5.0)
                .child(book_shape(book, 24.0, 32.0, [2.0, 4.0, 4.0, 2.0], 3.0)),
        )
        .child(ribbon(5.0, 37.0, 33.3).absolute(6.0, 5.0))
}

/// Large cover for the Continue reading card: title at top, authors at bottom, darker spine at left.
pub fn titled_cover(book: &BookFile, width: f32, height: f32, title_size: f32) -> El {
    let p = theme::palette();
    let spine = (width * 0.05).round();
    let pad_top = (width * 0.125).round();
    let pad_right = (width * 0.1).round();
    let pad_bottom = (width * 0.1).round();
    let pad_left = spine + (width * 0.09).round();

    el().size(width, height)
        .corners([3.0, 6.0, 6.0, 3.0])
        .fill(cover_color(book))
        .border(1.0, theme::rgba(255, 255, 255, 0.08))
        .child(
            el().w(spine)
                .h_full()
                .corners([3.0, 0.0, 0.0, 3.0])
                .fill(theme::rgba(0, 0, 0, 0.3))
                .pin(Some(0.0), Some(0.0), None, Some(0.0)),
        )
        .child(
            col()
                .w_full()
                .h_full()
                .justify_between()
                .pt(pad_top)
                .pr(pad_right)
                .pb(pad_bottom)
                .pl(pad_left)
                .child(
                    text(book.shown_title())
                        .font(sans(title_size, 600.0, 1.2))
                        .color(p.ink_strong)
                        .max_lines(6),
                )
                .child(
                    text(book.data.authors.as_str())
                        .font(sans((title_size * 0.71).round(), 500.0, 1.3))
                        .color(p.ink_soft)
                        .max_lines(3),
                ),
        )
}
