// clipd — 原生 Wayland 多模态剪贴板守护进程（zwlr_data_control_v1）
//
// 单进程替代 cliphist + cliphist-watch + cliphist-watch-image + wl-clip-persist：
//   - 监听常规剪贴板（不动中键 primary），优先捕获 text/uri-list 与 x-special/gnome-copied-files
//     （完整保留文件/视频语义，只存路径引用 + 封面缩略图，不复制大文件）
//   - 原生捕获图片位图（SHA-256 内容寻址去重，500 MiB LRU 上限）与纯文本（2000 条）
//   - 通过 $XDG_RUNTIME_DIR/qsl/clipd.sock 接受 clipboardctl 的 paste / offer_image_file / clear：
//     - paste: 还原完整 MIME 集合（文件类同时提供 text/uri-list + gnome-copied-files + text/plain）
//     - offer_image_file: 零副本引用 shotctl 截图 PNG 并立刻接管 selection，彻底消除重复存储
//   - 源应用退出触发 Selection(None) 时自动接管保活（通过 SENTINEL_MIME 杜绝自循环）

mod store;

use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{BufRead, BufReader, Read, Write};
use std::os::fd::{AsFd, AsRawFd, FromRawFd, OwnedFd};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};
use store::{OfferData, SelectionPayload, SENTINEL_MIME};
use wayland_client::backend::ObjectId;
use wayland_client::protocol::{wl_registry, wl_seat};
use wayland_client::{Connection, Dispatch, EventQueue, Proxy, QueueHandle};
use wayland_protocols_wlr::data_control::v1::client::{
    zwlr_data_control_device_v1::{self, ZwlrDataControlDeviceV1},
    zwlr_data_control_manager_v1::ZwlrDataControlManagerV1,
    zwlr_data_control_offer_v1::{self, ZwlrDataControlOfferV1},
    zwlr_data_control_source_v1::{self, ZwlrDataControlSourceV1},
};

#[derive(Debug, Deserialize)]
struct IpcReq {
    cmd: String,
    #[serde(default)]
    id: Option<i64>,
    #[serde(default)]
    path: Option<String>,
}

#[derive(Debug, Serialize)]
struct IpcResp {
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    id: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

struct ClipState {
    seat: Option<wl_seat::WlSeat>,
    manager: Option<ZwlrDataControlManagerV1>,
    device: Option<ZwlrDataControlDeviceV1>,
    offers: HashMap<ObjectId, Vec<String>>,
    current_offer: Option<ZwlrDataControlOfferV1>,
    active_sources: HashMap<ObjectId, (ZwlrDataControlSourceV1, HashMap<String, OfferData>)>,
    last_captured: Arc<Mutex<Option<SelectionPayload>>>,
    // 单调捕获序号：防止慢速后台线程完成后把旧内容回写覆盖掉更新的 last_captured
    capture_seq: Arc<AtomicU64>,
    self_owning: bool,
    // Selection(None) 防抖截止时间：GTK/Chromium/Thunar 复制前会先发 set_selection(NULL)
    // 再发新 selection；延迟 150ms 确认源应用真的退出后再接管保活，绝不抢占刚复制的新内容
    persist_deadline: Option<Instant>,
    running: bool,
}

impl ClipState {
    fn new() -> Self {
        Self {
            seat: None,
            manager: None,
            device: None,
            offers: HashMap::new(),
            current_offer: None,
            active_sources: HashMap::new(),
            last_captured: Arc::new(Mutex::new(None)),
            capture_seq: Arc::new(AtomicU64::new(0)),
            self_owning: false,
            persist_deadline: None,
            running: true,
        }
    }

    fn set_selection(&mut self, payload: SelectionPayload, qh: &QueueHandle<Self>) -> Result<(), String> {
        let mgr = self.manager.as_ref().ok_or("no data_control_manager")?;
        let dev = self.device.as_ref().ok_or("no data_control_device")?;
        let src = mgr.create_data_source(qh, ());
        for (mime, _) in &payload.mimes {
            src.offer(mime.clone());
        }
        let map = store::payload_to_map(&payload);
        let id = src.id();
        dev.set_selection(Some(&src));
        self.active_sources.insert(id, (src, map));
        self.self_owning = true;
        self.persist_deadline = None;
        self.capture_seq.fetch_add(1, Ordering::SeqCst);
        if let Ok(mut guard) = self.last_captured.lock() {
            *guard = Some(payload);
        }
        Ok(())
    }
}

fn choose_mime(mimes: &[String]) -> Option<(String, &'static str)> {
    // 跳过密码管理器敏感内容
    for m in mimes {
        if m == "x-kde-passwordManagerHint"
            || m.starts_with("application/x-keepass")
            || m == "application/x-password"
        {
            return None;
        }
    }
    // 1) 文件/视频优先（优先标准 text/uri-list，再回退 gnome-copied-files，前缀匹配带 charset 参数）
    for pref in ["text/uri-list", "x-special/gnome-copied-files"] {
        if let Some(m) = mimes.iter().find(|m| m.as_str() == pref || m.starts_with(&format!("{};", pref))) {
            return Some((m.clone(), "uri"));
        }
    }
    // 2) 原始图片
    for pref in ["image/png", "image/webp", "image/jpeg", "image/gif", "image/bmp"] {
        if let Some(m) = mimes.iter().find(|m| m.as_str() == pref || m.starts_with(&format!("{};", pref))) {
            return Some((m.clone(), "image"));
        }
    }
    // 3) 纯文本
    for pref in ["text/plain;charset=utf-8", "UTF8_STRING", "text/plain"] {
        if let Some(m) = mimes.iter().find(|m| m.as_str() == pref || m.starts_with(&format!("{};", pref))) {
            return Some((m.clone(), "text"));
        }
    }
    None
}

fn make_pipe() -> Result<(OwnedFd, OwnedFd), String> {
    let mut fds = [0 as libc::c_int; 2];
    let rc = unsafe { libc::pipe2(fds.as_mut_ptr(), libc::O_CLOEXEC) };
    if rc != 0 {
        return Err("pipe2 failed".into());
    }
    unsafe { Ok((OwnedFd::from_raw_fd(fds[0]), OwnedFd::from_raw_fd(fds[1]))) }
}

// 带 3s 单次读取超时与字节上限的管道读取，防止卡死源应用拖垮 clipd
fn read_pipe_bounded(fd: OwnedFd, max_bytes: usize) -> Vec<u8> {
    let raw_fd = fd.as_raw_fd();
    unsafe {
        let flags = libc::fcntl(raw_fd, libc::F_GETFL);
        if flags >= 0 {
            libc::fcntl(raw_fd, libc::F_SETFL, flags | libc::O_NONBLOCK);
        }
    }
    let mut file = File::from(fd);
    let mut buf = Vec::new();
    let mut chunk = [0u8; 16384];
    let mut pfd = libc::pollfd {
        fd: raw_fd,
        events: libc::POLLIN,
        revents: 0,
    };

    loop {
        let prc = unsafe { libc::poll(&mut pfd, 1, 3000) };
        if prc < 0 {
            if std::io::Error::last_os_error().kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }
        if prc == 0 {
            break;
        }
        match file.read(&mut chunk) {
            Ok(0) => break,
            Ok(n) => {
                if buf.len() + n > max_bytes {
                    buf.clear();
                    break;
                }
                buf.extend_from_slice(&chunk[..n]);
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
            Err(_) => break,
        }
    }
    buf
}

// 带 5s 写超时的非阻塞管道写出，避免挂死的目标应用永久占用发送线程
fn write_all_bounded(fd: OwnedFd, mut data: &[u8]) {
    let raw_fd = fd.as_raw_fd();
    unsafe {
        let flags = libc::fcntl(raw_fd, libc::F_GETFL);
        if flags >= 0 {
            libc::fcntl(raw_fd, libc::F_SETFL, flags | libc::O_NONBLOCK);
        }
    }
    let mut out = File::from(fd);
    let mut pfd = libc::pollfd {
        fd: raw_fd,
        events: libc::POLLOUT,
        revents: 0,
    };
    while !data.is_empty() {
        let prc = unsafe { libc::poll(&mut pfd, 1, 5000) };
        if prc < 0 {
            if std::io::Error::last_os_error().kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }
        if prc == 0 || (pfd.revents & (libc::POLLERR | libc::POLLHUP | libc::POLLNVAL)) != 0 {
            break;
        }
        match out.write(data) {
            Ok(0) => break,
            Ok(n) => data = &data[n..],
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
            Err(_) => break,
        }
    }
}

fn stream_file_bounded(fd: OwnedFd, path: &Path) {
    let Ok(mut src) = File::open(path) else {
        return;
    };
    let raw_fd = fd.as_raw_fd();
    unsafe {
        let flags = libc::fcntl(raw_fd, libc::F_GETFL);
        if flags >= 0 {
            libc::fcntl(raw_fd, libc::F_SETFL, flags | libc::O_NONBLOCK);
        }
    }
    let mut out = File::from(fd);
    let mut buf = [0u8; 32768];
    let mut pfd = libc::pollfd {
        fd: raw_fd,
        events: libc::POLLOUT,
        revents: 0,
    };
    loop {
        let n = match src.read(&mut buf) {
            Ok(0) => break,
            Ok(n) => n,
            Err(_) => break,
        };
        let mut off = 0;
        while off < n {
            let prc = unsafe { libc::poll(&mut pfd, 1, 5000) };
            if prc < 0 {
                if std::io::Error::last_os_error().kind() == std::io::ErrorKind::Interrupted {
                    continue;
                }
                return;
            }
            if prc == 0 || (pfd.revents & (libc::POLLERR | libc::POLLHUP | libc::POLLNVAL)) != 0 {
                return;
            }
            match out.write(&buf[off..n]) {
                Ok(0) => return,
                Ok(w) => off += w,
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
                Err(_) => return,
            }
        }
    }
}

impl Dispatch<wl_registry::WlRegistry, ()> for ClipState {
    fn event(
        state: &mut Self,
        registry: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        if let wl_registry::Event::Global {
            name,
            interface,
            version,
        } = event
        {
            if interface == "wl_seat" && state.seat.is_none() {
                state.seat = Some(registry.bind::<wl_seat::WlSeat, _, _>(name, version.min(7), qh, ()));
            } else if interface == "zwlr_data_control_manager_v1" && state.manager.is_none() {
                state.manager = Some(
                    registry.bind::<ZwlrDataControlManagerV1, _, _>(name, version.min(2), qh, ()),
                );
            }
        }
    }
}

impl Dispatch<wl_seat::WlSeat, ()> for ClipState {
    fn event(
        _: &mut Self,
        _: &wl_seat::WlSeat,
        _: wl_seat::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ZwlrDataControlManagerV1, ()> for ClipState {
    fn event(
        _: &mut Self,
        _: &ZwlrDataControlManagerV1,
        _: <ZwlrDataControlManagerV1 as Proxy>::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ZwlrDataControlOfferV1, ()> for ClipState {
    fn event(
        state: &mut Self,
        offer: &ZwlrDataControlOfferV1,
        event: zwlr_data_control_offer_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let zwlr_data_control_offer_v1::Event::Offer { mime_type } = event {
            state.offers.entry(offer.id()).or_default().push(mime_type);
        }
    }
}

impl Dispatch<ZwlrDataControlDeviceV1, ()> for ClipState {
    // data_offer (opcode 0) 会在客户端动态创建子对象 ZwlrDataControlOfferV1，
    // wayland-client 0.31 必须声明 event_created_child! 否则首次收事件即 panic
    wayland_client::event_created_child!(ClipState, ZwlrDataControlDeviceV1, [
        zwlr_data_control_device_v1::EVT_DATA_OFFER_OPCODE => (ZwlrDataControlOfferV1, ()),
    ]);

    fn event(
        state: &mut Self,
        _: &ZwlrDataControlDeviceV1,
        event: zwlr_data_control_device_v1::Event,
        _: &(),
        conn: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_data_control_device_v1::Event::DataOffer { id } => {
                if state.offers.len() > 64 {
                    state.offers.clear();
                }
                state.offers.entry(id.id()).or_default();
            }
            zwlr_data_control_device_v1::Event::PrimarySelection { id } => {
                // 不接管中键 primary selection，避免破坏终端选中粘贴习惯
                if let Some(offer) = id {
                    state.offers.remove(&offer.id());
                    offer.destroy();
                }
            }
            zwlr_data_control_device_v1::Event::Finished => {
                state.running = false;
            }
            zwlr_data_control_device_v1::Event::Selection { id: None } => {
                // 延迟 150ms 再接管保活：Thunar/GTK/Chromium 复制时会先清空再设新 selection，
                // 若立刻 set_selection 会把用户刚复制的新内容覆盖回旧条目（导致首次必丢）
                if !state.self_owning {
                    let has_cached = state
                        .last_captured
                        .lock()
                        .ok()
                        .is_some_and(|g| g.is_some());
                    if has_cached {
                        state.persist_deadline = Some(Instant::now() + Duration::from_millis(150));
                    }
                }
            }
            zwlr_data_control_device_v1::Event::Selection { id: Some(offer) } => {
                // 收到新的 selection 立刻取消保活定时器，绝不抢占新内容
                state.persist_deadline = None;
                // 延迟销毁上一个 offer，确保新 offer 的异步 receive 期间对象全程存活
                if let Some(prev) = state.current_offer.take() {
                    prev.destroy();
                }
                let mimes = state.offers.remove(&offer.id()).unwrap_or_default();
                if mimes.iter().any(|m| m == SENTINEL_MIME) {
                    offer.destroy();
                    return;
                }
                state.self_owning = false;

                let Some((chosen_mime, category)) = choose_mime(&mimes) else {
                    eprintln!("clipd: skip selection mimes={:?}", mimes);
                    offer.destroy();
                    return;
                };
                eprintln!("clipd: capture category={} mime={} (all={:?})", category, chosen_mime, mimes);

                let Ok((read_fd, write_fd)) = make_pipe() else {
                    offer.destroy();
                    return;
                };
                offer.receive(chosen_mime.clone(), write_fd.as_fd());
                let _ = conn.flush();
                // 立刻关掉写端，让读端在源应用写完关闭后能正常收到 EOF
                drop(write_fd);
                state.current_offer = Some(offer);

                let last_slot = Arc::clone(&state.last_captured);
                let seq_ref = Arc::clone(&state.capture_seq);
                let my_seq = seq_ref.fetch_add(1, Ordering::SeqCst) + 1;
                thread::spawn(move || {
                    let limit = if category == "image" {
                        store::MAX_IMAGE_INGEST_BYTES
                    } else {
                        4 * 1024 * 1024
                    };
                    let bytes = read_pipe_bounded(read_fd, limit);
                    if bytes.is_empty() {
                        eprintln!("clipd: empty read for {}", chosen_mime);
                        return;
                    }
                    let Ok(db) = store::open_db() else {
                        return;
                    };
                    let mut enrich_task: Option<(i64, String, std::path::PathBuf)> = None;
                    let ingested_id: Option<i64> = match category {
                        "uri" => {
                            let raw = String::from_utf8_lossy(&bytes);
                            match store::ingest_uris_fast(&db, &raw) {
                                Ok(Some((id, kind, paths))) => {
                                    if (kind == "video_file" || kind == "image_file") && paths.len() == 1 {
                                        enrich_task = Some((id, kind, std::path::PathBuf::from(&paths[0])));
                                    }
                                    Some(id)
                                }
                                Ok(None) => None,
                                Err(e) => {
                                    eprintln!("clipd: ingest_uris error: {}", e);
                                    None
                                }
                            }
                        }
                        "image" => store::ingest_image_bytes(&db, &chosen_mime, &bytes)
                            .ok()
                            .flatten(),
                        "text" => {
                            let raw = String::from_utf8_lossy(&bytes);
                            store::ingest_text(&db, &raw).ok().flatten()
                        }
                        _ => None,
                    };
                    if let Some(id) = ingested_id {
                        let _ = store::refresh_list_cache(&db);
                        if seq_ref.load(Ordering::SeqCst) == my_seq {
                            if let Some(rec) = store::load_record(&db, id) {
                                if let Some(payload) = store::build_offer_payload(&rec) {
                                    if let Ok(mut g) = last_slot.lock() {
                                        if seq_ref.load(Ordering::SeqCst) == my_seq {
                                            *g = Some(payload);
                                        }
                                    }
                                }
                            }
                        }
                    }
                    // 阶段 2：后台非阻塞补封面/时长（不影响秒入库与 Super+Z 立刻可见）
                    if let Some((eid, ekind, epath)) = enrich_task {
                        store::enrich_media_entry(eid, &ekind, &epath);
                    }
                });
            }
            _ => {}
        }
    }
}

impl Dispatch<ZwlrDataControlSourceV1, ()> for ClipState {
    fn event(
        state: &mut Self,
        source: &ZwlrDataControlSourceV1,
        event: zwlr_data_control_source_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_data_control_source_v1::Event::Send { mime_type, fd } => {
                let data_opt = state
                    .active_sources
                    .get(&source.id())
                    .and_then(|(_, map)| map.get(&mime_type).cloned());
                thread::spawn(move || {
                    if let Some(data) = data_opt {
                        match data {
                            OfferData::Bytes(b) => write_all_bounded(fd, &b),
                            OfferData::File(p) => stream_file_bounded(fd, &p),
                        }
                    }
                });
            }
            zwlr_data_control_source_v1::Event::Cancelled => {
                if let Some((src, _)) = state.active_sources.remove(&source.id()) {
                    src.destroy();
                }
                state.self_owning = !state.active_sources.is_empty();
            }
            _ => {}
        }
    }
}

fn handle_ipc_client(
    mut stream: UnixStream,
    state: &mut ClipState,
    qh: &QueueHandle<ClipState>,
) {
    let _ = stream.set_read_timeout(Some(std::time::Duration::from_secs(2)));
    let mut line = String::new();
    {
        let mut reader = BufReader::new(&stream);
        if reader.read_line(&mut line).is_err() {
            return;
        }
    }
    let req: IpcReq = match serde_json::from_str(line.trim()) {
        Ok(r) => r,
        Err(e) => {
            let _ = serde_json::to_writer(
                &mut stream,
                &IpcResp {
                    ok: false,
                    id: None,
                    error: Some(format!("bad json: {e}")),
                },
            );
            let _ = stream.write_all(b"\n");
            return;
        }
    };

    let resp = match req.cmd.as_str() {
        "ping" => IpcResp {
            ok: true,
            id: None,
            error: None,
        },
        "paste" => match req.id {
            Some(id) => match store::open_db() {
                Ok(db) => match store::load_record(&db, id) {
                    Some(rec) => match store::build_offer_payload(&rec) {
                        Some(payload) => match state.set_selection(payload, qh) {
                            Ok(()) => {
                                store::bump_entry(&db, id);
                                let _ = store::refresh_list_cache(&db);
                                IpcResp {
                                    ok: true,
                                    id: Some(id),
                                    error: None,
                                }
                            }
                            Err(e) => IpcResp {
                                ok: false,
                                id: None,
                                error: Some(e),
                            },
                        },
                        None => IpcResp {
                            ok: false,
                            id: None,
                            error: Some("源文件或二进制已不存在".into()),
                        },
                    },
                    None => IpcResp {
                        ok: false,
                        id: None,
                        error: Some("条目不存在".into()),
                    },
                },
                Err(e) => IpcResp {
                    ok: false,
                    id: None,
                    error: Some(e),
                },
            },
            None => IpcResp {
                ok: false,
                id: None,
                error: Some("missing id".into()),
            },
        },
        "offer_image_file" => match req.path {
            Some(p) if !p.is_empty() => match store::open_db() {
                Ok(db) => match store::ingest_image_file_ref_fast(&db, Path::new(&p)) {
                    Ok(Some((id, abs, need_thumb))) => {
                        let _ = store::refresh_list_cache(&db);
                        if let Some(rec) = store::load_record(&db, id) {
                            if let Some(payload) = store::build_offer_payload(&rec) {
                                let _ = state.set_selection(payload, qh);
                            }
                        }
                        if need_thumb {
                            thread::spawn(move || {
                                store::enrich_media_entry(id, "image", &abs);
                            });
                        }
                        IpcResp {
                            ok: true,
                            id: Some(id),
                            error: None,
                        }
                    }
                    Ok(None) => IpcResp {
                        ok: false,
                        id: None,
                        error: Some("not a regular file".into()),
                    },
                    Err(e) => IpcResp {
                        ok: false,
                        id: None,
                        error: Some(e),
                    },
                },
                Err(e) => IpcResp {
                    ok: false,
                    id: None,
                    error: Some(e),
                },
            },
            _ => IpcResp {
                ok: false,
                id: None,
                error: Some("missing path".into()),
            },
        },
        "clear" => {
            state.persist_deadline = None;
            state.capture_seq.fetch_add(1, Ordering::SeqCst);
            if let Ok(mut g) = state.last_captured.lock() {
                *g = None;
            }
            if let Ok(db) = store::open_db() {
                store::clear_all(&db);
            }
            IpcResp {
                ok: true,
                id: None,
                error: None,
            }
        }
        other => IpcResp {
            ok: false,
            id: None,
            error: Some(format!("unknown cmd: {other}")),
        },
    };

    let _ = serde_json::to_writer(&mut stream, &resp);
    let _ = stream.write_all(b"\n");
}

fn bind_ipc_socket() -> Result<UnixListener, String> {
    let sock = store::runtime_socket_path();
    if let Some(parent) = sock.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("mkdir socket dir: {e}"))?;
    }
    if sock.exists() {
        let _ = fs::remove_file(&sock);
    }
    let listener = UnixListener::bind(&sock).map_err(|e| format!("bind {}: {e}", sock.display()))?;
    listener
        .set_nonblocking(true)
        .map_err(|e| format!("nonblocking: {e}"))?;
    Ok(listener)
}

fn main() {
    // 粘贴目标提前关闭 fd 时绝不触发 SIGPIPE 杀掉守护进程
    unsafe {
        libc::signal(libc::SIGPIPE, libc::SIG_IGN);
    }

    if let Ok(db) = store::open_db() {
        let _ = store::refresh_list_cache(&db);
    }

    let conn = match Connection::connect_to_env() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("clipd: 无法连接 Wayland display: {}", e);
            std::process::exit(1);
        }
    };

    let mut event_queue: EventQueue<ClipState> = conn.new_event_queue();
    let qh = event_queue.handle();
    let display = conn.display();
    let _registry = display.get_registry(&qh, ());

    let mut state = ClipState::new();
    if let Err(e) = event_queue.roundtrip(&mut state) {
        eprintln!("clipd: Wayland roundtrip 失败: {}", e);
        std::process::exit(1);
    }

    let (Some(seat), Some(mgr)) = (state.seat.clone(), state.manager.clone()) else {
        eprintln!("clipd: 合成器未暴露 wl_seat 或 zwlr_data_control_manager_v1");
        std::process::exit(1);
    };
    state.device = Some(mgr.get_data_device(&seat, &qh, ()));
    if let Err(e) = event_queue.roundtrip(&mut state) {
        eprintln!("clipd: get_data_device roundtrip 失败: {}", e);
        std::process::exit(1);
    }

    let listener = match bind_ipc_socket() {
        Ok(l) => l,
        Err(e) => {
            eprintln!("clipd: {}", e);
            std::process::exit(1);
        }
    };
    let ipc_fd = listener.as_raw_fd();

    while state.running {
        if event_queue.dispatch_pending(&mut state).is_err() {
            break;
        }
        // 仅当 150ms 内未收到新 Selection 时才接管保活（源应用确实已退出）
        if let Some(dl) = state.persist_deadline {
            if Instant::now() >= dl {
                state.persist_deadline = None;
                if !state.self_owning {
                    let cached = state
                        .last_captured
                        .lock()
                        .ok()
                        .and_then(|g| g.clone());
                    if let Some(payload) = cached {
                        let _ = state.set_selection(payload, &qh);
                    }
                }
            }
        }
        if event_queue.flush().is_err() {
            break;
        }

        let Some(read_guard) = event_queue.prepare_read() else {
            continue;
        };
        let wl_fd = read_guard.connection_fd().as_raw_fd();

        let mut pfds = [
            libc::pollfd {
                fd: wl_fd,
                events: libc::POLLIN,
                revents: 0,
            },
            libc::pollfd {
                fd: ipc_fd,
                events: libc::POLLIN,
                revents: 0,
            },
        ];

        let timeout_ms: libc::c_int = match state.persist_deadline {
            Some(dl) => dl
                .saturating_duration_since(Instant::now())
                .as_millis()
                .clamp(1, 500) as libc::c_int,
            None => -1,
        };
        let rc = unsafe { libc::poll(pfds.as_mut_ptr(), 2, timeout_ms) };
        if rc < 0 {
            let err = std::io::Error::last_os_error();
            drop(read_guard);
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            break;
        }

        if (pfds[0].revents & (libc::POLLIN | libc::POLLHUP | libc::POLLERR)) != 0 {
            if read_guard.read().is_err() {
                break;
            }
        } else {
            drop(read_guard);
        }

        if (pfds[1].revents & libc::POLLIN) != 0 {
            loop {
                match listener.accept() {
                    Ok((stream, _)) => {
                        let _ = stream.set_nonblocking(false);
                        handle_ipc_client(stream, &mut state, &qh);
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                    Err(_) => break,
                }
            }
        }
    }

    let _ = fs::remove_file(store::runtime_socket_path());
}
