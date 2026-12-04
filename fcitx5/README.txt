输入法配置

方案：万象标准版全拼；保留 Ctrl+Space 切换、半角英文标点。
个人上下文调频与 Emoji 开启，普通候选不显示拼音／辅助码注释。

配置位置：
- rime/default.custom.yaml → ~/.local/share/fcitx5/rime/default.custom.yaml
- rime/wanxiang.custom.yaml → ~/.local/share/fcitx5/rime/wanxiang.custom.yaml
- conf/classicui.conf → ~/.config/fcitx5/conf/classicui.conf
- conf/rime.conf → ~/.config/fcitx5/conf/rime.conf
- themes/kagami/ → ~/.local/share/fcitx5/themes/kagami/

前两项和皮肤可建立软链接；conf/ 是当前设置快照，Fcitx5 会自行回写配置。
更换机器时先准备万象标准版方案和 wanxiang-lts-zh-hans.gram 模型，再部署上述配置。
万象词库、语法模型、编译结果与个人学习数据库不纳入本仓库。
方案来源：https://github.com/amzxyz/rime-wanxiang （本次部署 v18.2.1）
模型来源：https://github.com/amzxyz/rime-wanxiang-data/releases/tag/LTS
Kagami 来源：https://github.com/Passthem-desu/fcitx5-theme-pt-cute-light
皮肤保留上游许可证，本仓库调整了配色对比度、背景圆角和间距以适配寒蝉 11pt。

常用命令（中文模式）：/rq 日期、/sj 时间、/tt 时间戳、/rtj 今日统计、/tj 累计统计。
由 systemd 管理时使用 systemctl --user restart fcitx5.service 重启。
本机完整备份保留在 backups/，该目录不参与提交。
