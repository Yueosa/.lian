// NotifHeaderCard — 标题 / 返回 / DND / 清空（原工具条；N 页两容器之一）
// 容器卡：背景/圆角由宿主 RailContainer 提供，本卡只装内容

import QtQuick
import QtQuick.Layouts
import qs.Components
import qs.data.state
import qs.data.service

Item {
    id: root

    // 宽度跟随宿主容器（RailPage 按页给宽），不写死
    anchors.fill: parent
    implicitHeight: headerRow.implicitHeight + Size.spacing.lg * 2

    // 指向 NotifCenter.notifState（currentApp / clearing / 分组聚合）
    // 不叫 state：Item 自带同名属性（状态机当前态），避免遮蔽
    property QtObject sharedState

    // 吃掉点击，避免穿透到 RailPage 点空白关闭层
    MouseArea {
        anchors.fill: parent
        onClicked: {}
    }

    RowLayout {
        id: headerRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Size.spacing.lg
        anchors.rightMargin: Size.spacing.lg
        anchors.verticalCenter: parent.verticalCenter
        spacing: Size.spacing.sm

        // 返回：仅在应用页显示，占位宽度随之收掉
        Rectangle {
            Layout.preferredWidth: root.sharedState.currentApp === "" ? 0 : 32
            Layout.preferredHeight: 32
            visible: Layout.preferredWidth > 0
            radius: Size.rounding.full
            color: ThemeColors.night.surfaceSlot
            border.width: 1
            border.color: backMa.containsMouse ? ThemeColors.night.borderAccent : ThemeColors.night.border
            Behavior on border.color { CAnim {} }

            QslStateLayer { source: backMa; tint: ThemeColors.primary; accent: true }

            Behavior on Layout.preferredWidth {
                Anim { type: Anim.SpatialFast }
            }

            Text {
                anchors.centerIn: parent
                text: "arrow_back"
                font.family: Size.fontIcon
                font.pixelSize: Size.iconSize.lg
                color: backMa.containsMouse ? ThemeColors.primary : ThemeColors.text
                Behavior on color { CAnim {} }
            }
            MouseArea {
                id: backMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.sharedState.backToApps()
            }
        }

        Rectangle {
            Layout.preferredWidth: 3
            Layout.preferredHeight: 14
            radius: 1.5
            gradient: Gradient {
                GradientStop { position: 0.0; color: ThemeColors.primary }
                GradientStop { position: 1.0; color: ThemeColors.tertiary }
            }
        }

        Text {
            text: root.sharedState.currentApp === "" ? "通知中心" : root.sharedState.currentAppName
            color: ThemeColors.text
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.titleMedium
            font.bold: true
            elide: Text.ElideRight
            Layout.fillWidth: true
        }

        // 免打扰
        Rectangle {
            Layout.preferredWidth: 32
            Layout.preferredHeight: 32
            radius: Size.rounding.full
            color: Notification.dndEnabled ? ThemeColors.night.secondarySoft : ThemeColors.night.surfaceSlot
            border.width: 1
            border.color: Notification.dndEnabled
                ? ThemeColors.withAlpha(ThemeColors.tertiary, 0.45)
                : (dndMa.containsMouse ? ThemeColors.night.borderAccent : ThemeColors.night.border)
            Behavior on color { CAnim {} }
            Behavior on border.color { CAnim {} }

            QslStateLayer { source: dndMa; tint: ThemeColors.primary; accent: true }

            Text {
                anchors.centerIn: parent
                text: Notification.dndEnabled ? "notifications_off" : "notifications"
                font.family: Size.fontIcon
                font.pixelSize: Size.iconSize.lg
                color: Notification.dndEnabled ? ThemeColors.tertiary : ThemeColors.text
                Behavior on color { CAnim {} }
            }
            MouseArea {
                id: dndMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Notification.toggleDnd()
            }
        }

        // 清空
        Rectangle {
            Layout.preferredWidth: 32
            Layout.preferredHeight: 32
            radius: Size.rounding.full
            color: ThemeColors.night.surfaceSlot
            border.width: 1
            border.color: (Notification.hasNotifications && clearMa.containsMouse)
                ? ThemeColors.withAlpha(ThemeColors.error, 0.55)
                : ThemeColors.night.border
            Behavior on border.color { CAnim {} }

            // 破坏性操作，叠加色换成 error
            QslStateLayer { source: clearMa; tint: ThemeColors.error; accent: true }

            Text {
                anchors.centerIn: parent
                text: "delete_sweep"
                font.family: Size.fontIcon
                font.pixelSize: Size.iconSize.lg
                color: Notification.hasNotifications ? ThemeColors.error : ThemeColors.textMuted
                opacity: Notification.hasNotifications ? 1 : 0.4
            }
            MouseArea {
                id: clearMa
                anchors.fill: parent
                hoverEnabled: true
                enabled: Notification.hasNotifications && !root.sharedState.clearing
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: root.sharedState.clearScoped()
            }
        }
        // 关窗：Esc / 点外侧（RailPage 内建，无 X）
    }
}
