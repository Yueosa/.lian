# bin

对应 `~/.local/bin`。我的做法是逐个软链过去，让 `~/.lian` 保持唯一源：

```bash
ln -s ~/.lian/bin/lxy ~/.local/bin/lxy
```

| 文件 | 作用 |
|---|---|
| `lxy` | 用浏览器打开 mihomo WebUI |
| `dsh-shell` | dsh web 界面的桌面入口：单实例 + 托盘图标（配合 `applications/dsh.desktop`） |
| `qshell/workspaces` | 跳板，转发到 `qsl/scripts/workspaces.py`；Hyprland 快捷键通过它切换工作区 |
| `makepkg-curl-resume` | `makepkg` HTTP/HTTPS 下载中断自动续传（配合 `pacman/makepkg.conf`） |
| `tcr` | Timeshift 快照创建与滚动保留（默认留最近 3 份） |
| `apu` | AUR `PKGBUILD` 一键改版本、更新校验和、生成 `.SRCINFO` 并推送 |

`applications/dsh.desktop` 和 Hyprland 快捷键都假设 `~/.local/bin` 已经在会话的 `PATH` 里，或者能通过 `$HOME/.local/bin` 找到这些脚本。
