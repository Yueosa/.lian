// LockSurface — 每屏一个（N 屏通用抽象）；鉴权走共享 LockContext
// 背景：优先使用本屏在 lianwall 上的专属壁纸预览，缺省回退全局 Wallpaper.preview/current
// 交互：仅 activeScreen（单屏 N=1 恒为真）挂载完整 LockContent（密码/媒体/Cava）；
//       其余 N-1 块屏仅展示对应壁纸与极简居中大钟，点选或鼠标激活即可接管输入焦点。
// 动画：显式 ParallelAnimation；关锁随 surface 销毁
// 性能：Image async + sourceSize≈960 + cache:false；无 GraphicalEffects

import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.data.state
import qs.data.service

WlSessionLockSurface {
    id: root

    required property WlSessionLock lock
    required property var context

    // 底色透明：进入时桌面短暂可见（锁屏"盖上来"），退出时随整体淡出露出桌面
    color: "transparent"

    readonly property bool exiting: !!(context && context.dismissing)
    readonly property string screenName: screen ? String(screen.name || "") : ""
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

    property real scrimOpacity: 0
    property real chromeOpacity: 0
    property real chromeY: 48
    property real wpOpacity: 0

    function tryUnlock() {
        if (root.exiting || !contentLoader.item)
            return
        root.context.tryUnlock(contentLoader.item.passwordText())
    }

    function playEnter() {
        exitAnim.stop()
        enterAnim.restart()
    }

    function playExit() {
        enterAnim.stop()
        exitAnim.restart()
    }

    onExitingChanged: {
        if (exiting)
            playExit()
    }

    onScreenWallpaperUrlChanged: {
        if (screenWallpaperUrl.length > 0)
            wpImage.fallbackStage = 0
    }

    ParallelAnimation {
        id: enterAnim
        Anim {
            target: stage; property: "opacity"; to: 1
            type: Anim.Effects
        }
        Anim {
            target: stage; property: "scale"; to: 1
            type: Anim.Spatial
        }
        Anim {
            target: root; property: "wpOpacity"; to: 1
            type: Anim.EffectsSlow
        }
        Anim {
            target: root; property: "scrimOpacity"; to: 0.55
            type: Anim.EffectsSlow
        }
        Anim {
            target: root; property: "chromeOpacity"; to: 1
            type: Anim.EffectsSlow
        }
        Anim {
            target: root; property: "chromeY"; to: 0
            type: Anim.Spatial
        }
    }

    ParallelAnimation {
        id: exitAnim
        Anim {
            target: stage; property: "opacity"; to: 0
            type: Anim.Exit
        }
        Anim {
            target: stage; property: "scale"; to: 0.97
            type: Anim.Exit
        }
    }

    // 舞台：所有内容包一层，进入/退出整体做透明度与缩放
    Item {
        id: stage
        anchors.fill: parent
        opacity: 0
        scale: 1.06

        // 降采样壁纸：优先本屏专属预览，避免竖屏强行裁主屏横图
        Image {
            id: wpImage
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            mipmap: false
            opacity: root.wpOpacity
            sourceSize.width: 960
            property int fallbackStage: 0
            source: {
                if (fallbackStage <= 0 && root.screenWallpaperUrl.length > 0)
                    return root.screenWallpaperUrl
                if (fallbackStage <= 1)
                    return Wallpaper.preview
                if (fallbackStage === 2)
                    return Wallpaper.current
                return ""
            }
            onStatusChanged: {
                if (status === Image.Error && fallbackStage < 3)
                    fallbackStage += 1
            }
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, root.scrimOpacity)
        }

        MouseArea {
            anchors.fill: parent
            z: 0
            // 副屏监听悬停移入：鼠标滑到哪块屏就自动把密码输入与交互迁过去，无需多点一下
            hoverEnabled: !root.isInteractive
            onEntered: {
                if (!root.exiting && !root.isInteractive && root.context && root.screenName.length > 0)
                    root.context.activeScreen = root.screenName
            }
            onClicked: {
                if (root.exiting)
                    return
                if (!root.isInteractive && root.context && root.screenName.length > 0) {
                    root.context.activeScreen = root.screenName
                    return
                }
                if (contentLoader.item)
                    contentLoader.item.focusInput()
            }
        }

        // 交互屏：挂载完整锁屏 UI（密码 + 媒体 + Cava + 通知 + 待办）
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
                opacity: root.chromeOpacity
                transform: Translate { y: root.chromeY }
                unlocking: root.context.unlockInProgress
                failed: root.context.showFailure
                dismissing: root.exiting

                onSubmit: root.tryUnlock()
            }
        }

        // 其余 N-1 块副屏：零 Cava、零焦点争抢，仅展示极简居中大钟与屏幕名
        Column {
            anchors.centerIn: parent
            spacing: Size.spacing.sm
            visible: !root.isInteractive
            opacity: root.chromeOpacity
            transform: Translate { y: root.chromeY }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Qt.formatDateTime(Time.rawDate, "HH:mm")
                color: Qt.rgba(1, 1, 1, 0.94)
                font.family: Size.fontMono
                font.pixelSize: Size.fontSize.displayHero
                font.weight: Font.ExtraLight
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: {
                    void Time.rawDate
                    const d = Time.rawDate
                    return Qt.formatDateTime(d, "dddd") + " · "
                        + (d.getMonth() + 1) + "月" + d.getDate() + "日"
                }
                color: Qt.rgba(1, 1, 1, 0.65)
                font.family: Size.fontDisplay
                font.pixelSize: Size.fontSize.titleLarge
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                topPadding: Size.spacing.md
                text: root.screenName.length > 0
                    ? (root.screenName + " · 点击移入解锁")
                    : "点击移入解锁"
                color: Qt.rgba(1, 1, 1, 0.38)
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.bodyMedium
            }
        }
    }

    Connections {
        target: root.context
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
        wpImage.source = ""
    }
}
