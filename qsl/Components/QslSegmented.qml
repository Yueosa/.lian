// QslSegmented — YukiLog 同款弹簧滑块分段胶囊（对齐 segmented.css .yk-pill-thumb）
//
// items: [{ id: "overview", label: "概览", icon: "dashboard" }, ...]
// 支持等宽撑满（fillWidth: true，适合 Hub / 侧栏头）与自然紧凑宽度（fillWidth: false）。
// 性能：纯 GPU 矩形 + C++ Anim.SpatialFast 滑块，静息 0 FPS。

import QtQuick
import QtQuick.Layouts
import qs.data.state

Rectangle {
    id: root

    property var items: []
    property int currentIndex: 0
    property int barHeight: 40
    property bool fillWidth: true
    property bool showHairline: true

    signal activated(int index, string itemId)

    readonly property int _pad: 4
    readonly property int _count: Array.isArray(items) ? items.length : 0
    readonly property int _safeIdx: (_count > 0 && currentIndex >= 0 && currentIndex < _count)
        ? currentIndex : 0

    implicitHeight: root.barHeight
    implicitWidth: segRow.implicitWidth + root._pad * 2
    height: root.barHeight
    radius: Size.rounding.full
    color: ThemeColors.night.surfaceSlot
    border.width: 1
    border.color: ThemeColors.night.border

    Behavior on color { CAnim {} }
    Behavior on border.color { CAnim {} }

    Item {
        id: track
        anchors.fill: parent
        anchors.margins: root._pad

        // Repeater.itemAt() 不是 NOTIFY 属性；用 repRev 在 itemAdded/Removed 时强制重算，
        // 避免异步 Loader 首帧 activeCell 卡在 null 导致默认项滑块不显示。
        property int repRev: 0
        property bool thumbReady: false
        readonly property Item activeCell: {
            void repRev
            return (segRep.count > root._safeIdx) ? segRep.itemAt(root._safeIdx) : null
        }
        readonly property bool hasThumbGeom: activeCell !== null && activeCell.width > 0
        onHasThumbGeomChanged: {
            if (hasThumbGeom && !thumbReady)
                Qt.callLater(() => { track.thumbReady = true })
        }

        // 弹簧高亮滑块（yk-pill-thumb）
        Rectangle {
            id: thumb
            visible: root._count > 0 && track.hasThumbGeom
            x: track.activeCell ? track.activeCell.x : 0
            y: 0
            width: track.activeCell ? track.activeCell.width : 0
            height: track.height
            radius: Size.rounding.full
            color: ThemeColors.primaryContainer
            border.width: 1
            border.color: ThemeColors.night.borderAccent

            Behavior on x { enabled: track.thumbReady; Anim { type: Anim.SpatialFast } }
            Behavior on width { enabled: track.thumbReady; Anim { type: Anim.SpatialFast } }
            Behavior on color { CAnim {} }
            Behavior on border.color { CAnim {} }

            // 滑块顶部 1px 主副双色柔光发丝线
            Rectangle {
                visible: root.showHairline && parent.width > 36
                anchors.top: parent.top
                anchors.topMargin: 1
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.max(0, parent.width * 0.56)
                height: 1
                opacity: 0.82
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0;  color: Qt.rgba(1, 1, 1, 0) }
                    GradientStop { position: 0.34; color: ThemeColors.night.hairlineStart }
                    GradientStop { position: 0.66; color: ThemeColors.night.hairlineEnd }
                    GradientStop { position: 1.0;  color: Qt.rgba(1, 1, 1, 0) }
                }
            }
        }

        RowLayout {
            id: segRow
            anchors.fill: parent
            spacing: 2

            Repeater {
                id: segRep
                model: root.items
                onItemAdded: track.repRev += 1
                onItemRemoved: track.repRev += 1
                Component.onCompleted: track.repRev += 1

                Item {
                    id: cell
                    required property var modelData
                    required property int index

                    readonly property bool isActive: root._safeIdx === index
                    readonly property string itemId: String((modelData && modelData.id) || "")
                    readonly property string itemLabel: String((modelData && (modelData.label || modelData.title)) || "")
                    readonly property string itemIcon: String((modelData && modelData.icon) || "")

                    Layout.fillWidth: root.fillWidth
                    Layout.fillHeight: true
                    Layout.preferredWidth: root.fillWidth ? 1 : (cellRow.implicitWidth + 24)
                    implicitWidth: cellRow.implicitWidth + 24

                    // 未激活态悬停微光底
                    Rectangle {
                        anchors.fill: parent
                        radius: Size.rounding.full
                        color: (!cell.isActive && cellMa.containsMouse)
                            ? ThemeColors.withAlpha(ThemeColors.text, ThemeColors.state.hover)
                            : "transparent"
                        Behavior on color { CAnim {} }
                    }

                    Row {
                        id: cellRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            visible: cell.itemIcon.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: cell.itemIcon
                            font.family: Size.fontIcon
                            font.pixelSize: Size.iconSize.md
                            font.variableAxes: ({
                                "FILL": cell.isActive ? 1 : 0,
                                "opsz": 20
                            })
                            color: cell.isActive
                                ? ThemeColors.primaryContainerText
                                : (cellMa.containsMouse ? ThemeColors.text : ThemeColors.textMuted)
                            Behavior on color { CAnim {} }
                        }

                        Text {
                            visible: cell.itemLabel.length > 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: cell.itemLabel
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.bodySmall
                            font.bold: cell.isActive
                            color: cell.isActive
                                ? ThemeColors.primaryContainerText
                                : (cellMa.containsMouse ? ThemeColors.text : ThemeColors.textMuted)
                            Behavior on color { CAnim {} }
                        }
                    }

                    MouseArea {
                        id: cellMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        // 单向数据流：只发信号不强写 currentIndex，避免打断调用方的声明式绑定
                        onClicked: root.activated(cell.index, cell.itemId)
                    }
                }
            }
        }
    }
}
