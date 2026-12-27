// ReminderContent — 一级岛「提醒」形态的内容（qsl.md M2）
//
// 显示常驻提醒队列的头一条：alarm 图标 + 标题 + 计划时间 + 剩余条数角标。
// 整个岛体可点关闭——MouseArea 挂在 IslandShell 的 Loader 之上（同 notif
// toast 的做法，不依赖本文件内 MouseArea）；点掉头一条自动露出下一条，
// 全点掉岛回落原形态。
//
// 为什么不做成 5s toast：提醒是用户自己约的时间，错过一次就是错过，
// 必须手动确认。不受 DnD 影响——这条通路根本不经过 Notification。

import QtQuick
import qs.data.state

Item {
    id: root

    readonly property var item: Island.reminderCount > 0
        ? Island.reminders.get(0) : null

    Row {
        anchors.fill: parent
        anchors.leftMargin: 6
        anchors.rightMargin: 6
        spacing: Size.spacing.md

        // 图标徽章：柔和主色底 + 1px 边框 + 实心 alarm
        Rectangle {
            width: 38
            height: 38
            radius: Size.rounding.full
            anchors.verticalCenter: parent.verticalCenter
            color: ThemeColors.night.accentSoft
            border.width: 1
            border.color: ThemeColors.night.borderAccent

            Text {
                anchors.centerIn: parent
                text: "alarm"
                font.family: Size.fontIcon
                font.pixelSize: Size.iconSize.xl
                font.variableAxes: ({ "opsz": Size.iconSize.xl, "FILL": 1 })
                color: ThemeColors.primary
            }
        }

        // 标题
        Column {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 38 - Size.spacing.md - rightCol.width - Size.spacing.md
            spacing: 2

            Text {
                width: parent.width
                text: root.item ? (root.item.title || "提醒") : ""
                color: ThemeColors.text
                font.family: Size.fontDisplay
                font.pixelSize: Size.fontSize.bodyMedium
                font.bold: true
                // 长标题换行，两行封顶；再长才省略（用户定）
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }

            Text {
                width: parent.width
                text: root.item ? "点击关闭" : ""
                color: ThemeColors.textMuted
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.labelSmall
            }
        }

        // 计划时间 + 剩余条数
        Column {
            id: rightCol
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4

            Rectangle {
                anchors.right: parent.right
                implicitWidth: atTxt.implicitWidth + 14
                implicitHeight: 24
                radius: Size.rounding.full
                color: ThemeColors.night.surfaceSlot
                border.width: 1
                border.color: ThemeColors.night.border

                Text {
                    id: atTxt
                    anchors.centerIn: parent
                    text: (root.item && root.item.mode === "daily" ? "每天 " : "")
                        + (root.item ? root.item.at : "")
                    color: ThemeColors.primary
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.labelMedium
                    font.bold: true
                }
            }

            Text {
                anchors.right: parent.right
                visible: Island.reminderCount > 1
                text: "还有 " + (Island.reminderCount - 1) + " 条"
                color: ThemeColors.tertiary
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.labelSmall
                font.bold: true
            }
        }
    }
}
