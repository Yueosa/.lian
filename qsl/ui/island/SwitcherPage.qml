// SwitcherPage — 按工作区分组的窗口切换器
//
// 相对旧 qs：
// 1. 性能：ListView reuseItems；仅视口附近 Screencopy；焦点卡 live
// 2. 缩略图：可见卡静帧 + 重试；失败用 app icon（小 sourceSize）
// 3. 定位：横/纵 positionViewAtIndex；开页定位活动窗口
// 4. 跳转：目标写入 Island；壳层 Enter / 单击 → activateSwitcherFocus
//
// 开销：视口内静帧 + 1 路 live；离页随 Hub Loader 销毁

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Wayland
import qs.Components
import qs.data.service
import qs.data.state

FocusScope {
    id: root

    property string screenName: ""
    // 目标视角（立刻驱动顶部滑块）与当前渲染视角（淡出中点切换，防卡片瞬跳）
    property bool showAllScreens: false
    property bool displayedAllScreens: false
    readonly property bool canFilterScreen:
        HyprService.multiMonitor && root.screenName.length > 0

    property real scopeOpacity: 1
    property real scopeScale: 1

    property int focusGroup: 0
    property int focusItem: 0

    readonly property var groups: (root.canFilterScreen && !root.displayedAllScreens)
        ? HyprService.windowGroupsForScreen(root.screenName)
        : HyprService.windowGroups

    function clampFocus() {
        if (groups.length === 0) {
            focusGroup = 0
            focusItem = 0
            return
        }
        focusGroup = Math.max(0, Math.min(groups.length - 1, focusGroup))
        const rows = groups[focusGroup].wins.length
        focusItem = Math.max(0, Math.min(rows - 1, focusItem))
    }

    function locateActive() {
        const at = HyprService.locateActiveInGroups(root.groups)
        focusGroup = at.group
        focusItem = at.item
        clampFocus()
        Qt.callLater(ensureFocusVisible)
    }

    function setScope(allScreens) {
        if (!root.canFilterScreen)
            return
        const next = !!allScreens
        if (root.showAllScreens === next && root.displayedAllScreens === next)
            return
        root.showAllScreens = next
        if (root.displayedAllScreens === next) {
            scopeOutAnim.stop()
            scopeInAnim.restart()
            root.forceActiveFocus()
            return
        }
        scopeInAnim.stop()
        scopeOutAnim.stop()
        // 本屏 → 全景：镜头拉远（先微缩淡出，再从 1.06 落回 1.0）
        // 全景 → 本屏：镜头推进（先微放大淡出，再从 0.94 推进到 1.0）
        scopeOutScale.to = next ? 0.94 : 1.06
        scopeOutAnim.start()
        root.forceActiveFocus()
    }

    function toggleScope() {
        setScope(!root.showAllScreens)
    }

    ParallelAnimation {
        id: scopeOutAnim
        NumberAnimation {
            target: root
            property: "scopeOpacity"
            to: 0
            duration: Math.round(Size.anim.durFxFast * 0.8)
            easing.type: Easing.Bezier
            easing.bezierCurve: Size.anim.curveAccel
        }
        NumberAnimation {
            id: scopeOutScale
            target: root
            property: "scopeScale"
            to: 0.94
            duration: Math.round(Size.anim.durFxFast * 0.8)
            easing.type: Easing.Bezier
            easing.bezierCurve: Size.anim.curveAccel
        }
        onFinished: {
            root.displayedAllScreens = root.showAllScreens
            root.locateActive()
            root.syncSwitcherTarget()
            root.scopeScale = root.displayedAllScreens ? 1.06 : 0.94
            scopeInAnim.start()
        }
    }

    ParallelAnimation {
        id: scopeInAnim
        NumberAnimation {
            target: root
            property: "scopeOpacity"
            to: 1
            duration: Size.anim.durFxSlow
            easing.type: Easing.Bezier
            easing.bezierCurve: Size.anim.curveDecel
        }
        NumberAnimation {
            target: root
            property: "scopeScale"
            to: 1
            duration: Size.anim.durFast
            easing.type: Easing.Bezier
            easing.bezierCurve: Size.anim.curveSpatial
        }
    }

    function ensureFocusVisible() {
        if (groups.length === 0)
            return
        hList.positionViewAtIndex(focusGroup, ListView.Contain)
        focusScrollNonce++
    }

    // 纵列 ListView 在 delegate 内，用 nonce 触发当前列滚入
    property int focusScrollNonce: 0

    function syncSwitcherTarget() {
        if (focusGroup < 0 || focusGroup >= groups.length) {
            Island.clearSwitcherTarget()
            return
        }
        const grp = groups[focusGroup]
        const win = (focusItem >= 0 && focusItem < grp.wins.length)
            ? grp.wins[focusItem]
            : null
        if (!win) {
            Island.clearSwitcherTarget()
            return
        }
        Island.setSwitcherTarget(HyprService.workspaceId(grp.ws),
            HyprService.windowAddress(win), win)
    }

    function activateFocused() {
        syncSwitcherTarget()
        Island.activateSwitcherFocus()
    }

    function moveGroup(delta) {
        focusGroup = Math.max(0, Math.min(groups.length - 1, focusGroup + delta))
        clampFocus()
        ensureFocusVisible()
    }

    function moveItem(delta) {
        const rows = (groups[focusGroup] && groups[focusGroup].wins.length) || 0
        if (rows <= 0)
            return
        focusItem = Math.max(0, Math.min(rows - 1, focusItem + delta))
        ensureFocusVisible()
    }

    onFocusGroupChanged: syncSwitcherTarget()
    onFocusItemChanged: syncSwitcherTarget()
    onGroupsChanged: {
        clampFocus()
        syncSwitcherTarget()
        Qt.callLater(ensureFocusVisible)
    }

    Component.onCompleted: {
        locateActive()
        syncSwitcherTarget()
        forceActiveFocus()
    }

    // 仅 Keys（Hub Loader 已交焦点）；Enter 由 IslandShell 统一处理
    Keys.onLeftPressed: (e) => { moveGroup(-1); e.accepted = true }
    Keys.onRightPressed: (e) => { moveGroup(1); e.accepted = true }
    Keys.onUpPressed: (e) => { moveItem(-1); e.accepted = true }
    Keys.onDownPressed: (e) => { moveItem(1); e.accepted = true }
    Keys.onSpacePressed: (e) => {
        if (root.canFilterScreen) {
            root.toggleScope()
            e.accepted = true
        }
    }

    // 多屏视角栏：分段滑块（本屏 ↔ 全部屏幕），点分段或按 Space 触发镜头推拉转场
    RowLayout {
        id: scopeBar
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: 4
        anchors.rightMargin: 4
        height: root.canFilterScreen ? 28 : 0
        visible: root.canFilterScreen
        spacing: Size.spacing.sm

        Rectangle {
            id: scopeTrack
            implicitWidth: segRow.implicitWidth + 6
            implicitHeight: 26
            radius: Size.rounding.full
            color: ThemeColors.night.surfaceSlot
            border.width: 1
            border.color: ThemeColors.night.border

            // 弹性滑块：在「本屏」与「全部屏幕」之间丝滑滑动
            Rectangle {
                y: 2
                height: parent.height - 4
                radius: Size.rounding.full
                color: ThemeColors.primaryContainer
                border.width: 1
                border.color: ThemeColors.night.borderAccent
                x: segRow.x + (root.showAllScreens ? segAll.x : segOne.x)
                width: root.showAllScreens ? segAll.width : segOne.width
                Behavior on x { Anim { type: Anim.SpatialFast } }
                Behavior on width { Anim { type: Anim.SpatialFast } }
            }

            Row {
                id: segRow
                anchors.centerIn: parent
                spacing: 2

                Item {
                    id: segOne
                    width: segOneRow.implicitWidth + 16
                    height: 22

                    Row {
                        id: segOneRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "monitor"
                            font.family: Size.fontIcon
                            font.pixelSize: Size.iconSize.sm
                            color: !root.showAllScreens
                                ? ThemeColors.primaryContainerText
                                : ThemeColors.textMuted
                            Behavior on color { CAnim {} }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.screenName
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelSmall
                            font.bold: !root.showAllScreens
                            color: !root.showAllScreens
                                ? ThemeColors.primaryContainerText
                                : ThemeColors.textMuted
                            Behavior on color { CAnim {} }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.setScope(false)
                    }
                }

                Item {
                    id: segAll
                    width: segAllRow.implicitWidth + 16
                    height: 22

                    Row {
                        id: segAllRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "layers"
                            font.family: Size.fontIcon
                            font.pixelSize: Size.iconSize.sm
                            color: root.showAllScreens
                                ? ThemeColors.primaryContainerText
                                : ThemeColors.textMuted
                            Behavior on color { CAnim {} }
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "全部屏幕"
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelSmall
                            font.bold: root.showAllScreens
                            color: root.showAllScreens
                                ? ThemeColors.primaryContainerText
                                : ThemeColors.textMuted
                            Behavior on color { CAnim {} }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.setScope(true)
                    }
                }
            }
        }

        Text {
            text: "Space 切换视角"
            color: ThemeColors.textMuted
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.labelSmall
        }

        Item { Layout.fillWidth: true }
    }

    QslStagger { id: stagger }
    function playEnter() { stagger.restart() }

    Item {
        id: stage
        anchors.top: root.canFilterScreen ? scopeBar.bottom : parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.topMargin: root.canFilterScreen ? 6 : 4
        anchors.leftMargin: 4
        anchors.rightMargin: 4
        anchors.bottomMargin: 4
        clip: true
        opacity: root.scopeOpacity
        scale: root.scopeScale
        transformOrigin: Item.Center

        Text {
            anchors.centerIn: parent
            visible: groups.length === 0
            text: (root.canFilterScreen && !root.displayedAllScreens)
                ? ("当前屏（" + root.screenName + "）无窗口 · 按 Space 查看全部屏幕")
                : "没有可切换的窗口"
            color: ThemeColors.textMuted
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.titleMedium
        }

        ListView {
            id: hList
            anchors.fill: parent
            visible: groups.length > 0
            opacity: stagger.shown(0) ? 1 : 0
            transform: Translate {
                y: stagger.shown(0) ? 0 : 12
                Behavior on y { Anim { type: Anim.Enter } }
            }
            Behavior on opacity { Anim { type: Anim.EffectsSlow } }
            orientation: ListView.Horizontal
            clip: true
            model: root.groups
            spacing: Size.spacing.lg
            boundsBehavior: Flickable.StopAtBounds
            // 降离屏预取：每卡 Screencopy 静帧很贵，关功能只少缓存邻卡
            cacheBuffer: 48
            reuseItems: true

            ScrollBar.horizontal: ScrollBar {
                policy: hList.contentWidth > hList.width
                    ? ScrollBar.AsNeeded
                    : ScrollBar.AlwaysOff
                height: 6
            }

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: (event) => {
                    const dx = event.angleDelta.x !== 0
                        ? event.angleDelta.x
                        : event.angleDelta.y
                    const step = dx / 120 * 80
                    const maxX = Math.max(0, hList.contentWidth - hList.width)
                    hList.contentX = Math.max(0, Math.min(maxX, hList.contentX - step))
                    event.accepted = true
                }
            }

            delegate: ColumnLayout {
                id: groupCol
                required property int index
                required property var modelData

                height: hList.height
                width: 200
                spacing: Size.spacing.sm

                readonly property int groupIndex: index
                readonly property bool groupFocused: groupIndex === root.focusGroup

                Text {
                    Layout.alignment: Qt.AlignHCenter
                    readonly property string monTag: (root.displayedAllScreens && root.canFilterScreen)
                        ? HyprService.workspaceMonitorName(groupCol.modelData.ws)
                        : ""
                    text: "工作区 " + HyprService.workspaceLabel(groupCol.modelData.ws)
                        + (monTag.length > 0 ? (" · " + monTag) : "")
                    color: groupCol.groupFocused
                        ? ThemeColors.backgroundText
                        : ThemeColors.textMuted
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.bodySmall
                    font.bold: groupCol.groupFocused
                }

                ListView {
                    id: vList
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: groupCol.modelData.wins
                    spacing: Size.spacing.sm
                    boundsBehavior: Flickable.StopAtBounds
                    cacheBuffer: 32
                    reuseItems: true

                    Connections {
                        target: root
                        function onFocusScrollNonceChanged() {
                            if (groupCol.groupFocused)
                                vList.positionViewAtIndex(root.focusItem, ListView.Contain)
                        }
                    }

                    delegate: Item {
                        id: card
                        required property int index
                        required property var modelData

                        width: vList.width
                        height: Size.island.switcherCardHeight

                        // 复用时清掉上一个窗口留下的图标失败状态
                        ListView.onReused: winIcon.iconFailed = false

                        readonly property bool focused: groupCol.groupFocused
                            && index === root.focusItem
                        readonly property var win: modelData
                        readonly property var wayland: HyprService.windowCaptureSource(win)
                        // 仅视口附近建 Screencopy，滑出即拆 dmabuf（图标兜底仍在）
                        readonly property bool nearView: {
                            const cy = vList.contentY
                            const vh = vList.height
                            const y = card.y
                            return (y + card.height) > (cy - 24) && y < (cy + vh + 24)
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: Size.rounding.lg
                            color: card.focused
                                ? ThemeColors.primaryContainer
                                : ThemeColors.night.surface
                            border.width: card.focused ? 1.5 : 1
                            border.color: card.focused
                                ? ThemeColors.primary
                                : ThemeColors.night.border
                            Behavior on color { CAnim {} }
                            Behavior on border.color { CAnim {} }

                            Rectangle {
                                visible: card.focused
                                anchors.top: parent.top
                                anchors.topMargin: 1
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.max(0, parent.width * 0.56)
                                height: 1
                                z: 5
                                opacity: 0.85
                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: 0.0;  color: Qt.rgba(1, 1, 1, 0) }
                                    GradientStop { position: 0.34; color: ThemeColors.night.hairlineStart }
                                    GradientStop { position: 0.66; color: ThemeColors.night.hairlineEnd }
                                    GradientStop { position: 1.0;  color: Qt.rgba(1, 1, 1, 0) }
                                }
                            }
                        }

                        Item {
                            id: thumbBox
                            anchors.fill: parent
                            anchors.margins: 6
                            anchors.bottomMargin: 26
                            clip: true

                            Loader {
                                id: thumbLoader
                                anchors.fill: parent
                                active: !!card.wayland && (card.nearView || card.focused)
                                sourceComponent: Component {
                                    ScreencopyView {
                                        id: thumb
                                        anchors.fill: parent
                                        captureSource: card.wayland
                                        live: card.focused
                                        paintCursor: false
                                        visible: hasContent
                                        smooth: true

                                        // 等 recording context 就绪再抓帧，避免 spam WARN
                                        Timer {
                                            id: stillDelay
                                            interval: 80
                                            repeat: false
                                            onTriggered: {
                                                if (thumb.captureSource && !thumb.live
                                                        && !thumb.hasContent)
                                                    thumb.captureFrame()
                                            }
                                        }
                                        Timer {
                                            id: retry
                                            interval: 220
                                            repeat: false
                                            onTriggered: {
                                                if (thumb.captureSource && !thumb.live
                                                        && !thumb.hasContent)
                                                    thumb.captureFrame()
                                            }
                                        }

                                        function scheduleStill() {
                                            if (!captureSource || live || hasContent)
                                                return
                                            stillDelay.restart()
                                            retry.restart()
                                        }

                                        onCaptureSourceChanged: scheduleStill()
                                        onLiveChanged: {
                                            if (!live)
                                                scheduleStill()
                                        }
                                        Component.onCompleted: scheduleStill()
                                    }
                                }
                            }

                            Image {
                                id: winIcon
                                anchors.centerIn: parent
                                width: 36
                                height: 36
                                // 走绑定而不是在 onStatusChanged 里写 source：后者是赋值，
                                // 会把这条绑定打死，此后窗口换了图标也更新不了
                                property bool iconFailed: false

                                source: iconFailed
                                    ? HyprService.fallbackIcon
                                    : HyprService.windowIcon(card.win)
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                cache: true
                                sourceSize: Qt.size(72, 72)
                                visible: (!thumbLoader.item || !thumbLoader.item.hasContent)
                                    && status !== Image.Error
                                onStatusChanged: {
                                    if (status === Image.Error)
                                        iconFailed = true
                                }
                            }
                        }

                        Text {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: 6
                            elide: Text.ElideRight
                            horizontalAlignment: Text.AlignHCenter
                            text: HyprService.windowTitle(card.win)
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelSmall
                            color: card.focused
                                ? ThemeColors.backgroundText
                                : ThemeColors.textMuted
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.focusGroup = groupCol.groupIndex
                                root.focusItem = card.index
                                root.activateFocused()
                            }
                        }
                    }
                }
            }
        }
    }
}
