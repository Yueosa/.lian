# clipboard — 原生 Wayland 多模态剪贴板 (`clipd` + `clipboardctl`)

> 单进程 `clipd` 直连 `zwlr_data_control_v1`，一并取代 `cliphist` + `wl-paste --watch` ×2 + `wl-clip-persist`。

## 特性

- **多模态原生支持**：
  - `video_file`：文件管理器复制视频时保留 `text/uri-list` + `x-special/gnome-copied-files`，仅存路径引用、`ffmpeg`/`ffprobe` 生成封面与时长/分辨率，绝不拷贝大视频原文件。
  - `image_file` / `files`：完整保留多文件/目录引用，粘贴进 QQ/Telegram/Thunar/浏览器还原文件附件，粘贴进终端还原路径。
  - `image`：SHA-256 内容寻址去重（500 MiB LRU 上限）；来自 `shotctl` 的截图走 `offer-image-file` 零副本引用 + 共享缩略图，零重复存储。
  - `text`：最多保留 2000 条，自动跳过密码管理器敏感 MIME（`x-kde-passwordManagerHint`）。
- **内置保活**：源应用关闭触发 `Selection(None)` 时由 `clipd` 接管 selection，剪贴板永不随应用退出丢失。

## 路径

| 路径 | 用途 |
|---|---|
| `~/.local/share/qsl/clipboard/history.db` | SQLite WAL 历史表 |
| `~/.local/share/qsl/clipboard/blobs/` | 原始位图内容寻址库（≤ 500 MiB） |
| `~/.cache/qsl/thumbs/` | 缩略图缓存（与 `shotctl` 共用） |
| `~/.cache/qsl/clipboard-list.json` | UI 秒开缓存 |
| `$XDG_RUNTIME_DIR/qsl/clipd.sock` | `clipd` ↔ `clipboardctl` IPC |

## 构建

```bash
cd clipboard-rs && cargo build --release --offline \
  && install -D -m 755 target/release/clipd ../build/clipd \
  && install -D -m 755 target/release/clipboardctl ../build/clipboardctl
```
