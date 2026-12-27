#!/usr/bin/env python3
# lianwall_space.py — 单屏状态 + 对应模式 space + library 几何元数据 + 缩略图路径
#
# 用法：
#   lianwall_space.py [--output <OUTPUT>]
#
# 一次调用返回指定屏幕的完整壁纸视图：
#   - 屏幕逻辑尺寸与朝向（来自 lianwall outputs --json，已计入 transform）
#   - 该屏独立的当前壁纸与模式（来自 lianwall output-status --json <OUTPUT>）
#   - 对应模式（Video/Image）下的全部壁纸，附加 library 的 width/height/orientation
#     与 fits_screen（同方向匹配）及本屏专属 is_current
#   - 缩略图路径：优先新版 lianwall 缓存，兼容旧版 Lian/LianWall MD5 缓存；
#     图片无缓存回退原路径（thumb_orig=true，UI 限制 sourceSize）；视频无缓存留空

import argparse
import fcntl
import hashlib
import json
import os
import subprocess
import sys

VIDEO_EXT = {
    ".mp4", ".mkv", ".webm", ".avi", ".mov", ".flv",
    ".wmv", ".m4v", ".3gp", ".ogv", ".ts", ".m2ts",
}


def is_video(path: str) -> bool:
    return os.path.splitext(path)[1].lower() in VIDEO_EXT


def run_json(cmd: list[str]):
    raw = subprocess.check_output(cmd, text=True)
    return json.loads(raw)


def norm_path(path: str) -> str:
    if not path:
        return ""
    try:
        return os.path.realpath(path)
    except OSError:
        return path


def screen_orientation_of(width: int, height: int) -> str:
    if width <= 0 or height <= 0:
        return ""
    if width > height:
        return "landscape"
    if height > width:
        return "portrait"
    return "square"


def find_thumb(thumb_dir: str, dir_entries: list[str], path: str) -> str:
    if not path or not dir_entries:
        return ""
    entry_set = set(dir_entries)
    # 与 lianwall-gui ThumbnailResponse::cacheFilename 保持一致。
    try:
        stat = os.stat(path)
        identity = (os.path.realpath(path).encode("utf-8") + b"\0"
                    + f"{stat.st_size}:{stat.st_mtime_ns // 1_000_000}:"
                      f"{stat.st_ctime_ns // 1_000_000}".encode("ascii"))
        prefix = "v2_" + hashlib.sha256(identity).hexdigest() + "_"
        for size in ("720x720", "640x360", "320x320", "1920x1080"):
            name = prefix + size + ".jpg"
            if name in entry_set:
                return os.path.join(thumb_dir, name)
        for name in dir_entries:
            if name.startswith(prefix) and name.endswith(".jpg"):
                return os.path.join(thumb_dir, name)
    except OSError:
        pass

    digest = hashlib.md5(path.encode("utf-8")).hexdigest()
    # 精确常见尺寸，再扫同 hash 前缀
    for suf in ("_720x720.jpg", "_320x320.jpg", "_720p.jpg", "_180p.jpg"):
        name = digest + suf
        if name in entry_set:
            return os.path.join(thumb_dir, name)
    for name in dir_entries:
        if name.startswith(digest) and name.lower().endswith((".jpg", ".jpeg", ".png", ".webp")):
            return os.path.join(thumb_dir, name)
    return ""


def fetch_library_geometry() -> dict[str, dict]:
    geom_by_path: dict[str, dict] = {}
    offset = 0
    total = 1
    while offset < total:
        try:
            d = run_json([
                "lianwall", "library", "--json",
                "--offset", str(offset), "--limit", "128",
            ])
        except Exception:
            break
        if not isinstance(d, dict):
            break
        total = int(d.get("total") or 0)
        entries = d.get("entries") or []
        if not entries:
            break
        for e in entries:
            if not isinstance(e, dict):
                continue
            p = str(e.get("path") or "")
            g = e.get("media_geometry")
            if p and isinstance(g, dict):
                geom_by_path[p] = g
        nxt = d.get("next_offset")
        if nxt is None or int(nxt) <= offset:
            break
        offset = int(nxt)
    return geom_by_path


def fetch_screen_info(output_name: str) -> dict:
    info = {
        "name": output_name,
        "width": 0,
        "height": 0,
        "orientation": "",
    }
    try:
        data = run_json(["lianwall", "outputs", "--json"])
        outs = data.get("outputs") if isinstance(data, dict) else []
        if not isinstance(outs, list) or not outs:
            return info
        chosen = None
        if output_name:
            for o in outs:
                if isinstance(o, dict) and str(o.get("name") or "") == output_name:
                    chosen = o
                    break
        if chosen is None:
            chosen = outs[0] if isinstance(outs[0], dict) else None
        if chosen:
            w = int(chosen.get("logical_width") or chosen.get("width") or 0)
            h = int(chosen.get("logical_height") or chosen.get("height") or 0)
            info["name"] = str(chosen.get("name") or output_name)
            info["width"] = w
            info["height"] = h
            info["orientation"] = screen_orientation_of(w, h)
    except Exception:
        pass
    return info


def ensure_lock_video_preview(cache_root: str, path: str) -> str:
    if not path or not os.path.isfile(path):
        return ""
    out_dir = os.path.join(cache_root, "qsl", "lock-previews")
    try:
        stat = os.stat(path)
        sig = f"{os.path.realpath(path)}:{stat.st_size}:{stat.st_mtime_ns}".encode("utf-8")
        out_path = os.path.join(out_dir, hashlib.sha256(sig).hexdigest()[:24] + "_hd.jpg")
        if os.path.isfile(out_path):
            return out_path
        os.makedirs(out_dir, exist_ok=True)
        tmp = out_path + ".tmp.jpg"
        rc = subprocess.run(
            [
                "ffmpeg", "-y", "-loglevel", "error",
                "-ss", "0.5", "-i", path,
                "-vframes", "1",
                "-q:v", "2", tmp,
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=6,
        )
        if rc.returncode == 0 and os.path.isfile(tmp):
            os.replace(tmp, out_path)
            return out_path
        if os.path.exists(tmp):
            os.remove(tmp)
    except Exception:
        pass
    return ""


def build_lock_previews(cache: str, thumb_index: list[tuple[str, list[str]]]) -> dict:
    previews: dict[str, str] = {}
    videos: dict[str, str] = {}
    slides: dict[str, list[str]] = {}
    image_outputs: list[tuple[str, str, str]] = []  # (name, cur, orientation)

    try:
        outs_data = run_json(["lianwall", "outputs", "--json"])
        outs = outs_data.get("outputs") if isinstance(outs_data, dict) else []
    except Exception:
        outs = []

    for o in outs:
        if not isinstance(o, dict):
            continue
        name = str(o.get("name") or "").strip()
        if not name:
            continue
        w = int(o.get("logical_width") or o.get("width") or 0)
        h = int(o.get("logical_height") or o.get("height") or 0)
        ori = screen_orientation_of(w, h)

        cur = ""
        try:
            st = run_json(["lianwall", "output-status", "--json", name])
            if isinstance(st, dict):
                cur = str(st.get("current") or "")
        except Exception:
            cur = ""
        if not cur:
            continue
        chosen = ""
        if is_video(cur):
            # 视频壁纸：高清单帧垫底（0ms 零黑屏）+ 原视频路径供交互屏 QtMultimedia 播放
            chosen = ensure_lock_video_preview(cache, cur)
            if not chosen:
                for thumb_dir, entries in thumb_index:
                    chosen = find_thumb(thumb_dir, entries, cur)
                    if chosen:
                        break
            if os.path.isfile(cur):
                videos[name] = cur
        elif os.path.isfile(cur):
            # 静态壁纸直接返回原图，并登记参与同方向轮播池收集
            chosen = cur
            image_outputs.append((name, cur, ori))
        if chosen:
            previews[name] = chosen

    # 若存在静态壁纸屏，按需收集一次图片空间 + 几何朝向，为每块屏匹配同方向高清轮播池（上限 12 张）
    if image_outputs:
        try:
            sp_data = run_json(["lianwall", "space", "--json", "--image"])
            sp_items = sp_data.get("items") if isinstance(sp_data, dict) else sp_data
            if not isinstance(sp_items, list):
                sp_items = []
        except Exception:
            sp_items = []

        if sp_items:
            geom_by_path = fetch_library_geometry()
            candidates: list[tuple[str, str, str]] = []  # (path, norm, ori)
            seen_norm: set[str] = set()
            for it in sp_items:
                if not isinstance(it, dict):
                    continue
                p = str(it.get("path") or "")
                if not p or is_video(p) or not os.path.isfile(p):
                    continue
                np = norm_path(p)
                if np in seen_norm:
                    continue
                seen_norm.add(np)
                g = geom_by_path.get(p) or {}
                iw = int(g.get("width") or 0)
                ih = int(g.get("height") or 0)
                iori = str(g.get("orientation") or screen_orientation_of(iw, ih) or "")
                candidates.append((p, np, iori))

            for out_name, cur_path, out_ori in image_outputs:
                cur_norm = norm_path(cur_path)
                pool = [cur_path]
                for p, np, iori in candidates:
                    if np == cur_norm:
                        continue
                    if out_ori and iori and iori != out_ori:
                        continue
                    pool.append(p)
                    if len(pool) >= 12:
                        break
                slides[out_name] = pool

    return {"previews": previews, "videos": videos, "slides": slides}


def write_lock_cache(cache: str, thumb_index: list[tuple[str, list[str]]]) -> bool:
    out_dir = os.path.join(cache, "qsl")
    os.makedirs(out_dir, exist_ok=True)
    lock_path = os.path.join(out_dir, "lock_media.lock")
    out_path = os.path.join(out_dir, "lock_media.json")
    with open(lock_path, "w", encoding="utf-8") as lock_f:
        fcntl.flock(lock_f.fileno(), fcntl.LOCK_EX)
        payload = build_lock_previews(cache, thumb_index)
        # daemon 尚未就绪时不以空快照覆盖既有缓存，避免冷启动竞态写空
        if not payload["previews"] and not payload["videos"] and not payload["slides"]:
            return False
        raw = json.dumps(payload, ensure_ascii=False)
        try:
            if os.path.isfile(out_path):
                with open(out_path, "r", encoding="utf-8") as old_f:
                    if old_f.read().strip() == raw:
                        return True
        except OSError:
            pass
        tmp = f"{out_path}.{os.getpid()}.tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(raw + "\n")
        os.replace(tmp, out_path)
        return True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", default="", help="Target Wayland output name")
    parser.add_argument(
        "--lock-previews",
        action="store_true",
        help="Return per-output static preview image paths for multi-monitor lockscreen",
    )
    parser.add_argument(
        "--write-lock-cache",
        action="store_true",
        help="Atomically write per-output lock media snapshot to ~/.cache/qsl/lock_media.json",
    )
    args = parser.parse_args()
    output_name = (args.output or "").strip()

    home = os.environ.get("HOME", "")
    cache = os.environ.get("XDG_CACHE_HOME") or os.path.join(home, ".cache")
    thumb_dirs = [os.path.join(cache, "lianwall", "thumbnails"),
                  os.path.join(cache, "Lian", "LianWall", "thumbnails")]
    thumb_index: list[tuple[str, list[str]]] = []
    for d in thumb_dirs:
        if os.path.isdir(d):
            try:
                thumb_index.append((d, sorted(os.listdir(d))))
            except OSError:
                pass

    if args.write_lock_cache:
        return 0 if write_lock_cache(cache, thumb_index) else 1

    if args.lock_previews:
        print(json.dumps(build_lock_previews(cache, thumb_index), ensure_ascii=False), flush=True)
        return 0

    # 全局状态（engine / locked_count / 默认 mode 与 current）
    try:
        global_status = run_json(["lianwall", "status", "--json"])
        if not isinstance(global_status, dict):
            global_status = {}
    except Exception as e:
        print(json.dumps({"error": str(e), "items": []}), flush=True)
        return 1

    screen = fetch_screen_info(output_name)
    effective_output = output_name or screen["name"]

    # 单屏实时状态（该屏自己的 current 与 media 模式）
    out_status = {}
    if effective_output:
        try:
            st = run_json(["lianwall", "output-status", "--json", effective_output])
            if isinstance(st, dict):
                out_status = st
        except Exception:
            out_status = {}

    mode = str(out_status.get("media") or global_status.get("mode") or "Image")
    current_path = str(out_status.get("current") or global_status.get("current") or "")
    current_norm = norm_path(current_path)
    current_filename = (
        os.path.basename(current_path)
        if current_path
        else str(global_status.get("current_filename") or "")
    )
    engine = str(global_status.get("engine") or "")
    decoder = str(out_status.get("decoder") or "")
    locked_count = int(global_status.get("locked_count") or 0)

    # 按该屏自己的模式拉对应 space（主副屏可以各自停在 Video / Image）
    space_cmd = ["lianwall", "space", "--json"]
    if mode.lower() == "video":
        space_cmd.append("--video")
    elif mode.lower() == "image":
        space_cmd.append("--image")

    try:
        data = run_json(space_cmd)
    except Exception as e:
        print(json.dumps({"error": str(e), "items": []}), flush=True)
        return 1

    items = data.get("items") if isinstance(data, dict) else data
    if not isinstance(items, list):
        items = []

    geom_by_path = fetch_library_geometry()
    screen_ori = screen["orientation"]

    out_items = []
    matched_count = 0
    for it in items:
        if not isinstance(it, dict):
            continue
        path = str(it.get("path") or "")
        thumb = ""
        for thumb_dir, entries in thumb_index:
            thumb = find_thumb(thumb_dir, entries, path)
            if thumb:
                break
        thumb_orig = False
        if not thumb and path and not is_video(path) and os.path.isfile(path):
            # 仅静态图允许回退原图（由 UI sourceSize 限制解码）
            thumb = path
            thumb_orig = True

        g = geom_by_path.get(path) or {}
        w = int(g.get("width") or 0)
        h = int(g.get("height") or 0)
        ori = str(g.get("orientation") or screen_orientation_of(w, h) or "")
        # 同方向匹配：未知方向或未识别屏幕方向时放行，避免漏掉新文件
        fits = (not screen_ori) or (not ori) or (ori == screen_ori)
        if fits:
            matched_count += 1

        # 本屏专属 is_current：以 output-status 的 current 为准，不和主屏串台
        if current_path:
            is_cur = (path == current_path) or (bool(current_norm) and norm_path(path) == current_norm)
        else:
            is_cur = bool(it.get("is_current"))

        row = dict(it)
        row["thumb"] = thumb
        row["thumb_orig"] = thumb_orig
        row["is_video"] = is_video(path)
        row["is_current"] = is_cur
        row["width"] = w
        row["height"] = h
        row["orientation"] = ori
        row["fits_screen"] = fits
        out_items.append(row)

    out_items.sort(key=lambda r: (0 if r.get("is_current") else 1, int(r.get("index") or 0)))

    payload = {
        "output": effective_output,
        "mode": data.get("mode", mode) if isinstance(data, dict) else mode,
        "current": current_path,
        "current_filename": current_filename,
        "engine": engine,
        "decoder": decoder,
        "locked_count": locked_count,
        "available_count": int(global_status.get("available_count") or len(out_items)),
        "total_wallpapers": int(global_status.get("total_wallpapers") or len(out_items)),
        "screen": screen,
        "items": out_items,
        "count": len(out_items),
        "matched_count": matched_count,
    }
    print(json.dumps(payload, ensure_ascii=False), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
