// QslCard — 夜航琉璃通用内嵌卡面（对齐 YukiLog card.css + arcade-dark.css）
// 零 FastBlur / 零 DropShadow：以「明度阶梯 + 1px 细腻描边 + 可选顶部主副双色发丝高光」建立质感。
// 交互卡可绑定 hovered: ma.containsMouse，悬停时边框柔和混入主题主色。

import QtQuick
import qs.data.state

Rectangle {
    id: root

    property bool hovered: false
    property bool accentBorder: false
    property bool raised: false
    property bool hairline: false

    radius: Size.rounding.lg
    color: root.raised ? ThemeColors.night.surfaceRaised : ThemeColors.night.surface
    border.width: 1
    border.color: (root.accentBorder || root.hovered)
        ? ThemeColors.night.borderAccent
        : ThemeColors.night.border

    Behavior on color { CAnim {} }
    Behavior on border.color { CAnim {} }

    // 顶部 1px 主副双色镜面发丝高光（对应 YukiLog 冰蓝 → 樱粉微光）
    Rectangle {
        visible: root.hairline
        anchors.top: parent.top
        anchors.topMargin: 1
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.max(0, parent.width * 0.62)
        height: 1
        z: 10
        opacity: root.hovered || root.accentBorder ? 0.92 : 0.62
        Behavior on opacity { Anim { type: Anim.Effects } }
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0;  color: Qt.rgba(1, 1, 1, 0) }
            GradientStop { position: 0.34; color: ThemeColors.night.hairlineStart }
            GradientStop { position: 0.66; color: ThemeColors.night.hairlineEnd }
            GradientStop { position: 1.0;  color: Qt.rgba(1, 1, 1, 0) }
        }
    }
}
