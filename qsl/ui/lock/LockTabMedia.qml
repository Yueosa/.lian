// LockTabMedia — 顶部抽屉「媒体」页（按需挂载，关即释放 Lyrics 与进度 Timer）
//
// 内容：
//   · 封面 + 曲目/艺人/多播放器切换 + 可拖曳进度条 + 五枚传输键 + 音量静音与滑块
//   · 右侧（窄屏下方）同步滚动 5 行焦点歌词，仅在打开本页且有播放器时激活 Lyrics

import QtQuick
import qs.data.state
import qs.data.service

Item {
    id: root

    required property var theme
    property bool narrow: false

    signal focusWanted()

    readonly property bool hasMedia: Media.hasActive
    readonly property string trackTitle: hasMedia ? (Media.trackTitle || "未知曲目") : ""
    readonly property string trackArtist: Media.trackArtist
    readonly property string artUrl: Media.trackArtUrl
    readonly property real trackLength: Media.trackLength

    property real seekPos: 0
    property bool seeking: false

    readonly property string volIcon: {
        if (!Volume.hasSink || Volume.sinkMuted)
            return "volume_off"
        const v = Volume.sinkVolume || 0
        if (v >= 0.66) return "volume_up"
        if (v >= 0.33) return "volume_down"
        return "volume_mute"
    }

    readonly property var lyricWindow: {
        const lines = Lyrics.lines || []
        const cur = Lyrics.currentIndex
        const out = []
        for (let i = cur - 2; i <= cur + 2; i++) {
            out.push({
                text: (i >= 0 && i < lines.length) ? String(lines[i].text || "") : " ",
                current: i === cur && i >= 0 && i < lines.length,
                dist: Math.abs(i - cur)
            })
        }
        return out
    }

    implicitHeight: hasMedia
        ? (narrow ? stackedCol.implicitHeight : leftPane.implicitHeight)
        : 128

    Component.onCompleted: {
        Lyrics.acquire()
        if (Media.hasActive) {
            seekPos = Media.position()
            Media.syncLyrics()
            if (Media.isMusic)
                Lyrics.syncPosition(seekPos)
        }
    }

    Component.onDestruction: {
        Lyrics.release()
    }

    Connections {
        target: Media
        function onTrackChanged() {
            root.seekPos = Media.position()
            Media.syncLyrics()
        }
        function onSeeked() {
            if (!root.seeking) {
                root.seekPos = Media.position()
                if (Media.isMusic)
                    Lyrics.syncPosition(root.seekPos)
            }
        }
    }

    Timer {
        interval: 350
        running: root.hasMedia
        repeat: true
        onTriggered: {
            if (!root.seeking)
                root.seekPos = Media.position()
            if (Media.isMusic)
                Lyrics.syncPosition(root.seekPos)
        }
    }

    component MediaBtn: Item {
        id: btn
        property string glyph: ""
        property bool primary: false
        property bool active: false
        signal triggered()

        width: primary ? 40 : 34
        height: width

        Rectangle {
            anchors.fill: parent
            radius: Size.rounding.full
            color: primary
                ? root.theme.accent
                : (bma.containsMouse ? root.theme.glassItemHover : "transparent")
            opacity: btn.enabled ? 1.0 : 0.35
            Behavior on color { CAnim {} }
        }

        Text {
            anchors.centerIn: parent
            text: btn.glyph
            font.family: Size.fontIcon
            font.pixelSize: btn.primary ? Size.iconSize.xl : Size.iconSize.lg
            color: btn.primary
                ? root.theme.accentOnBright
                : (btn.active ? root.theme.accentBright : root.theme.ink)
        }

        MouseArea {
            id: bma
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: btn.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
                if (btn.enabled)
                    btn.triggered()
                root.focusWanted()
            }
        }
    }

    // ---- 空态：没有正在运行的播放器 ----
    Column {
        anchors.centerIn: parent
        visible: !root.hasMedia
        spacing: Size.spacing.sm

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "music_off"
            font.family: Size.fontIcon
            font.pixelSize: Size.iconSize.xxl
            color: root.theme.inkFaint
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "当前没有播放中的媒体"
            font.family: Size.fontSans
            font.pixelSize: Size.fontSize.bodyMedium
            color: root.theme.inkDim
        }
    }

    // ---- 宽屏左右双栏 / 窄屏纵排 ----
    Grid {
        id: stackedCol
        anchors.fill: parent
        visible: root.hasMedia
        columns: root.narrow ? 1 : 2
        spacing: Size.spacing.lg

        // ---- 左：封面、曲目、进度、控制、音量 ----
        Column {
            id: leftPane
            width: root.narrow ? stackedCol.width : Math.round(stackedCol.width * 0.50)
            spacing: Size.spacing.md

            // 封面 + 曲名 + 播放器切换
            Row {
                width: parent.width
                spacing: Size.spacing.md

                Rectangle {
                    width: 68
                    height: 68
                    radius: Size.rounding.md
                    color: ThemeColors.withAlpha(root.theme.accent, 0.22)
                    border.width: 1
                    border.color: root.theme.glassBorder
                    clip: true

                    Image {
                        anchors.fill: parent
                        source: root.artUrl
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        smooth: true
                        sourceSize: Qt.size(136, 136)
                        visible: status === Image.Ready
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: root.artUrl.length === 0
                        text: "album"
                        font.family: Size.fontIcon
                        font.pixelSize: Size.iconSize.xxl
                        color: root.theme.accentBright
                    }
                }

                Column {
                    width: parent.width - 68 - Size.spacing.md
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4

                    // 播放器来源与切源按钮
                    Row {
                        spacing: Size.spacing.xs
                        Rectangle {
                            height: 20
                            width: srcRow.implicitWidth + 14
                            radius: Size.rounding.full
                            color: root.theme.glassItemBg
                            border.width: 1
                            border.color: root.theme.glassBorderSoft

                            Row {
                                id: srcRow
                                anchors.centerIn: parent
                                spacing: 4
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Media.activeIdentity
                                    color: root.theme.accentBright
                                    font.family: Size.fontSans
                                    font.pixelSize: Size.fontSize.labelSmall
                                    font.weight: Font.Medium
                                }
                                Text {
                                    visible: Media.count > 1
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "swap_horiz"
                                    font.family: Size.fontIcon
                                    font.pixelSize: Size.iconSize.sm
                                    color: root.theme.inkDim
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                enabled: Media.count > 1
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: {
                                    Media.nextPlayer()
                                    root.focusWanted()
                                }
                            }
                        }
                    }

                    Text {
                        width: parent.width
                        text: root.trackTitle
                        color: root.theme.ink
                        font.family: Size.fontSans
                        font.pixelSize: Size.fontSize.titleMedium
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: root.trackArtist.length > 0 ? root.trackArtist : "未知艺人"
                        color: root.theme.inkDim
                        font.family: Size.fontSans
                        font.pixelSize: Size.fontSize.bodySmall
                        elide: Text.ElideRight
                    }
                }
            }

            // 进度条 + 时长
            Column {
                width: parent.width
                spacing: 4

                Item {
                    width: parent.width
                    height: 16

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 4
                        radius: 2
                        color: Qt.rgba(1, 1, 1, 0.16)

                        Rectangle {
                            height: parent.height
                            width: {
                                const len = root.trackLength
                                if (len <= 0) return 0
                                return parent.width * Math.max(0, Math.min(1, root.seekPos / len))
                            }
                            radius: parent.radius
                            gradient: Gradient {
                                orientation: Gradient.Horizontal
                                GradientStop { position: 0.0; color: root.theme.accent }
                                GradientStop { position: 1.0; color: root.theme.accentSecondary }
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        anchors.topMargin: -6
                        anchors.bottomMargin: -6
                        enabled: Media.canSeek && root.trackLength > 0
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onPressed: root.seeking = true
                        onPositionChanged: (mouse) => {
                            if (!pressed || root.trackLength <= 0)
                                return
                            root.seekPos = Math.max(0, Math.min(1, mouse.x / width)) * root.trackLength
                        }
                        onReleased: (mouse) => {
                            if (root.trackLength > 0) {
                                Media.seekFraction(mouse.x / width)
                                root.seekPos = Media.position()
                            }
                            root.seeking = false
                            root.focusWanted()
                        }
                    }
                }

                Item {
                    width: parent.width
                    height: 14
                    Text {
                        anchors.left: parent.left
                        text: Media.formatTime(root.seekPos)
                        color: root.theme.inkFaint
                        font.family: Size.fontMono
                        font.pixelSize: Size.fontSize.labelSmall
                    }
                    Text {
                        anchors.right: parent.right
                        text: root.trackLength > 0 ? Media.formatTime(root.trackLength) : "--:--"
                        color: root.theme.inkFaint
                        font.family: Size.fontMono
                        font.pixelSize: Size.fontSize.labelSmall
                    }
                }
            }

            // 五枚控制键
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Size.spacing.sm

                MediaBtn {
                    glyph: "shuffle"
                    active: Media.shuffleOn
                    enabled: Media.shuffleOk
                    onTriggered: Media.toggleShuffle()
                }
                MediaBtn {
                    glyph: "skip_previous"
                    onTriggered: Media.previousTrack()
                }
                MediaBtn {
                    glyph: Media.playing ? "pause" : "play_arrow"
                    primary: true
                    onTriggered: Media.playPause()
                }
                MediaBtn {
                    glyph: "skip_next"
                    onTriggered: Media.nextTrack()
                }
                MediaBtn {
                    glyph: Media.loopOne ? "repeat_one" : "repeat"
                    active: Media.loopOn
                    enabled: Media.loopOk
                    onTriggered: Media.cycleLoop()
                }
            }

            // PipeWire 音量条
            Row {
                width: parent.width
                spacing: Size.spacing.sm
                opacity: Volume.hasSink ? 1.0 : 0.4

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.volIcon
                    font.family: Size.fontIcon
                    font.pixelSize: Size.iconSize.lg
                    color: Volume.sinkMuted ? root.theme.danger : root.theme.inkDim

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -6
                        enabled: Volume.hasSink
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            Volume.toggleSinkMute()
                            root.focusWanted()
                        }
                    }
                }

                Item {
                    width: parent.width - Size.iconSize.lg - volPct.implicitWidth - Size.spacing.sm * 2
                    height: 16
                    anchors.verticalCenter: parent.verticalCenter

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        height: 3
                        radius: 1.5
                        color: Qt.rgba(1, 1, 1, 0.16)

                        Rectangle {
                            height: parent.height
                            width: parent.width * (Volume.sinkMuted ? 0 : Math.max(0, Math.min(1, Volume.sinkVolume || 0)))
                            radius: parent.radius
                            color: root.theme.accentBright
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        anchors.topMargin: -8
                        anchors.bottomMargin: -8
                        enabled: Volume.hasSink
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        preventStealing: true
                        onPressed: (mouse) => Volume.setSinkVolume(Math.max(0, Math.min(1, mouse.x / width)))
                        onPositionChanged: (mouse) => {
                            if (pressed)
                                Volume.setSinkVolume(Math.max(0, Math.min(1, mouse.x / width)))
                        }
                        onReleased: root.focusWanted()
                    }
                }

                Text {
                    id: volPct
                    anchors.verticalCenter: parent.verticalCenter
                    text: Volume.sinkMuted ? "静音" : (Math.round((Volume.sinkVolume || 0) * 100) + "%")
                    color: root.theme.inkFaint
                    font.family: Size.fontMono
                    font.pixelSize: Size.fontSize.labelSmall
                }
            }
        }

        // ---- 右：实时焦点歌词窗 ----
        Rectangle {
            width: root.narrow ? stackedCol.width : Math.round(stackedCol.width - leftPane.width - Size.spacing.lg)
            height: root.narrow ? Math.min(168, lyricCol.implicitHeight + 24) : Math.max(leftPane.implicitHeight, root.height)
            radius: Size.rounding.lg
            color: root.theme.glassItemBg
            border.width: 1
            border.color: root.theme.glassBorderSoft
            clip: true

            Column {
                id: lyricCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Size.spacing.md
                spacing: Size.spacing.sm

                Repeater {
                    model: root.lyricWindow
                    delegate: Text {
                        required property var modelData
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: modelData.text
                        color: modelData.current ? root.theme.accentBright : root.theme.inkDim
                        opacity: modelData.current ? 1.0 : (modelData.dist === 1 ? 0.56 : 0.28)
                        font.family: Size.fontSans
                        font.pixelSize: modelData.current ? Size.fontSize.titleMedium : Size.fontSize.bodySmall
                        font.weight: modelData.current ? Font.DemiBold : Font.Normal
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        Behavior on opacity { Anim { type: Anim.Effects } }
                        Behavior on color { CAnim {} }
                    }
                }
            }
        }
    }
}
