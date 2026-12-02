//! Turns the Markdown of a note into Rune `text_input` decorations (`Span`,
//! strikes, `LineFill`, and `Link`), hiding syntax away from the caret for
//! Obsidian-style live preview while keeping the underlying Markdown intact.

use std::cell::RefCell;

use rune::{Color, LineFill, Link, Mark, MarkRange, Span};
use rune_highlights::{Highlighter, Lang};

use crate::data::links::{TASK_SCHEME, WIKI_SCHEME};
use crate::theme::{self, Palette, palette};

pub const TASK_PILL_ON: &str = "azoth-task-on:";
pub const TASK_PILL_OFF: &str = "azoth-task-off:";

/// Small font size (`<= 2e-3` in device px up to 20x DPI) that Rune's text
/// layout treats as zero-width hidden glyphs while preserving UTF-8 offsets.
pub const HIDDEN_FONT_SIZE: f32 = 1e-4;

const CODE_SIZE: f32 = 13.0;
const INLINE_CODE_SIZE: f32 = 14.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LineKind {
    Blank,
    Paragraph,
    Heading,
    Fence,
    Code,
    Item,
    Quote,
    Rule,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MdLine {
    pub kind: LineKind,
    /// Byte range of the line excluding `\n`.
    pub first: usize,
    pub stop: usize,
    /// Length of block markup at the start of the line (`# `, `- [ ] `, `> `).
    pub marker: usize,
    /// ATX heading level (1..=6).
    pub level: usize,
    /// Row index of the opening fence line for `Fence` / `Code` lines.
    pub fence: Option<usize>,
}

#[derive(Clone, Debug, Default)]
pub struct NoteDecorations {
    pub spans: Vec<Span>,
    pub strikes: Vec<(usize, usize, Option<Color>)>,
    pub line_fills: Vec<LineFill>,
    pub links: Vec<Link>,
    pub pills: Vec<MarkRange>,
}

pub fn heading_size(level: usize) -> f32 {
    match level {
        1 => 26.0,
        2 => 21.0,
        _ => 18.0,
    }
}

pub fn is_blank(line: &str) -> bool {
    line.trim().is_empty()
}

/// The opening or closing fence run (`"```"`, `"~~~"`, etc.), or `""`.
pub fn fence_of(line: &str) -> String {
    let text = line.trim_start();
    for mark in ['`', '~'] {
        let n = text.bytes().take_while(|&b| b == mark as u8).count();
        if n >= 3 && !(mark == '`' && text[n..].contains('`')) {
            return mark.to_string().repeat(n);
        }
    }
    String::new()
}

pub fn closes_fence(line: &str, fence: &str) -> bool {
    let mark = fence_of(line);
    !mark.is_empty()
        && mark.len() >= fence.len()
        && mark.as_bytes()[0] == fence.as_bytes()[0]
        && line.trim().len() == mark.len()
}

fn heading_marker(line: &str) -> (usize, usize) {
    let bytes = line.as_bytes();
    let mut i = 0;
    while i < bytes.len() && bytes[i] == b' ' {
        i += 1;
    }
    if i > 3 {
        return (0, 0);
    }
    let start = i;
    while i < bytes.len() && bytes[i] == b'#' {
        i += 1;
    }
    let level = i - start;
    if !(1..=6).contains(&level) {
        return (0, 0);
    }
    if i < bytes.len() && !matches!(bytes[i], b' ' | b'\t') {
        return (0, 0);
    }
    while i < bytes.len() && matches!(bytes[i], b' ' | b'\t') {
        i += 1;
    }
    (level, i)
}

fn is_rule(line: &str) -> bool {
    let text = line.trim();
    let bytes = text.as_bytes();
    if bytes.len() < 3 || !matches!(bytes[0], b'-' | b'*' | b'_') {
        return false;
    }
    let mark = bytes[0];
    let mut count = 0usize;
    for &b in bytes {
        if b == mark {
            count += 1;
        } else if !matches!(b, b' ' | b'\t') {
            return false;
        }
    }
    count >= 3
}

/// The start of a list item (indent + marker + space + optional task box), or `""`.
pub fn list_marker(line: &str) -> &str {
    let bytes = line.as_bytes();
    let mut i = 0;
    while i < bytes.len() && matches!(bytes[i], b' ' | b'\t') {
        i += 1;
    }
    let indent = i;
    if i < bytes.len() && matches!(bytes[i], b'-' | b'*' | b'+') {
        i += 1;
    } else {
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            i += 1;
        }
        if i == indent || i - indent > 9 || i >= bytes.len() || !matches!(bytes[i], b'.' | b')') {
            return "";
        }
        i += 1;
    }
    if i < bytes.len() && bytes[i] != b' ' {
        return "";
    }
    let end = (i + 1).min(bytes.len());
    for box_str in ["[ ] ", "[x] ", "[X] "] {
        if line[end..].starts_with(box_str) {
            return &line[..end + box_str.len()];
        }
    }
    &line[..end]
}

fn quote_marker(line: &str) -> usize {
    let bytes = line.as_bytes();
    let mut i = 0;
    while i < bytes.len() && bytes[i] == b' ' {
        i += 1;
    }
    if i > 3 || i >= bytes.len() || bytes[i] != b'>' {
        return 0;
    }
    while i < bytes.len() && bytes[i] == b'>' {
        i += 1;
        if i < bytes.len() && bytes[i] == b' ' {
            i += 1;
        }
    }
    i
}

pub fn parse_lines(text: &str) -> Vec<MdLine> {
    let mut lines = Vec::new();
    let mut fence = String::new();
    let mut fence_row = None;
    let mut start = 0usize;
    loop {
        let stop = text[start..]
            .find('\n')
            .map_or(text.len(), |rel| start + rel);
        let s = &text[start..stop];
        let mut line = MdLine {
            kind: LineKind::Paragraph,
            first: start,
            stop,
            marker: 0,
            level: 0,
            fence: None,
        };
        let (h_level, h_len) = heading_marker(s);
        if !fence.is_empty() {
            line.fence = fence_row;
            if closes_fence(s, &fence) {
                line.kind = LineKind::Fence;
                fence.clear();
            } else {
                line.kind = LineKind::Code;
            }
        } else if is_blank(s) {
            line.kind = LineKind::Blank;
        } else {
            let f = fence_of(s);
            if !f.is_empty() {
                fence = f;
                let row = lines.len();
                fence_row = Some(row);
                line.kind = LineKind::Fence;
                line.fence = Some(row);
            } else if h_level > 0 {
                line.kind = LineKind::Heading;
                line.level = h_level;
                line.marker = h_len;
            } else if is_rule(s) {
                line.kind = LineKind::Rule;
            } else {
                let lm = list_marker(s);
                if !lm.is_empty() {
                    line.kind = LineKind::Item;
                    line.marker = lm.len();
                } else {
                    let qm = quote_marker(s);
                    if qm > 0 {
                        line.kind = LineKind::Quote;
                        line.marker = qm;
                    }
                }
            }
        }
        lines.push(line);
        if stop == text.len() {
            break;
        }
        start = stop + 1;
    }
    lines
}

fn touches(selection: Option<(usize, usize)>, first: usize, last: usize) -> bool {
    selection.is_some_and(|(low, high)| high >= first && low <= last)
}

const S_STRONG: u8 = 1 << 0;
const S_EMPHASIS: u8 = 1 << 1;
const S_STRIKE: u8 = 1 << 2;
const S_CODE: u8 = 1 << 3;
const S_LINK: u8 = 1 << 4;
const S_UNDERLINE: u8 = 1 << 5;

#[derive(Clone, Copy, Default)]
struct Cell {
    styles: u8,
    link: Option<usize>,
    element: Option<usize>,
    code_delim: bool,
}

#[derive(Clone, Copy)]
struct Delimiter {
    mark: u8,
    pos: usize,
    len: usize,
    total: usize,
    opens: bool,
    closes: bool,
}

struct Inline {
    first: usize,
    cells: Vec<Cell>,
    elements: Vec<(usize, usize)>,
    links: Vec<(String, bool)>,
}

impl Inline {
    fn new(first: usize, stop: usize) -> Self {
        Self {
            first,
            cells: vec![Cell::default(); stop.saturating_sub(first)],
            elements: Vec::new(),
            links: Vec::new(),
        }
    }

    fn add_element(&mut self, first: usize, stop: usize) -> usize {
        self.elements.push((first, stop));
        self.elements.len() - 1
    }

    fn add_markup(&mut self, first: usize, stop: usize, element: usize, code_delim: bool) {
        for i in first..stop {
            let cell = &mut self.cells[i - self.first];
            cell.element = Some(element);
            cell.code_delim = code_delim;
        }
    }

    fn add_style(&mut self, first: usize, stop: usize, style: u8, link: Option<usize>) {
        for i in first..stop {
            let cell = &mut self.cells[i - self.first];
            cell.styles |= style;
            if link.is_some() {
                cell.link = link;
            }
        }
    }
}

fn is_md_punct(b: u8) -> bool {
    matches!(b, b'!'..=b'/' | b':'..=b'@' | b'['..=b'`' | b'{'..=b'~')
}

fn is_md_ws(b: u8) -> bool {
    b.is_ascii_whitespace()
}

fn make_delimiter(bytes: &[u8], first: usize, stop: usize, i: usize, n: usize) -> Delimiter {
    let before = if i > first { bytes[i - 1] } else { b' ' };
    let after = if i + n < stop { bytes[i + n] } else { b' ' };
    let left = !is_md_ws(after) && (!is_md_punct(after) || is_md_ws(before) || is_md_punct(before));
    let right = !is_md_ws(before) && (!is_md_punct(before) || is_md_ws(after) || is_md_punct(after));
    let mark = bytes[i];
    let (opens, closes) = if mark == b'_' {
        (
            left && (!right || is_md_punct(before)),
            right && (!left || is_md_punct(after)),
        )
    } else {
        (left, right)
    };
    Delimiter {
        mark,
        pos: i,
        len: n,
        total: n,
        opens,
        closes,
    }
}

fn delim_matches(opener: Delimiter, closer: Delimiter) -> bool {
    if opener.mark != closer.mark || !opener.opens || opener.len == 0 {
        return false;
    }
    if opener.mark == b'~' {
        return opener.total == 2 && closer.total == 2;
    }
    let both = (opener.opens && opener.closes) || (closer.opens && closer.closes);
    !both
        || !(opener.total + closer.total).is_multiple_of(3)
        || (opener.total.is_multiple_of(3) && closer.total.is_multiple_of(3))
}

fn emphasize(inline: &mut Inline, delimiters: &mut [Delimiter]) {
    let mut k = 0usize;
    while k < delimiters.len() {
        let closer = delimiters[k];
        if !closer.closes || closer.len == 0 {
            k += 1;
            continue;
        }
        let mut found_o = None;
        for o in (0..k).rev() {
            if delim_matches(delimiters[o], closer) {
                found_o = Some(o);
                break;
            }
        }
        let Some(o) = found_o else {
            k += 1;
            continue;
        };
        let opener = delimiters[o];
        let use_n = if opener.mark == b'~' || (opener.len >= 2 && closer.len >= 2) {
            2
        } else {
            1
        };
        let open_start = opener.pos + opener.len - use_n;
        let elem = inline.add_element(open_start, closer.pos + use_n);
        inline.add_markup(open_start, open_start + use_n, elem, false);
        inline.add_markup(closer.pos, closer.pos + use_n, elem, false);
        let style = if opener.mark == b'~' {
            S_STRIKE
        } else if use_n == 2 {
            S_STRONG
        } else {
            S_EMPHASIS
        };
        inline.add_style(opener.pos + opener.len, closer.pos, style, None);
        delimiters[o].len -= use_n;
        delimiters[k].pos += use_n;
        delimiters[k].len -= use_n;
        for mid in &mut delimiters[o + 1..k] {
            mid.len = 0;
        }
    }
}

fn parse_code_span(inline: &mut Inline, bytes: &[u8], i: usize, stop: usize) -> usize {
    let mut n = 0;
    while i + n < stop && bytes[i + n] == b'`' {
        n += 1;
    }
    let mut j = i + n;
    while j < stop {
        let mut run = 0;
        while j + run < stop && bytes[j + run] == b'`' {
            run += 1;
        }
        if run == n {
            let elem = inline.add_element(i, j + n);
            inline.add_markup(i, i + n, elem, true);
            inline.add_markup(j, j + n, elem, true);
            inline.add_style(i + n, j, S_CODE, None);
            return j + n;
        }
        j += run.max(1);
    }
    i + n
}

fn parse_wiki_link(inline: &mut Inline, text: &str, i: usize, stop: usize) -> usize {
    let Some(rel_close) = text[i + 2..stop].find("]]") else {
        return i;
    };
    let close = i + 2 + rel_close;
    if close == i + 2 {
        return i;
    }
    let pipe = text[i + 2..close].find('|').map(|rel| i + 2 + rel);
    let shown = pipe.map_or(i + 2, |p| p + 1);
    let target_end = pipe.unwrap_or(close);
    let target = text[i + 2..target_end].trim().to_string();
    let link_idx = inline.links.len();
    inline.links.push((target, true));
    let elem = inline.add_element(i, close + 2);
    inline.add_markup(i, shown, elem, false);
    inline.add_markup(close, close + 2, elem, false);
    inline.add_style(shown, close, S_LINK, Some(link_idx));
    close + 2
}

fn parse_md_link(inline: &mut Inline, text: &str, i: usize, stop: usize) -> usize {
    let bytes = text.as_bytes();
    let open = if bytes[i] == b'!' { i + 1 } else { i };
    let Some(rel_close) = text[open + 1..stop].find(']') else {
        return i;
    };
    let close = open + 1 + rel_close;
    if close + 1 >= stop || bytes[close + 1] != b'(' {
        return i;
    }
    let Some(rel_end) = text[close + 2..stop].find(')') else {
        return i;
    };
    let url_end = close + 2 + rel_end;
    let target = text[close + 2..url_end].trim().to_string();
    let link_idx = inline.links.len();
    inline.links.push((target.clone(), false));
    let elem = inline.add_element(i, url_end + 1);
    let bare = open == i && text[open + 1..close].trim().is_empty() && !target.is_empty();
    let (shown_start, shown_end) = if bare {
        (close + 2, url_end)
    } else {
        (open + 1, close)
    };
    inline.add_markup(i, shown_start, elem, false);
    inline.add_markup(shown_end, url_end + 1, elem, false);
    inline.add_style(shown_start, shown_end, S_LINK, Some(link_idx));
    url_end + 1
}

fn parse_underline(inline: &mut Inline, text: &str, i: usize, stop: usize) -> Option<usize> {
    let rel = text[i + 3..stop].find("</u>")?;
    let close = i + 3 + rel;
    let elem = inline.add_element(i, close + 4);
    inline.add_markup(i, i + 3, elem, false);
    inline.add_markup(close, close + 4, elem, false);
    inline.add_style(i + 3, close, S_UNDERLINE, None);
    Some(close)
}

fn parse_inline(text: &str, first: usize, stop: usize) -> Inline {
    let mut inline = Inline::new(first, stop);
    let bytes = text.as_bytes();
    let mut delimiters = Vec::new();
    let mut closing_tags: Vec<usize> = Vec::new();
    let mut i = first;
    while i < stop {
        let b = bytes[i];
        let mut next = i + 1;
        if b == b'<' && closing_tags.contains(&i) {
            next = i + 4;
        } else if b == b'<' && text[i..stop].starts_with("<u>") {
            if let Some(close) = parse_underline(&mut inline, text, i, stop) {
                closing_tags.push(close);
                next = i + 3;
            }
        } else if b == b'\\' && i + 1 < stop && is_md_punct(bytes[i + 1]) {
            let elem = inline.add_element(i, i + 2);
            inline.add_markup(i, i + 1, elem, false);
            next = i + 2;
        } else if b == b'`' {
            next = parse_code_span(&mut inline, bytes, i, stop);
        } else if b == b'[' && i + 1 < stop && bytes[i + 1] == b'[' {
            next = parse_wiki_link(&mut inline, text, i, stop).max(i + 1);
        } else if b == b'[' || (b == b'!' && i + 1 < stop && bytes[i + 1] == b'[') {
            next = parse_md_link(&mut inline, text, i, stop).max(i + 1);
        } else if matches!(b, b'*' | b'_' | b'~') {
            let mut n = 0;
            while i + n < stop && bytes[i + n] == b {
                n += 1;
            }
            if b != b'~' || n == 2 {
                delimiters.push(make_delimiter(bytes, first, stop, i, n));
            }
            next = i + n;
        }
        i = next;
    }
    emphasize(&mut inline, &mut delimiters);
    inline
}

pub fn task_box(text: &str, line: &MdLine) -> Option<usize> {
    if line.kind != LineKind::Item {
        return None;
    }
    let slice = &text[line.first..line.first + line.marker];
    let indent = slice
        .bytes()
        .take_while(|b| matches!(b, b' ' | b'\t'))
        .count();
    slice[indent..].find('[').map(|rel| line.first + indent + rel)
}

pub fn is_done_task(text: &str, line: &MdLine) -> bool {
    task_box(text, line).is_some_and(|b| matches!(text.as_bytes()[b + 1], b'x' | b'X'))
}

#[derive(Clone, Copy, Default, PartialEq)]
struct RunStyle {
    weight: Option<f32>,
    italic: bool,
    mono: bool,
    size: Option<f32>,
    color: Option<Color>,
    bg: Option<(Color, f32)>,
    underline: Option<Color>,
    strike: bool,
    hidden: bool,
}

impl RunStyle {
    fn is_empty(self) -> bool {
        self == Self::default()
    }

    fn into_span(self, start: usize, end: usize, scale: f32) -> Option<Span> {
        let mut span = Span::new(start, end);
        let mut any = false;
        if self.hidden {
            span = span.size(HIDDEN_FONT_SIZE);
            return Some(span);
        }
        if let Some(w) = self.weight {
            span = span.weight(w);
            any = true;
        }
        if self.italic {
            span = span.italic();
            any = true;
        }
        if self.mono {
            span = span.mono();
            any = true;
        }
        if let Some(sz) = self.size {
            span = span.size(sz * scale);
            any = true;
        }
        if let Some(c) = self.color {
            span = span.color(c);
            any = true;
        }
        if let Some((bg, pad)) = self.bg {
            span = span.bg(bg, pad);
            any = true;
        }
        if let Some(u) = self.underline {
            span = span.underline(u);
            any = true;
        }
        any.then_some(span)
    }
}

fn base_style(text: &str, line: &MdLine, p: &Palette) -> RunStyle {
    match line.kind {
        LineKind::Heading => RunStyle {
            size: Some(heading_size(line.level)),
            weight: Some(600.0),
            color: Some(p.ink_strong),
            ..Default::default()
        },
        LineKind::Quote => RunStyle {
            italic: true,
            color: Some(p.ink_soft),
            ..Default::default()
        },
        LineKind::Item if is_done_task(text, line) => RunStyle {
            color: Some(p.ink_faint),
            strike: true,
            ..Default::default()
        },
        _ => RunStyle::default(),
    }
}

fn emit_block_markup(
    out: &mut NoteDecorations,
    text: &str,
    line: &MdLine,
    selection: Option<(usize, usize)>,
    scale: f32,
    p: &Palette,
) {
    let shown = touches(selection, line.first, line.stop);
    match line.kind {
        LineKind::Heading => {
            let mut st = base_style(text, line, p);
            st.color = Some(p.ink_faint);
            st.hidden = !shown;
            if let Some(span) = st.into_span(line.first, line.first + line.marker, scale) {
                out.spans.push(span);
            }
        }
        LineKind::Quote => {
            // Keep the final space after `>` in mono so text breathes away from the left bar.
            let marker_end = line.first + line.marker;
            let has_space = !shown
                && line.marker >= 2
                && text.as_bytes()[marker_end - 1] == b' ';
            let hide_end = if has_space { marker_end - 1 } else { marker_end };
            let mut st = base_style(text, line, p);
            st.color = Some(p.ink_faint);
            st.hidden = !shown;
            if let Some(span) = st.into_span(line.first, hide_end, scale) {
                out.spans.push(span);
            }
            if has_space {
                out.spans.push(Span::new(marker_end - 1, marker_end).mono());
            }
        }
        LineKind::Item => {
            let bytes = text.as_bytes();
            let mut indent = line.first;
            while indent < line.stop && matches!(bytes[indent], b' ' | b'\t') {
                indent += 1;
            }
            let bullet = indent < line.stop && matches!(bytes[indent], b'-' | b'*' | b'+');
            if let Some(box_pos) = task_box(text, line) {
                let done = is_done_task(text, line);
                let marker_stop = line.first + line.marker;
                let touch_start = if bullet { indent } else { box_pos };
                let near = touches(selection, touch_start, marker_stop.saturating_sub(1));
                let box_end = (box_pos + 3).min(line.stop);
                if near {
                    if bullet && indent < box_pos {
                        out.spans.push(Span::new(indent, box_pos).color(p.ink_faint));
                    }
                    out.spans
                        .push(Span::new(box_pos, box_end).mono().color(p.ink_faint));
                    out.links
                        .push(Link::new(box_pos..box_end, format!("{TASK_SCHEME}{box_pos}")));
                } else {
                    let pill_start = if bullet { indent } else { box_pos };
                    let prefix = if done { TASK_PILL_ON } else { TASK_PILL_OFF };
                    out.pills.push(MarkRange::new(
                        pill_start..box_end,
                        Mark::Pill(format!("{prefix}{box_pos}")),
                    ));
                }
            } else if indent < line.first + line.marker {
                out.spans
                    .push(Span::new(indent, line.first + line.marker).color(p.ink_faint));
            }
        }
        _ => {}
    }
}

fn emit_inline(
    out: &mut NoteDecorations,
    text: &str,
    line: &MdLine,
    selection: Option<(usize, usize)>,
    exists: &dyn Fn(&str) -> bool,
    scale: f32,
    p: &Palette,
) {
    let base = base_style(text, line, p);
    let first = line.first + line.marker;
    if first >= line.stop {
        return;
    }
    let inline = parse_inline(text, first, line.stop);
    if inline.elements.is_empty() && base.is_empty() {
        return;
    }

    let mut run_start = first;
    let mut cur_style: Option<RunStyle> = None;
    let mut link_start = first;
    let mut cur_link: Option<usize> = None;

    let flush_style = |out: &mut NoteDecorations, start: usize, end: usize, st: RunStyle| {
        if end <= start || st.is_empty() {
            return;
        }
        if let Some(span) = st.into_span(start, end, scale) {
            out.spans.push(span);
        }
        if st.strike && !st.hidden {
            out.strikes.push((start, end, st.color));
        }
    };

    let flush_link =
        |out: &mut NoteDecorations, start: usize, end: usize, link_idx: usize, inline: &Inline| {
            if end <= start {
                return;
            }
            let (target, wiki) = &inline.links[link_idx];
            if target.is_empty() {
                return;
            }
            let id = if *wiki {
                format!("{WIKI_SCHEME}{target}")
            } else {
                target.clone()
            };
            out.links.push(Link::new(start..end, id));
        };

    // Walk by char boundary so spans/links never split multi-byte UTF-8 chars.
    let mut offset = first;
    for ch in text[first..line.stop].chars() {
        let cell = inline.cells[offset - first];
        let mut st = base;
        let mut cell_link = None;
        if let Some(elem_idx) = cell.element {
            let (ef, es) = inline.elements[elem_idx];
            st.color = Some(p.ink_faint);
            if cell.code_delim {
                st.mono = true;
            }
            st.hidden = !touches(selection, ef, es);
        } else {
            if cell.styles & S_STRONG != 0 {
                st.weight = Some(600.0);
            }
            if cell.styles & S_EMPHASIS != 0 {
                st.italic = true;
            }
            if cell.styles & S_UNDERLINE != 0 {
                st.underline = Some(st.color.unwrap_or(p.ink));
            }
            if cell.styles & S_STRIKE != 0 {
                st.strike = true;
            }
            if cell.styles & S_CODE != 0 {
                st.mono = true;
                if st.size.is_none() {
                    st.size = Some(INLINE_CODE_SIZE);
                }
                st.bg = Some((p.surface_6, 3.0));
            }
            if cell.styles & S_LINK != 0
                && let Some(link_idx) = cell.link
            {
                let (target, wiki) = &inline.links[link_idx];
                let missing = *wiki && !exists(target);
                let link_color = if missing { p.gilt.alpha(0.6) } else { p.gilt };
                st.color = Some(link_color);
                st.underline = Some(link_color);
                cell_link = Some(link_idx);
            }
        }

        match cur_style {
            Some(prev) if prev == st => {}
            Some(prev) => {
                flush_style(out, run_start, offset, prev);
                run_start = offset;
                cur_style = Some(st);
            }
            None => {
                run_start = offset;
                cur_style = Some(st);
            }
        }

        if cur_link != cell_link {
            if let Some(prev_link) = cur_link {
                flush_link(out, link_start, offset, prev_link, &inline);
            }
            link_start = offset;
            cur_link = cell_link;
        }

        offset += ch.len_utf8();
    }

    if let Some(prev) = cur_style {
        flush_style(out, run_start, line.stop, prev);
    }
    if let Some(prev_link) = cur_link {
        flush_link(out, link_start, line.stop, prev_link, &inline);
    }
}

fn syntax_color(token: &str, p: &Palette) -> Option<Color> {
    let comment = theme::hex("#6e6e6e");
    if token.starts_with("keyword") || token.starts_with("tag") {
        Some(p.gilt)
    } else if token.starts_with("string.escape")
        || token.starts_with("number")
        || token.starts_with("constant")
        || token.starts_with("boolean")
    {
        Some(p.madder)
    } else if token.starts_with("string") {
        Some(p.sage)
    } else if token.starts_with("comment") {
        Some(comment)
    } else if token.starts_with("function") || token.starts_with("constructor") {
        Some(p.ink_strong)
    } else if token.starts_with("type")
        || token.starts_with("attribute")
        || token.starts_with("label")
    {
        Some(p.steel)
    } else if token.starts_with("operator") || token.starts_with("punctuation") {
        Some(p.ink_subtle)
    } else {
        None
    }
}

fn highlight_code(code: &str, lang_name: &str, base_offset: usize, p: &Palette, out: &mut Vec<Span>) {
    let Some(lang) = Lang::from_name(lang_name) else {
        return;
    };
    if lang == Lang::PLAIN || code.is_empty() {
        return;
    }
    thread_local! {
        static HL: RefCell<Highlighter> = RefCell::new(Highlighter::new());
    }
    HL.with(|cell| {
        let mut hl = cell.borrow_mut();
        for (range, tok) in hl.highlight(lang, code) {
            if let Some(color) = syntax_color(tok.name(), p)
                && range.start < range.end
                && code.is_char_boundary(range.start)
                && code.is_char_boundary(range.end)
            {
                out.push(
                    Span::new(base_offset + range.start, base_offset + range.end).color(color),
                );
            }
        }
    });
}

fn emit_code_block(
    out: &mut NoteDecorations,
    text: &str,
    lines: &[MdLine],
    row: usize,
    selection: Option<(usize, usize)>,
    scale: f32,
    p: &Palette,
) -> usize {
    let open = &lines[row];
    let mut last = row;
    while last + 1 < lines.len() && lines[last + 1].fence == Some(row) {
        last += 1;
    }
    let close = &lines[last];
    let shown = touches(selection, open.first, close.stop);

    let fence_span = |start: usize, end: usize| {
        if shown {
            Span::new(start, end)
                .mono()
                .size(CODE_SIZE * scale)
                .color(p.ink_faint)
        } else {
            Span::new(start, end).size(HIDDEN_FONT_SIZE)
        }
    };

    if open.first < open.stop {
        out.spans.push(fence_span(open.first, open.stop));
    }

    let closed = last > row && close.kind == LineKind::Fence;
    let code_end = if closed {
        lines[last - 1].stop
    } else {
        close.stop
    };
    if row < last && (row + 1 < last || !closed) {
        let code_start = lines[row + 1].first;
        if code_start < code_end {
            out.spans.push(
                Span::new(code_start, code_end)
                    .mono()
                    .size(CODE_SIZE * scale),
            );
            let open_text = text[open.first..open.stop].trim_start();
            let fence_len = fence_of(open_text).len();
            let lang_name = open_text[fence_len..]
                .split_whitespace()
                .next()
                .unwrap_or("");
            highlight_code(
                &text[code_start..code_end],
                lang_name,
                code_start,
                p,
                &mut out.spans,
            );
        }
    }

    if closed && close.first < close.stop {
        out.spans.push(fence_span(close.first, close.stop));
    }

    let fill_end = close.stop.max(open.first + 1).min(text.len());
    if open.first < fill_end {
        out.line_fills
            .push(LineFill::new(open.first, fill_end).bg(p.surface_1).radius(10.0));
    }

    last + 1
}

/// Computes live-preview Markdown decorations (`Span`, strikes, `LineFill`,
/// `Link`) for `text`. When `selection` is `Some((low, high))`, Markdown syntax
/// touched by the caret/selection reveals in `ink_faint`.
pub fn note_decorations(
    text: &str,
    selection: Option<(usize, usize)>,
    exists: &dyn Fn(&str) -> bool,
    scale: f32,
) -> NoteDecorations {
    let p = palette();
    let mut out = NoteDecorations::default();
    if text.is_empty() {
        return out;
    }
    let lines = parse_lines(text);
    let mut row = 0usize;
    while row < lines.len() {
        let line = &lines[row];
        if line.kind == LineKind::Fence {
            row = emit_code_block(&mut out, text, &lines, row, selection, scale, p);
            continue;
        }
        match line.kind {
            LineKind::Rule => {
                let shown = touches(selection, line.first, line.stop);
                if shown {
                    out.spans
                        .push(Span::new(line.first, line.stop).color(p.ink_faint));
                } else {
                    out.spans
                        .push(Span::new(line.first, line.stop).color(p.line_control));
                    out.strikes
                        .push((line.first, line.stop, Some(p.line_control)));
                }
            }
            LineKind::Heading | LineKind::Item | LineKind::Quote | LineKind::Paragraph => {
                emit_block_markup(&mut out, text, line, selection, scale, p);
                emit_inline(&mut out, text, line, selection, exists, scale, p);
            }
            LineKind::Blank | LineKind::Code => {}
            LineKind::Fence => {}
        }
        if line.kind == LineKind::Quote
            && (row == 0 || lines[row - 1].kind != LineKind::Quote)
        {
            let mut last = row;
            while last + 1 < lines.len() && lines[last + 1].kind == LineKind::Quote {
                last += 1;
            }
            let end = lines[last].stop;
            if line.first < end {
                out.line_fills
                    .push(LineFill::new(line.first, end).left_bar(2.0, p.line_control));
            }
        }
        row += 1;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hides_markup_away_from_caret_and_reveals_when_touched() {
        let md = "# Heading\n\nSome **bold** and [[Target]] and `code`.";
        let hidden = note_decorations(md, None, &|t| t == "Target", 1.0);
        assert!(
            hidden
                .spans
                .iter()
                .any(|s| s.start == 0 && s.end == 2 && s.size == Some(HIDDEN_FONT_SIZE)),
            "heading # marker should hide when caret is absent"
        );
        assert!(
            hidden
                .spans
                .iter()
                .any(|s| s.start == 16 && s.end == 18 && s.size == Some(HIDDEN_FONT_SIZE)),
            "bold ** opener should hide when caret is absent"
        );
        assert!(
            hidden.links.iter().any(|l| l.id == "azoth:Target"),
            "wiki link should emit azoth: link"
        );

        let touched = note_decorations(md, Some((18, 18)), &|t| t == "Target", 1.0);
        assert!(
            !touched
                .spans
                .iter()
                .any(|s| s.start == 16 && s.end == 18 && s.size == Some(HIDDEN_FONT_SIZE)),
            "bold ** opener should reveal when caret touches bold span"
        );
    }

    #[test]
    fn highlights_fenced_code_and_adds_line_fills() {
        let md = "```rust\nfn main() { let x = 42; }\n```\n\n> Quoted line";
        let decos = note_decorations(md, None, &|_| false, 1.0);
        assert_eq!(decos.line_fills.len(), 2, "code block bg + quote left bar");
        assert!(
            decos.spans.iter().any(|s| s.color == Some(palette().gilt)),
            "rust keywords should receive gilt color"
        );
        assert!(
            decos.spans.iter().any(|s| s.color == Some(palette().madder)),
            "rust numbers should receive madder color"
        );
    }

    #[test]
    fn task_boxes_emit_clickable_task_pills_and_strike_done() {
        let md = "- [x] Done task\n- [ ] Open task";
        let decos = note_decorations(md, None, &|_| false, 1.0);
        assert!(decos
            .pills
            .iter()
            .any(|p| p.mark == Mark::Pill(format!("{TASK_PILL_ON}2"))));
        assert!(decos
            .pills
            .iter()
            .any(|p| p.mark == Mark::Pill(format!("{TASK_PILL_OFF}18"))));
        assert!(!decos.strikes.is_empty(), "done task text should be struck");

        let near = note_decorations(md, Some((2, 2)), &|_| false, 1.0);
        assert!(near.links.iter().any(|l| l.id == "azoth-task:2"));
    }
}
