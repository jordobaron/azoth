//! EPUB 2 & EPUB 3 archive parser and XHTML section-to-flow extractor.

use std::collections::HashMap;
use std::path::Path;

use quick_xml::Reader;
use quick_xml::events::{BytesStart, Event};

use super::zip::ZipArchive;
use crate::data::links::path_of;

const CONTAINER_PATH: &str = "META-INF/container.xml";
const OBFUSCATIONS: [&str; 2] = [
    "http://www.idpf.org/2008/embedding",
    "http://ns.adobe.com/pdf/enc#RC",
];

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TocEntry {
    pub title: String,
    pub target: String,
    pub children: Vec<TocEntry>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Section {
    pub href: String,
    pub size: usize,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TextAlign {
    Start,
    Center,
    End,
}

#[derive(Clone, Debug, PartialEq)]
pub struct FlowSpan {
    pub start: usize,
    pub end: usize,
    pub bold: bool,
    pub italic: bool,
    pub code: bool,
    pub underline: bool,
    pub strike: bool,
    pub scale: f32,
    pub link: Option<usize>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum BlockKind {
    Paragraph,
    Heading(u8),
    Quote,
    Code,
    ListItem,
    Rule,
    Image { href: String, alt: String },
}

#[derive(Clone, Debug, PartialEq)]
pub struct FlowBlock {
    pub kind: BlockKind,
    pub text: String,
    pub spans: Vec<FlowSpan>,
    pub align: TextAlign,
    pub indent_em: f32,
    pub above_em: f32,
    pub below_em: f32,
    pub keep_with_next: bool,
    /// Byte offset range in the section's concatenated flat text.
    pub byte_start: usize,
    pub byte_end: usize,
}

#[derive(Clone, Debug, Default)]
pub struct SectionFlow {
    pub blocks: Vec<FlowBlock>,
    pub full_text: String,
    pub links: Vec<String>,
    pub anchors: HashMap<String, usize>,
}

#[derive(Clone, Debug)]
enum BookSource {
    Zip(ZipArchive),
    Sample(HashMap<String, String>),
}

#[derive(Clone, Debug)]
pub struct EpubBook {
    pub title: String,
    pub authors: Vec<String>,
    pub toc: Vec<TocEntry>,
    pub sections: Vec<Section>,
    source: BookSource,
}

impl EpubBook {
    pub fn open_file(path: &Path) -> Result<Self, String> {
        let zip = ZipArchive::open_file(path)?;
        Self::from_zip(zip)
    }

    pub fn from_bytes(bytes: Vec<u8>) -> Result<Self, String> {
        let zip = ZipArchive::from_bytes(bytes)?;
        Self::from_zip(zip)
    }

    /// Creates an in-memory sample book for deterministic headless scenes/tests.
    pub fn from_sample(
        title: String,
        authors: Vec<String>,
        toc: Vec<TocEntry>,
        sections: Vec<(String, String)>,
    ) -> Self {
        let mut map = HashMap::new();
        let mut secs = Vec::with_capacity(sections.len());
        for (href, html) in sections {
            secs.push(Section {
                size: html.len().max(1),
                href: href.clone(),
            });
            map.insert(href, html);
        }
        Self {
            title,
            authors,
            toc,
            sections: secs,
            source: BookSource::Sample(map),
        }
    }

    fn from_zip(zip: ZipArchive) -> Result<Self, String> {
        if !zip.contains(CONTAINER_PATH) {
            return Err("the file is not an EPUB".to_string());
        }
        check_rights(&zip)?;
        let opf_path = parse_container(&zip)?;
        let opf_xml = zip
            .read_string(&opf_path)
            .map_err(|_| format!("the EPUB has a broken {opf_path}"))?;
        let parsed = parse_opf(&opf_xml, &opf_path)?;
        if parsed.spine.is_empty() {
            return Err("the EPUB has no sections".to_string());
        }

        let mut sections = Vec::with_capacity(parsed.spine.len());
        for idref in &parsed.spine {
            if let Some(item) = parsed.manifest.get(idref) {
                let size = zip.uncompressed_size(&item.href).max(1);
                sections.push(Section {
                    href: item.href.clone(),
                    size,
                });
            }
        }
        if sections.is_empty() {
            return Err("the EPUB has no readable sections".to_string());
        }

        let toc = load_toc(&zip, &parsed);
        Ok(Self {
            title: parsed.title,
            authors: parsed.authors,
            toc,
            sections,
            source: BookSource::Zip(zip),
        })
    }

    pub fn read_bytes(&self, href: &str) -> Option<Vec<u8>> {
        let (path, _) = split_href(href);
        match &self.source {
            BookSource::Zip(z) => z.read(path).ok(),
            BookSource::Sample(m) => m.get(path).map(|s| s.as_bytes().to_vec()),
        }
    }

    pub fn read_head(&self, href: &str, max_bytes: usize) -> Option<Vec<u8>> {
        let (path, _) = split_href(href);
        match &self.source {
            BookSource::Zip(z) => z.read_head(path, max_bytes).ok(),
            BookSource::Sample(m) => m.get(path).map(|s| {
                let bytes = s.as_bytes();
                bytes[..bytes.len().min(max_bytes)].to_vec()
            }),
        }
    }

    pub fn read_section(&self, index: usize) -> SectionFlow {
        let Some(sec) = self.sections.get(index) else {
            return SectionFlow::default();
        };
        let html = match &self.source {
            BookSource::Zip(z) => z.read_string(&sec.href).unwrap_or_default(),
            BookSource::Sample(m) => m.get(&sec.href).cloned().unwrap_or_default(),
        };
        parse_section_html(&html, &sec.href)
    }

    pub fn section_of(&self, href: &str) -> Option<usize> {
        let (path, _) = split_href(href);
        self.sections.iter().position(|s| s.href == path).or_else(|| {
            self.sections
                .iter()
                .position(|s| s.href.eq_ignore_ascii_case(path))
        })
    }

    pub fn section_ending_in(&self, href: &str) -> Option<usize> {
        let (path, _) = split_href(href);
        if let Some(exact) = self.section_of(path) {
            return Some(exact);
        }
        let suffix = format!("/{path}");
        self.sections
            .iter()
            .position(|s| s.href.ends_with(&suffix) || s.href.eq_ignore_ascii_case(path))
    }
}

pub fn split_href(href: &str) -> (&str, &str) {
    match href.find('#') {
        Some(i) => (&href[..i], &href[i + 1..]),
        None => (href, ""),
    }
}

pub fn is_external_href(href: &str) -> bool {
    let Some(colon) = href.find(':') else {
        return false;
    };
    colon > 0
        && href[..colon]
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.'))
}

pub fn resolve_href(base: &str, href: &str) -> String {
    let href = href.trim();
    if href.is_empty() || is_external_href(href) {
        return href.to_string();
    }
    let (path, fragment) = split_href(href);
    let base_path = split_href(base).0;
    let mut parts: Vec<String> = Vec::new();
    if path.is_empty() {
        parts.extend(
            base_path
                .split('/')
                .filter(|s| !s.is_empty())
                .map(str::to_string),
        );
    } else {
        if !path.starts_with('/') {
            let mut base_parts: Vec<&str> = base_path.split('/').collect();
            if !base_parts.is_empty() {
                base_parts.pop();
            }
            for p in base_parts {
                if !p.is_empty() {
                    parts.push(p.to_string());
                }
            }
        }
        let decoded = path_of(path).replace('\\', "/");
        for part in decoded.split('/') {
            match part {
                "" | "." => {}
                ".." => {
                    parts.pop();
                }
                other => parts.push(other.to_string()),
            }
        }
    }
    let mut out = parts.join("/");
    if !fragment.is_empty() {
        out.push('#');
        out.push_str(fragment);
    }
    out
}

fn local_name(raw: &[u8]) -> String {
    let s = String::from_utf8_lossy(raw);
    match s.rfind(':') {
        Some(i) => s[i + 1..].to_ascii_lowercase(),
        None => s.to_ascii_lowercase(),
    }
}

fn attr_value(e: &BytesStart<'_>, wanted: &str) -> Option<String> {
    for attr in e.attributes().flatten() {
        let key_raw = String::from_utf8_lossy(attr.key.as_ref());
        let key_local = match key_raw.rfind(':') {
            Some(i) => &key_raw[i + 1..],
            None => key_raw.as_ref(),
        };
        if key_raw.eq_ignore_ascii_case(wanted) || key_local.eq_ignore_ascii_case(wanted) {
            let val = String::from_utf8_lossy(&attr.value);
            return Some(decode_entities(&val));
        }
    }
    None
}

fn check_rights(zip: &ZipArchive) -> Result<(), String> {
    if zip.contains("META-INF/rights.xml") {
        return Err("the book has DRM".to_string());
    }
    if !zip.contains("META-INF/encryption.xml") {
        return Ok(());
    }
    let xml = zip
        .read_string("META-INF/encryption.xml")
        .map_err(|_| "the EPUB has a broken encryption.xml".to_string())?;
    let mut reader = Reader::from_str(&xml);
    reader.config_mut().check_end_names = false;
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => {
                if local_name(e.name().as_ref()) == "encryptionmethod"
                    && let Some(alg) = attr_value(&e, "Algorithm")
                    && !OBFUSCATIONS.contains(&alg.as_str())
                {
                    return Err("the book has DRM".to_string());
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    Ok(())
}

fn parse_container(zip: &ZipArchive) -> Result<String, String> {
    let xml = zip
        .read_string(CONTAINER_PATH)
        .map_err(|_| "the EPUB has a broken META-INF/container.xml".to_string())?;
    let mut reader = Reader::from_str(&xml);
    reader.config_mut().check_end_names = false;
    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) | Ok(Event::Empty(e)) => {
                if local_name(e.name().as_ref()) == "rootfile"
                    && let Some(path) = attr_value(&e, "full-path")
                    && !path.is_empty()
                {
                    return Ok(path);
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    Err("the EPUB names no package".to_string())
}

struct ManifestItem {
    href: String,
    properties: Vec<String>,
}

struct ParsedOpf {
    title: String,
    authors: Vec<String>,
    manifest: HashMap<String, ManifestItem>,
    spine: Vec<String>,
    ncx_id: Option<String>,
}

fn parse_opf(xml: &str, opf_path: &str) -> Result<ParsedOpf, String> {
    let mut title = String::new();
    let mut authors = Vec::new();
    let mut manifest = HashMap::new();
    let mut spine = Vec::new();
    let mut ncx_id = None;

    let mut reader = Reader::from_str(xml);
    reader.config_mut().check_end_names = false;
    let mut current_meta_tag: Option<String> = None;
    let mut text_buf = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = local_name(e.name().as_ref());
                match tag.as_str() {
                    "title" | "creator" => {
                        current_meta_tag = Some(tag);
                        text_buf.clear();
                    }
                    "spine" => {
                        if let Some(toc) = attr_value(&e, "toc") {
                            ncx_id = Some(toc);
                        }
                    }
                    "item" => {
                        if let (Some(id), Some(href)) =
                            (attr_value(&e, "id"), attr_value(&e, "href"))
                        {
                            let props = attr_value(&e, "properties")
                                .map(|p| p.split_whitespace().map(str::to_string).collect())
                                .unwrap_or_default();
                            manifest.insert(
                                id,
                                ManifestItem {
                                    href: resolve_href(opf_path, &href),
                                    properties: props,
                                },
                            );
                        }
                    }
                    "itemref" => {
                        if let Some(idref) = attr_value(&e, "idref") {
                            spine.push(idref);
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Empty(e)) => {
                let tag = local_name(e.name().as_ref());
                match tag.as_str() {
                    "item" => {
                        if let (Some(id), Some(href)) =
                            (attr_value(&e, "id"), attr_value(&e, "href"))
                        {
                            let props = attr_value(&e, "properties")
                                .map(|p| p.split_whitespace().map(str::to_string).collect())
                                .unwrap_or_default();
                            manifest.insert(
                                id,
                                ManifestItem {
                                    href: resolve_href(opf_path, &href),
                                    properties: props,
                                },
                            );
                        }
                    }
                    "itemref" => {
                        if let Some(idref) = attr_value(&e, "idref") {
                            spine.push(idref);
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Text(t)) => {
                if current_meta_tag.is_some() {
                    text_buf.push_str(&decode_entities(&String::from_utf8_lossy(t.as_ref())));
                }
            }
            Ok(Event::GeneralRef(r)) => {
                if current_meta_tag.is_some() {
                    text_buf.push_str(&decode_general_ref(r.as_ref()));
                }
            }
            Ok(Event::CData(t)) => {
                if current_meta_tag.is_some() {
                    text_buf.push_str(&String::from_utf8_lossy(t.as_ref()));
                }
            }
            Ok(Event::End(e)) => {
                let tag = local_name(e.name().as_ref());
                if current_meta_tag.as_deref() == Some(tag.as_str()) {
                    let clean = collapse_ws(&text_buf);
                    if !clean.is_empty() {
                        match tag.as_str() {
                            "title" if title.is_empty() => title = clean,
                            "creator" => authors.push(clean),
                            _ => {}
                        }
                    }
                    current_meta_tag = None;
                    text_buf.clear();
                }
            }
            Ok(Event::Eof) => break,
            Err(_) => break,
            _ => {}
        }
    }

    Ok(ParsedOpf {
        title,
        authors,
        manifest,
        spine,
        ncx_id,
    })
}

fn load_toc(zip: &ZipArchive, opf: &ParsedOpf) -> Vec<TocEntry> {
    for item in opf.manifest.values() {
        if item.properties.iter().any(|p| p == "nav")
            && let Ok(html) = zip.read_string(&item.href)
        {
            let entries = parse_nav_toc(&html, &item.href);
            if !entries.is_empty() {
                return entries;
            }
        }
    }
    if let Some(id) = &opf.ncx_id
        && let Some(item) = opf.manifest.get(id)
        && let Ok(xml) = zip.read_string(&item.href)
    {
        return parse_ncx_toc(&xml, &item.href);
    }
    Vec::new()
}

fn parse_nav_toc(html: &str, base: &str) -> Vec<TocEntry> {
    let mut reader = Reader::from_str(html);
    reader.config_mut().check_end_names = false;
    let mut in_toc_nav = false;
    let mut nav_depth = 0usize;
    let mut stack: Vec<TocEntry> = Vec::new();
    let mut roots: Vec<TocEntry> = Vec::new();
    let mut capturing_label = false;
    let mut label_buf = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = local_name(e.name().as_ref());
                if !in_toc_nav {
                    if tag == "nav" {
                        let kind = format!(
                            "{} {}",
                            attr_value(&e, "type").unwrap_or_default(),
                            attr_value(&e, "role").unwrap_or_default()
                        );
                        if kind
                            .split_whitespace()
                            .any(|w| w == "toc" || w == "doc-toc")
                        {
                            in_toc_nav = true;
                            nav_depth = 1;
                        }
                    }
                    continue;
                }
                if tag == "nav" {
                    nav_depth += 1;
                } else if tag == "li" {
                    stack.push(TocEntry {
                        title: String::new(),
                        target: String::new(),
                        children: Vec::new(),
                    });
                } else if (tag == "a" || tag == "span")
                    && let Some(cur) = stack.last_mut()
                    && cur.title.is_empty()
                {
                    if let Some(href) = attr_value(&e, "href")
                        && !href.is_empty()
                    {
                        cur.target = resolve_href(base, &href);
                    }
                    capturing_label = true;
                    label_buf.clear();
                }
            }
            Ok(Event::Text(t)) if capturing_label => {
                label_buf.push_str(&decode_entities(&String::from_utf8_lossy(t.as_ref())));
            }
            Ok(Event::GeneralRef(r)) if capturing_label => {
                label_buf.push_str(&decode_general_ref(r.as_ref()));
            }
            Ok(Event::End(e)) if in_toc_nav => {
                let tag = local_name(e.name().as_ref());
                if (tag == "a" || tag == "span") && capturing_label {
                    if let Some(cur) = stack.last_mut() {
                        cur.title = collapse_ws(&label_buf);
                    }
                    capturing_label = false;
                    label_buf.clear();
                } else if tag == "li"
                    && let Some(entry) = stack.pop()
                {
                    if !entry.title.is_empty() || !entry.children.is_empty() {
                        if let Some(parent) = stack.last_mut() {
                            parent.children.push(entry);
                        } else {
                            roots.push(entry);
                        }
                    }
                } else if tag == "nav" {
                    nav_depth = nav_depth.saturating_sub(1);
                    if nav_depth == 0 {
                        break;
                    }
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    roots
}

fn parse_ncx_toc(xml: &str, base: &str) -> Vec<TocEntry> {
    let mut reader = Reader::from_str(xml);
    reader.config_mut().check_end_names = false;
    let mut stack: Vec<TocEntry> = Vec::new();
    let mut roots: Vec<TocEntry> = Vec::new();
    let mut in_text = false;
    let mut text_buf = String::new();

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = local_name(e.name().as_ref());
                if tag == "navpoint" {
                    stack.push(TocEntry {
                        title: String::new(),
                        target: String::new(),
                        children: Vec::new(),
                    });
                } else if tag == "text" && !stack.is_empty() {
                    in_text = true;
                    text_buf.clear();
                } else if tag == "content"
                    && let Some(cur) = stack.last_mut()
                    && let Some(src) = attr_value(&e, "src")
                {
                    cur.target = resolve_href(base, &src);
                }
            }
            Ok(Event::Empty(e)) => {
                let tag = local_name(e.name().as_ref());
                if tag == "content"
                    && let Some(cur) = stack.last_mut()
                    && let Some(src) = attr_value(&e, "src")
                {
                    cur.target = resolve_href(base, &src);
                }
            }
            Ok(Event::Text(t)) if in_text => {
                text_buf.push_str(&decode_entities(&String::from_utf8_lossy(t.as_ref())));
            }
            Ok(Event::GeneralRef(r)) if in_text => {
                text_buf.push_str(&decode_general_ref(r.as_ref()));
            }
            Ok(Event::End(e)) => {
                let tag = local_name(e.name().as_ref());
                if tag == "text" && in_text {
                    if let Some(cur) = stack.last_mut()
                        && cur.title.is_empty()
                    {
                        cur.title = collapse_ws(&text_buf);
                    }
                    in_text = false;
                    text_buf.clear();
                } else if tag == "navpoint"
                    && let Some(entry) = stack.pop()
                {
                    if let Some(parent) = stack.last_mut() {
                        parent.children.push(entry);
                    } else {
                        roots.push(entry);
                    }
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    roots
}

#[derive(Clone, Copy)]
struct InlineState {
    bold: bool,
    italic: bool,
    code: bool,
    underline: bool,
    strike: bool,
    scale: f32,
    link: Option<usize>,
}

impl Default for InlineState {
    fn default() -> Self {
        Self {
            bold: false,
            italic: false,
            code: false,
            underline: false,
            strike: false,
            scale: 1.0,
            link: None,
        }
    }
}

struct ListState {
    ordered: bool,
    next: usize,
}

struct SectionBuilder {
    base: String,
    blocks: Vec<FlowBlock>,
    full_text: String,
    links: Vec<String>,
    anchors: HashMap<String, usize>,
    cur_text: String,
    cur_spans: Vec<FlowSpan>,
    cur_kind: BlockKind,
    cur_align: TextAlign,
    cur_indent: f32,
    cur_above: f32,
    cur_below: f32,
    cur_keep: bool,
    pending_anchors: Vec<String>,
    pre_depth: usize,
    quote_depth: usize,
    lists: Vec<ListState>,
    pending_marker: Option<String>,
}

impl SectionBuilder {
    fn new(base: &str) -> Self {
        Self {
            base: base.to_string(),
            blocks: Vec::new(),
            full_text: String::new(),
            links: Vec::new(),
            anchors: HashMap::new(),
            cur_text: String::new(),
            cur_spans: Vec::new(),
            cur_kind: BlockKind::Paragraph,
            cur_align: TextAlign::Start,
            cur_indent: 0.0,
            cur_above: 0.0,
            cur_below: 0.8,
            cur_keep: false,
            pending_anchors: Vec::new(),
            pre_depth: 0,
            quote_depth: 0,
            lists: Vec::new(),
            pending_marker: None,
        }
    }

    fn flush_block(&mut self) {
        let trimmed = if self.pre_depth > 0 || self.cur_kind == BlockKind::Code {
            self.cur_text.trim_end_matches('\n').to_string()
        } else {
            self.cur_text.trim().to_string()
        };
        if trimmed.is_empty() {
            self.cur_text.clear();
            self.cur_spans.clear();
            return;
        }
        let lead_trimmed = if self.cur_kind == BlockKind::Code {
            0
        } else {
            self.cur_text.len() - self.cur_text.trim_start().len()
        };
        let end_limit = lead_trimmed + trimmed.len();
        let mut spans = Vec::new();
        for sp in self.cur_spans.drain(..) {
            let s = sp.start.saturating_sub(lead_trimmed).min(trimmed.len());
            let e = sp.end.min(end_limit).saturating_sub(lead_trimmed).min(trimmed.len());
            if s < e && trimmed.is_char_boundary(s) && trimmed.is_char_boundary(e) {
                spans.push(FlowSpan { start: s, end: e, ..sp });
            }
        }
        if !self.full_text.is_empty() {
            self.full_text.push('\n');
        }
        let byte_start = self.full_text.len();
        self.full_text.push_str(&trimmed);
        let byte_end = self.full_text.len();

        for id in self.pending_anchors.drain(..) {
            self.anchors.entry(id).or_insert(byte_start);
        }

        self.blocks.push(FlowBlock {
            kind: self.cur_kind.clone(),
            text: trimmed,
            spans,
            align: self.cur_align,
            indent_em: self.cur_indent,
            above_em: self.cur_above,
            below_em: self.cur_below,
            keep_with_next: self.cur_keep,
            byte_start,
            byte_end,
        });
        self.cur_text.clear();
        self.cur_kind = BlockKind::Paragraph;
        self.cur_align = TextAlign::Start;
        self.cur_indent = self.base_indent();
        self.cur_above = 0.0;
        self.cur_below = 0.8;
        self.cur_keep = false;
    }

    fn base_indent(&self) -> f32 {
        (self.quote_depth as f32 * 1.5) + (self.lists.len() as f32 * 1.4)
    }

    fn start_block(&mut self, kind: BlockKind, align: TextAlign, above: f32, below: f32, keep: bool) {
        self.flush_block();
        self.cur_kind = kind;
        self.cur_align = align;
        self.cur_indent = self.base_indent();
        self.cur_above = above;
        self.cur_below = below;
        self.cur_keep = keep;
    }

    fn push_text(&mut self, raw: &str, style: InlineState) {
        if !raw.trim().is_empty()
            && let Some(marker) = self.pending_marker.take()
        {
            self.cur_text.push_str(&marker);
        }
        let start = self.cur_text.len();
        if self.pre_depth > 0 {
            self.cur_text.push_str(raw);
        } else {
            let mut prev_ws = self.cur_text.ends_with(char::is_whitespace);
            for ch in raw.chars() {
                if ch.is_whitespace() {
                    if !prev_ws {
                        self.cur_text.push(' ');
                        prev_ws = true;
                    }
                } else {
                    self.cur_text.push(ch);
                    prev_ws = false;
                }
            }
        }
        let end = self.cur_text.len();
        if end > start
            && (style.bold
                || style.italic
                || style.code
                || style.underline
                || style.strike
                || (style.scale - 1.0).abs() > 0.01
                || style.link.is_some())
        {
            self.cur_spans.push(FlowSpan {
                start,
                end,
                bold: style.bold,
                italic: style.italic,
                code: style.code,
                underline: style.underline,
                strike: style.strike,
                scale: style.scale,
                link: style.link,
            });
        }
    }

    fn push_rule(&mut self) {
        self.flush_block();
        let at = self.full_text.len();
        for id in self.pending_anchors.drain(..) {
            self.anchors.entry(id).or_insert(at);
        }
        self.blocks.push(FlowBlock {
            kind: BlockKind::Rule,
            text: String::new(),
            spans: Vec::new(),
            align: TextAlign::Center,
            indent_em: 0.0,
            above_em: 0.9,
            below_em: 0.9,
            keep_with_next: false,
            byte_start: at,
            byte_end: at,
        });
    }

    fn push_image(&mut self, raw_src: &str, alt: String) {
        if raw_src.trim().is_empty() {
            return;
        }
        self.flush_block();
        let href = resolve_href(&self.base, raw_src);
        let at = self.full_text.len();
        for id in self.pending_anchors.drain(..) {
            self.anchors.entry(id).or_insert(at);
        }
        self.blocks.push(FlowBlock {
            kind: BlockKind::Image { href, alt },
            text: String::new(),
            spans: Vec::new(),
            align: TextAlign::Center,
            indent_em: 0.0,
            above_em: 0.8,
            below_em: 0.8,
            keep_with_next: false,
            byte_start: at,
            byte_end: at,
        });
    }
}

pub fn parse_section_html(html: &str, base_href: &str) -> SectionFlow {
    let mut reader = Reader::from_str(html);
    reader.config_mut().check_end_names = false;
    let mut b = SectionBuilder::new(base_href);
    let mut skip_depth = 0usize;
    let mut style_stack: Vec<(String, InlineState)> = Vec::new();
    let mut cur_style = InlineState::default();

    let handle_open = |tag: &str,
                       e: &BytesStart<'_>,
                       is_empty: bool,
                       b: &mut SectionBuilder,
                       skip_depth: &mut usize,
                       style_stack: &mut Vec<(String, InlineState)>,
                       cur_style: &mut InlineState| {
        if *skip_depth > 0 {
            if !is_empty && matches!(tag, "head" | "script" | "style" | "title" | "template") {
                *skip_depth += 1;
            }
            return;
        }
        if matches!(tag, "head" | "script" | "style" | "title" | "template") {
            if !is_empty {
                *skip_depth = 1;
            }
            return;
        }
        if let Some(id) = attr_value(e, "id").filter(|s| !s.is_empty()) {
            let offset = if b.cur_text.trim().is_empty() {
                None
            } else {
                Some(
                    b.full_text.len()
                        + usize::from(!b.full_text.is_empty())
                        + b.cur_text.trim_start().len(),
                )
            };
            if let Some(at) = offset {
                b.anchors.entry(id).or_insert(at);
            } else {
                b.pending_anchors.push(id);
            }
        }

        let align_attr = attr_value(e, "align")
            .or_else(|| {
                attr_value(e, "style").and_then(|s| {
                    let low = s.to_ascii_lowercase();
                    if low.contains("text-align:center") || low.contains("text-align: center") {
                        Some("center".to_string())
                    } else if low.contains("text-align:right") || low.contains("text-align: right") {
                        Some("right".to_string())
                    } else {
                        None
                    }
                })
            })
            .unwrap_or_default();
        let align = if align_attr.eq_ignore_ascii_case("center") || tag == "center" {
            TextAlign::Center
        } else if align_attr.eq_ignore_ascii_case("right") {
            TextAlign::End
        } else {
            TextAlign::Start
        };

        match tag {
            "br" => {
                if !b.cur_text.is_empty() {
                    b.cur_text.push('\n');
                }
                return;
            }
            "hr" => {
                b.push_rule();
                return;
            }
            "img" => {
                if let Some(src) = attr_value(e, "src") {
                    let alt = attr_value(e, "alt").unwrap_or_default();
                    b.push_image(&src, alt);
                }
                return;
            }
            "image" => {
                if let Some(src) = attr_value(e, "href") {
                    b.push_image(&src, String::new());
                }
                return;
            }
            "h1" | "h2" | "h3" | "h4" | "h5" | "h6" => {
                let level = tag.as_bytes()[1].saturating_sub(b'0').clamp(1, 6);
                let (above, below) = match level {
                    1 => (1.2, 0.8),
                    2 => (1.0, 0.65),
                    _ => (0.85, 0.5),
                };
                b.start_block(BlockKind::Heading(level), align, above, below, true);
            }
            "blockquote" => {
                if !is_empty {
                    b.quote_depth += 1;
                }
                b.start_block(BlockKind::Quote, align, 0.8, 0.8, false);
            }
            "pre" => {
                if !is_empty {
                    b.pre_depth += 1;
                }
                b.start_block(BlockKind::Code, TextAlign::Start, 0.8, 0.8, false);
            }
            "ul" => {
                b.flush_block();
                if !is_empty {
                    b.lists.push(ListState {
                        ordered: false,
                        next: 1,
                    });
                }
            }
            "ol" => {
                b.flush_block();
                if !is_empty {
                    let start = attr_value(e, "start")
                        .and_then(|s| s.trim().parse::<usize>().ok())
                        .unwrap_or(1);
                    b.lists.push(ListState {
                        ordered: true,
                        next: start,
                    });
                }
            }
            "li" => {
                let marker = if let Some(list) = b.lists.last_mut() {
                    if list.ordered {
                        let m = format!("{}. ", list.next);
                        list.next += 1;
                        m
                    } else {
                        "• ".to_string()
                    }
                } else {
                    "• ".to_string()
                };
                b.start_block(BlockKind::ListItem, align, 0.25, 0.35, false);
                b.pending_marker = Some(marker);
            }
            "p" | "div" | "section" | "article" | "header" | "footer" | "figure" | "figcaption"
            | "center" | "dt" | "dd" | "tr" => {
                let kind = if b.quote_depth > 0 {
                    BlockKind::Quote
                } else {
                    BlockKind::Paragraph
                };
                b.start_block(kind, align, 0.0, 0.85, false);
            }
            _ => {}
        }

        if is_empty {
            return;
        }

        let prev = *cur_style;
        match tag {
            "b" | "strong" | "dt" | "th" => cur_style.bold = true,
            "i" | "em" | "cite" | "dfn" | "var" | "address" => cur_style.italic = true,
            "u" | "ins" => cur_style.underline = true,
            "s" | "del" | "strike" => cur_style.strike = true,
            "code" | "tt" | "kbd" | "samp" => cur_style.code = true,
            "small" => cur_style.scale *= 0.85,
            "big" => cur_style.scale *= 1.18,
            "sup" | "sub" => cur_style.scale *= 0.78,
            "a" => {
                if let Some(href) = attr_value(e, "href").filter(|s| !s.is_empty()) {
                    let resolved = resolve_href(&b.base, &href);
                    let idx = b.links.len();
                    b.links.push(resolved);
                    cur_style.link = Some(idx);
                }
            }
            _ => {}
        }
        style_stack.push((tag.to_string(), prev));
    };

    loop {
        match reader.read_event() {
            Ok(Event::Start(e)) => {
                let tag = local_name(e.name().as_ref());
                handle_open(
                    &tag,
                    &e,
                    false,
                    &mut b,
                    &mut skip_depth,
                    &mut style_stack,
                    &mut cur_style,
                );
            }
            Ok(Event::Empty(e)) => {
                let tag = local_name(e.name().as_ref());
                handle_open(
                    &tag,
                    &e,
                    true,
                    &mut b,
                    &mut skip_depth,
                    &mut style_stack,
                    &mut cur_style,
                );
            }
            Ok(Event::Text(t)) if skip_depth == 0 => {
                let decoded = decode_entities(&String::from_utf8_lossy(t.as_ref()));
                b.push_text(&decoded, cur_style);
            }
            Ok(Event::GeneralRef(r)) if skip_depth == 0 => {
                b.push_text(&decode_general_ref(r.as_ref()), cur_style);
            }
            Ok(Event::CData(t)) if skip_depth == 0 => {
                let s = String::from_utf8_lossy(t.as_ref());
                b.push_text(&s, cur_style);
            }
            Ok(Event::End(e)) => {
                let tag = local_name(e.name().as_ref());
                if skip_depth > 0 {
                    if matches!(tag.as_str(), "head" | "script" | "style" | "title" | "template") {
                        skip_depth -= 1;
                    }
                    continue;
                }
                if let Some(pos) = style_stack.iter().rposition(|(t, _)| t == &tag) {
                    cur_style = style_stack[pos].1;
                    style_stack.truncate(pos);
                }
                match tag.as_str() {
                    "blockquote" => {
                        b.flush_block();
                        b.quote_depth = b.quote_depth.saturating_sub(1);
                    }
                    "pre" => {
                        b.flush_block();
                        b.pre_depth = b.pre_depth.saturating_sub(1);
                    }
                    "ul" | "ol" => {
                        b.flush_block();
                        b.lists.pop();
                    }
                    "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "p" | "div" | "section"
                    | "article" | "header" | "footer" | "figure" | "figcaption" | "center"
                    | "li" | "dt" | "dd" | "tr" => {
                        b.flush_block();
                    }
                    _ => {}
                }
            }
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }

    b.flush_block();
    let end_off = b.full_text.len();
    for id in b.pending_anchors.drain(..) {
        b.anchors.entry(id).or_insert(end_off);
    }

    SectionFlow {
        blocks: b.blocks,
        full_text: b.full_text,
        links: b.links,
        anchors: b.anchors,
    }
}

fn collapse_ws(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

pub fn decode_entities(input: &str) -> String {
    if !input.contains('&') {
        return input.to_string();
    }
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(amp) = rest.find('&') {
        out.push_str(&rest[..amp]);
        let after = &rest[amp + 1..];
        if let Some(semi) = after.find(';')
            && semi <= 12
            && let Some(decoded) = decode_entity(&after[..semi])
        {
            out.push_str(decoded.as_str());
            rest = &after[semi + 1..];
            continue;
        }
        out.push('&');
        rest = after;
    }
    out.push_str(rest);
    out
}

fn decode_general_ref(raw: &[u8]) -> String {
    let s = String::from_utf8_lossy(raw);
    decode_entity(&s).unwrap_or_else(|| format!("&{s};"))
}

fn decode_entity(ent: &str) -> Option<String> {
    if let Some(hex) = ent.strip_prefix("#x").or_else(|| ent.strip_prefix("#X")) {
        let code = u32::from_str_radix(hex, 16).ok()?;
        return char::from_u32(code).map(|c| c.to_string());
    }
    if let Some(dec) = ent.strip_prefix('#') {
        let code = dec.parse::<u32>().ok()?;
        return char::from_u32(code).map(|c| c.to_string());
    }
    let s = match ent {
        "amp" => "&",
        "lt" => "<",
        "gt" => ">",
        "quot" => "\"",
        "apos" => "'",
        "nbsp" => "\u{00A0}",
        "ensp" => "\u{2002}",
        "emsp" => "\u{2003}",
        "thinsp" => "\u{2009}",
        "mdash" => "—",
        "ndash" => "–",
        "hellip" => "…",
        "lsquo" => "‘",
        "rsquo" => "’",
        "ldquo" => "“",
        "rdquo" => "”",
        "laquo" => "«",
        "raquo" => "»",
        "bull" => "•",
        "middot" => "·",
        "copy" => "©",
        "reg" => "®",
        "trade" => "™",
        "sect" => "§",
        "para" => "¶",
        "deg" => "°",
        "times" => "×",
        "divide" => "÷",
        "plusmn" => "±",
        "eacute" => "é",
        "egrave" => "è",
        "ecirc" => "ê",
        "aacute" => "á",
        "agrave" => "à",
        "acirc" => "â",
        "oacute" => "ó",
        "ocirc" => "ô",
        "uacute" => "ú",
        "ucirc" => "û",
        "uuml" => "ü",
        "ouml" => "ö",
        "auml" => "ä",
        "ntilde" => "ñ",
        "ccedil" => "ç",
        "aelig" => "æ",
        "oelig" => "œ",
        "szlig" => "ß",
        _ => return None,
    };
    Some(s.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::book::zip::build_test_zip;

    #[test]
    fn parses_minimal_epub_and_toc() {
        let container = br#"<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>"#;
        let opf = br#"<?xml version="1.0"?>
<package version="3.0" xmlns="http://www.idpf.org/2007/opf">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Moby-Dick</dc:title>
    <dc:creator>Herman Melville</dc:creator>
    <dc:language>en</dc:language>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="ch1"/>
  </spine>
</package>"#;
        let nav = br#"<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<body><nav epub:type="toc"><ol><li><a href="ch1.xhtml#loomings">I: Loomings</a></li></ol></nav></body></html>"#;
        let ch1 = br#"<html xmlns="http://www.w3.org/1999/xhtml">
<body><h1 id="loomings">Chapter 1. Loomings</h1><p>Call me <em>Ishmael</em>&mdash;some years ago.</p></body></html>"#;

        let bytes = build_test_zip(&[
            ("META-INF/container.xml", container),
            ("OEBPS/content.opf", opf),
            ("OEBPS/nav.xhtml", nav),
            ("OEBPS/ch1.xhtml", ch1),
        ]);
        let book = EpubBook::from_bytes(bytes).expect("open epub");
        assert_eq!(book.title, "Moby-Dick");
        assert_eq!(book.authors, vec!["Herman Melville"]);
        assert_eq!(book.toc.len(), 1);
        assert_eq!(book.toc[0].title, "I: Loomings");
        assert_eq!(book.toc[0].target, "OEBPS/ch1.xhtml#loomings");

        let flow = book.read_section(0);
        assert_eq!(flow.blocks.len(), 2);
        assert_eq!(flow.blocks[0].text, "Chapter 1. Loomings");
        assert_eq!(flow.blocks[1].text, "Call me Ishmael—some years ago.");
        assert_eq!(flow.anchors.get("loomings"), Some(&0));
        assert!(flow.blocks[1].spans.iter().any(|s| s.italic));
    }
}
