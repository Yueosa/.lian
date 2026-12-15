// IslandShell — 灵动岛视觉壳（耳朵 + morph），窗内 item
// 状态真源：qs.data.state.Island（多屏共享）
//
// plan 第 6 轮起不再自带窗口：原先它是一个全屏 PanelWindow，自己管层级、
// 独占焦点和 mask。现在画在 FrameWindow 里，那三件窗口级职责上交给框窗聚合
// （框窗只有一个 layer / 一个 keyboardFocus / 一个 mask，得把所有租户的诉求
// 并起来），本文件通过 wantsOverlay / wantsKeyboard / hitBox 三个只读属性
// 把诉求报上去。
//
// morph 动画不受影响：它一直是 body 的 width/height/radius 上的 Behavior，
// 从来就是 item 级的，不是靠改窗口 buffer 尺寸做的。
//
// 性能：
//   - 无 gooey、无 DropShadow（阴影源/离屏已去掉）
//   - Hub / 一级时钟均用 Loader，关态销毁
//   - 关态 hitBox 只圈岛体，不挡桌面
//   - 一级无左/右键；无 L2 媒体卡
//
// 关岛：FocusScope 吃 Esc；Hub 时全屏 hitBox + 点空白关闭。
// 仅当前展开 Hub 的那一屏申请键盘，避免多屏抢键导致 Esc 落到黑洞。

import QtQuick
import qs.Components
import qs.data.state

Item {
    id: root

    // 所在屏幕标识与角色：主屏居中完整形态；副屏靠右上角贴边（接管顶栏右段），
    // 平时轻量时钟，点它或焦点在副屏按快捷键时从右侧向左下展开 Hub。
    required property string screenName
    property bool isPrimary: true
    property bool lightweight: false
    property bool dockRight: false
    // 左栏当前右沿 x（FrameWindow 传入），用于精确同步双顶耳淡出与倒 L 内凹肘角显现
    property real barLeftWidth: 0

    // 焦点栈里的身份。互斥组 "center"（见 Panels）：将来 A=启动器同区
    readonly property string panelId: "qsl-island"
    readonly property string panelGroup: "center"

    readonly property bool isMyHub: Island.isHubOnScreen(root.screenName, root.isPrimary)
    readonly property bool isMyReminder: !root.lightweight && Island.isReminderMode
    readonly property bool isMyNotif: !root.lightweight && Island.isNotifMode
    readonly property bool isMyLyrics: !root.lightweight && Island.isLyricsMode
    readonly property bool isMyCollapsed: !isMyHub && !isMyReminder && !isMyNotif && !isMyLyrics
    readonly property int railPad: root.dockRight ? 8 : 0
    // 竖/窄副屏 Hub 等比收紧至 0.85x，既保持五页内部卡片比例无损，又留出左栏与桌面呼吸空间
    readonly property real hubScale: root.dockRight ? 0.85 : 1.0
    readonly property int maxHubWidth: root.dockRight
        ? Math.max(360, root.width - 32)
        : Math.max(360, root.width - 48)
    // 给副屏 RailRipple 当顶栏右段宽：收起态跟实宽，展开态保底收起宽避免水波路径跳变
    readonly property real dockedRightWidth: root.dockRight
        ? (root.isMyCollapsed ? body.width : Size.island.collapsedW + root.railPad)
        : 0
    // 岛体左立边实时屏幕 x 与目标屏幕 x，供副屏 Bar 精确同步融合与窗口名上限
    readonly property real leftEdgeX: maskContainer.x + body.x
    readonly property real targetLeftEdgeX: root.dockRight
        ? Math.max(0, root.width - body.targetW)
        : 0

    // ---- 报给 FrameWindow 的三项窗口级诉求 ----
    // Hub 卸载前保持 Overlay，避免关岛瞬间 Overlay→Top 闪一帧
    readonly property bool wantsOverlay: root.isMyHub
        || (!root.lightweight && Island.overlayLayer) || hubMounted
    readonly property bool wantsKeyboard: root.isMyHub || hubMounted
    // Hub 全屏可点关；收起只命中岛体
    readonly property Item hitBox: hitBoxRegion

    readonly property int earRadius: Size.island.earRadius

    // Hub 视觉保活：isMyHub=false 后仍挂载至 morph 结束，先淡出再拆
    property bool hubMounted: root.isMyHub
    property bool _claimedPanel: false
    Timer {
        id: hubUnmountTimer
        interval: 360
        repeat: false
        onTriggered: root.hubMounted = false
    }

    // morph 起跑闸：hubMounted 置真那一下 hubLoader 同步建出整个 HubContent，
    // 实测把主线程堵住 34~60ms。而 Qt 的统一动画时钟在阻塞期间照走，于是在
    // 同一帧改 morph 目标的话，动画起点会被记成阻塞开始前那个 tick——下一帧
    // 画出来时它已经自己跑掉三成（实测首帧岛宽从 202 直接跳到 482，就是你看
    // 到的"展开时抖一下"）。所以先建内容，等一个真正的帧边界再放行目标值：
    // 起跑晚一帧，但起跑点是对的。
    property bool hubShaped: false
    // 要等两帧：第一帧就是被同步创建堵住的那帧，在它上面起跑等于起点还是脏的
    property int _shapeFrames: 0
    FrameAnimation {
        running: root.isMyHub && root.hubMounted && !root.hubShaped
        onTriggered: {
            root._shapeFrames += 1
            if (root._shapeFrames >= 2)
                root.hubShaped = true
        }
    }

    Item {
        id: hitBoxRegion
        x: root.isMyHub ? 0 : maskContainer.x
        y: root.isMyHub ? 0 : maskContainer.y
        width: root.isMyHub ? root.width : maskContainer.width
        height: root.isMyHub ? root.height : maskContainer.height
    }

    // 按键作用域
    // 注意：不能 enabled: isMyHub，否则一级 toast/悬停全部收不到指针
    FocusScope {
        id: keyScope
        anchors.fill: parent
        // 栈顶条件：合并框窗只有一个 activeFocusItem，而 Hub 开着时还能开 C/V
        // （不同区域，不互斥）。谁响应 Esc 由 Panels 的焦点栈裁决
        focus: root.isMyHub && Panels.keyboardOwner === root.panelId

        Keys.priority: Keys.BeforeItem
        Keys.onPressed: (event) => {
            if (!root.isMyHub)
                return
            if (event.key === Qt.Key_Escape) {
                Island.closeHub()
                event.accepted = true
                return
            }
            // Switcher：Enter 在壳层处理，避免子页 Keys/Shortcut 双触
            if (Island.hubTabIndex === 4
                && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                Island.activateSwitcherFocus()
                event.accepted = true
                return
            }
            // Tab 切页：转发给 Hub（若已加载）
            if (hubLoader.item) {
                if (event.key === Qt.Key_Tab && !(event.modifiers & Qt.ControlModifier)) {
                    hubLoader.item.currentIndex = (hubLoader.item.currentIndex + 1) % 5
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_Backtab) {
                    hubLoader.item.currentIndex = (hubLoader.item.currentIndex + 4) % 5
                    event.accepted = true
                }
            }
        }

        // Hub 时点岛外空白关闭
        MouseArea {
            anchors.fill: parent
            enabled: root.isMyHub
            onClicked: Island.closeHub()
        }

        // ---------- 可视岛 ----------
        Item {
            id: maskContainer
            x: root.dockRight
                ? (parent.width - width)
                : Math.round((parent.width - width) / 2)
            y: 0
            width: body.width + (root.dockRight ? root.earRadius : root.earRadius * 2)
            height: body.height
            z: 1

            // 顶左耳（与 Bar 顶右耳共用同一条物理间隙公式，合拢最后 32px 同步淡出、绝不叠画）
            EarCanvas {
                anchors.right: body.left
                anchors.top: body.top
                width: root.earRadius
                height: root.earRadius
                fillColor: ThemeColors.background
                opacity: (root.dockRight && root.barLeftWidth > 0)
                    ? Math.max(0, Math.min(1, (root.leftEdgeX - root.barLeftWidth) / 32))
                    : 1
                visible: opacity > 0.01
            }

            // 液态倒 L 内凹肘角：仅当左栏已真正跨过岛左沿贴合（零悬空）且岛高越过顶栏后显现
            EarCanvas {
                anchors.right: body.left
                y: Size.island.collapsedH
                width: root.earRadius
                height: root.earRadius
                corner: EarCanvas.TopLeft
                fillColor: ThemeColors.background
                opacity: (root.dockRight && root.hubShaped
                    && root.barLeftWidth >= root.leftEdgeX
                    && body.height >= Size.island.collapsedH + root.earRadius) ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { Anim { type: Anim.EffectsFast } }
            }

            EarCanvas {
                visible: !root.dockRight
                anchors.left: body.right
                anchors.top: body.top
                width: root.earRadius
                height: root.earRadius
                mirror: true
                fillColor: ThemeColors.background
            }

            // 右贴边形态展开超出顶栏高时，底边与右 8px rail 交汇处的内凹衔接耳
            EarCanvas {
                visible: root.dockRight && body.height > Size.island.collapsedH + 2
                x: maskContainer.width - 8 - 14
                y: body.height
                width: 14
                height: 14
                corner: EarCanvas.TopLeft
                fillColor: ThemeColors.background
            }

            Item {
                id: body
                x: root.earRadius
                y: 0
                clip: true
                z: 100

                readonly property bool hovered: islandMouse.containsMouse
                readonly property int hoverGrowW: root.isMyCollapsed && hovered
                    ? (root.dockRight ? 12 : 16) : 0
                // 右贴边形态收起态不向下涨高，保证和右上 14×14 框角耳严丝合缝
                readonly property int hoverGrowH: root.isMyCollapsed && hovered
                    ? (root.dockRight ? 0 : 6) : 0

                readonly property int hubFallbackW: {
                    let w = Size.island.overviewWidth
                    switch (Island.hubTabIndex) {
                    case 1: w = Size.island.mediaWidth; break
                    case 2: w = Size.island.wallpaperWidth; break
                    case 3: w = Size.island.weatherWidth; break
                    case 4: w = Size.island.switcherWidth; break
                    default: w = Size.island.overviewWidth; break
                    }
                    return Math.min(Math.round(w * root.hubScale) + root.railPad, root.maxHubWidth)
                }
                readonly property int hubFallbackH: {
                    // 与 HubContent.implicitHeight 同一条式子（chrome 收在令牌里）
                    const chrome = Size.island.hubChromeH
                    let h = chrome + Size.island.overviewHeight
                    switch (Island.hubTabIndex) {
                    case 1: h = chrome + Size.island.mediaHeight; break
                    case 2: h = chrome + Size.island.wallpaperHeight; break
                    case 3: h = chrome + Size.island.weatherHeight; break
                    case 4: h = chrome + Size.island.switcherHeight; break
                    default: h = chrome + Size.island.overviewHeight; break
                    }
                    return Math.round(h * root.hubScale)
                }

                // 这里读 hubShaped 而不是 isMyHub：见 hubShaped 的说明，
                // 内容还没建完就改目标值，动画会从中途开始
                readonly property int targetW: root.hubShaped
                    ? Math.min((hubLoader.item
                        ? Math.round(hubLoader.item.implicitWidth * root.hubScale) + root.railPad
                        : hubFallbackW),
                               root.maxHubWidth)
                    : root.isMyReminder ? Size.island.reminderW
                    : root.isMyLyrics
                        ? (lyricsLoader.item
                            ? Math.round(lyricsLoader.item.implicitWidth)
                            : Size.island.lyricsW)
                    : root.isMyNotif ? Size.island.notifW
                    : (Size.island.collapsedW + root.railPad + hoverGrowW)

                readonly property int targetH: root.hubShaped
                    ? (hubLoader.item
                        ? Math.round(hubLoader.item.implicitHeight * root.hubScale)
                        : hubFallbackH)
                    : root.isMyReminder ? Size.island.reminderH
                    : root.isMyLyrics ? Size.island.lyricsH
                    : root.isMyNotif ? Island.notifH
                    : (Size.island.collapsedH + hoverGrowH)

                readonly property int targetR: root.dockRight
                    ? (root.isMyCollapsed ? 22 : Math.round(24 * Size.islandScale))
                    : ((root.hubShaped || root.isMyReminder || root.isMyLyrics || root.isMyNotif)
                        ? Math.round(24 * Size.islandScale)
                        : (root.isMyCollapsed && hovered
                            ? Math.round(18 * Size.islandScale)
                            : Math.round(16 * Size.islandScale)))

                width: targetW
                height: targetH
                property real radius: targetR
                // 开/关岛要弹（SpatialFast）；切 Tab 只收底边，用 Enter 到位即停。
                // 类型必须在目标值改之前换好，见下面两条 Connections
                property int morphType: Anim.SpatialFast

                Behavior on width {
                    Anim { type: body.morphType }
                }
                Behavior on height {
                    Anim { type: body.morphType }
                }
                Behavior on radius {
                    Anim { type: body.morphType }
                }

                Rectangle {
                    anchors.fill: parent
                    topLeftRadius: 0
                    topRightRadius: 0
                    bottomLeftRadius: body.radius
                    bottomRightRadius: root.dockRight ? 0 : body.radius
                    color: ThemeColors.background
                }

                // 挡住外层「点空白关闭」，避免点 Hub 内容也关
                MouseArea {
                    anchors.fill: parent
                    enabled: root.isMyHub
                    onClicked: {}
                }

                MouseArea {
                    id: islandMouse
                    anchors.fill: parent
                    enabled: !root.isMyNotif && !root.isMyHub
                    hoverEnabled: true
                    acceptedButtons: (root.dockRight && root.isMyCollapsed)
                        ? Qt.LeftButton : Qt.NoButton
                    cursorShape: (root.dockRight && root.isMyCollapsed)
                        ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        if (root.dockRight && root.isMyCollapsed)
                            Island.hub(root.screenName)
                    }
                    onContainsMouseChanged: {
                        if (!root.lightweight && (Island.showLyrics || Island.autoLyrics))
                            Island.lyricsHoverRestore = containsMouse
                    }
                }

                Loader {
                    anchors.fill: parent
                    anchors.topMargin: 6
                    anchors.bottomMargin: 6
                    anchors.leftMargin: 6
                    anchors.rightMargin: root.dockRight ? 12 : 6
                    active: root.isMyCollapsed
                    visible: root.isMyCollapsed
                    sourceComponent: ClockContent {}
                }

                // 通知堆叠：≤3 + 进度条（对齐旧 DI；副屏轻量模式不挂）
                Loader {
                    id: notifLoader
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 10
                    height: Math.max(0, Island.notifH - 20)
                    z: 300
                    active: !root.lightweight && Island.notifCount > 0
                    visible: root.isMyNotif
                    sourceComponent: NotifToastContent {}
                }

                // 点通知关：挂在 Loader 之上，不依赖 delegate 内 MouseArea
                MouseArea {
                    anchors.fill: notifLoader
                    enabled: root.isMyNotif
                    z: 301
                    cursorShape: Qt.PointingHandCursor
                    onClicked: (mouse) => {
                        const spacing = Math.round(10 * Size.islandScale)
                        const pitch = 60 + spacing
                        let idx = Math.floor(mouse.y / pitch)
                        if (idx < 0)
                            idx = 0
                        if (idx >= Island.notifCount)
                            idx = Island.notifCount - 1
                        Island.clearNotifIndex(idx)
                    }
                }

                // 常驻提醒（qsl.md M2）：到点压过歌词/toast，手点才关（副屏轻量模式不挂）
                Loader {
                    id: reminderLoader
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 10
                    height: Math.max(0, Size.island.reminderH - 20)
                    z: 302
                    active: !root.lightweight && Island.reminderCount > 0
                    visible: root.isMyReminder
                    sourceComponent: ReminderContent {}
                }

                // 整卡可点 = 关闭当前这条（FIFO：点掉显示下一条）
                MouseArea {
                    anchors.fill: reminderLoader
                    enabled: root.isMyReminder
                    z: 303
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Island.dismissReminder()
                }

                // 歌词条：副屏轻量模式不挂，避免跑双份 Cava 频谱
                Loader {
                    id: lyricsLoader
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    width: item ? Math.round(item.implicitWidth) : Size.island.lyricsW
                    height: Size.island.lyricsH
                    z: 1
                    active: !root.lightweight
                        && (Island.showLyrics || Island.autoLyrics) && !root.isMyHub
                    visible: root.isMyLyrics
                    // 隐藏时禁用，防止挡 toast 点击
                    enabled: root.isMyLyrics
                    sourceComponent: LyricsContent {}
                }

                Loader {
                    id: hubLoader
                    anchors.top: parent.top
                    transformOrigin: Item.TopLeft
                    scale: root.hubScale
                    x: root.dockRight
                        ? Math.round(parent.width - width * root.hubScale - root.railPad)
                        : Math.round((parent.width - width * root.hubScale) / 2)
                    asynchronous: true
                    active: root.hubMounted
                    visible: root.hubMounted
                    opacity: root.isMyHub ? 1 : 0
                    Behavior on opacity {
                        Anim { type: Anim.EffectsFast }
                    }
                    sourceComponent: HubContent {
                        screenName: root.screenName
                        maxWidth: Math.floor((root.maxHubWidth - root.railPad) / root.hubScale)
                        onCloseRequested: Island.closeHub()
                    }
                }
            }
        }
    }

    onIsMyHubChanged: {
        body.morphType = Anim.SpatialFast
        if (root.isMyHub) {
            hubUnmountTimer.stop()
            root.hubMounted = true
            root._claimedPanel = true
            Panels.claim(root.panelId, root.panelGroup)
            Qt.callLater(() => keyScope.forceActiveFocus())
        } else {
            root.hubShaped = false
            root._shapeFrames = 0
            if (!root.lightweight)
                Island.lyricsHoverRestore = false
            if (root._claimedPanel) {
                root._claimedPanel = false
                // 若 Hub 只是跨屏迁移（Island.showHub 仍为真），由新屏直接接管面板栈，
                // 不在此处 release 避免误清刚切去的新屏焦点
                if (!Island.showHub)
                    Panels.release(root.panelId)
            }
            // 保持 Hub 节点做淡出，morph 后再拆
            hubUnmountTimer.restart()
        }
    }

    Connections {
        target: Island
        function onHubTabIndexChanged() {
            if (root.isMyHub && root.hubShaped)
                body.morphType = Anim.Enter
        }
    }

    Connections {
        target: Panels

        // 被同区面板（A 启动器）或跨屏切宿主挤掉：关 Hub
        function onEvicted(id) {
            if (id === root.panelId && root.isMyHub)
                Island.closeHub()
        }

        // 栈顶换人时主动夺焦，理由同 RailPage 里那条
        function onKeyboardOwnerChanged() {
            if (root.isMyHub && Panels.keyboardOwner === root.panelId)
                Qt.callLater(() => keyScope.forceActiveFocus())
        }
    }
}
