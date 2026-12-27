// Workspaces — 左上角工作区指示器
// 一个胶囊讲完四态，只变宽度和颜色：空工作区 8px 暗圆点，有窗亮一档，
// 悬停拉长到 20，活动的那个上主题色
//
// 性能：全静态图元，没有常驻动画。活动态原本是一张一直在转的 Canvas 甜甜圈，
// 光它一个就值 10.6 个百分点的 CPU（空闲 11.80% → 0.28%）——因为只要场景里
// 有动画没停，Qt Quick 的渲染循环就不休眠，整条 bar 按 vsync 陪着重绘。
// 详见 plan-notes「常驻动画」一节。

import QtQuick
import QtQuick.Layouts
import qs.data.service
import qs.data.state

Item {
    id: root

    property string screenName: ""

    readonly property var currentWorkspace:
        HyprService.activeWorkspaceForScreen(root.screenName)
    readonly property string currentLayout:
        HyprService.workspaceLayout(root.currentWorkspace)
    readonly property bool isScrolling: root.currentLayout === "scrolling"
    // 本屏可见工作区数量：锁死圆点槽总宽（1 个 20px 活动条 + N-1 个 8px 圆点），
    // 切换已有工作区时总宽恒定，避免两颗圆点弹性缩放相位差或取整抖动带动整条左栏晃动
    readonly property int visibleCount: {
        const wss = HyprService.workspaces && HyprService.workspaces.values
        if (!wss)
            return 0
        let n = 0
        for (let i = 0; i < wss.length; ++i) {
            if (root.acceptsOutput(HyprService.workspaceMonitorName(wss[i])))
                n++
        }
        return n
    }

    implicitHeight: 36
    implicitWidth: layout.implicitWidth + 24

    function acceptsOutput(outputName) {
        if (root.screenName === "")
            return true
        if (!HyprService.multiMonitor && outputName === "")
            return true
        return outputName === root.screenName
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: 30
        radius: height / 2
        color: ThemeColors.night.surfaceSlot
        border.width: 1
        border.color: ThemeColors.night.border
        Behavior on color { CAnim {} }
        Behavior on border.color { CAnim {} }
    }

    RowLayout {
        id: layout
        anchors.centerIn: parent
        spacing: Size.spacing.sm

        Rectangle {
            Layout.preferredWidth: 18
            Layout.preferredHeight: 18
            radius: Size.rounding.md
            color: ThemeColors.primaryContainer

            Text {
                anchors.centerIn: parent
                text: HyprService.workspaceLabel(root.currentWorkspace)
                color: ThemeColors.primaryContainerText
                font.family: Size.fontMono
                font.pixelSize: Size.fontSize.labelSmall
                font.bold: true
            }
        }

        Item {
            id: dotsBox
            Layout.preferredWidth: root.visibleCount > 0
                ? (20 + (root.visibleCount - 1) * (8 + Size.spacing.sm))
                : 0
            Layout.preferredHeight: 18
            Behavior on Layout.preferredWidth { Anim { type: Anim.EnterFast } }

            Row {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                spacing: Size.spacing.sm

                Repeater {
                    model: HyprService.workspaces

                    delegate: Item {
                        id: delegateRoot

                        readonly property var workspaceRef: modelData
                        property bool belongsToScreen: root.acceptsOutput(
                            HyprService.workspaceMonitorName(workspaceRef))
                        property bool active: HyprService.workspaceActive(workspaceRef)
                        property bool hasWindows: HyprService.workspaceWindowCount(workspaceRef) > 0
                        property bool isHovered: mouseArea.containsMouse

                        visible: belongsToScreen
                        width: !belongsToScreen ? 0 : (active ? 20 : 8)
                        height: !belongsToScreen ? 0 : 18

                        Behavior on width {
                            Anim { type: Anim.EnterFast }
                        }

                        // 一个矩形讲完四个状态：活动态主副双色渐变胶囊、有窗柔和主色、悬停描边微放大、空槽弱显
                        Rectangle {
                            anchors.centerIn: parent
                            width: parent.width
                            height: 8
                            radius: height / 2
                            scale: (!delegateRoot.active && delegateRoot.isHovered) ? 1.25 : 1.0
                            color: delegateRoot.active
                                ? ThemeColors.primary
                                : (delegateRoot.hasWindows
                                    ? ThemeColors.inversePrimary
                                    : (delegateRoot.isHovered
                                        ? ThemeColors.outlineVariant
                                        : ThemeColors.surfaceContainerHighest))
                            gradient: delegateRoot.active ? activeWsGrad : null
                            Behavior on color { CAnim {} }
                            Behavior on scale { Anim { type: Anim.EffectsFast } }

                            Gradient {
                                id: activeWsGrad
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: ThemeColors.primary }
                                GradientStop { position: 1.0; color: ThemeColors.tertiary }
                            }
                        }

                        MouseArea {
                            id: mouseArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: HyprService.activateWorkspace(delegateRoot.workspaceRef)
                        }
                    }
                }
            }
        }

        // 当前屏当前工作区的平铺布局（dwindle / scrolling）；点击直接切换
        Rectangle {
            id: layoutChip
            Layout.preferredWidth: layoutChipRow.implicitWidth + 12
            Layout.preferredHeight: 20
            Behavior on Layout.preferredWidth { Anim { type: Anim.EnterFast } }
            radius: height / 2
            color: root.isScrolling
                ? ThemeColors.tertiaryContainer
                : (layoutChipMa.containsMouse
                    ? ThemeColors.surfaceContainerHighest
                    : ThemeColors.night.surface)
            border.width: 1
            border.color: root.isScrolling
                ? ThemeColors.withAlpha(ThemeColors.tertiary, 0.45)
                : (layoutChipMa.containsMouse ? ThemeColors.night.borderAccent : ThemeColors.night.border)

            Behavior on color { CAnim {} }
            Behavior on border.color { CAnim {} }

            Row {
                id: layoutChipRow
                anchors.centerIn: parent
                spacing: 4

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.isScrolling ? "view_carousel" : "grid_view"
                    color: root.isScrolling
                        ? ThemeColors.tertiaryContainerText
                        : ThemeColors.textMuted
                    font.family: Size.fontIcon
                    font.pixelSize: Size.iconSize.sm
                    Behavior on color { CAnim {} }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.currentLayout
                    color: root.isScrolling
                        ? ThemeColors.tertiaryContainerText
                        : ThemeColors.textMuted
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.labelSmall
                    font.bold: root.isScrolling
                    Behavior on color { CAnim {} }
                }
            }

            MouseArea {
                id: layoutChipMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: HyprService.toggleWorkspaceLayout(root.currentWorkspace)
            }
        }
    }
}
