// LockAudioWave — 锁屏底部有机音频波浪
//
// 融合 YukiLog 首屏底部三层海浪与 qsl 实时 Cava 频谱：
//   · 正在播放媒体（wantCava=true）：按需 Cava.acquire()，将 30 段频谱平滑化为
//     三层叠加二次贝塞尔流光波浪 + 细亮波峰描边；仅重绘底边 ~116px 窄带，
//     30fps 节流 + 静音帧自动停绘，彻底告别旧版半屏硬柱子。
//   · 无媒体 / 暂停（wantCava=false）：立刻 Cava.release()（零后台进程、零 Canvas），
//     无缝交叉渐变为三层极简 QtQuick.Shapes (CurveRenderer) 慢速流动夜航波浪，
//     纯 C++ Translate.x 驱动，主线程 0 JS。

import QtQuick
import QtQuick.Shapes
import qs.data.state
import qs.data.service

Item {
    id: root

    required property var theme
    property bool hasMedia: false
    property bool playing: false
    property bool dismissing: false
    property bool cleanMode: false
    property bool compact: false
    property real parallaxX: 0

    height: compact ? 86 : 118
    opacity: cleanMode ? 0 : 1
    Behavior on opacity { Anim { type: Anim.EffectsSlow } }

    readonly property bool wantCava: hasMedia && playing && !dismissing && !cleanMode
    property bool _cavaHeld: false
    property bool _hasLiveEnergy: false
    property var _smooth: []
    property bool _dirty: false

    function _syncCava() {
        const want = root.wantCava
        if (want === root._cavaHeld)
            return
        root._cavaHeld = want
        if (want)
            Cava.acquire()
        else
            Cava.release()
    }

    function _initSmooth() {
        const arr = []
        for (let i = 0; i < 30; i++)
            arr.push(0)
        _smooth = arr
    }

    onWantCavaChanged: {
        _syncCava()
        if (wantCava) {
            _dirty = true
            waveTick.running = true
        }
    }

    Component.onCompleted: {
        _initSmooth()
        _syncCava()
        if (wantCava)
            waveTick.running = true
    }

    Component.onDestruction: {
        waveTick.stop()
        if (_cavaHeld) {
            _cavaHeld = false
            Cava.release()
        }
    }

    Connections {
        target: Cava
        enabled: root._cavaHeld
        function onValuesChanged() {
            root._dirty = true
            if (!waveTick.running)
                waveTick.running = true
        }
    }

    // ~30fps 节流平滑步进；一旦暂停且余波衰减归零，自动停止 Timer 实现 0 CPU
    Timer {
        id: waveTick
        interval: 33
        repeat: true
        running: false
        onTriggered: {
            const src = root._cavaHeld ? (Cava.values || []) : []
            if (root._smooth.length !== 30)
                root._initSmooth()
            let maxE = 0
            let changed = false
            for (let i = 0; i < 30; i++) {
                const target = root._cavaHeld
                    ? Math.max(0, Math.min(1, Number(src[i]) || 0))
                    : 0
                const prev = root._smooth[i]
                // 起势跟手（0.34），回落柔和（0.18）
                const alpha = target > prev ? 0.34 : 0.18
                const next = prev + (target - prev) * alpha
                if (Math.abs(next - prev) > 0.0015)
                    changed = true
                root._smooth[i] = next < 0.002 ? 0 : next
                if (root._smooth[i] > maxE)
                    maxE = root._smooth[i]
            }
            root._hasLiveEnergy = maxE > 0.004
            if (changed || root._dirty || root._hasLiveEnergy) {
                root._dirty = false
                liveWave.requestPaint()
            }
            if (!root._cavaHeld && !root._hasLiveEnergy) {
                waveTick.running = false
            }
        }
    }

    // ---- 形态 A：静息三层夜航柔波（纯 C++ 动画，0 JS） ----
    Item {
        id: idleWaves
        anchors.fill: parent
        anchors.leftMargin: -32
        anchors.rightMargin: -32
        clip: true
        opacity: root.wantCava ? 0.22 : 1.0
        visible: opacity > 0.01
        Behavior on opacity { Anim { type: Anim.EffectsSlow } }

        transform: Translate { x: root.parallaxX * 10 }

        readonly property bool flowRunning: !root.dismissing && !root.cleanMode
            && Size.anim.durNormal > 0 && idleWaves.visible && idleWaves.width > 0

        // 复刻 YukiLog 三层波浪，按比例自适应任意屏幕宽度
        component IdleWaveLayer: Item {
            id: waveLayer
            property color fillColor: Qt.rgba(1, 1, 1, 0.18)
            property int durationMs: 22000
            property bool reverseDir: false
            property real ampScale: 1.0
            property real baseYRatio: 0.62

            anchors.fill: parent
            property real shiftX: 0

            onWidthChanged: {
                if (idleWaves.flowRunning && width > 0)
                    waveFlowAnim.restart()
            }

            NumberAnimation {
                id: waveFlowAnim
                target: waveLayer
                property: "shiftX"
                running: idleWaves.flowRunning
                from: waveLayer.reverseDir ? -waveLayer.width : 0
                to: waveLayer.reverseDir ? 0 : -waveLayer.width
                duration: waveLayer.durationMs
                loops: Animation.Infinite
            }

            Item {
                width: waveLayer.width * 2
                height: waveLayer.height
                x: waveLayer.shiftX

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer

                    ShapePath {
                        strokeWidth: 0
                        fillColor: waveLayer.fillColor

                        readonly property real w: waveLayer.width
                        readonly property real h: waveLayer.height
                        readonly property real y0: h * waveLayer.baseYRatio
                        readonly property real a: h * 0.15 * waveLayer.ampScale

                        startX: 0; startY: y0
                        // 第 1 周期（0 → w）
                        PathCubic {
                            x: w * 0.25; y: y0 - a * 0.35
                            control1X: w * 0.08; control1Y: y0 - a * 1.1
                            control2X: w * 0.17; control2Y: y0 + a * 0.9
                        }
                        PathCubic {
                            x: w * 0.50; y: y0
                            control1X: w * 0.33; control1Y: y0 - a * 1.15
                            control2X: w * 0.42; control2Y: y0 + a * 0.85
                        }
                        PathCubic {
                            x: w * 0.75; y: y0 + a * 0.3
                            control1X: w * 0.58; control1Y: y0 - a * 0.85
                            control2X: w * 0.67; control2Y: y0 + a * 1.05
                        }
                        PathCubic {
                            x: w; y: y0
                            control1X: w * 0.83; control1Y: y0 - a * 0.5
                            control2X: w * 0.92; control2Y: y0 + a * 0.55
                        }
                        // 第 2 周期（w → 2w，完全无缝拼接）
                        PathCubic {
                            x: w * 1.25; y: y0 - a * 0.35
                            control1X: w * 1.08; control1Y: y0 - a * 1.1
                            control2X: w * 1.17; control2Y: y0 + a * 0.9
                        }
                        PathCubic {
                            x: w * 1.50; y: y0
                            control1X: w * 1.33; control1Y: y0 - a * 1.15
                            control2X: w * 1.42; control2Y: y0 + a * 0.85
                        }
                        PathCubic {
                            x: w * 1.75; y: y0 + a * 0.3
                            control1X: w * 1.58; control1Y: y0 - a * 0.85
                            control2X: w * 1.67; control2Y: y0 + a * 1.05
                        }
                        PathCubic {
                            x: w * 2.0; y: y0
                            control1X: w * 1.83; control1Y: y0 - a * 0.5
                            control2X: w * 1.92; control2Y: y0 + a * 0.55
                        }
                        PathLine { x: w * 2.0; y: h }
                        PathLine { x: 0; y: h }
                        PathLine { x: 0; y: y0 }
                    }
                }
            }
        }

        IdleWaveLayer {
            fillColor: root.theme ? ThemeColors.withAlpha(root.theme.accentSecondary, 0.16) : Qt.rgba(1, 1, 1, 0.14)
            durationMs: 26000
            reverseDir: true
            ampScale: 1.05
            baseYRatio: 0.54
        }
        IdleWaveLayer {
            fillColor: root.theme ? ThemeColors.withAlpha(root.theme.accent, 0.20) : Qt.rgba(1, 1, 1, 0.18)
            durationMs: 17500
            reverseDir: false
            ampScale: 0.92
            baseYRatio: 0.65
        }
        IdleWaveLayer {
            fillColor: Qt.rgba(1, 1, 1, 0.16)
            durationMs: 12000
            reverseDir: false
            ampScale: 0.78
            baseYRatio: 0.77
        }
    }

    // ---- 形态 B：Cava 实时流光音频海浪（仅窄底带 Canvas，30fps 节流） ----
    Canvas {
        id: liveWave
        anchors.fill: parent
        anchors.leftMargin: -28
        anchors.rightMargin: -28
        opacity: (root.wantCava || root._hasLiveEnergy) ? 1.0 : 0.0
        visible: opacity > 0.01
        Behavior on opacity { Anim { type: Anim.EffectsSlow } }

        transform: Translate { x: root.parallaxX * 10 }

        function rgbaStr(c, a) {
            return "rgba(" + Math.round(c.r * 255) + ","
                + Math.round(c.g * 255) + ","
                + Math.round(c.b * 255) + "," + a + ")"
        }

        function drawRibbon(ctx, w, h, pts, topColor, bottomColor, strokeColor) {
            if (pts.length < 2)
                return
            ctx.beginPath()
            ctx.moveTo(0, h)
            ctx.lineTo(pts[0].x, pts[0].y)
            for (let i = 0; i < pts.length - 1; i++) {
                const mx = (pts[i].x + pts[i + 1].x) * 0.5
                const my = (pts[i].y + pts[i + 1].y) * 0.5
                ctx.quadraticCurveTo(pts[i].x, pts[i].y, mx, my)
            }
            const last = pts[pts.length - 1]
            ctx.lineTo(last.x, last.y)
            ctx.lineTo(w, h)
            ctx.closePath()

            const grad = ctx.createLinearGradient(0, 0, 0, h)
            grad.addColorStop(0.0, topColor)
            grad.addColorStop(1.0, bottomColor)
            ctx.fillStyle = grad
            ctx.fill()

            if (strokeColor) {
                ctx.beginPath()
                ctx.moveTo(pts[0].x, pts[0].y)
                for (let i = 0; i < pts.length - 1; i++) {
                    const mx = (pts[i].x + pts[i + 1].x) * 0.5
                    const my = (pts[i].y + pts[i + 1].y) * 0.5
                    ctx.quadraticCurveTo(pts[i].x, pts[i].y, mx, my)
                }
                ctx.lineTo(last.x, last.y)
                ctx.strokeStyle = strokeColor
                ctx.lineWidth = 1.6
                ctx.stroke()
            }
        }

        onPaint: {
            const ctx = getContext("2d")
            const w = width
            const h = height
            ctx.clearRect(0, 0, w, h)
            if (!root.theme || w <= 0 || h <= 0)
                return

            const vals = root._smooth
            if (!vals || vals.length < 30)
                return

            // 构造对称柔和的 24 个采样控制点：边缘温柔收拢，中段起伏舒展
            const count = 24
            const backPts = []
            const midPts = []
            const frontPts = []
            const t = Date.now() * 0.0018

            for (let i = 0; i <= count; i++) {
                const u = i / count
                const x = u * w
                // 中间略扬、左右轻收的窗口包络，观感更像海面涌浪
                const env = 0.28 + 0.72 * Math.sin(u * Math.PI)
                // 对称映射频段，低中频自然托起中央
                const mirror = Math.abs(u * 2 - 1)
                const idxA = Math.min(29, Math.floor(mirror * 22))
                const idxB = Math.min(29, Math.floor(u * 29))
                const idxC = Math.min(29, Math.floor((1 - u) * 24))

                const vBack = vals[idxC] * 0.65 + vals[idxA] * 0.35
                const vMid = vals[idxA] * 0.72 + vals[idxB] * 0.28
                const vFront = vals[idxB] * 0.55 + vals[idxA] * 0.45

                const ripple1 = Math.sin(u * 9.0 + t) * 4.5
                const ripple2 = Math.cos(u * 7.0 - t * 1.25) * 3.8
                const ripple3 = Math.sin(u * 11.0 + t * 1.6) * 3.0

                const yBack = h - (18 + env * vBack * (h * 0.78) + ripple1)
                const yMid = h - (13 + env * vMid * (h * 0.68) + ripple2)
                const yFront = h - (8 + env * vFront * (h * 0.52) + ripple3)

                backPts.push({ x: x, y: Math.max(4, Math.min(h - 2, yBack)) })
                midPts.push({ x: x, y: Math.max(8, Math.min(h - 2, yMid)) })
                frontPts.push({ x: x, y: Math.max(12, Math.min(h - 2, yFront)) })
            }

            drawRibbon(
                ctx, w, h, backPts,
                rgbaStr(root.theme.accentSecondary, 0.36),
                rgbaStr(root.theme.accentSecondary, 0.04),
                rgbaStr(root.theme.accentSecondaryBright, 0.28)
            )
            drawRibbon(
                ctx, w, h, midPts,
                rgbaStr(root.theme.accent, 0.42),
                rgbaStr(root.theme.accent, 0.06),
                rgbaStr(root.theme.accentBright, 0.48)
            )
            drawRibbon(
                ctx, w, h, frontPts,
                "rgba(255,255,255,0.28)",
                "rgba(255,255,255,0.03)",
                "rgba(255,255,255,0.58)"
            )
        }
    }
}
