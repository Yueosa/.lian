// Rails — 左/右/底三边 8px 装饰 rail + 四颗框角凹角耳（窗内 item）
//
// 独占区由 Hyprland 原生 hl.monitor({ reserved = { top=44, right=8, bottom=8, left=8 } })
// 申报，不再创建 4 个 1×1 隐形 PanelWindow；四颗 14×14 凹角耳也并入本窗
// （纯 GPU Shape，gaps_out=8 + rounding=12 下平铺窗口边框距内角 13.3px，
// 14px 月牙最远仅伸出 5.8px，互不遮挡），双屏共省下 16 个常驻 EGL 表面。

import QtQuick
import qs.Components
import qs.data.state

Item {
    id: root

    // 顶栏高度：竖 rail 与上两颗角耳从这里起
    required property int topOffset
    // 恒定 8px（与 Hyprland reserved 左/右/底一致）
    required property int thickness

    readonly property int earSize: 14

    // 给 FrameWindow 算 mask 用（四颗月牙不进 mask，保持点击穿透）
    readonly property Item leftRail: left
    readonly property Item rightRail: right
    readonly property Item bottomRail: bottom

    Rectangle {
        id: left
        x: 0
        y: root.topOffset
        width: root.thickness
        height: root.height - root.topOffset
        color: ThemeColors.background
    }

    Rectangle {
        id: right
        x: root.width - root.thickness
        y: root.topOffset
        width: root.thickness
        height: root.height - root.topOffset
        color: ThemeColors.background
    }

    Rectangle {
        id: bottom
        x: root.thickness
        y: root.height - root.thickness
        width: root.width - root.thickness * 2
        height: root.thickness
        color: ThemeColors.background
    }

    // 四颗框角凹角耳（纯 GPU Shape，与顶栏/三边同窗同帧换色）
    EarCanvas {
        x: root.thickness
        y: root.topOffset
        width: root.earSize
        height: root.earSize
        corner: EarCanvas.TopRight
    }

    EarCanvas {
        x: root.width - root.thickness - root.earSize
        y: root.topOffset
        width: root.earSize
        height: root.earSize
        corner: EarCanvas.TopLeft
    }

    EarCanvas {
        x: root.thickness
        y: root.height - root.thickness - root.earSize
        width: root.earSize
        height: root.earSize
        corner: EarCanvas.BottomRight
    }

    EarCanvas {
        x: root.width - root.thickness - root.earSize
        y: root.height - root.thickness - root.earSize
        width: root.earSize
        height: root.earSize
        corner: EarCanvas.BottomLeft
    }
}
