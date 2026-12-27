// LockTabSystem — 顶部抽屉「系统与电源」页（按需观测，关页不误杀顶栏 SysMonitor）
//
// 内容：
//   · CPU / 内存 / GPU（可选）/ 网络实时速率 / 主机名与运行时间 + 多屏概况
//   · 底部电源快捷操作（注销 / 重启 / 关机）：两段式二次确认防误触（3 秒自动退回）

import QtQuick
import Quickshell
import qs.data.state
import qs.data.service

Item {
    id: root

    required property var theme
    property string screenName: ""
    property bool narrow: false
    signal focusWanted()

    property bool _activatedSummary: false
    property string armedAction: ""

    implicitHeight: sysCol.implicitHeight

    Component.onCompleted: {
        Sysmon.refreshBasics()
        if (!Sysmon.summaryActive && !Sysmon.detailActive) {
            _activatedSummary = true
            Sysmon.setSummaryActive(true)
        } else {
            Sysmon.ensureDaemon()
        }
    }

    Component.onDestruction: {
        disarmTimer.stop()
        if (_activatedSummary) {
            _activatedSummary = false
            Sysmon.setSummaryActive(false)
        }
    }

    Timer {
        id: disarmTimer
        interval: 3000
        repeat: false
        onTriggered: root.armedAction = ""
    }

    function triggerPower(actionId) {
        if (armedAction === actionId) {
            disarmTimer.stop()
            armedAction = ""
            if (actionId === "logout")
                Session.logout()
            else if (actionId === "reboot")
                Session.reboot()
            else if (actionId === "poweroff")
                Session.poweroff()
            return
        }
        armedAction = actionId
        disarmTimer.restart()
    }

    component MetricTile: Rectangle {
        id: tile
        property string icon: ""
        property string label: ""
        property string valueText: "--"
        property string subText: ""
        property real ratio: -1
        property color barColor: root.theme.accent

        height: 76
        radius: Size.rounding.md
        color: root.theme.glassItemBg
        border.width: 1
        border.color: root.theme.glassBorderSoft

        Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: 12
            spacing: 5

            Row {
                width: parent.width
                spacing: 6
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: tile.icon
                    font.family: Size.fontIcon
                    font.pixelSize: Size.iconSize.md
                    color: tile.barColor
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: tile.label
                    color: root.theme.inkDim
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.labelMedium
                }
                Item { width: 1; height: 1 }
            }

            Row {
                width: parent.width
                spacing: 6
                Text {
                    anchors.baseline: subLbl.baseline
                    text: tile.valueText
                    color: root.theme.ink
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.titleMedium
                    font.weight: Font.DemiBold
                }
                Text {
                    id: subLbl
                    text: tile.subText
                    color: root.theme.inkFaint
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.labelSmall
                    elide: Text.ElideRight
                    width: Math.max(40, tile.width - 96)
                }
            }

            Rectangle {
                visible: tile.ratio >= 0
                width: parent.width
                height: 3
                radius: 1.5
                color: Qt.rgba(1, 1, 1, 0.12)

                Rectangle {
                    height: parent.height
                    width: parent.width * Math.max(0, Math.min(1, tile.ratio))
                    radius: parent.radius
                    color: tile.barColor
                    Behavior on width { Anim { type: Anim.EffectsSlow } }
                }
            }
        }
    }

    component PowerBtn: Rectangle {
        id: pbtn
        property string actionId: ""
        property string glyph: ""
        property string label: ""
        property string confirmLabel: ""

        readonly property bool isArmed: root.armedAction === actionId

        height: 36
        radius: Size.rounding.full
        color: isArmed
            ? root.theme.dangerSoft
            : (pma.containsMouse ? root.theme.glassItemHover : root.theme.glassItemBg)
        border.width: 1
        border.color: isArmed
            ? ThemeColors.withAlpha(root.theme.danger, 0.78)
            : (pma.containsMouse ? root.theme.glassBorderHover : root.theme.glassBorderSoft)
        Behavior on color { CAnim {} }
        Behavior on border.color { CAnim {} }

        Row {
            anchors.centerIn: parent
            spacing: 6
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: pbtn.glyph
                font.family: Size.fontIcon
                font.pixelSize: Size.iconSize.md
                color: pbtn.isArmed ? root.theme.danger : root.theme.inkDim
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: pbtn.isArmed ? pbtn.confirmLabel : pbtn.label
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.labelMedium
                font.weight: pbtn.isArmed ? Font.DemiBold : Font.Medium
                color: pbtn.isArmed ? root.theme.danger : root.theme.ink
            }
        }

        MouseArea {
            id: pma
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                root.triggerPower(pbtn.actionId)
                root.focusWanted()
            }
        }
    }

    Column {
        id: sysCol
        width: parent.width
        spacing: Size.spacing.md

        // 主机名、运行时长与多屏概况
        Item {
            width: parent.width
            height: 22

            Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: Size.spacing.sm

                Text {
                    text: Sysmon.hostname.length > 0 ? Sysmon.hostname : "Arch Linux"
                    color: root.theme.ink
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.titleSmall
                    font.weight: Font.DemiBold
                }
                Text {
                    visible: Sysmon.uptimeSecs > 0
                    text: "·  up " + Sysmon.uptimeText
                    color: root.theme.inkDim
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.labelMedium
                }
            }

            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                readonly property int monCount: Quickshell.screens ? Quickshell.screens.length : 1
                text: monCount > 1
                    ? (root.screenName + " · " + monCount + " 屏")
                    : root.screenName
                color: root.theme.accentBright
                font.family: Size.fontMono
                font.pixelSize: Size.fontSize.labelSmall
            }
        }

        // 指标网格（2 列或窄屏 1 列）
        Grid {
            width: parent.width
            columns: root.narrow ? 1 : 2
            spacing: Size.spacing.sm
            readonly property real tileW: root.narrow ? width : Math.floor((width - spacing) / 2)

            MetricTile {
                width: parent.tileW
                icon: "memory"
                label: "CPU"
                valueText: Sysmon.ready ? (Math.round(Sysmon.cpuPercent) + "%") : "--"
                subText: (Sysmon.ready && Sysmon.cpuTemp > 0) ? (Math.round(Sysmon.cpuTemp) + "°C") : ""
                ratio: Sysmon.ready ? (Sysmon.cpuPercent / 100.0) : 0
                barColor: root.theme.accent
            }

            MetricTile {
                width: parent.tileW
                icon: "storage"
                label: "内存"
                valueText: Sysmon.ready ? (Math.round(Sysmon.ramPercent) + "%") : "--"
                subText: Sysmon.ready
                    ? (Sysmon.ramUsedGB.toFixed(1) + "/" + Sysmon.ramTotalGB.toFixed(0) + "G")
                    : ""
                ratio: Sysmon.ready ? (Sysmon.ramPercent / 100.0) : 0
                barColor: root.theme.accentSecondary
            }

            MetricTile {
                visible: Sysmon.gpuAvailable
                width: parent.tileW
                icon: "developer_board"
                label: "GPU"
                valueText: Math.round(Sysmon.gpuPercent) + "%"
                subText: Sysmon.gpuTemp > 0 ? (Math.round(Sysmon.gpuTemp) + "°C") : ""
                ratio: Sysmon.gpuPercent / 100.0
                barColor: root.theme.accentBright
            }

            MetricTile {
                width: parent.tileW
                icon: Network.chipIcon
                label: Network.summaryTitle
                valueText: Sysmon.ready ? ("↓ " + Sysmon.formatBytes(Sysmon.netDownBps)) : Network.chipLabel
                subText: Sysmon.ready ? ("↑ " + Sysmon.formatBytes(Sysmon.netUpBps)) : ""
                ratio: -1
                barColor: root.theme.accent
            }
        }

        // 底部电源快捷操作（两段式防误触）
        Row {
            width: parent.width
            spacing: Size.spacing.sm
            readonly property real btnW: Math.floor((width - spacing * 2) / 3)

            PowerBtn {
                width: parent.btnW
                actionId: "logout"
                glyph: "logout"
                label: "注销"
                confirmLabel: "确认注销?"
            }
            PowerBtn {
                width: parent.btnW
                actionId: "reboot"
                glyph: "restart_alt"
                label: "重启"
                confirmLabel: "确认重启?"
            }
            PowerBtn {
                width: parent.btnW
                actionId: "poweroff"
                glyph: "power_settings_new"
                label: "关机"
                confirmLabel: "确认关机?"
            }
        }
    }
}
