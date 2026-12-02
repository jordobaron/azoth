//! The Azoth icons: round strokes on a 24 px grid.

#![allow(dead_code)]

use rune::{Color, El, Icon, icon};

macro_rules! stroke_icon {
    ($name:ident, $slug:literal, $body:literal) => {
        pub static $name: Icon = Icon {
            name: $slug,
            view: 24.0,
            body: concat!(
                r#"<g fill="none" stroke="currentColor" stroke-width="1" stroke-linecap="round" stroke-linejoin="round">"#,
                $body,
                r#"</g>"#,
            ),
        };
    };
}

stroke_icon!(PLUS, "plus", r#"<path d="M12 5v14M5 12h14"/>"#);
stroke_icon!(
    SEARCH,
    "search",
    r#"<circle cx="11" cy="11" r="6"/><path d="M20 20l-4.5-4.5"/>"#
);
stroke_icon!(
    FOLDER,
    "folder",
    r#"<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>"#
);
stroke_icon!(
    SETTINGS,
    "settings",
    r#"<path d="M4 7h10M18 7h2M4 17h4M12 17h8"/><circle cx="16" cy="7" r="2"/><circle cx="10" cy="17" r="2"/>"#
);
stroke_icon!(CLOSE, "close", r#"<path d="M6 6l12 12M18 6L6 18"/>"#);
stroke_icon!(CHECK, "check", r#"<path d="M5 12l5 5 9-10"/>"#);
stroke_icon!(CHEVRON_DOWN, "chevron-down", r#"<path d="M6 9l6 6 6-6"/>"#);
stroke_icon!(CHEVRON_UP, "chevron-up", r#"<path d="M6 15l6-6 6 6"/>"#);
stroke_icon!(CHEVRON_RIGHT, "chevron-right", r#"<path d="M9 6l6 6-6 6"/>"#);
stroke_icon!(CHEVRON_LEFT, "chevron-left", r#"<path d="M15 6l-6 6 6 6"/>"#);
stroke_icon!(
    PENCIL,
    "pencil",
    r#"<path d="M4 20h4L18.5 9.5a2.8 2.8 0 0 0-4-4L4 16z"/><path d="M13.5 6.5l4 4"/>"#
);
stroke_icon!(
    TRASH,
    "trash",
    r#"<path d="M3 6h18M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/><path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>"#
);
stroke_icon!(
    FILE,
    "file",
    r#"<path d="M6 3h9l4 4v14H6z"/><path d="M15 3v4h4"/>"#
);
stroke_icon!(
    FILE_PLUS,
    "file-plus",
    r#"<path d="M6 3h9l4 4v14H6z"/><path d="M15 3v4h4"/><path d="M12.5 11v6M9.5 14h6"/>"#
);
stroke_icon!(
    FOLDER_PLUS,
    "folder-plus",
    r#"<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><path d="M12 10.5v5M9.5 13h5"/>"#
);
stroke_icon!(
    BOOK,
    "book",
    r#"<path d="M5 4.5A1.5 1.5 0 0 1 6.5 3H19v15H6.5A1.5 1.5 0 0 0 5 19.5z"/><path d="M5 19.5A1.5 1.5 0 0 0 6.5 21H19v-3"/>"#
);
stroke_icon!(
    LIST,
    "list",
    r#"<path d="M9 6h11M9 12h11M9 18h11M4.5 6h.01M4.5 12h.01M4.5 18h.01"/>"#
);
stroke_icon!(
    PEN,
    "pen",
    r#"<path d="M12 20h9M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4z"/>"#
);

/// Small icons get thicker strokes so they stay legible.
pub fn default_stroke(size: f32) -> f32 {
    if size <= 12.0 {
        2.2
    } else if size <= 16.0 {
        1.8
    } else {
        1.6
    }
}

/// Builds an Azoth stroked icon at `size` points in `color`.
pub fn glyph(ic: &'static Icon, size: f32, color: Color) -> El {
    glyph_stroke(ic, size, color, default_stroke(size))
}

/// Builds an Azoth stroked icon with an explicit 24 px grid stroke width.
pub fn glyph_stroke(ic: &'static Icon, size: f32, color: Color, stroke: f32) -> El {
    icon(ic, size).color(color).icon_stroke_scale(stroke)
}
