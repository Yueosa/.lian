// LockPalette — 锁屏动态「夜航」配色桥接
//
// 消费 qsl 的 ThemeColors（matugen 随壁纸实时变色），同时把亮/暗两套主题统一收敛成
// 适合浮在高清壁纸上的「通透深玻璃 + 明亮主副色光晕」色系：
//   · 亮色壁纸下 matugen 会把 background/primary 翻成亮底深字；此处改取 fixedDim / fixed
//     高亮阶并保持深夜微染玻璃底，确保白字与发光元素在任意明暗壁纸上都清晰通透。
//   · 独立成 QtObject 供交互屏与副屏共用，子组件显式接收 palette 引用，零回引页根。

import QtQuick
import qs.data.state

QtObject {
    id: root

    function mixColor(a, b, t, alpha) {
        const k = Math.max(0, Math.min(1, t))
        const al = alpha !== undefined ? Math.max(0, Math.min(1, alpha)) : (a.a + (b.a - a.a) * k)
        return Qt.rgba(
            a.r + (b.r - a.r) * k,
            a.g + (b.g - a.g) * k,
            a.b + (b.b - a.b) * k,
            al
        )
    }

    readonly property bool isLightScheme:
        (0.299 * ThemeColors.background.r
         + 0.587 * ThemeColors.background.g
         + 0.114 * ThemeColors.background.b) > 0.5

    // 随壁纸动态变色的主副高亮（暗/亮主题均保持通透发光阶）
    readonly property color accent: isLightScheme ? ThemeColors.primaryFixedDim : ThemeColors.primary
    readonly property color accentBright: ThemeColors.primaryFixed
    readonly property color accentSecondary: isLightScheme ? ThemeColors.tertiaryFixedDim : ThemeColors.tertiary
    readonly property color accentSecondaryBright: ThemeColors.tertiaryFixed
    readonly property color accentOnBright: ThemeColors.primaryFixedText

    // 以深夜靛为基底，混入 14% 壁纸主源色，既通透承接壁纸氛围又永不糊白
    readonly property color _nightBase: Qt.rgba(0.028, 0.052, 0.094, 1.0)
    readonly property color _tintSource: ThemeColors.sourceColor

    readonly property color glassBg: mixColor(_nightBase, _tintSource, 0.14, 0.56)
    readonly property color glassBgStrong: mixColor(_nightBase, _tintSource, 0.12, 0.82)
    readonly property color glassBgSoft: mixColor(_nightBase, _tintSource, 0.14, 0.44)
    readonly property color glassItemBg: Qt.rgba(1, 1, 1, 0.06)
    readonly property color glassItemHover: Qt.rgba(1, 1, 1, 0.11)
    readonly property color glassItemPressed: Qt.rgba(1, 1, 1, 0.17)

    readonly property color glassBorder: Qt.rgba(1, 1, 1, 0.14)
    readonly property color glassBorderSoft: Qt.rgba(1, 1, 1, 0.09)
    readonly property color glassBorderHover: ThemeColors.withAlpha(accent, 0.48)
    readonly property color glassBorderActive: ThemeColors.withAlpha(accent, 0.82)

    readonly property color scrimEdge: mixColor(Qt.rgba(0.020, 0.038, 0.072, 1.0), _tintSource, 0.16, 1.0)

    readonly property color ink: Qt.rgba(1, 1, 1, 0.96)
    readonly property color inkDim: Qt.rgba(1, 1, 1, 0.70)
    readonly property color inkFaint: Qt.rgba(1, 1, 1, 0.44)

    readonly property color danger: isLightScheme ? Qt.rgba(1.0, 0.54, 0.54, 1.0) : ThemeColors.error
    readonly property color dangerSoft: ThemeColors.withAlpha(danger, 0.22)
    readonly property color ok: Qt.rgba(0.56, 0.89, 0.68, 1.0)
}
