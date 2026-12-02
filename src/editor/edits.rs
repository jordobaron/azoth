//! Keyboard editing operations for Markdown notes: Enter list continuation &
//! fence closing, Tab list nesting & indentation, Ctrl+B/I/U formatting, task
//! checkbox toggling, `[]`/`# ` typing shortcuts, quote surround, and `/` link
//! completion. Each operation returns a [`DocEdit`] applied as one undo step.

use rune::TextEdit;

use super::markup::{LineKind, MdLine, fence_of, is_blank, list_marker, parse_lines};

const TAB_WIDTH: usize = 4;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DocEdit {
    pub first: usize,
    pub stop: usize,
    pub insert: String,
    pub caret: usize,
    pub anchor: usize,
}

impl DocEdit {
    fn typed(first: usize, stop: usize, insert: String) -> Self {
        let caret = first + insert.len();
        Self {
            first,
            stop,
            insert,
            caret,
            anchor: caret,
        }
    }
}

/// Applies a [`DocEdit`] to a Rune [`TextEdit`] inside a single `undo_group`.
pub fn apply_edit(buf: &mut TextEdit, edit: &DocEdit) {
    buf.undo_group(|e| {
        e.set_selection(edit.first, edit.stop);
        e.insert(&edit.insert);
        e.set_selection(edit.anchor, edit.caret);
    });
}

fn line_at(lines: &[MdLine], offset: usize) -> usize {
    let mut row = 0usize;
    while row + 1 < lines.len() && lines[row + 1].first <= offset {
        row += 1;
    }
    row
}

fn line_end(text: &str, offset: usize) -> usize {
    let start = offset.min(text.len());
    text[start..].find('\n').map_or(text.len(), |rel| start + rel)
}

fn item_marker<'a>(text: &'a str, lines: &[MdLine], row: usize) -> &'a str {
    let mut r = row as isize;
    while r >= 0 {
        let line = &lines[r as usize];
        if line.kind == LineKind::Item {
            return &text[line.first..line.first + line.marker];
        }
        if line.kind != LineKind::Paragraph {
            return "";
        }
        r -= 1;
    }
    ""
}

fn next_marker(marker: &str) -> String {
    let mut out = marker.replace("[x]", "[ ]").replace("[X]", "[ ]");
    if !out.ends_with(' ') {
        out.push(' ');
    }
    let bytes = out.as_bytes();
    let first = bytes
        .iter()
        .take_while(|b| matches!(b, b' ' | b'\t'))
        .count();
    let digits = bytes[first..]
        .iter()
        .take_while(|b| b.is_ascii_digit())
        .count();
    if digits > 0
        && let Ok(n) = out[first..first + digits].parse::<u64>()
    {
        out = format!("{}{}{}", &out[..first], n + 1, &out[first + digits..]);
    }
    out
}

fn continue_list(text: &str, lines: &[MdLine], low: usize, high: usize) -> Option<DocEdit> {
    let row = line_at(lines, low);
    let line = &lines[row];
    let marker = item_marker(text, lines, row);
    if marker.is_empty() {
        return None;
    }
    let own = line.kind == LineKind::Item;
    if own && low == high && text[line.first..line.stop].trim() == marker.trim() {
        return Some(DocEdit::typed(line.first, line.stop, String::new()));
    }
    let first = if own {
        low.max(line.first + marker.len())
    } else {
        low
    };
    Some(DocEdit::typed(
        first,
        high.max(first),
        format!("\n{}", next_marker(marker)),
    ))
}

fn close_fence(text: &str, lines: &[MdLine], low: usize, high: usize) -> Option<DocEdit> {
    let row = line_at(lines, low);
    let line = &lines[row];
    if line.kind != LineKind::Fence || line.fence != Some(row) || low != high || low != line.stop {
        return None;
    }
    let mut last = row;
    while last + 1 < lines.len() && lines[last + 1].fence == Some(row) {
        last += 1;
    }
    if last > row && lines[last].kind == LineKind::Fence {
        return None;
    }
    let indent_len = text[line.first..line.stop]
        .bytes()
        .take_while(|&b| b == b' ')
        .count();
    let indent = &text[line.first..line.first + indent_len];
    let fence = fence_of(&text[line.first..line.stop]);
    let caret = low + 1 + indent.len();
    Some(DocEdit {
        first: low,
        stop: low,
        insert: format!("\n{indent}\n{indent}{fence}"),
        caret,
        anchor: caret,
    })
}

/// Enter in a list continues/ends the list; Enter at the end of an unclosed
/// opening fence inserts the closing fence. Elsewhere returns `None` (insert `\n`).
pub fn press_enter(text: &str, low: usize, high: usize) -> Option<DocEdit> {
    let lines = parse_lines(text);
    close_fence(text, &lines, low, high).or_else(|| continue_list(text, &lines, low, high))
}

/// True when the last line of `text` is inside or closes a fenced code block.
pub fn ends_in_code(text: &str) -> bool {
    let lines = parse_lines(text);
    lines
        .last()
        .is_some_and(|l| matches!(l.kind, LineKind::Code | LineKind::Fence))
}

fn leading(text: &str, line: &MdLine) -> usize {
    text[line.first..line.stop]
        .bytes()
        .take_while(|b| matches!(b, b' ' | b'\t'))
        .count()
}

fn content_column(text: &str, line: &MdLine) -> usize {
    let marker = &text[line.first..line.first + line.marker];
    if marker.len() >= 4 && marker.as_bytes()[marker.len() - 4] == b'[' {
        marker.len() - 4
    } else {
        marker.len()
    }
}

fn touched_rows(lines: &[MdLine], low: usize, high: usize) -> (usize, usize) {
    let a = line_at(lines, low);
    let mut b = line_at(lines, high);
    if high > low && b > a && lines[b].first == high {
        b -= 1;
    }
    (a, b)
}

struct Shifted {
    first: usize,
    stop: usize,
    indent: usize,
    new_first: usize,
    new_indent: usize,
}

fn moved(shifted: &[Shifted], p: usize, first: usize, stop: usize, grown: isize) -> usize {
    if p < first {
        return p;
    }
    if p > stop {
        return (p as isize + grown).max(0) as usize;
    }
    for line in shifted {
        if p >= line.first && p <= line.stop {
            let col = p - line.first;
            if col >= line.indent {
                return line.new_first + line.new_indent + col - line.indent;
            }
            return line.new_first + col.min(line.new_indent);
        }
    }
    p
}

fn shift_lines(
    text: &str,
    lines: &[MdLine],
    rows: (usize, usize),
    delta: isize,
    caret: usize,
    anchor: usize,
) -> Option<DocEdit> {
    let first = lines[rows.0].first;
    let stop = lines[rows.1].stop;
    let mut insert = String::new();
    let mut shifted = Vec::new();
    for (offset, line) in lines[rows.0..=rows.1].iter().enumerate() {
        if offset > 0 {
            insert.push('\n');
        }
        let indent = leading(text, line);
        let blank = is_blank(&text[line.first..line.stop]);
        let new_indent = if blank {
            indent
        } else {
            (indent as isize + delta).max(0) as usize
        };
        shifted.push(Shifted {
            first: line.first,
            stop: line.stop,
            indent,
            new_first: first + insert.len(),
            new_indent,
        });
        for _ in 0..new_indent {
            insert.push(' ');
        }
        insert.push_str(&text[line.first + indent..line.stop]);
    }
    if insert == text[first..stop] {
        return None;
    }
    let grown = insert.len() as isize - (stop - first) as isize;
    Some(DocEdit {
        first,
        stop,
        insert,
        caret: moved(&shifted, caret, first, stop, grown),
        anchor: moved(&shifted, anchor, first, stop, grown),
    })
}

fn list_shift(text: &str, lines: &[MdLine], row: usize, outdent: bool) -> isize {
    let indent = leading(text, &lines[row]);
    let own = content_column(text, &lines[row]) as isize - indent as isize;
    let mut r = row as isize - 1;
    while r >= 0
        && matches!(
            lines[r as usize].kind,
            LineKind::Item | LineKind::Paragraph | LineKind::Blank
        )
    {
        let line = &lines[r as usize];
        let above = leading(text, line);
        if line.kind == LineKind::Item {
            if !outdent && above <= indent {
                let col = content_column(text, line);
                return if col > indent {
                    col as isize - indent as isize
                } else {
                    own
                };
            }
            if outdent && above < indent {
                return above as isize - indent as isize;
            }
        }
        r -= 1;
    }
    if outdent {
        -(indent as isize)
    } else {
        own
    }
}

/// Tab / Shift+Tab: nests or un-nests list items (with children), or indents/outdents by 4 spaces.
pub fn indent_text(text: &str, caret: usize, anchor: usize, outdent: bool) -> Option<DocEdit> {
    let lines = parse_lines(text);
    let low = caret.min(anchor);
    let high = caret.max(anchor);
    let (row_a, mut row_b) = touched_rows(&lines, low, high);
    if lines[row_a].kind == LineKind::Item {
        let base = leading(text, &lines[row_b]);
        while row_b + 1 < lines.len()
            && matches!(lines[row_b + 1].kind, LineKind::Item | LineKind::Paragraph)
            && leading(text, &lines[row_b + 1]) > base
        {
            row_b += 1;
        }
        let delta = list_shift(text, &lines, row_a, outdent);
        return shift_lines(text, &lines, (row_a, row_b), delta, caret, anchor);
    }
    if outdent {
        return shift_lines(
            text,
            &lines,
            (row_a, row_b),
            -(TAB_WIDTH as isize),
            caret,
            anchor,
        );
    }
    if row_a == row_b {
        return Some(DocEdit::typed(low, high, " ".repeat(TAB_WIDTH)));
    }
    shift_lines(text, &lines, (row_a, row_b), TAB_WIDTH as isize, caret, anchor)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Bold,
    Italic,
    Underline,
}

impl Format {
    fn tags(self) -> (&'static str, &'static str) {
        match self {
            Self::Bold => ("**", "**"),
            Self::Italic => ("*", "*"),
            Self::Underline => ("<u>", "</u>"),
        }
    }
}

struct Change {
    first: usize,
    stop: usize,
    insert: String,
    inner: usize,
}

fn stars_before(bytes: &[u8], at: usize) -> usize {
    let mut n = 0;
    while at > n && bytes[at - n - 1] == b'*' {
        n += 1;
    }
    n
}

fn stars_after(bytes: &[u8], at: usize) -> usize {
    let mut n = 0;
    while at + n < bytes.len() && bytes[at + n] == b'*' {
        n += 1;
    }
    n
}

fn wrapped(text: &str, first: usize, stop: usize, format: Format) -> bool {
    if stop > text.len() || first > stop {
        return false;
    }
    match format {
        Format::Underline => {
            first >= 3 && text[first - 3..].starts_with("<u>") && text[stop..].starts_with("</u>")
        }
        Format::Bold | Format::Italic => {
            let bytes = text.as_bytes();
            let stars = stars_before(bytes, first).min(stars_after(bytes, stop));
            match format {
                Format::Bold => stars == 2 || stars == 3,
                Format::Italic => stars == 1 || stars == 3,
                Format::Underline => unreachable!(),
            }
        }
    }
}

fn is_wrapped(text: &str, first: usize, stop: usize, format: Format) -> bool {
    let (open, close) = format.tags();
    wrapped(text, first, stop, format)
        || (stop - first >= open.len() + close.len()
            && text.is_char_boundary(first + open.len())
            && text.is_char_boundary(stop - close.len())
            && wrapped(text, first + open.len(), stop - close.len(), format))
}

fn toggled(text: &str, first: usize, stop: usize, format: Format, unwrap: bool) -> Change {
    let (open, close) = format.tags();
    if !unwrap {
        return Change {
            first,
            stop,
            insert: format!("{open}{}{close}", &text[first..stop]),
            inner: open.len(),
        };
    }
    if wrapped(text, first, stop, format) {
        return Change {
            first: first - open.len(),
            stop: stop + close.len(),
            insert: text[first..stop].to_string(),
            inner: 0,
        };
    }
    Change {
        first,
        stop,
        insert: text[first + open.len()..stop - close.len()].to_string(),
        inner: 0,
    }
}

fn is_word_byte(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b >= 128
}

/// Toggles Bold (`**`), Italic (`*`), or Underline (`<u>`) on the selection,
/// the word at the caret, or empty tags if on whitespace.
pub fn format_edit(text: &str, low: usize, high: usize, format: Format) -> Option<DocEdit> {
    let lines = parse_lines(text);
    let mut parts: Vec<(usize, usize)> = Vec::new();
    let start_row = line_at(&lines, low);
    let end_row = line_at(&lines, high);
    let bytes = text.as_bytes();

    if low == high {
        let line = &lines[start_row];
        if matches!(line.kind, LineKind::Code | LineKind::Fence) {
            return None;
        }
        let mut first = low;
        let mut stop = low;
        while first > line.first && is_word_byte(bytes[first - 1]) {
            first -= 1;
        }
        while stop < line.stop && is_word_byte(bytes[stop]) {
            stop += 1;
        }
        // Align to char boundaries just in case.
        while first > line.first && !text.is_char_boundary(first) {
            first -= 1;
        }
        while stop < line.stop && !text.is_char_boundary(stop) {
            stop += 1;
        }
        parts.push((first, stop));
    } else {
        for line in &lines[start_row..=end_row] {
            if matches!(line.kind, LineKind::Code | LineKind::Fence) {
                continue;
            }
            let mut first = low.max(line.first + line.marker);
            let mut stop = high.min(line.stop);
            while first < stop && bytes[first].is_ascii_whitespace() {
                first += 1;
            }
            while stop > first && bytes[stop - 1].is_ascii_whitespace() {
                stop -= 1;
            }
            if first < stop {
                parts.push((first, stop));
            }
        }
    }

    if parts.is_empty() {
        return None;
    }

    let all = parts
        .iter()
        .all(|&(f, s)| is_wrapped(text, f, s, format));
    let mut changes = Vec::new();
    for &(f, s) in &parts {
        let has = is_wrapped(text, f, s, format);
        if all || !has {
            changes.push(toggled(text, f, s, format, all));
        }
    }
    if changes.is_empty() {
        return None;
    }

    let (open, close) = format.tags();
    let edit_first = changes[0].first;
    let edit_stop = changes[changes.len() - 1].stop;
    let mut insert = String::new();
    let mut at = edit_first;
    let mut anchor = edit_first;
    let mut caret = edit_first;
    for (i, ch) in changes.iter().enumerate() {
        insert.push_str(&text[at..ch.first]);
        let start = edit_first + insert.len() + ch.inner;
        let len = if all {
            ch.insert.len()
        } else {
            ch.insert.len().saturating_sub(open.len() + close.len())
        };
        if i == 0 {
            anchor = start;
        }
        caret = start + len;
        insert.push_str(&ch.insert);
        at = ch.stop;
    }

    Some(DocEdit {
        first: edit_first,
        stop: edit_stop,
        insert,
        caret,
        anchor,
    })
}

/// Checks or unchecks the task box whose `[` is at byte `box_pos`.
pub fn toggle_task(text: &str, box_pos: usize, caret: usize, anchor: usize) -> Option<DocEdit> {
    let bytes = text.as_bytes();
    if box_pos + 2 >= bytes.len()
        || bytes[box_pos] != b'['
        || bytes[box_pos + 2] != b']'
        || !matches!(bytes[box_pos + 1], b' ' | b'x' | b'X')
    {
        return None;
    }
    let mark = if bytes[box_pos + 1] == b' ' { "x" } else { " " };
    Some(DocEdit {
        first: box_pos + 1,
        stop: box_pos + 2,
        insert: mark.to_string(),
        caret,
        anchor,
    })
}

fn bracket_task(text: &str, line: &MdLine, caret: usize) -> Option<DocEdit> {
    if caret < line.first + 2 || &text[caret - 2..caret] != "[]" {
        return None;
    }
    let before = &text[line.first..caret - 2];
    let replacement = if before.trim().is_empty() {
        "- [ ] "
    } else if list_marker(before) == before && before.ends_with(' ') && !before.ends_with("] ") {
        "[ ] "
    } else {
        return None;
    };
    Some(DocEdit::typed(caret - 2, caret, replacement.to_string()))
}

fn unindented_heading(text: &str, line: &MdLine, caret: usize) -> Option<DocEdit> {
    if caret < line.first + 2 || text.as_bytes()[caret - 1] != b' ' {
        return None;
    }
    let bytes = text.as_bytes();
    let mut indent = 0;
    while line.first + indent < bytes.len() && matches!(bytes[line.first + indent], b' ' | b'\t') {
        indent += 1;
    }
    let mut level = 0;
    while line.first + indent + level < bytes.len() && bytes[line.first + indent + level] == b'#' {
        level += 1;
    }
    if !(1..=6).contains(&level) || line.first + indent + level != caret - 1 {
        return None;
    }
    if indent <= 3 && !text[line.first..line.first + indent].contains('\t') {
        return None;
    }
    Some(DocEdit {
        first: line.first,
        stop: line.first + indent,
        insert: String::new(),
        caret: caret - indent,
        anchor: caret - indent,
    })
}

/// Checks for Markdown typing shortcuts right after the user typed `]` or ` `:
/// `[]` turns into `- [ ] ` (or `[ ] ` after a list marker) and `# ` after an
/// indent removes the indent so the line becomes a heading.
pub fn typed_shortcut(text: &str, caret: usize) -> Option<DocEdit> {
    if caret < 2 || caret > text.len() {
        return None;
    }
    let lines = parse_lines(text);
    let line = &lines[line_at(&lines, caret)];
    if matches!(line.kind, LineKind::Code | LineKind::Fence) {
        return None;
    }
    bracket_task(text, line, caret).or_else(|| unindented_heading(text, line, caret))
}

/// Wraps the selection in `[selected]()`, placing the caret inside `()`.
pub fn link_edit(text: &str, low: usize, high: usize) -> DocEdit {
    let insert = format!("[{}]()", &text[low..high]);
    let caret = low + insert.len() - 1;
    DocEdit {
        first: low,
        stop: high,
        insert,
        caret,
        anchor: caret,
    }
}

/// If the caret is inside a Markdown link target starting with `/` (e.g. `[a](/hash`),
/// returns `(slash_byte, query)`.
pub fn link_query(text: &str, caret: usize) -> Option<(usize, String)> {
    if caret == 0 || caret > text.len() {
        return None;
    }
    let start = text[..caret].rfind('\n').map_or(0, |i| i + 1);
    let open_rel = text[start..caret].rfind("](")?;
    let open = start + open_rel;
    if open + 2 >= caret || text.as_bytes()[open + 2] != b'/' {
        return None;
    }
    let query = &text[open + 3..caret];
    if query.contains(')') {
        return None;
    }
    Some((open + 2, query.to_string()))
}

/// Replaces the `/query` link search with the chosen note's relative `target`
/// (filling empty `[]` text with `title`) and moves the caret after `)`.
pub fn complete_link(
    text: &str,
    slash: usize,
    caret: usize,
    title: &str,
    target: &str,
) -> DocEdit {
    let end_of_line = line_end(text, caret);
    let stop = text[caret..end_of_line]
        .find(')')
        .map_or(caret, |rel| caret + rel + 1);
    let empty = slash >= 3 && text.as_bytes()[slash - 3] == b'[';
    let first = if empty { slash - 2 } else { slash };
    let insert = if empty {
        format!("{title}]({target})")
    } else {
        format!("{target})")
    };
    let after = first + insert.len();
    DocEdit {
        first,
        stop,
        insert,
        caret: after,
        anchor: after,
    }
}

/// Surrounds a non-empty selection with matching quotes (`"` or `'`), keeping
/// the inner text selected.
pub fn surround_selection(text: &str, low: usize, high: usize, quote: char) -> Option<DocEdit> {
    if low >= high || !matches!(quote, '"' | '\'') {
        return None;
    }
    let q = quote.len_utf8();
    let insert = format!("{quote}{}{quote}", &text[low..high]);
    Some(DocEdit {
        first: low,
        stop: high,
        insert,
        anchor: low + q,
        caret: high + q,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(text: &str, edit: &DocEdit) -> (String, usize, usize) {
        let mut buf = TextEdit::new(text);
        apply_edit(&mut buf, edit);
        (buf.text.clone(), buf.anchor, buf.focus)
    }

    #[test]
    fn enter_continues_lists_and_closes_fences() {
        let (t, _, c) = run("- [x] Done", &press_enter("- [x] Done", 10, 10).unwrap());
        assert_eq!(t, "- [x] Done\n- [ ] ");
        assert_eq!(c, t.len());

        let (t, _, c) = run("1. One", &press_enter("1. One", 6, 6).unwrap());
        assert_eq!(t, "1. One\n2. ");
        assert_eq!(c, t.len());

        let (t, _, c) = run("- ", &press_enter("- ", 2, 2).unwrap());
        assert_eq!(t, "");
        assert_eq!(c, 0);

        let (t, _, c) = run("```rust", &press_enter("```rust", 7, 7).unwrap());
        assert_eq!(t, "```rust\n\n```");
        assert_eq!(c, 8);
    }

    #[test]
    fn tab_nests_list_items_and_indents_text() {
        let src = "- Parent\n- Child";
        let edit = indent_text(src, src.len(), src.len(), false).unwrap();
        let (t, _, _) = run(src, &edit);
        assert_eq!(t, "- Parent\n  - Child");

        let out = indent_text(&t, t.len(), t.len(), true).unwrap();
        let (t2, _, _) = run(&t, &out);
        assert_eq!(t2, src);
    }

    #[test]
    fn format_toggles_bold_italic_and_underline() {
        let (t, a, c) = run("hello world", &format_edit("hello world", 2, 2, Format::Bold).unwrap());
        assert_eq!(t, "**hello** world");
        assert_eq!((a, c), (2, 7));

        let (t2, a2, c2) = run(&t, &format_edit(&t, a, c, Format::Bold).unwrap());
        assert_eq!(t2, "hello world");
        assert_eq!((a2, c2), (0, 5));

        let (tu, _, _) = run("note", &format_edit("note", 0, 4, Format::Underline).unwrap());
        assert_eq!(tu, "<u>note</u>");
    }

    #[test]
    fn shortcuts_tasks_and_links_work() {
        let (t, _, _) = run("[]", &typed_shortcut("[]", 2).unwrap());
        assert_eq!(t, "- [ ] ");

        let (t2, _, _) = run("1. []", &typed_shortcut("1. []", 5).unwrap());
        assert_eq!(t2, "1. [ ] ");

        let (th, _, _) = run("    # ", &typed_shortcut("    # ", 6).unwrap());
        assert_eq!(th, "# ");

        let (tt, _, _) = run("- [ ] Task", &toggle_task("- [ ] Task", 2, 10, 10).unwrap());
        assert_eq!(tt, "- [x] Task");

        assert_eq!(link_query("See [](/hash", 12), Some((7, "hash".to_string())));
        let (tl, _, _) = run(
            "See [](/hash)",
            &complete_link("See [](/hash)", 7, 12, "Hash maps", "Hash%20maps.md"),
        );
        assert_eq!(tl, "See [Hash maps](Hash%20maps.md)");
    }
}
