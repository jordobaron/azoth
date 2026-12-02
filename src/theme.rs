//! The look of Azoth, from its design system: dark grounds, warm grey ink,
//! and one gilt accent. The fonts are embedded from `assets/fonts`.

use std::sync::OnceLock;

use rune::color::srgb_decode;
use rune::{Color, Family, Shadow, TextShadow, TextStyle};

/// Bundled font files passed to `AppSpec::fonts`.
pub const FONTS: &[&[u8]] = &[
    include_bytes!("../assets/fonts/InterVariable.ttf"),
    include_bytes!("../assets/fonts/InterVariable-Italic.ttf"),
    include_bytes!("../assets/fonts/JetBrainsMono[wght].ttf"),
    include_bytes!("../assets/fonts/GrenzeGotisch[wght].ttf"),
];

/// Primary sans and mono font stacks for `AppSpec::families`.
pub const FAMILIES: (&str, &str) = ("Inter Variable, Inter", "JetBrains Mono");

/// Display font family for the Azoth wordmark.
pub const DISPLAY_FONT: Family = Family::Named("Grenze Gotisch");

pub const WINDOW_SIZE: (f32, f32) = (1280.0, 820.0);
pub const MIN_WINDOW_SIZE: (f32, f32) = (720.0, 480.0);

pub const SIDEBAR_WIDTH: f32 = 300.0;
pub const TOP_ART_HEIGHT: f32 = 80.0;
pub const BOTTOM_ART_HEIGHT: f32 = 160.0;
pub const HOME_ART_OPACITY: f32 = 0.45;
pub const SIDEBAR_ART_OPACITY: f32 = 0.8;

#[allow(dead_code)]
#[derive(Clone, Copy, Debug)]
pub struct Palette {
    pub bg_sunken: Color,
    pub bg_base: Color,
    pub bg_panel: Color,
    pub bg_field: Color,
    pub surface_1: Color,
    pub surface_3: Color,
    pub surface_4: Color,
    pub surface_5: Color,
    pub surface_6: Color,
    pub surface_7: Color,
    pub surface_button: Color,
    pub surface_active: Color,
    pub surface_option: Color,
    pub line_faint: Color,
    pub line: Color,
    pub line_edge: Color,
    pub line_card: Color,
    pub line_soft: Color,
    pub line_raised: Color,
    pub line_strong: Color,
    pub line_popover: Color,
    pub line_control: Color,
    pub ink_strong: Color,
    pub ink: Color,
    pub ink_soft: Color,
    pub ink_muted: Color,
    pub ink_quiet: Color,
    pub ink_subtle: Color,
    pub ink_faint: Color,
    pub ink_gutter: Color,
    pub gilt: Color,
    pub madder: Color,
    pub sage: Color,
    pub steel: Color,
    pub on_accent: Color,
    pub diff_add: Color,
    pub thread_hover: Color,
    pub thread_selected: Color,
    pub thread_selected_hover: Color,
}

#[inline]
pub fn hex(s: &str) -> Color {
    rune::color::hex(s).unwrap_or(Color::TRANSPARENT)
}

#[inline]
pub fn rgba(r: u8, g: u8, b: u8, a: f32) -> Color {
    Color {
        r: srgb_decode(r as f32 / 255.0),
        g: srgb_decode(g as f32 / 255.0),
        b: srgb_decode(b as f32 / 255.0),
        a,
    }
}

pub fn palette() -> &'static Palette {
    static PALETTE: OnceLock<Palette> = OnceLock::new();
    PALETTE.get_or_init(|| Palette {
        bg_sunken: hex("#111111"),
        bg_base: hex("#161616"),
        bg_panel: hex("#131313"),
        bg_field: hex("#141414"),
        surface_1: hex("#1c1c1c"),
        surface_3: hex("#202020"),
        surface_4: hex("#222222"),
        surface_5: hex("#232323"),
        surface_6: hex("#262626"),
        surface_7: hex("#343434"),
        surface_button: hex("#282828"),
        surface_active: hex("#2c2c2c"),
        surface_option: hex("#2e2e2e"),
        line_faint: hex("#1f1f1f"),
        line: hex("#262626"),
        line_edge: hex("#242424"),
        line_card: hex("#2a2a2a"),
        line_soft: hex("#2e2e2e"),
        line_raised: hex("#2c2c2c"),
        line_strong: hex("#333333"),
        line_popover: hex("#363636"),
        line_control: hex("#343434"),
        ink_strong: hex("#f2f2f2"),
        ink: hex("#e6e6e6"),
        ink_soft: hex("#d4d4d4"),
        ink_muted: hex("#bdbdbd"),
        ink_quiet: hex("#a3a3a3"),
        ink_subtle: hex("#9a9a9a"),
        ink_faint: hex("#8a8a8a"),
        ink_gutter: hex("#808080"),
        gilt: hex("#c9a45c"),
        madder: hex("#c48a78"),
        sage: hex("#a9b388"),
        steel: hex("#8fa6b8"),
        on_accent: hex("#0a0a0a"),
        diff_add: hex("#8fbf9f"),
        thread_hover: rgba(48, 48, 48, 0.45),
        thread_selected: rgba(56, 56, 56, 0.6),
        thread_selected_hover: rgba(64, 64, 64, 0.66),
    })
}

pub fn popover_shadow() -> Shadow {
    Shadow {
        x: 0.0,
        y: 18.0,
        blur: 40.0,
        spread: 0.0,
        color: rgba(0, 0, 0, 0.6),
        inset: false,
    }
}

/// Text shadows that keep sidebar footer labels legible over the bottom halftone art.
pub fn art_text_shadows() -> [TextShadow; 2] {
    [
        TextShadow::new(0.0, 1.0, 2.0, rgba(0, 0, 0, 0.9)),
        TextShadow::new(0.0, 0.0, 6.0, rgba(0, 0, 0, 0.75)),
    ]
}

/// Sans text style with relative line height multiplier (e.g. `1.35`).
#[inline]
pub const fn sans(size: f32, weight: f32, line_height_mult: f32) -> TextStyle {
    TextStyle::new(size, weight).lh(size * line_height_mult)
}

/// Monospace text style with relative line height multiplier.
#[inline]
pub const fn mono(size: f32, weight: f32, line_height_mult: f32) -> TextStyle {
    TextStyle::new(size, weight).mono().lh(size * line_height_mult)
}

/// Display wordmark style (`Grenze Gotisch`).
#[inline]
pub const fn display(size: f32) -> TextStyle {
    TextStyle::new(size, 400.0).family(DISPLAY_FONT).lh(size)
}
