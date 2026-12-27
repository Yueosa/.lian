// LockAtmosphere — 樱雪流萤氛围层（纯 GPU 场景图 + C++ 动画驱动，零每帧 JS）
//
// 复刻 YukiLog <yukilog-atmosphere> 的视觉基因：
//   · 透光花瓣轻旋慢落（带 3D 翻面 scaleY 与横向柔摆）
//   · 柔光流萤缓缓微升（双层微光核 + 呼吸明暗脉冲）
//   · 色板动态取自壁纸主题主/副色与雪白的 5 阶混色
//
// 性能：针对 QSG_RENDER_LOOP=basic，严禁使用全屏 60fps Canvas 软件重绘。
// 全部粒子位移/旋转/摇摆/脉冲均由 QtQuick C++ 动画驱动，主线程每帧 0 JS；
// 仅在交互屏挂载，退出或动画关闭时即刻停帧。

import QtQuick
import qs.data.state

Item {
    id: root

    required property var theme
    property bool active: true
    property real parallaxX: 0
    property real parallaxY: 0

    readonly property bool motionEnabled: root.active && root.visible && Size.anim.durNormal > 0
        && root.width > 0 && root.height > 0

    // 按屏幕面积自适应粒子密度（1080p≈18，1440p≈24，竖屏/小屏≈14~18）
    readonly property int particleCount: {
        if (!root.active || Size.anim.durNormal <= 0 || root.width <= 0 || root.height <= 0)
            return 0
        return Math.max(14, Math.min(24, Math.round((root.width * root.height) / 100000)))
    }

    function hash(i, salt) {
        const x = Math.sin((i + 1) * 127.1 + salt * 311.7) * 43758.5453123
        return x - Math.floor(x)
    }

    function colorFor(slot) {
        if (!root.theme)
            return "#ffffff"
        const a = root.theme.accent
        const b = root.theme.accentSecondary
        const w = Qt.rgba(1, 1, 1, 1)
        switch (slot % 5) {
        case 0: return b
        case 1: return root.theme.mixColor(b, w, 0.34, 1)
        case 2: return root.theme.mixColor(b, w, 0.68, 1)
        case 3: return root.theme.mixColor(a, w, 0.24, 1)
        default: return root.theme.mixColor(a, w, 0.60, 1)
        }
    }

    clip: true

    // 整体轻度视差层，零逐粒子 JS 计算
    Item {
        id: field
        anchors.fill: parent
        transform: Translate {
            x: root.parallaxX * -7
            y: root.parallaxY * -5
        }

        Repeater {
            model: root.particleCount

            delegate: Item {
                id: pt
                required property int index

                readonly property bool isFirefly: root.hash(index, 1) < 0.44
                readonly property real depth: 0.42 + root.hash(index, 2) * 0.58
                readonly property color tint: root.colorFor(index)
                readonly property real baseAlpha: isFirefly
                    ? (0.38 + root.hash(index, 3) * 0.42)
                    : (0.34 + root.hash(index, 3) * 0.36)

                readonly property real startFrac: root.hash(index, 4)
                readonly property real baseX: root.hash(index, 5) * Math.max(1, root.width)
                readonly property real swayAmp: (isFirefly ? 12 : 26) * depth
                readonly property int swayDur: Math.round((3200 + root.hash(index, 6) * 2800) / depth)
                readonly property int fullTravelDur: isFirefly
                    ? Math.round((13000 + root.hash(index, 7) * 9000) / depth)
                    : Math.round((11500 + root.hash(index, 7) * 8500) / depth)
                readonly property real driftSpan: isFirefly
                    ? ((root.hash(index, 8) - 0.5) * 90)
                    : (-60 - root.hash(index, 8) * 140) * depth

                readonly property real topEdge: -32
                readonly property real bottomEdge: root.height + 32
                readonly property real spanY: Math.max(120, bottomEdge - topEdge)

                readonly property real initY: isFirefly
                    ? (bottomEdge - startFrac * spanY)
                    : (topEdge + startFrac * spanY)
                readonly property int firstLegDur: Math.max(400, Math.round(fullTravelDur * (1.0 - startFrac)))

                width: isFirefly ? Math.round(14 * depth + 6) : Math.round(13 * depth + 7)
                height: width
                x: baseX
                y: initY
                opacity: baseAlpha

                // ---- 垂直循环：首段从随机分布位置自然走完，随后无缝全屏循环 ----
                SequentialAnimation {
                    running: root.motionEnabled
                    NumberAnimation {
                        target: pt
                        property: "y"
                        from: pt.initY
                        to: pt.isFirefly ? pt.topEdge : pt.bottomEdge
                        duration: pt.firstLegDur
                    }
                    NumberAnimation {
                        target: pt
                        property: "y"
                        from: pt.isFirefly ? pt.bottomEdge : pt.topEdge
                        to: pt.isFirefly ? pt.topEdge : pt.bottomEdge
                        duration: pt.fullTravelDur
                        loops: Animation.Infinite
                    }
                }

                // ---- 斜向缓慢飘移（与垂直周期匹配，循环归位） ----
                SequentialAnimation {
                    running: root.motionEnabled
                    NumberAnimation {
                        target: pt
                        property: "x"
                        from: pt.baseX
                        to: pt.baseX + pt.driftSpan * (1.0 - pt.startFrac)
                        duration: pt.firstLegDur
                    }
                    NumberAnimation {
                        target: pt
                        property: "x"
                        from: pt.baseX + (pt.isFirefly ? 0 : Math.abs(pt.driftSpan) * 0.45)
                        to: pt.baseX + pt.driftSpan
                        duration: pt.fullTravelDur
                        loops: Animation.Infinite
                    }
                }

                // ---- 柔和左右摇摆 ----
                property real swayOffset: 0
                SequentialAnimation {
                    running: root.motionEnabled
                    loops: Animation.Infinite
                    NumberAnimation {
                        target: pt
                        property: "swayOffset"
                        from: -pt.swayAmp
                        to: pt.swayAmp
                        duration: pt.swayDur
                        easing.type: Easing.InOutSine
                    }
                    NumberAnimation {
                        target: pt
                        property: "swayOffset"
                        from: pt.swayAmp
                        to: -pt.swayAmp
                        duration: pt.swayDur
                        easing.type: Easing.InOutSine
                    }
                }

                // ---- 呼吸明暗 ----
                SequentialAnimation {
                    running: root.motionEnabled
                    loops: Animation.Infinite
                    NumberAnimation {
                        target: pt
                        property: "opacity"
                        from: pt.baseAlpha * 0.52
                        to: pt.baseAlpha
                        duration: Math.round(2000 + root.hash(pt.index, 9) * 1800)
                        easing.type: Easing.InOutSine
                    }
                    NumberAnimation {
                        target: pt
                        property: "opacity"
                        from: pt.baseAlpha
                        to: pt.baseAlpha * 0.52
                        duration: Math.round(2000 + root.hash(pt.index, 9) * 1800)
                        easing.type: Easing.InOutSine
                    }
                }

                transform: Translate { x: pt.swayOffset }

                // ---- 流萤：三层柔和发光圆点，纯 GPU 合批 ----
                Item {
                    anchors.fill: parent
                    visible: pt.isFirefly

                    Rectangle {
                        anchors.fill: parent
                        radius: width / 2
                        color: pt.tint
                        opacity: 0.22
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width * 0.56
                        height: width
                        radius: width / 2
                        color: pt.tint
                        opacity: 0.58
                    }
                    Rectangle {
                        anchors.centerIn: parent
                        width: Math.max(2.5, parent.width * 0.28)
                        height: width
                        radius: width / 2
                        color: "#ffffff"
                        opacity: 0.94
                    }
                }

                // ---- 樱瓣：纯 GPU 合批双层透光花瓣（零 Shape/CurveRenderer 首帧编译开销） ----
                Item {
                    id: petalWrap
                    anchors.fill: parent
                    visible: !pt.isFirefly

                    property real flipScaleY: 1.0

                    transform: [
                        Scale {
                            origin.x: petalWrap.width / 2
                            origin.y: petalWrap.height / 2
                            xScale: 1.0
                            yScale: petalWrap.flipScaleY
                        }
                    ]

                    NumberAnimation on rotation {
                        running: root.motionEnabled && !pt.isFirefly
                        from: root.hash(pt.index, 10) * 360
                        to: root.hash(pt.index, 10) * 360 + (pt.index % 2 === 0 ? 360 : -360)
                        duration: Math.round(7500 + root.hash(pt.index, 11) * 7000)
                        loops: Animation.Infinite
                    }

                    SequentialAnimation {
                        running: root.motionEnabled && !pt.isFirefly
                        loops: Animation.Infinite
                        NumberAnimation {
                            target: petalWrap
                            property: "flipScaleY"
                            from: 1.0
                            to: 0.36
                            duration: Math.round(1800 + root.hash(pt.index, 12) * 1400)
                            easing.type: Easing.InOutSine
                        }
                        NumberAnimation {
                            target: petalWrap
                            property: "flipScaleY"
                            from: 0.36
                            to: 1.0
                            duration: Math.round(1800 + root.hash(pt.index, 12) * 1400)
                            easing.type: Easing.InOutSine
                        }
                    }

                    // 柔和椭圆樱瓣主体 + 顶部微光高光，100% 原生合批绘制
                    Rectangle {
                        anchors.centerIn: parent
                        width: Math.max(5, Math.round(parent.width * 0.62))
                        height: Math.max(8, Math.round(parent.height * 0.94))
                        radius: width * 0.5
                        rotation: 18
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.90) }
                            GradientStop { position: 0.52; color: Qt.rgba(pt.tint.r, pt.tint.g, pt.tint.b, 0.84) }
                            GradientStop { position: 1.0; color: Qt.rgba(pt.tint.r, pt.tint.g, pt.tint.b, 0.24) }
                        }

                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            anchors.topMargin: 2
                            width: Math.max(2, parent.width * 0.44)
                            height: Math.max(3, parent.height * 0.38)
                            radius: width * 0.5
                            color: Qt.rgba(1, 1, 1, 0.48)
                        }
                    }
                }
            }
        }
    }
}
