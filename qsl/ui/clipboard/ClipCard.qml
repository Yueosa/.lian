// ClipCard — Z 的唯一容器：剪贴板列表 + 贴下沿的搜索条
// 容器卡：背景/圆角/耳朵由宿主 RailContainer 提供，本卡只装内容
//
// 一张卡装两样东西（而不是像 A 那样拆两个容器）：剪贴板是"一件事"，搜索只是
// 它的取景器；拆开会多出一条缝和一拍脱离动画，读起来像两个面板。
//
// 高度弹性：列表高度 = min(内容高, sharedState.maxListH)，历史空了就只剩搜索条。
//
// 行有两种形状，选中态因此不走 ListView.highlight（那只能画一个矩形）：文本行
// 整行变色，图片行是**某一格**描边。ListView 的 currentIndex 还是要接上——
// preferredHighlight* 靠它把选中行保持在视野内。

import Qt5Compat.GraphicalEffects
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Components
import qs.data.service
import qs.data.state

Item {
    id: root

    anchors.fill: parent

    // 指向 ClipHistory.clipState
    property QtObject sharedState

    readonly property int pad: root.sharedState ? root.sharedState.pad : 8
    readonly property int searchH: root.sharedState ? root.sharedState.searchH : 48
    // 列表内容不满上界时卡片跟着收
    readonly property int listH: root.sharedState
        ? Math.min(root.sharedState.maxListH, Math.ceil(rowList.contentHeight))
        : 0

    implicitHeight: (root.listH > 0 ? root.pad + root.listH + root.pad : 0)
        + root.searchH

    function formatSize(bytes) {
        const b = Number(bytes) || 0
        if (b <= 0)
            return ""
        if (b >= 1073741824)
            return (b / 1073741824).toFixed(1) + " GB"
        if (b >= 1048576)
            return (b / 1048576).toFixed(1) + " MB"
        if (b >= 1024)
            return Math.round(b / 1024) + " KB"
        return b + " B"
    }

    function formatDuration(secs) {
        const s = Math.floor(Number(secs) || 0)
        if (s <= 0)
            return ""
        const m = Math.floor(s / 60)
        const r = s % 60
        return m + ":" + (r < 10 ? "0" + r : String(r))
    }

    // 吃掉点击，避免穿透到 RailPage 那层「点空白关闭」
    MouseArea {
        anchors.fill: parent
        onClicked: input.forceActiveFocus()
    }

    // 整张面板共享一份圆角遮罩离屏纹理（避免每格各自创建一份 mask FBO，滚起来零卡顿）
    Rectangle {
        id: cellMaskRect
        width: root.sharedState ? root.sharedState.imageCellW : 156
        height: root.sharedState ? root.sharedState.imageCellH : 112
        radius: Size.rounding.md
        color: "#000000"
        visible: false
    }
    ShaderEffectSource {
        id: cellMaskSource
        width: cellMaskRect.width
        height: cellMaskRect.height
        sourceItem: cellMaskRect
        smooth: true
        visible: false
    }

    // ============================================================
    // 列表
    // ============================================================
    ListView {
        id: rowList

        x: root.pad
        y: root.pad
        width: parent.width - 2 * root.pad
        // 视口吃父级的剩余高度，不吃 listH。listH 是目标（implicitHeight
        // 用它），父级高度由 RailContainer.displayH 缓动；这里跟 listH 就会
        // 在壳还没收到位时先跳成 1 行
        height: Math.max(0, parent.height - root.searchH
            - (root.listH > 0 ? 2 * root.pad : 0))
        clip: true

        // 增量模型（见 data/clipboard/Clipboard.qml）：搜索时留下来的行滑动、
        // 走掉的行淡出，下面那三条过渡才有东西可播
        model: Clipboard.rows
        reuseItems: true
        // 预热上下各 ~10 行 delegate，快速滚动不在视口边缘同步建组件
        cacheBuffer: 1200
        spacing: root.sharedState ? root.sharedState.rowSpacing : 8
        boundsBehavior: Flickable.StopAtBounds
        flickDeceleration: 2400
        maximumFlickVelocity: 3600
        pixelAligned: true

        // 禁用 ListView.ApplyRange：原来用 ApplyRange 时，用户滚轮滚到下面后
        // currentIndex 仍停在 0，一旦后台刷新/封面补齐/删项触发模型更新，ListView
        // 会强制把 contentY 拉回顶部对齐 currentIndex=0。改为 NoHighlightRange，
        // 只在显式键盘导航 / 搜索 / 开窗（navTick）时平滑滚动到选中行
        currentIndex: root.sharedState ? root.sharedState.currentRow : 0
        highlightFollowsCurrentItem: false
        highlightRangeMode: ListView.NoHighlightRange

        property real scrollTargetY: 0

        function scrollMinY() {
            return rowList.originY
        }

        function scrollMaxY() {
            return Math.max(rowList.originY,
                rowList.originY + rowList.contentHeight - rowList.height)
        }

        function clampScrollY(y) {
            return Math.max(scrollMinY(), Math.min(scrollMaxY(), y))
        }

        function animateScrollTo(targetY, dur) {
            const clamped = clampScrollY(targetY)
            scrollTargetY = clamped
            if (Math.abs(rowList.contentY - clamped) < 0.5) {
                scrollAnim.stop()
                rowList.contentY = clamped
                return
            }
            scrollAnim.stop()
            scrollAnim.duration = dur !== undefined ? dur : 240
            scrollAnim.from = rowList.contentY
            scrollAnim.to = clamped
            scrollAnim.start()
        }

        function ensureCurrentVisible(immediate) {
            if (!root.sharedState)
                return
            if (immediate) {
                scrollAnim.stop()
                rowList.contentY = scrollMinY()
                scrollTargetY = rowList.contentY
                return
            }
            const idx = root.sharedState.currentRow
            const count = Clipboard.rowCount
            if (idx < 0 || idx >= count || rowList.height <= 0)
                return
            const textH = root.sharedState.textRowH
            const imgH = root.sharedState.imageCellH
            const sp = root.sharedState.rowSpacing
            let topY = rowList.originY
            let itemH = textH
            for (let i = 0; i <= idx; i++) {
                const r = Clipboard.rowAt(i)
                const h = (r && r.type === "images") ? imgH : textH
                if (i < idx)
                    topY += h + sp
                else
                    itemH = h
            }
            const bottomY = topY + itemH
            const margin = textH
            const curTop = scrollAnim.running ? scrollTargetY : rowList.contentY
            const curBottom = curTop + rowList.height
            if (topY < curTop + margin)
                animateScrollTo(topY - margin, 180)
            else if (bottomY > curBottom - margin)
                animateScrollTo(bottomY + margin - rowList.height, 180)
        }

        NumberAnimation {
            id: scrollAnim
            target: rowList
            property: "contentY"
            duration: 240
            easing.type: Easing.OutQuart
        }

        onDraggingChanged: if (dragging) scrollAnim.stop()
        onFlickingChanged: if (flicking) scrollAnim.stop()

        Connections {
            target: root.sharedState
            function onNavTickChanged() {
                rowList.ensureCurrentVisible(root.sharedState.navImmediate)
            }
        }

        // 高刷丝滑滚轮：触控板 pixelDelta 1:1 跟手；离散鼠标滚轮走 OutQuart 缓动累加，
        // 反向滚动立刻切向不拖泥带水
        WheelHandler {
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: (event) => {
                if (rowList.contentHeight <= rowList.height) {
                    event.accepted = false
                    return
                }
                if (event.pixelDelta && event.pixelDelta.y !== 0) {
                    scrollAnim.stop()
                    rowList.contentY = rowList.clampScrollY(
                        rowList.contentY - event.pixelDelta.y)
                    rowList.scrollTargetY = rowList.contentY
                    event.accepted = true
                    return
                }
                const dy = event.angleDelta.y
                if (dy === 0)
                    return
                const delta = -(dy / 120) * 112
                const remaining = rowList.scrollTargetY - rowList.contentY
                const reversed = scrollAnim.running && (remaining * delta < 0)
                const base = (scrollAnim.running && !reversed)
                    ? rowList.scrollTargetY : rowList.contentY
                rowList.animateScrollTo(base + delta, 240)
                event.accepted = true
            }
        }

        ScrollBar.vertical: ScrollBar {
            id: vScroll
            policy: rowList.contentHeight > rowList.height
                ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
            width: 5
            contentItem: Rectangle {
                implicitWidth: 4
                radius: Size.rounding.full
                color: ThemeColors.withAlpha(ThemeColors.textMuted,
                    vScroll.pressed ? 0.72 : 0.42)
                opacity: (vScroll.active || scrollAnim.running) ? 1 : 0
                Behavior on opacity {
                    Anim { type: Anim.EffectsFast }
                }
            }
            background: Item {}
        }

        // **只留 displaced，不要 add / remove。**
        //
        // 那两条动的是透明度，而这个列表的模型是会连着抖的（删一张图会重排整个
        // 网格、搜索每敲一个字都同步一次）。一次动画还没播完下一次模型改动就到，
        // 过渡被打断，属性就冻在中途 —— 探针实测（2026-09-05）活着的行卡在
        //   ZD model=6 items=6 [idx=1 y=120 op=0.85] [idx=2 y=174 op=0.85] …
        // 六行全停在 0.85 不回来（add 被打断，入场淡入走不到 1）。屏幕上就是一列
        // 半透明的行叠在别的东西上，得滚两下把它们收进池子才消失。
        //
        // displaced 不一样：它动的是位置，打断了下一次布局会纠正（同一份日志里
        // idx=0 y=18 下一拍就回到 y=0）。所以行级动画只留它：删掉的行立刻消失、
        // 底下的行滑上来补位，读起来反而比淡出更像"删掉了"。
        //
        // ⚠ 查这类问题别信"idx=-1 且纹丝不动"这个特征：reuseItems 回收一格走的是
        // Qt 内部的 culled 标记（渲染跳过），既不改 visible 也不摘 parent，而 index
        // 会变 -1、y 冻在最后那个位置。池子里睡着的一格和真残留在探针眼里长得一模
        // 一样，culled 在 QML 里还读不到（要分辨得自己记 onPooled/onReused）。
        // 真残留的特征是**透明度不整**（0.85 / 0.13 这种），这才是能信的那一条
        displaced: Transition {
            // 减速不过冲：一次同步会连着顶开好几格，过冲叠起来就是整列在抖
            Anim { property: "y"; type: Anim.EnterFast }
        }

        delegate: Item {
            id: rowItem

            // row 是模型的角色名：{ type: "text"|"images", entries: [...] }
            required property var row
            required property int index

            readonly property QtObject s: root.sharedState
            readonly property bool isCurrent: rowItem.s
                ? index === rowItem.s.currentRow : false
            // 粘贴动画：选中那一行留下，其余整行右滑淡出
            readonly property bool chosen: rowItem.s
                ? rowItem.s.pasting && index === rowItem.s.pasteRow : false
            readonly property bool leaving: rowItem.s
                ? rowItem.s.pasting && index !== rowItem.s.pasteRow : false

            width: rowList.width
            height: rowItem.row.type === "images"
                ? (rowItem.s ? rowItem.s.imageCellH : 112)
                : (rowItem.s ? rowItem.s.textRowH : 46)

            // 根节点的 opacity/y 归**视图**（上面那三条 Transition），别的谁都
            // 不许碰。踩过的坑：粘贴动画本来把 opacity 绑在根节点上、还挂了
            // Behavior —— 而 Behavior 是属性写入拦截器，会把 remove 过渡每一帧的
            // 写入也截下来重排一遍，那条淡出于是永远走不到 0。症状是删掉的行停在
            // 半透明不走，得滚动几下、视图把它收进池子才消失。
            // 所以淡出/右滑整个挪进内层 rowFade
            //
            // 再加一层保险：淡到 0 的 item 进池子后，被复用来画滚进视野的新行时
            // 不会走 add 过渡（那只对模型插入生效），透明度就卡在 0 —— 列表里冒出
            // 一行「什么都没有却占着位置」的空行。复用时手动收回来
            //
            ListView.onReused: rowItem.opacity = 1

            Item {
                id: rowFade

                anchors.fill: parent

                opacity: rowItem.leaving ? 0 : 1
                x: rowItem.leaving ? (rowItem.s ? rowItem.s.exitSlide : 72) : 0

                Behavior on opacity {
                    enabled: rowItem.s ? rowItem.s.animEnabled : false
                    Anim { type: Anim.Exit }
                }
                Behavior on x {
                    enabled: rowItem.s ? rowItem.s.animEnabled : false
                    Anim { type: Anim.Exit }
                }

                // ---- 文本行：整行一颗胶囊 ----
                Loader {
                    anchors.fill: parent
                    active: rowItem.row.type === "text"
                    visible: active
                    sourceComponent: Rectangle {
                        radius: Size.rounding.lg
                        color: rowItem.isCurrent
                            ? ThemeColors.primaryContainer
                            : ThemeColors.night.surface
                        border.width: 1
                        border.color: (rowItem.isCurrent || textHover.containsMouse)
                            ? ThemeColors.night.borderAccent
                            : ThemeColors.night.border

                        Behavior on color {
                            enabled: rowItem.s ? rowItem.s.animEnabled : false
                            CAnim {}
                        }
                        Behavior on border.color {
                            enabled: rowItem.s ? rowItem.s.animEnabled : false
                            CAnim {}
                        }

                        // 左侧主副双色竖标（对齐 AppListCard 与 YukiLog 选中态）
                        Rectangle {
                            visible: rowItem.isCurrent
                            anchors.left: parent.left
                            anchors.leftMargin: 5
                            anchors.verticalCenter: parent.verticalCenter
                            width: 3
                            height: Math.round(parent.height * 0.48)
                            radius: 1.5
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: ThemeColors.primary }
                                GradientStop { position: 1.0; color: ThemeColors.tertiary }
                            }
                        }

                        MouseArea {
                            id: textHover
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: rowItem.s ? !rowItem.s.pasting : false
                            cursorShape: Qt.PointingHandCursor
                            onClicked: rowItem.s.pasteAt(rowItem.index, 0)
                        }

                        // 文件条目带前置图标 + 体积角标；纯文本沿用简洁单行样式
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: textHover.containsMouse ? 34 : 14
                            spacing: Size.spacing.xs

                            readonly property var entry: rowItem.row.entries[0]
                            readonly property bool isFiles: !!(entry && entry.kind === "files")

                            Text {
                                visible: parent.isFiles
                                text: (parent.entry && Number(parent.entry.file_count) > 1)
                                    ? "folder_copy" : "attach_file"
                                font.family: Size.fontIcon
                                font.pixelSize: Size.iconSize.md
                                color: rowItem.isCurrent ? ThemeColors.primaryContainerText : ThemeColors.primary
                            }

                            Text {
                                Layout.fillWidth: true
                                verticalAlignment: Text.AlignVCenter
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                textFormat: Text.PlainText
                                text: parent.entry ? (parent.entry.preview || "") : ""
                                color: rowItem.isCurrent ? ThemeColors.primaryContainerText : ThemeColors.text
                                font.pixelSize: Size.fontSize.bodyMedium
                                font.family: Size.fontSans

                                Behavior on color {
                                    enabled: rowItem.s ? rowItem.s.animEnabled : false
                                    CAnim {}
                                }
                            }

                            Text {
                                visible: parent.isFiles && parent.entry && Number(parent.entry.size_bytes) > 0
                                text: parent.entry ? root.formatSize(parent.entry.size_bytes) : ""
                                color: rowItem.isCurrent
                                    ? ThemeColors.withAlpha(ThemeColors.primaryContainerText, 0.8)
                                    : ThemeColors.textMuted
                                font.family: Size.fontMono
                                font.pixelSize: Size.fontSize.labelSmall
                            }
                        }

                        // 删这一条。只在悬停时露出：常驻的话每行右边挂一个叉，
                        // 列表读起来全是按钮
                        Text {
                            anchors.right: parent.right
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            visible: textHover.containsMouse
                            text: "close"
                            font.family: Size.fontIcon
                            font.pixelSize: Size.iconSize.md
                            color: rowItem.isCurrent ? ThemeColors.primaryContainerText : ThemeColors.textMuted

                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -6
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Clipboard.remove(rowItem.row.entries[0].id)
                            }
                        }
                    }
                }

                // ---- 图片行：一行几格，选中的那格描边 ----
                Loader {
                    anchors.fill: parent
                    active: rowItem.row.type === "images"
                    visible: active
                    sourceComponent: Row {
                        spacing: rowItem.s ? rowItem.s.cellSpacing : 8

                        Repeater {
                            model: rowItem.row.entries.length

                            delegate: Rectangle {
                                id: cell

                                required property int index
                                readonly property var entry:
                                    rowItem.row.entries[cell.index]
                                readonly property bool isCurrent: rowItem.isCurrent
                                    && rowItem.s && cell.index === rowItem.s.currentCol
                                // 粘贴时同一行里没被选中的格子淡出
                                readonly property bool fading: rowItem.chosen
                                    && rowItem.s && cell.index !== rowItem.s.pasteCol

                                width: rowItem.s ? rowItem.s.imageCellW : 156
                                height: rowItem.s ? rowItem.s.imageCellH : 112
                                radius: Size.rounding.md
                                color: ThemeColors.withAlpha(ThemeColors.surfaceContainerHighest, 0.35)

                                opacity: cell.fading ? 0 : 1
                                Behavior on opacity {
                                    enabled: rowItem.s ? rowItem.s.animEnabled : false
                                    Anim { type: Anim.Exit }
                                }

                                // 圆角裁图仅包静态媒体与底栏，复用全局单张 cellMaskSource，
                                // 悬停叉与选中描边放在外层，hover/键盘切换零 FBO 重绘
                                Item {
                                    anchors.fill: parent
                                    readonly property bool hasFooter:
                                        cell.entry.kind === "video_file"
                                        || cell.entry.kind === "image_file"
                                    layer.enabled: thumb.status === Image.Ready || hasFooter
                                    layer.smooth: true
                                    layer.effect: OpacityMask {
                                        maskSource: cellMaskSource
                                    }

                                    Image {
                                        id: thumb
                                        anchors.fill: parent
                                        anchors.margins: 4
                                        // 原比例完整可见；cell 底色做 letterbox
                                        fillMode: Image.PreserveAspectFit
                                        asynchronous: true
                                        smooth: true
                                        mipmap: true
                                        // 缓存开着：同一批 delegate 会被反复换绑（搜索、
                                        // reuseItems），关掉就是每次重解码一遍
                                        cache: true
                                        source: cell.entry.thumb
                                            ? ("file://" + cell.entry.thumb) : ""
                                        // 2× 解码，避免 HiDPI/缩放发糊（磁盘 thumb 长边 ≤384）
                                        sourceSize.width: (rowItem.s ? rowItem.s.imageCellW : 156) * 2
                                        sourceSize.height: (rowItem.s ? rowItem.s.imageCellH : 112) * 2
                                        visible: status === Image.Ready
                                    }

                                    Text {
                                        anchors.centerIn: parent
                                        visible: !cell.entry.thumb
                                            || thumb.status !== Image.Ready
                                        text: cell.entry.kind === "video_file" ? "\uf03d" : "\uf03e"
                                        font.family: Size.fontMono
                                        font.pixelSize: Size.iconSize.xl
                                        color: ThemeColors.textMuted
                                    }

                                    // 视频/图片文件底部文件名与体积条
                                    Rectangle {
                                        visible: parent.hasFooter
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: 22
                                        color: Qt.rgba(0, 0, 0, 0.58)

                                        Text {
                                            anchors.fill: parent
                                            anchors.leftMargin: 6
                                            anchors.rightMargin: 6
                                            verticalAlignment: Text.AlignVCenter
                                            elide: Text.ElideRight
                                            textFormat: Text.PlainText
                                            text: (cell.entry.preview || "")
                                                + (Number(cell.entry.size_bytes) > 0
                                                    ? (" · " + root.formatSize(cell.entry.size_bytes)) : "")
                                            color: "#ffffff"
                                            font.family: Size.fontSans
                                            font.pixelSize: Size.fontSize.labelSmall
                                        }
                                    }
                                }

                                // 视频/文件/零副本截图角标
                                Rectangle {
                                    readonly property bool isVideo: cell.entry.kind === "video_file"
                                    readonly property bool isImgFile: cell.entry.kind === "image_file"
                                    readonly property bool isShotRef: cell.entry.kind === "image"
                                        && String(cell.entry.source_path || "").indexOf("/Screenshots/") >= 0
                                    readonly property string durText: isVideo
                                        ? root.formatDuration(cell.entry.duration) : ""
                                    visible: isVideo || isImgFile || isShotRef
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.margins: 5
                                    width: badgeRow.implicitWidth + 10
                                    height: 18
                                    radius: Size.rounding.full
                                    color: isVideo
                                        ? ThemeColors.primary
                                        : Qt.rgba(0, 0, 0, 0.58)

                                    Row {
                                        id: badgeRow
                                        anchors.centerIn: parent
                                        spacing: 2
                                        Text {
                                            visible: parent.parent.isVideo
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "play_arrow"
                                            font.family: Size.fontIcon
                                            font.pixelSize: Size.iconSize.sm
                                            color: ThemeColors.primaryText
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: parent.parent.isVideo
                                                ? (parent.parent.durText.length > 0 ? parent.parent.durText : "视频")
                                                : (parent.parent.isImgFile ? "文件" : "截图")
                                            color: parent.parent.isVideo ? ThemeColors.primaryText : "#ffffff"
                                            font.family: Size.fontSans
                                            font.pixelSize: Size.fontSize.labelSmall
                                            font.bold: parent.parent.isVideo
                                        }
                                    }
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    color: "transparent"
                                    radius: cell.radius
                                    border.width: 3
                                    border.color: ThemeColors.primary
                                    opacity: cell.isCurrent ? 1 : 0

                                    Behavior on opacity {
                                        enabled: rowItem.s ? rowItem.s.animEnabled : false
                                        Anim { type: Anim.EffectsFast }
                                    }
                                }

                                MouseArea {
                                    id: cellHover
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: rowItem.s ? !rowItem.s.pasting : false
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: rowItem.s.pasteAt(rowItem.index, cell.index)
                                }

                                // 图片格的叉：底下垫一层，不然浅色图上看不见
                                Rectangle {
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 4
                                    width: 22
                                    height: 22
                                    radius: Size.rounding.full
                                    color: ThemeColors.withAlpha(ThemeColors.surface, 0.72)
                                    visible: cellHover.containsMouse

                                    Text {
                                        anchors.centerIn: parent
                                        text: "close"
                                        font.family: Size.fontIcon
                                        font.pixelSize: Size.iconSize.sm
                                        color: ThemeColors.text
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: Clipboard.remove(cell.entry.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ============================================================
    // 搜索条（夜航内嵌聚焦胶囊，对齐 AppSearchCard）
    // ============================================================
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: 6
        anchors.rightMargin: 6
        anchors.bottomMargin: 6
        height: root.searchH - 12
        radius: Size.rounding.full
        color: ThemeColors.night.surfaceSlot
        border.width: 1
        border.color: input.activeFocus ? ThemeColors.night.borderAccent : ThemeColors.night.border
        Behavior on border.color { CAnim {} }

        Rectangle {
            anchors.top: parent.top
            anchors.topMargin: 1
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.max(0, parent.width * 0.52)
            height: 1
            opacity: input.activeFocus ? 0.78 : 0.0
            Behavior on opacity { Anim { type: Anim.Effects } }
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0;  color: Qt.rgba(1, 1, 1, 0) }
                GradientStop { position: 0.34; color: ThemeColors.night.hairlineStart }
                GradientStop { position: 0.66; color: ThemeColors.night.hairlineEnd }
                GradientStop { position: 1.0;  color: Qt.rgba(1, 1, 1, 0) }
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 14
            anchors.rightMargin: 6
            spacing: Size.spacing.sm

            Text {
                text: "content_paste"
                font.family: Size.fontIcon
                font.pixelSize: Size.iconSize.lg
                color: input.activeFocus ? ThemeColors.primary : ThemeColors.textMuted
                Behavior on color { CAnim {} }
            }

            TextInput {
                id: input
                Layout.fillWidth: true
                color: ThemeColors.text
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.bodyMedium
                selectionColor: ThemeColors.primary
                selectedTextColor: ThemeColors.primaryText
                clip: true

                focus: true
                Component.onCompleted: Qt.callLater(input.forceActiveFocus)

                Connections {
                    target: root.sharedState
                    function onFocusTickChanged() { Qt.callLater(input.forceActiveFocus) }
                }

                text: root.sharedState ? root.sharedState.query : ""
                onTextEdited: root.sharedState.setQuery(text)

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "搜索剪贴板..."
                    color: ThemeColors.textMuted
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.bodyMedium
                    visible: input.text.length === 0
                }

                Keys.onReturnPressed: (event) => {
                    root.sharedState.paste(); event.accepted = true
                }
                Keys.onEnterPressed: (event) => {
                    root.sharedState.paste(); event.accepted = true
                }
                Keys.onUpPressed: (event) => {
                    root.sharedState.move(-1); event.accepted = true
                }
                Keys.onDownPressed: (event) => {
                    root.sharedState.move(1); event.accepted = true
                }
                Keys.onLeftPressed: (event) => {
                    root.sharedState.moveSide(-1); event.accepted = true
                }
                Keys.onRightPressed: (event) => {
                    root.sharedState.moveSide(1); event.accepted = true
                }
                Keys.onDeletePressed: (event) => {
                    event.accepted = true
                    if (event.isAutoRepeat)
                        return
                    root.sharedState.removeSelected()
                }
            }

            Rectangle {
                visible: Clipboard.filtered.length > 0
                implicitWidth: clipCountTxt.implicitWidth + 12
                implicitHeight: 20
                radius: Size.rounding.full
                color: ThemeColors.night.surface
                border.width: 1
                border.color: ThemeColors.night.border

                Text {
                    id: clipCountTxt
                    anchors.centerIn: parent
                    text: Clipboard.filtered.length + " 条"
                    color: ThemeColors.textMuted
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.labelSmall
                }
            }

            // 清空搜索词（有词才露）
            QslIconButton {
                buttonSize: 28
                iconSize: Size.iconSize.md
                icon: "close"
                visible: input.text.length > 0
                onClicked: root.sharedState.setQuery("")
            }

            // 清空整个历史
            QslIconButton {
                buttonSize: 28
                iconSize: Size.iconSize.md
                icon: "delete"
                onClicked: Clipboard.clear()
            }
        }
    }
}
