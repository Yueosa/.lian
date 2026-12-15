pragma Singleton

// ============================================================
// Hyprland 门面 — HyprService
// ============================================================
// 为什么要有这一层（第 9 轮架构审计的头号结论）：本壳里每个外部系统都有一个
// 服务单例收着——NM→Network、BlueZ→Bluetooth、Pipewire→Volume、MPRIS→Media、
// systemd→Systemd、lianwall→Lianwall。唯独 Hyprland 没有，于是它被 5 个文件
// 跨 3 层直接消费：切换器、工作区指示器、活动窗口药丸各自遍历一遍活对象，而
// 派发焦点的那几个函数寄居在 data/state/Island.qml 里。
//
// 最能说明问题的是启动器：它要拉起一个应用，得去调 `Island.hyprEval()`。启动器
// 和岛没有半点关系，它够到那个函数只是因为没有别的地方能拿到这个能力。
//
// **名字不叫 Hyprland。** 那是 `Quickshell.Hyprland` 导出的单例名，一个文件同时
// import 两边就会撞。后缀沿用 TrayService。
//
// **派发一律走 hyprctl eval + Lua，不用 `Hyprland.dispatch`。** 本机 hypr 配置是
// Lua 的，`dispatch("focuswindow …")` 会被翻成 `hl.dispatch(focuswindow …)`——
// 参数没引号，Lua 当场语法错。这坑踩过两次（Island 一次、Launcher 一次，两处
// 注释互相引用「同病」），收进来之后只留一条路。
//
// **活对象一律当不透明句柄。** 对外给的是 `windowTitle(win)` / `windowIcon(win)`
// 这样的取值函数，不是拍好的快照——快照会死，而标题和图标要跟着窗口实时变。
// UI 只负责把句柄原样传回来。
// ============================================================

import QtQuick
import Quickshell
import Quickshell.Hyprland
import "shell.js" as Sh

Singleton {
    id: root

    // 壳可能跑在别的合成器下（或者裸跑测试）。要派发的调用点先问这个——
    // 启动器就是靠它在 hl.exec_cmd 和 execDetached 之间选路。
    readonly property bool available:
        String(Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || "").length > 0

    // ============================================================
    // 工作区
    // ============================================================

    // 直接转发 Quickshell 的 ObjectModel。它本来就是增量模型（不是每次求值都
    // 新建的数组），Repeater 绑它不会整树重建，所以没有理由再包一层。
    // 注意：Quickshell ObjectModel 只有 .values（没有 .count），用 .values.length！
    readonly property var workspaces: Hyprland.workspaces
    readonly property var focusedWorkspace: Hyprland.focusedWorkspace
    readonly property bool multiMonitor:
        ((Hyprland.monitors && Hyprland.monitors.values)
            ? Hyprland.monitors.values.length : 0) > 1
        || (Quickshell.screens && Quickshell.screens.length > 1)
    readonly property string focusedMonitorName:
        (Hyprland.focusedMonitor && Hyprland.focusedMonitor.name)
            ? String(Hyprland.focusedMonitor.name) : ""

    // id 有三个可能的出处，逐个退。返回 -1 表示问不出来。
    function workspaceId(ws) {
        if (!ws)
            return -1
        if (ws.id !== undefined && ws.id !== null)
            return Number(ws.id)
        if (ws.lastIpcObject && ws.lastIpcObject.id !== undefined
                && ws.lastIpcObject.id !== null)
            return Number(ws.lastIpcObject.id)
        return -1
    }

    readonly property int focusedWorkspaceId: workspaceId(focusedWorkspace)

    // 指示器上显示的短标签。优先取 name 里的数字——具名工作区（"3:web"）要显示
    // 3 而不是整串。
    function workspaceLabel(ws) {
        if (!ws)
            return "-"
        if (ws.name !== undefined && ws.name !== null) {
            const digits = String(ws.name).match(/\d+/)
            if (digits && digits.length > 0)
                return digits[0]
        }
        const id = workspaceId(ws)
        return id >= 0 ? String(id) : "-"
    }

    function workspaceMonitorName(ws) {
        if (!ws)
            return ""
        if (ws.monitor && ws.monitor.name)
            return String(ws.monitor.name)
        if (ws.lastIpcObject && ws.lastIpcObject.monitor)
            return String(ws.lastIpcObject.monitor)
        return ""
    }

    function workspaceFocused(ws) {
        return !!(ws && ws.focused)
    }

    // 多屏下每块屏各有当前可见工作区（ws.active），不能只认全局焦点（ws.focused）
    function workspaceActive(ws) {
        return !!(ws && (ws.active || ws.focused))
    }

    function activeWorkspaceForScreen(screenName) {
        const name = String(screenName || "")
        if (name.length > 0) {
            if (Hyprland.monitors && Hyprland.monitors.values) {
                const mons = Hyprland.monitors.values
                for (let i = 0; i < mons.length; ++i) {
                    const m = mons[i]
                    if (m && m.name === name && m.activeWorkspace)
                        return m.activeWorkspace
                }
            }
            if (Hyprland.workspaces && Hyprland.workspaces.values) {
                const wss = Hyprland.workspaces.values
                for (let i = 0; i < wss.length; ++i) {
                    const w = wss[i]
                    if (w && w.active && workspaceMonitorName(w) === name)
                        return w
                }
            }
        }
        return Hyprland.focusedWorkspace
    }

    // 工作区布局模式（dwindle / scrolling）：来自 Hyprland workspaces JSON 的 tiledLayout。
    // workspace_rule 改布局不一定发 workspace 事件，由 layoutRevision + refreshLayouts()
    // 和 Super+S 侧 IPC 一起拉齐，零常驻轮询。
    property int layoutRevision: 0

    function workspaceLayout(ws) {
        const rev = root.layoutRevision
        if (rev >= 0 && ws && ws.lastIpcObject && ws.lastIpcObject.tiledLayout)
            return String(ws.lastIpcObject.tiledLayout).toLowerCase()
        return "dwindle"
    }

    function refreshLayouts() {
        Hyprland.refreshWorkspaces()
        layoutRefreshTimer.restart()
    }

    function toggleWorkspaceLayout(ws) {
        const id = workspaceId(ws)
        if (id < 0)
            return
        const cur = workspaceLayout(ws)
        const next = (cur === "scrolling") ? "dwindle" : "scrolling"
        luaEval("hl.workspace_rule({ workspace = '" + id + "', layout = '" + next + "' })")
        layoutSyncTimer.restart()
    }

    Timer {
        id: layoutRefreshTimer
        interval: 80
        repeat: false
        onTriggered: root.layoutRevision += 1
    }

    Timer {
        id: layoutSyncTimer
        interval: 60
        repeat: false
        onTriggered: root.refreshLayouts()
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (!event || !event.name)
                return
            const n = String(event.name)
            if (n === "configreloaded" || n === "workspace" || n === "workspacev2"
                    || n === "focusedmon" || n === "focusedmonv2"
                    || n === "createworkspace" || n === "createworkspacev2") {
                layoutSyncTimer.restart()
            }
        }
    }

    Component.onCompleted: {
        root.refreshLayouts()
        root._rememberActiveWindow()
    }

    function workspaceWindowCount(ws) {
        return (ws && ws.toplevels && ws.toplevels.values)
            ? ws.toplevels.values.length : 0
    }

    // 点工作区指示器：对象自己有 activate()，不必绕 hyprctl
    function activateWorkspace(ws) {
        if (ws && ws.activate)
            ws.activate()
    }

    // ============================================================
    // 窗口取值
    // ============================================================

    function windowTitle(win) {
        if (!win)
            return ""
        return win.title || windowAddress(win)
    }

    // address 在窗口刚映射那一拍可能还没同步到顶层属性，退到 IPC 快照里取。
    function windowAddress(win) {
        if (!win)
            return ""
        if (win.address)
            return String(win.address)
        if (win.lastIpcObject && win.lastIpcObject.address)
            return String(win.lastIpcObject.address)
        return ""
    }

    function windowAppId(win) {
        if (!win)
            return ""
        if (win.wayland && win.wayland.appId)
            return String(win.wayland.appId)
        if (win.lastIpcObject && win.lastIpcObject.class)
            return String(win.lastIpcObject.class)
        return ""
    }

    // 少数 app 的 class 和主题图标名对不上，只能点名。加新条目前先确认
    // `image://icon/<class>` 真的取不到——大多数是能取到的。
    readonly property var _iconOverrides: ({
        "splayer": "file:///usr/share/icons/hicolor/512x512/apps/SPlayer.png",
        "cursor": "image://icon/co.anysphere.cursor"
    })

    readonly property string fallbackIcon: "image://icon/application-x-executable"

    // 图标解析统一走 Icons。第 9 轮把三处各写各的应用识别收进了那个单例，
    // 这里是漏网的第四处：它自带一张 override 表、然后无脑拼 "image://icon/<class>"
    // 交出去。后果有两条——
    //   1. QQ 的 class 在图标主题里根本没有，而 asset/app-logo 下明明有 qq.svg，
    //      切换器里它一直是通用方块（日志里那条 Could not load icon "QQ"）；
    //   2. 拼了就交，等于把「查不到」推给 Image 去发现，而图标 provider 查不到时
    //      不会置 Image.Error，只会糊一张品红格子（见 Icons.theme 的注释）。
    function windowIcon(win) {
        const id = windowAppId(win)
        if (!id.length)
            return fallbackIcon

        const override = _iconOverrides[id.toLowerCase()]
        if (override)
            return override

        const bundled = Icons.bundledId(id)
        if (bundled)
            return Icons.bundled(bundled)

        return Icons.theme(id) || Icons.themeLower(id) || fallbackIcon
    }

    // 给 ScreencopyView 的 captureSource。是个句柄，UI 原样绑上去就行。
    function windowCaptureSource(win) {
        return win ? win.wayland : null
    }

    // ============================================================
    // 活动窗口
    // ============================================================

    readonly property var activeWindow: Hyprland.activeToplevel

    function _activeWorkspaceId() {
        const w = activeWindow
        if (!w)
            return -1
        const id = workspaceId(w.workspace)
        if (id >= 0)
            return id
        // toplevel 的 workspace 有时是空的，IPC 快照里那份还在
        const ipcWs = w.lastIpcObject && w.lastIpcObject.workspace
        if (ipcWs) {
            if (ipcWs.id !== undefined && ipcWs.id !== null)
                return Number(ipcWs.id)
            if (ipcWs.name !== undefined && ipcWs.name !== null) {
                const m = String(ipcWs.name).match(/\d+/)
                if (m && m.length > 0)
                    return Number(m[0])
            }
        }
        return -1
    }

    // Hyprland 换工作区时不会把 activeToplevel 清空，它还指着上一个工作区那个窗。
    // 所以「有没有活动窗口」得自己判：活动窗不在当前工作区，或者当前工作区根本
    // 是空的，都算没有。问不出 id 时按「有」处理，宁可显示旧标题也别闪成 Desktop。
    readonly property bool hasActiveWindow: {
        const w = activeWindow
        if (!w)
            return false
        const ws = focusedWorkspace
        if (ws && workspaceWindowCount(ws) <= 0)
            return false
        const fid = focusedWorkspaceId
        const aid = _activeWorkspaceId()
        if (fid < 0 || aid < 0)
            return true
        return aid === fid
    }

    readonly property string activeTitle:
        hasActiveWindow ? (activeWindow.title || "") : ""

    // 按工作区实时记录最近一次真正获得焦点的窗口地址：
    // 跨屏切焦点瞬间 ws.lastIpcObject.lastwindowtitle 还没来得及被 refreshWorkspaces 刷新，
    // 直接回退它会闪回该工作区更早的窗口再在 ~140ms 后跳回；用活地址查 ws.toplevels 零延迟且跟随实时标题。
    property var _lastWinAddrByWs: ({})

    function _rememberActiveWindow() {
        if (!root.hasActiveWindow || !root.activeWindow)
            return
        const wid = root._activeWorkspaceId()
        const addr = root.windowAddress(root.activeWindow)
        if (wid >= 0 && addr.length > 0 && root._lastWinAddrByWs[wid] !== addr) {
            const next = Object.assign({}, root._lastWinAddrByWs)
            next[wid] = addr
            root._lastWinAddrByWs = next
        }
    }

    onActiveWindowChanged: _rememberActiveWindow()
    onHasActiveWindowChanged: _rememberActiveWindow()
    onFocusedWorkspaceIdChanged: _rememberActiveWindow()

    // 按屏取该屏当前可见工作区的活动窗口标题：
    //   - 全局焦点窗就在本屏该工作区 → 用活对象的实时 title
    //   - 否则优先找本工作区实时记住的最近焦点窗（活对象，标题实时更新、零闪烁）
    //   - 首次尚未交互过的工作区 → 退到 workspaces IPC 快照的 lastwindowtitle，再退到首窗 title
    //   - 空工作区 → 空串（UI 显示 Desktop）
    function activeTitleForScreen(screenName) {
        const rev = root.layoutRevision
        const name = String(screenName || "")
        if (!name.length)
            return activeTitle
        const ws = activeWorkspaceForScreen(name)
        if (!ws)
            return activeTitle
        const wid = workspaceId(ws)
        if (hasActiveWindow && wid >= 0 && _activeWorkspaceId() === wid)
            return activeWindow.title || ""
        const count = workspaceWindowCount(ws)
        if (count <= 0)
            return ""
        const rememberedAddr = (wid >= 0) ? String(_lastWinAddrByWs[wid] || "") : ""
        if (rememberedAddr.length > 0 && ws.toplevels && ws.toplevels.values) {
            const vals = ws.toplevels.values
            for (let i = 0; i < vals.length; ++i) {
                if (windowAddress(vals[i]) === rememberedAddr)
                    return windowTitle(vals[i])
            }
        }
        if (rev >= 0 && ws.lastIpcObject && ws.lastIpcObject.lastwindowtitle)
            return String(ws.lastIpcObject.lastwindowtitle)
        if (ws.toplevels && ws.toplevels.values && ws.toplevels.values.length > 0)
            return windowTitle(ws.toplevels.values[0])
        return ""
    }

    // ============================================================
    // 按工作区分组的窗口清单（切换器用）
    // ============================================================
    //
    // 只含有窗口的工作区；工作区按 id、组内按 address 排序——两者都要稳定，否则
    // Hyprland 每次重排 toplevels 都会让卡片跳位。
    //
    // 这里给的是 JS 数组而不是增量 ListModel：切换器是随 Hub Loader 建了就销毁的
    // 页，不播行级过渡，整体重算没有代价（约定第 4 条允许这种情况用数组）。
    readonly property var windowGroups: {
        const out = []
        const wss = Hyprland.workspaces.values
        if (!wss)
            return out
        const sorted = wss.slice().sort((a, b) => workspaceId(a) - workspaceId(b))
        for (let i = 0; i < sorted.length; ++i) {
            const ws = sorted[i]
            if (!ws || !ws.toplevels)
                continue
            const wins = ws.toplevels.values.slice().sort((a, b) => {
                const aa = windowAddress(a)
                const bb = windowAddress(b)
                return aa < bb ? -1 : (aa > bb ? 1 : 0)
            })
            if (wins.length === 0)
                continue
            out.push({ ws: ws, wins: wins })
        }
        return out
    }

    // 按屏幕过滤窗口分组（Switcher 默认本屏视角用）；screenName 为空则返回全量
    function windowGroupsForScreen(screenName) {
        const name = String(screenName || "")
        const all = windowGroups
        if (!name.length)
            return all
        const out = []
        for (let i = 0; i < all.length; ++i) {
            if (workspaceMonitorName(all[i].ws) === name)
                out.push(all[i])
        }
        return out
    }

    // 活动窗口落在指定分组列表的哪一格。先按地址找具体那个窗；找不到就退到
    // 「焦点工作区那一组的第一个」；再找不到就第 0 组。
    function locateActiveInGroups(groups) {
        if (!groups || groups.length === 0)
            return { group: 0, item: 0 }
        const addr = windowAddress(activeWindow)
        if (addr.length) {
            for (let i = 0; i < groups.length; ++i) {
                const wins = groups[i].wins
                for (let j = 0; j < wins.length; ++j) {
                    if (windowAddress(wins[j]) === addr)
                        return { group: i, item: j }
                }
            }
        }
        const wsId = focusedWorkspaceId
        for (let i = 0; i < groups.length; ++i) {
            if (workspaceId(groups[i].ws) === wsId)
                return { group: i, item: 0 }
        }
        return { group: 0, item: 0 }
    }

    function locateActive() {
        return locateActiveInGroups(windowGroups)
    }

    // ============================================================
    // 派发
    // ============================================================

    // 唯一的出口。见文件头：Lua 配置下 Hyprland.dispatch 会丢引号炸掉，所以这里
    // 一律拼 Lua 表达式交给 hyprctl eval。
    function luaEval(expr) {
        Quickshell.execDetached(["hyprctl", "eval", expr])
    }

    // 让合成器退出。给 Session.logout() 用，它要把这条拼进一整串 shell 回退链
    // （hyprshutdown 优先），所以给的是命令字串而不是函数。
    //
    // 这条不走 luaEval：注销的语义是「合成器自己关掉」，走 CLI 的 dispatch 直达，
    // 而 luaEval 那条路要先让合成器执行一段 Lua 再由 Lua 去 dispatch——正在退出的
    // 东西不该多绕一层。原样保留 PowerBar 里用了很久的写法。
    readonly property string exitCommand: "hyprctl dispatch exit"

    // 地址一律补 0x 前缀：IPC 有时给带前缀的，有时不给，Lua 那头必须一致。
    function _normAddr(addr) {
        const a = String(addr || "")
        if (a.length > 0 && !a.startsWith("0x"))
            return "0x" + a
        return a
    }

    function focusWindow(addr) {
        const a = _normAddr(addr)
        if (!a.length)
            return
        luaEval("hl.dispatch(hl.dsp.focus({window='" + a + "'}))")
    }

    function focusWorkspace(wsId) {
        if (wsId === null || wsId === undefined || isNaN(Number(wsId)))
            return
        luaEval("hl.dispatch(hl.dsp.focus({workspace=" + Number(wsId) + "}))")
    }

    // toplevel 句柄自己能激活的话优先走它——比拼字符串再让 Hyprland 反查地址准。
    function activateToplevel(top) {
        if (!top)
            return false
        try {
            if (top.wayland) {
                top.wayland.activate()
                return true
            }
            if (top.activate) {
                top.activate()
                return true
            }
        } catch (e) {}
        return false
    }

    // 拉起应用。走 hl.exec_cmd 而不是 dispatch exec，同样是 Lua 配置那个坑。
    // 长括号 [=[ ]=] 是为了让命令里的引号原样过去。
    function execCmd(line) {
        const s = String(line || "")
        if (!s.length)
            return
        luaEval("hl.exec_cmd([=[" + s + "]=])")
    }

    // argv 版的 execCmd。Hyprland 这一侧只认一行命令（hl.exec_cmd 收的是字符串），
    // 所以 argv 得先引号化再拼——不拼引号的话，带空格的路径和参数里的引号
    // 会在这一步散架。「argv 怎么变成命令行」是 Hyprland 侧的事，所以放这儿；
    // 第 9 轮之前这段引号逻辑长在 ui/launcher/Launcher.qml 里。
    // 引号本身怎么打在 shell.js，第 10 轮从这儿摘出去的（当时全壳有三份）。
    function execArgv(argv) {
        if (!argv || !argv.length)
            return
        root.execCmd(Sh.join(argv))
    }
}
