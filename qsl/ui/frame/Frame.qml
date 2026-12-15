// Frame — 每块屏幕仅一个 FrameWindow（主屏听歌态按需多挂 1 个 640×42 LyricsWindow）
//
// 原先每屏还有 4 个 1×1 Exclusions + 4 个 14×14 Ears（双屏共 16 个常驻 EGL 窗）：
//   - 独占区已交由 Hyprland 原生 hl.monitor({ reserved = { top=44, right=8, bottom=8, left=8 } })
//   - 四颗 14×14 框角凹角耳已并入 Rails.qml（纯 GPU Shape）
// 空闲态双屏常驻 EGL 窗：18 → 2。

import Quickshell
import qs.data.state
import qs.ui.island

Variants {
    model: Quickshell.screens

    Scope {
        id: scope
        required property var modelData

        FrameWindow {
            id: frame
            modelData: scope.modelData
        }

        // 主屏听歌态独立 660×39 歌词层窗：满血 60fps 频谱与歌词，让 2K 全屏 FrameWindow 彻底休眠
        LazyLoader {
            active: frame.isPrimary
                && (Island.showLyrics || Island.autoLyrics)
                && !Island.showHub

            LyricsWindow {
                screenRef: scope.modelData
                overlayMode: frame.wantsOverlay
                shown: frame.islandShowingLyrics
                clipWidth: frame.islandBodyWidth
            }
        }
    }
}
