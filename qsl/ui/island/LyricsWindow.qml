// LyricsWindow — 一级岛歌词独立层窗（660×39，仅主屏听歌态按需挂载）
//
// 为什么从 FrameWindow 里拆出这一小块：
//   FrameWindow 在 2K 屏上是 2560×1440（369 万像素）的全屏 EGL 表面，
//   若把 6 柱频谱和跑马灯画在里面，每帧都要对整张 2K 表面做一次
//   eglSwapBuffers（NVIDIA 下常驻 ~5.6% CPU）。
//   拆进固定 660×39（2.6 万像素，小 143 倍）的点击穿透小窗后：
//   - 背景胶囊仍在 FrameWindow 里做弹性 morph，落定后 2K 大窗彻底 0% CPU 休眠；
//   - 本窗独立渲染频谱与歌词，hover/点击直接穿透到下层 islandMouse；
//   - Hyprland layer_rule `order = -1` 保证同层后绘制、始终叠在 qsl-frame 之上。

import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.data.state

PanelWindow {
    id: root

    required property var screenRef
    required property bool overlayMode
    required property bool shown
    required property real clipWidth

    screen: root.screenRef
    anchors.top: true
    implicitWidth: 660
    implicitHeight: Size.island.lyricsH
    color: "transparent"
    visible: root.shown
    // 空 Region = 指针完全穿透到下层 FrameWindow 的 islandMouse（悬停看时钟照旧）
    mask: Region {}

    WlrLayershell.namespace: "qsl-lyrics"
    WlrLayershell.layer: root.overlayMode ? WlrLayer.Overlay : WlrLayer.Top
    WlrLayershell.exclusionMode: ExclusionMode.Ignore
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Item {
        anchors.centerIn: parent
        width: Math.max(0, Math.min(parent.width, Math.round(root.clipWidth)))
        height: parent.height
        clip: true

        LyricsContent {
            id: content
            anchors.centerIn: parent
            width: Math.round(implicitWidth)
            height: parent.height
            visible: root.shown
            onImplicitWidthChanged: Island.lyricsWidth = Math.round(implicitWidth)
            Component.onCompleted: Island.lyricsWidth = Math.round(implicitWidth)
            Component.onDestruction: Island.lyricsWidth = 0
        }
    }
}
