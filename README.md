<div align="center">

# 恋的 Arch 配置

`Hyprland` + `Wayland` + `qsl`（自写的 Quickshell 外壳）+ `kitty` + `zsh`

![Hyprland](./image/preview/desktop-light.webp)

</div>

---

## 这个仓库是什么

这是**我自己在用的 dotfiles**，不是开箱即用的发行版配置，也**没有提供一键部署脚本**。这是有意为之。

我更希望你先读懂某个配置在解决什么问题，再挑出自己需要的部分，手动搬进自己的系统。
抄来的配色、快捷键和脚本，最后只会让你不知道自己的机器为什么会这样运作。

每个模块的配置思路和完整过程会写进博客；这个 README 只负责告诉你东西在哪。

> [!NOTE]
> 旧版 README（包含各模块的安装命令和截图）已归档到 [docs/archive/README-2026-12.md](docs/archive/README-2026-12.md)，不再维护。

**执行任何命令之前，请确保你了解它在做什么。**

---

## 预览

配色由 `lianwall` 换壁纸时触发 `matugen` 自动生成，横竖双屏同步随壁纸亮度自适应明暗风格（点击图片可看原图）：

| 浅色 · 灵动岛概览 | 浅色 · 左右侧栏与启动器 |
|---|---|
| ![灵动岛概览](./image/preview/hub-overview.webp) | ![左右侧栏与启动器](./image/preview/panels-launcher.webp) |
| **深色 · 双屏壁纸卷轴（`lianwall`）** | **深色 · 媒体、剪贴板与磁贴** |
| ![双屏壁纸卷轴](./image/preview/hub-wallpaper.webp) | ![媒体、剪贴板与磁贴](./image/preview/hub-media-tools.webp) |
| **深色 · 多屏截图管理器（`shotctl`）** | **深色 · 窗口切换、系统监控与通知** |
| ![多屏截图管理器](./image/preview/shots-tools.webp) | ![窗口切换与系统监控](./image/preview/switcher-sysmon.webp) |

<p align="center">
  <img src="./image/preview/lockscreen.webp" alt="沉浸式多屏锁屏" />
  <br />
  <sub>沉浸式多屏锁屏（<code>Super+L</code>）—— 动态壁纸底、顶部交互 Tab、打字机一言与底部声波</sub>
</p>

---

## 组织方式

所有源文件都放在 `~/.lian`，按需用软链分发到 XDG 路径，应用本身察觉不到这一层：

```bash
# 历史里留过旧壁纸与截图，拉取时建议用浅克隆跳过历史对象
git clone --depth=1 https://github.com/Yueosa/.lian.git ~/.lian

# 例：只想要我的 kitty 配置
ln -s ~/.lian/kitty ~/.config/kitty
```

好处是整个配置可以 `git diff` / `git log` 追溯，换机器时也只需要 clone 一份，然后挑着链接。

## 目录 → 部署位置

| 仓库路径 | 部署到 | 说明 |
|---|---|---|
| `hypr/` | `~/.config/hypr` | Hyprland Lua 主配置 + `lua/` 子模块 |
| `qsl/` | `~/.config/quickshell` | 桌面外壳：bar / 灵动岛 / 启动器 / 剪贴板 / 通知 / 锁屏，后端为 Rust |
| `systemd/user/` | `~/.config/systemd/user/` | 由 `hyprland-session.target` 统一管理的用户服务 |
| `systemd/system/` | `/etc/systemd/system/`（复制） | 系统级服务（`nvidia-min-clock.service` 防止 `nvidia-open` 掉频触发 `Xid 62`） |
| `environment.d/` | `~/.config/environment.d/` | systemd 用户环境变量（输入法、ssh-agent） |
| `kitty/` | `~/.config/kitty` | 终端 |
| `.zshrc` | `~/.zshrc` | Shell |
| `starship.toml` | `~/.config/starship.toml` | 提示符 |
| `nvim/` | `~/.config/nvim` | Neovim（`sakurine/` 为自用配色） |
| `fcitx5/` | 见 [fcitx5/README.txt](fcitx5/README.txt) | 输入法 + Rime + Kagami 皮肤 |
| `matugen/` | `~/.config/matugen` | 从壁纸生成配色，派发到 GTK / qt6ct / qsl |
| `gtk-3.0/`、`gtk-4.0/` | `~/.config/gtk-*` | 由 matugen 运行时生成，不入库 |
| `qt6ct/qt6ct.conf` | `~/.config/qt6ct/qt6ct.conf` | Qt 主题 |
| `fontconfig/conf.d/` | `~/.config/fontconfig/conf.d/` | CJK 字体回退顺序 |
| `hyprland-mimeapps.list` | `~/.config/hyprland-mimeapps.list` | 默认应用关联 |
| `kanshi/` | `~/.config/kanshi` | 多显示器配置切换 |
| `fastfetch/` | `~/.config/fastfetch` | 系统信息展示 |
| `btop/` | `~/.config/btop` | 系统监控 |
| `git/ignore` | `~/.config/git/ignore` | 全局 gitignore |
| `pacman/makepkg.conf` | `~/.config/pacman/makepkg.conf` | `makepkg` HTTP/HTTPS 断点续传配置（配合 `bin/makepkg-curl-resume`） |
| `lianwall/hooks.toml` | `~/.config/lianwall/hooks.toml` | 壁纸引擎钩子 |
| `bin/` | `~/.local/bin/` | 小工具与跳板脚本，见 [bin/README.md](bin/README.md) |
| `applications/` | `~/.local/share/applications/` | 自定义与覆写的 `.desktop` 入口（`dsh` / `qq` / `steam`） |
| `sddm/themes/` | `/usr/share/sddm/themes/`（复制） | 登录界面主题，见 [sddm/README.md](sddm/README.md) |
| `image/` | — | README 预览图（`preview/*.webp`）、归档截图与图标素材，不部署 |
| `docs/` | — | 归档文档 |

---

## 许可

- 除特别说明外，本仓库以 [MIT](LICENSE) 授权。
- 第三方部分沿用各自上游的许可：
  - `sddm/themes/sddm-astronaut-theme/`：GPL-3.0，来自 [Keyitdev/sddm-astronaut-theme](https://github.com/Keyitdev/sddm-astronaut-theme)
  - `nvim/sakurine/`：MIT，基于 [dracula/vim](https://github.com/dracula/vim)
  - `fcitx5/themes/kagami/`：MIT，来自 [Passthem-desu/fcitx5-theme-pt-cute-light](https://github.com/Passthem-desu/fcitx5-theme-pt-cute-light)
