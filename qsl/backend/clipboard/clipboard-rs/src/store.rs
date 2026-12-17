// store — 剪贴板多模态 SQLite 存储、内容寻址去重、缩略图生成与 MIME 还原共享模块
//
// 路径：
//   ~/.local/share/qsl/clipboard/history.db   SQLite WAL 历史表
//   ~/.local/share/qsl/clipboard/blobs/       原始位图内容寻址仓库（上限 500 MiB LRU）
//   ~/.cache/qsl/thumbs/                      缩略图缓存（与 shotctl 共享目录）
//   ~/.cache/qsl/clipboard-list.json          UI 秒开元数据缓存
//   $XDG_RUNTIME_DIR/qsl/clipd.sock           clipd ↔ clipboardctl 本地 IPC 套接字

#![allow(dead_code)]

use image::GenericImageView;
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs::{self, File};
use std::io::Read;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

static TMP_SEQ: AtomicU64 = AtomicU64::new(0);

pub const DEFAULT_LIMIT: usize = 300;
pub const MAX_TEXT_FILE_ENTRIES: i64 = 2000;
pub const MAX_BLOB_BYTES: i64 = 500 * 1024 * 1024; // 500 MiB
pub const MAX_IMAGE_INGEST_BYTES: usize = 64 * 1024 * 1024; // 64 MiB
pub const THUMB_MAX: u32 = 384;
pub const SENTINEL_MIME: &str = "application/x-qsl-clipd";

const VIDEO_EXTS: &[&str] = &[
    "mp4", "mkv", "webm", "avi", "mov", "flv", "wmv", "m4v", "3gp", "ogv", "ts", "m2ts",
];
const IMAGE_EXTS: &[&str] = &["png", "jpg", "jpeg", "webp", "gif", "bmp", "avif"];

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ClipEntry {
    pub id: String,
    pub kind: String, // text | image | video_file | image_file | files
    pub mime: String,
    pub preview: String,
    pub thumb: String,
    pub width: u32,
    pub height: u32,
    pub duration: f64,
    pub size_bytes: i64,
    pub file_count: i64,
    pub paths: Vec<String>,
    pub source_path: String,
    pub created_at: i64,
}

#[derive(Debug, Clone)]
pub struct StoredRecord {
    pub id: i64,
    pub kind: String,
    pub mime: String,
    pub text_body: String,
    pub uris: Vec<String>,
    pub source_path: String,
    pub blob_path: String,
}

#[derive(Debug, Clone)]
pub enum OfferData {
    Bytes(Vec<u8>),
    File(PathBuf),
}

#[derive(Debug, Clone)]
pub struct SelectionPayload {
    pub mimes: Vec<(String, OfferData)>,
}

pub fn home_dir() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".into()))
}

pub fn xdg_data_home() -> PathBuf {
    env::var("XDG_DATA_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/share"))
}

pub fn xdg_cache_home() -> PathBuf {
    env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".cache"))
}

pub fn runtime_socket_path() -> PathBuf {
    let rt = env::var("XDG_RUNTIME_DIR")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "/tmp".into());
    PathBuf::from(rt).join("qsl/clipd.sock")
}

pub fn data_dir() -> PathBuf {
    xdg_data_home().join("qsl/clipboard")
}

pub fn blobs_dir() -> PathBuf {
    data_dir().join("blobs")
}

pub fn db_path() -> PathBuf {
    data_dir().join("history.db")
}

pub fn thumbs_dir() -> PathBuf {
    xdg_cache_home().join("qsl/thumbs")
}

pub fn list_cache_path() -> PathBuf {
    xdg_cache_home().join("qsl/clipboard-list.json")
}

pub fn now_unix() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

// 毫秒级单调排序戳：避免同一秒内连按两次复制时 updated_at 撞车导致顺序错乱
pub fn now_millis() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn next_tmp_tag() -> String {
    let seq = TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    format!("{}.{}", std::process::id(), seq)
}

pub fn sha256_hex(data: &[u8]) -> String {
    let mut h = Sha256::new();
    h.update(data);
    let out = h.finalize();
    let mut s = String::with_capacity(64);
    for b in out {
        use std::fmt::Write;
        let _ = write!(&mut s, "{:02x}", b);
    }
    s
}

pub fn open_db() -> Result<Connection, String> {
    fs::create_dir_all(data_dir()).map_err(|e| format!("mkdir data_dir: {e}"))?;
    let conn = Connection::open(db_path()).map_err(|e| format!("open db: {e}"))?;
    let _ = conn.pragma_update(None, "journal_mode", "WAL");
    let _ = conn.pragma_update(None, "synchronous", "NORMAL");
    let _ = conn.busy_timeout(std::time::Duration::from_millis(3000));
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS entries (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            hash TEXT NOT NULL UNIQUE,
            kind TEXT NOT NULL,
            mime TEXT NOT NULL,
            preview TEXT NOT NULL,
            text_body TEXT NOT NULL DEFAULT '',
            uris_json TEXT NOT NULL DEFAULT '[]',
            source_path TEXT NOT NULL DEFAULT '',
            blob_path TEXT NOT NULL DEFAULT '',
            thumb_path TEXT NOT NULL DEFAULT '',
            width INTEGER NOT NULL DEFAULT 0,
            height INTEGER NOT NULL DEFAULT 0,
            duration_secs REAL NOT NULL DEFAULT 0,
            size_bytes INTEGER NOT NULL DEFAULT 0,
            file_count INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_entries_updated ON entries(updated_at DESC);
        CREATE INDEX IF NOT EXISTS idx_entries_kind ON entries(kind, updated_at DESC);",
    )
    .map_err(|e| format!("init schema: {e}"))?;
    Ok(conn)
}

pub fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let h1 = (bytes[i + 1] as char).to_digit(16);
            let h2 = (bytes[i + 2] as char).to_digit(16);
            if let (Some(a), Some(b)) = (h1, h2) {
                out.push(((a << 4) | b) as u8);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).to_string()
}

pub fn percent_encode_path(path: &str) -> String {
    let mut out = String::with_capacity(path.len() + 16);
    for &b in path.as_bytes() {
        let keep = b.is_ascii_alphanumeric() || matches!(b, b'/' | b'-' | b'_' | b'.' | b'~');
        if keep {
            out.push(b as char);
        } else {
            use std::fmt::Write;
            let _ = write!(&mut out, "%{:02X}", b);
        }
    }
    out
}

pub fn path_to_file_uri(path: &str) -> String {
    if path.starts_with("file://") || path.contains("://") {
        path.to_string()
    } else {
        format!("file://{}", percent_encode_path(path))
    }
}

pub fn parse_uri_list(raw: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut seen = HashSet::new();
    for line in raw.lines() {
        let t = line.trim();
        if t.is_empty() || t.starts_with('#') {
            continue;
        }
        // 兼容 x-special/gnome-copied-files 首行的 copy / cut
        if t.eq_ignore_ascii_case("copy") || t.eq_ignore_ascii_case("cut") {
            continue;
        }
        let decoded = if let Some(rest) = t.strip_prefix("file://") {
            let path_part = rest
                .strip_prefix("localhost")
                .unwrap_or(rest);
            percent_decode(path_part)
        } else {
            t.to_string()
        };
        if !decoded.is_empty() && seen.insert(decoded.clone()) {
            out.push(decoded);
        }
    }
    out
}

fn ext_lower(path: &str) -> String {
    Path::new(path)
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default()
}

pub fn is_video_path(path: &str) -> bool {
    let ext = ext_lower(path);
    VIDEO_EXTS.contains(&ext.as_str())
}

pub fn is_image_path(path: &str) -> bool {
    let ext = ext_lower(path);
    IMAGE_EXTS.contains(&ext.as_str())
}

fn fast_image_dims_file(path: &Path) -> (u32, u32) {
    let mut f = match File::open(path) {
        Ok(f) => f,
        Err(_) => return (0, 0),
    };
    let mut hdr = [0u8; 32];
    if let Ok(n) = f.read(&mut hdr) {
        if n >= 24 && &hdr[0..8] == b"\x89PNG\r\n\x1a\n" && &hdr[12..16] == b"IHDR" {
            let w = u32::from_be_bytes([hdr[16], hdr[17], hdr[18], hdr[19]]);
            let h = u32::from_be_bytes([hdr[20], hdr[21], hdr[22], hdr[23]]);
            return (w, h);
        }
    }
    image::image_dimensions(path).unwrap_or((0, 0))
}

// 复用与 shotctl 一致的文件身份缩略图命名，避免截图在两边重复生成缩略图
pub fn ensure_file_image_thumb(path: &Path) -> String {
    let meta = match fs::metadata(path) {
        Ok(m) if m.is_file() => m,
        _ => return String::new(),
    };
    let key = format!(
        "{}:{}:{}",
        path.to_string_lossy(),
        meta.size(),
        meta.mtime_nsec()
    );
    let hash = sha256_hex(key.as_bytes());
    let dir = thumbs_dir();
    let out = dir.join(format!("shot_{}.jpg", &hash[..24]));
    if out.is_file() {
        return out.to_string_lossy().to_string();
    }
    let img = match image::open(path) {
        Ok(i) => i,
        Err(_) => return String::new(),
    };
    save_thumb_jpeg(&img, &out)
}

pub fn ensure_bytes_image_thumb(hash: &str, bytes: &[u8]) -> (String, u32, u32) {
    let dir = thumbs_dir();
    let out = dir.join(format!("clip_{}.jpg", &hash[..24]));
    let img = match image::load_from_memory(bytes) {
        Ok(i) => i,
        Err(_) => return (String::new(), 0, 0),
    };
    let (w, h) = img.dimensions();
    if out.is_file() {
        return (out.to_string_lossy().to_string(), w, h);
    }
    let thumb = save_thumb_jpeg(&img, &out);
    (thumb, w, h)
}

fn save_thumb_jpeg(img: &image::DynamicImage, out: &Path) -> String {
    if let Some(parent) = out.parent() {
        if fs::create_dir_all(parent).is_err() {
            return String::new();
        }
    }
    let rgb = img.thumbnail(THUMB_MAX, THUMB_MAX).to_rgb8();
    let tmp = out.with_extension(format!("{}.tmp.jpg", next_tmp_tag()));
    let ok = File::create(&tmp)
        .ok()
        .and_then(|mut f| {
            let mut enc = image::codecs::jpeg::JpegEncoder::new_with_quality(&mut f, 84);
            enc.encode_image(&rgb).ok()
        })
        .is_some();
    if ok && fs::rename(&tmp, out).is_ok() {
        out.to_string_lossy().to_string()
    } else {
        let _ = fs::remove_file(&tmp);
        if out.is_file() {
            out.to_string_lossy().to_string()
        } else {
            String::new()
        }
    }
}

fn run_with_timeout(mut cmd: Command, timeout_ms: u64) -> Option<std::process::Output> {
    cmd.stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    let mut child = cmd.spawn().ok()?;
    let deadline = std::time::Instant::now() + std::time::Duration::from_millis(timeout_ms);
    loop {
        match child.try_wait() {
            Ok(Some(_)) => return child.wait_with_output().ok(),
            Ok(None) => {
                if std::time::Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    return None;
                }
                std::thread::sleep(std::time::Duration::from_millis(20));
            }
            Err(_) => return None,
        }
    }
}

pub fn probe_and_thumb_video(path: &Path) -> (String, u32, u32, f64) {
    let meta = match fs::metadata(path) {
        Ok(m) if m.is_file() => m,
        _ => return (String::new(), 0, 0, 0.0),
    };
    let key = format!(
        "vid:{}:{}:{}",
        path.to_string_lossy(),
        meta.size(),
        meta.mtime_nsec()
    );
    let hash = sha256_hex(key.as_bytes());
    let dir = thumbs_dir();
    let out = dir.join(format!("vid_{}.jpg", &hash[..24]));

    let mut width = 0u32;
    let mut height = 0u32;
    let mut duration = 0.0f64;

    // 限制 probesize/analyzeduration + 3s 硬超时，避免超大/异常封装视频拖慢探测
    let mut probe = Command::new("ffprobe");
    probe
        .args([
            "-v",
            "error",
            "-probesize",
            "1M",
            "-analyzeduration",
            "1M",
            "-select_streams",
            "v:0",
            "-show_entries",
            "stream=width,height:format=duration",
            "-of",
            "json",
        ])
        .arg(path);
    if let Some(o) = run_with_timeout(probe, 3000) {
        if o.status.success() {
            if let Ok(v) = serde_json::from_slice::<serde_json::Value>(&o.stdout) {
                if let Some(s0) = v.get("streams").and_then(|s| s.get(0)) {
                    width = s0.get("width").and_then(|x| x.as_u64()).unwrap_or(0) as u32;
                    height = s0.get("height").and_then(|x| x.as_u64()).unwrap_or(0) as u32;
                }
                duration = v
                    .get("format")
                    .and_then(|f| f.get("duration"))
                    .and_then(|d| {
                        d.as_f64()
                            .or_else(|| d.as_str().and_then(|s| s.parse::<f64>().ok()))
                    })
                    .unwrap_or(0.0);
            }
        }
    }

    if out.is_file() {
        return (out.to_string_lossy().to_string(), width, height, duration);
    }
    let _ = fs::create_dir_all(&dir);
    let tmp = out.with_extension(format!("{}.tmp.jpg", next_tmp_tag()));
    let seek = if duration > 1.0 { "0.5" } else { "0.0" };
    // -noaccurate_seek + 输入侧 -ss + 跳过音轨/字幕轨 + 5s 硬超时，数 GB 4K 视频也可 <100ms 出帧
    let mut ff = Command::new("ffmpeg");
    ff.args([
        "-y",
        "-loglevel",
        "error",
        "-probesize",
        "1M",
        "-analyzeduration",
        "1M",
        "-noaccurate_seek",
        "-ss",
        seek,
        "-i",
    ])
    .arg(path)
    .args([
        "-an",
        "-sn",
        "-dn",
        "-threads",
        "2",
        "-vframes",
        "1",
        "-vf",
        "scale='min(384,iw)':-2",
        "-q:v",
        "4",
    ])
    .arg(&tmp);
    let ok = run_with_timeout(ff, 5000)
        .map(|o| o.status.success())
        .unwrap_or(false);

    let thumb = if ok && tmp.is_file() && fs::rename(&tmp, &out).is_ok() {
        out.to_string_lossy().to_string()
    } else {
        let _ = fs::remove_file(&tmp);
        String::new()
    };
    (thumb, width, height, duration)
}

fn make_text_preview(text: &str) -> String {
    let mut out = String::new();
    let mut prev_ws = false;
    for ch in text.trim().chars() {
        if ch.is_whitespace() {
            if !prev_ws {
                out.push(' ');
                prev_ws = true;
            }
        } else {
            out.push(ch);
            prev_ws = false;
        }
        if out.chars().count() >= 180 {
            break;
        }
    }
    out
}

pub fn ingest_text(conn: &Connection, text: &str) -> Result<Option<i64>, String> {
    if text.trim().is_empty() {
        return Ok(None);
    }
    let hash = format!("txt:{}", sha256_hex(text.as_bytes()));
    let preview = make_text_preview(text);
    let ts = now_unix();
    let ts_ms = now_millis();
    let size = text.len() as i64;
    conn.execute(
        "INSERT INTO entries (hash, kind, mime, preview, text_body, size_bytes, created_at, updated_at)
         VALUES (?1, 'text', 'text/plain;charset=utf-8', ?2, ?3, ?4, ?5, ?6)
         ON CONFLICT(hash) DO UPDATE SET updated_at = excluded.updated_at, preview = excluded.preview",
        params![hash, preview, text, size, ts, ts_ms],
    )
    .map_err(|e| format!("insert text: {e}"))?;
    let id: i64 = conn
        .query_row("SELECT id FROM entries WHERE hash = ?1", params![hash], |r| r.get(0))
        .map_err(|e| format!("select id: {e}"))?;
    enforce_quotas(conn);
    Ok(Some(id))
}

pub fn ingest_image_bytes(
    conn: &Connection,
    mime: &str,
    bytes: &[u8],
) -> Result<Option<i64>, String> {
    if bytes.is_empty() || bytes.len() > MAX_IMAGE_INGEST_BYTES {
        return Ok(None);
    }
    let content_hash = sha256_hex(bytes);
    let key_hash = format!("img:{}", content_hash);
    fs::create_dir_all(blobs_dir()).map_err(|e| format!("mkdir blobs: {e}"))?;
    let blob = blobs_dir().join(format!("{}.bin", content_hash));
    if !blob.is_file() {
        let tmp = blobs_dir().join(format!("{}.{}.tmp", content_hash, next_tmp_tag()));
        fs::write(&tmp, bytes).map_err(|e| format!("write blob: {e}"))?;
        let _ = fs::rename(&tmp, &blob);
        if tmp.exists() {
            let _ = fs::remove_file(&tmp);
        }
    }
    let (thumb, w, h) = ensure_bytes_image_thumb(&content_hash, bytes);
    let preview = format!("图片 {}×{} ({})", w, h, mime);
    let ts = now_unix();
    let ts_ms = now_millis();
    let blob_s = blob.to_string_lossy().to_string();
    conn.execute(
        "INSERT INTO entries (hash, kind, mime, preview, blob_path, thumb_path, width, height, size_bytes, created_at, updated_at)
         VALUES (?1, 'image', ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
         ON CONFLICT(hash) DO UPDATE SET
            updated_at = excluded.updated_at,
            thumb_path = CASE WHEN excluded.thumb_path != '' THEN excluded.thumb_path ELSE entries.thumb_path END,
            width = CASE WHEN excluded.width > 0 THEN excluded.width ELSE entries.width END,
            height = CASE WHEN excluded.height > 0 THEN excluded.height ELSE entries.height END",
        params![key_hash, mime, preview, blob_s, thumb, w as i64, h as i64, bytes.len() as i64, ts, ts_ms],
    )
    .map_err(|e| format!("insert image: {e}"))?;
    let id: i64 = conn
        .query_row("SELECT id FROM entries WHERE hash = ?1", params![key_hash], |r| r.get(0))
        .map_err(|e| format!("select id: {e}"))?;
    enforce_quotas(conn);
    Ok(Some(id))
}

// 零副本截图引用：先用 24B 文件头毫秒级入库，仅命中已有缓存缩略图；无缓存交由调用方后台补算
pub fn ingest_image_file_ref_fast(conn: &Connection, path: &Path) -> Result<Option<(i64, PathBuf, bool)>, String> {
    let md = fs::metadata(path).map_err(|e| format!("stat {}: {e}", path.display()))?;
    if !md.is_file() {
        return Ok(None);
    }
    let abs = fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    let abs_s = abs.to_string_lossy().to_string();
    let hash = format!("imgref:{}", sha256_hex(abs_s.as_bytes()));
    let (w, h) = fast_image_dims_file(&abs);
    // 命中已有 shotctl 缩略图则直接复用；没命中先入库空串，后台再生成不堵 IPC 线程
    let key = format!("{}:{}:{}", abs_s, md.size(), md.mtime_nsec());
    let cand_thumb = thumbs_dir().join(format!("shot_{}.jpg", &sha256_hex(key.as_bytes())[..24]));
    let has_thumb = cand_thumb.is_file();
    let thumb = if has_thumb {
        cand_thumb.to_string_lossy().to_string()
    } else {
        String::new()
    };
    let fname = abs
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "screenshot.png".into());
    let preview = format!("{} ({}×{})", fname, w, h);
    let mime = match ext_lower(&abs_s).as_str() {
        "jpg" | "jpeg" => "image/jpeg",
        "webp" => "image/webp",
        "gif" => "image/gif",
        _ => "image/png",
    };
    let ts = now_unix();
    let ts_ms = now_millis();
    conn.execute(
        "INSERT INTO entries (hash, kind, mime, preview, source_path, blob_path, thumb_path, width, height, size_bytes, created_at, updated_at)
         VALUES (?1, 'image', ?2, ?3, ?4, '', ?5, ?6, ?7, ?8, ?9, ?10)
         ON CONFLICT(hash) DO UPDATE SET
            updated_at = excluded.updated_at,
            thumb_path = CASE WHEN excluded.thumb_path != '' THEN excluded.thumb_path ELSE entries.thumb_path END,
            width = excluded.width,
            height = excluded.height,
            size_bytes = excluded.size_bytes",
        params![hash, mime, preview, abs_s, thumb, w as i64, h as i64, md.size() as i64, ts, ts_ms],
    )
    .map_err(|e| format!("insert image_ref: {e}"))?;
    let id: i64 = conn
        .query_row("SELECT id FROM entries WHERE hash = ?1", params![hash], |r| r.get(0))
        .map_err(|e| format!("select id: {e}"))?;
    Ok(Some((id, abs, !has_thumb)))
}

pub fn ingest_image_file_ref(conn: &Connection, path: &Path) -> Result<Option<i64>, String> {
    let Some((id, abs, need_thumb)) = ingest_image_file_ref_fast(conn, path)? else {
        return Ok(None);
    };
    if need_thumb {
        let thumb = ensure_file_image_thumb(&abs);
        if !thumb.is_empty() {
            let _ = conn.execute(
                "UPDATE entries SET thumb_path = ?1 WHERE id = ?2",
                params![thumb, id],
            );
        }
    }
    Ok(Some(id))
}

// 阶段 1（<2ms 瞬时入库）：不跑 ffmpeg/ffprobe，立刻落 SQLite 并让 Super+Z 可见可贴；
// 若是 video_file / image_file，返回 need_enrich 交由后台异步补封面与时长
pub fn ingest_uris_fast(conn: &Connection, raw: &str) -> Result<Option<(i64, String, Vec<String>)>, String> {
    let paths = parse_uri_list(raw);
    if paths.is_empty() {
        return Ok(None);
    }
    let key_str = paths.join("\n");
    let hash = format!("uri:{}", sha256_hex(key_str.as_bytes()));
    let uris_json = serde_json::to_string(&paths).unwrap_or_else(|_| "[]".into());
    let file_count = paths.len() as i64;
    let mut total_size: i64 = 0;
    for p in &paths {
        if let Ok(md) = fs::metadata(p) {
            if md.is_file() {
                total_size += md.size() as i64;
            }
        }
    }

    let first_name = Path::new(&paths[0])
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| paths[0].clone());

    let (kind, preview, thumb, w, h) = if paths.len() == 1 && is_video_path(&paths[0]) {
        // 先查是否已有缓存缩略图，有则 0ms 直接带上；没有则先留空秒入库，后台补抽帧
        let existing = fs::metadata(&paths[0]).ok().and_then(|md| {
            let k = format!("vid:{}:{}:{}", paths[0], md.size(), md.mtime_nsec());
            let c = thumbs_dir().join(format!("vid_{}.jpg", &sha256_hex(k.as_bytes())[..24]));
            if c.is_file() { Some(c.to_string_lossy().to_string()) } else { None }
        }).unwrap_or_default();
        ("video_file".to_string(), first_name, existing, 0u32, 0u32)
    } else if paths.len() == 1 && is_image_path(&paths[0]) {
        let p = Path::new(&paths[0]);
        let (iw, ih) = fast_image_dims_file(p);
        ("image_file".to_string(), first_name, String::new(), iw, ih)
    } else {
        let label = if paths.len() == 1 {
            first_name
        } else {
            format!("{} 等 {} 个文件", first_name, paths.len())
        };
        ("files".to_string(), label, String::new(), 0, 0)
    };

    let ts = now_unix();
    let ts_ms = now_millis();
    conn.execute(
        "INSERT INTO entries (hash, kind, mime, preview, text_body, uris_json, thumb_path, width, height, duration_secs, size_bytes, file_count, created_at, updated_at)
         VALUES (?1, ?2, 'text/uri-list', ?3, ?4, ?5, ?6, ?7, ?8, 0, ?9, ?10, ?11, ?12)
         ON CONFLICT(hash) DO UPDATE SET
            updated_at = excluded.updated_at,
            kind = excluded.kind,
            preview = excluded.preview,
            thumb_path = CASE WHEN excluded.thumb_path != '' THEN excluded.thumb_path ELSE entries.thumb_path END,
            width = CASE WHEN excluded.width > 0 THEN excluded.width ELSE entries.width END,
            height = CASE WHEN excluded.height > 0 THEN excluded.height ELSE entries.height END,
            size_bytes = excluded.size_bytes",
        params![
            hash,
            kind,
            preview,
            key_str,
            uris_json,
            thumb,
            w as i64,
            h as i64,
            total_size,
            file_count,
            ts,
            ts_ms
        ],
    )
    .map_err(|e| format!("insert uris: {e}"))?;
    let id: i64 = conn
        .query_row("SELECT id FROM entries WHERE hash = ?1", params![hash], |r| r.get(0))
        .map_err(|e| format!("select id: {e}"))?;
    enforce_quotas(conn);
    Ok(Some((id, kind, paths)))
}

// 阶段 2（后台异步补齐封面/分辨率/时长，并回写 clipboard-list.json）
pub fn enrich_media_entry(id: i64, kind: &str, path: &Path) {
    let Ok(db) = open_db() else {
        return;
    };
    match kind {
        "video_file" => {
            let (thumb, w, h, dur) = probe_and_thumb_video(path);
            let _ = db.execute(
                "UPDATE entries SET
                    thumb_path = CASE WHEN ?1 != '' THEN ?1 ELSE thumb_path END,
                    width = CASE WHEN ?2 > 0 THEN ?2 ELSE width END,
                    height = CASE WHEN ?3 > 0 THEN ?3 ELSE height END,
                    duration_secs = CASE WHEN ?4 > 0 THEN ?4 ELSE duration_secs END
                 WHERE id = ?5",
                params![thumb, w as i64, h as i64, dur, id],
            );
            let _ = refresh_list_cache(&db);
        }
        "image_file" | "image" => {
            let thumb = ensure_file_image_thumb(path);
            if !thumb.is_empty() {
                let _ = db.execute(
                    "UPDATE entries SET thumb_path = ?1 WHERE id = ?2",
                    params![thumb, id],
                );
                let _ = refresh_list_cache(&db);
            }
        }
        _ => {}
    }
}

pub fn enforce_quotas(conn: &Connection) {
    // 1) 文本/文件类最多保留 2000 条（元数据极轻量）
    let _ = conn.execute(
        "DELETE FROM entries WHERE kind != 'image' AND id NOT IN (
            SELECT id FROM entries WHERE kind != 'image' ORDER BY updated_at DESC LIMIT ?1
        )",
        params![MAX_TEXT_FILE_ENTRIES],
    );

    // 2) 非零副本位图（blob_path != ''）按总大小 500 MiB LRU 淘汰
    let mut rows_vec: Vec<(i64, String, i64)> = Vec::new();
    if let Ok(mut stmt) = conn.prepare(
        "SELECT id, blob_path, size_bytes FROM entries WHERE blob_path != '' ORDER BY updated_at DESC",
    ) {
        if let Ok(rows) = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?))) {
            for r in rows.flatten() {
                rows_vec.push(r);
            }
        }
    }
    let mut accum: i64 = 0;
    let mut evict_ids = Vec::new();
    let mut live_blobs = HashSet::new();
    for (id, blob, sz) in rows_vec {
        if accum + sz <= MAX_BLOB_BYTES {
            accum += sz;
            live_blobs.insert(blob);
        } else {
            evict_ids.push((id, blob));
        }
    }
    for (id, blob) in evict_ids {
        let _ = conn.execute("DELETE FROM entries WHERE id = ?1", params![id]);
        if !live_blobs.contains(&blob) {
            let _ = fs::remove_file(&blob);
        }
    }
}

pub fn load_record(conn: &Connection, id: i64) -> Option<StoredRecord> {
    conn.query_row(
        "SELECT id, kind, mime, text_body, uris_json, source_path, blob_path FROM entries WHERE id = ?1",
        params![id],
        |r| {
            let uris_raw: String = r.get(4)?;
            let uris: Vec<String> = serde_json::from_str(&uris_raw).unwrap_or_default();
            Ok(StoredRecord {
                id: r.get(0)?,
                kind: r.get(1)?,
                mime: r.get(2)?,
                text_body: r.get(3)?,
                uris,
                source_path: r.get(5)?,
                blob_path: r.get(6)?,
            })
        },
    )
    .ok()
}

pub fn bump_entry(conn: &Connection, id: i64) {
    let _ = conn.execute(
        "UPDATE entries SET updated_at = ?1 WHERE id = ?2",
        params![now_millis(), id],
    );
}

pub fn build_offer_payload(rec: &StoredRecord) -> Option<SelectionPayload> {
    let mut mimes: Vec<(String, OfferData)> = Vec::new();
    match rec.kind.as_str() {
        "text" => {
            let b = rec.text_body.as_bytes().to_vec();
            mimes.push(("text/plain;charset=utf-8".into(), OfferData::Bytes(b.clone())));
            mimes.push(("text/plain".into(), OfferData::Bytes(b.clone())));
            mimes.push(("UTF8_STRING".into(), OfferData::Bytes(b)));
        }
        "image" => {
            let p = if !rec.source_path.is_empty() {
                PathBuf::from(&rec.source_path)
            } else {
                PathBuf::from(&rec.blob_path)
            };
            if !p.is_file() {
                return None;
            }
            let mime = if rec.mime.is_empty() {
                "image/png".to_string()
            } else {
                rec.mime.clone()
            };
            mimes.push((mime, OfferData::File(p)));
        }
        "video_file" | "image_file" | "files" => {
            if rec.uris.is_empty() {
                return None;
            }
            let file_uris: Vec<String> = rec.uris.iter().map(|p| path_to_file_uri(p)).collect();
            let uri_list = format!("{}\r\n", file_uris.join("\r\n")).into_bytes();
            let gnome = format!("copy\n{}", file_uris.join("\n")).into_bytes();
            let plain = rec.uris.join("\n").into_bytes();
            mimes.push(("text/uri-list".into(), OfferData::Bytes(uri_list)));
            mimes.push(("x-special/gnome-copied-files".into(), OfferData::Bytes(gnome)));
            // 单张图片文件同时声明对应 image/* MIME（零内存流式读盘），兼顾文件管理器与网页/聊天框直接贴图
            if rec.kind == "image_file" && rec.uris.len() == 1 {
                let p = PathBuf::from(&rec.uris[0]);
                if p.is_file() {
                    let img_mime = match ext_lower(&rec.uris[0]).as_str() {
                        "png" => Some("image/png"),
                        "jpg" | "jpeg" => Some("image/jpeg"),
                        "webp" => Some("image/webp"),
                        "gif" => Some("image/gif"),
                        "bmp" => Some("image/bmp"),
                        _ => None,
                    };
                    if let Some(im) = img_mime {
                        mimes.push((im.into(), OfferData::File(p)));
                    }
                }
            }
            mimes.push(("text/plain;charset=utf-8".into(), OfferData::Bytes(plain.clone())));
            mimes.push(("text/plain".into(), OfferData::Bytes(plain)));
        }
        _ => return None,
    }
    mimes.push((SENTINEL_MIME.into(), OfferData::Bytes(b"1".to_vec())));
    Some(SelectionPayload { mimes })
}

pub fn list_entries(conn: &Connection, limit: usize) -> Vec<ClipEntry> {
    let mut out = Vec::new();
    let mut stmt = match conn.prepare(
        "SELECT id, kind, mime, preview, thumb_path, width, height, duration_secs, size_bytes, file_count, uris_json, source_path, created_at
         FROM entries ORDER BY updated_at DESC, id DESC LIMIT ?1",
    ) {
        Ok(s) => s,
        Err(_) => return out,
    };
    let rows = stmt.query_map(params![limit as i64], |r| {
        let id: i64 = r.get(0)?;
        let uris_raw: String = r.get(10)?;
        let paths: Vec<String> = serde_json::from_str(&uris_raw).unwrap_or_default();
        Ok(ClipEntry {
            id: id.to_string(),
            kind: r.get(1)?,
            mime: r.get(2)?,
            preview: r.get(3)?,
            thumb: r.get(4)?,
            width: r.get::<_, i64>(5)?.max(0) as u32,
            height: r.get::<_, i64>(6)?.max(0) as u32,
            duration: r.get(7)?,
            size_bytes: r.get(8)?,
            file_count: r.get(9)?,
            paths,
            source_path: r.get(11)?,
            created_at: r.get(12)?,
        })
    });
    if let Ok(iter) = rows {
        for item in iter.flatten() {
            out.push(item);
        }
    }
    out
}

pub fn write_list_cache(entries: &[ClipEntry]) {
    let p = list_cache_path();
    if let Some(parent) = p.parent() {
        let _ = fs::create_dir_all(parent);
    }
    if let Ok(s) = serde_json::to_string(entries) {
        let tmp = p.with_extension(format!("{}.json.tmp", next_tmp_tag()));
        if fs::write(&tmp, &s).is_ok() {
            if fs::rename(&tmp, &p).is_err() {
                let _ = fs::remove_file(&tmp);
            }
        }
    }
}

pub fn refresh_list_cache(conn: &Connection) -> Vec<ClipEntry> {
    let items = list_entries(conn, DEFAULT_LIMIT);
    write_list_cache(&items);
    items
}

pub fn delete_entry(conn: &Connection, id: i64) {
    let info: Option<(String, String)> = conn
        .query_row(
            "SELECT blob_path, thumb_path FROM entries WHERE id = ?1",
            params![id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .ok();
    let _ = conn.execute("DELETE FROM entries WHERE id = ?1", params![id]);
    if let Some((blob, thumb)) = info {
        if !blob.is_empty() {
            let still_used: i64 = conn
                .query_row(
                    "SELECT COUNT(*) FROM entries WHERE blob_path = ?1",
                    params![blob],
                    |r| r.get(0),
                )
                .unwrap_or(0);
            if still_used == 0 {
                let _ = fs::remove_file(&blob);
            }
        }
        // 只删剪贴板自产缩略图（clip_ / vid_），不删与 shotctl 共享的 shot_ 缩略图
        if !thumb.is_empty() {
            let fname = Path::new(&thumb)
                .file_name()
                .and_then(|s| s.to_str())
                .unwrap_or("");
            if fname.starts_with("clip_") || fname.starts_with("vid_") {
                let _ = fs::remove_file(&thumb);
            }
        }
    }
}

pub fn clear_all(conn: &Connection) {
    let _ = conn.execute("DELETE FROM entries", []);
    if let Ok(rd) = fs::read_dir(blobs_dir()) {
        for e in rd.flatten() {
            let _ = fs::remove_file(e.path());
        }
    }
    if let Ok(rd) = fs::read_dir(thumbs_dir()) {
        for e in rd.flatten() {
            let name = e.file_name();
            let ns = name.to_string_lossy();
            if ns.starts_with("clip_") || ns.starts_with("vid_") {
                let _ = fs::remove_file(e.path());
            }
        }
    }
    write_list_cache(&[]);
}

pub fn payload_to_map(p: &SelectionPayload) -> HashMap<String, OfferData> {
    p.mimes.iter().cloned().collect()
}
