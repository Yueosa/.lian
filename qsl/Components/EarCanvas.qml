// EarCanvas — 凹角耳朵（四分之一圆月牙），岛/栏段与 rail 的衔接件
// corner：弧心所在的内角（决定月牙朝哪边凹）
//
// 性能：纯 GPU Shape（CurveRenderer），零软件 Canvas 离屏 QImage/纹理。
// 双屏常驻 20+ 实例 + 面板展开再加 8/容器，换主题色 600ms 过渡期间走纯 GPU
// uniform 更新，零重绘、零纹理上传。

import QtQuick
import QtQuick.Shapes
import qs.data.state

Shape {
    id: root

    enum Corner { TopLeft, TopRight, BottomLeft, BottomRight }

    // 兼容旧用法：mirror=false→TopLeft（岛左耳），true→TopRight（岛右耳）
    property bool mirror: false
    property int corner: mirror ? EarCanvas.TopRight : EarCanvas.TopLeft
    property color fillColor: ThemeColors.background

    preferredRendererType: Shape.CurveRenderer
    asynchronous: false

    ShapePath {
        strokeWidth: 0
        strokeColor: "transparent"
        fillColor: root.fillColor

        PathSvg {
            path: {
                const w = root.width
                const h = root.height
                if (w <= 0 || h <= 0)
                    return ""
                switch (root.corner) {
                case EarCanvas.TopRight:
                    // 填左上月牙，弧心右下（岛右耳 / 左上框角）
                    return `M ${w} 0 L 0 0 L 0 ${h} A ${w} ${h} 0 0 1 ${w} 0 Z`
                case EarCanvas.BottomLeft:
                    // 填右下月牙，弧心左上（右下框角）
                    return `M 0 ${h} L ${w} ${h} L ${w} 0 A ${w} ${h} 0 0 1 0 ${h} Z`
                case EarCanvas.BottomRight:
                    // 填左下月牙，弧心右上（左下框角）
                    return `M ${w} ${h} L 0 ${h} L 0 0 A ${w} ${h} 0 0 0 ${w} ${h} Z`
                case EarCanvas.TopLeft:
                default:
                    // 填右上月牙，弧心左下（岛左耳 / 右上框角）
                    return `M 0 0 L ${w} 0 L ${w} ${h} A ${w} ${h} 0 0 0 0 0 Z`
                }
            }
        }
    }
}
