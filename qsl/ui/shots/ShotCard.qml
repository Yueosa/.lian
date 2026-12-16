// ShotCard — 截图管理器主卡（顶栏筛选 + 左虚拟化分页缩略图网格 + 右拓扑拼图/详情台）

import QtQuick
import QtQuick.Layouts
import qs.Components
import qs.data.service
import qs.data.state

Item {
    id: root

    property var sharedState: null
    readonly property int cardHeight: sharedState ? sharedState.panelHeight : 520
    readonly property bool compactLayout: width < 660

    implicitHeight: cardHeight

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

    Keys.onPressed: (e) => {
        if (!sharedState)
            return
        const cols = Math.max(1, Math.floor(gridView.width / gridView.cellWidth))
        if (e.key === Qt.Key_Left) {
            sharedState.select(sharedState.selectedIndex - 1)
            e.accepted = true
        } else if (e.key === Qt.Key_Right) {
            sharedState.select(sharedState.selectedIndex + 1)
            e.accepted = true
        } else if (e.key === Qt.Key_Up) {
            sharedState.select(sharedState.selectedIndex - cols)
            e.accepted = true
        } else if (e.key === Qt.Key_Down) {
            sharedState.select(sharedState.selectedIndex + cols)
            e.accepted = true
        } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
            sharedState.copyCurrent()
            e.accepted = true
        } else if (e.key === Qt.Key_Delete) {
            sharedState.deleteCurrent()
            e.accepted = true
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Size.spacing.md
        spacing: Size.spacing.sm

        // ---- 顶栏：类型筛选胶囊 + 月份 + 快捷截屏 / 打开目录 ----
        RowLayout {
            Layout.fillWidth: true
            spacing: Size.spacing.sm

            // 类型分段滑块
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
                                onClicked: Shots.setKind(modelData.id)
                            }
                        }
                    }
                }
            }

            // 月份切换胶囊（点击在「全部 / 最近各月」间循环）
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
                    onClicked: root.cycleMonth()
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

            // 快捷操作按钮组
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
                    onClicked: Shots.openDir(
                        root.sharedState && root.sharedState.selectedItem
                            ? root.sharedState.selectedItem.path : "")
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
                Layout.preferredWidth: Math.round(parent.width * 0.58)
                radius: Size.rounding.lg
                color: ThemeColors.surfaceContainerLow
                clip: true

                GridView {
                    id: gridView
                    anchors.fill: parent
                    anchors.margins: Size.spacing.xs
                    readonly property int cols: Math.max(2, Math.floor(width / 148))
                    cellWidth: Math.floor(width / cols)
                    cellHeight: 122
                    cacheBuffer: 260
                    clip: true
                    model: Shots.items

                    onContentYChanged: {
                        if (Shots.hasMore && !Shots.loading
                                && contentHeight > 0
                                && contentY + height >= contentHeight - 240) {
                            Shots.loadMore()
                        }
                    }

                    delegate: Item {
                        id: cell
                        required property int index
                        required property var modelData
                        width: gridView.cellWidth
                        height: gridView.cellHeight

                        readonly property bool selected:
                            root.sharedState && root.sharedState.selectedIndex === index
                        readonly property string badgeText: root.kindBadge(modelData)

                        Rectangle {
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
                            clip: true

                            Image {
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: metaBar.top
                                anchors.margins: 2
                                source: modelData && modelData.thumb
                                    ? ("file://" + modelData.thumb) : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: false
                                sourceSize: Qt.size(220, 140)
                            }

                            // 左上多屏/类型角标
                            Rectangle {
                                visible: cell.badgeText.length > 0
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.margins: 6
                                width: bTxt.implicitWidth + 10
                                height: 18
                                radius: Size.rounding.full
                                color: Number(modelData.output_count) > 1
                                    ? ThemeColors.primary
                                    : Qt.rgba(0, 0, 0, 0.58)

                                Text {
                                    id: bTxt
                                    anchors.centerIn: parent
                                    text: cell.badgeText
                                    color: Number(modelData.output_count) > 1
                                        ? ThemeColors.primaryText
                                        : "#ffffff"
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.labelSmall
                                    font.bold: true
                                }
                            }

                            // 底部信息条
                            Rectangle {
                                id: metaBar
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: 22
                                color: selected
                                    ? ThemeColors.primaryContainer
                                    : ThemeColors.surfaceContainer

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    spacing: 4

                                    Text {
                                        Layout.fillWidth: true
                                        text: root.formatTime(modelData.created_at)
                                        color: selected
                                            ? ThemeColors.primaryContainerText
                                            : ThemeColors.backgroundText
                                        font.family: Size.fontMono
                                        font.pixelSize: Size.fontSize.labelSmall
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        text: (Number(modelData.width) > 0 && Number(modelData.height) > 0)
                                            ? (modelData.width + "×" + modelData.height) : ""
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
                                        root.sharedState.select(cell.index)
                                }
                                onDoubleClicked: {
                                    if (root.sharedState) {
                                        root.sharedState.select(cell.index)
                                        root.sharedState.copyCurrent()
                                    }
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
                    visible: (Shots.items || []).length === 0 && !Shots.loading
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
                Layout.preferredWidth: Math.round(parent.width * 0.42)
                Layout.minimumWidth: 260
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
                                clip: true

                                Image {
                                    anchors.fill: parent
                                    anchors.margins: 2
                                    source: modelData.thumb ? ("file://" + modelData.thumb) : ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: false
                                    sourceSize: Qt.size(220, 220)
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
                                    onClicked: if (root.sharedState) root.sharedState.toggleOutput(modelData.name)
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

                    // 2) 单图大预览（非多屏包时显示）
                    Rectangle {
                        visible: !inspector.isBundle
                        Layout.fillWidth: true
                        Layout.preferredHeight: 220
                        radius: Size.rounding.md
                        color: ThemeColors.surfaceContainerHigh
                        border.width: 1
                        border.color: ThemeColors.outlineVariant
                        clip: true

                        Image {
                            anchors.fill: parent
                            anchors.margins: 4
                            source: inspector.cur && inspector.cur.thumb
                                ? ("file://" + inspector.cur.thumb) : ""
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            cache: false
                            sourceSize: Qt.size(420, 300)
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
                                onClicked: Shots.copyFile(modelData.file)
                            }
                        }
                    }

                    // 4) 拼图底色选择 + 一键拼图（仅多屏包）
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
                                    onClicked: if (root.sharedState) root.sharedState.stitchBg = modelData.id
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
                                        ? (Shots.stitching ? "拼接中..." : "拼接所选并复制")
                                        : "复制到剪贴板"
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
                                onClicked: if (root.sharedState) root.sharedState.deleteCurrent()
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
    }
}
