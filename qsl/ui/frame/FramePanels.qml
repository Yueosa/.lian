// FramePanels — C / V / N / A / Z / X / power / note 面板集合
//
// 多屏下由 FrameWindow 按 Panels.hostScreen 挂载在当前焦点宿主屏上（任意时刻
// 全局仅实例化一份，避免多屏重复建面板和内存翻倍）。全局唯一 IpcHandler 位于
// shell.qml，通过 Panels.dispatch() → Panels.command 信号驱动本组件。
//
// 三项窗口级诉求向上归并给框窗：一个 surface 只有一个 layer / 一个焦点模式 /
// 一个 mask。这里做的只是「各租户取或」，判断在各自的 RailPage 里。

import QtQuick
import qs.data.state
import qs.ui.clipboard
import qs.ui.launcher
import qs.ui.leftbar
import qs.ui.note
import qs.ui.notif
import qs.ui.power
import qs.ui.rightbar
import qs.ui.shots
import qs.ui.tiles

Item {
    id: root

    required property string screenName

    anchors.fill: parent

    Component.onCompleted: Panels.mountedHostScreen = root.screenName
    Component.onDestruction: {
        if (Panels.mountedHostScreen === root.screenName)
            Panels.mountedHostScreen = ""
    }

    readonly property bool wantsOverlay: leftbar.wantsOverlay
        || rightbar.wantsOverlay || notifCenter.wantsOverlay
        || launcher.wantsOverlay || clipboard.wantsOverlay
        || shots.wantsOverlay || tiles.wantsOverlay || power.wantsOverlay
    readonly property bool wantsKeyboard: leftbar.wantsKeyboard
        || rightbar.wantsKeyboard || notifCenter.wantsKeyboard
        || launcher.wantsKeyboard || clipboard.wantsKeyboard
        || shots.wantsKeyboard || tiles.wantsKeyboard || power.wantsKeyboard
        || note.wantsKeyboard

    // 框窗算 mask 用：开态是整条，关态 0×0
    readonly property Item leftbarHitBox: leftbar.hitBox
    readonly property Item rightbarHitBox: rightbar.hitBox
    readonly property Item notifHitBox: notifCenter.hitBox
    readonly property Item launcherHitBox: launcher.hitBox
    readonly property Item clipboardHitBox: clipboard.hitBox
    readonly property Item shotsHitBox: shots.hitBox
    readonly property Item tilesHitBox: tiles.hitBox
    readonly property Item powerHitBox: power.hitBox
    readonly property Item noteHitBox: note.hitBox

    // 常驻笔记声明在最前：C 开窗时盖在笔记之上（让位动画之外的双保险）
    NotePanel {
        id: note
    }

    Leftbar {
        id: leftbar
    }

    Rightbar {
        id: rightbar
    }

    NotifCenter {
        id: notifCenter
    }

    Launcher {
        id: launcher
    }

    ClipHistory {
        id: clipboard
    }

    ShotPanel {
        id: shots
    }

    TilePanel {
        id: tiles
    }

    PowerBar {
        id: power
    }

    function handleCommand(target, action, arg) {
        switch (target) {
        case "sidebar":
            if (action === "toggle") leftbar.toggle()
            else if (action === "open") leftbar.openView(arg)
            else if (action === "next") leftbar.next()
            else if (action === "prev") leftbar.prev()
            else if (action === "close") leftbar.closeWindow()
            break
        case "rightbar":
            if (action === "toggle") rightbar.toggle()
            else if (action === "open") rightbar.openView(arg)
            else if (action === "next") rightbar.next()
            else if (action === "prev") rightbar.prev()
            else if (action === "close") rightbar.closeWindow()
            break
        case "launcher":
            if (action === "toggle") launcher.toggle()
            else if (action === "open") launcher.openPage("apps")
            else if (action === "close") launcher.closeWindow()
            break
        case "clipboard":
            if (action === "toggle") clipboard.toggle()
            else if (action === "open") clipboard.openPage("clips")
            else if (action === "close") clipboard.closeWindow()
            break
        case "shots":
            if (action === "toggle") shots.toggle()
            else if (action === "open") shots.openPage("shots")
            else if (action === "close") shots.closeWindow()
            break
        case "tiles":
            if (action === "toggle") tiles.toggle()
            else if (action === "open") tiles.openPage("tiles")
            else if (action === "close") tiles.closeWindow()
            break
        case "note":
            if (action === "toggle") note.toggleFocus()
            else if (action === "focus") note.grabFocus()
            else if (action === "blur") note.exitTyping()
            else if (action === "add") note.addNote()
            break
        case "power":
            if (action === "toggle") power.toggle()
            else if (action === "open") power.openPage("power")
            else if (action === "close") power.closeWindow()
            break
        case "notif":
            if (action === "toggle") notifCenter.toggle()
            else if (action === "open") notifCenter.openWindow()
            else if (action === "close") notifCenter.closeWindow()
            break
        }
    }

    Connections {
        target: Panels
        function onCommand(target, action, arg) {
            root.handleCommand(target, action, arg)
        }
    }
}
