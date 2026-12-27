// LockContent — 沉浸式交互锁屏主舞台（仿 YukiLog 首屏架构 + qsl 生态）
//
// 层级编排（由远及近）：
//   z=0  空白点击热区（点击壁纸空白处切换纯净鉴赏模式；若抽屉开着则先收抽屉）
//   z=1  LockAtmosphere（樱雪流萤纯 GPU 粒子层）
//   z=2  LockAudioWave（底部 Cava 实时有机海浪 / 静息夜航慢波浪）
//   z=4  中央舞台（中景 LockClockStage + 近景 LockHeroCard，独立惯性视差）
//   z=12 LockTopBar（三胶囊交互顶栏：身份 / 4-Tab 弹簧滑块 / 状态与纯净模式）
//   z=20 LockTopDrawer（单 Loader 按需速览抽屉：媒体 / 消息 / 速览 / 系统）
//
// 性能：
//   · 三层独立视差全部由 C++ NumberAnimation 追随 HoverHandler 目标值，鼠标停即 0 FPS
//   · 仅打开对应 Tab 时实例化后端订阅，关抽屉立即销毁释放
//   · 子组件不回引页根，全部显式传参，零 null 绑定告警

import QtQuick
import qs.data.state
import qs.data.service

Item {
    id: root

    required property var theme
    property string screenName: ""
    property bool multiMonitor: false
    property bool unlocking: false
    property bool failed: false
    property bool dismissing: false
    // 错峰渐进挂载：等过渡幕布揭幕后再轻柔淡入粒子与底部波浪，彻底避开首帧卡顿
    property bool ambientReady: false

    signal submit()
    signal userActivity()
    signal preludeSkipRequested()

    property real _lastMovePing: 0
    function _pingActivity(throttled) {
        if (throttled) {
            const now = Date.now()
            if (now - _lastMovePing < 1500)
                return
            _lastMovePing = now
        }
        root.userActivity()
    }

    // 响应式断点（兼容 2K/4K 横屏、紧凑笔记本与 1080×1920 竖屏）
    readonly property bool narrow: width < 1020
    readonly property bool compact: height < 760 || width < 820

    // 交互状态：activeTab (-1=收起, 0=媒体, 1=消息, 2=速览, 3=系统)；cleanMode (纯净壁纸模式)
    property int activeTab: -1
    property bool cleanMode: false
    readonly property bool drawerOpen: activeTab >= 0

    // ---- 三层独立惯性光标视差（目标值 → C++ 独立阻尼追随，鼠标静止即 0 消耗） ----
    property real pointerX: 0
    property real pointerY: 0
    property bool pointerActive: false
    property real targetPx: 0
    property real targetPy: 0

    // 远景（壁纸/底波）：最沉稳
    property real pxBg: cleanMode || dismissing ? 0 : targetPx
    property real pyBg: cleanMode || dismissing ? 0 : targetPy
    Behavior on pxBg { NumberAnimation { duration: Math.max(1, Math.round(520 * (Size.anim.durNormal > 0 ? 1 : 0))); easing.type: Easing.OutCubic } }
    Behavior on pyBg { NumberAnimation { duration: Math.max(1, Math.round(520 * (Size.anim.durNormal > 0 ? 1 : 0))); easing.type: Easing.OutCubic } }

    // 中景（时钟标题）：适中
    property real pxTitle: cleanMode || dismissing ? 0 : targetPx
    property real pyTitle: cleanMode || dismissing ? 0 : targetPy
    Behavior on pxTitle { NumberAnimation { duration: Math.max(1, Math.round(360 * (Size.anim.durNormal > 0 ? 1 : 0))); easing.type: Easing.OutCubic } }
    Behavior on pyTitle { NumberAnimation { duration: Math.max(1, Math.round(360 * (Size.anim.durNormal > 0 ? 1 : 0))); easing.type: Easing.OutCubic } }

    // 近景（语录与密码玻璃卡）：最灵动跟手
    property real pxCard: cleanMode || dismissing ? 0 : targetPx
    property real pyCard: cleanMode || dismissing ? 0 : targetPy
    Behavior on pxCard { NumberAnimation { duration: Math.max(1, Math.round(220 * (Size.anim.durNormal > 0 ? 1 : 0))); easing.type: Easing.OutCubic } }
    Behavior on pyCard { NumberAnimation { duration: Math.max(1, Math.round(220 * (Size.anim.durNormal > 0 ? 1 : 0))); easing.type: Easing.OutCubic } }

    // 供 LockSurface 消费的远景视差量
    readonly property real parallaxBgX: pxBg
    readonly property real parallaxBgY: pyBg

    // ---- 派生时间 / 节假日 / 计数 ----
    readonly property string timeStr: Qt.formatDateTime(Time.rawDate, "HH:mm")
    readonly property string dateStr: {
        void Time.rawDate
        const d = Time.rawDate
        return Qt.formatDateTime(d, "dddd") + " · "
            + (d.getMonth() + 1) + "月" + d.getDate() + "日"
    }
    readonly property string holidayLine: {
        const lunar = Calendar.todayLunar || ""
        const h = Calendar.nextHoliday
        let extra = ""
        if (h && h.name) {
            extra = h.daysAway <= 0
                ? (h.name + "中")
                : (h.name + "还有 " + h.daysAway + " 天")
        }
        if (lunar.length > 0 && extra.length > 0)
            return "农历" + lunar + " · " + extra
        if (lunar.length > 0)
            return "农历" + lunar
        return extra
    }
    readonly property int openTodoCount: {
        void Todo.revision
        const src = Todo.items || []
        let n = 0
        for (let i = 0; i < src.length; i++) {
            if (src[i] && !src[i].done)
                n++
        }
        return n
    }

    // ---- 对 LockSurface 的公开面 ----
    function focusInput() { heroCard.forceFocus() }
    function clearInput() { heroCard.clear() }
    function passwordText() { return heroCard.text() }
    function shakePassword() { heroCard.shake() }

    function toggleTab(idx) {
        if (cleanMode)
            cleanMode = false
        activeTab = (activeTab === idx) ? -1 : idx
    }

    function cycleTab(reverse) {
        if (cleanMode)
            cleanMode = false
        if (activeTab < 0) {
            activeTab = reverse ? 3 : 0
        } else {
            activeTab = (activeTab + (reverse ? 3 : 1)) % 4
        }
    }

    function handleEscape() {
        if (activeTab >= 0) {
            activeTab = -1
        } else if (cleanMode) {
            cleanMode = false
        } else {
            heroCard.clear()
        }
        focusInput()
    }

    // 全局被动指针观测：不拦截子组件任何点击与悬停
    HoverHandler {
        id: stageHover
        acceptedDevices: PointerDevice.Mouse
        onPointChanged: {
            if (!hovered || root.width <= 0 || root.height <= 0)
                return
            const pos = point.position
            root.pointerX = pos.x
            root.pointerY = pos.y
            root.pointerActive = true
            root.targetPx = Math.max(-1, Math.min(1, (pos.x / root.width - 0.5) * 2))
            root.targetPy = Math.max(-1, Math.min(1, (pos.y / root.height - 0.5) * 2))
            root._pingActivity(true)
        }
        onHoveredChanged: {
            if (!hovered) {
                root.pointerActive = false
                root.targetPx = 0
                root.targetPy = 0
            }
        }
    }

    // 空白壁纸点击热区：抽屉展开时先收抽屉，否则切换纯净鉴赏模式
    MouseArea {
        anchors.fill: parent
        z: 0
        cursorShape: root.cleanMode ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: {
            if (root.dismissing)
                return
            root._pingActivity(false)
            if (root.activeTab >= 0) {
                root.activeTab = -1
                root.focusInput()
                return
            }
            root.cleanMode = !root.cleanMode
            root.focusInput()
        }
    }

    // ---- 1. 樱雪流萤氛围层（错峰延迟挂载，揭幕后轻柔淡入） ----
    Loader {
        id: atmoLoader
        anchors.fill: parent
        z: 1
        active: root.ambientReady && !root.dismissing
        opacity: status === Loader.Ready ? 1.0 : 0.0
        Behavior on opacity { Anim { type: Anim.EffectsSlow } }
        sourceComponent: LockAtmosphere {
            theme: root.theme
            active: !root.dismissing
            parallaxX: root.pxBg
            parallaxY: root.pyBg
        }
    }

    // ---- 2. 底部有机音频波浪（错峰延迟挂载；播放中 Cava 实时流光浪 / 静息夜航慢波浪） ----
    Loader {
        id: waveLoader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: root.compact ? 86 : 118
        z: 2
        active: root.ambientReady && !root.dismissing
        opacity: status === Loader.Ready ? 1.0 : 0.0
        Behavior on opacity { Anim { type: Anim.EffectsSlow } }
        sourceComponent: LockAudioWave {
            theme: root.theme
            hasMedia: Media.hasActive
            playing: Media.playing
            dismissing: root.dismissing
            cleanMode: root.cleanMode
            compact: root.compact
            parallaxX: root.pxBg
        }
    }

    // ---- 3. 中央沉浸舞台（中景时钟 + 近景语录密码玻璃卡；顶部抽屉浮层展开时不挤压位移） ----
    Item {
        id: centerStage
        anchors.centerIn: parent
        anchors.verticalCenterOffset: root.compact ? -14 : -26
        width: Math.min(root.narrow ? 480 : 580, root.width - (root.narrow ? 32 : 64))
        height: centerCol.implicitHeight
        z: 4

        opacity: root.cleanMode ? 0.0 : 1.0
        visible: opacity > 0.01 || root.cleanMode

        Behavior on opacity { Anim { type: Anim.EffectsSlow } }

        transform: Translate {
            y: root.cleanMode ? 16 : 0
            Behavior on y { Anim { type: Anim.SpatialFast } }
        }

        Column {
            id: centerCol
            width: parent.width
            spacing: root.compact ? Size.spacing.lg : Math.round(Math.min(44, Math.max(24, root.height * 0.042)))

            // 中景平面：大时钟与诗意日期（沉稳微移）
            LockClockStage {
                anchors.horizontalCenter: parent.horizontalCenter
                theme: root.theme
                timeStr: root.timeStr
                dateStr: root.dateStr
                holidayLine: root.holidayLine
                compact: root.compact
                narrow: root.narrow
                cleanMode: root.cleanMode
                dismissing: root.dismissing
                onFocusWanted: root.focusInput()

                transform: Translate {
                    x: root.pxTitle * 8
                    y: root.pyTitle * 5
                }
            }

            // 近景平面：追光深玻璃卡（Hitokoto 打字机 + 密码输入，位移更灵动）
            LockHeroCard {
                id: heroCard
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(root.narrow ? 440 : 540, centerCol.width)
                theme: root.theme
                failed: root.failed
                unlocking: root.unlocking
                dismissing: root.dismissing
                cleanMode: root.cleanMode
                compact: root.compact
                narrow: root.narrow
                stageItem: root
                pointerX: root.pointerX
                pointerY: root.pointerY
                pointerActive: root.pointerActive

                onSubmit: root.submit()
                onEscapeRequested: root.handleEscape()
                onTabCycleRequested: (rev) => root.cycleTab(rev)
                onQuickTabRequested: (idx) => root.toggleTab(idx)
                onWakeRequested: {
                    root._pingActivity(false)
                    if (root.cleanMode)
                        root.cleanMode = false
                }
                onTypingStarted: root.preludeSkipRequested()
                onUserActivity: root._pingActivity(false)

                transform: Translate {
                    x: root.pxCard * 18
                    y: root.pyCard * 10
                }
            }
        }
    }

    // ---- 4. 顶部三胶囊交互顶栏 ----
    LockTopBar {
        id: topBar
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: root.compact ? 14 : 22
        anchors.leftMargin: root.narrow ? 16 : 28
        anchors.rightMargin: root.narrow ? 16 : 28
        z: 12

        theme: root.theme
        activeTab: root.activeTab
        screenName: root.screenName
        multiMonitor: root.multiMonitor
        cleanMode: root.cleanMode
        unreadNotifs: Notification.count
        openTodoCount: root.openTodoCount
        mediaPlaying: Media.hasActive && Media.playing

        opacity: root.cleanMode ? 0.0 : 1.0
        enabled: !root.cleanMode && !root.dismissing
        Behavior on opacity { Anim { type: Anim.EffectsSlow } }

        transform: Translate {
            y: root.cleanMode ? -14 : 0
            Behavior on y { Anim { type: Anim.SpatialFast } }
        }

        onTabToggled: (idx) => {
            root._pingActivity(false)
            root.toggleTab(idx)
        }
        onCleanModeToggled: {
            root._pingActivity(false)
            root.activeTab = -1
            root.cleanMode = true
            root.focusInput()
        }
        onFocusWanted: {
            root._pingActivity(false)
            root.focusInput()
        }
    }

    // ---- 5. 顶部 Tab 下滑速览抽屉（单 Loader 按需实例化） ----
    LockTopDrawer {
        id: topDrawer
        anchors.top: topBar.bottom
        anchors.topMargin: Size.spacing.md
        anchors.horizontalCenter: parent.horizontalCenter
        z: 20

        theme: root.theme
        activeTab: root.cleanMode ? -1 : root.activeTab
        screenName: root.screenName
        narrow: root.narrow
        maxHeight: Math.max(220, root.height - 130)

        onCloseRequested: {
            root.activeTab = -1
            root.focusInput()
        }
        onFocusWanted: root.focusInput()
    }

    // ---- 纯净模式微提示（底部极淡，不打扰壁纸欣赏） ----
    Text {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Size.spacing.lg
        z: 5
        text: "点击任意处或直接输入密码以唤醒"
        color: root.theme.inkFaint
        font.family: Size.fontSans
        font.pixelSize: Size.fontSize.labelMedium
        font.letterSpacing: 1.4
        opacity: root.cleanMode ? 0.72 : 0.0
        visible: opacity > 0.01
        Behavior on opacity { Anim { type: Anim.EffectsSlow } }
    }

    // 纯净模式全屏唤醒层：置于最顶层避免隐藏态子组件吞掉点击；键盘焦点仍留给密码框
    MouseArea {
        anchors.fill: parent
        z: 30
        visible: root.cleanMode
        enabled: root.cleanMode
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (root.dismissing)
                return
            root._pingActivity(false)
            root.cleanMode = false
            root.focusInput()
        }
    }

    Component.onCompleted: {
        Notification.hydrate()
        Qt.callLater(() => Notification.refresh())
        heroCard.forceFocus()
    }

    Component.onDestruction: {
        if (!Notification.uiActive)
            Notification.release()
    }
}
