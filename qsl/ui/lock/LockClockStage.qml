// LockClockStage — 中景主视觉时钟舞台（仿 YukiLog 首屏主标题交互基因）
//
// 特色：
//   · 时钟拆为五枚字符槽位（H H : M M），冒号取壁纸动态副色微光呼吸
//   · 鼠标悬停时钟时字符间距轻盈舒展，并触发左右往返脆弹跳波（纯悬停态才跑计时器，空闲 0 消耗）
//   · 下方承接诗意日期、农历与下一法定假期倒计时；轻度暗影托底确保任意亮/暗壁纸皆可读

import QtQuick
import qs.data.state

Column {
    id: root

    required property var theme
    property string timeStr: "00:00"
    property string dateStr: ""
    property string holidayLine: ""
    property bool compact: false
    property bool narrow: false
    property bool cleanMode: false
    property bool dismissing: false

    signal focusWanted()

    spacing: compact ? Size.spacing.xs : Size.spacing.sm

    readonly property int digitPx: compact
        ? Math.round(Size.fontSize.displayLarge * 1.18)
        : (narrow ? Math.round(Size.fontSize.displayLarge * 1.36)
                  : Math.round(Size.fontSize.displayLarge * 1.62))

    readonly property var chars: {
        const s = String(root.timeStr || "00:00")
        const out = []
        for (let i = 0; i < s.length; i++)
            out.push(s.charAt(i))
        return out
    }

    property bool hovered: false
    property int waveIdx: 0
    property int waveDir: 1
    property int hoppingSlot: -1

    function _stopWave() {
        waveTimer.stop()
        turnPause.stop()
        hoppingSlot = -1
    }

    onHoveredChanged: {
        if (hovered && Size.anim.durNormal > 0 && !cleanMode && !dismissing) {
            waveIdx = 0
            waveDir = 1
            waveTimer.interval = 120
            waveTimer.restart()
        } else {
            _stopWave()
        }
    }

    onCleanModeChanged: if (cleanMode) _stopWave()
    onDismissingChanged: if (dismissing) _stopWave()

    Timer {
        id: waveTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (!root.hovered)
                return
            const count = root.chars.length
            if (count <= 0)
                return
            root.hoppingSlot = root.waveIdx
            hopReset.restart()

            const next = root.waveIdx + root.waveDir
            if (next >= count || next < 0) {
                root.waveDir = -root.waveDir
                root.waveIdx = count > 1 ? (root.waveIdx + root.waveDir) : 0
                turnPause.restart()
            } else {
                root.waveIdx = next
                waveTimer.interval = 115
                waveTimer.restart()
            }
        }
    }

    Timer {
        id: hopReset
        interval: 220
        repeat: false
        onTriggered: root.hoppingSlot = -1
    }

    Timer {
        id: turnPause
        interval: 520
        repeat: false
        onTriggered: {
            if (root.hovered) {
                waveTimer.interval = 115
                waveTimer.restart()
            }
        }
    }

    // ---- 主时钟行（悬停字距舒展 + 单字轻跳波） ----
    Item {
        id: clockWrap
        anchors.horizontalCenter: parent.horizontalCenter
        width: digitRow.implicitWidth + 16
        height: digitRow.implicitHeight

        Row {
            id: digitRow
            anchors.centerIn: parent
            spacing: root.hovered ? 8 : 2
            Behavior on spacing { Anim { type: Anim.SpatialFast } }

            Repeater {
                model: root.chars

                delegate: Item {
                    id: slot
                    required property string modelData
                    required property int index

                    readonly property bool isColon: modelData === ":"
                    readonly property bool isHopping: root.hoppingSlot === index

                    // 等宽槽位：数字走固定比例宽，避免分钟跳变时整体左右微抖
                    width: isColon ? Math.round(root.digitPx * 0.36) : Math.round(root.digitPx * 0.62)
                    height: Math.round(root.digitPx * 1.12)

                    property real hopY: isHopping ? -11 : 0
                    property real hopScale: isHopping ? 1.09 : 1.0
                    Behavior on hopY { Anim { type: Anim.SpatialFast } }
                    Behavior on hopScale { Anim { type: Anim.SpatialFast } }

                    // 柔暗投影层（零 Shader / DropShadow 开销）
                    Text {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: 4
                        text: slot.modelData
                        color: Qt.rgba(0, 0, 0, 0.36)
                        font.family: Size.fontSans
                        font.pixelSize: root.digitPx
                        font.weight: Font.Bold
                        transform: [
                            Translate { y: slot.hopY },
                            Scale {
                                origin.x: width / 2
                                origin.y: height / 2
                                xScale: slot.hopScale
                                yScale: slot.hopScale
                            }
                        ]
                    }

                    // 冒号微光脉冲 + 主字形
                    Text {
                        id: glyph
                        anchors.centerIn: parent
                        text: slot.modelData
                        color: slot.isColon
                            ? (root.hovered ? root.theme.accentSecondaryBright : root.theme.accentSecondary)
                            : (slot.isHopping ? root.theme.accentBright : root.theme.ink)
                        font.family: Size.fontSans
                        font.pixelSize: root.digitPx
                        font.weight: Font.Bold
                        Behavior on color { CAnim {} }

                        property real colonBreath: 1.0
                        opacity: slot.isColon ? colonBreath : 1.0

                        SequentialAnimation {
                            running: slot.isColon && !root.cleanMode && !root.dismissing && Size.anim.durNormal > 0
                            loops: Animation.Infinite
                            NumberAnimation {
                                target: glyph
                                property: "colonBreath"
                                from: 0.96
                                to: 0.42
                                duration: 1100
                                easing.type: Easing.InOutSine
                            }
                            NumberAnimation {
                                target: glyph
                                property: "colonBreath"
                                from: 0.42
                                to: 0.96
                                duration: 1100
                                easing.type: Easing.InOutSine
                            }
                        }

                        transform: [
                            Translate { y: slot.hopY },
                            Scale {
                                origin.x: glyph.width / 2
                                origin.y: glyph.height / 2
                                xScale: slot.hopScale
                                yScale: slot.hopScale
                            }
                        ]
                    }
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: root.hovered = true
            onExited: root.hovered = false
            onClicked: root.focusWanted()
        }
    }

    // ---- 日期 + 农历 / 节假日副行 ----
    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Size.spacing.sm

        Text {
            text: root.dateStr
            color: root.theme.ink
            opacity: 0.88
            font.family: Size.fontSans
            font.pixelSize: root.compact ? Size.fontSize.titleSmall : Size.fontSize.titleMedium
            font.weight: Font.Medium
            font.letterSpacing: 1.6
            style: Text.Raised
            styleColor: Qt.rgba(0, 0, 0, 0.35)
        }

        Text {
            visible: root.holidayLine.length > 0 && !root.compact
            text: "·"
            color: root.theme.accent
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.titleMedium
            font.weight: Font.Bold
        }

        Text {
            visible: root.holidayLine.length > 0 && !root.compact
            text: root.holidayLine
            color: root.theme.inkDim
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.bodyMedium
            font.letterSpacing: 0.8
            style: Text.Raised
            styleColor: Qt.rgba(0, 0, 0, 0.35)
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.focusWanted()
        }
    }

    // 窄/矮屏把农历假期折到独立一行，防止裁切
    Text {
        visible: root.holidayLine.length > 0 && root.compact
        anchors.horizontalCenter: parent.horizontalCenter
        text: root.holidayLine
        color: root.theme.inkDim
        font.family: Size.fontSans
        font.pixelSize: Size.fontSize.bodySmall
        font.letterSpacing: 0.6
        style: Text.Raised
        styleColor: Qt.rgba(0, 0, 0, 0.35)
    }
}
