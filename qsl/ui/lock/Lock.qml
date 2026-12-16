// Lock — SessionLock 入口（N 屏通用：单屏 N=1 自动退化为完整单屏锁屏）
// 解锁成功：先播出场动画，结束后再 locked=false
// 多屏：锁屏瞬间通过 Lianwall.refreshLockPreviews() 拉取各屏专属壁纸预览，
// 并锁定初始焦点屏为交互屏（仅 1 屏跑 Cava/密码框）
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
        Lianwall.refreshLockPreviews()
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
        Lianwall.clearLockPreviews()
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
