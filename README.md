# Cloudflare Tunnels for Asuswrt-Merlin (ASUSGO softcenter)

面向 **NETGEAR RAX50（Asuswrt-Merlin 386.7_2 + ASUSGO 软件中心）** 的 Cloudflare Tunnel 内网穿透插件。

**完全独立，无需 Entware / opkg**：插件包内置匹配 RAX50（博通 BCM6755，armv7l 32 位）的 `cloudflared` 静态二进制，安装即用。通过 Token 远程管理隧道，把局域网服务安全暴露到公网，无需公网 IP。

## ✨ 亮点

- **开箱即用**：内置 armv7l `cloudflared`，软件中心本地安装即完成，不写 `/opt`、不调用 `opkg`。
- **凭证安全**：隧道 Token 写入 600 权限凭证文件，经 `--token-file` 传递，不进入进程命令行（不会被 `ps` 窃取）。
- **状态通知**：对接 [Cloudflare Notify](https://github.com/CKevens/cloudflare-notify)，隧道上线 / 离线 / 异常 / 连接中按状态翻转推送，不刷屏；HTTP 状态 + 响应体双重校验送达，杜绝"假成功"；提供"测试通知"按钮。
- **稳定自愈**：看门狗每 1 分钟自检，进程掉线或确认故障时自动重启（带冷却）；健康判定区分"隧道故障"与"后端服务暂不可达"，不会因局域网服务没开就误杀隧道。
- **数据健壮**：dbus 单一配置源，前端容错解析控制字符，提交/安装即清理脏 Token，杜绝 JSON 解析崩溃。
- **完整生命周期**：开机自启、覆盖安装保留配置、停止即关开关以便卸载、返回按钮兼容多入口。

## 致谢

- **Cloudflare**：开源 `cloudflared` 与 Zero Trust Tunnels 服务，让无公网 IP 的安全穿透成为可能。
- **ASUSGO / KoolCenter（koolshare）社区**：软件中心框架、插件目录规范与离线包安装机制。
- **Asuswrt-Merlin 项目**：稳定、可扩展的路由器固件基础。
- 感谢所有反馈问题、参与测试的使用者。

## 功能特性

- **官方包形态**：遵循 ASUSGO softcenter 规范——`/_api/` 前后端通信、`<module>_config.sh` 服务脚本、dbus 单一配置源、`/_temp/` 日志读取、`/tmp/upload/` 日志落盘、S98 软链自启。
- **开箱即用**：内置 armv7l 静态二进制，不写 `/opt`、不调用 `opkg`，无外部依赖。
- **凭证安全**：Token 写入 600 权限凭证文件，通过 `--token-file` 传递，不进入进程命令行。
- **断线自愈**：看门狗（cron 每 1 分钟）检查进程与隧道状态，进程掉线或认证/边缘连接确认故障时自动重启，带冷却退避避免重启风暴；后端 origin 服务不可达不会被误判为隧道故障。
- **状态可视**：Web 页展示 `HEALTHY` / `CONNECTING` / `UNKNOWN` / `ERROR` / `DOWN` 连通性徽标与版本信息。
- **状态通知**：按 rogsoft 官方 sender 范式，独立发送模块对接 [Cloudflare Notify](https://github.com/CKevens/cloudflare-notify)。填其 SEND_TOKEN，隧道上线 / 离线 / 未知 / 异常 / 连接中按状态翻转推送，不刷屏；提供"测试通知"按钮，送达需服务端确认。
- **空间保护**：日志默认上限 2MB（保留尾部 500 行），启动与每次自检都会检查并轮转。
- **稳健启动**：进程身份校验防止 PID 复用误判；覆盖安装保留已保存的 Token、开关等配置。

## 仓库结构

源码放在本仓库；**可直接安装的插件包在 [Releases](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases) 页面下载**。

```
.
└── plugin/                               # 插件源码（官方包形态）
    ├── .valid                            # 平台标记（hnd）
    ├── version                           # 纯文本版本号
    ├── config.json                       # 插件元数据
    ├── config.json.js                    # 软件中心元数据
    ├── install.sh                        # 安装入口（base.sh / platform_test）
    ├── uninstall.sh                      # 独立卸载入口
    ├── bin/
    │   └── cloudflared-linux-arm         # 内置 armv7l 静态二进制
    ├── scripts/
    │   ├── cloudflaretunnel_config.sh    # 服务/控制脚本
    │   └── cloudflaretunnel_sender.sh    # 状态通知发送模块
    ├── webs/
    │   └── Module_cloudflaretunnel.asp   # Web 管理页面
    ├── res/
    │   └── icon-cloudflaretunnel.png     # 菜单图标
    └── README.md                         # 插件详细说明
```

## 安装与使用

1. 从 [Releases 页面](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases) 下载最新版 `cloudflaretunnel.tar.gz`（约 18MB）。
2. 路由器 Web 管理页 → 软件中心 → 本地安装 → 选择该包。
3. 安装后在「Cloudflare Tunnel」页面启用插件，粘贴 Cloudflare Zero Trust 的隧道 Token，点「提交」，按需「重启」。
4. 页面连通性徽标显示 `HEALTHY`，或 Cloudflare 面板隧道状态显示 HEALTHY，即配置成功。
5. 看门狗自动驻留（cron 每 1 分钟），隧道中断后自动恢复；日志自动轮转，无需人工干预。

> 安装前确认 JFFS 有足够空间：内置二进制约 37MB，压缩包约 18MB。本插件不写入 `/opt`，不调用 `opkg`。

### Cloudflare 面板配置

1. <https://one.dash.cloudflare.com/> → **Networks → Tunnels → Create a tunnel**。
2. 类型选 **Cloudflared**（Remotely managed），命名如 `rax50`。
3. 复制 Token（`eyJ...`），粘贴到插件 Web 页。
4. 隧道 → **Public Hostname** 添加路由，例如 `router.你的域名 -> HTTP 192.168.50.1:80`。
5. （可选）**Access → Applications** 增加邮件 OTP 认证。

### 命令行控制

```sh
/koolshare/scripts/cloudflaretunnel_config.sh start|stop|restart|check
```

- `check`：执行一次看门狗检查（供 cron 调用，进程掉线或确认故障时自动重启，同时轮转日志）。
- 运行状态写入 dbus：`cloudflaretunnel_status` / `cloudflaretunnel_tunnel` / `cloudflaretunnel_last_act`。

### 状态通知

需要状态推送时，先部署 [Cloudflare Notify](https://github.com/CKevens/cloudflare-notify) 并取得其 `SEND_TOKEN`，填入插件 Web 页的"状态通知 Token（Cloudflare Notify）"，点"测试通知"验证送达。留空则不推送。

### 排错提示

- 日志出现 `Unable to reach the origin service` / `dial tcp ... connection refused`：**不是隧道故障**，是你 Public Hostname 指向的局域网服务没开或拒绝访问；cloudflared 会自动重试，插件不会因此重启。请启动对应服务或检查面板路由。
- 通知 `invalid token` / `HTTP 000`：前者检查 SEND_TOKEN 是否正确，后者检查路由器到通知服务的 DNS / TLS / 链路。

详细配置与排错见 [plugin/README.md](plugin/README.md)。各版本的具体变更见 [Releases](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases)。

## 说明

插件按 ASUSGO/koolshare softcenter 官方规范实现（`/koolshare` 路径 + dbus 单一配置源 + `/_api/` 通信 + `/tmp/upload/` 日志 + S98 软链自启）。
