//! Paginated EPUB reader state: section caching, word-wrapped page slicing,
//! 1- or 2-page spread layout, TOC/anchor navigation, and dark-mode image decoding.

use std::collections::HashMap;
use std::io::Cursor;
use std::time::{Duration, Instant};

use rune::Pixels;

use super::epub::{BlockKind, EpubBook, FlowBlock, SectionFlow, TocEntry, split_href};
use crate::data::{BookSize, BookSpacing, BookWidth, Settings};

pub const PAGE_TOP: f32 = 56.0;
pub const PAGE_BOTTOM: f32 = 40.0;
pub const SPREAD_GAP: f32 = 64.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ReaderLayoutSettings {
    pub font_size: f32,
    pub line_height: f32,
    pub page_width: f32,
    pub side_margin: f32,
}

impl ReaderLayoutSettings {
    pub fn from_settings(s: &Settings) -> Self {
        let font_size = match s.book_size {
            BookSize::Small => 15.0,
            BookSize::Medium => 17.0,
            BookSize::Large => 19.0,
        };
        let (page_width, side_margin) = match s.book_width {
            BookWidth::Narrow => (600.0, 96.0),
            BookWidth::Normal => (680.0, 64.0),
            BookWidth::Wide => (800.0, 32.0),
        };
        let line_height = match s.book_spacing {
            BookSpacing::Tight => 1.5,
            BookSpacing::Normal => 1.7,
            BookSpacing::Loose => 1.9,
        };
        Self {
            font_size,
            line_height,
            page_width,
            side_margin,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Position {
    pub section: usize,
    pub offset: usize,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BookSelection {
    pub section: usize,
    pub first: usize,
    pub stop: usize,
    pub words: String,
}

#[derive(Clone, Debug)]
pub struct PageSlice {
    pub block_idx: usize,
    /// Byte range within `block.text` (always on UTF-8 char boundaries).
    pub text_start: usize,
    pub text_end: usize,
    pub is_first: bool,
    pub is_last: bool,
}

#[derive(Clone, Debug)]
pub struct BookPage {
    pub slices: Vec<PageSlice>,
    pub start_offset: usize,
}

#[derive(Clone, Debug)]
pub struct FlatTocEntry {
    pub title: String,
    pub target: String,
    pub depth: usize,
    pub section: Option<usize>,
}

pub fn flatten_toc(
    book: &EpubBook,
    entries: &[TocEntry],
    depth: usize,
    out: &mut Vec<FlatTocEntry>,
) {
    for entry in entries {
        out.push(FlatTocEntry {
            title: entry.title.clone(),
            section: book.section_of(&entry.target),
            target: entry.target.clone(),
            depth,
        });
        flatten_toc(book, &entry.children, depth + 1, out);
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct LayoutKey {
    settings: ReaderLayoutSettings,
    page_w: i32,
    page_h: i32,
    spread: usize,
}

type DecodedImage = (Pixels, f32, f32);

pub struct BookReader {
    pub book: EpubBook,
    pub position: Position,
    pub selection: Option<BookSelection>,
    pub settings: ReaderLayoutSettings,
    pub page_w: f32,
    pub page_h: f32,
    pub spread: usize,
    pub flat_toc: Vec<FlatTocEntry>,
    layout_key: Option<LayoutKey>,
    flows: Vec<Option<SectionFlow>>,
    anchors: Vec<Option<HashMap<String, usize>>>,
    pages: Vec<Option<Vec<BookPage>>>,
    page_counts: Vec<Option<usize>>,
    page_starts: Vec<Vec<usize>>,
    image_dims: HashMap<String, Option<(f32, f32)>>,
    images: HashMap<String, (Option<DecodedImage>, usize)>,
}

impl BookReader {
    pub fn new(book: EpubBook, settings: ReaderLayoutSettings) -> Self {
        let n = book.sections.len();
        let mut flat_toc = Vec::new();
        flatten_toc(&book, &book.toc, 0, &mut flat_toc);
        Self {
            book,
            position: Position::default(),
            selection: None,
            settings,
            page_w: settings.page_width,
            page_h: 620.0,
            spread: 1,
            flat_toc,
            layout_key: None,
            flows: vec![None; n],
            anchors: vec![None; n],
            pages: vec![None; n],
            page_counts: vec![None; n],
            page_starts: vec![Vec::new(); n],
            image_dims: HashMap::new(),
            images: HashMap::new(),
        }
    }

    pub fn sync_viewport(
        &mut self,
        viewport_w: f32,
        viewport_h: f32,
        settings: ReaderLayoutSettings,
    ) {
        let vw = viewport_w.max(320.0);
        let vh = viewport_h.max(240.0);
        let min_double = 2.0 * settings.page_width + SPREAD_GAP + 2.0 * settings.side_margin;
        let spread = if vw >= min_double { 2 } else { 1 };
        let avail_w = if spread == 2 {
            ((vw - 2.0 * settings.side_margin - SPREAD_GAP) * 0.5).min(settings.page_width)
        } else {
            (vw - 2.0 * settings.side_margin)
                .max(240.0)
                .min(settings.page_width)
        };
        let avail_h = (vh - PAGE_TOP - PAGE_BOTTOM).max(160.0);

        let key = LayoutKey {
            settings,
            page_w: avail_w.round() as i32,
            page_h: avail_h.round() as i32,
            spread,
        };
        self.settings = settings;
        self.page_w = avail_w;
        self.page_h = avail_h;
        self.spread = spread;

        if self.layout_key != Some(key) {
            self.layout_key = Some(key);
            self.pages.fill(None);
            self.page_counts.fill(None);
            for starts in &mut self.page_starts {
                starts.clear();
            }
        }
    }

    pub fn ensure_flow(&mut self, section: usize) -> &SectionFlow {
        if section < self.flows.len() && self.flows[section].is_none() {
            let flow = self.book.read_section(section);
            if self.anchors[section].is_none() {
                self.anchors[section] = Some(flow.anchors.clone());
            }
            self.flows[section] = Some(flow);
        }
        self.flows
            .get(section)
            .and_then(|s| s.as_ref())
            .expect("valid section index")
    }

    fn anchor_offset(&mut self, section: usize, frag: &str) -> usize {
        if section >= self.anchors.len() {
            return 0;
        }
        if self.anchors[section].is_none() {
            let _ = self.ensure_flow(section);
        }
        self.anchors[section]
            .as_ref()
            .and_then(|m| m.get(frag).copied())
            .unwrap_or(0)
    }

    /// Reads image `(width, height)` from header bytes only without decoding pixels.
    pub fn image_dimensions(&mut self, href: &str) -> Option<(f32, f32)> {
        if let Some(&cached) = self.image_dims.get(href) {
            return cached;
        }
        let dims = self.book.read_head(href, 64 * 1024).and_then(|bytes| {
            let reader = image::ImageReader::new(Cursor::new(&bytes))
                .with_guessed_format()
                .ok()?;
            let (w, h) = reader.into_dimensions().ok()?;
            if w == 0 || h == 0 {
                None
            } else {
                Some((w as f32, h as f32))
            }
        });
        self.image_dims.insert(href.to_string(), dims);
        dims
    }

    /// Lazily decodes full RGBA pixels only for images rendered on the currently visible pages.
    pub fn image_pixels(&mut self, href: &str) -> Option<(Pixels, f32, f32)> {
        let cur_sec = self.position.section;
        if let Some((cached, sec)) = self.images.get_mut(href) {
            *sec = cur_sec;
            return cached.clone();
        }
        let decoded = self.book.read_bytes(href).and_then(|bytes| {
            let img = image::load_from_memory(&bytes).ok()?;
            let mut rgba = img.to_rgba8();
            let (w, h) = rgba.dimensions();
            if w == 0 || h == 0 {
                return None;
            }
            invert_dark_line_art(rgba.as_mut());
            let pixels = Pixels::new();
            pixels.set(w, h, rgba.into_raw());
            Some((pixels, w as f32, h as f32))
        });
        if let Some((_, w, h)) = &decoded {
            self.image_dims.insert(href.to_string(), Some((*w, *h)));
        }
        self.images
            .insert(href.to_string(), (decoded.clone(), cur_sec));
        decoded
    }

    fn paginate_section(&mut self, section: usize) -> Vec<BookPage> {
        if self.flows[section].is_none() {
            let flow = self.book.read_section(section);
            if self.anchors[section].is_none() {
                self.anchors[section] = Some(flow.anchors.clone());
            }
            self.flows[section] = Some(flow);
        }
        let image_hrefs: Vec<String> = self.flows[section]
            .as_ref()
            .map(|f| {
                f.blocks
                    .iter()
                    .filter_map(|b| match &b.kind {
                        BlockKind::Image { href, .. } => Some(href.clone()),
                        _ => None,
                    })
                    .collect()
            })
            .unwrap_or_default();
        let mut img_sizes = HashMap::new();
        for href in image_hrefs {
            if let Some((w, h)) = self.image_dimensions(&href) {
                img_sizes.insert(href, (w, h));
            }
        }
        let flow = self.flows[section].as_ref().expect("section flow");
        let built = paginate_flow(flow, self.settings, self.page_w, self.page_h, &img_sizes);
        self.page_counts[section] = Some(built.len());
        self.page_starts[section] = built.iter().map(|p| p.start_offset).collect();
        built
    }

    fn ensure_pages(&mut self, section: usize) {
        if section >= self.pages.len() || self.pages[section].is_some() {
            return;
        }
        let built = self.paginate_section(section);
        self.pages[section] = Some(built);
    }

    fn trim_distant(&mut self) {
        let here = self.position.section;
        for sec in 0..self.flows.len() {
            if sec.abs_diff(here) > 1 && self.page_counts[sec].is_some() {
                self.flows[sec] = None;
                self.pages[sec] = None;
            }
        }
        if self.images.len() > 24 {
            self.images.retain(|_, (_, sec)| sec.abs_diff(here) <= 1);
        }
    }

    fn page_index_in(&mut self, section: usize, offset: usize) -> usize {
        self.ensure_pages(section);
        let starts = &self.page_starts[section];
        if starts.is_empty() {
            return 0;
        }
        let pos = starts.partition_point(|&s| s <= offset);
        pos.saturating_sub(1).min(starts.len() - 1)
    }

    fn first_shown_index(&mut self) -> usize {
        let idx = self.page_index_in(self.position.section, self.position.offset);
        let spread = self.spread.max(1);
        idx - (idx % spread)
    }

    /// Returns the page indices (1 or 2) currently displayed in `self.position.section`.
    pub fn shown_page_indices(&mut self) -> Vec<usize> {
        if self.book.sections.is_empty() {
            return Vec::new();
        }
        let sec = self.position.section.min(self.book.sections.len() - 1);
        self.position.section = sec;
        self.ensure_pages(sec);
        let first = self.first_shown_index();
        let count = self.pages[sec].as_ref().map_or(0, Vec::len);
        let mut out = Vec::new();
        for k in 0..self.spread.max(1) {
            if first + k < count {
                out.push(first + k);
            }
        }
        self.trim_distant();
        out
    }

    pub fn page(&self, section: usize, page_idx: usize) -> Option<&BookPage> {
        self.pages.get(section)?.as_ref()?.get(page_idx)
    }

    pub fn next(&mut self) -> bool {
        if self.book.sections.is_empty() {
            return false;
        }
        let sec = self.position.section;
        self.ensure_pages(sec);
        let first = self.first_shown_index();
        let next_idx = first + self.spread.max(1);
        if let Some(page) = self.pages[sec].as_ref().and_then(|p| p.get(next_idx)) {
            self.position.offset = page.start_offset;
            self.selection = None;
            return true;
        }
        if sec + 1 < self.book.sections.len() {
            self.position = Position {
                section: sec + 1,
                offset: 0,
            };
            self.selection = None;
            return true;
        }
        false
    }

    pub fn previous(&mut self) -> bool {
        if self.book.sections.is_empty() {
            return false;
        }
        let sec = self.position.section;
        self.ensure_pages(sec);
        let first = self.first_shown_index();
        let spread = self.spread.max(1);
        if first >= spread {
            let prev_idx = first - spread;
            if let Some(page) = self.pages[sec].as_ref().and_then(|p| p.get(prev_idx)) {
                self.position.offset = page.start_offset;
                self.selection = None;
                return true;
            }
        }
        if sec > 0 {
            let prev_sec = sec - 1;
            self.ensure_pages(prev_sec);
            let count = self.pages[prev_sec].as_ref().map_or(1, Vec::len);
            let last = count.saturating_sub(1);
            let start_idx = last - (last % spread);
            let start_offset = self.pages[prev_sec]
                .as_ref()
                .and_then(|p| p.get(start_idx))
                .map_or(0, |p| p.start_offset);
            self.position = Position {
                section: prev_sec,
                offset: start_offset,
            };
            self.selection = None;
            return true;
        }
        false
    }

    pub fn at_start(&mut self) -> bool {
        if self.position.section > 0 {
            return false;
        }
        self.first_shown_index() == 0
    }

    pub fn at_end(&mut self) -> bool {
        if self.book.sections.is_empty() {
            return true;
        }
        if self.position.section + 1 < self.book.sections.len() {
            return false;
        }
        let sec = self.position.section;
        self.ensure_pages(sec);
        let count = self.pages[sec].as_ref().map_or(0, Vec::len);
        self.first_shown_index() + self.spread.max(1) >= count
    }

    pub fn position_of(&mut self, target: &str) -> Option<Position> {
        let sec = self.book.section_of(target)?;
        let (_, frag) = split_href(target);
        if frag.is_empty() {
            return Some(Position {
                section: sec,
                offset: 0,
            });
        }
        let offset = self.anchor_offset(sec, frag);
        Some(Position {
            section: sec,
            offset,
        })
    }

    pub fn go(&mut self, target: &str) -> bool {
        let Some(pos) = self.position_of(target) else {
            return false;
        };
        self.position = pos;
        self.selection = None;
        true
    }

    pub fn go_to_position(&mut self, section: usize, offset: usize) {
        if section < self.book.sections.len() {
            self.position = Position { section, offset };
            self.selection = None;
        }
    }

    /// True while background page counting still has uncounted sections.
    pub fn has_pending_work(&self) -> bool {
        self.layout_key.is_some() && self.page_counts.iter().any(Option::is_none)
    }

    /// Incrementally counts uncounted sections within `budget` without blocking
    /// the UI thread. Returns `true` if any section was counted in this call.
    pub fn work_ahead(&mut self, budget: Duration) -> bool {
        if self.layout_key.is_none() {
            return false;
        }
        let start = Instant::now();
        let mut did_work = false;
        let here = self.position.section;
        while start.elapsed() < budget {
            let Some(sec) = self.page_counts.iter().position(Option::is_none) else {
                break;
            };
            let built = self.paginate_section(sec);
            if sec.abs_diff(here) <= 1 {
                self.pages[sec] = Some(built);
            } else {
                self.flows[sec] = None;
                self.pages[sec] = None;
            }
            did_work = true;
        }
        did_work
    }

    /// Non-blocking global page number of `pos` (1-based), or `0` if any section
    /// at or before `pos.section` has not been counted yet.
    pub fn known_page_of(&self, pos: Position) -> usize {
        if pos.section >= self.page_counts.len() {
            return 0;
        }
        let mut total = 0usize;
        for &count in self.page_counts.iter().take(pos.section) {
            let Some(c) = count else {
                return 0;
            };
            total += c;
        }
        if self.page_counts[pos.section].is_none() {
            return 0;
        }
        let starts = &self.page_starts[pos.section];
        if starts.is_empty() {
            return total + 1;
        }
        let idx = starts
            .partition_point(|&s| s <= pos.offset)
            .saturating_sub(1);
        total + idx + 1
    }

    /// Non-blocking page info `(current_page, total_pages, all_known)`.
    /// Only ensures the current section is paginated; never blocks on the whole book.
    pub fn page_info(&mut self) -> (usize, usize, bool) {
        if self.book.sections.is_empty() {
            return (0, 0, true);
        }
        let sec = self.position.section.min(self.book.sections.len() - 1);
        self.ensure_pages(sec);
        let all_known = self.page_counts.iter().all(Option::is_some);
        let total: usize = self.page_counts.iter().flatten().sum();
        let page = self.known_page_of(self.position);
        (page, total, all_known)
    }

    pub fn progress(&mut self) -> f64 {
        let total: usize = self.book.sections.iter().map(|s| s.size).sum();
        if total == 0 {
            return 0.0;
        }
        let sec = self.position.section.min(self.book.sections.len() - 1);
        let before: usize = self.book.sections[..sec].iter().map(|s| s.size).sum();
        let len = self.ensure_flow(sec).full_text.len().max(1);
        let frac = (self.position.offset.min(len) as f64) / (len as f64);
        let cur_size = self.book.sections[sec].size as f64;
        ((before as f64 + frac * cur_size) / total as f64).clamp(0.0, 1.0)
    }

    /// Index in `self.flat_toc` of the chapter active at `pos`. Only reads anchors
    /// for `pos.section` and the last TOC section before it (at most 2 sections).
    pub fn active_toc_index_at(&mut self, pos: Position) -> Option<usize> {
        let mut before: Option<usize> = None;
        for entry in &self.flat_toc {
            if let Some(sec) = entry.section
                && sec < pos.section
            {
                before = Some(before.map_or(sec, |b| b.max(sec)));
            }
        }
        let here = (pos.section, pos.offset);
        let mut best: Option<(usize, (usize, usize))> = None;
        let candidates: Vec<(usize, usize, String)> = self
            .flat_toc
            .iter()
            .enumerate()
            .filter_map(|(i, e)| {
                let sec = e.section?;
                if sec == pos.section || Some(sec) == before {
                    Some((i, sec, e.target.clone()))
                } else {
                    None
                }
            })
            .collect();
        for (i, sec, target) in candidates {
            let (_, frag) = split_href(&target);
            let offset = if frag.is_empty() {
                0
            } else {
                self.anchor_offset(sec, frag)
            };
            let at = (sec, offset);
            if at <= here && best.is_none_or(|(_, b)| at >= b) {
                best = Some((i, at));
            }
        }
        best.map(|(i, _)| i)
    }

    pub fn title_at(&mut self, pos: Position) -> String {
        self.active_toc_index_at(pos)
            .and_then(|i| self.flat_toc.get(i))
            .map(|e| e.title.clone())
            .unwrap_or_default()
    }

    pub fn chapter_title(&mut self) -> String {
        self.title_at(self.position)
    }

    /// Re-anchors a saved highlight if section offsets shifted slightly.
    pub fn anchor_highlight(
        &mut self,
        section: usize,
        first: usize,
        stop: usize,
        words: &str,
    ) -> (usize, usize) {
        let flow = self.ensure_flow(section);
        let text = &flow.full_text;
        if words.is_empty() {
            return (first.min(text.len()), stop.min(text.len()));
        }
        if stop <= text.len()
            && first <= stop
            && text.is_char_boundary(first)
            && text.is_char_boundary(stop)
            && &text[first..stop] == words
        {
            return (first, stop);
        }
        let mut best: Option<usize> = None;
        let mut search_from = 0usize;
        while let Some(rel) = text[search_from..].find(words) {
            let at = search_from + rel;
            if best.is_none_or(|b| at.abs_diff(first) < b.abs_diff(first)) {
                best = Some(at);
            }
            search_from = at + 1;
            while search_from < text.len() && !text.is_char_boundary(search_from) {
                search_from += 1;
            }
        }
        if let Some(at) = best {
            (at, at + words.len())
        } else {
            (first.min(text.len()), stop.min(text.len()))
        }
    }
}

pub fn heading_scale(level: u8) -> f32 {
    match level {
        1 => 1.55,
        2 => 1.32,
        3 => 1.15,
        _ => 1.04,
    }
}

fn block_font_metrics(block: &FlowBlock, settings: ReaderLayoutSettings) -> (f32, f32, bool) {
    match block.kind {
        BlockKind::Heading(level) => {
            let size = settings.font_size * heading_scale(level);
            (size, size * 1.28, false)
        }
        BlockKind::Code => {
            let size = (settings.font_size * 0.85).max(12.0);
            (size, size * 1.5, true)
        }
        _ => (
            settings.font_size,
            settings.font_size * settings.line_height,
            false,
        ),
    }
}

/// Estimates wrapped visual line breaks `(start, end)` within `text` for pagination.
fn wrap_text_lines(text: &str, width_pt: f32, font_size: f32, mono: bool) -> Vec<(usize, usize)> {
    if text.is_empty() {
        return Vec::new();
    }
    // Slightly conservative character width (0.53em for Inter Variable, 0.61em for mono)
    // so paginated pages never clip vertically at the bottom margin.
    let char_w = font_size * if mono { 0.61 } else { 0.53 };
    let max_cols = ((width_pt / char_w).floor() as usize).max(16);

    let mut lines = Vec::new();
    let mut seg_start = 0usize;
    for raw_line in text.split('\n') {
        let raw_end = seg_start + raw_line.len();
        if raw_line.is_empty() {
            lines.push((seg_start, seg_start));
        } else {
            let mut cur_start = seg_start;
            let mut cur_cols = 0usize;
            let mut last_space: Option<usize> = None;
            let mut i = seg_start;
            for ch in raw_line.chars() {
                let len = ch.len_utf8();
                let w = if ch == '\t' {
                    4
                } else if ch.is_ascii() {
                    1
                } else {
                    2
                };
                if cur_cols + w > max_cols && i > cur_start {
                    let split = last_space.filter(|&sp| sp > cur_start).unwrap_or(i);
                    lines.push((cur_start, split));
                    let next_start = if split < raw_end && text.as_bytes()[split] == b' ' {
                        split + 1
                    } else {
                        split
                    };
                    cur_start = next_start;
                    cur_cols = text[cur_start..i + len].chars().count();
                    last_space = None;
                } else {
                    cur_cols += w;
                }
                if ch == ' ' {
                    last_space = Some(i);
                }
                i += len;
            }
            if cur_start <= raw_end {
                lines.push((cur_start, raw_end));
            }
        }
        seg_start = raw_end + 1;
    }
    lines
}

fn paginate_flow(
    flow: &SectionFlow,
    settings: ReaderLayoutSettings,
    page_w: f32,
    page_h: f32,
    img_sizes: &HashMap<String, (f32, f32)>,
) -> Vec<BookPage> {
    if flow.blocks.is_empty() {
        return vec![BookPage {
            slices: Vec::new(),
            start_offset: 0,
        }];
    }

    let mut pages: Vec<BookPage> = Vec::new();
    let mut cur_slices: Vec<PageSlice> = Vec::new();
    let mut cur_y = 0.0_f32;
    let mut cur_start = flow.blocks[0].byte_start;

    let flush = |pages: &mut Vec<BookPage>,
                 cur_slices: &mut Vec<PageSlice>,
                 cur_y: &mut f32,
                 cur_start: &mut usize,
                 next_start: usize| {
        if !cur_slices.is_empty() {
            pages.push(BookPage {
                slices: std::mem::take(cur_slices),
                start_offset: *cur_start,
            });
            *cur_y = 0.0;
            *cur_start = next_start;
        }
    };

    for (idx, block) in flow.blocks.iter().enumerate() {
        let above = if cur_slices.is_empty() {
            0.0
        } else {
            block.above_em * settings.font_size
        };
        let below = block.below_em * settings.font_size;

        match &block.kind {
            BlockKind::Rule => {
                let h = above + 2.0 + below;
                if !cur_slices.is_empty() && cur_y + h > page_h {
                    flush(&mut pages, &mut cur_slices, &mut cur_y, &mut cur_start, block.byte_start);
                }
                if cur_slices.is_empty() {
                    cur_start = block.byte_start;
                }
                cur_slices.push(PageSlice {
                    block_idx: idx,
                    text_start: 0,
                    text_end: 0,
                    is_first: true,
                    is_last: true,
                });
                cur_y += h;
            }
            BlockKind::Image { href, .. } => {
                let (iw, ih) = img_sizes.get(href).copied().unwrap_or((360.0, 240.0));
                let max_h = (page_h * 0.72).max(120.0);
                let scale = (page_w / iw.max(1.0)).min(max_h / ih.max(1.0)).min(1.0);
                let drawn_h = ih * scale;
                let h = above + drawn_h + below;
                if !cur_slices.is_empty() && cur_y + h > page_h {
                    flush(&mut pages, &mut cur_slices, &mut cur_y, &mut cur_start, block.byte_start);
                }
                if cur_slices.is_empty() {
                    cur_start = block.byte_start;
                }
                cur_slices.push(PageSlice {
                    block_idx: idx,
                    text_start: 0,
                    text_end: 0,
                    is_first: true,
                    is_last: true,
                });
                cur_y += h;
            }
            _ => {
                let indent_px = block.indent_em * settings.font_size;
                let text_w = (page_w - indent_px).max(120.0);
                let (font_size, line_h, mono) = block_font_metrics(block, settings);
                let wrapped = wrap_text_lines(&block.text, text_w, font_size, mono);
                if wrapped.is_empty() {
                    continue;
                }
                let total_h = wrapped.len() as f32 * line_h;
                let keep_extra = if block.keep_with_next {
                    line_h * 2.0
                } else {
                    0.0
                };
                if !cur_slices.is_empty() && cur_y + above + total_h + keep_extra <= page_h {
                    cur_slices.push(PageSlice {
                        block_idx: idx,
                        text_start: 0,
                        text_end: block.text.len(),
                        is_first: true,
                        is_last: true,
                    });
                    cur_y += above + total_h + below;
                    continue;
                }
                if !cur_slices.is_empty()
                    && (block.keep_with_next || cur_y + above + line_h * 2.0 > page_h)
                {
                    flush(&mut pages, &mut cur_slices, &mut cur_y, &mut cur_start, block.byte_start);
                }

                // Split long paragraphs cleanly across pages on wrapped line boundaries.
                let mut line_i = 0usize;
                while line_i < wrapped.len() {
                    let top_pad = if cur_slices.is_empty() {
                        0.0
                    } else if line_i == 0 {
                        block.above_em * settings.font_size
                    } else {
                        0.0
                    };
                    let room = (page_h - cur_y - top_pad).max(line_h);
                    let fit = ((room / line_h).floor() as usize).max(1);
                    let end_line = (line_i + fit).min(wrapped.len());
                    let text_start = wrapped[line_i].0;
                    let text_end = wrapped[end_line - 1].1;
                    if cur_slices.is_empty() {
                        cur_start = block.byte_start + text_start;
                    }
                    let is_first = line_i == 0;
                    let is_last = end_line == wrapped.len();
                    cur_slices.push(PageSlice {
                        block_idx: idx,
                        text_start,
                        text_end,
                        is_first,
                        is_last,
                    });
                    cur_y += top_pad
                        + (end_line - line_i) as f32 * line_h
                        + if is_last { below } else { 0.0 };
                    line_i = end_line;
                    if line_i < wrapped.len() {
                        let next_off = block.byte_start + wrapped[line_i].0;
                        flush(&mut pages, &mut cur_slices, &mut cur_y, &mut cur_start, next_off);
                    }
                }
            }
        }
    }

    if !cur_slices.is_empty() {
        pages.push(BookPage {
            slices: cur_slices,
            start_offset: cur_start,
        });
    }
    if pages.is_empty() {
        pages.push(BookPage {
            slices: Vec::new(),
            start_offset: 0,
        });
    }
    pages
}

/// Inverts dark ink on transparent background (common EPUB woodcuts/line drawings)
/// into light ink so they stay legible on Azoth's dark ground.
fn invert_dark_line_art(rgba: &mut [u8]) {
    let pixel_count = rgba.len() / 4;
    if pixel_count == 0 {
        return;
    }
    let step = (pixel_count / 4096).max(1);
    let mut sampled = 0usize;
    let mut clear = 0usize;
    let mut opaque = 0usize;
    let mut dark = 0usize;
    let mut i = 0;
    while i < pixel_count {
        let base = i * 4;
        let a = rgba[base + 3];
        sampled += 1;
        if a < 32 {
            clear += 1;
        } else {
            opaque += 1;
            let luma = 0.299 * rgba[base] as f32
                + 0.587 * rgba[base + 1] as f32
                + 0.114 * rgba[base + 2] as f32;
            if luma < 64.0 {
                dark += 1;
            }
        }
        i += step;
    }
    if sampled == 0 || opaque == 0 {
        return;
    }
    if (clear as f32 / sampled as f32) > 0.2 && (dark as f32 / opaque as f32) > 0.75 {
        for px in rgba.as_chunks_mut::<4>().0 {
            px[0] = 255 - px[0];
            px[1] = 255 - px[1];
            px[2] = 255 - px[2];
        }
    }
}
