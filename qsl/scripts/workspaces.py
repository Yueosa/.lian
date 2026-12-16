#!/usr/bin/env python3
"""Hyprland 工作区切换 / 跳到当前焦点屏的最小或最大空 workspace（N 屏抽象）。

用法：workspaces.py [up|down|empty|empty-max]
- up/down：   仅在当前焦点屏的「有窗口工作区 + 当前工作区」中循环切换，绝不跨屏乱跳
- empty：     跳到当前焦点屏工作区池中数值最小的空工作区
- empty-max： 跳到当前焦点屏工作区池中数值最大的空工作区

单屏（N=1）下自动退化为全局 1..10 工作区池；
多屏（N>1）下优先按 hyprctl workspacerules 识别本屏工作区段，未声明规则时排除
其他已连接屏幕的绑定段。

外部依赖：hyprctl。无任何配置文件 / 环境变量。
"""

from __future__ import annotations

import json
import subprocess
import sys


def _run(args: list[str]) -> str:
    try:
        return subprocess.run(
            args, check=False, capture_output=True, text=True
        ).stdout
    except FileNotFoundError:
        return ""


def _load_json(args: list[str], default):
    raw = _run(args).strip()
    if not raw:
        return default
    try:
        return json.loads(raw)
    except Exception:
        return default


def _switch_workspace(workspace_id: int) -> None:
    # 本机 Hyprland 0.55 为 Lua 主配，必须走 hyprctl eval + hl.dispatch(hl.dsp.focus(...))
    # （与 qsl/data/service/HyprService.qml focusWorkspace 保持同一出口）
    subprocess.run(
        [
            "hyprctl",
            "eval",
            f"hl.dispatch(hl.dsp.focus({{ workspace = {workspace_id} }}))",
        ],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def _parse_rule_ws_id(rule: dict) -> int:
    raw = str(rule.get("workspaceString") or rule.get("workspace") or "").strip()
    if not raw:
        return 0
    # 兼容 "1" 或 "1, monitor:DP-1"
    head = raw.split(",", 1)[0].strip()
    if head.isdigit():
        return int(head)
    return 0


def _monitor_pool(
    mon_name: str,
    connected_monitors: set[str],
    rules: list[dict],
) -> list[int]:
    if not mon_name or len(connected_monitors) <= 1:
        return list(range(1, 11))

    mine: set[int] = set()
    others: set[int] = set()
    for r in rules:
        if not isinstance(r, dict):
            continue
        wid = _parse_rule_ws_id(r)
        if wid <= 0:
            continue
        rmon = str(r.get("monitor") or "").strip()
        if not rmon:
            continue
        if rmon == mon_name:
            mine.add(wid)
        elif rmon in connected_monitors:
            others.add(wid)

    if mine:
        return sorted(mine)
    fallback = [i for i in range(1, 11) if i not in others]
    return fallback if fallback else list(range(1, 11))


def main() -> int:
    direction = sys.argv[1] if len(sys.argv) > 1 else "up"

    active = _load_json(["hyprctl", "activeworkspace", "-j"], {})
    workspaces = _load_json(["hyprctl", "workspaces", "-j"], [])
    monitors = _load_json(["hyprctl", "monitors", "-j"], [])
    rules = _load_json(["hyprctl", "workspacerules", "-j"], [])

    if not isinstance(active, dict):
        active = {}
    if not isinstance(workspaces, list):
        workspaces = []
    if not isinstance(monitors, list):
        monitors = []
    if not isinstance(rules, list):
        rules = []

    active_id = int(active.get("id") or 0)
    mon_name = str(active.get("monitor") or "").strip()
    connected: set[str] = set()
    for m in monitors:
        if not isinstance(m, dict):
            continue
        name = str(m.get("name") or "").strip()
        if name:
            connected.add(name)
        if not mon_name and m.get("focused") and name:
            mon_name = name

    multi_monitor = len(connected) > 1

    if direction in ("empty", "empty-max"):
        pool = _monitor_pool(mon_name, connected, rules)
        has_windows: set[int] = set()
        for w in workspaces:
            if not isinstance(w, dict):
                continue
            try:
                wid = int(w.get("id") or 0)
                win_cnt = int(w.get("windows") or 0)
            except Exception:
                continue
            if wid > 0 and win_cnt > 0:
                has_windows.add(wid)

        candidates = pool if direction == "empty" else list(reversed(pool))
        # 优先跳到「既无窗口又不是当前工作区」的新空位；若本屏除当前空工作区外全有窗则不动
        for candidate in candidates:
            if candidate not in has_windows and candidate != active_id:
                _switch_workspace(candidate)
                return 0
        for candidate in candidates:
            if candidate not in has_windows:
                _switch_workspace(candidate)
                return 0
        return 0

    ids: list[int] = []
    for w in workspaces:
        if not isinstance(w, dict):
            continue
        try:
            wid = int(w.get("id") or 0)
            windows = int(w.get("windows") or 0)
        except Exception:
            continue
        if wid <= 0:
            continue
        wmon = str(w.get("monitor") or "").strip()
        if multi_monitor and mon_name and wmon and wmon != mon_name:
            continue
        if windows > 0 or wid == active_id:
            ids.append(wid)

    ids = sorted(set(ids))
    if not ids:
        return 0
    if active_id > 0 and active_id not in ids:
        ids.append(active_id)
        ids = sorted(set(ids))
    if len(ids) <= 1:
        return 0

    idx = ids.index(active_id) if active_id in ids else 0
    step = 1 if direction == "up" else -1
    next_id = ids[(idx + step) % len(ids)]
    if next_id != active_id:
        _switch_workspace(next_id)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
