# Cloudflare Tunnels for Asuswrt-Merlin (ASUSGO softcenter)

Cloudflare Tunnel 内网穿透插件，面向 NETGEAR RAX50（Asuswrt-Merlin 386.7_2 + ASUSGO 软件中心）。

**完全独立，无需 Entware / opkg**：插件包内置匹配 RAX50（博通 BCM6755，armv7l 32 位）的 `cloudflared` 静态二进制，安装即用。通过 Token 远程管理隧道，将局域网服务安全暴露到公网，无需公网 IP。

**v1.3.0 安装修复**：离线包改为 ASUSGO hnd 强制规范（tar 内含一级目录 `cloudflaretunnel/`、`.valid` 平台标记、`config.json.js`、`res/` 资源），WebUI 改为 koolshare 标准模块骨架，install.sh 完整注册菜单，修复软件中心报「缺少 web 管理界面」导致安装失败的问题。

**v1.2.x 稳定性能力**：新增断线自愈看门狗（cron 每 2 分钟自检、异常自动重启、重启退避）、隧道健康检测、进程身份校验；日志在启动和每次看门狗自检时都会轮转（默认 2MB，保留尾部 500 行），即使隧道长期健康不重启也不会无限增长；开机时间/网络就绪等待。覆盖安装会保留已保存的 Token 与开关。Token 沿用 `--token-file` 凭证文件化，不出现在进程命令行。当前仅支持远程 Token 模式。

## 仓库结构

源码与本仓库；**可直接安装的插件包在 [Releases](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases) 页面下载**。

```
.
└── plugin/                               # 插件源码
    ├── config.json                       # 插件元数据
    ├── install.sh                        # 安装/卸载入口
    ├── uninstall.sh                      # 独立卸载入口
    ├── bin/
    │   └── cloudflared-linux-arm         # 内置 armv7l 静态二进制
    ├── scripts/
    │   └── cloudflaretunnel.sh           # 控制脚本
    ├── webs/
    │   └── Module_cloudflaretunnel.asp   # Web 管理页面
    ├── init.d/
    │   └── S99cloudflaretunnel.sh        # 开机自启
    └── README.md                         # 插件详细说明
```

## 快速安装

1. 从 [Releases 页面](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases) 下载最新版 `cloudflaretunnel.tar.gz`（约 17.5MB）。
2. 路由器 Web 管理页 → 软件中心 → 本地安装 → 选择该包。
3. 安装后在「Cloudflare Tunnel」页面启用插件、粘贴 Zero Trust 的隧道 Token、点「保存并应用」。
4. 页面连通性徽标显示 `HEALTHY`，或 Cloudflare 面板隧道状态显示 HEALTHY 即成功。
5. 看门狗会自动驻留（cron 每 2 分钟），隧道中断后自动恢复；每次自检也会检查日志大小并自动轮转，无需人工干预。

> 确认 JFFS 有足够空间（内置二进制约 37MB，压缩后约 17.5MB）。本插件不写入 /opt，不调用 opkg。

## 命令行控制

```sh
/koolshare/scripts/cloudflaretunnel.sh start|stop|restart|status|health|check|log 100|config|version
```

详细配置与排错见 [plugin/README.md](plugin/README.md)。

## 说明

插件按 ASUSGO/koolshare softcenter 通用规范实现（`/koolshare` 路径 + dbus 配置）。
不同固件的 cgi 接口可能略有差异，如遇 Web 页按钮无反应，请按实际固件调整 asp 中的接口地址。
