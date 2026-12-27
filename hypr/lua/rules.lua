-- 窗口规则配置
--     控制特定应用的浮动/居中/大小/透明度/工作区分配
--     覆盖 Hyprland 的默认窗口行为


-- 窗口规则快捷封装，减少重复代码
local function appWindowRule(name, class, opts)
    opts = opts or {}
    opts.name = name
    opts.match = opts.match or { class = class }
    hl.window_rule(opts)
end


-- ============================================================
-- 浮动 + 居中 的应用
--     弹窗类工具，不适合平铺，应该浮动在屏幕中央
-- ============================================================

appWindowRule("pavucontrol-floating", "^(org.pulseaudio.pavucontrol)$", {
    float = true,
    size = "600 740",
    center = true,
})

appWindowRule("blueman-floating", "^(blueman-manager)$", {
    float = true,
    size = "560 800",
    center = true,
})

appWindowRule("tuxedo-control-center-floating", "^(tuxedo-control-center)$", {
    float = true,
    size = "1250 800",
    center = true,
})

appWindowRule("lianwall-gui-floating", "^(lianwall-gui)$", {
    float = true,
    center = true,
})


-- ============================================================
-- xdg-desktop-portal 文件选择对话框
--     浏览器 / QQ 等应用调起的"打开文件"/"另存为"窗口
--     (?i) 忽略类名大小写（Xdg-desktop-portal-gtk / xdg-desktop-portal-gtk）
-- ============================================================

hl.window_rule({
    name = "portal-filepicker-float",
    match = { class = "(?i)^(xdg-desktop-portal-gtk)$" },
    float = true,
    center = true,
    size = "800 640",
})


-- ============================================================
-- QQ / 微信 子窗口浮动
--     图片查看器、视频查看器等弹窗不适合平铺
-- ============================================================

appWindowRule("qq-imageviewer-float", "^(QQ)$", {
    float = true,
    center = true,
    match = { class = "^(QQ)$", title = "^(图片查看器)$" },
})

appWindowRule("wechat-imageviewer-float", "^(wechat)$", {
    float = true,
    center = true,
    match = { class = "^(wechat)$", title = "^(图片和视频)$" },
})


-- ============================================================
-- 特殊平铺 / 工作区规则
-- ============================================================

-- QQ 主窗口平铺（图片查看器等子窗口已由上方规则处理为浮动）
appWindowRule("qq-tile", "^(QQ)$", {
    tile = true,
    match = { class = "^(QQ)$", title = "^(QQ)$" },
})

-- mihomo-party 固定在工作区 10
appWindowRule("mihomo-party-workspace", "^(mihomo-party)$", {
    workspace = "10 silent",
})


-- ============================================================
-- 透明度规则
-- ============================================================

-- kitty 终端始终不透明（透明终端难以阅读）
appWindowRule("kitty-opaque", "^(kitty)$", {
    opacity = "1.0 override",
})

-- Fcitx5 输入法候选窗口始终不透明
hl.window_rule({
    name = "fcitx5-input-opaque",
    match = { initial_title = "^(Fcitx5 Input Window)$" },
    opacity = "1.0 override",
})

-- 截图时同时覆盖合成器透明度和应用自身的透明通道
hl.window_rule({
    name = "screenshot-opaque",
    match = { tag = "screenshot-opaque" },
    opacity = "1.0 override 1.0 override 1.0 override",
    force_rgbx = true,
    no_blur = true,
})


-- ============================================================
-- 图层规则
-- ============================================================

-- 岛 Overlay↔Top 切换时禁 compositor fade（QML morph 自己做）
hl.layer_rule({
    name = "qsl-noanim-island",
    match = { namespace = "qsl-island" },
    no_anim = true,
})

-- 独立歌词层窗（660×39）：禁 compositor 淡入淡出，且同层固定叠在 qsl-frame 之上
-- Hyprland 同层表面按 order 降序排列并从前往后绘制：order 越小越晚画，即视觉上叠在最上层
hl.layer_rule({
    name = "qsl-lyrics-layer",
    match = { namespace = "^qsl-lyrics$" },
    no_anim = true,
    order = -1,
})

-- slurp 区域截图选框：禁 compositor 淡出动画，避免 grim 拍进 1px 选框残影
hl.layer_rule({
    name = "slurp-selection-noanim",
    match = { namespace = "^selection$" },
    no_anim = true,
})
