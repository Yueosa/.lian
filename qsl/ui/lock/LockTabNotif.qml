// LockTabNotif — 顶部抽屉「消息」页
//
// 功能：
//   · 展示未读通知流（应用图标 + 应用名 + 相对时间 + 标题 + 点击展开正文）
//   · 单条关闭严格传整条 entry 给 Notification.dismiss(entry)（防协议 id 复用误删）
//   · 页头集成「免打扰（DnD）」与「全部清除」按钮

import QtQuick
import qs.data.state
import qs.data.service

Item {
    id: root

    required property var theme
    signal focusWanted()

    property int expandedIndex: -1

    readonly property var rows: Notification.entries || []

    function relativeTime(ms) {
        if (!ms)
            return ""
        const sec = Math.max(0, Math.floor((Date.now() - Number(ms)) / 1000))
        if (sec < 60) return "刚刚"
        if (sec < 3600) return Math.floor(sec / 60) + " 分钟前"
        if (sec < 86400) return Math.floor(sec / 3600) + " 小时前"
        return Math.floor(sec / 86400) + " 天前"
    }

    implicitHeight: Math.min(360, headerRow.height + Size.spacing.md + (rows.length > 0 ? Math.min(304, listFlick.contentHeight) : 130))

    Component.onCompleted: {
        Notification.refresh()
    }

    Column {
        anchors.fill: parent
        spacing: Size.spacing.md

        // 页头：计数 + 免打扰 + 全部清除
        Item {
            id: headerRow
            width: parent.width
            height: 30

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Size.spacing.sm

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "消息通知"
                    color: root.theme.ink
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.titleSmall
                    font.weight: Font.DemiBold
                }

                Rectangle {
                    visible: root.rows.length > 0
                    anchors.verticalCenter: parent.verticalCenter
                    height: 20
                    width: Math.max(22, cntTxt.implicitWidth + 10)
                    radius: Size.rounding.full
                    color: ThemeColors.withAlpha(root.theme.accent, 0.24)
                    Text {
                        id: cntTxt
                        anchors.centerIn: parent
                        text: String(root.rows.length)
                        color: root.theme.accentBright
                        font.family: Size.fontMono
                        font.pixelSize: Size.fontSize.labelSmall
                        font.weight: Font.Bold
                    }
                }
            }

            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Size.spacing.sm

                // 免打扰开关胶囊
                Rectangle {
                    height: 28
                    width: dndRow.implicitWidth + 18
                    radius: Size.rounding.full
                    color: Notification.dndEnabled
                        ? ThemeColors.withAlpha(root.theme.accentSecondary, 0.30)
                        : (dndMa.containsMouse ? root.theme.glassItemHover : root.theme.glassItemBg)
                    border.width: 1
                    border.color: Notification.dndEnabled
                        ? ThemeColors.withAlpha(root.theme.accentSecondaryBright, 0.65)
                        : root.theme.glassBorderSoft
                    Behavior on color { CAnim {} }

                    Row {
                        id: dndRow
                        anchors.centerIn: parent
                        spacing: 4
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Notification.dndEnabled ? "notifications_off" : "do_not_disturb_on"
                            font.family: Size.fontIcon
                            font.pixelSize: Size.iconSize.sm
                            color: Notification.dndEnabled ? root.theme.accentSecondaryBright : root.theme.inkDim
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Notification.dndEnabled ? "免打扰中" : "免打扰"
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelMedium
                            color: Notification.dndEnabled ? root.theme.ink : root.theme.inkDim
                        }
                    }

                    MouseArea {
                        id: dndMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            Notification.toggleDnd()
                            root.focusWanted()
                        }
                    }
                }

                // 全部清除胶囊
                Rectangle {
                    visible: root.rows.length > 0
                    height: 28
                    width: clrRow.implicitWidth + 18
                    radius: Size.rounding.full
                    color: clrMa.containsMouse ? root.theme.dangerSoft : root.theme.glassItemBg
                    border.width: 1
                    border.color: clrMa.containsMouse
                        ? ThemeColors.withAlpha(root.theme.danger, 0.55)
                        : root.theme.glassBorderSoft
                    Behavior on color { CAnim {} }

                    Row {
                        id: clrRow
                        anchors.centerIn: parent
                        spacing: 4
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "clear_all"
                            font.family: Size.fontIcon
                            font.pixelSize: Size.iconSize.md
                            color: clrMa.containsMouse ? root.theme.danger : root.theme.inkDim
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "清空"
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelMedium
                            color: clrMa.containsMouse ? root.theme.danger : root.theme.inkDim
                        }
                    }

                    MouseArea {
                        id: clrMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.expandedIndex = -1
                            Notification.dismissAll()
                            root.focusWanted()
                        }
                    }
                }
            }
        }

        // 空态
        Item {
            width: parent.width
            height: 130
            visible: root.rows.length === 0

            Column {
                anchors.centerIn: parent
                spacing: Size.spacing.xs
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "notifications_none"
                    font.family: Size.fontIcon
                    font.pixelSize: Size.iconSize.xxl
                    color: root.theme.inkFaint
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "一切安静，没有未读消息"
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.bodyMedium
                    color: root.theme.inkDim
                }
            }
        }

        // 可滚动通知列表
        Flickable {
            id: listFlick
            visible: root.rows.length > 0
            width: parent.width
            height: Math.max(0, root.height - headerRow.height - Size.spacing.md)
            contentWidth: width
            contentHeight: notifCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
                id: notifCol
                width: listFlick.width
                spacing: Size.spacing.sm

                Repeater {
                    model: root.rows

                    delegate: Rectangle {
                        id: card
                        required property var modelData
                        required property int index

                        readonly property bool isOpen: root.expandedIndex === index
                        readonly property string iconUrl: Notification.iconFor(modelData)
                        readonly property string appLabel: modelData.appName || "系统"
                        readonly property string initialChar: appLabel.length > 0 ? appLabel.charAt(0).toUpperCase() : "N"

                        width: notifCol.width
                        height: entryRow.implicitHeight + 20
                        radius: Size.rounding.md
                        color: cardMa.containsMouse ? root.theme.glassItemHover : root.theme.glassItemBg
                        border.width: 1
                        border.color: isOpen ? root.theme.glassBorderHover : root.theme.glassBorderSoft
                        Behavior on color { CAnim {} }
                        Behavior on border.color { CAnim {} }

                        Row {
                            id: entryRow
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 10
                            spacing: Size.spacing.sm

                            // 应用图标 / 首字母回退
                            Rectangle {
                                width: 32
                                height: 32
                                radius: Size.rounding.sm
                                color: ThemeColors.withAlpha(root.theme.accent, 0.22)
                                anchors.top: parent.top

                                Image {
                                    id: appImg
                                    anchors.centerIn: parent
                                    width: 22
                                    height: 22
                                    source: card.iconUrl
                                    sourceSize: Qt.size(44, 44)
                                    fillMode: Image.PreserveAspectFit
                                    asynchronous: true
                                    smooth: true
                                    visible: status === Image.Ready
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: appImg.status !== Image.Ready
                                    text: card.initialChar
                                    color: root.theme.accentBright
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.labelLarge
                                    font.weight: Font.Bold
                                }
                            }

                            Column {
                                width: parent.width - 32 - 26 - Size.spacing.sm * 2
                                spacing: 2

                                Row {
                                    width: parent.width
                                    spacing: Size.spacing.sm
                                    Text {
                                        text: card.appLabel
                                        color: root.theme.accentBright
                                        font.family: Size.fontSans
                                        font.pixelSize: Size.fontSize.labelSmall
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        text: root.relativeTime(card.modelData.receivedAt)
                                        color: root.theme.inkFaint
                                        font.family: Size.fontSans
                                        font.pixelSize: Size.fontSize.labelSmall
                                    }
                                }

                                Text {
                                    width: parent.width
                                    text: card.modelData.summary || ""
                                    color: root.theme.ink
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.bodySmall
                                    font.weight: Font.Medium
                                    elide: card.isOpen ? Text.ElideNone : Text.ElideRight
                                    wrapMode: card.isOpen ? Text.Wrap : Text.NoWrap
                                    maximumLineCount: card.isOpen ? 4 : 1
                                }

                                Text {
                                    width: parent.width
                                    visible: (card.modelData.body || "").length > 0
                                        && card.modelData.body !== card.modelData.summary
                                    text: card.modelData.body || ""
                                    color: root.theme.inkDim
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.labelMedium
                                    elide: card.isOpen ? Text.ElideNone : Text.ElideRight
                                    wrapMode: card.isOpen ? Text.Wrap : Text.NoWrap
                                    maximumLineCount: card.isOpen ? 6 : 1
                                }
                            }

                            // 单条关闭按钮（传整条 entry 对象）
                            Item {
                                width: 26
                                height: 26
                                anchors.top: parent.top

                                Text {
                                    anchors.centerIn: parent
                                    text: "close"
                                    font.family: Size.fontIcon
                                    font.pixelSize: Size.iconSize.md
                                    color: closeOneMa.containsMouse ? root.theme.danger : root.theme.inkFaint
                                }

                                MouseArea {
                                    id: closeOneMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.expandedIndex === card.index)
                                            root.expandedIndex = -1
                                        Notification.dismiss(card.modelData)
                                        root.focusWanted()
                                    }
                                }
                            }
                        }

                        MouseArea {
                            id: cardMa
                            anchors.fill: parent
                            z: -1
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.expandedIndex = card.isOpen ? -1 : card.index
                                root.focusWanted()
                            }
                        }
                    }
                }
            }
        }
    }
}
