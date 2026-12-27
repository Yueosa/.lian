// WallpaperPage — 单屏壁纸卷轴浏览，本页自管顺序与朝向筛选
// ← → 只移焦点；Enter / 再点焦点才对当前 screenName 应用；Space 切换「适配本屏 / 全部」。
// 上一张/下一张按本页当前列表对本屏 set，不走 lianwall next/prev（那会刷新 space 打乱顺序）。
// 竖屏自动切换竖版卡片比例，让竖屏壁纸预览不被裁成横条。
//
// 高度预算（wallpaperHeight 324，减 margins 20 = 304 可用）：
//   顶栏 42 + 间距 8 + 卷轴区 254（横屏卡 ~301×199，竖屏卡 ~161×238）

import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import qs.Components
import qs.data.state
import qs.data.service

FocusScope {
    id: root

    property string screenName: ""
    property int focusIndex: 0
    property var reel: []
    // 默认仅展示适配当前屏幕朝向（横屏/竖屏）的候选壁纸；Space 或顶部胶囊可切「全部」
    property bool showAll: false
    property int _detailToken: 0
    property bool _lastSyncedShowAll: false

    // 0ms 即时拿到当前屏逻辑朝向（防首帧横卡跳竖卡），随后由 lianwall outputs 结果兜底
    readonly property string screenOrientation: {
        if (Lianwall.activeOutput === root.screenName && Lianwall.screenOrientation.length > 0)
            return Lianwall.screenOrientation
        const screens = Quickshell.screens
        if (screens) {
            for (let i = 0; i < screens.length; i++) {
                const s = screens[i]
                if (s && s.name === root.screenName) {
                    if (s.width > s.height)
                        return "landscape"
                    if (s.height > s.width)
                        return "portrait"
                    return "square"
                }
            }
        }
        return "landscape"
    }
    readonly property bool isPortraitScreen: screenOrientation === "portrait"
    readonly property string orientationLabel: isPortraitScreen ? "竖屏"
        : (screenOrientation === "landscape" ? "横屏" : "方形")

    readonly property var focusedItem: {
        if (focusIndex < 0 || focusIndex >= reel.length)
            return null
        return reel[focusIndex]
    }

    Component.onCompleted: {
        _detailToken = Lianwall.acquireDetail(root.screenName)
        forceActiveFocus()
    }
    Component.onDestruction: {
        _pageAlive = false
        Lianwall.releaseDetail(_detailToken)
    }

    onScreenNameChanged: {
        if (_detailToken > 0 && Lianwall.activeOutput !== root.screenName) {
            reel = []
            focusIndex = 0
            _detailToken = Lianwall.acquireDetail(root.screenName)
        }
    }

    function clampFocus() {
        if (reel.length <= 0) {
            focusIndex = 0
            return
        }
        focusIndex = Math.max(0, Math.min(reel.length - 1, focusIndex))
    }

    function appliedIndex() {
        for (let i = 0; i < reel.length; i++) {
            if (reel[i] && reel[i].is_current)
                return i
        }
        return 0
    }

    function applyDelta(delta) {
        if (reel.length <= 0)
            return
        const i = (appliedIndex() + delta + reel.length) % reel.length
        const it = reel[i]
        if (it && it.path)
            Lianwall.setWallpaper(it.path, root.screenName)
        let steps = i - focusIndex
        const n = reel.length
        if (steps > n / 2)
            steps -= n
        if (steps < -n / 2)
            steps += n
        if (steps !== 0)
            moveFocus(steps)
        punchScale = 1
        punchAnim.restart()
    }

    function snapFocusToCurrent() {
        focusIndex = appliedIndex()
        clampFocus()
    }

    function setFilter(all) {
        const next = !!all
        if (root.showAll === next) {
            root.forceActiveFocus()
            return
        }
        if (sliding) {
            slideAbort = true
            slideAnim.stop()
            slideShift = 0
            sliding = false
            slideAbort = false
        }
        root.showAll = next
        syncReel(true)
        root.forceActiveFocus()
    }

    function toggleFilter() {
        setFilter(!root.showAll)
    }

    function syncReel(forceRebuild) {
        const rawIncoming = Lianwall.items || []
        if (rawIncoming.length === 0) {
            if (!Lianwall.loading)
                reel = []
            return
        }

        const incoming = root.showAll
            ? rawIncoming
            : rawIncoming.filter(it => it && it.fits_screen)

        if (incoming.length === 0) {
            reel = []
            focusIndex = 0
            _lastSyncedShowAll = root.showAll
            return
        }

        const prevFocusedPath = focusedItem ? String(focusedItem.path || "") : ""
        const filterChanged = !!forceRebuild || (_lastSyncedShowAll !== root.showAll)

        const byPath = {}
        for (let i = 0; i < incoming.length; i++) {
            const it = incoming[i]
            if (it && it.path)
                byPath[it.path] = it
        }

        let overlap = false
        for (let i = 0; i < reel.length; i++) {
            if (reel[i] && byPath[reel[i].path]) {
                overlap = true
                break
            }
        }

        if (reel.length === 0 || !overlap || filterChanged) {
            const next = incoming.slice()
            next.sort((a, b) => String(a.filename || "").localeCompare(
                String(b.filename || ""), "en", { numeric: true }))
            const wasPopulated = reel.length > 0
            reel = next
            _lastSyncedShowAll = root.showAll

            // 切筛选范围时尽量保住刚才聚焦的那张；切模式/初次加载则对齐本屏当前壁纸
            let targetIdx = -1
            if (filterChanged && prevFocusedPath.length > 0) {
                for (let i = 0; i < next.length; i++) {
                    if (next[i] && next[i].path === prevFocusedPath) {
                        targetIdx = i
                        break
                    }
                }
            }
            if (targetIdx >= 0)
                focusIndex = targetIdx
            else
                snapFocusToCurrent()
            clampFocus()

            // 整批换掉（切模式或切筛选）：delegate 重建，重播入场动画盖住跳变
            if (wasPopulated)
                stagger.restart()
            return
        }

        const next = []
        const seen = {}
        for (let i = 0; i < reel.length; i++) {
            const old = reel[i]
            const fresh = old ? byPath[old.path] : null
            if (fresh) {
                next.push(fresh)
                seen[fresh.path] = true
            }
        }
        for (let i = 0; i < incoming.length; i++) {
            const it = incoming[i]
            if (it && it.path && !seen[it.path])
                next.push(it)
        }
        reel = next
        clampFocus()
    }

    property bool _pageAlive: true

    Connections {
        target: Lianwall
        function onItemsChanged() {
            Qt.callLater(() => {
                if (root && root._pageAlive)
                    root.syncReel(false)
            })
        }
    }

    // 焦点绕圈走。不夹在 [0, n-1]：夹住的话走到列表两端，卷轴一侧就空掉
    // 半屏（第 8 轮第一版实测——按文件名排序后当前壁纸恰好是最后一张，
    // 右边几个槽全是空的）。applyDelta 本来就是取模的，这里跟它对齐
    //
    // 槽位本身不动（delta 是槽的身份），所以不能靠 Behavior on x 做过渡——
    // 换焦点只是槽里换图，位置没变。真正在动的是 slideShift：整排按
    // visualDelta = delta - slideShift 插值，走完再改 focusIndex、瞬间回 0。
    //
    // 连按不能排队。上一版每步 400ms 排成队，按 5 下要等 2 秒。
    // 新键来了就地 settle（按已经滑过的距离四舍五入落格），再从 0
    // 开下一步。连按 = 连切，单下才走完整个 decel。
    property real slideShift: 0
    property bool sliding: false
    property bool slideAbort: false
    property real punchScale: 1

    function wrapIndex(i) {
        const n = reel.length
        if (n <= 0)
            return 0
        return ((i % n) + n) % n
    }

    function settleSlide(incoming) {
        if (!sliding)
            return
        slideAbort = true
        slideAnim.stop()
        let step = Math.round(slideShift)
        // 按住连发时 40ms 一键，slideShift 还在 0.2，四舍五入是 0，
        // 焦点永远不走。同方向就至少落一格
        const sameDir = incoming !== 0 && ((incoming > 0) === (slideShift > 0)
            || (incoming > 0) === (slideAnim.to > 0))
        if (sameDir && step === 0)
            step = incoming > 0 ? 1 : -1
        if (step !== 0)
            focusIndex = wrapIndex(focusIndex + step)
        slideShift = 0
        sliding = false
        slideAbort = false
    }

    function moveFocus(delta) {
        const n = reel.length
        if (n <= 1 || delta === 0)
            return
        settleSlide(delta)
        const steps = Math.max(-3, Math.min(3, delta))
        sliding = true
        slideAnim.from = 0
        slideAnim.to = steps
        slideAnim.start()
    }

    function commitSlide() {
        if (slideAbort)
            return
        const step = Math.round(slideAnim.to)
        if (step !== 0)
            focusIndex = wrapIndex(focusIndex + step)
        slideShift = 0
        sliding = false
    }

    NumberAnimation {
        id: slideAnim
        target: root
        property: "slideShift"
        duration: Size.anim.durFx
        easing.type: Easing.Bezier
        easing.bezierCurve: Size.anim.curveDecel
        onStopped: root.commitSlide()
    }

    SequentialAnimation {
        id: punchAnim
        NumberAnimation {
            target: root
            property: "punchScale"
            to: 1.08
            duration: Size.anim.durFx
            easing.type: Easing.Bezier
            easing.bezierCurve: Size.anim.curveSpatial
        }
        NumberAnimation {
            target: root
            property: "punchScale"
            to: 1
            duration: Size.anim.durFast
            easing.type: Easing.Bezier
            easing.bezierCurve: Size.anim.curveSpatial
        }
    }

    function activateFocused() {
        const it = focusedItem
        if (it && it.path)
            Lianwall.setWallpaper(it.path, root.screenName)
        punchScale = 1
        punchAnim.restart()
    }

    Keys.onLeftPressed: (e) => {
        root.moveFocus(-1)
        e.accepted = true
    }
    Keys.onRightPressed: (e) => {
        root.moveFocus(1)
        e.accepted = true
    }
    Keys.onSpacePressed: (e) => {
        root.toggleFilter()
        e.accepted = true
    }
    Keys.onReturnPressed: (e) => { activateFocused(); e.accepted = true }
    Keys.onEnterPressed: (e) => { activateFocused(); e.accepted = true }

    component IconBtn: Rectangle {
        id: button
        property string icon: ""
        property bool active: false
        signal clicked()

        implicitWidth: 36
        implicitHeight: 36
        radius: Size.rounding.full
        color: active
            ? ThemeColors.primaryContainer
            : ThemeColors.night.surfaceSlot
        border.width: 1
        border.color: (active || btnMa.containsMouse)
            ? ThemeColors.night.borderAccent
            : ThemeColors.night.border
        Behavior on color { CAnim {} }
        Behavior on border.color { CAnim {} }

        QslStateLayer {
            source: btnMa
            tint: ThemeColors.primary
            accent: true
        }

        Text {
            anchors.centerIn: parent
            text: button.icon
            font.family: Size.fontIcon
            font.pixelSize: Size.iconSize.lg
            color: button.active ? ThemeColors.primaryContainerText : ThemeColors.backgroundText
        }

        MouseArea {
            id: btnMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }

    // ---- 卷轴几何 ----
    //
    // 一屏 5 张实卡（dist 0/1/2），再往外 dist 3 那格淡到 0 当出入场位。
    // 横屏用 3:2 横卡（shotAspect=0.66），竖屏自适应约 2:3 竖卡（shotAspect=1.48），
    // 卡片轮廓与当前屏幕朝向一致，竖屏壁纸不会被裁成窄横条。
    readonly property var shotScale: [1.0, 0.683, 0.466]
    readonly property var shotOpacities: [1.0, 0.9, 0.7]
    readonly property real shotAspect: isPortraitScreen ? 1.48 : 0.66
    readonly property real overlap1: isPortraitScreen ? 0.04 : 0.12
    readonly property real overlap2: isPortraitScreen ? 0.04 : 0.10

    property real reelW: 0
    property real reelH: 0

    readonly property real shotBase: {
        if (reelW <= 0 || reelH <= 0)
            return 120
        const byW = reelW / 2.858
        const byH = (reelH - 16) / shotAspect
        return Math.max(110, Math.min(byW, byH))
    }
    // 解码尺寸按卡最长边跟岛宽走，不跟滑动走（防止 400ms 滑动期逐帧重解码）
    readonly property int thumbSource: Math.round(Math.max(shotBase, shotBase * shotAspect) * 1.4)

    // 只给焦点附近这么多格真正加载图片。
    readonly property int preloadDist: 5

    function offsetAt(k) {
        if (k <= 0)
            return 0
        const b = shotBase
        let off = b * 0.5 + b * shotScale[1] * 0.5 - b * overlap1
        if (k >= 2)
            off += b * shotScale[1] * 0.5 + b * shotScale[2] * 0.5 - b * overlap2
        if (k >= 3)
            off += b * shotScale[2] * 0.85
        return off
    }

    function slotOffset(d) {
        const sign = d < 0 ? -1 : 1
        const ad = Math.abs(d)
        const i0 = Math.floor(ad)
        const t = ad - i0
        return sign * (offsetAt(i0) * (1 - t) + offsetAt(i0 + 1) * t)
    }

    function slotScaleOf(d) {
        const ad = Math.abs(d)
        if (ad <= 1)
            return shotScale[0] + (shotScale[1] - shotScale[0]) * ad
        if (ad <= 2)
            return shotScale[1] + (shotScale[2] - shotScale[1]) * (ad - 1)
        if (ad <= 3)
            return shotScale[2] * (1 - (ad - 2) * 0.4)
        return shotScale[2] * 0.6
    }

    function slotOpacityOf(d) {
        const ad = Math.abs(d)
        if (ad <= 1)
            return shotOpacities[0] + (shotOpacities[1] - shotOpacities[0]) * ad
        if (ad <= 2)
            return shotOpacities[1] + (shotOpacities[2] - shotOpacities[1]) * (ad - 1)
        // 第 4 张（dist 3）是出场/退场那格：淡到 0 再让 onStage 收掉
        if (ad <= 3)
            return Math.max(0, shotOpacities[2] * (1 - (ad - 2)))
        return 0
    }

    QslStagger { id: stagger }
    function playEnter() { stagger.restart() }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.preferredHeight: 42
            Layout.maximumHeight: 42
            spacing: 10
            opacity: stagger.shown(0) ? 1 : 0
            transform: Translate {
                y: stagger.shown(0) ? 0 : 10
                Behavior on y { Anim { type: Anim.Enter } }
            }
            Behavior on opacity { Anim { type: Anim.EffectsSlow } }

            IconBtn {
                icon: Lianwall.isVideoMode ? "movie" : "image"
                active: true
                onClicked: Lianwall.switchMode(root.screenName)
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                    Layout.fillWidth: true
                    text: {
                        if (!root.focusedItem)
                            return "—"
                        const name = String(root.focusedItem.filename || "")
                        const w = Number(root.focusedItem.width) || 0
                        const h = Number(root.focusedItem.height) || 0
                        const dim = (w > 0 && h > 0) ? (" · " + w + "×" + h) : ""
                        const cur = root.focusedItem.is_current ? " · 已应用" : ""
                        return name + dim + cur
                    }
                    color: ThemeColors.backgroundText
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.titleSmall
                    font.bold: true
                    elide: Text.ElideRight
                }
                Text {
                    Layout.fillWidth: true
                    text: (root.screenName.length > 0
                            ? (root.screenName + " " + root.orientationLabel + " · ") : "")
                        + Lianwall.modeLabel + "模式 · " + (Lianwall.engine || "--")
                        + (root.showAll
                            ? (" · 全部 " + root.reel.length)
                            : (" · 适配 " + root.reel.length + "/" + Lianwall.items.length))
                        + (Lianwall.lockedCount > 0 ? (" · 锁定 " + Lianwall.lockedCount) : "")
                    color: ThemeColors.textMuted
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.labelSmall
                    elide: Text.ElideRight
                }
            }

            // M3 朝向筛选分段滑块（适配本屏 ↔ 全部，与 SwitcherPage 同一设计语言，支持 Space）
            Rectangle {
                id: filterTrack
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: filterRow.implicitWidth + 6
                implicitHeight: 30
                radius: Size.rounding.full
                color: ThemeColors.night.surfaceSlot
                border.width: 1
                border.color: ThemeColors.night.border

                Rectangle {
                    y: 2
                    height: parent.height - 4
                    radius: Size.rounding.full
                    color: ThemeColors.primaryContainer
                    border.width: 1
                    border.color: ThemeColors.night.borderAccent
                    x: filterRow.x + (root.showAll ? segAll.x : segFit.x)
                    width: root.showAll ? segAll.width : segFit.width
                    Behavior on x { Anim { type: Anim.SpatialFast } }
                    Behavior on width { Anim { type: Anim.SpatialFast } }
                }

                Row {
                    id: filterRow
                    anchors.centerIn: parent
                    spacing: 2

                    Item {
                        id: segFit
                        width: segFitRow.implicitWidth + 14
                        height: 24

                        Row {
                            id: segFitRow
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.isPortraitScreen ? "crop_portrait" : "crop_landscape"
                                font.family: Size.fontIcon
                                font.pixelSize: Size.iconSize.sm
                                color: !root.showAll
                                    ? ThemeColors.primaryContainerText
                                    : ThemeColors.textMuted
                                Behavior on color { CAnim {} }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.orientationLabel
                                font.family: Size.fontSans
                                font.pixelSize: Size.fontSize.labelSmall
                                font.bold: !root.showAll
                                color: !root.showAll
                                    ? ThemeColors.primaryContainerText
                                    : ThemeColors.textMuted
                                Behavior on color { CAnim {} }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.setFilter(false)
                        }
                    }

                    Item {
                        id: segAll
                        width: segAllRow.implicitWidth + 14
                        height: 24

                        Row {
                            id: segAllRow
                            anchors.centerIn: parent
                            spacing: 4

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "apps"
                                font.family: Size.fontIcon
                                font.pixelSize: Size.iconSize.sm
                                color: root.showAll
                                    ? ThemeColors.primaryContainerText
                                    : ThemeColors.textMuted
                                Behavior on color { CAnim {} }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "全部"
                                font.family: Size.fontSans
                                font.pixelSize: Size.fontSize.labelSmall
                                font.bold: root.showAll
                                color: root.showAll
                                    ? ThemeColors.primaryContainerText
                                    : ThemeColors.textMuted
                                Behavior on color { CAnim {} }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.setFilter(true)
                        }
                    }
                }
            }

            IconBtn {
                icon: "skip_previous"
                onClicked: root.applyDelta(-1)
            }
            IconBtn {
                icon: "skip_next"
                onClicked: root.applyDelta(1)
            }
        }

        Item {
            id: reelArea
            Layout.fillWidth: true
            Layout.fillHeight: true
            // 整块只做位移，淡入交给每张卡自己（见 slot 的 entryOpacity）——
            // 两层都淡的话卡片要穿过两次半透明，边缘会发灰
            transform: Translate {
                y: stagger.shown(1) ? 0 : 14
                Behavior on y { Anim { type: Anim.Enter } }
            }

            onWidthChanged: root.reelW = width
            onHeightChanged: root.reelH = height

            // 一张壁纸一个 delegate，source 一辈子不改。
            Repeater {
                model: root.reel

                Item {
                    id: slot
                    required property int index
                    required property var modelData

                    // 与焦点的格距，**不含**滑动偏移。只在 focusIndex 变时重算，
                    // 也就是每次导航一次。
                    readonly property real baseDelta: {
                        const n = root.reel.length
                        if (n <= 0)
                            return 99
                        let d = index - root.focusIndex
                        if (d > n / 2)
                            d -= n
                        if (d < -n / 2)
                            d += n
                        return d
                    }

                    readonly property real visualDelta: Math.abs(baseDelta) > 6
                        ? baseDelta
                        : baseDelta - root.slideShift
                    readonly property real dist: Math.abs(visualDelta)
                    readonly property bool onStage: dist < 3.2
                    readonly property bool isFocus: dist < 0.2
                    readonly property real poseScale: root.slotScaleOf(visualDelta)
                    readonly property string thumbUrl: {
                        const thumb = String(modelData.thumb || "")
                        return thumb.length ? ("file://" + thumb) : ""
                    }

                    readonly property bool nearNow: dist <= root.preloadDist
                    property bool everLoaded: false
                    onNearNowChanged: if (nearNow) everLoaded = true
                    Component.onCompleted: if (nearNow) everLoaded = true

                    readonly property bool entered:
                        stagger.shown(1 + Math.min(3, Math.round(dist)))
                    property real entryOpacity: entered ? 1 : 0
                    property real entryScale: entered ? 1 : 0.9
                    Behavior on entryOpacity { Anim { type: Anim.EffectsSlow } }
                    Behavior on entryScale { Anim { type: Anim.Enter } }

                    width: root.shotBase
                    height: root.shotBase * root.shotAspect
                    x: reelArea.width / 2 + root.slotOffset(visualDelta) - width / 2
                    y: (reelArea.height - height) / 2
                    z: 20 - dist * 10
                    scale: poseScale * (isFocus ? root.punchScale : 1) * entryScale
                    opacity: (onStage ? root.slotOpacityOf(visualDelta) : 0) * entryOpacity
                    visible: onStage
                    transformOrigin: Item.Center

                    Rectangle {
                        anchors.fill: parent
                        radius: Size.rounding.lg
                        color: ThemeColors.background

                        Rectangle {
                            id: face
                            anchors.fill: parent
                            anchors.margins: 3
                            radius: Size.rounding.md
                            color: ThemeColors.surfaceContainerHigh

                            Image {
                                id: thumbImg
                                anchors.fill: parent
                                source: slot.everLoaded ? slot.thumbUrl : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                                sourceSize.width: root.thumbSource
                                sourceSize.height: root.thumbSource

                                layer.enabled: slot.onStage && status === Image.Ready
                                layer.smooth: true
                                layer.effect: OpacityMask {
                                    maskSource: Item {
                                        width: face.width
                                        height: face.height
                                        Rectangle {
                                            anchors.fill: parent
                                            radius: face.radius
                                            color: "#000000"
                                        }
                                    }
                                }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: slot.thumbUrl.length === 0
                                text: modelData.is_video ? "\uf03d" : "\uf03e"
                                font.family: Size.fontMono
                                font.pixelSize: Size.iconSize.xxl
                                color: ThemeColors.textMuted
                            }

                            Rectangle {
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.margins: 6
                                width: curLabel.implicitWidth + 12
                                height: 18
                                radius: 9
                                color: ThemeColors.primary
                                visible: !!modelData.is_current
                                Text {
                                    id: curLabel
                                    anchors.centerIn: parent
                                    text: "当前"
                                    color: ThemeColors.primaryText
                                    font.pixelSize: Size.fontSize.labelSmall
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (slot.isFocus)
                                        root.activateFocused()
                                    else
                                        root.moveFocus(Math.round(slot.visualDelta))
                                }
                            }
                        }
                    }
                }
            }

            Text {
                anchors.centerIn: parent
                z: 20
                visible: root.reel.length === 0 && !Lianwall.loading
                // 空态自己淡入：上面那层整块的淡入已经撤了
                opacity: stagger.shown(1) ? 1 : 0
                Behavior on opacity { Anim { type: Anim.EffectsSlow } }
                text: Lianwall.error.length > 0
                    ? Lianwall.error
                    : (!root.showAll && Lianwall.items.length > 0
                        ? ("当前模式下暂无" + root.orientationLabel + "壁纸，按 Space 查看全部")
                        : "暂无壁纸")
                color: ThemeColors.textMuted
                font.family: Size.fontSans
                font.pixelSize: Size.fontSize.bodyLarge
            }
        }
    }
}
