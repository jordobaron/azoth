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
