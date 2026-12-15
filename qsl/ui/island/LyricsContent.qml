// LyricsContent — 一级岛歌词胶囊（封面 + 滚动歌词 + 6 柱 cava）
// 数据：Lyrics / Cava / Media；悬停还原时钟由 IslandShell 处理
// 性能：Cava 只在真正可见时占用（隐藏 500ms 后释放）；6 柱纯 GPU Rectangle 批处理
//       （零 Canvas 软件光栅与纹理上传），静音自动休眠；封面圆裁走 layer 缓存；无 FastBlur

import QtQuick
import Qt5Compat.GraphicalEffects
import qs.data.state
import qs.data.service

Item {
    id: lyricsRoot

    readonly property string artUrl: Media.trackArtUrl

    readonly property int pad: 12
    readonly property int coverSize: 26
    readonly property int spectrumW: 22
    readonly property int gap: 10
    readonly property int rowH: Math.max(28, height - 4)

    // 动态宽度：chrome 固定 + 歌词区随当前行变（对齐旧 qs）
    readonly property int chromeW: pad * 2 + coverSize + spectrumW + gap * 2
    readonly property int defaultTextW: 170
    readonly property int maxTextW: 560
    property int textW: defaultTextW

    implicitWidth: chromeW + textW
    implicitHeight: Size.island.lyricsH

    property var smoothValues: [0, 0, 0, 0, 0, 0]
    property bool _spectrumTickActive: false
    // toast/悬停切回时 bump，强制当前行重算跑马灯（避免卡在半动画）
    property int marqueeEpoch: 0

    function updateTextWidth(implicitTextW) {
        const raw = Number(implicitTextW) || 0
        // 排版未就绪时别把已算好的岛宽压回去
        if (raw <= 0)
            return
        const w = Math.max(
            lyricsRoot.defaultTextW,
            Math.min(Math.ceil(raw) + 16, lyricsRoot.maxTextW)
        )
        if (w !== lyricsRoot.textW)
            lyricsRoot.textW = w
    }

    function kickVisible() {
        Lyrics.syncPosition(Media.position())
        const i = Lyrics.currentIndex
        if (i >= 0)
            lyricsView.positionViewAtIndex(i, ListView.Beginning)
        // 等岛宽 morph（350ms）后再重算居中/跑马灯
        remountTimer.restart()
    }

    Timer {
        id: remountTimer
        interval: 380
        repeat: false
        onTriggered: {
            if (lyricsRoot.visible)
                marqueeEpoch++
        }
    }

    onVisibleChanged: {
        if (visible) {
            cavaReleaseTimer.stop()
            _holdCava(true)
            // Hub→歌词：从默认宽起步，避免隐藏态测到 maxTextW 后突然拉长
            textW = defaultTextW
            Qt.callLater(kickVisible)
        } else {
            remountTimer.stop()
            // 悬停看时钟 / 通知 toast 抢占期间不烧 cava；去抖避免快速来回时反复启停
            cavaReleaseTimer.restart()
        }
    }

    // Loader 在 toast/悬停时保持 active（拆了会让跑马灯与 Timer 状态丢失），
    // 所以 Cava 的占用跟「可见」走而不是跟组件生命周期走。
    property bool _cavaHeld: false

    function _holdCava(want) {
        if (want === _cavaHeld)
            return
        if (want)
            Cava.acquire()
        else
            Cava.release()
        _cavaHeld = want
    }

    Timer {
        id: cavaReleaseTimer
        interval: 500
        repeat: false
        onTriggered: {
            if (!lyricsRoot.visible)
                lyricsRoot._holdCava(false)
        }
    }

    Component.onCompleted: {
        if (visible)
            _holdCava(true)
        Lyrics.acquire()
        refresh()
    }
    Component.onDestruction: {
        _holdCava(false)
        Lyrics.release()
    }

    function refresh() {
        // 不 clear 全局缓存：Hub Media 可能仍在用
        Media.syncLyrics()
        if (!Media.hasActive)
            lyricsRoot.textW = lyricsRoot.defaultTextW
    }

    Connections {
        target: Media
        function onTrackChanged() { lyricsRoot.refresh() }
        function onSeeked() { Lyrics.syncPosition(Media.position()) }
    }

    Timer {
        // 歌词同步自带 0.5s 提前量，拖动进度另有 Media.onSeeked 瞬时响应；250ms 省 60% MPRIS 轮询
        interval: 250
        running: lyricsRoot.visible && Media.hasActive && Lyrics.lines.length > 1
        repeat: true
        onTriggered: Lyrics.syncPosition(Media.position())
    }

    // ---- 封面（正圆：clip+radius 裁不住 Image，用 layer.effect 缓存每首歌只渲一次 FBO）----
    Item {
        id: coverBox
        anchors.left: parent.left
        anchors.leftMargin: lyricsRoot.pad
        anchors.verticalCenter: parent.verticalCenter
        width: lyricsRoot.coverSize
        height: lyricsRoot.coverSize

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: ThemeColors.surfaceContainerHighest
            visible: !lyricsRoot.artUrl.length || coverImg.status !== Image.Ready

            Text {
                anchors.centerIn: parent
                visible: !lyricsRoot.artUrl.length
                text: "\uf001"
                color: ThemeColors.textMuted
                font.family: Size.fontMono
                font.pixelSize: Size.iconSize.sm
            }
        }

        Image {
            id: coverImg
            anchors.fill: parent
            source: lyricsRoot.artUrl
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize: Qt.size(64, 64)
            cache: false
            visible: status === Image.Ready
            layer.enabled: status === Image.Ready
            layer.smooth: true
            layer.effect: OpacityMask {
                maskSource: Item {
                    width: coverBox.width
                    height: coverBox.height
                    Rectangle {
                        anchors.fill: parent
                        radius: width / 2
                        color: "#000000"
                    }
                }
            }
        }
    }

    // ---- 频谱（6 柱纯 GPU Rectangle 批处理；Cava 来帧唤醒，静音收敛后自动停 Timer）----
    Item {
        id: spectrumBox
        anchors.right: parent.right
        anchors.rightMargin: lyricsRoot.pad
        anchors.verticalCenter: parent.verticalCenter
        width: lyricsRoot.spectrumW
        height: 16

        Connections {
            target: Cava
            enabled: lyricsRoot.visible
            function onValuesChanged() {
                lyricsRoot._spectrumTickActive = true
            }
        }

        Timer {
            // 25fps 对 16px 高迷你柱完全顺滑；静音全归零后自动停表、渲染循环彻底休眠
            interval: 40
            running: lyricsRoot.visible && lyricsRoot._spectrumTickActive
            repeat: true
            onTriggered: {
                const r = Cava.values
                if (!r || r.length < 30) {
                    lyricsRoot._spectrumTickActive = false
                    return
                }

                function regionMax(start, end) {
                    let m = 0
                    for (let i = start; i <= end; i++) {
                        if ((r[i] || 0) > m)
                            m = r[i]
                    }
                    return m
                }

                const targets = [0, 0, 0, 0, 0, 0]
                targets[0] = Math.min(1, regionMax(16, 22) * 1.5)
                targets[5] = Math.min(1, regionMax(23, 29) * 1.5)
                targets[1] = Math.min(1, regionMax(6, 10) * 1.2)
                targets[4] = Math.min(1, regionMax(11, 15) * 1.2)
                targets[2] = regionMax(0, 2)
                targets[3] = regionMax(3, 5)
                const beat = Math.max(targets[2], targets[3])

                const s = lyricsRoot.smoothValues.slice()
                let maxActive = 0
                for (let i = 0; i < 6; i++) {
                    const finalTarget = Math.min(1, targets[i] * 0.8 + beat * 0.2)
                    const diff = finalTarget - s[i]
                    s[i] += (diff > 0 ? 0.85 : 0.10) * diff
                    if (finalTarget > maxActive) maxActive = finalTarget
                    if (s[i] > maxActive) maxActive = s[i]
                }
                if (maxActive < 0.005) {
                    lyricsRoot.smoothValues = [0, 0, 0, 0, 0, 0]
                    lyricsRoot._spectrumTickActive = false
                    return
                }
                lyricsRoot.smoothValues = s
            }
        }

        Repeater {
            model: 6

            Rectangle {
                required property int index
                readonly property real val: Math.min(1, lyricsRoot.smoothValues[index] || 0)
                x: Math.round(index * 3.7)
                width: 2.5
                height: Math.max(3, val * spectrumBox.height)
                anchors.verticalCenter: parent.verticalCenter
                radius: 1.25
                color: ThemeColors.primary
            }
        }
    }

    // ---- 歌词（单行 + 过长跑马灯）----
    Item {
        id: lyricsSection
        anchors.left: coverBox.right
        anchors.leftMargin: lyricsRoot.gap
        anchors.right: spectrumBox.left
        anchors.rightMargin: lyricsRoot.gap
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        clip: true

        ListView {
            id: lyricsView
            anchors.fill: parent
            interactive: false
            model: Lyrics.lines
            currentIndex: Lyrics.currentIndex
            highlightRangeMode: ListView.StrictlyEnforceRange
            preferredHighlightBegin: 0
            preferredHighlightEnd: 0
            highlightMoveDuration: 360

            Connections {
                target: Lyrics
                function onCurrentIndexChanged() {
                    if (Lyrics.currentIndex >= 0)
                        lyricsView.positionViewAtIndex(Lyrics.currentIndex, ListView.Beginning)
                }
            }

            delegate: Item {
                id: row
                required property var modelData
                required property int index
                width: ListView.view.width
                height: lyricsRoot.rowH
                clip: true

                readonly property bool isCurrent: index === Lyrics.currentIndex
                readonly property real scrollDistance: Math.max(0, lyricText.implicitWidth - width)

                // 用 Timer 代替 callLater，避免销毁后回调打到空对象
                Timer {
                    id: marqueeKick
                    interval: 1
                    repeat: false
                    onTriggered: {
                        if (!row.isCurrent)
                            return
                        lyricsRoot.updateTextWidth(lyricText.implicitWidth)
                        if (row.scrollDistance > 0) {
                            lyricText.x = 0
                            marqueeDelay.restart()
                        } else {
                            lyricText.x = Math.max(0, (row.width - lyricText.implicitWidth) / 2)
                        }
                    }
                }

                onIsCurrentChanged: {
                    scrollAnim.stop()
                    marqueeDelay.stop()
                    if (isCurrent)
                        marqueeKick.restart()
                }

                Connections {
                    target: lyricsRoot
                    enabled: row.isCurrent
                    function onMarqueeEpochChanged() {
                        scrollAnim.stop()
                        marqueeDelay.stop()
                        marqueeKick.restart()
                    }
                    function onVisibleChanged() {
                        if (!lyricsRoot.visible) {
                            scrollAnim.stop()
                            marqueeDelay.stop()
                            marqueeKick.stop()
                        }
                    }
                }

                // 文本异步排版后补测一次
                Connections {
                    target: lyricText
                    enabled: row.isCurrent
                    function onImplicitWidthChanged() {
                        lyricsRoot.updateTextWidth(lyricText.implicitWidth)
                        if (row.isCurrent && row.scrollDistance <= 0)
                            lyricText.x = Math.max(0, (row.width - lyricText.implicitWidth) / 2)
                    }
                }
                Timer {
                    id: marqueeDelay
                    interval: 800
                    repeat: false
                    onTriggered: {
                        if (row.isCurrent && row.scrollDistance > 0)
                            scrollAnim.restart()
                    }
                }

                // 装饰性/刷新动画，不走令牌（plan.md 白名单）
                SequentialAnimation {
                    id: scrollAnim
                    loops: Animation.Infinite
                    NumberAnimation {
                        target: lyricText
                        property: "x"
                        to: -row.scrollDistance
                        duration: Math.max(800, row.scrollDistance * 22)
                        easing.type: Easing.Linear
                    }
                    PauseAnimation { duration: 800 }
                    NumberAnimation {
                        target: lyricText
                        property: "x"
                        to: 0
                        duration: 350
                        easing.type: Easing.OutCubic
                    }
                    PauseAnimation { duration: 600 }
                    ScriptAction {
                        script: {
                            if (row.scrollDistance <= 0)
                                lyricText.x = Math.max(0, (row.width - lyricText.implicitWidth) / 2)
                        }
                    }
                }

                Text {
                    id: lyricText
                    anchors.verticalCenter: parent.verticalCenter
                    // 短句居中；过长时从左侧起跑马灯
                    x: row.scrollDistance > 0 ? 0 : Math.max(0, (row.width - implicitWidth) / 2)
                    text: modelData.text || ""
                    textFormat: Text.PlainText
                    color: row.isCurrent ? ThemeColors.primary : ThemeColors.textMuted
                    font.family: Size.fontDisplay
                    font.pixelSize: Size.fontSize.titleSmall
                    font.weight: Font.Bold
                }
            }
        }
    }
}
