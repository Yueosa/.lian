-- 显示器布局配置
--     控制显示器默认兜底与双屏工作区固定绑定
--     具体多屏分辨率、刷新率、旋转与坐标位置由 kanshi/config 接管
--     纯视觉外观（圆角/边框/模糊/阴影）见 appearance.lua


-- ============================================================
-- 显示器默认兜底与壳边框独占区
--     output = ""  匹配所有未单独声明的显示器
--     不在此写死 DP-1 / HDMI-A-1 的 mode/position/transform，避免与 kanshi 冲突
--     reserved 直接向 Hyprland 申报 qsl 顶栏 44px + 三边 8px rail 独占区，
--     取代原每屏 4 个 1×1 隐形 PanelWindow（双屏直减 8 个常驻 EGL 表面）。
-- ============================================================

hl.monitor({
    output = "",
    mode = "preferred",
    position = "auto",
    scale = "auto",
    reserved = { top = 44, right = 8, bottom = 8, left = 8 },
})


-- ============================================================
-- 双屏工作区固定划分
--     主屏 DP-1（Legion 27Q-10）：工作区 1–5（默认落在 1）
--     副屏 HDMI-A-1（KOORUI X41 竖屏）：工作区 6–10（默认落在 6）
--     对应外接屏未接入时，Hyprland 会自动回退到当前活动屏
-- ============================================================

for i = 1, 5 do
    local rule = {
        workspace = tostring(i),
        monitor = "DP-1",
    }
    if i == 1 then
        rule.default = true
    end
    hl.workspace_rule(rule)
end

for i = 6, 10 do
    local rule = {
        workspace = tostring(i),
        monitor = "HDMI-A-1",
    }
    if i == 6 then
        rule.default = true
    end
    hl.workspace_rule(rule)
end
