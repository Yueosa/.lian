// Bar — 顶部分段栏（窗内 item，plan 第 6 轮起不再自带窗口）
// 左右两段 + 段外端两颗衔接耳；段宽直接绑内容宽度，
// 平滑性由内容自己的动画提供（段再加 Behavior 就是双重动画，耳/段会慢内容一拍）
//
// 主屏：左段（工作区 + 布局 + 本屏窗口名） / 右段（SysMonitor + StatusChips + Tray）
// 副屏：左段（工作区 + 布局 + 本屏窗口名），右段让给贴右上角的轻量灵动岛（不重复时钟）
//
// 合并前它是一个全宽 PanelWindow，自己声明 exclusiveZone。现在画在 FrameWindow
// 里，撑位交给 ui/frame/Exclusions.qml 的顶边小窗——一个 surface 只能声明一个
// 独占区，而框要留四条边。

import QtQuick
import QtQuick.Layouts
import qs.Components
import qs.data.state

Item {
    id: root

    // Workspaces / ActiveWindow / Tray 要按屏取数据
    required property var screen
    // 副屏模式：左段保留工作区+窗口名，右段让给贴右上角的轻量灵动岛
    property bool secondary: false
    // 副屏液态倒 L 融合态：右贴边灵动岛展开时左栏直通整条顶边（塞在 z:10 的岛体后面），
    // 无论岛的弹性动画怎么过冲回弹或切 Tab，中间绝不露缝
    property bool islandFused: false
    property real islandLeftX: 0
    property real islandTargetLeftX: 0

    readonly property string screenName: root.screen ? String(root.screen.name || "") : ""

    // 给 FrameWindow 算 mask 用：只有这两段吃点击，段间空档穿透到桌面
    readonly property Item leftSeg: leftSegment
    readonly property Item rightSeg: rightSegLoader
    readonly property bool hasRightSeg: rightSegLoader.item !== null

    readonly property int segHeight: height
    readonly property int earSize: 14
    readonly property int sideMargin: 10

    readonly property real naturalLeftW: Math.max(root.secondary ? 160 : 200,
        leftHolder.implicitWidth + root.sideMargin * 2)
    // EnterFast（curveDecel 无过冲、起手极快）：展开 55ms 内就跨过岛左沿并铺满顶边，
    // 收起平稳回落到 naturalLeftW 不挤裁窗口名
    property real bridgeT: (root.secondary && root.islandFused) ? 1 : 0
    Behavior on bridgeT { Anim { type: Anim.EnterFast } }

    // 左段：本屏工作区 + 布局 + 本屏窗口名；副屏融合态平滑贯通顶边成倒 L
    Rectangle {
        id: leftSegment
        x: 0
        y: 0
        width: root.secondary
            ? Math.min(root.width,
                Math.round(root.naturalLeftW + (root.width - root.naturalLeftW) * root.bridgeT))
            : root.naturalLeftW
        height: root.segHeight
        color: ThemeColors.background
        bottomRightRadius: root.secondary ? Math.round(22 * (1 - root.bridgeT)) : 22
        clip: true

        RowLayout {
            id: leftHolder
            anchors.left: parent.left
            anchors.leftMargin: root.sideMargin
            anchors.verticalCenter: parent.verticalCenter
            spacing: Size.spacing.md

            Workspaces {
                id: workspacesItem
                screenName: root.screenName
            }
            ActiveWindow {
                screenName: root.screenName
                // 副屏融合态保留窗口名不消失，仅按岛左沿目标净宽动态收紧上限防撞岛
                titleMax: {
                    if (!root.secondary)
                        return 250
                    if (!root.islandFused || root.islandTargetLeftX <= 0)
                        return 220
                    const avail = Math.floor(root.islandTargetLeftX - workspacesItem.implicitWidth - 88)
                    return Math.max(36, Math.min(220, avail))
                }
            }
        }
    }

    // 右段：主屏放监控/状态/托盘；副屏由右上角贴边灵动岛接管，不重复放右段
    Loader {
        id: rightSegLoader
        anchors.right: parent.right
        y: 0
        height: root.segHeight
        active: !root.secondary
        sourceComponent: primaryRightComp
    }

    Component {
        id: primaryRightComp

        Rectangle {
            id: rightSegment

            // RightBar 悬停意图：chip 展开即锁存（各自的 onIsHoveredChanged），
            // 鼠标完全离开右段 1s 后统一回收；在段内移动不回收。
            // 判定取并集：底层面管缝隙，chip 管自己——
            // 单独用底层面时，停在 chip 上 hover 事件被上层吃掉会误判离开
            readonly property bool rightBarHovered: rightBarMa.containsMouse
                || sysMon.isHovered || statusChips.anyHovered || tray.hovered

            function collapseRightChips() {
                sysMon.expanded = false
                statusChips.collapseAll()
                tray.collapse()
            }

            onRightBarHoveredChanged: {
                if (rightBarHovered)
                    rightCollapseTimer.stop()
                else
                    rightCollapseTimer.restart()
            }

            Timer {
                id: rightCollapseTimer
                interval: 1000
                onTriggered: rightSegment.collapseRightChips()
            }

            implicitWidth: Math.max(200, rightHolder.implicitWidth + root.sideMargin * 2)
            width: implicitWidth
            height: root.segHeight
            color: ThemeColors.background
            bottomLeftRadius: 22
            clip: true

            // 右段整体悬停面：z:-1 不抢图标事件，只测在不在栏内
            MouseArea {
                id: rightBarMa
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.NoButton
                z: -1
            }

            RowLayout {
                id: rightHolder
                anchors.right: parent.right
                anchors.rightMargin: root.sideMargin
                anchors.verticalCenter: parent.verticalCenter
                spacing: Size.spacing.sm

                SysMonitor { id: sysMon }
                StatusChips { id: statusChips }
                Tray {
                    id: tray
                    screen: root.screen
                }
            }
        }
    }

    // 左段外端 × 顶边 衔接耳（副屏融合合拢时随间隙平滑淡出，避免与岛耳叠画）
    EarCanvas {
        x: leftSegment.width
        y: 0
        width: root.earSize
        height: root.earSize
        corner: EarCanvas.TopRight
        opacity: (root.secondary && root.islandLeftX > 0)
            ? Math.max(0, Math.min(1, (root.islandLeftX - leftSegment.width) / 32))
            : 1
        visible: opacity > 0.01
    }

    // 右段外端 × 顶边 衔接耳
    EarCanvas {
        visible: root.hasRightSeg
        x: root.width - rightSegLoader.width - root.earSize
        y: 0
        width: root.earSize
        height: root.earSize
        corner: EarCanvas.TopLeft
    }
}
