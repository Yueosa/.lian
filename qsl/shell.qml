// shell.qml — qsl 入口
//
// 可编辑的本地数据文件（原设置面板「文件」页，页面已删）：
//   asset/hotkeys.json              快捷键 + IPC 速查，左栏 keys 页读它
//   asset/calendar/<年>.json        法定节假日 / 调休 / 节日，Calendar 单例读它
//   ~/.local/share/qsl/todo.json    待办，左栏 todo 页读写
//   ui/lock/pam/password.conf       锁屏 PAM 配置
// 改完 hotkeys / calendar 需重启 qs 才生效（FileView 只在启动时读一次）。
//
// IPC 目录见左栏 keys 页的 IPC 组；运行时真实注册表用 `qs ipc show`。
//
//@ pragma UseQApplication
import Quickshell
import Quickshell.Io
import QtQuick
import qs.data.state
import qs.data.service
import qs.ui.frame
import qs.ui.lock

ShellRoot {
    // 合并框窗：顶栏两段 + 三边 rail + 灵动岛 + C/V/N/A/Z/X/power 七面板 + 四撑位窗
    // + 四凹角耳（见 ui/frame/）。全部全局唯一 IPC 收拢在根层，面板侧通过
    // Panels.dispatch() 自动跟到当前焦点屏的 FramePanels 实例。
    Frame {}

    Lock {
        id: lockScreen
    }

    // 锁屏实例只在这儿，服务够不着（单例先于窗口存在），所以 Session 只发信号，
    // 由持有者动手。PowerBar 原先是起一个进程调自己的 IPC 绕回来的。
    Connections {
        target: Session
        function onLockRequested() { lockScreen.lock() }
    }

    IpcHandler {
        target: "shell"
        function reload() { Quickshell.reload(false) }
        function hardReload() { Quickshell.reload(true) }
        function refreshLayouts() { HyprService.refreshLayouts() }
    }

    IpcHandler {
        target: "lock"
        function lock(): string { return lockScreen.lock() }
        function status(): string { return lockScreen.isLocked() ? "LOCKED" : "UNLOCKED" }
    }

    IpcHandler {
        target: "island"
        function hub() { return Island.hub() }
        function switcher() { return Island.switcher() }
        function wallpaper() { return Island.wallpaper() }
        function media() { return Island.media() }
        function weather() { return Island.weather() }
        function close() { Island.closeHub(); return "CLOSED" }
        function togglelayer() { return Island.toggleLayer() }

        function mediatoggle() { Media.playPause(); return "OK" }
        function mediaprevious() { Media.previousTrack(); return "OK" }
        function medianext() { Media.nextTrack(); return "OK" }
    }

    IpcHandler {
        target: "sidebar"
        function toggle() { Panels.dispatch("sidebar", "toggle", "") }
        function open(view: string) { Panels.dispatch("sidebar", "open", view) }
        function next() { Panels.dispatch("sidebar", "next", "") }
        function prev() { Panels.dispatch("sidebar", "prev", "") }
        function close() { Panels.dispatch("sidebar", "close", "") }
    }

    IpcHandler {
        target: "rightbar"
        function toggle() { Panels.dispatch("rightbar", "toggle", "") }
        function open(view: string) { Panels.dispatch("rightbar", "open", view) }
        function next() { Panels.dispatch("rightbar", "next", "") }
        function prev() { Panels.dispatch("rightbar", "prev", "") }
        function close() { Panels.dispatch("rightbar", "close", "") }
    }

    IpcHandler {
        target: "launcher"
        function toggle() { Panels.dispatch("launcher", "toggle", "") }
        function open() { Panels.dispatch("launcher", "open", "") }
        function close() { Panels.dispatch("launcher", "close", "") }
    }

    IpcHandler {
        target: "clipboard"
        function toggle() { Panels.dispatch("clipboard", "toggle", "") }
        function open() { Panels.dispatch("clipboard", "open", "") }
        function close() { Panels.dispatch("clipboard", "close", "") }
    }

    IpcHandler {
        target: "shots"
        function toggle() { Panels.dispatch("shots", "toggle", "") }
        function open() { Panels.dispatch("shots", "open", "") }
        function close() { Panels.dispatch("shots", "close", "") }
    }

    IpcHandler {
        target: "tiles"
        function toggle() { Panels.dispatch("tiles", "toggle", "") }
        function open() { Panels.dispatch("tiles", "open", "") }
        function close() { Panels.dispatch("tiles", "close", "") }
    }

    IpcHandler {
        target: "note"
        function toggle(): string { Panels.dispatch("note", "toggle", ""); return "OK" }
        function focus(): string { Panels.dispatch("note", "focus", ""); return "FOCUSED" }
        function blur(): string { Panels.dispatch("note", "blur", ""); return "BLURRED" }
        function add(): string { Panels.dispatch("note", "add", ""); return "OK" }
    }

    IpcHandler {
        target: "power"
        function toggle() { Panels.dispatch("power", "toggle", "") }
        function open() { Panels.dispatch("power", "open", "") }
        function close() { Panels.dispatch("power", "close", "") }
    }

    IpcHandler {
        target: "notif"
        function toggle() { Panels.dispatch("notif", "toggle", "") }
        function open() { Panels.dispatch("notif", "open", "") }
        function close() { Panels.dispatch("notif", "close", "") }
        function dnd(): string {
            Notification.toggleDnd()
            return Notification.dndEnabled ? "DND_ON" : "DND_OFF"
        }
    }
}
