// ShotCard — 截图管理器主卡（顶栏筛选 + 左虚拟化分页缩略图网格 + 右拓扑拼图/详情台）
// 使用 FocusScope + forceActiveFocus 承接全套键盘导航：
//   ←→↑↓ 选图（自动滚入视野并触发翻页） · Enter 复制 · S 拼图 · 1-4 切筛选 · M 切月份 · O 打开目录 · Del 删

import Qt5Compat.GraphicalEffects
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Components
import qs.data.service
import qs.data.state

FocusScope {
    id: root

    property var sharedState: null
    readonly property int cardHeight: sharedState ? sharedState.panelHeight : 532

    implicitHeight: cardHeight
    focus: true

    Component.onCompleted: Qt.callLater(root.forceActiveFocus)

    Connections {
        target: root.sharedState
        function onFocusTickChanged() { Qt.callLater(root.forceActiveFocus) }
        function onNavTickChanged() {
            if (!root.sharedState)
                return
            if (root.sharedState.navImmediate) {
                gridView.snapToTop()
                return
            }
            const idx = root.sharedState.selectedIndex
            gridView.ensureIndexVisible(idx)
            if (Shots.hasMore && !Shots.loading && idx >= gridView.count - 8)
                Shots.loadMore()
        }
    }

    function formatTime(ts) {
        const n = Number(ts) || 0
        if (n <= 0)
            return "—"
        const d = new Date(n * 1000)
        const pad = v => (v < 10 ? "0" + v : String(v))
        return pad(d.getMonth() + 1) + "/" + pad(d.getDate())
            + " " + pad(d.getHours()) + ":" + pad(d.getMinutes())
    }

    function formatSize(bytes) {
        const b = Number(bytes) || 0
        if (b <= 0)
            return "—"
        if (b >= 1048576)
            return (b / 1048576).toFixed(1) + " MB"
        if (b >= 1024)
            return Math.round(b / 1024) + " KB"
        return b + " B"
    }

    function kindBadge(item) {
        if (!item)
            return ""
        if (Number(item.output_count) > 1)
            return String(item.output_count) + " 屏"
        if (item.kind === "region")
            return "区域"
        if (item.kind === "stitch")
            return "拼图"
        return ""
    }

    function cycleMonth() {
        const ms = Shots.months || []
        if (ms.length === 0)
            return
        if (Shots.monthFilter === "all" || Shots.monthFilter === "") {
            Shots.setMonth(ms[0])
            return
        }
        const idx = ms.indexOf(Shots.monthFilter)
        if (idx < 0 || idx + 1 >= ms.length)
            Shots.setMonth("all")
        else
            Shots.setMonth(ms[idx + 1])
    }

    Keys.priority: Keys.BeforeItem
    Keys.onPressed: (e) => {
        if (!sharedState)
            return
        const cols = Math.max(1, gridView.cols)
        if (e.key === Qt.Key_Left) {
            sharedState.select(sharedState.selectedIndex - 1, true)
            e.accepted = true
        } else if (e.key === Qt.Key_Right) {
            sharedState.select(sharedState.selectedIndex + 1, true)
            e.accepted = true
        } else if (e.key === Qt.Key_Up) {
            sharedState.select(sharedState.selectedIndex - cols, true)
            e.accepted = true
        } else if (e.key === Qt.Key_Down) {
            sharedState.select(sharedState.selectedIndex + cols, true)
            e.accepted = true
        } else if (e.key === Qt.Key_Home) {
            sharedState.select(0, true)
            e.accepted = true
        } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
            sharedState.copyCurrent()
            e.accepted = true
        } else if (e.key === Qt.Key_C) {
            sharedState.copyCurrent()
            e.accepted = true
        } else if (e.key === Qt.Key_S) {
            if (inspector.isBundle)
                sharedState.stitchCurrent()
            else
                sharedState.copyCurrent()
            e.accepted = true
        } else if (e.key === Qt.Key_1) {
            Shots.setKind("all")
            e.accepted = true
        } else if (e.key === Qt.Key_2) {
            Shots.setKind("bundle")
            e.accepted = true
        } else if (e.key === Qt.Key_3) {
            Shots.setKind("region")
            e.accepted = true
        } else if (e.key === Qt.Key_4) {
            Shots.setKind("stitch")
            e.accepted = true
        } else if (e.key === Qt.Key_M) {
            root.cycleMonth()
            e.accepted = true
        } else if (e.key === Qt.Key_O) {
            Shots.openDir(sharedState.selectedItem ? sharedState.selectedItem.path : "")
            e.accepted = true
        } else if (e.key === Qt.Key_Delete) {
            e.accepted = true
            if (e.isAutoRepeat)
                return
            sharedState.deleteCurrent()
        }
    }

    // 点卡片内空白处始终保活键盘焦点，且阻断穿透到 RailPage 关窗
    MouseArea {
        anchors.fill: parent
        onClicked: root.forceActiveFocus()
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Size.spacing.md
        spacing: Size.spacing.sm

        // ---- 顶栏：类型筛选胶囊 + 月份 + 快捷截屏 / 打开目录 ----
        RowLayout {
            Layout.fillWidth: true
            spacing: Size.spacing.sm

            Rectangle {
                id: kindTrack
                implicitWidth: kindRow.implicitWidth + 6
                implicitHeight: 30
                radius: Size.rounding.full
                color: ThemeColors.surfaceContainerHigh
                border.width: 1
                border.color: ThemeColors.outlineVariant

                Row {
                    id: kindRow
                    anchors.centerIn: parent
                    spacing: 2

                    Repeater {
                        model: [
                            { id: "all", label: "全部" },
                            { id: "bundle", label: "多屏包" },
                            { id: "region", label: "区域" },
                            { id: "stitch", label: "拼图" }
                        ]

                        Rectangle {
                            required property var modelData
                            readonly property bool active: Shots.kindFilter === modelData.id
                            width: kLbl.implicitWidth + 16
                            height: 24
                            radius: Size.rounding.full
                            color: active ? ThemeColors.primaryContainer : "transparent"
                            Behavior on color { CAnim {} }

                            Text {
                                id: kLbl
                                anchors.centerIn: parent
                                text: modelData.label
                                font.family: Size.fontSans
                                font.pixelSize: Size.fontSize.labelSmall
                                font.bold: active
                                color: active
                                    ? ThemeColors.primaryContainerText
                                    : ThemeColors.textMuted
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    Shots.setKind(modelData.id)
                                    root.forceActiveFocus()
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                visible: (Shots.months || []).length > 0
                implicitWidth: mRow.implicitWidth + 16
                implicitHeight: 30
                radius: Size.rounding.full
                color: Shots.monthFilter !== "all"
                    ? ThemeColors.primaryContainer
                    : ThemeColors.surfaceContainerHigh
                border.width: 1
                border.color: ThemeColors.outlineVariant

                Row {
                    id: mRow
                    anchors.centerIn: parent
                    spacing: 4
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "calendar_month"
                        font.family: Size.fontIcon
                        font.pixelSize: Size.iconSize.sm
                        color: Shots.monthFilter !== "all"
                            ? ThemeColors.primaryContainerText
                            : ThemeColors.textMuted
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Shots.monthFilter === "all" ? "全部月份" : Shots.monthFilter
                        font.family: Size.fontSans
                        font.pixelSize: Size.fontSize.labelSmall
                        font.bold: Shots.monthFilter !== "all"
                        color: Shots.monthFilter !== "all"
                            ? ThemeColors.primaryContainerText
                            : ThemeColors.textMuted
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.cycleMonth()
                        root.forceActiveFocus()
                    }
                }
            }

            Text {
                Layout.fillWidth: true
                text: Shots.statusHint.length > 0
                    ? Shots.statusHint
                    : (Shots.error.length > 0
                        ? Shots.error
                        : ("共 " + Shots.total + " 张"
                           + (Shots.bundleCount > 0 ? (" · 多屏 " + Shots.bundleCount) : "")))
                color: Shots.statusHint.length > 0
                    ? ThemeColors.primary
                    : (Shots.error.length > 0 ? ThemeColors.error : ThemeColors.textMuted)
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.labelSmall
                elide: Text.ElideRight
            }

            Row {
                spacing: Size.spacing.xs

                QslActionChip {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "screenshot_monitor"
                    text: "全屏"
                    filled: true
                    onClicked: if (root.sharedState) root.sharedState.triggerCapture("full")
                }
                QslActionChip {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "crop"
                    text: "区域"
                    filled: true
                    onClicked: if (root.sharedState) root.sharedState.triggerCapture("region")
                }
                QslIconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    icon: "folder_open"
                    buttonSize: 30
                    iconSize: Size.iconSize.md
                    onClicked: {
                        Shots.openDir(
                            root.sharedState && root.sharedState.selectedItem
                                ? root.sharedState.selectedItem.path : "")
                        root.forceActiveFocus()
                    }
                }
            }
        }

        // ---- 主体两栏：左分页网格 + 右拓扑拼图/详情 ----
        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: Size.spacing.md

            // 左栏：虚拟化分页缩略图网格
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 280
                radius: Size.rounding.lg
                color: ThemeColors.surfaceContainerLow
                clip: true

                // 网格所有缩略图格共享同一份圆角遮罩纹理（仅 1 张 FBO，消除每格独立 mask 纹理开销）
                Rectangle {
                    id: thumbMaskRect
                    width: Math.max(1, gridView.cellWidth - 16)
                    height: Math.max(1, gridView.cellHeight - 37)
                    radius: Size.rounding.sm
                    color: "#000000"
                    visible: false
                }
                ShaderEffectSource {
                    id: thumbMaskSource
                    width: thumbMaskRect.width
                    height: thumbMaskRect.height
                    sourceItem: thumbMaskRect
                    smooth: true
                    visible: false
                }

                GridView {
                    id: gridView
                    anchors.fill: parent
                    anchors.margins: Size.spacing.xs
                    readonly property int cols: Math.max(2, Math.floor(width / 150))
                    cellWidth: Math.floor(width / cols)
                    cellHeight: 126
                    // 预热上下 ~9 行 + 复用 delegate，高速滚动零同步建组件卡顿
                    cacheBuffer: 1100
                    reuseItems: true
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    flickDeceleration: 2400
                    maximumFlickVelocity: 3600
                    pixelAligned: true
                    highlightRangeMode: GridView.NoHighlightRange
                    highlightFollowsCurrentItem: false
                    model: Shots.rows

                    property real scrollTargetY: 0

                    function scrollMinY() {
                        return gridView.originY
                    }

                    function scrollMaxY() {
                        return Math.max(gridView.originY,
                            gridView.originY + gridView.contentHeight - gridView.height)
                    }

                    function clampScrollY(y) {
                        return Math.max(scrollMinY(), Math.min(scrollMaxY(), y))
                    }

                    function snapToTop() {
                        gridScrollAnim.stop()
                        gridView.contentY = scrollMinY()
                        scrollTargetY = gridView.contentY
                    }

                    function animateScrollTo(targetY, dur) {
                        const clamped = clampScrollY(targetY)
                        scrollTargetY = clamped
                        if (Math.abs(gridView.contentY - clamped) < 0.5) {
                            gridScrollAnim.stop()
                            gridView.contentY = clamped
                            return
                        }
                        gridScrollAnim.stop()
                        gridScrollAnim.duration = dur !== undefined ? dur : 240
                        gridScrollAnim.from = gridView.contentY
                        gridScrollAnim.to = clamped
                        gridScrollAnim.start()
                    }

                    function ensureIndexVisible(idx) {
                        if (idx < 0 || idx >= gridView.count || gridView.height <= 0)
                            return
                        const row = Math.floor(idx / Math.max(1, gridView.cols))
                        const topY = gridView.originY + row * gridView.cellHeight
                        const bottomY = topY + gridView.cellHeight
                        const margin = 24
                        const curTop = gridScrollAnim.running ? scrollTargetY : gridView.contentY
                        const curBottom = curTop + gridView.height
                        if (topY < curTop + margin)
                            animateScrollTo(topY - margin, 180)
                        else if (bottomY > curBottom - margin)
                            animateScrollTo(bottomY + margin - gridView.height, 180)
                    }

                    function maybePrefetch(yPos) {
                        if (Shots.hasMore && !Shots.loading
                                && gridView.contentHeight > 0
                                && yPos + gridView.height >= gridView.originY + gridView.contentHeight - 520) {
                            Shots.loadMore()
                        }
                    }

                    NumberAnimation {
                        id: gridScrollAnim
                        target: gridView
                        property: "contentY"
                        duration: 240
                        easing.type: Easing.OutQuart
                    }

                    onDraggingChanged: if (dragging) gridScrollAnim.stop()
                    onFlickingChanged: if (flicking) gridScrollAnim.stop()
                    onContentYChanged: maybePrefetch(contentY)

                    // 高刷丝滑滚轮：触控板 pixelDelta 1:1 跟手；离散鼠标滚轮走 OutQuart 缓动累加，
                    // 反向立刻切向，并在接近底部前提前预取下一页（原地追加绝不跳顶）
                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: (event) => {
                            if (gridView.contentHeight <= gridView.height) {
                                event.accepted = false
                                return
                            }
                            if (event.pixelDelta && event.pixelDelta.y !== 0) {
                                gridScrollAnim.stop()
                                gridView.contentY = gridView.clampScrollY(
                                    gridView.contentY - event.pixelDelta.y)
                                gridView.scrollTargetY = gridView.contentY
                                gridView.maybePrefetch(gridView.contentY)
                                event.accepted = true
                                return
                            }
                            const dy = event.angleDelta.y
                            if (dy === 0)
                                return
                            const delta = -(dy / 120) * 140
                            const remaining = gridView.scrollTargetY - gridView.contentY
                            const reversed = gridScrollAnim.running && (remaining * delta < 0)
                            const base = (gridScrollAnim.running && !reversed)
                                ? gridView.scrollTargetY : gridView.contentY
                            const nextY = gridView.clampScrollY(base + delta)
                            gridView.animateScrollTo(nextY, 240)
                            gridView.maybePrefetch(nextY)
                            event.accepted = true
                        }
                    }

                    ScrollBar.vertical: ScrollBar {
                        id: gridVScroll
                        policy: gridView.contentHeight > gridView.height
                            ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
                        width: 5
                        contentItem: Rectangle {
                            implicitWidth: 4
                            radius: Size.rounding.full
                            color: ThemeColors.withAlpha(ThemeColors.textMuted,
                                gridVScroll.pressed ? 0.72 : 0.42)
                            opacity: (gridVScroll.active || gridScrollAnim.running) ? 1 : 0
                            Behavior on opacity {
                                Anim { type: Anim.EffectsFast }
                            }
                        }
                        background: Item {}
                    }

                    delegate: Item {
                        id: cell
                        required property int index
                        required property var shot
                        readonly property var itemData: shot
                        width: gridView.cellWidth
                        height: gridView.cellHeight

                        readonly property bool selected:
                            root.sharedState && root.sharedState.selectedIndex === index
                        readonly property string badgeText: root.kindBadge(itemData)

                        Rectangle {
                            id: cellCard
                            anchors.fill: parent
                            anchors.margins: 4
                            radius: Size.rounding.md
                            color: selected
                                ? ThemeColors.primaryContainer
                                : ThemeColors.surfaceContainerHigh
                            border.width: selected ? 2 : 1
                            border.color: selected
                                ? ThemeColors.primary
                                : ThemeColors.outlineVariant

                            // 独立缩略图槽：clip + 全局共享 OpacityMask 真正圆角裁切，绝不溢出到 metaBar 或卡外
                            Item {
                                id: thumbBox
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: metaBar.top
                                anchors.topMargin: 4
                                anchors.leftMargin: 4
                                anchors.rightMargin: 4
                                anchors.bottomMargin: 2
                                clip: true

                                Rectangle {
                                    anchors.fill: parent
                                    radius: Size.rounding.sm
                                    color: ThemeColors.surfaceContainer
                                }

                                Image {
                                    id: cellThumb
                                    anchors.fill: parent
                                    clip: true
                                    source: cell.itemData && cell.itemData.thumb
                                        ? ("file://" + cell.itemData.thumb) : ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    smooth: true
                                    mipmap: true
                                    cache: true
                                    sourceSize: Qt.size(260, 180)
                                    visible: status === Image.Ready
                                    layer.enabled: status === Image.Ready && width > 0 && height > 0
                                    layer.smooth: true
                                    layer.effect: OpacityMask {
                                        maskSource: thumbMaskSource
                                    }
                                }

                                // 左上多屏/类型角标
                                Rectangle {
                                    visible: cell.badgeText.length > 0
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.margins: 5
                                    width: bTxt.implicitWidth + 10
                                    height: 18
                                    radius: Size.rounding.full
                                    color: (cell.itemData && Number(cell.itemData.output_count) > 1)
                                        ? ThemeColors.primary
                                        : Qt.rgba(0, 0, 0, 0.58)

                                    Text {
                                        id: bTxt
                                        anchors.centerIn: parent
                                        text: cell.badgeText
                                        color: (cell.itemData && Number(cell.itemData.output_count) > 1)
                                            ? ThemeColors.primaryText
                                            : "#ffffff"
                                        font.family: Size.fontSans
                                        font.pixelSize: Size.fontSize.labelSmall
                                        font.bold: true
                                    }
                                }
                            }

                            // 底部信息条（位于 cellCard 内圆角之上，不遮挡边框）
                            Item {
                                id: metaBar
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.leftMargin: 6
                                anchors.rightMargin: 6
                                anchors.bottomMargin: 3
                                height: 20

                                RowLayout {
                                    anchors.fill: parent
                                    spacing: 4

                                    Text {
                                        Layout.fillWidth: true
                                        text: root.formatTime(cell.itemData ? cell.itemData.created_at : 0)
                                        color: selected
                                            ? ThemeColors.primaryContainerText
                                            : ThemeColors.backgroundText
                                        font.family: Size.fontMono
                                        font.pixelSize: Size.fontSize.labelSmall
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: (cell.itemData && Number(cell.itemData.width) > 0 && Number(cell.itemData.height) > 0)
                                            ? (cell.itemData.width + "×" + cell.itemData.height) : ""
                                        color: ThemeColors.textMuted
                                        font.family: Size.fontMono
                                        font.pixelSize: Size.fontSize.labelSmall
                                    }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.sharedState)
                                        root.sharedState.select(cell.index, false)
                                    root.forceActiveFocus()
                                }
                                onDoubleClicked: {
                                    if (root.sharedState) {
                                        root.sharedState.select(cell.index, false)
                                        root.sharedState.copyCurrent()
                                    }
                                    root.forceActiveFocus()
                                }
                            }
                        }
                    }

                    footer: Item {
                        width: gridView.width
                        height: (Shots.hasMore || Shots.loading) ? 36 : 8
                        Text {
                            anchors.centerIn: parent
                            visible: Shots.loading || Shots.hasMore
                            text: Shots.loading ? "加载中..." : "继续向下滚动加载更多"
                            color: ThemeColors.textMuted
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelSmall
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: Shots.count === 0 && !Shots.loading
                    text: "暂无匹配的截图记录"
                    color: ThemeColors.textMuted
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.bodyMedium
                }
            }

            // 右栏：选中详情与多屏拓扑拼图台
            Rectangle {
                id: inspector
                Layout.fillHeight: true
                Layout.preferredWidth: 320
                Layout.minimumWidth: 260
                Layout.maximumWidth: 360
                radius: Size.rounding.lg
                color: ThemeColors.surfaceContainerLow

                readonly property var cur: root.sharedState ? root.sharedState.selectedItem : null
                readonly property bool isBundle: !!(cur && Array.isArray(cur.outputs) && cur.outputs.length > 1)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: Size.spacing.sm
                    spacing: Size.spacing.sm
                    visible: !!inspector.cur

                    // 1) 多屏拓扑交互小地图（多屏包时显示）
                    Rectangle {
                        id: topoStage
                        visible: inspector.isBundle
                        Layout.fillWidth: true
                        Layout.preferredHeight: 196
                        radius: Size.rounding.md
                        color: ThemeColors.surfaceContainerHigh
                        border.width: 1
                        border.color: ThemeColors.outlineVariant
                        clip: true

                        readonly property var bounds: {
                            const outs = (inspector.cur && inspector.cur.outputs) ? inspector.cur.outputs : []
                            if (outs.length === 0)
                                return { minX: 0, minY: 0, spanW: 1, spanH: 1 }
                            let minX = outs[0].x
                            let minY = outs[0].y
                            let maxX = outs[0].x + outs[0].width
                            let maxY = outs[0].y + outs[0].height
                            for (let i = 1; i < outs.length; i++) {
                                minX = Math.min(minX, outs[i].x)
                                minY = Math.min(minY, outs[i].y)
                                maxX = Math.max(maxX, outs[i].x + outs[i].width)
                                maxY = Math.max(maxY, outs[i].y + outs[i].height)
                            }
                            return {
                                minX: minX,
                                minY: minY,
                                spanW: Math.max(1, maxX - minX),
                                spanH: Math.max(1, maxY - minY)
                            }
                        }
                        readonly property real mapScale: Math.min(
                            (width - 24) / bounds.spanW,
                            (height - 34) / bounds.spanH
                        )
                        readonly property real offX: (width - bounds.spanW * mapScale) / 2
                        readonly property real offY: (height - 16 - bounds.spanH * mapScale) / 2

                        Repeater {
                            model: inspector.cur ? (inspector.cur.outputs || []) : []

                            Rectangle {
                                id: monBox
                                required property var modelData
                                readonly property bool ready: !!(modelData && modelData.file && modelData.file.length > 0)
                                readonly property bool checked: ready && root.sharedState
                                    && root.sharedState.checkedOutputs[modelData.name] !== false

                                x: Math.round(topoStage.offX + (modelData.x - topoStage.bounds.minX) * topoStage.mapScale)
                                y: Math.round(topoStage.offY + (modelData.y - topoStage.bounds.minY) * topoStage.mapScale)
                                width: Math.max(24, Math.round(modelData.width * topoStage.mapScale))
                                height: Math.max(24, Math.round(modelData.height * topoStage.mapScale))
                                radius: Size.rounding.sm
                                color: ThemeColors.surfaceContainer
                                border.width: checked ? 2 : 1
                                border.color: checked ? ThemeColors.primary : ThemeColors.outlineVariant
                                opacity: checked ? 1.0 : 0.45

                                Item {
                                    id: monImgWrap
                                    anchors.fill: parent
                                    anchors.margins: 2
                                    clip: true

                                    Image {
                                        anchors.fill: parent
                                        clip: true
                                        source: modelData.thumb ? ("file://" + modelData.thumb) : ""
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        smooth: true
                                        cache: true
                                        sourceSize: Qt.size(220, 220)
                                        layer.enabled: status === Image.Ready && width > 0 && height > 0
                                        layer.smooth: true
                                        layer.effect: OpacityMask {
                                            maskSource: Item {
                                                width: monImgWrap.width
                                                height: monImgWrap.height
                                                Rectangle {
                                                    anchors.fill: parent
                                                    radius: Math.max(2, Size.rounding.sm - 2)
                                                    color: "#000000"
                                                }
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.bottom: parent.bottom
                                    anchors.margins: 4
                                    width: oLbl.implicitWidth + 10
                                    height: 18
                                    radius: Size.rounding.full
                                    color: checked ? ThemeColors.primary : Qt.rgba(0, 0, 0, 0.65)
                                    Text {
                                        id: oLbl
                                        anchors.centerIn: parent
                                        text: modelData.name + (modelData.focused ? " ★" : "")
                                        color: checked ? ThemeColors.primaryText : "#ffffff"
                                        font.family: Size.fontMono
                                        font.pixelSize: Size.fontSize.labelSmall
                                        font.bold: true
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: ready
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.sharedState)
                                            root.sharedState.toggleOutput(modelData.name)
                                        root.forceActiveFocus()
                                    }
                                }
                            }
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 4
                            text: "点击屏幕勾选参与拼图的分片"
                            color: ThemeColors.textMuted
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelSmall
                        }
                    }

                    // 2) 单图大预览（非多屏包时显示，按比例完整可见且圆角裁切）
                    Rectangle {
                        id: previewBox
                        visible: !inspector.isBundle
                        Layout.fillWidth: true
                        Layout.preferredHeight: 220
                        radius: Size.rounding.md
                        color: ThemeColors.surfaceContainerHigh
                        border.width: 1
                        border.color: ThemeColors.outlineVariant

                        Item {
                            id: previewImgWrap
                            anchors.fill: parent
                            anchors.margins: 6
                            clip: true

                            Image {
                                id: previewImg
                                anchors.fill: parent
                                clip: true
                                source: inspector.cur && inspector.cur.thumb
                                    ? ("file://" + inspector.cur.thumb) : ""
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                smooth: true
                                cache: true
                                sourceSize: Qt.size(480, 340)
                                layer.enabled: status === Image.Ready && paintedWidth > 0 && paintedHeight > 0
                                layer.smooth: true
                                layer.effect: OpacityMask {
                                    maskSource: Item {
                                        width: previewImg.width
                                        height: previewImg.height
                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: previewImg.paintedWidth
                                            height: previewImg.paintedHeight
                                            radius: Size.rounding.sm
                                            color: "#000000"
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 3) 多屏包单屏快捷复制按钮行
                    Flow {
                        visible: inspector.isBundle
                        Layout.fillWidth: true
                        spacing: Size.spacing.xs

                        Repeater {
                            model: inspector.cur ? (inspector.cur.outputs || []) : []
                            delegate: QslActionChip {
                                required property var modelData
                                visible: !!(modelData && modelData.file && modelData.file.length > 0)
                                icon: "content_copy"
                                text: "仅复制 " + modelData.name
                                filled: true
                                onClicked: {
                                    Shots.copyFile(modelData.file)
                                    root.forceActiveFocus()
                                }
                            }
                        }
                    }

                    // 4) 拼图底色选择（仅多屏包）
                    RowLayout {
                        visible: inspector.isBundle
                        Layout.fillWidth: true
                        spacing: Size.spacing.xs

                        Text {
                            text: "底色"
                            color: ThemeColors.textMuted
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.labelSmall
                        }

                        Repeater {
                            model: [
                                { id: "transparent", label: "透明" },
                                { id: "cream", label: "奶油" },
                                { id: "dark", label: "深色" }
                            ]

                            Rectangle {
                                required property var modelData
                                readonly property bool active: root.sharedState
                                    && root.sharedState.stitchBg === modelData.id
                                width: bgTxt.implicitWidth + 14
                                height: 24
                                radius: Size.rounding.full
                                color: active
                                    ? ThemeColors.primaryContainer
                                    : ThemeColors.surfaceContainerHigh
                                border.width: 1
                                border.color: active ? ThemeColors.primary : ThemeColors.outlineVariant

                                Text {
                                    id: bgTxt
                                    anchors.centerIn: parent
                                    text: modelData.label
                                    color: active
                                        ? ThemeColors.primaryContainerText
                                        : ThemeColors.textMuted
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.labelSmall
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (root.sharedState)
                                            root.sharedState.stitchBg = modelData.id
                                        root.forceActiveFocus()
                                    }
                                }
                            }
                        }

                        Item { Layout.fillWidth: true }
                    }

                    // 元数据摘要
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            text: inspector.cur ? (inspector.cur.filename || "") : ""
                            color: ThemeColors.backgroundText
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.titleSmall
                            font.bold: true
                            elide: Text.ElideMiddle
                        }
                        Text {
                            Layout.fillWidth: true
                            text: inspector.cur
                                ? (root.formatTime(inspector.cur.created_at)
                                   + " · " + inspector.cur.width + "×" + inspector.cur.height
                                   + " · " + root.formatSize(inspector.cur.size_bytes))
                                : ""
                            color: ThemeColors.textMuted
                            font.family: Size.fontMono
                            font.pixelSize: Size.fontSize.labelSmall
                            elide: Text.ElideRight
                        }
                    }

                    Item { Layout.fillHeight: true }

                    // 主动作按钮行
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Size.spacing.xs

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 36
                            radius: Size.rounding.md
                            color: ThemeColors.primary
                            opacity: Shots.stitching ? 0.65 : 1.0

                            Row {
                                anchors.centerIn: parent
                                spacing: 6
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: inspector.isBundle ? "view_quilt" : "content_copy"
                                    font.family: Size.fontIcon
                                    font.pixelSize: Size.iconSize.md
                                    color: ThemeColors.primaryText
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: inspector.isBundle
                                        ? (Shots.stitching ? "拼接中..." : "拼接所选并复制 (S)")
                                        : "复制到剪贴板 (Enter)"
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.bodySmall
                                    font.bold: true
                                    color: ThemeColors.primaryText
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                enabled: !Shots.stitching
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (!root.sharedState)
                                        return
                                    if (inspector.isBundle)
                                        root.sharedState.stitchCurrent()
                                    else
                                        root.sharedState.copyCurrent()
                                    root.forceActiveFocus()
                                }
                            }
                        }

                        Rectangle {
                            Layout.preferredWidth: delRow.implicitWidth + 18
                            Layout.preferredHeight: 36
                            radius: Size.rounding.md
                            color: (root.sharedState && root.sharedState.deleteArmed)
                                ? ThemeColors.error
                                : ThemeColors.surfaceContainerHigh

                            Row {
                                id: delRow
                                anchors.centerIn: parent
                                spacing: 4
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "delete"
                                    font.family: Size.fontIcon
                                    font.pixelSize: Size.iconSize.md
                                    color: (root.sharedState && root.sharedState.deleteArmed)
                                        ? ThemeColors.errorText
                                        : ThemeColors.textMuted
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: !!(root.sharedState && root.sharedState.deleteArmed)
                                    text: "确认删"
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.labelSmall
                                    font.bold: true
                                    color: ThemeColors.errorText
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.sharedState)
                                        root.sharedState.deleteCurrent()
                                    root.forceActiveFocus()
                                }
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: parent
                    visible: !inspector.cur
                    text: "选择左侧截图查看详情"
                    color: ThemeColors.textMuted
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.bodySmall
                }
            }
        }

        // 底栏极简键位提示条
        Text {
            Layout.fillWidth: true
            text: "←→↑↓ 选择  ·  Enter/C 复制  ·  S 拼图  ·  1-4 筛选  ·  M 月份  ·  O 目录  ·  Del 删除  ·  Esc 关闭"
            color: ThemeColors.textMuted
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.labelSmall
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
        }
    }
}
