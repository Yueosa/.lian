// LockSurface — 每屏一个（N 屏通用抽象）；鉴权走共享 LockContext
//
// 背景：
//   · 交由 LockBackdrop 实现「智能混合动态背景」：
//     - 视频壁纸屏（交互屏）：高清单帧 0ms 垫底 + QtMultimedia 原片静音硬解循环 + 60s 空闲自动定格
//     - 静态壁纸屏（交互屏）：同方向高清原图 1400ms 电影级交叉轮播 + Ken Burns 往复呼吸
//     - 其余 N-1 块副屏：本屏高清原图/单帧静置（零视频解码器、零轮播、零常驻动画）
// 多屏：
//   · 仅 activeScreen（单屏 N=1 恒为真）挂载完整 LockContent（视差/粒子/打字机/顶栏/密码）；
//   · 鼠标移入或点击副屏瞬间无缝迁移交互态与动态背景。

import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.data.state
import qs.data.service

WlSessionLockSurface {
    id: root

    required property WlSessionLock lock
    required property var context

    color: "transparent"

    readonly property bool exiting: !!(context && context.dismissing)
    readonly property string screenName: screen ? String(screen.name || "") : ""
    readonly property bool multiMonitor: !!(Quickshell.screens && Quickshell.screens.length > 1)
    readonly property bool isInteractive: {
        const screens = Quickshell.screens
        if (!screens || screens.length <= 1)
            return true
        if (!context)
            return true
        const target = String(context.activeScreen || "")
        if (target.length > 0)
            return target === screenName
        const pref = String(Size.display.primaryMonitor || "")
        if (pref.length > 0)
            return screenName === pref
        return screen === screens[0]
    }

    readonly property string screenWallpaperUrl:
        Lianwall.lockPreviewFor(screenName)
    readonly property string screenVideoUrl:
        Lianwall.lockVideoFor(screenName)
    readonly property var screenSlideUrls:
        Lianwall.lockSlidesFor(screenName)

    LockPalette {
        id: lockTheme
    }

    property real chromeOpacity: 0
    property real chromeY: 18
    property real wpOpacity: 0
    // 分阶段丝滑启幕状态（避免首帧同时编译着色器/解码大图/起视频解码器导致掉帧）
    property bool _minHoldDone: false
    property bool revealed: false
    property bool ambientReady: false
    property bool videoGateOpen: false
    // 60 秒无键鼠活动自动定格视频/轮播省电，任意操作立刻恢复
    property bool idlePaused: false

    function _triggerReveal() {
        if (root.revealed || root.exiting)
            return
        root.revealed = true
        minHoldTimer.stop()
        maxHoldTimer.stop()
        revealAnim.restart()
        if (root.isInteractive) {
            ambientDelayTimer.restart()
            videoDelayTimer.restart()
        }
    }

    function _tryRevealIfReady() {
        if (root.revealed || root.exiting)
            return
        if (root._minHoldDone && backdrop.primaryReady)
            root._triggerReveal()
    }

    function noteActivity() {
        if (root.idlePaused)
            root.idlePaused = false
        if (root.isInteractive && !root.exiting)
            idleTimer.restart()
    }

    onIsInteractiveChanged: {
        if (isInteractive) {
            noteActivity()
            if (revealed) {
                preludeLoader._preludeFinished = true
                ambientDelayTimer.restart()
                videoDelayTimer.restart()
            }
        } else {
            idleTimer.stop()
            ambientDelayTimer.stop()
            videoDelayTimer.stop()
            ambientReady = false
            videoGateOpen = false
            idlePaused = false
        }
    }

    Timer {
        id: idleTimer
        interval: 60000
        repeat: false
        running: root.isInteractive && !root.exiting && !root.idlePaused
        onTriggered: root.idlePaused = true
    }

    // 过渡幕布时长策略（对齐 YukiLog「夜航启幕」节奏）：
    //   · preludeMinMs：保证星轨微标与流光条完整呈现、避免缓存命中时一闪而过
    //   · preludeMaxMs：极端慢盘/解码超时兜底上限
    //   · 点击幕布或直接开始键入密码可立即跳过并揭幕
    readonly property int preludeMinMs: Size.anim.durNormal > 0 ? 750 : 10
    readonly property int preludeMaxMs: Size.anim.durNormal > 0 ? 1600 : 60

    // 最短落幕防一闪而过；最长兜底防极端慢盘卡幕
    Timer {
        id: minHoldTimer
        interval: root.preludeMinMs
        repeat: false
        onTriggered: {
            root._minHoldDone = true
            root._tryRevealIfReady()
        }
    }

    Timer {
        id: maxHoldTimer
        interval: root.preludeMaxMs
        repeat: false
        onTriggered: root._triggerReveal()
    }

    // 揭幕开始后错峰 160ms 轻柔淡入樱雪流萤与底波，380ms（淡出尾声）启动视频硬解
    Timer {
        id: ambientDelayTimer
        interval: 160
        repeat: false
        onTriggered: {
            if (root.isInteractive && !root.exiting)
                root.ambientReady = true
        }
    }

    Timer {
        id: videoDelayTimer
        interval: 380
        repeat: false
        onTriggered: {
            if (root.isInteractive && !root.exiting)
                root.videoGateOpen = true
        }
    }

    // 交互屏远景视差（按屏尺寸封顶，数学保证外扩 1.06x 下任意分辨率绝不露黑边）
    readonly property real bgParallaxX: contentLoader.item
        ? (contentLoader.item.parallaxBgX * -Math.min(18, root.width * 0.011))
        : 0
    readonly property real bgParallaxY: contentLoader.item
        ? (contentLoader.item.parallaxBgY * -Math.min(12, root.height * 0.011))
        : 0

    function tryUnlock() {
        if (root.exiting || !contentLoader.item)
            return
        root.context.tryUnlock(contentLoader.item.passwordText())
    }

    function playEnter() {
        exitAnim.stop()
        enterAnim.restart()
        minHoldTimer.restart()
        maxHoldTimer.restart()
    }

    function playExit() {
        enterAnim.stop()
        revealAnim.stop()
        minHoldTimer.stop()
        maxHoldTimer.stop()
        ambientDelayTimer.stop()
        videoDelayTimer.stop()
        exitAnim.restart()
    }

    onExitingChanged: {
        if (exiting) {
            idleTimer.stop()
            playExit()
        }
    }

    // 首帧仅做极轻幕布入场（零重型组件竞争），壁纸就绪后再播 revealAnim
    ParallelAnimation {
        id: enterAnim
        Anim {
            target: stage; property: "opacity"; to: 1
            type: Anim.EffectsFast
        }
        Anim {
            target: root; property: "wpOpacity"; to: 1
            type: Anim.EffectsSlow
        }
    }

    ParallelAnimation {
        id: revealAnim
        Anim {
            target: root; property: "chromeOpacity"; to: 1
            type: Anim.EffectsSlow
        }
        Anim {
            target: root; property: "chromeY"; to: 0
            type: Anim.Enter
        }
    }

    ParallelAnimation {
        id: exitAnim
        Anim {
            target: stage; property: "opacity"; to: 0
            type: Anim.Exit
        }
        Anim {
            target: stage; property: "scale"; to: 0.98
            type: Anim.Exit
        }
    }

    // 舞台：整体负责入场/离场透明与微缩放
    Item {
        id: stage
        anchors.fill: parent
        opacity: 0
        scale: 1.0
        clip: true

        // ---- 远景智能混合动态背景（视频原片 / 静态轮播 + Ken Burns + 视差 + 暗角） ----
        LockBackdrop {
            id: backdrop
            anchors.fill: parent
            theme: lockTheme
            screenWallpaperUrl: root.screenWallpaperUrl
            videoUrl: root.screenVideoUrl
            slideUrls: root.screenSlideUrls
            isInteractive: root.isInteractive
            exiting: root.exiting
            idlePaused: root.idlePaused
            videoEnabled: root.videoGateOpen
            wpOpacity: root.wpOpacity
            parallaxX: root.bgParallaxX
            parallaxY: root.bgParallaxY
            onPrimaryReadyChanged: root._tryRevealIfReady()
        }

        // 副屏滑入/点击即无缝接管交互焦点（揭幕后再响应，避免幕布期间误切宿主屏）
        MouseArea {
            anchors.fill: parent
            z: 0
            enabled: !root.isInteractive && root.revealed
            hoverEnabled: !root.isInteractive && root.revealed
            cursorShape: Qt.PointingHandCursor
            onEntered: {
                if (!root.exiting && !root.isInteractive && root.context && root.screenName.length > 0)
                    root.context.activeScreen = root.screenName
            }
            onClicked: {
                if (!root.exiting && !root.isInteractive && root.context && root.screenName.length > 0)
                    root.context.activeScreen = root.screenName
            }
        }

        // ---- 交互屏：挂载完整沉浸锁屏 UI ----
        Loader {
            id: contentLoader
            anchors.fill: parent
            active: root.isInteractive
            visible: root.isInteractive
            onLoaded: {
                if (item)
                    Qt.callLater(() => item.focusInput())
            }
            sourceComponent: LockContent {
                theme: lockTheme
                screenName: root.screenName
                multiMonitor: root.multiMonitor
                opacity: root.chromeOpacity
                transform: Translate { y: root.chromeY }
                unlocking: root.context.unlockInProgress
                failed: root.context.showFailure
                dismissing: root.exiting
                ambientReady: root.ambientReady

                onSubmit: root.tryUnlock()
                onUserActivity: root.noteActivity()
                onPreludeSkipRequested: {
                    if (root.context)
                        root.context.skipPrelude()
                    else
                        root._triggerReveal()
                }
            }
        }

        // ---- 其余 N-1 块副屏：零粒子、零 Cava、零焦点争抢，同源夜航居中大钟 ----
        Column {
            id: secClockCol
            anchors.centerIn: parent
            spacing: Size.spacing.sm
            visible: !root.isInteractive
            opacity: root.chromeOpacity
            transform: Translate { y: root.chromeY }

            readonly property int secDigitPx: root.width < 1020
                ? Math.round(Size.fontSize.displayLarge * 1.25)
                : Math.round(Size.fontSize.displayLarge * 1.56)

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 4

                Text {
                    text: Qt.formatDateTime(Time.rawDate, "HH")
                    color: lockTheme.ink
                    font.family: Size.fontSans
                    font.pixelSize: secClockCol.secDigitPx
                    font.weight: Font.Bold
                    style: Text.Raised
                    styleColor: Qt.rgba(0, 0, 0, 0.36)
                }
                Text {
                    text: ":"
                    color: lockTheme.accentSecondary
                    font.family: Size.fontSans
                    font.pixelSize: secClockCol.secDigitPx
                    font.weight: Font.Bold
                    style: Text.Raised
                    styleColor: Qt.rgba(0, 0, 0, 0.36)
                }
                Text {
                    text: Qt.formatDateTime(Time.rawDate, "mm")
                    color: lockTheme.ink
                    font.family: Size.fontSans
                    font.pixelSize: secClockCol.secDigitPx
                    font.weight: Font.Bold
                    style: Text.Raised
                    styleColor: Qt.rgba(0, 0, 0, 0.36)
                }
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: {
                    void Time.rawDate
                    const d = Time.rawDate
                    return Qt.formatDateTime(d, "dddd") + " · "
                        + (d.getMonth() + 1) + "月" + d.getDate() + "日"
                }
                color: lockTheme.inkDim
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.titleMedium
                font.letterSpacing: 1.5
                style: Text.Raised
                styleColor: Qt.rgba(0, 0, 0, 0.35)
            }

            Item { width: 1; height: Size.spacing.sm }

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                height: 30
                width: hintTxt.implicitWidth + 28
                radius: Size.rounding.full
                color: lockTheme.glassBgSoft
                border.width: 1
                border.color: lockTheme.glassBorder

                Text {
                    id: hintTxt
                    anchors.centerIn: parent
                    text: root.screenName.length > 0
                        ? (root.screenName + " · 移入或点击解锁")
                        : "移入或点击解锁"
                    color: lockTheme.inkDim
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.labelMedium
                    font.letterSpacing: 0.8
                }
            }
        }

        // ---- YukiLog「夜航启幕」过渡幕布（全屏同步落幕；揭幕淡出后 Loader 自动销毁，0 残留） ----
        Loader {
            id: preludeLoader
            anchors.fill: parent
            z: 50
            active: !root.exiting && !_preludeFinished
            property bool _preludeFinished: false
            sourceComponent: LockPrelude {
                theme: lockTheme
                revealed: root.revealed
                onSkipRequested: {
                    if (root.context)
                        root.context.skipPrelude()
                    else
                        root._triggerReveal()
                }
                onDismissedChanged: {
                    if (dismissed)
                        preludeLoader._preludeFinished = true
                }
            }
        }
    }

    Connections {
        target: root.context
        function onPreludeSkipRequested() {
            root._triggerReveal()
        }
        function onUnlocked() {
            if (contentLoader.item)
                contentLoader.item.clearInput()
        }
        function onAuthFailed() {
            if (contentLoader.item) {
                contentLoader.item.clearInput()
                contentLoader.item.focusInput()
                contentLoader.item.shakePassword()
            }
        }
    }

    Component.onCompleted: {
        Qt.callLater(function () {
            root.playEnter()
            if (contentLoader.item)
                contentLoader.item.focusInput()
        })
    }

    Component.onDestruction: {
        idleTimer.stop()
        minHoldTimer.stop()
        maxHoldTimer.stop()
        ambientDelayTimer.stop()
        videoDelayTimer.stop()
    }
}
