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
import "../service/rowsync.js" as RowSync

Singleton {
    id: root

    readonly property string ctlPath:
        Quickshell.shellDir + "/backend/shots/build/shotctl"

    // 增量 ListModel（角色 shot）：翻页追加 / 删除 / 刷新全部原地更新，
    // 绝不替换整个 GridView.model 导致滚动条强制弹回顶部
    readonly property var rows: _itemsModel
    readonly property int count: _itemsModel.count
    readonly property int revision: _rev
    property int _rev: 0
    // 仅筛选条件变更或显式重开时自增，通知视图复位到顶部；loadMore / remove / stitch 绝不动它
    property int resetScrollTick: 0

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

    // 36 同时被 2/3/4 列整除，翻页底部不会出现半行缺口，未缓存旧图首刷也轻快
    readonly property int pageSize: 36
    property int _nextOffset: 0
    property bool _appendMode: false
    property var _seenIds: ({})
    // 原始完整 JS 对象旁路索引：Qt ListModel 会把嵌套数组 outputs 自动包装成 QQmlListModel
    // （导致 Array.isArray(outputs) 为 false、右侧多屏拼图台失效）；GridView 只放纯标量格数据，
    // itemAt() 返回未改写的原始 JS 对象
    property var _rawById: ({})
    property int _reqSeq: 0

    ListModel {
        id: _itemsModel
        dynamicRoles: true
    }

    signal stitched(string path, int width, int height)

    function _toGridRow(item) {
        return {
            id: String(item.id || ""),
            kind: String(item.kind || ""),
            thumb: String(item.thumb || ""),
            created_at: Number(item.created_at) || 0,
            width: Number(item.width) || 0,
            height: Number(item.height) || 0,
            output_count: Number(item.output_count) || 0
        }
    }

    function itemAt(i) {
        if (i < 0 || i >= _itemsModel.count)
            return null
        const row = _itemsModel.get(i).shot
        if (!row || !row.id)
            return null
        return _rawById[row.id] || row
    }

    function _shotKey(s) {
        return s ? String(s.id || "") : ""
    }

    function _shotSame(a, b) {
        return !!(a && b
            && a.id === b.id
            && a.thumb === b.thumb
            && a.output_count === b.output_count
            && a.width === b.width
            && a.height === b.height)
    }

    function _buildListArgs(offset, limit, noSync) {
        const args = [
            root.ctlPath, "list",
            "--offset", String(offset),
            "--limit", String(limit),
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

    // preservePages=true 时保留已加载页数（如拼图完成补新图），不把用户拉回前 36 条
    function refresh(preservePages) {
        _reqSeq += 1
        _appendMode = false
        const keepLimit = preservePages
            ? Math.max(root.pageSize, _itemsModel.count + 1)
            : root.pageSize
        if (!preservePages)
            _nextOffset = 0
        loading = true
        error = ""
        listProc.running = false
        listProc.command = _buildListArgs(0, keepLimit, false)
        listProc.running = true
    }

    function loadMore() {
        if (loading || !hasMore)
            return
        _reqSeq += 1
        _appendMode = true
        loading = true
        listProc.running = false
        listProc.command = _buildListArgs(_nextOffset, root.pageSize, true)
        listProc.running = true
    }

    function setKind(k) {
        const next = String(k || "all")
        if (kindFilter === next)
            return
        kindFilter = next
        resetScrollTick += 1
        refresh(false)
    }

    function setMonth(m) {
        const next = String(m || "all")
        if (monthFilter === next)
            return
        monthFilter = next
        resetScrollTick += 1
        refresh(false)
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
        for (let i = 0; i < _itemsModel.count; i++) {
            const it = _itemsModel.get(i).shot
            if (it && it.id === sid) {
                if (Number(it.output_count) > 1)
                    bundleCount = Math.max(0, bundleCount - 1)
                _itemsModel.remove(i, 1)
                break
            }
        }
        delete _seenIds[sid]
        delete _rawById[sid]
        total = Math.max(0, total - 1)
        _nextOffset = _itemsModel.count
        _rev += 1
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
        _itemsModel.clear()
        _seenIds = ({})
        _rawById = ({})
        loading = false
        error = ""
        statusHint = ""
        _nextOffset = 0
        _appendMode = false
        _rev += 1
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
                // 增量 append：已存在的格纹丝不动，GridView.contentY 绝不抖动或回顶
                for (let i = 0; i < batch.length; i++) {
                    const item = batch[i]
                    if (item && item.id && !_seenIds[item.id]) {
                        _seenIds[item.id] = true
                        _rawById[item.id] = item
                        _itemsModel.append({ shot: _toGridRow(item) })
                    }
                }
            } else {
                const nextSeen = {}
                const nextRaw = {}
                const gridRows = []
                for (let i = 0; i < batch.length; i++) {
                    const item = batch[i]
                    if (item && item.id) {
                        nextSeen[item.id] = true
                        nextRaw[item.id] = item
                        gridRows.push(_toGridRow(item))
                    }
                }
                _seenIds = nextSeen
                _rawById = nextRaw
                const added = RowSync.delta(_itemsModel, gridRows, "shot", _shotKey).added
                if (added > 12 || _itemsModel.count === 0)
                    RowSync.overwrite(_itemsModel, gridRows, "shot", _shotSame)
                else
                    RowSync.sync(_itemsModel, gridRows, "shot", _shotKey, _shotSame)
            }
            _nextOffset = _itemsModel.count
            _rev += 1
        } catch (e) {
            error = "截图索引解析失败"
        }
    }

    Timer {
        id: queryDebounce
        interval: 160
        repeat: false
        onTriggered: {
            root.resetScrollTick += 1
            root.refresh(false)
        }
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
                        root.refresh(true)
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
        // 删项已在本地增量摘除，成功时不必整表 refresh 冲掉已翻页进度；仅失败时回拉纠偏
        onExited: function(code) {
            if (code !== 0)
                root.refresh(true)
        }
    }
}
