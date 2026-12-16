// FrameWindow — 合并框窗（plan 第 6 轮）
//
// 一个全屏透明窗装下整个「框」：顶栏两段 + 三边 rail + 灵动岛（往后还有 C/V/N）。
// 合并前这些是 9 个独立 Wayland surface，跨窗协调天然做不了——rail 水波就死在
// 这上面（面板那个窗没法往 rail 那个窗里画一个像素）。现在它们在同一棵场景图里，
// 共用一个坐标系、一次渲染出。
//
// 三件事现在的分工：
//   画    —— 本窗，exclusionMode: Ignore，含顶栏两段 + 三边 rail + 四颗 GPU 矢量凹角耳 + 灵动岛壳 + 面板
//   撑位  —— Hyprland 原生 hl.monitor({ reserved = { top=44, right=8, bottom=8, left=8 } })（零隐形窗）
//   歌词  —— 主屏听歌态按需挂载独立 640×42 LyricsWindow，让本 2K 全屏窗彻底休眠
//
// ============================================================
// 窗口级职责的聚合
//     一个 surface 只有一个 layer、一个 keyboardFocus、一个 mask。合并之后
//     这三样不再属于各个面板，而是要把所有租户的诉求并起来——这正是合并的
//     意义：以前岛要 Overlay 就自己升，现在是「有任何租户要 Overlay 就升」。
//     租户各自导出 wantsOverlay / wantsKeyboard / hitBox 三个只读属性，
//     本窗只做归并，不做判断。
// ============================================================

import Quickshell
import Quickshell.Wayland
import QtQuick
import qs.data.state
import qs.ui.bar
import qs.ui.island

PanelWindow {
    id: root

    required property var modelData
    screen: modelData

    // ---- 框的几何（窗内一切位置的来源）----
    // 顶栏高取灵动岛收起高：顶框才是一条直线，段下不留缺口
    readonly property int barHeight: Size.island.collapsedH
    readonly property int railThickness: 8

    // 主屏判定：优先匹配 config.json 的 display.primaryMonitor（如 "DP-1"），
    // 未配置或未接入时退回 Quickshell.screens[0]，决定完整顶栏/完整一级岛的归属。
    readonly property string screenName: modelData ? String(modelData.name || "") : ""

    readonly property bool isPrimary: {
        const screens = Quickshell.screens
        if (!screens || screens.length === 0)
            return false
        const pref = Size.display.primaryMonitor
        if (pref.length > 0) {
            for (let i = 0; i < screens.length; ++i) {
                if (screens[i] && screens[i].name === pref)
                    return modelData === screens[i]
            }
        }
        return modelData === screens[0]
    }

    // 焦点跟随面板宿主屏：优先匹配 Panels.hostScreen（唤出面板时锁存的焦点屏），
    // 未锁存或该屏已拔出时回退到 isPrimary，保证单屏/热插拔永不失联。
    readonly property bool isPanelHost: {
        const screens = Quickshell.screens
        if (!screens || screens.length === 0)
            return false
        const target = Panels.hostScreen
        if (target.length > 0) {
            for (let i = 0; i < screens.length; ++i) {
                if (screens[i] && screens[i].name === target)
                    return modelData === screens[i]
            }
        }
        return root.isPrimary
    }

    readonly property bool isSecondary: !root.isPrimary && Size.display.secondaryMinimal

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    color: "transparent"
    exclusiveZone: -1

    // 岛与面板诉求向上归并：每块屏均有岛（副屏轻量态）；面板只在 isPanelHost 挂载
    readonly property bool panelsWantOverlay: panelsLoader.item
        ? panelsLoader.item.wantsOverlay : false
    readonly property bool panelsWantKeyboard: panelsLoader.item
        ? panelsLoader.item.wantsKeyboard : false

    readonly property bool wantsOverlay: island.wantsOverlay || panelsWantOverlay
    readonly property bool wantsKeyboard: island.wantsKeyboard || panelsWantKeyboard
    readonly property bool islandShowingLyrics: island.isMyLyrics
    readonly property real islandBodyWidth: island.bodyWidth

    WlrLayershell.namespace: "qsl-frame"
    WlrLayershell.layer: root.wantsOverlay
        ? WlrLayer.Overlay : WlrLayer.Top
    // 输入面板需要真正的 Wayland 键盘焦点，Qt 才会激活 Fcitx DBus context。
    // 单用 OnDemand + HyprlandFocusGrab 时，快捷键打开面板虽能收到按键，
    // Fcitx 的焦点仍可能留在原应用（实测 qs focus:0 / kitty focus:1），
    // 中文按键会被原应用的输入法上下文处理。所有面板共用此窗口，在这里统一修复。
    WlrLayershell.keyboardFocus: root.wantsKeyboard
        ? WlrKeyboardFocus.Exclusive
        : WlrKeyboardFocus.None

    // 不再叠加 HyprlandFocusGrab：它与 Exclusive 同时启用会再次打断焦点。
    // 输入期间由全屏透明点击区域接收框外点击；内容在其上方照常交互。
    MouseArea {
        id: outsideDismiss
        anchors.fill: parent
        z: -2
        enabled: root.wantsKeyboard
        onClicked: Panels.dismissAll()
    }
    // 独占区由 Hyprland 原生 reserved 声明，本窗只管画，所以要 Ignore：
    // 否则它会拿整屏去撑位，把所有应用挤没
    WlrLayershell.exclusionMode: ExclusionMode.Ignore

    // 持键盘期间命中全屏以便点外关闭；平时只命中框条和可见面板。
    // item: 给的是 Item 的几何，会自动换算到窗坐标，所以嵌在子组件里也能直接引用
    mask: Region {
        item: root.wantsKeyboard ? outsideDismiss : bar.leftSeg
        Region { item: bar.hasRightSeg ? bar.rightSeg : null }
        Region { item: rails.leftRail }
        Region { item: rails.rightRail }
        Region { item: rails.bottomRail }
        Region { item: island.hitBox }
        Region { item: panelsLoader.item ? panelsLoader.item.leftbarHitBox : null }
        Region { item: panelsLoader.item ? panelsLoader.item.rightbarHitBox : null }
        Region { item: panelsLoader.item ? panelsLoader.item.notifHitBox : null }
        Region { item: panelsLoader.item ? panelsLoader.item.launcherHitBox : null }
        Region { item: panelsLoader.item ? panelsLoader.item.clipboardHitBox : null }
        Region { item: panelsLoader.item ? panelsLoader.item.shotsHitBox : null }
        Region { item: panelsLoader.item ? panelsLoader.item.tilesHitBox : null }
        Region { item: panelsLoader.item ? panelsLoader.item.powerHitBox : null }
        Region { item: panelsLoader.item ? panelsLoader.item.noteHitBox : null }
    }

    Bar {
        id: bar
        screen: root.screen
        secondary: root.isSecondary
        islandFused: root.isSecondary && island.hubShaped
        islandLeftX: island.leftEdgeX
        islandTargetLeftX: island.targetLeftEdgeX
        width: root.width
        height: root.barHeight
    }

    Rails {
        id: rails
        anchors.fill: parent
        topOffset: root.barHeight
        // 恒定 8px，水波期间也不动。曾经让它缩到波谷厚度以便"从 8px 里拿出
        // 4px 做起伏"，结果框的接缝（14×14 的凹角耳、段的 r=22 下外角）全是
        // 按 8px 配的，一缩就露馅 —— 详见 RailRipple.waveMin 的注释
        thickness: root.railThickness
    }

    // 岛压在顶栏之上：主屏居中全功能；副屏靠右上角贴边接管顶栏右段（平时轻量时钟，
    // 点击或焦点在副屏按 Alt+Tab / Super+Tab 时从右侧向左下展开 Hub）。
    IslandShell {
        id: island
        anchors.fill: parent
        z: 10
        screenName: root.screenName
        isPrimary: root.isPrimary
        lightweight: root.isSecondary
        dockRight: root.isSecondary
        barLeftWidth: bar.leftSeg.width
    }

    // 侧栏与快捷面板压在岛之上，跟随 Panels.hostScreen 挂在当前焦点屏
    Loader {
        id: panelsLoader
        anchors.fill: parent
        z: 20
        active: root.isPanelHost
        sourceComponent: FramePanels {
            screenName: root.screenName
        }
    }

    // 框边水波。z 压在**所有租户之下**（顶栏、rail、岛、面板）。
    //
    // z 调过两次，两次的理由都值得记：
    //
    // 一、最早给的是 z: 30（最上层），理由写的是"鼓包要盖过应用窗口边缘"。那个
    // 理由本身是糊涂的——应用窗口在**另一个 Wayland surface** 上、整个在框窗之
    // 下，窗内 z 序跟它没有半点关系；z 只决定水波和我们**自己**这几个租户谁盖谁。
    // 而算一下就知道压在最上面是错的：面板卡片的边缘离屏幕边正好 8px，水波常驻
    // 波峰 16px、行波峰值 20px，都从屏幕边量起——于是波每次经过，都是一条
    // 12~20px 宽的背景色横扫过卡片边缘。用户报的"水波蔓延到 RightBar 的时候卡卡
    // 的"就是这个，不是掉帧（左右两侧实测都是稳定 16ms、零掉帧）。
    //
    // 二、然后是 z: 1（rail 之上、面板之下）。顶栏并进水波之后不行了：顶栏那两
    // 条带为了不掐零，实心底那 8px 是**藏在栏里**的（见 RailRipple 里 Strip 的
    // 注释），得靠顶栏自己盖住；压在栏之上的话那 8px 就会糊在栏的下边缘上，
    // 顶栏的内容是 verticalCenter 对齐的，够高的东西会被它啃掉一截。
    // 压到最底之后语义也最顺：rail 和顶栏是框，水波是框里的水，面板和岛是坐在
    // 框上的东西——水从它们全部的背后过去
    RailRipple {
        id: ripple
        anchors.fill: parent
        z: -1
        railThickness: root.railThickness
        barHeight: root.barHeight
        leftSegWidth: bar.leftSeg.width
        rightSegWidth: bar.hasRightSeg ? bar.rightSeg.width : island.dockedRightWidth
        // 只有当前面板宿主屏放水波：在副屏开面板时，水波也在副屏边框荡开
        keyOwner: root.isPanelHost
    }
}
