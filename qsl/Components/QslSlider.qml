// QslSlider — 轻量滑条（学 clavis 主色填充，保留 VolBar 交互，无 Qt Controls.Slider）
// value 0..1；muted 时填充归零但仍可拖
// 性能：无 Timer；拖动只发 moved，由调用方写回服务

import QtQuick
import qs.data.state

Item {
    id: root

    property real value: 0
    property bool muted: false
    property bool enabled: true
    // 可选：轨内右侧 Material 图标名（空则不画）
    property string icon: ""
    signal moved(real v)

    height: 28
    implicitHeight: 28
    opacity: enabled ? 1 : 0.45

    readonly property real shown: muted ? 0 : Math.max(0, Math.min(1, value))

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: 8
        radius: height / 2
        color: ThemeColors.night.surfaceSlot
        border.width: 1
        border.color: ThemeColors.night.border

        Rectangle {
            height: parent.height
            width: parent.width * root.shown
            radius: parent.radius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: ThemeColors.primary }
                GradientStop { position: 1.0; color: ThemeColors.tertiary }
            }
        }
    }

    // 精致圆角拇指（主色描边 + 明亮核心）
    Rectangle {
        width: 6
        height: 20
        radius: 3
        color: ThemeColors.isLight ? ThemeColors.surfaceContainerLowest : ThemeColors.text
        border.width: 1.5
        border.color: ThemeColors.primary
        anchors.verticalCenter: parent.verticalCenter
        x: Math.max(0, Math.min(parent.width - width, parent.width * root.shown - width / 2))
    }

    Text {
        visible: root.icon !== ""
        anchors.right: parent.right
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        text: root.icon
        font.family: Size.fontIcon
        font.pixelSize: 18
        color: root.shown > 0.85 ? ThemeColors.primaryText : ThemeColors.textMuted
        z: 1
    }

    MouseArea {
        anchors.fill: parent
        enabled: root.enabled
        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        preventStealing: true

        function setFromX(mx) {
            const v = Math.max(0, Math.min(1, mx / Math.max(1, root.width)))
            root.moved(v)
        }

        onPressed: (mouse) => setFromX(mouse.x)
        onPositionChanged: (mouse) => {
            if (pressed)
                setFromX(mouse.x)
        }
    }
}
