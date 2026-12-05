# Cloudflare Tunnel 插件（ASUSGO / KoolCenter softcenter · hnd 版）

面向 **NETGEAR RAX50（Asuswrt-Merlin 386.7_2，带 ASUSGO 软件中心）** 的 Cloudflare Tunnel 内网穿透插件。

完全独立，无需 Entware / opkg：内置 armv7l 静态 `cloudflared`，安装即用。通过 Token 远程管理隧道，把局域网服务安全暴露到公网，无需公网 IP。

## 致谢

- **Cloudflare**：开源 `cloudflared` 与 Zero Trust Tunnels 服务。
- **ASUSGO / KoolCenter（koolshare）社区**：软件中心框架与插件规范。
- **Asuswrt-Merlin 项目**：稳定、可扩展的固件基础。

---

## 一、功能特性

- **官方包形态**：遵循 ASUSGO softcenter 规范——`/_api/` 前后端通信、`<module>_config.sh` 服务脚本、dbus 单一配置源、`/_temp/` 日志读取、`/tmp/upload/` 日志落盘、S98 软链自启。
- **开箱即用**：内置 armv7l 静态二进制，不写 `/opt`、不调用 `opkg`。
- **凭证安全**：Token 写入 600 权限文件，经 `--token-file` 传递，不进入进程命令行（避免被 `ps` 窃取）。
- **断线自愈**：看门狗 cron 每 2 分钟执行 `check`，进程退出或隧道持续不健康时自动重启（带 5 分钟冷却）；`is_running` 校验进程名防 PID 复用误判。
- **隧道健康检测**：Web 页展示 `HEALTHY` / `CONNECTING` / `ERROR` / `DOWN` 徽标。
- **状态通知**：按 rogsoft 官方 sender 范式实现——独立的 `cloudflaretunnel_sender.sh` 作为公共发送模块，被 `cloudflaretunnel_config.sh` source 调用，用 `msg_type` 区分事件（`tunnelONLINE` / `tunnelOFFLINE` / `tunnelERROR` / `tunnelUNKNOWN` / `tunnelCONNECTING`，测试为 `manuINFO`），成功/失败用 `logger` 记录。仅对接自建 **cloudflare-notify** 单平台：填 `SEND_TOKEN`，插件自动发往 `ntfy.588816.xyz/send`，Token 首尾空白自动清理、401 时日志打印脱敏值供核对。上线 / 离线 / 未知 / 异常 / 连接中按状态翻转推送一次，不刷屏。裸 `curl` 直发（零前置探测），HTTP 2xx + 响应体 `ok:true` 双重校验，杜绝“假成功”。提供“测试通知”按钮。留空则不推送。
- **空间保护**：日志默认上限 2MB（保留尾部 500 行），`start` 与每次 `check` 都轮转。
- **仅远程 Token 模式**：只实现 remotely-managed tunnel。

---

## 二、包结构（官方形态）

```
cloudflaretunnel/                          # 一级目录名 = 插件名 = 包名
├── .valid                                 # 平台标记（hnd）
├── version                                # 纯文本版本号
├── config.json.js                         # 软件中心元数据
├── install.sh                             # 安装入口（base.sh / platform_test）
├── uninstall.sh                           # 卸载入口
├── webs/
│   └── Module_cloudflaretunnel.asp        # Web 管理页面
├── scripts/
│   └── cloudflaretunnel_config.sh         # 服务/控制脚本
├── res/
│   └── icon-cloudflaretunnel.png          # 菜单图标
└── bin/
    └── cloudflared-linux-arm              # 内置 armv7l 静态二进制
```

安装到路由器后的落点：

| 源 | 目标路径 | 说明 |
|----|----------|------|
| `bin/cloudflared-linux-arm` | `/koolshare/bin/cloudflared` | 内置二进制（chmod 755） |
| `scripts/cloudflaretunnel_config.sh` | `/koolshare/scripts/cloudflaretunnel_config.sh` | 服务/控制脚本 |
| `webs/Module_cloudflaretunnel.asp` | `/koolshare/webs/Module_cloudflaretunnel.asp` | Web 页面 |
| `res/*` | `/koolshare/res/*` | 图标 |
| — | `/koolshare/init.d/S98cloudflaretunnel.sh` | 软链指向 config.sh |
| — | `/tmp/upload/cloudflaretunnel_log.txt` | 运行日志（页面经 `/_temp/` 读取） |
| — | `/tmp/cloudflaretunnel.token` | Token 凭证文件（600，停止/卸载时清理） |
| — | `/tmp/cloudflaretunnel.pid` | PID 文件 |

> 所有用户配置仅存于 dbus，不写 conf 文件。

---

## 三、工作原理

```
公网用户 --HTTPS--> Cloudflare Edge ===隧道===> cloudflared @ RAX50 --> LAN 服务
```

1. 在 Cloudflare Zero Trust 创建 **Remotely-managed tunnel**，拿到 Token。
2. 插件把 Token 写入 600 权限文件，用内置二进制执行 `cloudflared tunnel --loglevel info --no-autoupdate run --token-file <file>`，主动连到边缘建立出站隧道。
3. 面板配置 Public Hostname（如 `nas.example.com -> http://192.168.50.10:5000`）。
4. Web 页经 `GET /_api/cloudflaretunnel` 读配置、`POST /_api/` 写配置并触发脚本；状态写入 dbus 后由页面读取。
5. 开机 S98 软链等待时间/网络就绪后启动并注册看门狗 cron；运行中每 2 分钟自检，异常自动恢复。

---

## 四、前置条件

1. RAX50 已刷带 **ASUSGO 软件中心** 的梅林 386.7_2 固件（hnd 平台）。
2. JFFS 分区有足够空间：内置二进制约 37MB（tar.gz 压缩后约 18MB）。
3. 有 Cloudflare 账号与已接入的域名。

---

## 五、Cloudflare 面板配置

1. <https://one.dash.cloudflare.com/> → **Networks → Tunnels → Create a tunnel**。
2. 类型选 **Cloudflared**（Remotely managed），命名如 `rax50`。
3. 复制 Token（`eyJ...`）。
4. 隧道 → **Public Hostname** 添加路由，如 `router.你的域名 -> HTTP 192.168.50.1:80`。
5. （可选）**Access → Applications** 加邮件 OTP 认证。

---

## 六、安装与使用

### 方式 A：通过软件中心（推荐）

从 [Releases](https://github.com/CKevens/Cloudflare_Tunnels_Merlin/releases) 下载 `cloudflaretunnel.tar.gz`，在软件中心选择本地安装。

### 方式 B：手动安装

```sh
scp cloudflaretunnel.tar.gz admin@192.168.50.1:/tmp/
ssh admin@192.168.50.1
cd /tmp && tar -xzf cloudflaretunnel.tar.gz
sh /tmp/cloudflaretunnel/install.sh
```

初始化后，在 Web 管理页（软件中心 → Cloudflare Tunnel）打开开关、粘贴 Token、点“提交”，按需“重启”使配置生效。连通性徽标：`HEALTHY`（已连通）、`CONNECTING`（连接中）、`DOWN`（未运行）。

命令行控制：

```sh
/koolshare/scripts/cloudflaretunnel_config.sh start|stop|restart|check
```

- `check`：执行一次看门狗检查（供 cron 调用）。
- 运行状态亦写入 dbus：`cloudflaretunnel_status` / `cloudflaretunnel_tunnel` / `cloudflaretunnel_last_act`。

---

## 七、配置存储

所有配置仅存 dbus（Web 页写入）：

| dbus key | 含义 |
|----------|------|
| `cloudflaretunnel_enable` | 总开关/自启 0/1 |
| `cloudflaretunnel_token` | 远程隧道 Token（敏感） |
| `cloudflaretunnel_loglevel` | 日志级别 |
| `cloudflaretunnel_extra` | 附加启动参数 |
| `cloudflaretunnel_notify_token` | cloudflare-notify 的 SEND_TOKEN（敏感，留空不推送；通知唯一配置项） |
| `cloudflaretunnel_status` | 运行状态（脚本写入） |
| `cloudflaretunnel_tunnel` | 隧道健康状态（脚本写入） |

调试参数（可选，dbus）：`cloudflaretunnel_log_maxkb`（日志轮转阈值，默认 2048）、`cloudflaretunnel_unhealthy_min`（连续不健康次数阈值，默认 5）、`cloudflaretunnel_cooldown`（重启冷却秒数，默认 300）。

---

## 八、排错

- **通知 `HTTP 401` + `invalid token`**：填的 SEND_TOKEN 不是 cloudflare-notify 线上实际密钥（常见于旧 Token 被轮换、误填隧道 Token 或首尾带空格）。日志会显示脱敏值 `前4...后4(len=N)` 供核对，不会泄露明文；确认后到 cloudflare-notify 后台取正确 SEND_TOKEN 重新填入并“提交”。
- **通知 `HTTP 000`**：路由器到 `ntfy.588816.xyz` 的 DNS / TLS / 链路不通。此时隧道本身可能仍健康（cloudflared 与 curl 走不同解析路径），请检查路由器的 DNS / 系统时间 / 到该域名的连通性。
- 面板不健康：查看连通性徽标与日志；常见原因 Token 错、时间不同步、DNS 被劫持。
- 自动重启过于频繁：调大 `cloudflaretunnel_cooldown`，或检查 Token 是否失效。
- 看门狗未生效：`cru l` 确认存在 `cloudflaretunnel_watchdog` 任务，且 cron 守护进程在运行。
- 二进制无法执行：`ls -l /koolshare/bin/cloudflared` 确认为 755；确认是 32 位 ARM。
- Web 页按钮无反应：F12 查看 `/_api/` 返回，常见是脚本漏了 `http_response` 或 dbus export 前缀写错。
