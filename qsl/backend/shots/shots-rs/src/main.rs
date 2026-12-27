// shotctl — 多屏异步截图、SQLite 分页索引与按需拓扑拼图引擎（N 屏通用，单屏 = N=1）
//
// 热路径（capture full）：
//   1. 查 hyprctl monitors -j 找到当前焦点屏
//   2. 同步 grim -o <focused> 落盘 ~/Pictures/Screenshots/YYYY-MM/Shot_<id>.png
//   3. 立刻压入剪贴板（优先 clipctl set-image-file 零副本去重，回退 wl-copy）+ notify-send
//   4. 写入 SQLite 索引；若 N > 1，detach 拉起 `_capture-others` 异步并行截其余 N-1 屏并写 meta.json

use image::codecs::png::{CompressionType, FilterType, PngEncoder};
use image::{GenericImageView, ImageEncoder, Rgba, RgbaImage};
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{HashMap, HashSet};
use std::env;
use std::fs::{self, File};
use std::io::{BufWriter, Read, Write};
use std::os::unix::fs::MetadataExt;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const THUMB_MAX: u32 = 384;
static TMP_SEQ: AtomicU64 = AtomicU64::new(0);

#[derive(Debug, Clone, Serialize, Deserialize)]
struct OutputEntry {
    name: String,
    x: i32,
    y: i32,
    width: u32,
    height: u32,
    #[serde(default = "default_scale")]
    scale: f64,
    #[serde(default)]
    transform: i32,
    #[serde(default)]
    focused: bool,
    file: String,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    thumb: String,
}

fn default_scale() -> f64 {
    1.0
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct BundleMeta {
    shot_id: String,
    created_at: i64,
    focused: String,
    primary_file: String,
    #[serde(default)]
    stitched_file: String,
    outputs: Vec<OutputEntry>,
}

#[derive(Debug, Clone, Serialize)]
struct ShotListItem {
    id: String,
    kind: String,
    created_at: i64,
    month: String,
    filename: String,
    path: String,
    stitched_path: String,
    thumb: String,
    focused_output: String,
    output_count: i64,
    width: i64,
    height: i64,
    size_bytes: i64,
    outputs: Vec<OutputEntry>,
}

#[derive(Debug, Serialize)]
struct ShotListResponse {
    total: i64,
    bundle_count: i64,
    months: Vec<String>,
    offset: i64,
    limit: i64,
    has_more: bool,
    items: Vec<ShotListItem>,
}

#[derive(Debug, Deserialize)]
struct HyprMonitor {
    name: String,
    x: i32,
    y: i32,
    width: u32,
    height: u32,
    #[serde(default = "default_scale")]
    scale: f64,
    #[serde(default)]
    transform: i32,
    #[serde(default)]
    focused: bool,
    #[serde(default)]
    disabled: bool,
}

fn home_dir() -> PathBuf {
    PathBuf::from(env::var("HOME").unwrap_or_else(|_| "/tmp".into()))
}

fn xdg_data_home() -> PathBuf {
    env::var("XDG_DATA_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/share"))
}

fn xdg_cache_home() -> PathBuf {
    env::var("XDG_CACHE_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".cache"))
}

fn shots_root() -> PathBuf {
    home_dir().join("Pictures/Screenshots")
}

fn data_root() -> PathBuf {
    xdg_data_home().join("qsl/shots")
}

fn bundles_root() -> PathBuf {
    data_root().join("bundles")
}

fn db_path() -> PathBuf {
    data_root().join("index.db")
}

fn thumbs_dir() -> PathBuf {
    xdg_cache_home().join("qsl/thumbs")
}

fn tmp_dir() -> PathBuf {
    xdg_cache_home().join("qsl/tmp")
}

fn now_unix() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

fn local_time_parts(ts: i64) -> (i32, i32, i32, i32, i32, i32) {
    unsafe {
        let t = ts as libc::time_t;
        let mut tm: libc::tm = std::mem::zeroed();
        libc::localtime_r(&t, &mut tm);
        (
            tm.tm_year + 1900,
            tm.tm_mon + 1,
            tm.tm_mday,
            tm.tm_hour,
            tm.tm_min,
            tm.tm_sec,
        )
    }
}

fn month_str(ts: i64) -> String {
    let (y, m, _, _, _, _) = local_time_parts(ts);
    format!("{:04}-{:02}", y, m)
}

fn stamp_str(ts: i64) -> String {
    let (y, m, d, hh, mm, ss) = local_time_parts(ts);
    format!("{:04}{:02}{:02}_{:02}{:02}{:02}", y, m, d, hh, mm, ss)
}

fn sha256_hex(data: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(data);
    let out = hasher.finalize();
    let mut s = String::with_capacity(64);
    for b in out {
        use std::fmt::Write;
        let _ = write!(&mut s, "{:02x}", b);
    }
    s
}

fn open_db() -> Result<Connection, String> {
    fs::create_dir_all(data_root()).map_err(|e| format!("mkdir data_root: {e}"))?;
    let conn = Connection::open(db_path()).map_err(|e| format!("open db: {e}"))?;
    let _ = conn.pragma_update(None, "journal_mode", "WAL");
    let _ = conn.pragma_update(None, "synchronous", "NORMAL");
    let _ = conn.busy_timeout(std::time::Duration::from_millis(3000));
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS shots (
            id TEXT PRIMARY KEY,
            kind TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            month TEXT NOT NULL,
            primary_path TEXT NOT NULL UNIQUE,
            stitched_path TEXT NOT NULL DEFAULT '',
            focused_output TEXT NOT NULL DEFAULT '',
            output_count INTEGER NOT NULL DEFAULT 1,
            width INTEGER NOT NULL DEFAULT 0,
            height INTEGER NOT NULL DEFAULT 0,
            size_bytes INTEGER NOT NULL DEFAULT 0,
            meta_json TEXT NOT NULL DEFAULT '',
            mtime_ns INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_shots_created ON shots(created_at DESC);
        CREATE INDEX IF NOT EXISTS idx_shots_month ON shots(month, created_at DESC);
        CREATE INDEX IF NOT EXISTS idx_shots_kind ON shots(kind, created_at DESC);",
    )
    .map_err(|e| format!("init schema: {e}"))?;
    Ok(conn)
}

// 只读文件前 24~32 字节解析尺寸，避免对 4000+ 张历史旧图做整图解码
fn fast_image_dims(path: &Path) -> (u32, u32) {
    let mut f = match File::open(path) {
        Ok(f) => f,
        Err(_) => return (0, 0),
    };
    let mut hdr = [0u8; 32];
    let n = match f.read(&mut hdr) {
        Ok(n) => n,
        Err(_) => return (0, 0),
    };
    // PNG: 8B signature + 4B len + 4B "IHDR" + 4B width + 4B height
    if n >= 24 && &hdr[0..8] == b"\x89PNG\r\n\x1a\n" && &hdr[12..16] == b"IHDR" {
        let w = u32::from_be_bytes([hdr[16], hdr[17], hdr[18], hdr[19]]);
        let h = u32::from_be_bytes([hdr[20], hdr[21], hdr[22], hdr[23]]);
        return (w, h);
    }
    // 其他格式（jpg/webp）走 image::image_dimensions（也只读头部）
    image::image_dimensions(path).unwrap_or((0, 0))
}

fn ensure_thumb(path: &Path) -> String {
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
    let thumb = img.thumbnail(THUMB_MAX, THUMB_MAX).to_rgb8();
    if fs::create_dir_all(&dir).is_err() {
        return String::new();
    }
    let seq = TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp = dir.join(format!("shot_{}.{}.{}.tmp.jpg", &hash[..24], std::process::id(), seq));
    let ok = File::create(&tmp)
        .ok()
        .and_then(|mut f| {
            let mut enc = image::codecs::jpeg::JpegEncoder::new_with_quality(&mut f, 84);
            enc.encode_image(&thumb).ok()
        })
        .is_some();
    if ok && fs::rename(&tmp, &out).is_ok() {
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

fn remove_thumb_for(path: &Path) {
    if let Ok(meta) = fs::metadata(path) {
        if meta.is_file() {
            let key = format!("{}:{}:{}", path.to_string_lossy(), meta.size(), meta.mtime_nsec());
            let hash = sha256_hex(key.as_bytes());
            let out = thumbs_dir().join(format!("shot_{}.jpg", &hash[..24]));
            let _ = fs::remove_file(&out);
        }
    }
}

fn notify(title: &str, body: &str) {
    // 非阻塞发送通知，绝不拖慢截图热路径或后台副屏捕获拉起
    let _ = Command::new("notify-send")
        .args(["-a", "qsl-capture", "-i", "camera-photo", title, body])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn();
}

fn clipctl_bin() -> Option<PathBuf> {
    let self_exe = env::current_exe().ok()?;
    // qsl/backend/shots/build/shotctl -> qsl/backend/clipboard/build/clipboardctl
    let cand = self_exe
        .parent()?
        .parent()?
        .parent()?
        .join("clipboard/build/clipboardctl");
    if cand.is_file() {
        return Some(cand);
    }
    None
}

fn clipd_socket_alive() -> bool {
    let runtime = env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into());
    Path::new(&runtime).join("qsl/clipd.sock").exists()
}

fn copy_image_to_clipboard(path: &Path) -> bool {
    if clipd_socket_alive() {
        if let Some(ctl) = clipctl_bin() {
            if let Ok(st) = Command::new(ctl)
                .args(["offer-image-file", &path.to_string_lossy()])
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
            {
                if st.success() {
                    return true;
                }
            }
        }
    }

    // 通用回退：wl-copy --type image/png（不走 /tmp，走 home 缓存防 tmpfs 爆满）
    let _ = fs::create_dir_all(tmp_dir());
    let file = match File::open(path) {
        Ok(f) => f,
        Err(_) => return false,
    };
    Command::new("wl-copy")
        .env("TMPDIR", tmp_dir())
        .args(["--type", "image/png"])
        .stdin(Stdio::from(file))
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn query_monitors() -> Vec<OutputEntry> {
    let out = match Command::new("hyprctl").args(["monitors", "-j"]).output() {
        Ok(o) if o.status.success() => o.stdout,
        _ => return Vec::new(),
    };
    let raw: Vec<HyprMonitor> = match serde_json::from_slice(&out) {
        Ok(v) => v,
        Err(_) => return Vec::new(),
    };
    raw.into_iter()
        .filter(|m| !m.disabled && !m.name.is_empty())
        .map(|m| {
            let scale = if m.scale > 0.0 { m.scale } else { 1.0 };
            let rotated = matches!(m.transform % 4, 1 | 3);
            let (pw, ph) = if rotated {
                (m.height, m.width)
            } else {
                (m.width, m.height)
            };
            let lw = ((pw as f64) / scale).round().max(1.0) as u32;
            let lh = ((ph as f64) / scale).round().max(1.0) as u32;
            OutputEntry {
                name: m.name,
                x: m.x,
                y: m.y,
                width: lw,
                height: lh,
                scale,
                transform: m.transform,
                focused: m.focused,
                file: String::new(),
                thumb: String::new(),
            }
        })
        .collect()
}

fn unique_shot_id(conn: &Connection, base: &str) -> String {
    let mut cand = base.to_string();
    let mut seq = 1u32;
    while conn
        .query_row("SELECT 1 FROM shots WHERE id = ?1", params![cand], |_| Ok(()))
        .is_ok()
    {
        cand = format!("{}_{}", base, seq);
        seq += 1;
    }
    cand
}

fn upsert_shot(
    conn: &Connection,
    id: &str,
    kind: &str,
    created_at: i64,
    primary_path: &Path,
    stitched_path: &str,
    focused_output: &str,
    output_count: i64,
    meta_json: &str,
) -> Result<(), String> {
    let (w, h) = fast_image_dims(primary_path);
    let md = fs::metadata(primary_path).ok();
    let size_bytes = md.as_ref().map(|m| m.size() as i64).unwrap_or(0);
    let mtime_ns = md
        .as_ref()
        .map(|m| m.mtime() * 1_000_000_000 + m.mtime_nsec())
        .unwrap_or(0);
    let month = month_str(created_at);
    conn.execute(
        "INSERT INTO shots (id, kind, created_at, month, primary_path, stitched_path, focused_output, output_count, width, height, size_bytes, meta_json, mtime_ns)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
         ON CONFLICT(id) DO UPDATE SET
            kind=excluded.kind,
            stitched_path=CASE WHEN excluded.stitched_path != '' THEN excluded.stitched_path ELSE shots.stitched_path END,
            focused_output=excluded.focused_output,
            output_count=excluded.output_count,
            width=excluded.width,
            height=excluded.height,
            size_bytes=excluded.size_bytes,
            meta_json=excluded.meta_json,
            mtime_ns=excluded.mtime_ns",
        params![
            id,
            kind,
            created_at,
            month,
            primary_path.to_string_lossy().to_string(),
            stitched_path,
            focused_output,
            output_count,
            w as i64,
            h as i64,
            size_bytes,
            meta_json,
            mtime_ns
        ],
    )
    .map_err(|e| format!("upsert shot: {e}"))?;
    Ok(())
}

fn cmd_capture_full() -> i32 {
    let _ = fs::create_dir_all(tmp_dir());
    let ts = now_unix();
    let month = month_str(ts);
    let month_dir = shots_root().join(&month);
    if let Err(e) = fs::create_dir_all(&month_dir) {
        eprintln!("shotctl: mkdir {}: {}", month_dir.display(), e);
        return 1;
    }

    let conn = match open_db() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("shotctl: {}", e);
            return 1;
        }
    };

    let shot_id = unique_shot_id(&conn, &stamp_str(ts));
    let primary_path = month_dir.join(format!("Shot_{}.png", shot_id));
    let mut monitors = query_monitors();

    // N=0（非 Hyprland 回退）：直接 grim -l 1 全屏（比默认 -l 6 快 ~3×）
    if monitors.is_empty() {
        let st = Command::new("grim")
            .env("TMPDIR", tmp_dir())
            .args(["-l", "1"])
            .arg(&primary_path)
            .status();
        if !matches!(st, Ok(s) if s.success()) {
            notify("截图失败", "grim 执行失败");
            return 1;
        }
        let copied = copy_image_to_clipboard(&primary_path);
        let _ = upsert_shot(&conn, &shot_id, "full", ts, &primary_path, "", "", 1, "");
        notify(
            "全屏截图已保存",
            &format!(
                "{}\n{}",
                if copied { "已复制到剪贴板" } else { "剪贴板复制失败，文件仍在" },
                primary_path.display()
            ),
        );
        return 0;
    }

    let focused_idx = monitors
        .iter()
        .position(|m| m.focused)
        .unwrap_or(0);
    let focused_name = monitors[focused_idx].name.clone();
    let total_outputs = monitors.len();

    // 1) 热路径：grim -l 1 快速压缩仅截当前焦点屏（2560×1440 从 ~400-700ms 降至 ~135ms）
    let st = Command::new("grim")
        .env("TMPDIR", tmp_dir())
        .args(["-l", "1", "-o", &focused_name])
        .arg(&primary_path)
        .status();
    if !matches!(st, Ok(s) if s.success()) {
        notify("截图失败", &format!("grim -o {} 执行失败", focused_name));
        return 1;
    }

    monitors[focused_idx].file = primary_path.to_string_lossy().to_string();

    let mut meta_json = String::new();
    let mut meta_file_opt: Option<PathBuf> = None;

    if total_outputs > 1 {
        let bdir = bundles_root().join(&shot_id);
        if fs::create_dir_all(&bdir).is_ok() {
            let meta = BundleMeta {
                shot_id: shot_id.clone(),
                created_at: ts,
                focused: focused_name.clone(),
                primary_file: primary_path.to_string_lossy().to_string(),
                stitched_file: String::new(),
                outputs: monitors.clone(),
            };
            if let Ok(s) = serde_json::to_string_pretty(&meta) {
                let mpath = bdir.join("meta.json");
                let _ = fs::write(&mpath, &s);
                meta_json = s;
                meta_file_opt = Some(mpath);
            }
        }
    }

    // 2) 立刻脱离前台拉起其余 N-1 屏并行抓图（紧贴主屏截完瞬间，缩小跨屏时间差）
    if let Some(mpath) = meta_file_opt {
        if let Ok(exe) = env::current_exe() {
            let mut cmd = Command::new(exe);
            cmd.args(["_capture-others", &shot_id, &mpath.to_string_lossy()])
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null());
            unsafe {
                cmd.pre_exec(|| {
                    libc::setsid();
                    Ok(())
                });
            }
            let _ = cmd.spawn();
        }
    }

    // 3) 压剪贴板 + 入索引 + 非阻塞通知
    let copied = copy_image_to_clipboard(&primary_path);
    let _ = upsert_shot(
        &conn,
        &shot_id,
        "full",
        ts,
        &primary_path,
        "",
        &focused_name,
        if total_outputs > 1 { total_outputs as i64 } else { 1 },
        &meta_json,
    );

    let msg = if total_outputs > 1 {
        format!(
            "{}（{}，其余 {} 屏后台捕获中）\n{}",
            if copied { "已复制到剪贴板" } else { "剪贴板复制失败" },
            focused_name,
            total_outputs - 1,
            primary_path.display()
        )
    } else {
        format!(
            "{}\n{}",
            if copied { "已复制到剪贴板" } else { "剪贴板复制失败，文件仍在" },
            primary_path.display()
        )
    };
    notify("全屏截图已保存", &msg);
    0
}

fn cmd_capture_others(shot_id: &str, meta_path: &Path) -> i32 {
    let raw = match fs::read_to_string(meta_path) {
        Ok(s) => s,
        Err(_) => return 1,
    };
    let mut meta: BundleMeta = match serde_json::from_str(&raw) {
        Ok(m) => m,
        Err(_) => return 1,
    };
    let bdir = match meta_path.parent() {
        Some(p) => p.to_path_buf(),
        None => return 1,
    };

    let mut handles = Vec::new();
    for (idx, out) in meta.outputs.iter().enumerate() {
        if !out.file.is_empty() {
            continue;
        }
        let name = out.name.clone();
        let safe: String = name
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '_' })
            .collect();
        let dst = bdir.join(format!("{}.png", safe));
        let tmp = tmp_dir();
        handles.push((
            idx,
            dst.clone(),
            thread::spawn(move || {
                Command::new("grim")
                    .env("TMPDIR", tmp)
                    .args(["-l", "1", "-o", &name])
                    .arg(&dst)
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .status()
                    .map(|s| s.success())
                    .unwrap_or(false)
            }),
        ));
    }

    for (idx, dst, h) in handles {
        if h.join().unwrap_or(false) && dst.is_file() {
            meta.outputs[idx].file = dst.to_string_lossy().to_string();
        }
    }

    let ok_count = meta.outputs.iter().filter(|o| !o.file.is_empty()).count() as i64;
    if let Ok(s) = serde_json::to_string_pretty(&meta) {
        let _ = fs::write(meta_path, &s);
        if let Ok(conn) = open_db() {
            let _ = conn.execute(
                "UPDATE shots SET meta_json = ?1, output_count = ?2 WHERE id = ?3",
                params![s, ok_count.max(1), shot_id],
            );
        }
    }
    0
}

fn cmd_capture_region(geometry: Option<&str>) -> i32 {
    let _ = fs::create_dir_all(tmp_dir());
    let (coords, slurp_done) = match geometry {
        Some(g) if !g.trim().is_empty() => (g.trim().to_string(), None),
        _ => {
            let out = Command::new("slurp").output();
            match out {
                Ok(o) if o.status.success() => {
                    let s = String::from_utf8_lossy(&o.stdout).trim().to_string();
                    if s.is_empty() {
                        notify("截图已取消", "未选择截图区域");
                        return 0;
                    }
                    (s, Some(Instant::now()))
                }
                _ => {
                    notify("截图已取消", "未选择截图区域");
                    return 0;
                }
            }
        }
    };

    let ts = now_unix();
    let month_dir = shots_root().join(month_str(ts));
    if let Err(e) = fs::create_dir_all(&month_dir) {
        eprintln!("shotctl: mkdir: {}", e);
        return 1;
    }
    let conn = match open_db() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("shotctl: {}", e);
            return 1;
        }
    };
    let shot_id = unique_shot_id(&conn, &format!("area_{}", stamp_str(ts)));
    let suffix = shot_id.strip_prefix("area_").unwrap_or(&shot_id);
    let path = month_dir.join(format!("Area_{}.png", suffix));

    // 等合成器把 slurp 刚销毁的 selection 图层提交出下一帧，避免 1 帧竞态拍进 1px 选框边
    if let Some(done) = slurp_done {
        let wait = Duration::from_millis(30).saturating_sub(done.elapsed());
        if !wait.is_zero() {
            thread::sleep(wait);
        }
    }

    let st = Command::new("grim")
        .env("TMPDIR", tmp_dir())
        .args(["-l", "1", "-g", &coords])
        .arg(&path)
        .status();
    if !matches!(st, Ok(s) if s.success()) {
        notify("区域截图失败", "grim 执行失败");
        return 1;
    }

    let copied = copy_image_to_clipboard(&path);
    let _ = upsert_shot(&conn, &shot_id, "region", ts, &path, "", "", 1, "");
    notify(
        "区域截图已保存",
        &format!(
            "{}\n{}",
            if copied { "已复制到剪贴板" } else { "剪贴板复制失败，文件仍在" },
            path.display()
        ),
    );
    0
}

fn is_image_ext(path: &Path) -> bool {
    matches!(
        path.extension()
            .and_then(|e| e.to_str())
            .map(|s| s.to_ascii_lowercase())
            .as_deref(),
        Some("png" | "jpg" | "jpeg" | "webp")
    )
}

fn infer_kind_from_name(name: &str) -> &'static str {
    if name.starts_with("Area_") {
        "region"
    } else if name.starts_with("Stitch_") {
        "stitch"
    } else if name.starts_with("Shot_") || name.starts_with("Screenshot_") {
        "full"
    } else {
        "full"
    }
}

fn collect_shot_files(dir: &Path, depth: usize, out: &mut Vec<PathBuf>) {
    if depth > 2 {
        return;
    }
    let rd = match fs::read_dir(dir) {
        Ok(r) => r,
        Err(_) => return,
    };
    for entry in rd.flatten() {
        let p = entry.path();
        let name = entry.file_name();
        let name_s = name.to_string_lossy();
        if name_s.starts_with('.') {
            continue;
        }
        if let Ok(ft) = entry.file_type() {
            if ft.is_dir() {
                collect_shot_files(&p, depth + 1, out);
            } else if ft.is_file() && is_image_ext(&p) {
                out.push(p);
            }
        }
    }
}

// 增量扫描 ~/Pictures/Screenshots/（兼容根目录 4000+ 历史旧图 + YYYY-MM 子目录）
fn sync_index(conn: &mut Connection) {
    let root = shots_root();
    if !root.is_dir() {
        return;
    }
    let mut disk_files = Vec::new();
    collect_shot_files(&root, 0, &mut disk_files);

    let mut known: HashMap<String, i64> = HashMap::new();
    if let Ok(mut stmt) = conn.prepare("SELECT primary_path, mtime_ns FROM shots") {
        if let Ok(rows) = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, i64>(1)?))) {
            for r in rows.flatten() {
                known.insert(r.0, r.1);
            }
        }
    }

    let mut seen_paths: HashSet<String> = HashSet::with_capacity(disk_files.len());
    let mut to_insert: Vec<(PathBuf, i64, i64, i64)> = Vec::new();

    for p in disk_files {
        let ps = p.to_string_lossy().to_string();
        seen_paths.insert(ps.clone());
        let md = match fs::metadata(&p) {
            Ok(m) => m,
            Err(_) => continue,
        };
        let mtime_sec = md.mtime();
        let mtime_ns = mtime_sec * 1_000_000_000 + md.mtime_nsec();
        if known.get(&ps).copied() == Some(mtime_ns) {
            continue;
        }
        to_insert.push((p, mtime_sec, md.size() as i64, mtime_ns));
    }

    let to_delete: Vec<String> = known
        .keys()
        .filter(|p| !seen_paths.contains(*p))
        .cloned()
        .collect();

    if to_insert.is_empty() && to_delete.is_empty() {
        return;
    }

    if let Ok(tx) = conn.transaction() {
        for dead in to_delete {
            let _ = tx.execute("DELETE FROM shots WHERE primary_path = ?1", params![dead]);
        }
        for (p, mtime_sec, size_bytes, mtime_ns) in to_insert {
            let ps = p.to_string_lossy().to_string();
            let (w, h) = fast_image_dims(&p);
            let fname = p
                .file_name()
                .map(|s| s.to_string_lossy().to_string())
                .unwrap_or_default();
            let kind = infer_kind_from_name(&fname);
            let id = format!("f_{}", &sha256_hex(ps.as_bytes())[..16]);
            let month = month_str(mtime_sec);
            let _ = tx.execute(
                "INSERT INTO shots (id, kind, created_at, month, primary_path, stitched_path, focused_output, output_count, width, height, size_bytes, meta_json, mtime_ns)
                 VALUES (?1, ?2, ?3, ?4, ?5, '', '', 1, ?6, ?7, ?8, '', ?9)
                 ON CONFLICT(primary_path) DO UPDATE SET
                    width=excluded.width,
                    height=excluded.height,
                    size_bytes=excluded.size_bytes,
                    mtime_ns=excluded.mtime_ns",
                params![id, kind, mtime_sec, month, ps, w as i64, h as i64, size_bytes, mtime_ns],
            );
        }
        let _ = tx.commit();
    }

    // 同步恢复 bundles/*/meta.json（即使 index.db 被删过也能完整找回多屏拓扑关系）
    let b_root = bundles_root();
    if let Ok(rd) = fs::read_dir(&b_root) {
        for entry in rd.flatten() {
            let mpath = entry.path().join("meta.json");
            let raw = match fs::read_to_string(&mpath) {
                Ok(s) => s,
                Err(_) => continue,
            };
            let meta: BundleMeta = match serde_json::from_str(&raw) {
                Ok(m) => m,
                Err(_) => continue,
            };
            if meta.primary_file.is_empty() || !Path::new(&meta.primary_file).is_file() {
                continue;
            }
            let ok_cnt = meta
                .outputs
                .iter()
                .filter(|o| !o.file.is_empty() && Path::new(&o.file).is_file())
                .count()
                .max(1) as i64;
            let _ = conn.execute(
                "UPDATE shots SET id = ?1, meta_json = ?2, output_count = ?3, focused_output = ?4,
                    stitched_path = CASE WHEN stitched_path = '' THEN ?5 ELSE stitched_path END
                 WHERE primary_path = ?6 AND (meta_json = '' OR output_count < ?3)",
                params![meta.shot_id, raw, ok_cnt, meta.focused, meta.stitched_file, meta.primary_file],
            );
        }
    }
}

fn cmd_list(args: &[String]) -> i32 {
    let mut offset: i64 = 0;
    let mut limit: i64 = 30;
    let mut kind = String::from("all");
    let mut month = String::new();
    let mut query = String::new();
    let mut no_sync = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--offset" if i + 1 < args.len() => {
                offset = args[i + 1].parse().unwrap_or(0).max(0);
                i += 2;
            }
            "--limit" if i + 1 < args.len() => {
                limit = args[i + 1].parse().unwrap_or(30).clamp(1, 200);
                i += 2;
            }
            "--kind" if i + 1 < args.len() => {
                kind = args[i + 1].clone();
                i += 2;
            }
            "--month" if i + 1 < args.len() => {
                month = args[i + 1].clone();
                i += 2;
            }
            "--query" if i + 1 < args.len() => {
                query = args[i + 1].trim().to_lowercase();
                i += 2;
            }
            "--no-sync" => {
                no_sync = true;
                i += 1;
            }
            _ => i += 1,
        }
    }

    let mut conn = match open_db() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("shotctl: {}", e);
            return 1;
        }
    };

    if offset == 0 && !no_sync {
        sync_index(&mut conn);
    }

    let mut where_parts: Vec<String> = Vec::new();
    let mut bind_vals: Vec<String> = Vec::new();

    match kind.as_str() {
        "bundle" => where_parts.push("output_count > 1".into()),
        "region" => where_parts.push("kind = 'region'".into()),
        "stitch" => where_parts.push("kind = 'stitch'".into()),
        "full" => where_parts.push("kind = 'full'".into()),
        _ => {}
    }
    if !month.is_empty() && month != "all" {
        bind_vals.push(month.clone());
        where_parts.push(format!("month = ?{}", bind_vals.len()));
    }
    if !query.is_empty() {
        bind_vals.push(format!("%{}%", query));
        let idx = bind_vals.len();
        where_parts.push(format!(
            "(lower(primary_path) LIKE ?{idx} OR lower(focused_output) LIKE ?{idx} OR lower(month) LIKE ?{idx})"
        ));
    }

    let where_sql = if where_parts.is_empty() {
        String::new()
    } else {
        format!("WHERE {}", where_parts.join(" AND "))
    };

    let total: i64 = {
        let sql = format!("SELECT COUNT(*) FROM shots {}", where_sql);
        let mut stmt = match conn.prepare(&sql) {
            Ok(s) => s,
            Err(e) => {
                eprintln!("shotctl: {}", e);
                return 1;
            }
        };
        let params_refs: Vec<&dyn rusqlite::ToSql> =
            bind_vals.iter().map(|s| s as &dyn rusqlite::ToSql).collect();
        stmt.query_row(params_refs.as_slice(), |r| r.get(0)).unwrap_or(0)
    };

    let bundle_count: i64 = conn
        .query_row("SELECT COUNT(*) FROM shots WHERE output_count > 1", [], |r| r.get(0))
        .unwrap_or(0);

    let mut months: Vec<String> = Vec::new();
    if let Ok(mut stmt) = conn.prepare("SELECT DISTINCT month FROM shots ORDER BY month DESC LIMIT 24") {
        if let Ok(rows) = stmt.query_map([], |r| r.get::<_, String>(0)) {
            for m in rows.flatten() {
                if !m.is_empty() {
                    months.push(m);
                }
            }
        }
    }

    let mut raw_items: Vec<ShotListItem> = Vec::new();
    let sql = format!(
        "SELECT id, kind, created_at, month, primary_path, stitched_path, focused_output, output_count, width, height, size_bytes, meta_json
         FROM shots {} ORDER BY created_at DESC, id DESC LIMIT {} OFFSET {}",
        where_sql, limit, offset
    );
    if let Ok(mut stmt) = conn.prepare(&sql) {
        let params_refs: Vec<&dyn rusqlite::ToSql> =
            bind_vals.iter().map(|s| s as &dyn rusqlite::ToSql).collect();
        if let Ok(rows) = stmt.query_map(params_refs.as_slice(), |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, i64>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, String>(4)?,
                r.get::<_, String>(5)?,
                r.get::<_, String>(6)?,
                r.get::<_, i64>(7)?,
                r.get::<_, i64>(8)?,
                r.get::<_, i64>(9)?,
                r.get::<_, i64>(10)?,
                r.get::<_, String>(11)?,
            ))
        }) {
            for row in rows.flatten() {
                let (id, kind, created_at, month, path, stitched_path, focused_output, output_count, width, height, size_bytes, meta_json) = row;
                let p = Path::new(&path);
                let filename = p
                    .file_name()
                    .map(|s| s.to_string_lossy().to_string())
                    .unwrap_or_default();
                let outputs: Vec<OutputEntry> = if !meta_json.is_empty() {
                    serde_json::from_str::<BundleMeta>(&meta_json)
                        .map(|m| m.outputs)
                        .unwrap_or_default()
                } else {
                    Vec::new()
                };
                raw_items.push(ShotListItem {
                    id,
                    kind,
                    created_at,
                    month,
                    filename,
                    path,
                    stitched_path,
                    thumb: String::new(),
                    focused_output,
                    output_count,
                    width,
                    height,
                    size_bytes,
                    outputs,
                });
            }
        }
    }

    // 并行生成本页缺失缩略图（最多 4 线程），老旧历史翻页首刷提速 ~3.5×
    let mut need_paths: Vec<String> = Vec::new();
    let mut need_seen: HashSet<String> = HashSet::new();
    for it in &raw_items {
        if !it.path.is_empty() && need_seen.insert(it.path.clone()) {
            need_paths.push(it.path.clone());
        }
        for o in &it.outputs {
            if !o.file.is_empty() && need_seen.insert(o.file.clone()) {
                need_paths.push(o.file.clone());
            }
        }
    }
    let thumb_map: HashMap<String, String> = if need_paths.len() <= 4 {
        need_paths
            .into_iter()
            .map(|p| {
                let t = ensure_thumb(Path::new(&p));
                (p, t)
            })
            .collect()
    } else {
        let workers = 4usize.min(need_paths.len());
        let chunk_sz = (need_paths.len() + workers - 1) / workers;
        let mut handles = Vec::new();
        for chunk in need_paths.chunks(chunk_sz) {
            let owned: Vec<String> = chunk.to_vec();
            handles.push(thread::spawn(move || {
                owned
                    .into_iter()
                    .map(|p| {
                        let t = ensure_thumb(Path::new(&p));
                        (p, t)
                    })
                    .collect::<Vec<_>>()
            }));
        }
        let mut map = HashMap::with_capacity(need_paths.len());
        for h in handles {
            if let Ok(pairs) = h.join() {
                for (p, t) in pairs {
                    map.insert(p, t);
                }
            }
        }
        map
    };

    for it in &mut raw_items {
        if let Some(t) = thumb_map.get(&it.path) {
            it.thumb = t.clone();
        }
        for o in &mut it.outputs {
            if let Some(t) = thumb_map.get(&o.file) {
                o.thumb = t.clone();
            }
        }
    }
    let items = raw_items;

    let resp = ShotListResponse {
        total,
        bundle_count,
        months,
        offset,
        limit,
        has_more: offset + (items.len() as i64) < total,
        items,
    };
    if let Ok(s) = serde_json::to_string(&resp) {
        println!("{}", s);
    }
    0
}

fn cmd_stitch(id: &str, args: &[String]) -> i32 {
    let mut filter_outputs: Option<HashSet<String>> = None;
    let mut bg_mode = String::from("transparent");
    let mut pad: u32 = 0;
    let mut do_copy = false;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--outputs" if i + 1 < args.len() => {
                let set: HashSet<String> = args[i + 1]
                    .split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect();
                if !set.is_empty() {
                    filter_outputs = Some(set);
                }
                i += 2;
            }
            "--bg" if i + 1 < args.len() => {
                bg_mode = args[i + 1].clone();
                i += 2;
            }
            "--pad" if i + 1 < args.len() => {
                pad = args[i + 1].parse().unwrap_or(0).min(128);
                i += 2;
            }
            "--copy" => {
                do_copy = true;
                i += 1;
            }
            _ => i += 1,
        }
    }

    let conn = match open_db() {
        Ok(c) => c,
        Err(e) => {
            println!("{{\"ok\":false,\"error\":{:?}}}", e);
            return 1;
        }
    };

    let meta_json: String = match conn.query_row(
        "SELECT meta_json FROM shots WHERE id = ?1",
        params![id],
        |r| r.get::<_, String>(0),
    ) {
        Ok(s) if !s.is_empty() => s,
        _ => {
            let mpath = bundles_root().join(id).join("meta.json");
            match fs::read_to_string(&mpath) {
                Ok(s) => s,
                Err(_) => {
                    println!("{{\"ok\":false,\"error\":\"未找到多屏元数据\"}}");
                    return 1;
                }
            }
        }
    };

    let mut meta: BundleMeta = match serde_json::from_str(&meta_json) {
        Ok(m) => m,
        Err(e) => {
            println!("{{\"ok\":false,\"error\":{:?}}}", format!("meta 解析失败: {e}"));
            return 1;
        }
    };

    let chosen: Vec<OutputEntry> = meta
        .outputs
        .iter()
        .filter(|o| {
            !o.file.is_empty()
                && Path::new(&o.file).is_file()
                && filter_outputs
                    .as_ref()
                    .map(|s| s.contains(&o.name))
                    .unwrap_or(true)
        })
        .cloned()
        .collect();

    if chosen.is_empty() {
        println!("{{\"ok\":false,\"error\":\"所选屏幕无可用分片文件\"}}");
        return 1;
    }

    // 仅选单屏时直接复制/返回该文件，不做多余重编码
    if chosen.len() == 1 {
        let p = Path::new(&chosen[0].file);
        if do_copy {
            let _ = copy_image_to_clipboard(p);
            notify("已复制单屏截图", &chosen[0].file);
        }
        let (w, h) = fast_image_dims(p);
        println!(
            "{}",
            serde_json::json!({
                "ok": true,
                "path": chosen[0].file,
                "width": w,
                "height": h
            })
        );
        return 0;
    }

    let min_x = chosen.iter().map(|o| o.x).min().unwrap_or(0);
    let min_y = chosen.iter().map(|o| o.y).min().unwrap_or(0);
    let max_x = chosen
        .iter()
        .map(|o| o.x + o.width as i32)
        .max()
        .unwrap_or(0);
    let max_y = chosen
        .iter()
        .map(|o| o.y + o.height as i32)
        .max()
        .unwrap_or(0);

    let canvas_w = ((max_x - min_x).max(1) as u32) + pad * 2;
    let canvas_h = ((max_y - min_y).max(1) as u32) + pad * 2;

    let bg_px = match bg_mode.as_str() {
        "dark" => Rgba([24, 24, 27, 255]),
        "cream" => Rgba([251, 246, 240, 255]),
        _ => Rgba([0, 0, 0, 0]),
    };

    let mut canvas = RgbaImage::from_pixel(canvas_w, canvas_h, bg_px);

    for o in &chosen {
        let img = match image::open(&o.file) {
            Ok(i) => i,
            Err(_) => continue,
        };
        let (iw, ih) = img.dimensions();
        let rgba = if iw != o.width || ih != o.height {
            img.resize_exact(o.width, o.height, image::imageops::FilterType::Triangle)
                .to_rgba8()
        } else {
            img.to_rgba8()
        };
        let dx = ((o.x - min_x).max(0) as u32) + pad;
        let dy = ((o.y - min_y).max(0) as u32) + pad;
        image::imageops::overlay(&mut canvas, &rgba, dx as i64, dy as i64);
    }

    let ts = now_unix();
    let month_dir = shots_root().join(month_str(ts));
    let _ = fs::create_dir_all(&month_dir);
    let stitch_id = unique_shot_id(&conn, &format!("stitch_{}", stamp_str(ts)));
    let suffix = stitch_id.strip_prefix("stitch_").unwrap_or(&stitch_id);
    let out_path = month_dir.join(format!("Stitch_{}.png", suffix));
    let save_res = File::create(&out_path)
        .map_err(|e| format!("{e}"))
        .and_then(|f| {
            let mut w = BufWriter::new(f);
            let enc = PngEncoder::new_with_quality(&mut w, CompressionType::Fast, FilterType::Sub);
            enc.write_image(
                canvas.as_raw(),
                canvas_w,
                canvas_h,
                image::ExtendedColorType::Rgba8,
            )
            .map_err(|e| format!("{e}"))
        });
    if let Err(e) = save_res {
        let _ = fs::remove_file(&out_path);
        println!("{{\"ok\":false,\"error\":{:?}}}", format!("写拼图失败: {e}"));
        return 1;
    }

    let out_str = out_path.to_string_lossy().to_string();
    meta.stitched_file = out_str.clone();
    if let Ok(s) = serde_json::to_string_pretty(&meta) {
        let _ = fs::write(bundles_root().join(id).join("meta.json"), &s);
        let _ = conn.execute(
            "UPDATE shots SET stitched_path = ?1, meta_json = ?2 WHERE id = ?3",
            params![out_str, s, id],
        );
    }
    let _ = upsert_shot(&conn, &stitch_id, "stitch", ts, &out_path, "", "", 1, "");

    if do_copy {
        let copied = copy_image_to_clipboard(&out_path);
        notify(
            "全景拼图已生成",
            &format!(
                "{}（{}×{}）\n{}",
                if copied { "已复制到剪贴板" } else { "已保存" },
                canvas_w,
                canvas_h,
                out_path.display()
            ),
        );
    }

    println!(
        "{}",
        serde_json::json!({
            "ok": true,
            "path": out_str,
            "width": canvas_w,
            "height": canvas_h
        })
    );
    0
}

fn cmd_copy(path_str: &str) -> i32 {
    let p = Path::new(path_str);
    if !p.is_file() {
        eprintln!("shotctl: file not found: {}", path_str);
        return 1;
    }
    if copy_image_to_clipboard(p) {
        notify("截图已复制到剪贴板", &p.file_name().map(|s| s.to_string_lossy().to_string()).unwrap_or_default());
        0
    } else {
        1
    }
}

fn cmd_delete(id: &str, keep_files: bool) -> i32 {
    let conn = match open_db() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("shotctl: {}", e);
            return 1;
        }
    };
    let row: Option<(String, String)> = conn
        .query_row(
            "SELECT primary_path, meta_json FROM shots WHERE id = ?1",
            params![id],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .ok();
    let _ = conn.execute("DELETE FROM shots WHERE id = ?1", params![id]);
    if let Some((primary, meta_json)) = row {
        // 先删分片缩略图再删分片目录，避免留下孤儿缓存；独立索引的 Stitch 成品保留由用户单独管理
        if !meta_json.is_empty() {
            if let Ok(meta) = serde_json::from_str::<BundleMeta>(&meta_json) {
                for o in &meta.outputs {
                    if !o.file.is_empty() && o.file != primary {
                        remove_thumb_for(Path::new(&o.file));
                    }
                }
            }
        }
        if !keep_files && !primary.is_empty() {
            let p = Path::new(&primary);
            remove_thumb_for(p);
            let _ = fs::remove_file(p);
        }
    }
    let bdir = bundles_root().join(id);
    if bdir.is_dir() {
        let _ = fs::remove_dir_all(&bdir);
    }
    0
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() < 2 {
        eprintln!("usage: shotctl <capture|list|stitch|copy|delete|open-dir> ...");
        std::process::exit(1);
    }
    let code = match args[1].as_str() {
        "capture" => match args.get(2).map(|s| s.as_str()) {
            Some("full") => cmd_capture_full(),
            Some("region") => cmd_capture_region(args.get(3).map(|s| s.as_str())),
            _ => {
                eprintln!("usage: shotctl capture <full|region> [geometry]");
                1
            }
        },
        "_capture-others" => {
            if args.len() >= 4 {
                cmd_capture_others(&args[2], Path::new(&args[3]))
            } else {
                1
            }
        }
        "list" => cmd_list(&args[2..]),
        "stitch" => {
            if args.len() >= 3 {
                cmd_stitch(&args[2], &args[3..])
            } else {
                eprintln!("usage: shotctl stitch <id> [--outputs ...] [--bg ...] [--pad N] [--copy]");
                1
            }
        }
        "copy" => {
            if args.len() >= 3 {
                cmd_copy(&args[2])
            } else {
                1
            }
        }
        "delete" => {
            if args.len() >= 3 {
                let keep = args[3..].iter().any(|a| a == "--keep-files");
                cmd_delete(&args[2], keep)
            } else {
                1
            }
        }
        "open-dir" => {
            let target = args
                .get(2)
                .map(PathBuf::from)
                .map(|p| {
                    if p.is_file() {
                        p.parent().map(Path::to_path_buf).unwrap_or_else(shots_root)
                    } else if p.is_dir() {
                        p
                    } else {
                        shots_root()
                    }
                })
                .unwrap_or_else(shots_root);
            let _ = Command::new("xdg-open")
                .arg(&target)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn();
            0
        }
        _ => {
            eprintln!("unknown subcommand: {}", args[1]);
            1
        }
    };
    let _ = std::io::stdout().flush();
    std::process::exit(code);
}
