# Cloudflare Tunnels for Asuswrt-Merlin (ASUSGO softcenter)

面向 **NETGEAR RAX50（Asuswrt-Merlin 386.7_2 + ASUSGO 软件中心）** 的 Cloudflare Tunnel 内网穿透插件。

**完全独立，无需 Entware / opkg**：插件包内置匹配 RAX50（博通 BCM6755，armv7l 32 位）的 `cloudflared` 静态二进制，安装即用。通过 Token 远程管理隧道，把局域网服务安全暴露到公网，无需公网 IP。

## 致谢

- **Cloudflare**：开源 `cloudflared` 与 Zero Trust Tunnels 服务，让无公网 IP 的安全穿透成为可能。
- **ASUSGO / KoolCenter（koolshare）社区**：软件中心框架、插件目录规范与离线包安装机制。
- **Asuswrt-Merlin 项目**：稳定、可扩展的路由器固件基础。
- 感谢所有反馈问题、参与测试的使用者。

## 功能特性

- **开箱即用**：内置 armv7l 静态二进制，不写 `/opt`、不调用 `opkg`，无外部依赖。
- **凭证安全**：Token 写入 600 权限凭证文件，通过 `--token-file` 传递，不进入进程命令行；Web 配置回显转义、请求带 CSRF 缓解。
- **断线自愈**：看门狗（cron 每 2 分钟）检查进程与隧道状态，异常时自动重启，带冷却退避避免重启风暴。
- **状态可视**：Web 页展示 `HEALTHY` / `CONNECTING` / `ERROR` / `DOWN` 连通性徽标与版本信息。
- **空间保护**：日志默认上限 2MB（保留尾部 500 行），启动与每次自检都会检查并轮转，避免写满 JFFS。
- **稳健启动**：等待系统时间同步与网络就绪后再启动；进程身份校验防止 PID 复用误判。
- **升级友好**：覆盖安装保留已保存的 Token、开关等配置，无需重新填写。

## 仓库结构

源码放在本仓库；**可直接安装的插件包在 [Releases](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases) 页面下载**。

```
.
└── plugin/                               # 插件源码
    ├── .valid                            # 平台标记（hnd）
    ├── config.json                       # 插件元数据
    ├── config.json.js                    # 软件中心元数据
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
    ├── res/                              # 图标 / CSS / JS
    └── README.md                         # 插件详细说明
```

## 安装与使用

1. 从 [Releases 页面](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases) 下载最新版 `cloudflaretunnel.tar.gz`（约 18MB）。
2. 路由器 Web 管理页 → 软件中心 → 本地安装 → 选择该包。
3. 安装后在「Cloudflare Tunnel」页面启用插件，粘贴 Cloudflare Zero Trust 的隧道 Token，点「保存并应用」。
4. 页面连通性徽标显示 `HEALTHY`，或 Cloudflare 面板隧道状态显示 HEALTHY，即配置成功。
5. 看门狗自动驻留（cron 每 2 分钟），隧道中断后自动恢复；日志自动轮转，无需人工干预。

> 安装前确认 JFFS 有足够空间：内置二进制约 37MB，压缩包约 18MB。本插件不写入 `/opt`，不调用 `opkg`。

### Cloudflare 面板配置

1. <https://one.dash.cloudflare.com/> → **Networks → Tunnels → Create a tunnel**。
2. 类型选 **Cloudflared**（Remotely managed），命名如 `rax50`。
3. 复制 Token（`eyJ...`），粘贴到插件 Web 页。
4. 隧道 → **Public Hostname** 添加路由，例如 `router.你的域名 -> HTTP 192.168.50.1:80`。
5. （可选）**Access → Applications** 增加邮件 OTP 认证。

### 命令行控制

```sh
/koolshare/scripts/cloudflaretunnel.sh start|stop|restart|status|health|check|log 100|config|version
```

- `health`：输出隧道连通性（HEALTHY / CONNECTING / ERROR / UNKNOWN / DOWN）。
- `check`：执行一次看门狗检查（供 cron 调用，异常自动重启，同时轮转日志）。
- `status`：含 `TUNNEL=`、`VERSION=` 字段，便于脚本化监控。

详细配置与排错见 [plugin/README.md](plugin/README.md)。各版本的具体变更见 [Releases](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases)。

## 说明

插件按 ASUSGO/koolshare softcenter 通用规范实现（`/koolshare` 路径 + dbus 配置）。不同固件的 cgi 接口可能略有差异，如遇 Web 页按钮无反应，请按实际固件调整 asp 中的接口地址。
