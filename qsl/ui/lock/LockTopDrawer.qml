// LockTopDrawer — 顶部可交互 Tab 速览抽屉（单 Loader 按需挂载，关即销毁）
//
// 性能策略：
//   · 仅当 open === true 时实例化当前 Tab 组件，避免 4 页常驻内存或持续订阅后端
//   · 尺寸一步到位配合透明度与微位移入场，不串联外框重排动画（借鉴 HubContent 经验）
//   · 顶部自带柔和渐变发丝线与收起钮，所有操作完成后透传 focusWanted 归还密码框焦点

import QtQuick
import qs.data.state

Item {
    id: root

    required property var theme
    // -1 = 关闭；0=媒体, 1=消息, 2=速览, 3=系统
    property int activeTab: -1
    property string screenName: ""
    property bool narrow: false
    property real maxHeight: 420

    signal closeRequested()
    signal focusWanted()

    readonly property bool open: activeTab >= 0

    // 记录最后一次有效下标，收起淡出期间保留画面避免瞬间变空闪烁
    property int _shownTab: 0
    onActiveTabChanged: {
        if (activeTab >= 0) {
            closeUnloadTimer.stop()
            _shownTab = activeTab
            _loaderMounted = true
        } else {
            closeUnloadTimer.restart()
        }
    }

    property bool _loaderMounted: false

    Timer {
        id: closeUnloadTimer
        interval: Math.max(40, Size.anim.durFx + 40)
        repeat: false
        onTriggered: {
            if (!root.open)
                root._loaderMounted = false
        }
    }

    readonly property int desiredWidth: {
        switch (_shownTab) {
        case 0: return 680
        case 1: return 500
        case 2: return 640
        case 3: return 580
        default: return 560
        }
    }

    width: Math.min(desiredWidth, Math.max(300, parent ? parent.width - 32 : 560))
    height: open ? Math.min(maxHeight, Math.max(140, drawerBody.implicitHeight + Size.spacing.lg * 2)) : 0
    visible: _loaderMounted || open
    opacity: open ? 1.0 : 0.0
    Behavior on opacity { Anim { type: Anim.Effects } }

    transform: Translate {
        y: root.open ? 0 : -14
        Behavior on y { Anim { type: Anim.SpatialFast } }
    }

    Rectangle {
        id: shell
        anchors.fill: parent
        radius: Size.rounding.xl
        color: root.theme.glassBgStrong
        border.width: 1
        border.color: root.theme.glassBorder
        clip: true

        // 顶部柔和主题色发丝高光
        Rectangle {
            anchors.top: parent.top
            anchors.topMargin: 1
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width * 0.56
            height: 1
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0) }
                GradientStop { position: 0.35; color: ThemeColors.withAlpha(root.theme.accentBright, 0.72) }
                GradientStop { position: 0.65; color: ThemeColors.withAlpha(root.theme.accentSecondaryBright, 0.62) }
                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
            }
        }

        // 单 Loader 懒加载：仅挂载当前 Tab
        Item {
            id: drawerBody
            anchors.fill: parent
            anchors.margins: Size.spacing.lg
            implicitHeight: tabLoader.item ? tabLoader.item.implicitHeight : 220

            Loader {
                id: tabLoader
                anchors.fill: parent
                active: root._loaderMounted
                sourceComponent: {
                    switch (root._shownTab) {
                    case 0: return mediaComp
                    case 1: return notifComp
                    case 2: return todayComp
                    case 3: return systemComp
                    default: return null
                    }
                }
            }
        }
    }

    Component {
        id: mediaComp
        LockTabMedia {
            theme: root.theme
            narrow: root.width < 560
            onFocusWanted: root.focusWanted()
        }
    }

    Component {
        id: notifComp
        LockTabNotif {
            theme: root.theme
            onFocusWanted: root.focusWanted()
        }
    }

    Component {
        id: todayComp
        LockTabToday {
            theme: root.theme
            narrow: root.width < 560
            onFocusWanted: root.focusWanted()
        }
    }

    Component {
        id: systemComp
        LockTabSystem {
            theme: root.theme
            screenName: root.screenName
            narrow: root.width < 520
            onFocusWanted: root.focusWanted()
        }
    }
}
