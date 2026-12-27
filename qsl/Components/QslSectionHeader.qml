// QslSectionHeader — 卡内分区标题（V 面板四页共用）
//
// 结构：标题 + 弹簧 + 尾部（note 文字 / 可点动作 / 任意嵌套件）
//   可用网络                              ⟳ 扫描
//   已保存                                   3 个
//
// 嵌套子项进尾部位（default property），note/action 是常见两种的快捷写法

import QtQuick
import QtQuick.Layouts
import qs.Components
import qs.data.state

Item {
    id: root

    property string title: ""
    // 标题配色：默认正文色，给分节留个上色口（updates 用它区分 AUR / 官方）
    property color titleColor: ThemeColors.text
    // 纯说明文字（"3 个" / "扫描中…"）
    property string note: ""
    // 可点动作（"扫描"），带 actionIcon 时图标在前
    property string action: ""
    property string actionIcon: ""
    property bool actionBusy: false
    property bool actionEnabled: true
    signal actionClicked()

    // 底部 1px 淡分隔发丝线（对齐 YukiLog .panel > .head）
    property bool divider: true

    default property alias trailingData: trailingRow.data

    readonly property int _rowH: Math.max(titleRow.implicitHeight, trailingRow.implicitHeight)
    implicitHeight: _rowH + (root.divider ? 8 : 0)

    Row {
        id: titleRow
        anchors.left: parent.left
        y: Math.round((root._rowH - height) / 2)
        spacing: 8

        // 主副色微型竖标（低存在感，强化分区节奏）
        Rectangle {
            width: 3
            height: 12
            radius: 1.5
            anchors.verticalCenter: parent.verticalCenter
            gradient: Gradient {
                GradientStop { position: 0.0; color: ThemeColors.primary }
                GradientStop { position: 1.0; color: ThemeColors.tertiary }
            }
        }

        Text {
            id: titleText
            anchors.verticalCenter: parent.verticalCenter
            text: root.title
            font.family: Size.fontSans
            font.bold: true
            font.pixelSize: Size.fontSize.titleSmall
            color: root.titleColor
            Behavior on color { CAnim {} }
        }
    }

    RowLayout {
        id: trailingRow
        anchors.right: parent.right
        y: Math.round((root._rowH - height) / 2)
        spacing: Size.spacing.sm

        // 等宽计数小胶囊（对齐 YukiLog .head .count）
        Rectangle {
            visible: root.note !== ""
            implicitWidth: noteTxt.implicitWidth + 12
            implicitHeight: 20
            radius: Size.rounding.full
            color: ThemeColors.night.surfaceSlot
            border.width: 1
            border.color: ThemeColors.night.border

            Text {
                id: noteTxt
                anchors.centerIn: parent
                text: root.note
                font.family: Size.fontMono
                font.pixelSize: Size.fontSize.labelSmall
                color: ThemeColors.textMuted
            }
        }

        // 文字动作：图标 + 标签，整块可点
        Rectangle {
            visible: root.action !== ""
            implicitWidth: actionRow.implicitWidth + Size.spacing.md
            implicitHeight: 24
            radius: Size.rounding.full
            opacity: root.actionEnabled ? 1 : 0.4
            color: ThemeColors.night.surfaceSlot
            border.width: 1
            border.color: actionMa.containsMouse
                ? ThemeColors.night.borderAccent
                : ThemeColors.night.border
            Behavior on border.color { CAnim {} }

            QslStateLayer {
                source: actionMa
                active: root.actionEnabled
                tint: ThemeColors.primary
                accent: true
            }

            RowLayout {
                id: actionRow
                anchors.centerIn: parent
                spacing: Size.spacing.xs

                Text {
                    visible: root.actionIcon !== ""
                    text: root.actionIcon
                    font.family: Size.fontIcon
                    font.pixelSize: Size.iconSize.sm
                    color: actionMa.containsMouse ? ThemeColors.primary : ThemeColors.textMuted
                    Behavior on color { CAnim {} }

                    // 装饰性/刷新动画，不走令牌（plan.md 白名单）
                    RotationAnimator on rotation {
                        from: 0
                        to: 360
                        duration: 900
                        loops: Animation.Infinite
                        running: root.actionBusy
                    }
                }

                Text {
                    text: root.action
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.labelSmall
                    color: actionMa.containsMouse ? ThemeColors.primary : ThemeColors.textMuted
                    Behavior on color { CAnim {} }
                }
            }

            MouseArea {
                id: actionMa
                anchors.fill: parent
                enabled: root.actionEnabled
                hoverEnabled: true
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.actionClicked()
            }
        }
    }

    Rectangle {
        visible: root.divider
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 1
        color: ThemeColors.night.divider
    }
}
