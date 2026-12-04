-- 设置 Leader 键
vim.g.mapleader = " "

-- 屏蔽插件内部调用已弃用 API 产生的 deprecation 警告（等插件上游修复后可删除）
vim.deprecate = function() end

-- 加载自定义色彩方案路径 (sakurine)
vim.opt.rtp:prepend(vim.fn.stdpath("config") .. "/sakurine")

-- 加载核心配置
require("core.options")
require("core.autocmds")
require("core.keymaps")

vim.cmd.colorscheme("sakurine")

-- 启动插件管理器
require("plugins")
