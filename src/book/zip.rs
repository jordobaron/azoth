//! Minimal, safe, on-demand ZIP reader for EPUB archives (Stored & Deflate).
//! Keeps no open OS file handle between reads so `.epub` files stay movable on Windows.

use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

use flate2::read::DeflateDecoder;

const EOCD_SIG: u32 = 0x0605_4b50;
const CD_SIG: u32 = 0x0201_4b50;
const LOCAL_SIG: u32 = 0x0403_4b50;
const MAX_EOCD_SCAN: usize = 65_557;
const MAX_UNCOMPRESSED: usize = 64 * 1024 * 1024;

#[derive(Clone, Debug)]
struct ZipEntry {
    method: u16,
    compressed_size: u64,
    uncompressed_size: u64,
    local_header_offset: u64,
}

#[derive(Clone, Debug)]
enum Source {
    File(PathBuf),
    Memory(Vec<u8>),
}

#[derive(Clone, Debug)]
pub struct ZipArchive {
    source: Source,
    entries: HashMap<String, ZipEntry>,
    lower_index: HashMap<String, String>,
}

fn le16(b: &[u8], at: usize) -> u16 {
    u16::from_le_bytes([b[at], b[at + 1]])
}

fn le32(b: &[u8], at: usize) -> u32 {
    u32::from_le_bytes([b[at], b[at + 1], b[at + 2], b[at + 3]])
}

impl ZipArchive {
    pub fn open_file(path: &Path) -> Result<Self, String> {
        let mut f = File::open(path).map_err(|e| format!("cannot read book: {e}"))?;
        let file_len = f
            .metadata()
            .map_err(|e| format!("cannot inspect book: {e}"))?
            .len();
        let tail_len = (file_len as usize).min(MAX_EOCD_SCAN);
        if tail_len < 22 {
            return Err("the EPUB is truncated".to_string());
        }
        let tail_start = file_len - tail_len as u64;
        f.seek(SeekFrom::Start(tail_start))
            .map_err(|e| format!("cannot seek book: {e}"))?;
        let mut tail = vec![0u8; tail_len];
        f.read_exact(&mut tail)
            .map_err(|e| format!("cannot read book: {e}"))?;
        let (cd_offset, cd_size) = find_eocd(&tail)?;
        if cd_offset + cd_size > file_len {
            return Err("the EPUB central directory is out of bounds".to_string());
        }
        f.seek(SeekFrom::Start(cd_offset))
            .map_err(|e| format!("cannot seek book: {e}"))?;
        let mut cd = vec![0u8; cd_size as usize];
        f.read_exact(&mut cd)
            .map_err(|e| format!("cannot read book directory: {e}"))?;
        let (entries, lower_index) = parse_central_dir(&cd)?;
        Ok(Self {
            source: Source::File(path.to_path_buf()),
            entries,
            lower_index,
        })
    }

    pub fn from_bytes(bytes: Vec<u8>) -> Result<Self, String> {
        if bytes.len() < 22 {
            return Err("the EPUB is truncated".to_string());
        }
        let tail_len = bytes.len().min(MAX_EOCD_SCAN);
        let tail = &bytes[bytes.len() - tail_len..];
        let (cd_offset, cd_size) = find_eocd(tail)?;
        let cd_start = cd_offset as usize;
        let cd_end = cd_start
            .checked_add(cd_size as usize)
            .ok_or_else(|| "the EPUB directory overflows".to_string())?;
        if cd_end > bytes.len() {
            return Err("the EPUB central directory is out of bounds".to_string());
        }
        let (entries, lower_index) = parse_central_dir(&bytes[cd_start..cd_end])?;
        Ok(Self {
            source: Source::Memory(bytes),
            entries,
            lower_index,
        })
    }

    pub fn contains(&self, name: &str) -> bool {
        let key = normalize_zip_path(name);
        self.entries.contains_key(&key) || self.lower_index.contains_key(&key.to_lowercase())
    }

    pub fn uncompressed_size(&self, name: &str) -> usize {
        self.lookup(name)
            .map_or(0, |e| e.uncompressed_size.min(usize::MAX as u64) as usize)
    }

    fn lookup(&self, name: &str) -> Option<&ZipEntry> {
        let key = normalize_zip_path(name);
        self.entries.get(&key).or_else(|| {
            self.lower_index
                .get(&key.to_lowercase())
                .and_then(|actual| self.entries.get(actual))
        })
    }

    pub fn read(&self, name: &str) -> Result<Vec<u8>, String> {
        self.read_limit(name, MAX_UNCOMPRESSED)
    }

    /// Reads at most `max_bytes` decompressed bytes of an entry (fast path for
    /// reading image header dimensions without inflating large images).
    pub fn read_head(&self, name: &str, max_bytes: usize) -> Result<Vec<u8>, String> {
        self.read_limit(name, max_bytes.min(MAX_UNCOMPRESSED))
    }

    fn read_limit(&self, name: &str, limit: usize) -> Result<Vec<u8>, String> {
        let entry = self
            .lookup(name)
            .ok_or_else(|| format!("missing EPUB entry: {name}"))?;
        if limit == MAX_UNCOMPRESSED && entry.uncompressed_size as usize > MAX_UNCOMPRESSED {
            return Err(format!("EPUB entry too large: {name}"));
        }
        let compressed = match &self.source {
            Source::Memory(buf) => read_local_from_slice(buf, entry)?,
            Source::File(path) => read_local_from_file(path, entry)?,
        };
        match entry.method {
            0 => {
                let end = compressed.len().min(limit);
                Ok(compressed[..end].to_vec())
            }
            8 => {
                let decoder = DeflateDecoder::new(&compressed[..]);
                let cap = (entry.uncompressed_size as usize).min(limit).min(1 << 20);
                let mut out = Vec::with_capacity(cap);
                let _ = decoder.take(limit as u64).read_to_end(&mut out);
                Ok(out)
            }
            m => Err(format!("unsupported ZIP method {m} in {name}")),
        }
    }

    pub fn read_string(&self, name: &str) -> Result<String, String> {
        let bytes = self.read(name)?;
        Ok(String::from_utf8_lossy(&bytes).into_owned())
    }
}

fn normalize_zip_path(name: &str) -> String {
    name.trim_start_matches('/').replace('\\', "/")
}

fn find_eocd(tail: &[u8]) -> Result<(u64, u64), String> {
    if tail.len() < 22 {
        return Err("the EPUB is not a ZIP archive".to_string());
    }
    let mut pos = tail.len() - 22;
    loop {
        if le32(tail, pos) == EOCD_SIG {
            let comment_len = le16(tail, pos + 20) as usize;
            if pos + 22 + comment_len == tail.len() {
                let cd_size = le32(tail, pos + 12) as u64;
                let cd_offset = le32(tail, pos + 16) as u64;
                return Ok((cd_offset, cd_size));
            }
        }
        if pos == 0 {
            break;
        }
        pos -= 1;
    }
    Err("the file is not a valid EPUB archive".to_string())
}

type CentralDir = (HashMap<String, ZipEntry>, HashMap<String, String>);

fn parse_central_dir(cd: &[u8]) -> Result<CentralDir, String> {
    let mut entries = HashMap::new();
    let mut lower = HashMap::new();
    let mut pos = 0usize;
    while pos + 46 <= cd.len() {
        if le32(cd, pos) != CD_SIG {
            return Err("the EPUB directory is broken".to_string());
        }
        let method = le16(cd, pos + 10);
        let compressed_size = le32(cd, pos + 20) as u64;
        let uncompressed_size = le32(cd, pos + 24) as u64;
        let name_len = le16(cd, pos + 28) as usize;
        let extra_len = le16(cd, pos + 30) as usize;
        let comment_len = le16(cd, pos + 32) as usize;
        let local_header_offset = le32(cd, pos + 42) as u64;
        let name_start = pos + 46;
        let next = name_start + name_len + extra_len + comment_len;
        if next > cd.len() {
            return Err("the EPUB directory entry is truncated".to_string());
        }
        let raw_name = String::from_utf8_lossy(&cd[name_start..name_start + name_len]);
        let name = normalize_zip_path(&raw_name);
        lower.insert(name.to_lowercase(), name.clone());
        entries.insert(
            name,
            ZipEntry {
                method,
                compressed_size,
                uncompressed_size,
                local_header_offset,
            },
        );
        pos = next;
    }
    Ok((entries, lower))
}

fn read_local_from_slice(buf: &[u8], entry: &ZipEntry) -> Result<Vec<u8>, String> {
    let off = entry.local_header_offset as usize;
    if off + 30 > buf.len() || le32(buf, off) != LOCAL_SIG {
        return Err("broken local ZIP header".to_string());
    }
    let name_len = le16(buf, off + 26) as usize;
    let extra_len = le16(buf, off + 28) as usize;
    let data_start = off + 30 + name_len + extra_len;
    let data_end = data_start
        .checked_add(entry.compressed_size as usize)
        .ok_or_else(|| "ZIP entry overflows".to_string())?;
    if data_end > buf.len() {
        return Err("ZIP entry is truncated".to_string());
    }
    Ok(buf[data_start..data_end].to_vec())
}

fn read_local_from_file(path: &Path, entry: &ZipEntry) -> Result<Vec<u8>, String> {
    let mut f = fs::File::open(path).map_err(|e| format!("cannot open book: {e}"))?;
    f.seek(SeekFrom::Start(entry.local_header_offset))
        .map_err(|e| format!("cannot seek book: {e}"))?;
    let mut hdr = [0u8; 30];
    f.read_exact(&mut hdr)
        .map_err(|e| format!("cannot read local header: {e}"))?;
    if le32(&hdr, 0) != LOCAL_SIG {
        return Err("broken local ZIP header".to_string());
    }
    let skip = (le16(&hdr, 26) as i64) + (le16(&hdr, 28) as i64);
    f.seek(SeekFrom::Current(skip))
        .map_err(|e| format!("cannot seek entry data: {e}"))?;
    let mut data = vec![0u8; entry.compressed_size as usize];
    f.read_exact(&mut data)
        .map_err(|e| format!("cannot read entry data: {e}"))?;
    Ok(data)
}

/// Builds a tiny valid Stored ZIP archive in memory (used by unit tests).
#[cfg(test)]
pub fn build_test_zip(files: &[(&str, &[u8])]) -> Vec<u8> {
    let mut out = Vec::new();
    let mut cd = Vec::new();
    for &(name, data) in files {
        let local_off = out.len() as u32;
        let name_bytes = name.as_bytes();
        let len = data.len() as u32;
        out.extend_from_slice(&LOCAL_SIG.to_le_bytes());
        out.extend_from_slice(&20u16.to_le_bytes()); // version
        out.extend_from_slice(&0u16.to_le_bytes()); // flags
        out.extend_from_slice(&0u16.to_le_bytes()); // method = Stored
        out.extend_from_slice(&0u32.to_le_bytes()); // time/date
        out.extend_from_slice(&0u32.to_le_bytes()); // crc
        out.extend_from_slice(&len.to_le_bytes());
        out.extend_from_slice(&len.to_le_bytes());
        out.extend_from_slice(&(name_bytes.len() as u16).to_le_bytes());
        out.extend_from_slice(&0u16.to_le_bytes());
        out.extend_from_slice(name_bytes);
        out.extend_from_slice(data);

        cd.extend_from_slice(&CD_SIG.to_le_bytes());
        cd.extend_from_slice(&20u16.to_le_bytes());
        cd.extend_from_slice(&20u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u32.to_le_bytes());
        cd.extend_from_slice(&0u32.to_le_bytes());
        cd.extend_from_slice(&len.to_le_bytes());
        cd.extend_from_slice(&len.to_le_bytes());
        cd.extend_from_slice(&(name_bytes.len() as u16).to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u16.to_le_bytes());
        cd.extend_from_slice(&0u32.to_le_bytes());
        cd.extend_from_slice(&local_off.to_le_bytes());
        cd.extend_from_slice(name_bytes);
    }
    let cd_off = out.len() as u32;
    let cd_size = cd.len() as u32;
    let count = files.len() as u16;
    out.extend_from_slice(&cd);
    out.extend_from_slice(&EOCD_SIG.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());
    out.extend_from_slice(&count.to_le_bytes());
    out.extend_from_slice(&count.to_le_bytes());
    out.extend_from_slice(&cd_size.to_le_bytes());
    out.extend_from_slice(&cd_off.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes());
    out
}
