// LockBackdrop — 智能混合动态背景舞台（视频原片硬解 + 静态图博客同款交叉轮播）
//
// 两种模式按每块屏幕在 lianwall 中的当前模式自动切换：
//   1. 视频壁纸屏（仅当前交互屏）：
//      · 0ms 高清单帧垫底（零黑屏闪烁）
//      · 按需 Loader 挂载 QtMultimedia MediaPlayer + VideoOutput（静音、无限循环、KeepLastFrame）
//      · 首帧解码后柔和淡入；无操作 60 秒自动定格省电，动鼠/敲键即刻续播；解码异常静默回落静帧
//   2. 静态壁纸屏（仅当前交互屏）：
//      · 双缓冲 Image 实现 YukiLog 首屏同款 1400ms 电影级交叉淡入淡出（每 12 秒切下一张同方向高清壁纸）
//      · 切图完成立即清空隐藏槽 source，静息态始终只驻留 1 张解码纹理
//      · 叠加 28 秒无缝往复 Ken Burns 慢呼吸放大微移 + 远景光标视差
//   3. 其余 N-1 块副屏：
//      · 零视频解码器、零轮播、零 Ken Burns，仅展示本屏高清原图/单帧 + 同源夜航电影暗角

import QtQuick
import QtMultimedia
import qs.data.state

Item {
    id: root

    required property var theme
    property string screenWallpaperUrl: ""
    property string videoUrl: ""
    property var slideUrls: []
    property bool isInteractive: true
    property bool exiting: false
    property bool idlePaused: false
    property bool videoEnabled: true
    property real wpOpacity: 1.0
    property real parallaxX: 0
    property real parallaxY: 0

    // 首张高清底图已异步解码完成（或兜底耗尽），通知 LockPrelude 揭幕
    readonly property bool primaryReady: slotA.status === Image.Ready
        || slotB.status === Image.Ready
        || _fallbackStage >= 3

    // 视频解码失败标记（更换 videoUrl 时自动重置）
    property bool _videoFailed: false
    property bool _videoReady: false

    readonly property bool wantVideo: root.isInteractive && root.videoEnabled && !root.exiting
        && root.videoUrl.length > 0 && !root._videoFailed && Size.anim.durNormal > 0

    readonly property bool wantSlideshow: root.isInteractive && !root.exiting
        && root.videoUrl.length === 0
        && Array.isArray(root.slideUrls) && root.slideUrls.length > 1
        && Size.anim.durNormal > 0

    // ---- 双缓冲静态 / 轮播状态 ----
    property int activeSlot: 0       // 0 = slotA，1 = slotB
    property int slideIndex: 0
    property int _pendingSlot: -1    // 正在后台解码准备切入的槽位（-1 表示无）
    property int _pendingIdx: -1
    property int _fallbackStage: 0

    readonly property string primaryStaticUrl: {
        if (_fallbackStage <= 0 && root.screenWallpaperUrl.length > 0)
            return root.screenWallpaperUrl
        if (_fallbackStage <= 1)
            return Wallpaper.current
        if (_fallbackStage === 2)
            return Wallpaper.preview
        return ""
    }

    function _resetToPrimary() {
        slideTimer.stop()
        clearHiddenTimer.stop()
        _pendingSlot = -1
        _pendingIdx = -1
        slideIndex = 0
        if (activeSlot === 0) {
            slotA.source = root.primaryStaticUrl
            slotB.source = ""
        } else {
            slotB.source = root.primaryStaticUrl
            slotA.source = ""
        }
    }

    function _requestNextSlide() {
        if (!root.wantSlideshow || root.idlePaused || root._pendingSlot >= 0)
            return
        const list = root.slideUrls
        if (!Array.isArray(list) || list.length <= 1)
            return
        const nextIdx = (root.slideIndex + 1) % list.length
        const targetUrl = String(list[nextIdx] || "")
        if (!targetUrl.length)
            return
        clearHiddenTimer.stop()
        const targetSlot = root.activeSlot === 0 ? 1 : 0
        root._pendingSlot = targetSlot
        root._pendingIdx = nextIdx
        if (targetSlot === 0)
            slotA.source = targetUrl
        else
            slotB.source = targetUrl
    }

    function _commitSlot(slotId) {
        if (root._pendingSlot !== slotId)
            return
        root._pendingSlot = -1
        if (root._pendingIdx >= 0)
            root.slideIndex = root._pendingIdx
        root._pendingIdx = -1
        root.activeSlot = slotId
        clearHiddenTimer.restart()
    }

    function _abortSlot(slotId) {
        if (root._pendingSlot !== slotId)
            return
        root._pendingSlot = -1
        // 跳过坏图，下个周期继续下一张
        if (root._pendingIdx >= 0)
            root.slideIndex = root._pendingIdx
        root._pendingIdx = -1
        if (slotId === 0)
            slotA.source = ""
        else
            slotB.source = ""
    }

    onScreenWallpaperUrlChanged: {
        if (screenWallpaperUrl.length > 0)
            _fallbackStage = 0
        if (_pendingSlot < 0 && slideIndex === 0) {
            if (activeSlot === 0)
                slotA.source = primaryStaticUrl
            else
                slotB.source = primaryStaticUrl
        }
    }

    onPrimaryStaticUrlChanged: {
        if (_pendingSlot < 0 && slideIndex === 0) {
            if (activeSlot === 0)
                slotA.source = primaryStaticUrl
            else
                slotB.source = primaryStaticUrl
        }
    }

    onVideoUrlChanged: {
        _videoFailed = false
        _videoReady = false
    }

    onIsInteractiveChanged: {
        if (!isInteractive) {
            _videoReady = false
            _resetToPrimary()
        }
    }

    onExitingChanged: {
        if (exiting) {
            slideTimer.stop()
            clearHiddenTimer.stop()
        }
    }

    Component.onCompleted: {
        slotA.source = primaryStaticUrl
    }

    Component.onDestruction: {
        slideTimer.stop()
        clearHiddenTimer.stop()
        slotA.source = ""
        slotB.source = ""
    }

    // 静态图每 12 秒轮播下一张（仅交互屏、未空闲、非视频模式运行）
    Timer {
        id: slideTimer
        interval: 12000
        repeat: true
        running: root.wantSlideshow && !root.idlePaused
        onTriggered: root._requestNextSlide()
    }

    // 1400ms 交叉渐变结束后释放旧槽纹理，静息只留 1 张大图在显存
    Timer {
        id: clearHiddenTimer
        interval: 1520
        repeat: false
        onTriggered: {
            if (root._pendingSlot >= 0)
                return
            if (root.activeSlot === 0)
                slotB.source = ""
            else
                slotA.source = ""
        }
    }

    // 兜底深夜底色，确保冷启首帧零闪白
    Rectangle {
        anchors.fill: parent
        color: root.theme.scrimEdge
    }

    // ---- 1. 静态 / 轮播双缓冲高清壁纸层 + Ken Burns 往复呼吸 ----
    Item {
        id: staticStage
        anchors.fill: parent
        opacity: root.wpOpacity

        property real kenScale: 1.06
        property real kenShiftX: 0
        property real kenShiftY: 0

        readonly property bool currentReady: root.activeSlot === 0
            ? (slotA.status === Image.Ready)
            : (slotB.status === Image.Ready)

        // 实时视频淡入后自动停掉底图 Ken Burns，避免被盖住的静态图空转变换
        readonly property bool kenRunning: root.isInteractive && !root.exiting
            && !root.idlePaused && !root._videoReady
            && Size.anim.durNormal > 0 && currentReady

        SequentialAnimation {
            running: staticStage.kenRunning
            loops: Animation.Infinite
            ParallelAnimation {
                NumberAnimation {
                    target: staticStage; property: "kenScale"
                    from: 1.06; to: 1.115
                    duration: 14000; easing.type: Easing.InOutSine
                }
                NumberAnimation {
                    target: staticStage; property: "kenShiftX"
                    from: -0.008; to: 0.008
                    duration: 14000; easing.type: Easing.InOutSine
                }
                NumberAnimation {
                    target: staticStage; property: "kenShiftY"
                    from: -0.006; to: 0.006
                    duration: 14000; easing.type: Easing.InOutSine
                }
            }
            ParallelAnimation {
                NumberAnimation {
                    target: staticStage; property: "kenScale"
                    from: 1.115; to: 1.06
                    duration: 14000; easing.type: Easing.InOutSine
                }
                NumberAnimation {
                    target: staticStage; property: "kenShiftX"
                    from: 0.008; to: -0.008
                    duration: 14000; easing.type: Easing.InOutSine
                }
                NumberAnimation {
                    target: staticStage; property: "kenShiftY"
                    from: 0.006; to: -0.006
                    duration: 14000; easing.type: Easing.InOutSine
                }
            }
        }

        transform: [
            Scale {
                origin.x: staticStage.width * 0.5
                origin.y: staticStage.height * 0.5
                xScale: root.isInteractive ? staticStage.kenScale : 1.0
                yScale: root.isInteractive ? staticStage.kenScale : 1.0
            },
            Translate {
                x: root.isInteractive
                    ? (staticStage.kenShiftX * staticStage.width + root.parallaxX)
                    : 0
                y: root.isInteractive
                    ? (staticStage.kenShiftY * staticStage.height + root.parallaxY)
                    : 0
            }
        ]

        Image {
            id: slotA
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            smooth: true
            mipmap: true
            z: root.activeSlot === 0 ? 1 : 0
            opacity: root.activeSlot === 0 ? 1.0 : 0.0
            Behavior on opacity {
                NumberAnimation {
                    duration: Size.anim.durNormal > 0 ? 1400 : 1
                    easing.type: Easing.InOutQuad
                }
            }
            onStatusChanged: {
                if (status === Image.Ready) {
                    root._commitSlot(0)
                } else if (status === Image.Error) {
                    if (root._pendingSlot === 0)
                        root._abortSlot(0)
                    else if (root.activeSlot === 0 && root._fallbackStage < 3)
                        root._fallbackStage += 1
                }
            }
        }

        Image {
            id: slotB
            anchors.fill: parent
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            cache: false
            smooth: true
            mipmap: true
            z: root.activeSlot === 1 ? 1 : 0
            opacity: root.activeSlot === 1 ? 1.0 : 0.0
            Behavior on opacity {
                NumberAnimation {
                    duration: Size.anim.durNormal > 0 ? 1400 : 1
                    easing.type: Easing.InOutQuad
                }
            }
            onStatusChanged: {
                if (status === Image.Ready) {
                    root._commitSlot(1)
                } else if (status === Image.Error) {
                    if (root._pendingSlot === 1)
                        root._abortSlot(1)
                    else if (root.activeSlot === 1 && root._fallbackStage < 3)
                        root._fallbackStage += 1
                }
            }
        }
    }

    // ---- 2. 视频壁纸原生动态层（仅交互屏 + 视频模式按需挂载） ----
    Loader {
        id: videoLoader
        anchors.fill: parent
        active: root.wantVideo
        sourceComponent: Component {
            Item {
                id: videoItem
                anchors.fill: parent
                opacity: root._videoReady ? root.wpOpacity : 0.0
                Behavior on opacity {
                    NumberAnimation {
                        duration: Size.anim.durNormal > 0 ? 600 : 1
                        easing.type: Easing.OutCubic
                    }
                }

                // 1.05 外扩配合远景光标视差，保证视差平移不露黑边
                transform: [
                    Scale {
                        origin.x: videoItem.width * 0.5
                        origin.y: videoItem.height * 0.5
                        xScale: 1.05
                        yScale: 1.05
                    },
                    Translate {
                        x: root.parallaxX
                        y: root.parallaxY
                    }
                ]

                function _syncPlayState() {
                    if (root.exiting) {
                        player.stop()
                        return
                    }
                    if (root.idlePaused)
                        player.pause()
                    else
                        player.play()
                }

                function _checkFrameReady() {
                    if (root._videoReady)
                        return
                    if (player.hasVideo
                            && (player.playbackState === MediaPlayer.PlayingState
                                || player.mediaStatus === MediaPlayer.BufferedMedia
                                || player.mediaStatus === MediaPlayer.LoadedMedia)) {
                        firstFrameSettle.restart()
                    }
                }

                Timer {
                    id: firstFrameSettle
                    interval: 120
                    repeat: false
                    onTriggered: {
                        if (!root._videoFailed && !root.exiting)
                            root._videoReady = true
                    }
                }

                Connections {
                    target: root
                    function onIdlePausedChanged() { videoItem._syncPlayState() }
                    function onExitingChanged() { videoItem._syncPlayState() }
                }

                MediaPlayer {
                    id: player
                    source: root.videoUrl
                    loops: MediaPlayer.Infinite
                    videoOutput: videoOut
                    onHasVideoChanged: videoItem._checkFrameReady()
                    onMediaStatusChanged: videoItem._checkFrameReady()
                    onPlaybackStateChanged: videoItem._checkFrameReady()
                    onErrorOccurred: (error, errorString) => {
                        console.warn("[lock] video backdrop error, fallback to still:", errorString)
                        root._videoReady = false
                        root._videoFailed = true
                    }
                }

                VideoOutput {
                    id: videoOut
                    anchors.fill: parent
                    fillMode: VideoOutput.PreserveAspectCrop
                    endOfStreamPolicy: VideoOutput.KeepLastFrame
                }

                Component.onCompleted: _syncPlayState()

                Component.onDestruction: {
                    firstFrameSettle.stop()
                    root._videoReady = false
                    player.stop()
                    player.source = ""
                }
            }
        }
    }

    // ---- 3. YukiLog 同款电影暗角柔光遮罩（中心通透，顶底与侧边轻压保可读） ----
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop { position: 0.0;  color: ThemeColors.withAlpha(root.theme.scrimEdge, 0.36) }
            GradientStop { position: 0.24; color: ThemeColors.withAlpha(root.theme.scrimEdge, 0.08) }
            GradientStop { position: 0.50; color: ThemeColors.withAlpha(root.theme.scrimEdge, 0.04) }
            GradientStop { position: 0.78; color: ThemeColors.withAlpha(root.theme.scrimEdge, 0.16) }
            GradientStop { position: 1.0;  color: ThemeColors.withAlpha(root.theme.scrimEdge, 0.46) }
        }
    }
    Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: parent.width * 0.22
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: ThemeColors.withAlpha(root.theme.scrimEdge, 0.24) }
            GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0) }
        }
    }
    Rectangle {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: parent.width * 0.22
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0) }
            GradientStop { position: 1.0; color: ThemeColors.withAlpha(root.theme.scrimEdge, 0.24) }
        }
    }
}
