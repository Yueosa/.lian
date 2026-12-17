// ShotPanel — D 面板壳（截图管理器 / Super+D / IPC shots），底轨中段宽卡片
//
// 互斥组 "center"：与灵动岛 Hub / 启动器 A 同占中段，互不抢焦。
// 内部两栏：左分页缩略图网格（支持 4000+ 历史旧图懒加载），右详情与多屏拓扑拼图台。
// 关窗播完退场动画后自动 Shots.release() 清空内存中的缩略图模型。

import QtQuick
import qs.Components
import qs.data.service
import qs.data.state

RailPage {
    id: root

    edge: "bottom"
    halign: "center"
    shellNamespace: "qsl-shots"
    panelGroup: "center"
    containerWidth: Size.panel.dWidth

    order: ["shots"]
    page: "shots"
    pages: ({
        shots: { title: "截图", containers: [shotCard] }
    })

    elasticType: Anim.EnterFast
    stripHeight: 16 + shotState.panelHeight + 24

    onOpenChanged: {
        if (open) {
            releaseDelay.stop()
            shotState.reset()
            Shots.refresh(false)
        } else {
            releaseDelay.restart()
        }
    }

    Timer {
        id: releaseDelay
        interval: root.exitAllMs
        onTriggered: Shots.release()
    }

    Timer {
        id: captureCloseDelay
        interval: 220
        repeat: false
        property string mode: "full"
        onTriggered: {
            if (mode === "region")
                Shots.captureRegion()
            else
                Shots.captureFull()
        }
    }

    QtObject {
        id: shotState

        readonly property int panelHeight: 532
        property int selectedIndex: 0
        property int focusTick: 0
        property int navTick: 0
        property bool navImmediate: false
        property string stitchBg: "transparent"   // transparent | cream | dark
        property var checkedOutputs: ({})         // { outputName: true/false }
        property string _checkedForId: ""
        property bool deleteArmed: false

        readonly property var selectedItem: {
            // 依赖 Shots.revision，模型原地删改后右侧详情联动刷新
            const _r = Shots.revision
            if (_r < 0)
                return null
            return Shots.itemAt(selectedIndex)
        }

        function reset() {
            selectedIndex = 0
            deleteArmed = false
            _checkedForId = ""
            checkedOutputs = ({})
            navImmediate = true
            navTick += 1
            focusTick += 1
            syncCheckedForCurrent()
        }

        function clampSelection() {
            const n = Shots.count
            if (n <= 0) {
                selectedIndex = 0
                deleteArmed = false
                return
            }
            if (selectedIndex < 0)
                selectedIndex = 0
            else if (selectedIndex >= n)
                selectedIndex = n - 1
            syncCheckedForCurrent()
        }

        // fromKeyboard=true 时触发平滑滚动定位；鼠标点选不擅自拽动滚动条
        function select(idx, fromKeyboard) {
            const n = Shots.count
            if (n <= 0)
                return
            selectedIndex = Math.max(0, Math.min(n - 1, idx))
            deleteArmed = false
            syncCheckedForCurrent()
            if (fromKeyboard) {
                navImmediate = false
                navTick += 1
            }
        }

        function syncCheckedForCurrent() {
            const it = selectedItem
            if (!it || !it.id)
                return
            if (_checkedForId === it.id)
                return
            _checkedForId = it.id
            const next = {}
            const outs = it.outputs || []
            for (let i = 0; i < outs.length; i++) {
                if (outs[i] && outs[i].name && outs[i].file)
                    next[outs[i].name] = true
            }
            checkedOutputs = next
        }

        function toggleOutput(name) {
            const key = String(name || "")
            if (!key.length)
                return
            const next = Object.assign({}, checkedOutputs)
            next[key] = !next[key]
            checkedOutputs = next
        }

        function selectedOutputNames() {
            const it = selectedItem
            if (!it || !Array.isArray(it.outputs))
                return []
            const out = []
            for (let i = 0; i < it.outputs.length; i++) {
                const o = it.outputs[i]
                if (o && o.name && o.file && checkedOutputs[o.name] !== false)
                    out.push(o.name)
            }
            return out
        }

        function copyCurrent() {
            const it = selectedItem
            if (!it || !it.path)
                return
            Shots.copyFile(it.path)
        }

        function stitchCurrent() {
            const it = selectedItem
            if (!it || !it.id)
                return
            const names = selectedOutputNames()
            if (names.length === 0)
                return
            Shots.stitch(it.id, names, stitchBg, 0, true)
        }

        function deleteCurrent() {
            const it = selectedItem
            if (!it || !it.id)
                return
            if (!deleteArmed) {
                deleteArmed = true
                return
            }
            deleteArmed = false
            Shots.remove(it.id)
        }

        function triggerCapture(mode) {
            captureCloseDelay.mode = mode
            root.closeWindow()
            captureCloseDelay.restart()
        }
    }

    Connections {
        target: Shots
        function onRevisionChanged() { shotState.clampSelection() }
        function onResetScrollTickChanged() {
            shotState.selectedIndex = 0
            shotState.navImmediate = true
            shotState.navTick += 1
        }
    }

    Component {
        id: shotCard
        ShotCard { sharedState: shotState }
    }
}
