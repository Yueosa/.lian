pragma Singleton

// ============================================================
// Lianwall — 壁纸引擎 CLI 封装（仅 Wallpaper Hub 页）
// detailActive 期间按 activeOutput 拉取单屏状态/space/几何元数据并订阅事件；
// 关闭清空 items，并用令牌隔离多屏快速切换时的异步销毁竞态。
// ============================================================

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property string spaceScript:
        Quickshell.shellDir + "/scripts/lianwall_space.py"

    property bool detailActive: false
    property string activeOutput: ""
    property bool loading: false
    property string error: ""

    property string mode: "Image"
    property string currentPath: ""
    property string currentFilename: ""
    property string engine: ""
    property string decoder: ""
    property int availableCount: 0
    property int totalCount: 0
    property int lockedCount: 0
    property int matchedCount: 0

    property string screenOrientation: ""
    property int screenWidth: 0
    property int screenHeight: 0

    property var items: []
    // 多屏锁屏各屏专属媒体（由 lianwall hooks 落盘 ~/.cache/qsl/lock_media.json，
    // 本服务仅以 FileView 被动读取，按 SUPER+L 时 0 fork / 0 子进程）：
    //   lockPreviews: { "<output>": "/abs/hd-image-or-video-frame" }
    //   lockVideos:   { "<output>": "/abs/video.mp4" }（仅视频壁纸屏存在）
    //   lockSlides:   { "<output>": ["/abs/cur.jpg", ...] }（仅静态壁纸屏同方向轮播池）
    readonly property string lockCachePath:
        Quickshell.env("HOME") + "/.cache/qsl/lock_media.json"
    property var lockPreviews: ({})
    property var lockVideos: ({})
    property var lockSlides: ({})
    property string _lockSig: ""

    function _applyLockCacheText(raw) {
        try {
            const text = String(raw || "").trim()
            if (!text.length || text === root._lockSig)
                return
            const parsed = JSON.parse(text)
            root._lockSig = text
            if (parsed && parsed.previews && typeof parsed.previews === "object")
                root.lockPreviews = parsed.previews
            root.lockVideos = (parsed && parsed.videos && typeof parsed.videos === "object")
                ? parsed.videos : ({})
            root.lockSlides = (parsed && parsed.slides && typeof parsed.slides === "object")
                ? parsed.slides : ({})
        } catch (e) {
            console.warn("Lianwall: parse lock_media.json failed", e)
        }
    }

    // 仅在首次尚未加载到缓存时重载 FileView（若文件仍不存在则由 onLoadFailed 兜底自举一次）；
    // 正常热态下是 0ms 空操作
    function ensureLockCache() {
        if (root._lockSig.length > 0)
            return
        lockCacheView.reload()
    }

    function refreshLockPreviews() {
        ensureLockCache()
    }

    function clearLockPreviews() {
        // 缓存文件由 hooks 持续维护，解锁不再清空内存路径字典
    }

    function lockPreviewFor(outputName) {
        const key = String(outputName || "")
        if (!key.length || !lockPreviews)
            return ""
        const p = String(lockPreviews[key] || "")
        return p.length > 0 ? ("file://" + p) : ""
    }

    function lockVideoFor(outputName) {
        const key = String(outputName || "")
        if (!key.length || !lockVideos)
            return ""
        const p = String(lockVideos[key] || "")
        return p.length > 0 ? ("file://" + p) : ""
    }

    function lockSlidesFor(outputName) {
        const key = String(outputName || "")
        if (!key.length || !lockSlides)
            return []
        const list = lockSlides[key]
        if (!Array.isArray(list))
            return []
        const out = []
        for (let i = 0; i < list.length; i++) {
            const p = String(list[i] || "")
            if (p.length > 0)
                out.push("file://" + p)
        }
        return out
    }

    property int _detailSeq: 0
    property int _activeToken: 0

    readonly property bool isVideoMode: mode === "Video" || mode === "video"
    readonly property string modeLabel: isVideoMode ? "视频" : "图片"
    readonly property string modeIcon: isVideoMode ? "\uf008" : "\uf03e"

    // 带令牌的生命周期管理：跨屏切 Hub 时旧页有 360ms 淡出延后销毁，
    // 必须忽略过期的 release，避免把新屏已挂载的 detailActive 误关掉。
    function acquireDetail(outputName) {
        const out = String(outputName || "")
        const switched = out !== activeOutput
        _detailSeq += 1
        _activeToken = _detailSeq
        activeOutput = out
        detailActive = true
        if (switched) {
            items = []
            screenOrientation = ""
            screenWidth = 0
            screenHeight = 0
            matchedCount = 0
            decoder = ""
        }
        refresh()
        return _activeToken
    }

    function releaseDetail(token) {
        if (token !== undefined && token !== null && Number(token) !== _activeToken)
            return
        _activeToken = 0
        detailActive = false
        items = []
        loading = false
        error = ""
        // 不要在此命令式写 `subProc.running = false`：会打断 `running: root.detailActive` 绑定，
        // 导致后续重开壁纸页时 subscribe 再也起不来。
    }

    function setDetailActive(active, outputName) {
        if (active)
            return acquireDetail(outputName)
        releaseDetail(null)
        return 0
    }

    function refresh() {
        if (!detailActive)
            return
        loading = true
        error = ""
        // 强制重启（避免 running 已 true 不触发）
        spaceProc.running = false
        spaceProc.command = activeOutput.length > 0
            ? ["python3", spaceScript, "--output", activeOutput]
            : ["python3", spaceScript]
        spaceProc.running = true
    }

    function _runAction(args) {
        actionProc.running = false
        actionProc.command = args
        actionProc.running = true
        refreshDelay.interval = 120
        refreshDelay.restart()
    }

    // 这里**故意没有** next() / previous()。CLI 的 lianwall next/prev 每调一次都
    // 会刷新 space，壁纸顺序整个打乱——第 8 轮踩过。要「上一张/下一张」就在页内
    // 自管一份有序列表，对相邻项调 setWallpaper(path, screenName)，壁纸页就是这么做的。
    function switchMode(outputName) {
        const out = String(outputName || activeOutput || "")
        _runAction(out.length > 0
            ? ["lianwall", "switch", "--output", out]
            : ["lianwall", "switch"])
    }

    function setWallpaper(path, outputName) {
        const p = String(path || "")
        if (!p.length)
            return
        const out = String(outputName || activeOutput || "")
        _runAction(out.length > 0
            ? ["lianwall", "set", "--output", out, p]
            : ["lianwall", "set", p])
    }

    function openGui() {
        Quickshell.execDetached(["lianwall-gui"])
    }

    function applySpace(raw) {
        if (!detailActive)
            return
        try {
            const d = JSON.parse(String(raw || "").trim() || "{}")
            // 丢弃跨屏切换期间在途返回的旧屏快照
            if (activeOutput.length > 0 && d.output && String(d.output) !== activeOutput)
                return
            if (d.error)
                error = String(d.error)
            if (d.mode)
                mode = String(d.mode)
            if (d.current !== undefined)
                currentPath = String(d.current || "")
            if (d.current_filename !== undefined)
                currentFilename = String(d.current_filename || "")
            if (d.engine !== undefined)
                engine = String(d.engine || "")
            if (d.decoder !== undefined)
                decoder = String(d.decoder || "")
            if (d.available_count !== undefined)
                availableCount = Number(d.available_count) || 0
            if (d.total_wallpapers !== undefined)
                totalCount = Number(d.total_wallpapers) || 0
            if (d.locked_count !== undefined)
                lockedCount = Number(d.locked_count) || 0
            if (d.matched_count !== undefined)
                matchedCount = Number(d.matched_count) || 0

            const scr = d.screen || {}
            if (scr.orientation !== undefined)
                screenOrientation = String(scr.orientation || "")
            if (scr.width !== undefined)
                screenWidth = Number(scr.width) || 0
            if (scr.height !== undefined)
                screenHeight = Number(scr.height) || 0

            const list = Array.isArray(d.items) ? d.items : []
            const next = []
            for (let i = 0; i < list.length; i++) {
                const it = list[i] || {}
                next.push({
                    path: String(it.path || ""),
                    filename: String(it.filename || ""),
                    thumb: String(it.thumb || ""),
                    thumb_orig: !!it.thumb_orig,
                    is_current: !!it.is_current,
                    locked: !!it.locked,
                    is_video: !!it.is_video,
                    width: Number(it.width) || 0,
                    height: Number(it.height) || 0,
                    orientation: String(it.orientation || ""),
                    fits_screen: it.fits_screen === undefined ? true : !!it.fits_screen
                })
            }
            items = next
        } catch (e) {
            // 只报错，不清 items：清掉的话壁纸墙会空成一片，而页头信息还在，
            // 看上去像「这个空间真的没有壁纸」而不是「读失败了」
            error = "space 解析失败"
        }
    }

    Process {
        id: spaceProc
        command: ["python3", root.spaceScript]
        stdout: StdioCollector {
            onStreamFinished: {
                root.applySpace(this.text)
                root.loading = false
            }
        }
        onExited: function(exitCode) {
            if (exitCode !== 0 && root.detailActive) {
                root.error = "space 拉取失败"
                root.loading = false
            }
        }
    }

    Process {
        id: actionProc
        command: ["true"]
        stdout: StdioCollector { onStreamFinished: {} }
        onExited: {
            if (root.detailActive) {
                refreshDelay.interval = 180
                refreshDelay.restart()
            }
        }
    }

    Timer {
        id: refreshDelay
        interval: 180
        repeat: false
        onTriggered: {
            if (root.detailActive)
                root.refresh()
        }
    }

    FileView {
        id: lockCacheView
        path: root.lockCachePath
        preload: true
        watchChanges: true
        onLoaded: root._applyLockCacheText(text())
        onFileChanged: lockCacheSettle.restart()
        onLoadFailed: {
            if (!lockCacheBootstrap.running)
                lockCacheBootstrap.running = true
        }
    }

    Timer {
        id: lockCacheSettle
        interval: 120
        repeat: false
        onTriggered: lockCacheView.reload()
    }

    // 冷启动尚未生成 lock_media.json 时的单次自举兜底；后续全由 lianwall hooks 推送
    Process {
        id: lockCacheBootstrap
        command: ["python3", root.spaceScript, "--write-lock-cache"]
        onExited: (code) => {
            if (code === 0)
                lockCacheView.reload()
        }
    }

    Process {
        id: subProc
        command: ["lianwall", "subscribe", "--json", "wallpaper", "status", "space", "output"]
        running: root.detailActive
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: {
                if (root.detailActive) {
                    refreshDelay.interval = 100
                    refreshDelay.restart()
                }
            }
        }
    }
}
