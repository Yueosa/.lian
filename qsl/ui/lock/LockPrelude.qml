// LockPrelude — YukiLog「夜航启幕」同源超轻过渡幕布
//
// 职责：
//   · 按下 SUPER+L 第 0 帧立刻满屏落幕，0 复杂 Shader / 0 图片 / 0 Shape，保证 1ms 级首帧
//   · 柔和遮挡背后异步壁纸解码与组件冷启尖峰，按最小时长完整呈现星轨微标与流光条，保留时钟无跳变衔接
//   · 壁纸就绪且满足最小时长后（或点击/开始输入密码即时跳过），以 420ms 轻放大淡出揭幕，随后自动卸载全部内部动画（0 CPU）

import QtQuick
import qs.data.state
import qs.data.service

Item {
    id: root

    required property var theme
    property bool revealed: false

    // 揭幕完全淡出后置为不可见并彻底停掉所有循环动画
    property bool dismissed: false
    property bool entered: false

    signal skipRequested()

    visible: !dismissed
    opacity: revealed ? 0.0 : 1.0
    scale: revealed ? 1.035 : 1.0

    Behavior on opacity {
        NumberAnimation {
            duration: Size.anim.durNormal > 0 ? 420 : 1
            easing.type: Easing.OutCubic
        }
    }
    Behavior on scale {
        NumberAnimation {
            duration: Size.anim.durNormal > 0 ? 440 : 1
            easing.type: Easing.OutCubic
        }
    }

    onRevealedChanged: {
        if (revealed)
            dismissAfterFade.restart()
    }

    Component.onCompleted: {
        Qt.callLater(() => { root.entered = true })
    }

    Timer {
        id: dismissAfterFade
        interval: Size.anim.durNormal > 0 ? 460 : 10
        repeat: false
        onTriggered: {
            if (root.revealed)
                root.dismissed = true
        }
    }

    // 点击幕布可即时跳过最小时长进入锁屏（复刻 YukiLog prelude.js）
    MouseArea {
        anchors.fill: parent
        z: 10
        enabled: !root.revealed && !root.dismissed
        cursorShape: Qt.PointingHandCursor
        onClicked: root.skipRequested()
    }

    // 深夜微染底幕
    Rectangle {
        anchors.fill: parent
        color: root.theme.scrimEdge
    }

    // 柔光双星光晕（复刻 YukiLog prelude.css .orb-blue / .orb-pink，零 Shader）
    Item {
        anchors.fill: parent
        clip: true

        Item {
            x: parent.width * 0.24
            y: parent.height * 0.26
            Rectangle {
                width: Math.min(parent.parent.width * 0.56, 520)
                height: width
                x: -width * 0.5
                y: -height * 0.5
                radius: width * 0.5
                color: ThemeColors.withAlpha(root.theme.accent, 0.11)
            }
            Rectangle {
                width: Math.min(parent.parent.width * 0.34, 300)
                height: width
                x: -width * 0.5
                y: -height * 0.5
                radius: width * 0.5
                color: ThemeColors.withAlpha(root.theme.accentBright, 0.09)
            }
        }

        Item {
            x: parent.width * 0.76
            y: parent.height * 0.74
            Rectangle {
                width: Math.min(parent.parent.width * 0.52, 480)
                height: width
                x: -width * 0.5
                y: -height * 0.5
                radius: width * 0.5
                color: ThemeColors.withAlpha(root.theme.accentSecondary, 0.11)
            }
            Rectangle {
                width: Math.min(parent.parent.width * 0.30, 270)
                height: width
                x: -width * 0.5
                y: -height * 0.5
                radius: width * 0.5
                color: ThemeColors.withAlpha(root.theme.accentSecondaryBright, 0.08)
            }
        }
    }

    // 中央星轨微标 + 无缝时钟预告 + 流光细条
    Column {
        anchors.centerIn: parent
        spacing: Size.spacing.md

        Item {
            anchors.horizontalCenter: parent.horizontalCenter
            width: 56
            height: 56
            opacity: root.entered ? 1.0 : 0.0
            scale: root.entered ? 1.0 : 0.82
            Behavior on opacity {
                NumberAnimation { duration: Size.anim.durNormal > 0 ? 380 : 1; easing.type: Easing.OutCubic }
            }
            Behavior on scale {
                NumberAnimation { duration: Size.anim.durNormal > 0 ? 440 : 1; easing.type: Easing.OutCubic }
            }

            Rectangle {
                anchors.fill: parent
                radius: Size.rounding.full
                color: "transparent"
                border.width: 1
                border.color: ThemeColors.withAlpha(root.theme.accent, 0.38)
            }

            Rectangle {
                anchors.centerIn: parent
                width: 40
                height: 40
                radius: Size.rounding.full
                color: "transparent"
                border.width: 1
                border.color: ThemeColors.withAlpha(root.theme.accentSecondary, 0.36)
            }

            Text {
                anchors.centerIn: parent
                text: "✦"
                color: root.theme.accentBright
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.headlineSmall

                RotationAnimation on rotation {
                    running: !root.dismissed && Size.anim.durNormal > 0
                    from: 0
                    to: 360
                    duration: 10000
                    loops: Animation.Infinite
                }
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatDateTime(Time.rawDate, "HH:mm")
            color: root.theme.ink
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.headlineLarge
            font.weight: Font.Bold
            font.letterSpacing: 3.0
            opacity: root.entered ? 1.0 : 0.0
            transform: Translate {
                y: root.entered ? 0 : 10
                Behavior on y {
                    NumberAnimation { duration: Size.anim.durNormal > 0 ? 420 : 1; easing.type: Easing.OutCubic }
                }
            }
            Behavior on opacity {
                NumberAnimation { duration: Size.anim.durNormal > 0 ? 420 : 1; easing.type: Easing.OutCubic }
            }
        }

        // 细流光进度条（YukiLog prelude.css .bar 同款）
        Rectangle {
            id: barTrack
            anchors.horizontalCenter: parent.horizontalCenter
            width: 148
            height: 2.5
            radius: Size.rounding.full
            color: Qt.rgba(1, 1, 1, 0.12)
            clip: true

            Rectangle {
                id: sweep
                width: barTrack.width * 0.46
                height: parent.height
                radius: Size.rounding.full
                x: -width
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0) }
                    GradientStop { position: 0.35; color: root.theme.accentBright }
                    GradientStop { position: 0.70; color: root.theme.accentSecondaryBright }
                    GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
                }

                NumberAnimation on x {
                    running: !root.dismissed && Size.anim.durNormal > 0
                    from: -sweep.width
                    to: barTrack.width + sweep.width * 0.2
                    duration: 1050
                    easing.type: Easing.InOutQuad
                    loops: Animation.Infinite
                }
            }
        }
    }
}
