pragma Singleton

// ============================================================
// 截图管理服务 — Shots（对接 Rust shotctl）
// ============================================================
// 支持 4000+ 历史截图分页按需加载（每页 30 条，缩略图懒生成，关窗即释放内存）
// 以及多屏截图包单屏复制、按拓扑按需拼图与删除。
// ============================================================

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string ctlPath:
        Quickshell.shellDir + "/backend/shots/build/shotctl"

    property var items: []
    property var months: []
    property int total: 0
    property int bundleCount: 0
    property bool hasMore: false
    property bool loading: false
    property bool stitching: false
    property string error: ""
    property string statusHint: ""

    property string kindFilter: "all"     // all | bundle | full | region | stitch
    property string monthFilter: "all"    // all | YYYY-MM
    property string query: ""

    readonly property int pageSize: 30
    property int _nextOffset: 0
    property bool _appendMode: false
    property int _reqSeq: 0

    signal stitched(string path, int width, int height)

    function _buildListArgs(offset, noSync) {
        const args = [
            root.ctlPath, "list",
            "--offset", String(offset),
            "--limit", String(root.pageSize),
            "--kind", root.kindFilter
        ]
        if (root.monthFilter.length > 0 && root.monthFilter !== "all") {
            args.push("--month")
            args.push(root.monthFilter)
        }
        if (root.query.trim().length > 0) {
            args.push("--query")
            args.push(root.query.trim())
        }
        if (noSync)
            args.push("--no-sync")
        return args
    }

    function refresh() {
        _reqSeq += 1
        _appendMode = false
        _nextOffset = 0
        loading = true
        error = ""
        listProc.running = false
        listProc.command = _buildListArgs(0, false)
        listProc.running = true
    }

    function loadMore() {
        if (loading || !hasMore)
            return
        _reqSeq += 1
        _appendMode = true
        loading = true
        listProc.running = false
        listProc.command = _buildListArgs(_nextOffset, true)
        listProc.running = true
    }

    function setKind(k) {
        const next = String(k || "all")
        if (kindFilter === next)
            return
        kindFilter = next
        refresh()
    }

    function setMonth(m) {
        const next = String(m || "all")
        if (monthFilter === next)
            return
        monthFilter = next
        refresh()
    }

    function setQuery(q) {
        const next = String(q || "")
        if (query === next)
            return
        query = next
        queryDebounce.restart()
    }

    function copyFile(path) {
        const p = String(path || "")
        if (!p.length)
            return
        statusHint = "已复制到剪贴板"
        hintClearTimer.restart()
        Quickshell.execDetached([root.ctlPath, "copy", p])
    }

    function stitch(id, outputsList, bgMode, padPx, copyAfter) {
        const sid = String(id || "")
        if (!sid.length || stitching)
            return
        stitching = true
        error = ""
        const args = [root.ctlPath, "stitch", sid]
        if (Array.isArray(outputsList) && outputsList.length > 0) {
            args.push("--outputs")
            args.push(outputsList.join(","))
        }
        if (bgMode && String(bgMode).length > 0) {
            args.push("--bg")
            args.push(String(bgMode))
        }
        if (padPx !== undefined && Number(padPx) > 0) {
            args.push("--pad")
            args.push(String(Math.round(Number(padPx))))
        }
        if (copyAfter !== false)
            args.push("--copy")
        stitchProc.running = false
        stitchProc.command = args
        stitchProc.running = true
    }

    function remove(id) {
        const sid = String(id || "")
        if (!sid.length)
            return
        items = items.filter(it => it && it.id !== sid)
        total = Math.max(0, total - 1)
        deleteProc.running = false
        deleteProc.command = [root.ctlPath, "delete", sid]
        deleteProc.running = true
    }

    function openDir(path) {
        const p = String(path || "")
        if (p.length > 0)
            Quickshell.execDetached([root.ctlPath, "open-dir", p])
        else
            Quickshell.execDetached([root.ctlPath, "open-dir"])
    }

    function captureFull() {
        Quickshell.execDetached([root.ctlPath, "capture", "full"])
    }

    function captureRegion() {
        Quickshell.execDetached([root.ctlPath, "capture", "region"])
    }

    function release() {
        queryDebounce.stop()
        items = []
        loading = false
        error = ""
        statusHint = ""
        _nextOffset = 0
        _appendMode = false
    }

    function _applyList(raw) {
        try {
            const d = JSON.parse(String(raw || "").trim() || "{}")
            total = Number(d.total) || 0
            bundleCount = Number(d.bundle_count) || 0
            months = Array.isArray(d.months) ? d.months : []
            hasMore = !!d.has_more
            const batch = Array.isArray(d.items) ? d.items : []
            if (_appendMode) {
                const seen = {}
                const merged = items.slice()
                for (let i = 0; i < merged.length; i++)
                    seen[merged[i].id] = true
                for (let i = 0; i < batch.length; i++) {
                    if (batch[i] && !seen[batch[i].id])
                        merged.push(batch[i])
                }
                items = merged
            } else {
                items = batch
            }
            _nextOffset = items.length
        } catch (e) {
            error = "截图索引解析失败"
        }
    }

    Timer {
        id: queryDebounce
        interval: 160
        repeat: false
        onTriggered: root.refresh()
    }

    Timer {
        id: hintClearTimer
        interval: 2200
        repeat: false
        onTriggered: root.statusHint = ""
    }

    Process {
        id: listProc
        command: [root.ctlPath, "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                root._applyList(this.text)
                root.loading = false
            }
        }
        onExited: function(code) {
            if (code !== 0) {
                root.error = "shotctl list 失败"
                root.loading = false
            }
        }
    }

    Process {
        id: stitchProc
        command: ["true"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.stitching = false
                try {
                    const d = JSON.parse(String(this.text || "").trim() || "{}")
                    if (d.ok) {
                        root.statusHint = "拼图完成 " + d.width + "×" + d.height + "（已复制）"
                        hintClearTimer.restart()
                        root.stitched(String(d.path || ""), Number(d.width) || 0, Number(d.height) || 0)
                        root.refresh()
                    } else {
                        root.error = String(d.error || "拼图失败")
                    }
                } catch (e) {
                    root.error = "拼图结果解析失败"
                }
            }
        }
        onExited: function(code) {
            if (code !== 0)
                root.stitching = false
        }
    }

    Process {
        id: deleteProc
        command: ["true"]
        stdout: StdioCollector { onStreamFinished: {} }
        onExited: root.refresh()
    }
}
