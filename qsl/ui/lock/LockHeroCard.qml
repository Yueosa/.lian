// LockHeroCard — 近景通透深玻璃卡（YukiLog .welcome-quote 同源结构）
//
// 整合三项核心体验：
//   1. 光标追光微光玻璃（无 backdrop-filter 糊化，保持壁纸清晰通透，鼠标靠近时显现主/副色追光）
//   2. Hitokoto 8 秒循环打字机（打出 → 停 8s → 逐字回删 → 重打/切句，带主副色呼吸光标）
//   3. 一体化沉浸密码输入框（聚焦柔光描边、认证中蓝粉/主副色扫光条、输错弹性抖动）
//
// 安全：密码明文不往外散，对外仅暴露 forceFocus / clear / text / shake。

import QtQuick
import qs.data.state
import qs.data.service

Item {
    id: root

    required property var theme
    property bool failed: false
    property bool unlocking: false
    property bool dismissing: false
    property bool cleanMode: false
    property bool compact: false
    property bool narrow: false

    // 由页根传入的舞台内光标状态，驱动追光玻璃（不拦截任何点击）
    property Item stageItem: null
    property real pointerX: 0
    property real pointerY: 0
    property bool pointerActive: false

    signal submit()
    signal escapeRequested()
    signal tabCycleRequested(bool reverse)
    signal quickTabRequested(int tabIndex)
    signal wakeRequested()
    signal typingStarted()
    signal userActivity()

    implicitWidth: narrow ? 380 : 520
    implicitHeight: cardCol.implicitHeight + (compact ? 36 : 48)
    height: implicitHeight

    // ---- 对外密码接口 ----
    function forceFocus() {
        if (!root.dismissing)
            pwdInput.forceActiveFocus()
    }
    function clear() { pwdInput.text = "" }
    function text() { return pwdInput.text }
    function shake() { shakeAnim.restart() }

    // ---- 光标追光定位计算 ----
    property real spotX: width * 0.5
    property real spotY: height * 0.5
    property bool pointerNear: false

    function updateSpotlight() {
        if (!root.pointerActive || root.cleanMode || root.dismissing || !root.stageItem || root.width <= 0) {
            root.pointerNear = false
            return
        }
        const pt = root.mapFromItem(root.stageItem, root.pointerX, root.pointerY)
        const pad = 110
        const near = pt.x >= -pad && pt.x <= root.width + pad
            && pt.y >= -pad && pt.y <= root.height + pad
        root.pointerNear = near
        if (near) {
            root.spotX = pt.x
            root.spotY = pt.y
        }
    }

    onPointerXChanged: updateSpotlight()
    onPointerYChanged: updateSpotlight()
    onPointerActiveChanged: updateSpotlight()
    onCleanModeChanged: {
        updateSpotlight()
        if (!cleanMode)
            _resumeTypeIfIdle()
        else
            typeTimer.stop()
    }
    onDismissingChanged: {
        if (dismissing)
            typeTimer.stop()
    }

    // ---- Hitokoto 8 秒循环打字机状态机 ----
    property string activeQuote: ""
    property string activeFrom: ""
    property string pendingQuote: ""
    property string pendingFrom: ""
    property string typedText: ""
    property int typeIndex: 0
    // "type" | "hold" | "delete" | "pause"
    property string typePhase: "type"
    property bool quoteFinished: false

    function _charsOf(str) {
        return Array.from(String(str || ""))
    }

    function _scheduleStep(phase, ms) {
        typePhase = phase
        if (root.cleanMode || root.dismissing)
            return
        typeTimer.interval = Math.max(16, ms)
        typeTimer.restart()
    }

    function _startQuote(text, from) {
        activeQuote = String(text || "")
        activeFrom = String(from || "")
        pendingQuote = ""
        pendingFrom = ""
        typedText = ""
        typeIndex = 0
        quoteFinished = false
        if (Size.anim.durNormal <= 0) {
            typedText = activeQuote
            typeIndex = _charsOf(activeQuote).length
            quoteFinished = true
            return
        }
        _scheduleStep("type", 140)
    }

    function _resumeTypeIfIdle() {
        if (typeTimer.running || root.cleanMode || root.dismissing || Size.anim.durNormal <= 0)
            return
        if (activeQuote.length === 0)
            return
        const len = _charsOf(activeQuote).length
        if (typeIndex >= len)
            _scheduleStep("hold", 8000)
        else
            _scheduleStep("type", 80)
    }

    function replayNewQuote() {
        Hitokoto.refresh()
        if (Size.anim.durNormal <= 0) {
            if (Hitokoto.text.length > 0) {
                activeQuote = Hitokoto.text
                activeFrom = Hitokoto.from
                typedText = activeQuote
                quoteFinished = true
            }
            return
        }
        if (typeIndex > 0) {
            quoteFinished = false
            _scheduleStep("delete", 24)
        } else {
            _scheduleStep("type", 80)
        }
    }

    Connections {
        target: Hitokoto
        function onTextChanged() {
            const txt = String(Hitokoto.text || "").trim()
            const frm = String(Hitokoto.from || "").trim()
            if (!txt.length)
                return
            if (root.activeQuote.length === 0) {
                root._startQuote(txt, frm)
                return
            }
            if (txt !== root.activeQuote) {
                root.pendingQuote = txt
                root.pendingFrom = frm
                // 若当前刚删空等待重打，立刻接上新句
                if (root.typePhase === "pause" || (root.typePhase === "type" && root.typeIndex === 0)) {
                    root._startQuote(txt, frm)
                }
            }
        }
    }

    Timer {
        id: typeTimer
        repeat: false
        onTriggered: {
            if (root.cleanMode || root.dismissing)
                return
            const chars = root._charsOf(root.activeQuote)
            const total = chars.length

            if (root.typePhase === "type") {
                if (root.typeIndex < total) {
                    root.typeIndex += 1
                    root.typedText = chars.slice(0, root.typeIndex).join("")
                    const ch = chars[root.typeIndex - 1] || ""
                    const punct = /[，、。；！？,.!?…]/.test(ch)
                    root._scheduleStep("type", punct ? 140 : 52)
                } else {
                    root.quoteFinished = true
                    root._scheduleStep("hold", 8000)
                }
            } else if (root.typePhase === "hold") {
                root.quoteFinished = false
                root._scheduleStep("delete", 32)
            } else if (root.typePhase === "delete") {
                if (root.typeIndex > 0) {
                    root.typeIndex -= 1
                    root.typedText = chars.slice(0, root.typeIndex).join("")
                    root._scheduleStep("delete", 26)
                } else {
                    // 回删完毕：顺手异步拉一句新鲜一言，停顿 440ms 后开打
                    if (root.pendingQuote.length === 0)
                        Hitokoto.refresh()
                    root._scheduleStep("pause", 440)
                }
            } else {
                if (root.pendingQuote.length > 0) {
                    root._startQuote(root.pendingQuote, root.pendingFrom)
                } else {
                    root._startQuote(root.activeQuote, root.activeFrom)
                }
            }
        }
    }

    Component.onCompleted: {
        if (Hitokoto.text && Hitokoto.text.length > 0) {
            _startQuote(Hitokoto.text, Hitokoto.from)
            // 后台更新一句供下一轮轮换
            Hitokoto.refresh()
        } else {
            Hitokoto.useFallback()
            _startQuote(Hitokoto.text, Hitokoto.from)
            Hitokoto.refresh()
        }
    }

    Component.onDestruction: {
        typeTimer.stop()
        Hitokoto.abort()
    }

    // ---- 玻璃卡外壳 ----
    Rectangle {
        id: glassShell
        anchors.fill: parent
        radius: Size.rounding.xl
        color: root.theme.glassBg
        border.width: 1
        border.color: root.failed
            ? ThemeColors.withAlpha(root.theme.danger, 0.72)
            : (root.pointerNear || pwdInput.activeFocus
                ? root.theme.glassBorderHover
                : root.theme.glassBorder)
        Behavior on border.color { CAnim {} }

        // 内嵌追光高光层（纯 GPU 同心柔光晕，零 Shape/CurveRenderer、零 Canvas）
        Rectangle {
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, glassShell.radius - 1)
            color: "transparent"
            clip: true
            opacity: root.pointerNear ? 1.0 : 0.0
            Behavior on opacity { Anim { type: Anim.Effects } }

            Item {
                x: root.spotX
                y: root.spotY

                Rectangle {
                    width: 340
                    height: 340
                    x: -width * 0.5
                    y: -height * 0.5
                    radius: width * 0.5
                    color: ThemeColors.withAlpha(root.theme.accentSecondary, 0.055)
                }
                Rectangle {
                    width: 220
                    height: 220
                    x: -width * 0.5
                    y: -height * 0.5
                    radius: width * 0.5
                    color: ThemeColors.withAlpha(root.theme.accent, 0.085)
                }
                Rectangle {
                    width: 118
                    height: 118
                    x: -width * 0.5
                    y: -height * 0.5
                    radius: width * 0.5
                    color: ThemeColors.withAlpha(root.theme.accentBright, 0.09)
                }
            }
        }

        // 顶部细腻镜面高光边（冰蓝/主色 → 副色渐隐发丝线）
        Rectangle {
            anchors.top: parent.top
            anchors.topMargin: 1
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width * 0.68
            height: 1
            opacity: root.pointerNear ? 0.85 : 0.48
            Behavior on opacity { Anim { type: Anim.Effects } }
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0) }
                GradientStop { position: 0.35; color: ThemeColors.withAlpha(root.theme.accentBright, 0.72) }
                GradientStop { position: 0.65; color: ThemeColors.withAlpha(root.theme.accentSecondaryBright, 0.64) }
                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
            }
        }
    }

    // ---- 卡片内部排布：打字机语录 + 发丝线 + 一体化密码胶囊 ----
    Column {
        id: cardCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: root.compact ? Size.spacing.lg : Size.spacing.xl
        anchors.rightMargin: root.compact ? Size.spacing.lg : Size.spacing.xl
        spacing: root.compact ? Size.spacing.md : Size.spacing.lg

        // ---- 1. 打字机语录区（点击立刻切新一句） ----
        Item {
            width: parent.width
            height: quoteCol.implicitHeight

            Column {
                id: quoteCol
                width: parent.width
                spacing: Size.spacing.xs

                // 隐形占位 + 实时打字叠放，彻底避免逐字打出时卡片高度跳动
                Item {
                    width: parent.width
                    height: Math.max(ghostText.implicitHeight, liveRow.implicitHeight)

                    Text {
                        id: ghostText
                        width: parent.width
                        text: root.activeQuote + " "
                        opacity: 0
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        font.family: Size.fontSans
                        font.pixelSize: root.compact ? Size.fontSize.bodyMedium : Size.fontSize.bodyLarge
                        lineHeight: 1.55
                    }

                    Item {
                        id: liveRow
                        width: parent.width
                        implicitHeight: liveText.implicitHeight

                        Text {
                            id: liveText
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.Wrap
                            textFormat: Text.PlainText
                            text: root.typedText + (Size.anim.durNormal > 0 && !root.cleanMode ? " " : "")
                            color: root.theme.ink
                            opacity: 0.94
                            font.family: Size.fontSans
                            font.pixelSize: root.compact ? Size.fontSize.bodyMedium : Size.fontSize.bodyLarge
                            lineHeight: 1.55
                        }

                        // 紧贴末尾文字的冰蓝→副色呼吸光标
                        Rectangle {
                            id: caret
                            visible: Size.anim.durNormal > 0 && !root.cleanMode
                            width: 2
                            height: Math.round(liveText.font.pixelSize * 1.15)
                            radius: 1
                            // 单行时精确定位到末字右侧，多行时贴近末行尾
                            x: Math.min(parent.width - 4,
                                        (parent.width + Math.min(parent.width, liveText.paintedWidth)) * 0.5 + 3)
                            y: Math.max(2, liveText.paintedHeight - height - 3)
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: root.theme.accentBright }
                                GradientStop { position: 1.0; color: root.theme.accentSecondaryBright }
                            }

                            SequentialAnimation on opacity {
                                running: caret.visible && !root.dismissing
                                loops: Animation.Infinite
                                NumberAnimation { from: 0.95; to: 0.14; duration: 520; easing.type: Easing.InOutSine }
                                NumberAnimation { from: 0.14; to: 0.95; duration: 520; easing.type: Easing.InOutSine }
                            }
                        }
                    }
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    text: root.activeFrom.length > 0 ? ("—— " + root.activeFrom) : ""
                    visible: root.activeFrom.length > 0
                    opacity: root.quoteFinished ? 0.62 : 0.0
                    Behavior on opacity { Anim { type: Anim.EffectsSlow } }
                    color: root.theme.inkDim
                    font.family: Size.fontSans
                    font.pixelSize: Size.fontSize.labelSmall
                    font.letterSpacing: 0.8
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.replayNewQuote()
                    root.userActivity()
                    root.forceFocus()
                }
            }
        }

        // ---- 2. 柔光分割发丝线 ----
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: parent.width * 0.72
            height: 1
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0) }
                GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, 0.18) }
                GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
            }
        }

        // ---- 3. 一体化密码输入胶囊 ----
        Item {
            id: pwdWrap
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(356, parent.width)
            height: 48
            transform: Translate { id: pwdShake; x: 0 }

            Rectangle {
                id: pwdPill
                anchors.fill: parent
                radius: Size.rounding.full
                color: root.theme.glassBgSoft
                border.width: 1.5
                border.color: root.failed
                    ? root.theme.danger
                    : (pwdInput.activeFocus
                        ? root.theme.glassBorderActive
                        : root.theme.glassBorder)
                Behavior on border.color { CAnim {} }
                clip: true

                Row {
                    anchors.fill: parent
                    anchors.leftMargin: Size.spacing.lg
                    anchors.rightMargin: Size.spacing.sm
                    spacing: Size.spacing.sm

                    // 左侧锁态图标
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.failed ? "error_outline"
                            : (root.unlocking ? "hourglass_top" : "lock")
                        font.family: Size.fontIcon
                        font.pixelSize: Size.iconSize.xl
                        color: root.failed
                            ? root.theme.danger
                            : (pwdInput.activeFocus ? root.theme.accentBright : root.theme.inkFaint)
                        Behavior on color { CAnim {} }
                    }

                    // 密码输入核心
                    TextInput {
                        id: pwdInput
                        width: parent.width - Size.iconSize.xl - submitBtn.width - Size.spacing.sm * 2
                        anchors.verticalCenter: parent.verticalCenter
                        color: root.theme.ink
                        selectionColor: ThemeColors.withAlpha(root.theme.accent, 0.35)
                        selectedTextColor: root.theme.ink
                        font.family: Size.fontSans
                        font.pixelSize: Size.fontSize.bodyMedium
                        echoMode: TextInput.Password
                        passwordCharacter: "●"
                        clip: true
                        focus: true
                        selectByMouse: true
                        enabled: !root.unlocking && !root.dismissing
                        horizontalAlignment: Text.AlignHCenter

                        onTextChanged: {
                            if (text.length > 0)
                                root.typingStarted()
                        }

                        Keys.onReturnPressed: root.submit()
                        Keys.onEnterPressed: root.submit()
                        Keys.onEscapePressed: (event) => {
                            root.escapeRequested()
                            event.accepted = true
                        }
                        Keys.onTabPressed: (event) => {
                            root.tabCycleRequested(false)
                            event.accepted = true
                        }
                        Keys.onBacktabPressed: (event) => {
                            root.tabCycleRequested(true)
                            event.accepted = true
                        }
                        Keys.onPressed: (event) => {
                            root.userActivity()
                            if ((event.modifiers & Qt.AltModifier)
                                    && event.key >= Qt.Key_1 && event.key <= Qt.Key_4) {
                                root.quickTabRequested(event.key - Qt.Key_1)
                                event.accepted = true
                                return
                            }
                            if (root.cleanMode && event.text && event.text.length > 0) {
                                root.wakeRequested()
                            }
                        }

                        Text {
                            anchors.fill: parent
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            visible: !pwdInput.text
                            text: root.unlocking ? "验证身份中…"
                                : (root.failed ? "密码错误，请重试" : "输入密码解锁")
                            color: root.failed ? root.theme.danger : root.theme.inkFaint
                            font.family: Size.fontSans
                            font.pixelSize: Size.fontSize.bodyMedium
                            font.letterSpacing: 1.0
                        }
                    }

                    // 右侧提交圆钮
                    Rectangle {
                        id: submitBtn
                        anchors.verticalCenter: parent.verticalCenter
                        width: 34
                        height: 34
                        radius: Size.rounding.full
                        readonly property bool hasText: pwdInput.text.length > 0 && !root.unlocking
                        color: hasText
                            ? root.theme.accent
                            : (submitMa.containsMouse ? root.theme.glassItemHover : root.theme.glassItemBg)
                        Behavior on color { CAnim {} }

                        Text {
                            anchors.centerIn: parent
                            text: root.unlocking ? "sync" : "arrow_forward"
                            font.family: Size.fontIcon
                            font.pixelSize: Size.iconSize.lg
                            color: submitBtn.hasText ? root.theme.accentOnBright : root.theme.inkDim

                            RotationAnimation on rotation {
                                running: root.unlocking && Size.anim.durNormal > 0
                                from: 0
                                to: 360
                                duration: 900
                                loops: Animation.Infinite
                            }
                        }

                        MouseArea {
                            id: submitMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            enabled: !root.unlocking && !root.dismissing
                            onClicked: {
                                if (pwdInput.text.length > 0)
                                    root.submit()
                                else
                                    root.forceFocus()
                            }
                        }
                    }
                }

                // 认证中底部主/副色流光扫光条（复刻 YukiLog prelude.css .bar）
                Item {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 3
                    visible: root.unlocking

                    Rectangle {
                        id: sweepBar
                        width: parent.width * 0.42
                        height: parent.height
                        radius: Size.rounding.full
                        x: -width
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0) }
                            GradientStop { position: 0.35; color: root.theme.accentBright }
                            GradientStop { position: 0.7; color: root.theme.accentSecondaryBright }
                            GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 0) }
                        }

                        NumberAnimation on x {
                            running: root.unlocking && Size.anim.durNormal > 0
                            from: -sweepBar.width
                            to: pwdPill.width + sweepBar.width * 0.2
                            duration: 1150
                            easing.type: Easing.InOutQuad
                            loops: Animation.Infinite
                        }
                    }
                }
            }

            // 装饰性动画：密码错误弹性抖动
            SequentialAnimation {
                id: shakeAnim
                NumberAnimation { target: pwdShake; property: "x"; to: 14; duration: 40 }
                NumberAnimation { target: pwdShake; property: "x"; to: -12; duration: 48 }
                NumberAnimation { target: pwdShake; property: "x"; to: 8; duration: 40 }
                NumberAnimation { target: pwdShake; property: "x"; to: -5; duration: 38 }
                NumberAnimation { target: pwdShake; property: "x"; to: 0; duration: 36 }
            }
        }
    }
}
