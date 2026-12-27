// ActiveWindow — 活动窗口名药丸
// 布局对齐旧 quickshell：RowLayout 自然测宽，标题只设 maximumWidth+elide
// 外层 displayWidth：变长立刻撑开，变短再收拢；收拢时 clip 裁切，不把 Text.width 掐死
//
// 性能：无 MultiEffect；无 TextMetrics；无图片

import QtQuick
import QtQuick.Layouts
import qs.data.service
import qs.data.state

Item {
    id: root

    property string screenName: ""
    readonly property int pillHeight: 36
    readonly property int hPad: 12
    property int titleMax: 250

    implicitHeight: pillHeight
    implicitWidth: displayWidth
    width: displayWidth
    height: pillHeight
    clip: true

    // 内容真实宽度（与旧版 layout.width + 24 同构）
    readonly property real contentWidth: layout.implicitWidth + hPad * 2

    property real displayWidth: contentWidth

    onContentWidthChanged: {
        // 段宽直绑内容：变长也变短都走动画，段和耳朵才始终同步
        // （旧设计变长瞬移，是独立药丸时代的取舍）
        widthAnim.stop()
        widthAnim.from = displayWidth
        widthAnim.to = contentWidth
        widthAnim.start()
    }

    Anim {
        id: widthAnim
        target: root
        property: "displayWidth"
        // 药丸收拢用快档：长尾期布局一直变，时长压短
        type: Anim.SpatialFast
    }

    Component.onCompleted: {
        activeTitle = rawTitle
        displayWidth = contentWidth
    }

    // 按屏取该屏当前工作区的活动窗口名；未传 screenName 时回退全局焦点窗
    readonly property string rawTitle:
        (root.screenName.length > 0
            ? HyprService.activeTitleForScreen(root.screenName)
            : HyprService.activeTitle) || "Desktop"

    property string activeTitle: ""

    // 80ms 防抖：吞掉跨屏移鼠擦过邻窗或切焦点瞬间的短暂抖动，避免药丸来回伸缩
    Timer {
        id: titleDebounce
        interval: 80
        repeat: false
        onTriggered: root.activeTitle = root.rawTitle
    }

    onRawTitleChanged: {
        if (root.activeTitle.length === 0)
            root.activeTitle = root.rawTitle
        else
            titleDebounce.restart()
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
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: root.hPad
        spacing: Size.spacing.sm

        Text {
            text: ""
            color: ThemeColors.tertiary
            font.family: Size.fontMono
            font.pixelSize: Size.fontSize.labelLarge
            Layout.alignment: Qt.AlignVCenter
        }

        Text {
            text: root.activeTitle
            color: ThemeColors.text
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.bodySmall
            font.weight: Font.Medium
            Layout.maximumWidth: root.titleMax
            Layout.alignment: Qt.AlignVCenter
            elide: Text.ElideRight
        }
    }
}
