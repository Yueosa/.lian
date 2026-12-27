// LockTopBar — 顶部三胶囊交互顶栏（复刻 YukiLog .nav-bar 浮动三胶囊 + 弹簧滑块基因）
//
// 结构：
//   左胶囊：圆形渐变环头像 + 时段问候 / 用户名 + 多屏输出标（窄屏自动收敛为纯头像）
//   中胶囊：4 个交互 Tab（媒体 / 消息 / 速览 / 系统）+ 弹簧滑动胶囊指示器 + 实时微标
//   右按钮：纯净壁纸鉴赏模式切换圆钮
//
// 响应式：
//   · >= 1040px：三区完整展示
//   · 700..1039px：左胶囊收敛为纯头像
//   · < 700px（竖屏/小屏）：Tab 隐藏文字仅留图标+微标，确保永不溢出或折行

import QtQuick
import Qt5Compat.GraphicalEffects
import Quickshell
import qs.data.state
import qs.data.service

Item {
    id: root

    required property var theme
    // -1 = 全部收起；0=媒体, 1=消息, 2=速览, 3=系统
    property int activeTab: -1
    property string screenName: ""
    property bool multiMonitor: false
    property bool cleanMode: false
    property int unreadNotifs: 0
    property int openTodoCount: 0
    property bool mediaPlaying: false

    signal tabToggled(int tabIndex)
    signal cleanModeToggled()
    signal focusWanted()

    readonly property bool ultraNarrow: width < 680
    readonly property bool compactSides: width < 1040
    readonly property string userName: Quickshell.env("USER") || "User"
    readonly property string avatarLetter: userName.length > 0 ? userName.charAt(0).toUpperCase() : "U"
    readonly property string greetText: {
        const d = Time.rawDate
        const hr = d ? d.getHours() : 12
        if (hr < 5) return "夜深了"
        if (hr < 9) return "早安"
        if (hr < 12) return "上午好"
        if (hr < 14) return "午安"
        if (hr < 18) return "下午好"
        if (hr < 22) return "晚上好"
        return "夜安"
    }

    height: 46

    // ---- 左胶囊：身份与屏幕标 ----
    Rectangle {
        id: leftPill
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        visible: !root.ultraNarrow
        height: 44
        width: leftRow.implicitWidth + (root.compactSides ? 12 : 20)
        radius: Size.rounding.full
        color: root.theme.glassBgSoft
        border.width: 1
        border.color: leftMa.containsMouse ? root.theme.glassBorderHover : root.theme.glassBorder
        Behavior on border.color { CAnim {} }

        Row {
            id: leftRow
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 6
            spacing: Size.spacing.sm

            // 渐变头像环（YukiLog admin/app.css .login-avatar-ring 同源）
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 32
                height: 32
                radius: Size.rounding.full
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: root.theme.accent }
                    GradientStop { position: 1.0; color: root.theme.accentSecondary }
                }

                Item {
                    anchors.centerIn: parent
                    width: 28
                    height: 28

                    Rectangle {
                        anchors.fill: parent
                        radius: Size.rounding.full
                        color: root.theme.glassBgStrong

                        Text {
                            anchors.centerIn: parent
                            visible: avatarImg.status !== Image.Ready
                            text: root.avatarLetter
                            color: root.theme.ink
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelLarge
                            font.weight: Font.Bold
                        }
                    }

                    Image {
                        id: avatarImg
                        anchors.fill: parent
                        source: Avatar.source
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        smooth: true
                        sourceSize: Qt.size(64, 64)
                        visible: false
                    }

                    Rectangle {
                        id: avatarMask
                        anchors.fill: parent
                        radius: Size.rounding.full
                        visible: false
                    }

                    OpacityMask {
                        anchors.fill: parent
                        source: avatarImg
                        maskSource: avatarMask
                        visible: avatarImg.status === Image.Ready
                    }
                }
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                visible: !root.compactSides
                spacing: 1

                Row {
                    spacing: Size.spacing.xs
                    Text {
                        text: root.greetText + "，" + root.userName
                        color: root.theme.ink
                        font.family: Size.fontSans
                        font.pixelSize: Size.fontSize.labelLarge
                        font.weight: Font.DemiBold
                    }
                    Rectangle {
                        visible: root.multiMonitor && root.screenName.length > 0
                        anchors.verticalCenter: parent.verticalCenter
                        height: 16
                        width: scrLabel.implicitWidth + 10
                        radius: Size.rounding.full
                        color: ThemeColors.withAlpha(root.theme.accent, 0.22)
                        Text {
                            id: scrLabel
                            anchors.centerIn: parent
                            text: root.screenName
                            color: root.theme.accentBright
                            font.family: Size.fontMono
                            font.pixelSize: Size.fontSize.labelSmall
                        }
                    }
                }
            }
        }

        MouseArea {
            id: leftMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.focusWanted()
        }
    }

    // ---- 中胶囊：四项可交互 Tab + 弹簧滑块指示器 ----
    Rectangle {
        id: centerPill
        anchors.centerIn: parent
        height: 46
        width: tabRow.implicitWidth + 12
        radius: Size.rounding.full
        color: root.theme.glassBg
        border.width: 1
        border.color: root.activeTab >= 0 ? root.theme.glassBorderHover : root.theme.glassBorder
        Behavior on border.color { CAnim {} }

        // 弹簧滑动胶囊指示器（YukiLog .yk-pill-thumb 同源）
        Rectangle {
            id: pillThumb
            readonly property Item activeItem: (root.activeTab >= 0 && root.activeTab < tabRepeater.count)
                ? tabRepeater.itemAt(root.activeTab)
                : null

            y: 5
            height: centerPill.height - 10
            radius: Size.rounding.full
            x: activeItem ? (tabRow.x + activeItem.x) : centerPill.width * 0.5
            width: activeItem ? activeItem.width : 0
            opacity: activeItem ? 1.0 : 0.0

            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: ThemeColors.withAlpha(root.theme.accent, 0.38) }
                GradientStop { position: 1.0; color: ThemeColors.withAlpha(root.theme.accentSecondary, 0.34) }
            }
            border.width: 1
            border.color: ThemeColors.withAlpha(root.theme.accentBright, 0.45)

            Behavior on x { Anim { type: Anim.SpatialFast } }
            Behavior on width { Anim { type: Anim.SpatialFast } }
            Behavior on opacity { Anim { type: Anim.Effects } }
        }

        Row {
            id: tabRow
            anchors.centerIn: parent
            spacing: 4

            readonly property var tabs: [
                { icon: "music_note", label: "媒体" },
                { icon: "notifications", label: "消息" },
                { icon: "event_note", label: "速览" },
                { icon: "monitoring", label: "系统" }
            ]

            Repeater {
                id: tabRepeater
                model: tabRow.tabs

                delegate: Item {
                    id: tabBtn
                    required property var modelData
                    required property int index

                    readonly property bool isActive: root.activeTab === index
                    readonly property bool showMediaDot: index === 0 && root.mediaPlaying
                    readonly property int badgeCount: index === 1 ? root.unreadNotifs : 0
                    readonly property bool showTodoDot: index === 2 && root.openTodoCount > 0

                    height: 36
                    width: btnRow.implicitWidth + (root.ultraNarrow ? 22 : 28)

                    Rectangle {
                        anchors.fill: parent
                        radius: Size.rounding.full
                        color: (!tabBtn.isActive && tabMa.containsMouse)
                            ? root.theme.glassItemHover
                            : "transparent"
                        Behavior on color { CAnim {} }
                    }

                    Row {
                        id: btnRow
                        anchors.centerIn: parent
                        spacing: Size.spacing.xs

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: tabBtn.modelData.icon
                            font.family: Size.fontIcon
                            font.pixelSize: Size.iconSize.lg
                            color: tabBtn.isActive
                                ? root.theme.accentBright
                                : (tabMa.containsMouse ? root.theme.ink : root.theme.inkDim)
                            Behavior on color { CAnim {} }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: !root.ultraNarrow
                            text: tabBtn.modelData.label
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelLarge
                            font.weight: tabBtn.isActive ? Font.DemiBold : Font.Medium
                            color: tabBtn.isActive
                                ? root.theme.ink
                                : (tabMa.containsMouse ? root.theme.ink : root.theme.inkDim)
                            Behavior on color { CAnim {} }
                        }

                        // 媒体播放中脉动点
                        Rectangle {
                            id: playDot
                            anchors.verticalCenter: parent.verticalCenter
                            visible: tabBtn.showMediaDot
                            width: 6
                            height: 6
                            radius: 3
                            color: root.theme.accentBright

                            SequentialAnimation on opacity {
                                running: playDot.visible && !root.cleanMode && Size.anim.durNormal > 0
                                loops: Animation.Infinite
                                NumberAnimation { from: 1.0; to: 0.3; duration: 900; easing.type: Easing.InOutSine }
                                NumberAnimation { from: 0.3; to: 1.0; duration: 900; easing.type: Easing.InOutSine }
                            }
                        }

                        // 消息未读计数胶囊
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: tabBtn.badgeCount > 0
                            height: 17
                            width: Math.max(17, notifBadgeTxt.implicitWidth + 8)
                            radius: Size.rounding.full
                            color: root.theme.accentSecondary

                            Text {
                                id: notifBadgeTxt
                                anchors.centerIn: parent
                                text: tabBtn.badgeCount > 99 ? "99+" : String(tabBtn.badgeCount)
                                color: root.theme.accentOnBright
                                font.family: Size.fontMono
                                font.pixelSize: Size.fontSize.labelSmall
                                font.weight: Font.Bold
                            }
                        }

                        // 速览待办微点
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            visible: tabBtn.showTodoDot && !tabBtn.isActive
                            width: 5
                            height: 5
                            radius: 2.5
                            color: root.theme.accent
                            opacity: 0.85
                        }
                    }

                    MouseArea {
                        id: tabMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.tabToggled(tabBtn.index)
                            root.focusWanted()
                        }
                    }
                }
            }
        }
    }

    // ---- 右侧：纯净壁纸鉴赏模式切换圆钮 ----
    Rectangle {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: 44
        height: 44
        radius: Size.rounding.full
        color: cleanMa.containsMouse ? root.theme.glassBg : root.theme.glassBgSoft
        border.width: 1
        border.color: cleanMa.containsMouse ? root.theme.glassBorderHover : root.theme.glassBorder
        Behavior on border.color { CAnim {} }

        Text {
            anchors.centerIn: parent
            text: "visibility_off"
            font.family: Size.fontIcon
            font.pixelSize: Size.iconSize.lg
            color: cleanMa.containsMouse ? root.theme.accentBright : root.theme.inkDim
            Behavior on color { CAnim {} }
        }

        MouseArea {
            id: cleanMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.cleanModeToggled()
        }
    }
}
