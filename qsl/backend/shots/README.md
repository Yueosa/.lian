# shots — 多屏异步截图与按需拼图引擎 (`shotctl`)

> N 屏通用（单屏即 N=1 特例）：热路径秒截焦点屏进剪贴板，后台异步补齐其余 N-1 屏与拓扑 `meta.json`，SQLite 分页索引纳管海量历史截图，按需毫秒级拼图。

## 存储规范

| 路径 | 用途 |
|---|---|
| `~/Pictures/Screenshots/YYYY-MM/` | 焦点屏成品图、区域截图、按需拼图成品（兼容根目录历史旧图） |
| `~/.local/share/qsl/shots/bundles/<id>/` | 其余 N-1 块屏分片 PNG 与拓扑 `meta.json` |
| `~/.local/share/qsl/shots/index.db` | SQLite 增量索引（仅读 24B PNG 头，4000+ 旧图毫秒级入库） |
| `~/.cache/qsl/thumbs/` | 缩略图懒缓存（与剪贴板共用目录，随时可清） |

## 命令

```bash
shotctl capture full
shotctl capture region [geometry]
shotctl list [--offset 0] [--limit 30] [--kind all|bundle|full|region|stitch] [--month YYYY-MM] [--query Q]
shotctl stitch <id> [--outputs DP-1,HDMI-A-1] [--bg transparent|dark|cream] [--pad 0] [--copy]
shotctl copy <path>
shotctl delete <id> [--keep-files]
```

## 构建

```bash
cd shots-rs && cargo build --release --offline && install -m 755 target/release/shotctl ../build/shotctl
```
