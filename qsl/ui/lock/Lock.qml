// Lock — SessionLock 入口（N 屏通用：单屏 N=1 自动退化为完整单屏锁屏）
// 解锁成功：先播出场动画，结束后再 locked=false
// 缓存：各屏壁纸/视频/轮播路径由 lianwall hooks 直接原子落盘 ~/.cache/qsl/lock_media.json，
//      Lianwall 单例通过 FileView 被动同步，按 SUPER+L 零子进程 fork。
// 性能：无常驻 Timer；仅 dismiss 时短时 Timer

import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.data.state
import qs.data.service

Scope {
    id: root

    property string _dismissReason: ""

    // 与 LockSurface exitAnim 对齐（略长于动画，避免截断）
    readonly property int dismissMs: 250

    function resolveInitialActiveScreen() {
        const focused = String(HyprService.focusedMonitorName || "")
        if (focused.length > 0)
            return focused
        const pref = String(Size.display.primaryMonitor || "")
        const screens = Quickshell.screens
        if (pref.length > 0 && screens) {
            for (let i = 0; i < screens.length; i++) {
                if (screens[i] && screens[i].name === pref)
                    return pref
            }
        }
        return (screens && screens.length > 0 && screens[0])
            ? String(screens[0].name || "") : ""
    }

    function lock() {
        if (sessionLock.locked)
            return "ALREADY_LOCKED"
        dismissTimer.stop()
        lockCtx.dismissing = false
        lockCtx.currentText = ""
        lockCtx.showFailure = false
        lockCtx.unlockInProgress = false
        lockCtx.activeScreen = resolveInitialActiveScreen()
        Lianwall.ensureLockCache()
        sessionLock.locked = true
        console.info("[lock] locked=", sessionLock.locked, " secure=", sessionLock.secure,
            " activeScreen=", lockCtx.activeScreen)
        return "LOCKED"
    }

    function isLocked() {
        return sessionLock.locked
    }

    function releaseLock(reason) {
        console.info("[lock] release reason=", reason, " locked=", sessionLock.locked)
        sessionLock.locked = false
        if (sessionLock.locked)
            sessionLock.unlock()
        lockCtx.dismissing = false
        console.info("[lock] after release locked=", sessionLock.locked)
    }

    function beginDismiss(reason) {
        if (lockCtx.dismissing)
            return
        _dismissReason = reason || "ok"
        lockCtx.dismissing = true
        dismissTimer.restart()
    }

    Timer {
        id: dismissTimer
        interval: root.dismissMs
        repeat: false
        onTriggered: root.releaseLock(root._dismissReason)
    }

    LockContext {
        id: lockCtx
        onUnlocked: root.beginDismiss("ok")
    }

    Component.onCompleted: Avatar.ensure()

    WlSessionLock {
        id: sessionLock
        surface: Component {
            LockSurface {
                lock: sessionLock
                context: lockCtx
            }
        }
    }
}
