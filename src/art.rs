//! Embedded artwork for the sidebar (halftoned February plates from the
//! Très Riches Heures) and the Home page (morning, day, and evening).

use std::f64::consts::PI;
use std::sync::OnceLock;

use rune::Pixels;

const TOP_ART_BYTES: &[u8] = include_bytes!("../assets/limbourg-february-top.jpg");
const BOTTOM_ART_BYTES: &[u8] = include_bytes!("../assets/limbourg-february-bottom.jpg");
const MORNING_ART_BYTES: &[u8] = include_bytes!("../assets/home-morning.png");
const DAY_ART_BYTES: &[u8] = include_bytes!("../assets/home-day.png");
const EVENING_ART_BYTES: &[u8] = include_bytes!("../assets/home-evening.png");
const APP_ICON_BYTES: &[u8] = include_bytes!("../assets/icon.png");

#[derive(Clone, Copy, Debug)]
pub struct Halftone {
    pub cell: f32,
    pub paper: f32,
    pub ink: f32,
    pub gamma: f32,
    pub dot_scale: f32,
    pub brightness: f32,
}

const TOP_ART_HALFTONE: Halftone = Halftone {
    cell: 8.0,
    paper: 0.36,
    ink: 1.0,
    gamma: 1.0,
    dot_scale: 0.33,
    brightness: 1.0,
};

const BOTTOM_ART_HALFTONE: Halftone = Halftone {
    cell: 5.6,
    paper: 0.36,
    ink: 1.0,
    gamma: 1.0,
    dot_scale: 0.33,
    brightness: 1.0,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TimeOfDay {
    Morning,
    Day,
    Evening,
}

impl TimeOfDay {
    /// Morning starts at 3:00, day at 12:00, and evening at 18:00.
    pub fn from_hour(hour: u32) -> Self {
        match hour {
            3..=11 => Self::Morning,
            12..=17 => Self::Day,
            _ => Self::Evening,
        }
    }

    pub fn greeting(self) -> &'static str {
        match self {
            Self::Morning => "Good morrow.",
            Self::Day => "Good day.",
            Self::Evening => "A fair evening.",
        }
    }

    pub fn art_size(self) -> (f32, f32) {
        match self {
            Self::Morning => (390.0, 250.0),
            Self::Day => (270.0, 322.0),
            Self::Evening => (226.0, 261.0),
        }
    }

    pub fn art_pixels(self) -> &'static Pixels {
        match self {
            Self::Morning => morning_art(),
            Self::Day => day_art(),
            Self::Evening => evening_art(),
        }
    }
}

pub fn top_sidebar_art() -> &'static Pixels {
    static ART: OnceLock<Pixels> = OnceLock::new();
    ART.get_or_init(|| decode_halftone(TOP_ART_BYTES, TOP_ART_HALFTONE))
}

pub fn bottom_sidebar_art() -> &'static Pixels {
    static ART: OnceLock<Pixels> = OnceLock::new();
    ART.get_or_init(|| decode_halftone(BOTTOM_ART_BYTES, BOTTOM_ART_HALFTONE))
}

pub fn morning_art() -> &'static Pixels {
    static ART: OnceLock<Pixels> = OnceLock::new();
    ART.get_or_init(|| decode_plain(MORNING_ART_BYTES))
}

pub fn day_art() -> &'static Pixels {
    static ART: OnceLock<Pixels> = OnceLock::new();
    ART.get_or_init(|| decode_plain(DAY_ART_BYTES))
}

pub fn evening_art() -> &'static Pixels {
    static ART: OnceLock<Pixels> = OnceLock::new();
    ART.get_or_init(|| decode_plain(EVENING_ART_BYTES))
}

pub fn app_icon() -> &'static Pixels {
    static ICON: OnceLock<Pixels> = OnceLock::new();
    ICON.get_or_init(|| decode_plain(APP_ICON_BYTES))
}

/// High-DPI anti-aliased custom checkbox pixels (72×64, box in 0..64 with 8px right gap).
pub fn checkbox_pixels(checked: bool) -> &'static Pixels {
    static UNCHECKED: OnceLock<Pixels> = OnceLock::new();
    static CHECKED: OnceLock<Pixels> = OnceLock::new();
    if checked {
        CHECKED.get_or_init(|| render_checkbox(true))
    } else {
        UNCHECKED.get_or_init(|| render_checkbox(false))
    }
}

fn sdf_rounded_box(px: f32, py: f32, cx: f32, cy: f32, hx: f32, hy: f32, r: f32) -> f32 {
    let qx = (px - cx).abs() - hx + r;
    let qy = (py - cy).abs() - hy + r;
    qx.max(0.0).hypot(qy.max(0.0)) + qx.max(qy).min(0.0) - r
}

fn sdf_segment(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32) -> f32 {
    let pax = px - ax;
    let pay = py - ay;
    let bax = bx - ax;
    let bay = by - ay;
    let denom = bax * bax + bay * bay;
    let h = if denom > 0.0 {
        ((pax * bax + pay * bay) / denom).clamp(0.0, 1.0)
    } else {
        0.0
    };
    (pax - bax * h).hypot(pay - bay * h)
}

fn render_checkbox(checked: bool) -> Pixels {
    let w = 72usize;
    let h = 64usize;
    let mut rgba = vec![0u8; w * h * 4];
    // 64×64 square on the left, 8px clear gap on the right.
    let cx = 32.0_f32;
    let cy = 32.0_f32;
    let half = 28.0_f32;
    let radius = 13.0_f32;
    let stroke = 5.5_f32;

    for y in 0..h {
        let py = y as f32 + 0.5;
        for x in 0..w {
            let px = x as f32 + 0.5;
            let d = sdf_rounded_box(px, py, cx, cy, half, half, radius);
            let idx = (y * w + x) * 4;
            if checked {
                let box_alpha = (0.5 - d).clamp(0.0, 1.0);
                if box_alpha > 0.0 {
                    // Checkmark polyline: (18, 33) -> (28, 43) -> (47, 22)
                    let c1 = sdf_segment(px, py, 18.0, 33.0, 28.0, 43.0);
                    let c2 = sdf_segment(px, py, 28.0, 43.0, 47.0, 22.0);
                    let check_d = c1.min(c2) - 3.6;
                    let check_t = (0.5 - check_d).clamp(0.0, 1.0);
                    // Blend gilt (#c9a45c) with on_accent (#0a0a0a) where check passes.
                    let r = (201.0 * (1.0 - check_t) + 10.0 * check_t).round() as u8;
                    let g = (164.0 * (1.0 - check_t) + 10.0 * check_t).round() as u8;
                    let b = (92.0 * (1.0 - check_t) + 10.0 * check_t).round() as u8;
                    rgba[idx] = r;
                    rgba[idx + 1] = g;
                    rgba[idx + 2] = b;
                    rgba[idx + 3] = (box_alpha * 255.0).round() as u8;
                }
            } else {
                // Hollow rounded border in ink_subtle (#9a9a9a).
                let outer = (0.5 - d).clamp(0.0, 1.0);
                let inner = (0.5 - (d + stroke)).clamp(0.0, 1.0);
                let border_a = (outer - inner).clamp(0.0, 1.0);
                if border_a > 0.0 {
                    rgba[idx] = 154;
                    rgba[idx + 1] = 154;
                    rgba[idx + 2] = 154;
                    rgba[idx + 3] = (border_a * 255.0).round() as u8;
                }
            }
        }
    }

    let pixels = Pixels::new();
    pixels.set(w as u32, h as u32, rgba);
    pixels
}

fn decode_plain(bytes: &[u8]) -> Pixels {
    let pixels = Pixels::new();
    if let Ok(img) = image::load_from_memory(bytes) {
        let rgba = img.to_rgba8();
        let (w, h) = rgba.dimensions();
        pixels.set(w, h, rgba.into_raw());
    }
    pixels
}

fn decode_halftone(bytes: &[u8], settings: Halftone) -> Pixels {
    let pixels = Pixels::new();
    if let Ok(img) = image::load_from_memory(bytes) {
        let rgba = img.to_rgba8();
        let (w, h) = rgba.dimensions();
        let dotted = halftoned(w as usize, h as usize, rgba.as_raw(), settings);
        pixels.set(w, h, dotted);
    }
    pixels
}

fn luminance(color: [f64; 3]) -> f64 {
    0.2126 * color[0] + 0.7152 * color[1] + 0.0722 * color[2]
}

fn cell_tone(
    src: &[u8],
    width: usize,
    left: usize,
    top: usize,
    right: usize,
    bottom: usize,
) -> ([f64; 3], f64) {
    let mut sum = [0.0_f64; 4];
    for y in top..bottom {
        for x in left..right {
            let i = (y * width + x) * 4;
            let alpha = src[i + 3] as f64 / 255.0;
            sum[0] += (src[i] as f64 / 255.0) * alpha;
            sum[1] += (src[i + 1] as f64 / 255.0) * alpha;
            sum[2] += (src[i + 2] as f64 / 255.0) * alpha;
            sum[3] += alpha;
        }
    }
    if sum[3] <= 0.0 {
        return ([0.0; 3], 0.0);
    }
    let mean = [sum[0] / sum[3], sum[1] / sum[3], sum[2] / sum[3]];
    let area = ((right - left) * (bottom - top)) as f64;
    (mean, sum[3] / area)
}

fn dot_color(mean: [f64; 3], gamma: f32, brightness: f32) -> [u8; 3] {
    let mut color = mean;
    let most = color[0].max(color[1]).max(color[2]);
    if brightness > 0.0 && most > 0.0 {
        let scale = brightness as f64 / most;
        for c in &mut color {
            *c = (*c * scale).min(1.0);
        }
    }
    let inv_gamma = 1.0 / (gamma.max(0.01) as f64);
    [
        (color[0].powf(inv_gamma) * 255.0 + 0.5) as u8,
        (color[1].powf(inv_gamma) * 255.0 + 0.5) as u8,
        (color[2].powf(inv_gamma) * 255.0 + 0.5) as u8,
    ]
}

fn paint_dot(
    dst: &mut [u8],
    width: usize,
    height: usize,
    center: [f64; 2],
    radius: f64,
    color: [u8; 3],
    alpha: f64,
) {
    let [cx, cy] = center;
    let reach = radius.ceil() as isize + 1;
    let y0 = ((cy as isize) - reach).max(0) as usize;
    let y1 = ((cy as isize) + reach).min(height as isize - 1).max(0) as usize;
    let x0 = ((cx as isize) - reach).max(0) as usize;
    let x1 = ((cx as isize) + reach).min(width as isize - 1).max(0) as usize;

    for y in y0..=y1 {
        for x in x0..=x1 {
            let distance = (x as f64 + 0.5 - cx).hypot(y as f64 + 0.5 - cy);
            let shown = (radius - distance + 0.5).clamp(0.0, 1.0) * alpha;
            let i = (y * width + x) * 4;
            if shown <= dst[i + 3] as f64 / 255.0 {
                continue;
            }
            dst[i] = color[0];
            dst[i + 1] = color[1];
            dst[i + 2] = color[2];
            dst[i + 3] = (shown * 255.0 + 0.5) as u8;
        }
    }
}

/// Limnen's print-halftone dot filter: each cell becomes a soft-edged round dot
/// whose area tracks luminance between `paper` (no dot) and `ink` (full cell).
pub fn halftoned(width: usize, height: usize, src: &[u8], settings: Halftone) -> Vec<u8> {
    if settings.cell <= 0.0 || width == 0 || height == 0 {
        return src.to_vec();
    }
    let mut dst = vec![0_u8; width * height * 4];
    let cell = (settings.cell as f64).max(1.0);
    let cols = (width as f64 / cell).ceil() as usize;
    let rows = (height as f64 / cell).ceil() as usize;
    let paper = settings.paper as f64;
    let ink = settings.ink as f64;
    let dot_scale = settings.dot_scale as f64;

    for row in 0..rows {
        let top = (row as f64 * cell) as usize;
        let bottom = (((row + 1) as f64 * cell) as usize).min(height);
        for col in 0..cols {
            let left = (col as f64 * cell) as usize;
            let right = (((col + 1) as f64 * cell) as usize).min(width);
            let (mean, alpha) = cell_tone(src, width, left, top, right, bottom);
            if alpha <= 0.0 {
                continue;
            }
            let light = luminance(mean);
            let dark = if (paper - ink).abs() < f64::EPSILON {
                if light < paper { 1.0 } else { 0.0 }
            } else {
                ((paper - light) / (paper - ink)).clamp(0.0, 1.0)
            };
            let radius = (cell * (dark * dot_scale / PI).sqrt()).min(cell / 2.0);
            if radius <= 0.0 {
                continue;
            }
            let color = dot_color(mean, settings.gamma, settings.brightness);
            paint_dot(
                &mut dst,
                width,
                height,
                [(col as f64 + 0.5) * cell, (row as f64 + 0.5) * cell],
                radius,
                color,
                alpha,
            );
        }
    }
    dst
}
