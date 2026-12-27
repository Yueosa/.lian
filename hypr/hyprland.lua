-- Hyprland Lua 主配置：只负责按顺序加载 lua/ 下的子模块。

require("lua.env")
require("lua.nvidia")
require("lua.autostart")
require("lua.appearance")
require("lua.input")
require("lua.rules")
require("lua.layouts")
require("lua.binds")
