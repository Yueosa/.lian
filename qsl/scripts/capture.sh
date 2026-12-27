#!/usr/bin/env bash
# qsl 截图入口 — 转发给 Rust shotctl（支持 N 屏热路径异步截图、拓扑记录与 SQLite 索引）
# 用法：
#   capture.sh shot region [geometry]
#   capture.sh shot full

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHOTCTL="${SCRIPT_DIR}/../backend/shots/build/shotctl"

ACTION="${1:-}"
SCOPE="${2:-}"
GEOMETRY="${3:-}"

if [[ "$ACTION" != "shot" ]]; then
    cat >&2 <<'EOF'
usage:
  capture.sh shot region [geometry]
  capture.sh shot full
EOF
    exit 1
fi

if [[ -x "$SHOTCTL" ]]; then
    case "${SCOPE:-region}" in
        full)   exec "$SHOTCTL" capture full ;;
        region) exec "$SHOTCTL" capture region "$GEOMETRY" ;;
        *)
            echo "usage: $0 shot <region|full> [geometry]" >&2
            exit 1
            ;;
    esac
fi

# 二进制缺失时的极简兜底
SHOT_DIR="$HOME/Pictures/Screenshots"
mkdir -p "$SHOT_DIR"
export TMPDIR="${XDG_CACHE_HOME:-$HOME/.cache}/qsl/tmp"
mkdir -p "$TMPDIR"

if [[ "${SCOPE:-region}" == "full" ]]; then
    out="$SHOT_DIR/Screenshot_$(date +%Y%m%d_%H%M%S).png"
    grim "$out"
    wl-copy --type image/png < "$out" 2>/dev/null || true
    notify-send -a "qsl-capture" -i camera-photo "全屏截图已保存" "$out" 2>/dev/null || true
else
    coords="${GEOMETRY:-}"
    if [[ -z "$coords" ]]; then
        coords="$(slurp || true)"
        [[ -z "$coords" ]] && exit 0
        sleep 0.03
    fi
    out="$SHOT_DIR/Area_$(date +%Y%m%d_%H%M%S).png"
    grim -g "$coords" "$out"
    wl-copy --type image/png < "$out" 2>/dev/null || true
    notify-send -a "qsl-capture" -i camera-photo "区域截图已保存" "$out" 2>/dev/null || true
fi
