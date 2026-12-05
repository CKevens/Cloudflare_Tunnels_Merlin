# Cloudflare Tunnel 插件（ASUSGO / koolshare softcenter 版 · 独立版）

面向 **NETGEAR RAX50（Asuswrt-Merlin 386.7_2，带 ASUSGO 软件中心）** 的 Cloudflare Tunnel 内网穿透插件。

**完全独立，无需 Entware / opkg**：插件包内置匹配 RAX50（博通 BCM6755，armv7l 32 位）的 `cloudflared` 静态二进制，安装即用。通过 Token 远程管理隧道，把局域网服务安全暴露到公网，无需公网 IP。

## 致谢

- **Cloudflare**：开源 `cloudflared` 与 Zero Trust Tunnels 服务。
- **ASUSGO / KoolCenter（koolshare）社区**：软件中心框架与插件规范。
- **Asuswrt-Merlin 项目**：稳定、可扩展的固件基础。
- 感谢所有反馈问题、参与测试的使用者。

---

## 一、功能特性

- **开箱即用**：内置 armv7l 静态二进制，不写 `/opt`、不调用 `opkg`。
- **凭证安全**：Token 写入 600 权限凭证文件，经 `--token-file` 传递，不进入进程命令行（避免被 `ps` 窃取）；Web 配置回显转义、请求带 CSRF 缓解。需 cloudflared ≥ 2025.4.0（内置版本已满足）。
- **断线自愈**：看门狗 cron 每 2 分钟执行 `check`，进程退出或隧道持续不健康时自动重启（带 5 分钟冷却）；`is_running` 校验进程名防 PID 复用误判。
- **隧道健康检测**：Web 页与健康命令显示 `HEALTHY` / `CONNECTING` / `ERROR` / `DOWN`。
- **空间保护**：日志默认上限 2MB（保留尾部 500 行），`start` 与每次 `check` 都轮转，长期健康不重启也不会无限增长。
- **稳健启动与升级**：等待系统时间/网络就绪后再启动；覆盖安装保留 dbus 中已保存的 Token 与开关。
- **仅远程 Token 模式**：本插件只实现 remotely-managed tunnel，不提供本地 config.yml 模式。

---

## 二、目录结构（softcenter 标准）

```
cloudflaretunnel/                         # 安装包内一级目录
├── .valid                                # 平台标记（hnd）
├── config.json                           # 插件元数据
├── config.json.js                        # 软件中心元数据
├── install.sh                            # 安装/卸载入口（软件中心调用，参数 1/0）
├── uninstall.sh                          # 独立卸载入口
├── bin/
│   └── cloudflared-linux-arm             # 内置 armv7l 静态二进制（约 37MB）
├── scripts/
│   └── cloudflaretunnel.sh               # 后台服务与控制脚本
├── webs/
│   └── Module_cloudflaretunnel.asp       # Web 管理页面
├── init.d/
│   └── S99cloudflaretunnel.sh            # 开机自启钩子
├── res/                                  # 图标 / CSS / JS
└── README.md
```

安装到路由器后的落点：

| 源 | 目标路径 | 说明 |
|----|----------|------|
| `bin/cloudflared-linux-arm` | `/koolshare/bin/cloudflared` | 内置二进制（chmod 755） |
| `scripts/cloudflaretunnel.sh` | `/koolshare/scripts/cloudflaretunnel.sh` | 控制脚本 |
| `webs/Module_cloudflaretunnel.asp` | `/koolshare/webs/Module_cloudflaretunnel.asp` | Web 页面 |
| `init.d/S99cloudflaretunnel.sh` | `/koolshare/init.d/S99cloudflaretunnel.sh` | 开机自启 |
| `res/*` | `/koolshare/res/*` | 图标与静态资源 |
| — | `/koolshare/configs/cloudflaretunnel.conf` | 配置（权限 600） |
| — | `/koolshare/configs/cloudflaretunnel.token` | Token 凭证文件（权限 600，停止/卸载时清理） |
| — | `/koolshare/logs/cloudflared.log` | 运行日志（超过 2MB 自动轮转保留尾部） |
| — | `/var/run/cloudflaretunnel.pid` | PID 文件 |
| — | `/var/spool/cron/crontabs/root` | 看门狗任务（带 `# cloudflaretunnel-watchdog` 标记，卸载时清除） |
| — | `/tmp/cloudflaretunnel.health` / `.lastrestart` | 健康计数与重启退避时间戳（卸载时清除） |

---

## 三、工作原理

```
公网用户 --HTTPS--> Cloudflare Edge ===隧道===> cloudflared @ RAX50 --> LAN 服务
```

1. 在 Cloudflare Zero Trust 创建 **Remotely-managed tunnel**，拿到 Token。
2. 插件把 Token 写入 600 权限凭证文件，用内置二进制执行 `cloudflared tunnel --no-autoupdate run --token-file <file>`，主动连到边缘建立出站隧道。
3. 面板配置 Public Hostname（如 `nas.example.com -> http://192.168.50.10:5000`）。
4. 软件中心 Web 页负责启停与状态；配置存于 dbus。
5. 开机脚本等待时间/网络就绪后启动，并安装看门狗 cron；运行中每 2 分钟自检，异常自动恢复。

---

## 四、前置条件

1. RAX50 已刷带 **ASUSGO 软件中心** 的梅林 386.7_2 固件。
2. JFFS 分区有足够空间：内置二进制约 37MB（tar.gz 压缩后约 18MB）。
3. 有 Cloudflare 账号与已接入的域名。

---

## 五、Cloudflare 面板配置

1. <https://one.dash.cloudflare.com/> → **Networks → Tunnels → Create a tunnel**。
2. 类型选 **Cloudflared**（Remotely managed），命名如 `rax50`。
3. 复制 Token（`eyJ...`）。
4. 隧道 → **Public Hostname** 添加路由：
   - Subdomain: `router`；Domain: 你的域名；Service: `HTTP` → `192.168.50.1:80`
5. （可选）**Access → Applications** 加邮件 OTP 认证。

---

## 六、安装与使用

### 方式 A：通过软件中心（推荐）

从 [Releases](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases) 下载 `cloudflaretunnel.tar.gz`，在软件中心选择本地安装；安装器 `install.sh` 会被调用（传参 `1`）。

### 方式 B：手动安装

```sh
scp -r cloudflaretunnel admin@192.168.50.1:/tmp/
ssh admin@192.168.50.1
cd /tmp/cloudflaretunnel
chmod +x install.sh scripts/cloudflaretunnel.sh init.d/S99cloudflaretunnel.sh bin/cloudflared-linux-arm
./install.sh 1
```

初始化后，在 Web 管理页（软件中心 → Cloudflare Tunnel）中：

- 打开插件开关；粘贴 Token；点“保存并应用”，确认重启即生效；
- 在“运行状态”查看连通性徽标：`HEALTHY`（已连通）、`CONNECTING`（连接中）、`DOWN`（未运行）。

### 命令行控制

```sh
/koolshare/scripts/cloudflaretunnel.sh start|stop|restart|status|health|check|log 100|config|version
```

- `health`：输出隧道连通性（HEALTHY / CONNECTING / ERROR / UNKNOWN / DOWN）。
- `check`：执行一次看门狗检查（供 cron 调用；进程异常或隧道持续不健康时自动重启，带冷却；同时执行日志轮转）。
- `status`：含 `TUNNEL=`、`VERSION=` 字段，便于脚本化监控。

---

## 七、配置存储

用户配置以 dbus 为主（Web 页写入），文件 `/koolshare/configs/cloudflaretunnel.conf` 为辅：

| dbus key | 含义 |
|----------|------|
| `cloudflaretunnel_enable` | 总开关/自启 0/1 |
| `cloudflaretunnel_token` | 远程隧道 Token（敏感） |
| `cloudflaretunnel_loglevel` | 日志级别 |
| `cloudflaretunnel_extra` | 附加参数 |

可选运行参数（写入 `/koolshare/configs/cloudflaretunnel.conf` 覆盖默认值）：
`LOG_MAX_KB`（日志轮转阈值，默认 2048）、`UNHEALTHY_RESTART_MIN`（连续不健康检查次数阈值，默认 5）、`RESTART_COOLDOWN_SEC`（自动重启冷却秒数，默认 300）。

---

## 八、排错

- 面板不健康：先看 `status` 的 `TUNNEL=` 字段，再看 `health` 与 `log 100`；常见原因 Token 错、时间不同步、DNS 被劫持。
- 自动重启过于频繁：调大 `RESTART_COOLDOWN_SEC`，或检查是否 Token 失效导致隧道反复 `ERROR`。
- 看门狗未生效：确认 cron 中存在带 `# cloudflaretunnel-watchdog` 标记的任务（`crontab -l`），且 cron 守护进程在运行；部分固件 cron 路径不同需调整 `CRON_FILE`。
- 二进制无法执行：`ls -l /koolshare/bin/cloudflared`，确认权限为 755；确认是 32 位 ARM（若机器实际为 arm64，需换 arm64 二进制）。
- 空间不足：内置二进制约 37MB，日志已限制轮转（默认 2MB，启动与看门狗自检都会检查）；若 JFFS 仍不够，需清理或其他方案。
- Web 页按钮无反应：不同 ASUSGO 固件的 cgi 接口可能不同；如仍失败按实际固件调整 asp 中的 ajax URL。

---

各版本的具体变更记录见 [GitHub Releases](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases)。
