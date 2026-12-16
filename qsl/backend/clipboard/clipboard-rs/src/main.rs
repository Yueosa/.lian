// clipboardctl — 自研多模态剪贴板 CLI（对接 clipd + SQLite）
//
// 用法：
//   clipboardctl list [--limit N]            → stdout JSON + 刷新 ~/.cache/qsl/clipboard-list.json
//   clipboardctl paste <id> [mime]           → 经 clipd.sock 还原完整多 MIME selection（兼容回退 wl-copy）
//   clipboardctl offer-image-file <path>     → 零副本引用磁盘图片（shotctl 调用，不写重复 blob）
//   clipboardctl remove <id>                 → 删除条目与孤立资源 + stdout 回吐新列表
//   clipboardctl clear                       → 清空历史与自产缩略图

mod store;

use std::fs::File;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::process::{Command, Stdio};
use store::OfferData;

fn call_clipd(req: &serde_json::Value) -> Option<serde_json::Value> {
    let sock = store::runtime_socket_path();
    let mut stream = UnixStream::connect(&sock).ok()?;
    let _ = stream.set_read_timeout(Some(std::time::Duration::from_secs(3)));
    let _ = stream.set_write_timeout(Some(std::time::Duration::from_secs(2)));
    let s = serde_json::to_string(req).ok()?;
    stream.write_all(s.as_bytes()).ok()?;
    stream.write_all(b"\n").ok()?;
    let _ = stream.flush();
    let mut line = String::new();
    let mut reader = BufReader::new(stream);
    reader.read_line(&mut line).ok()?;
    serde_json::from_str(line.trim()).ok()
}

fn fallback_wl_copy(rec: &store::StoredRecord) -> i32 {
    let Some(payload) = store::build_offer_payload(rec) else {
        return 1;
    };
    let Some((mime, data)) = payload.mimes.into_iter().next() else {
        return 1;
    };
    let mut cmd = Command::new("wl-copy");
    cmd.args(["--type", &mime]);
    match data {
        OfferData::File(p) => {
            let Ok(f) = File::open(&p) else {
                return 1;
            };
            cmd.stdin(Stdio::from(f))
                .status()
                .map(|s| if s.success() { 0 } else { 1 })
                .unwrap_or(1)
        }
        OfferData::Bytes(b) => {
            let Ok(mut child) = cmd.stdin(Stdio::piped()).spawn() else {
                return 1;
            };
            if let Some(stdin) = child.stdin.as_mut() {
                let _ = stdin.write_all(&b);
            }
            child
                .wait()
                .map(|s| if s.success() { 0 } else { 1 })
                .unwrap_or(1)
        }
    }
}

fn cmd_list(limit: usize) -> i32 {
    let conn = match store::open_db() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("clipboardctl: {}", e);
            println!("[]");
            return 1;
        }
    };
    let items = store::list_entries(&conn, limit);
    store::write_list_cache(&items);
    if let Ok(s) = serde_json::to_string(&items) {
        println!("{}", s);
    }
    0
}

fn cmd_paste(id_str: &str) -> i32 {
    let Ok(id) = id_str.parse::<i64>() else {
        eprintln!("clipboardctl: invalid id '{}'", id_str);
        return 1;
    };
    if let Some(resp) = call_clipd(&serde_json::json!({ "cmd": "paste", "id": id })) {
        if resp.get("ok").and_then(|v| v.as_bool()) == Some(true) {
            return 0;
        }
    }
    // clipd 未启动时兜底：从 SQLite 读出交给 wl-copy
    let Ok(conn) = store::open_db() else {
        return 1;
    };
    let Some(rec) = store::load_record(&conn, id) else {
        return 1;
    };
    let rc = fallback_wl_copy(&rec);
    if rc == 0 {
        store::bump_entry(&conn, id);
        let _ = store::refresh_list_cache(&conn);
    }
    rc
}

fn cmd_offer_image_file(path: &str) -> i32 {
    if path.is_empty() || !Path::new(path).is_file() {
        return 1;
    }
    if let Some(resp) = call_clipd(&serde_json::json!({ "cmd": "offer_image_file", "path": path })) {
        if resp.get("ok").and_then(|v| v.as_bool()) == Some(true) {
            return 0;
        }
    }
    // 守护未运行时先入库零副本引用再走 wl-copy
    if let Ok(conn) = store::open_db() {
        if let Ok(Some(id)) = store::ingest_image_file_ref(&conn, Path::new(path)) {
            let _ = store::refresh_list_cache(&conn);
            if let Some(rec) = store::load_record(&conn, id) {
                return fallback_wl_copy(&rec);
            }
        }
    }
    1
}

fn cmd_remove(id_str: &str, limit: usize) -> i32 {
    let Ok(id) = id_str.parse::<i64>() else {
        return 1;
    };
    let Ok(conn) = store::open_db() else {
        return 1;
    };
    store::delete_entry(&conn, id);
    let items = store::list_entries(&conn, limit);
    store::write_list_cache(&items);
    if let Ok(s) = serde_json::to_string(&items) {
        println!("{}", s);
    }
    0
}

fn cmd_clear() -> i32 {
    if let Some(resp) = call_clipd(&serde_json::json!({ "cmd": "clear" })) {
        if resp.get("ok").and_then(|v| v.as_bool()) == Some(true) {
            return 0;
        }
    }
    if let Ok(conn) = store::open_db() {
        store::clear_all(&conn);
    }
    0
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let cmd = args.get(1).map(|s| s.as_str()).unwrap_or("list");

    let mut limit = store::DEFAULT_LIMIT;
    let mut i = 2;
    while i < args.len() {
        if args[i] == "--limit" && i + 1 < args.len() {
            if let Ok(v) = args[i + 1].parse::<usize>() {
                limit = v.clamp(1, 2000);
            }
            i += 2;
        } else {
            i += 1;
        }
    }

    let code = match cmd {
        "list" => cmd_list(limit),
        "paste" => match args.get(2) {
            Some(id) if !id.is_empty() => cmd_paste(id),
            _ => {
                eprintln!("usage: clipboardctl paste <id> [mime]");
                1
            }
        },
        "offer-image-file" => match args.get(2) {
            Some(p) if !p.is_empty() => cmd_offer_image_file(p),
            _ => {
                eprintln!("usage: clipboardctl offer-image-file <path>");
                1
            }
        },
        "remove" => match args.get(2) {
            Some(id) if !id.is_empty() => cmd_remove(id, limit),
            _ => {
                eprintln!("usage: clipboardctl remove <id>");
                1
            }
        },
        "clear" => cmd_clear(),
        other => {
            eprintln!("clipboardctl: unknown command '{}'", other);
            1
        }
    };

    std::process::exit(code);
}
