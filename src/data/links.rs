//! Markdown link path encoding, resolution between notes, and safe external URL filtering.

use super::Note;
use super::store::note_file;

pub const WIKI_SCHEME: &str = "azoth:";
pub const TASK_SCHEME: &str = "azoth-task:";

/// Encodes a relative path as the target of a Markdown link. Spaces, parentheses,
/// angle brackets and "%" get percent-escapes, and backslashes become "/".
pub fn link_target(path: &str) -> String {
    let mut out = String::with_capacity(path.len());
    for ch in path.chars() {
        match ch {
            ' ' | '(' | ')' | '%' | '<' | '>' => {
                out.push_str(&format!("%{:02X}", ch as u32));
            }
            '\\' => out.push('/'),
            _ => out.push(ch),
        }
    }
    out
}

/// Removes percent-escapes produced by [`link_target`].
pub fn path_of(target: &str) -> String {
    let bytes = target.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && let (Some(hi), Some(lo)) = (hex_nibble(bytes[i + 1]), hex_nibble(bytes[i + 2]))
        {
            out.push((hi << 4) | lo);
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex_nibble(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

pub fn parts_of(folder: &str) -> Vec<&str> {
    if folder.is_empty() {
        Vec::new()
    } else {
        folder.split('/').collect()
    }
}

/// Relative Markdown link target from a note in `here` to `file` in `folder`.
pub fn file_target(here: &str, folder: &str, file: &str) -> String {
    let source = parts_of(here);
    let there = parts_of(folder);
    let mut common = 0;
    while common < source.len().min(there.len()) && source[common] == there[common] {
        common += 1;
    }
    let mut parts: Vec<&str> = vec![".."; source.len() - common];
    parts.extend_from_slice(&there[common..]);
    parts.push(file);
    link_target(&parts.join("/")).replace('#', "%23")
}

/// Relative Markdown link target from `source` to `note`.
pub fn note_target(source: &Note, note: &Note) -> String {
    file_target(&source.folder, &note.folder, &note_file(note, &note.title))
}

/// Resolves `.` and `..` segments in a slash-separated path.
pub fn resolved<'a>(parts: &[&'a str]) -> Vec<&'a str> {
    let mut out = Vec::new();
    for &part in parts {
        if part == ".." {
            out.pop();
        } else if !part.is_empty() && part != "." {
            out.push(part);
        }
    }
    out
}

/// True for a link Azoth may hand to the OS: a URL with a scheme of 2+ ASCII
/// characters that is not `file:` (blocking local paths and `C:\...` drive paths).
pub fn opens_outside(link: &str) -> bool {
    let Some(colon) = link.find(':') else {
        return false;
    };
    let bytes = link.as_bytes();
    if colon < 2 || !bytes[0].is_ascii_alphabetic() {
        return false;
    }
    let scheme = &link[..colon];
    scheme
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
        && !scheme.eq_ignore_ascii_case("file")
}
