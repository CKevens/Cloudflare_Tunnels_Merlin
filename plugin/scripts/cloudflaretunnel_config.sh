#!/bin/sh
# =============================================================================
# cloudflaretunnel_config.sh - ASUSGO / KoolCenter softcenter 服务脚本
# 遵循官方包形态：dbus 单一配置源 / http_response 回调 / /_api 通信 / /tmp/upload 日志
#
# 调用约定：
#   init.d 软链或 cron：  cloudflaretunnel_config.sh {start|stop|restart|check}
#   Web UI 经 /_api/POST：软中心先写 fields 到 dbus，再执行
#                         cloudflaretunnel_config.sh <id> <flag>
#       $1 = id（原样回显给 http_response，前端据此判断完成）
#       $2 = flag：1=提交应用 2=清日志 3=启动 4=停止 5=重启 6=刷新状态
#   flag 也兼容直接放在 $1 的软中心实现。
#
# 安全：Token 不进命令行（ps 不可见），写入 root-only 文件后以 --token-file 启动。
# 稳定：进程身份校验 / 隧道健康检测 / 看门狗自愈 / 日志轮转 / 重启冷却。
# =============================================================================

source /koolshare/scripts/base.sh 2>/dev/null
alias echo_date='echo 【$(TZ=UTC-8 date -R +%Y年%m月%d日\ %X)】:'
eval $(dbus export cloudflaretunnel_)

# http_response 兜底（正常由 base.sh 提供；缺失时保证前端不卡死）
type http_response >/dev/null 2>&1 || http_response() { echo "{\"result\":\"$1\"}"; }

NAME=cloudflaretunnel
LOG_FILE=/tmp/upload/cloudflaretunnel_log.txt
CLOUDFLARED=/koolshare/bin/cloudflared
TOKEN_FILE=/tmp/cloudflaretunnel.token
PID_FILE=/tmp/cloudflaretunnel.pid
HEALTH_STATE=/tmp/cloudflaretunnel.health
RESTART_STAMP=/tmp/cloudflaretunnel.lastrestart
CRON_NAME=cloudflaretunnel_watchdog

LOG_MAX_KB=${cloudflaretunnel_log_maxkb:-2048}
UNHEALTHY_RESTART_MIN=${cloudflaretunnel_unhealthy_min:-5}
RESTART_COOLDOWN_SEC=${cloudflaretunnel_cooldown:-300}
VERSION=1.0.5

# 二进制路径自愈：历史故障中包内文件名为 cloudflared-linux-arm，而脚本引用
# /koolshare/bin/cloudflared，且文件缺执行位，导致 "内置 cloudflared 不存在或不可执行"。
# 这里在主路径不可执行时依次尝试包内旧命名、用户曾手动放置的可用二进制，
# 并对存在但缺执行位的文件自动补 chmod，确保升级/手动安装两种来源都能启动。
if [ ! -x "$CLOUDFLARED" ]; then
    for _cand in /koolshare/bin/cloudflared-linux-arm /jffs/cloudflared/cloudflared; do
        if [ -f "$_cand" ]; then
            chmod 755 "$_cand" 2>/dev/null
            if [ -x "$_cand" ]; then
                CLOUDFLARED="$_cand"
                break
            fi
        fi
    done
fi
if [ -f "$CLOUDFLARED" ] && [ ! -x "$CLOUDFLARED" ]; then
    chmod 755 "$CLOUDFLARED" 2>/dev/null
fi

dbg() { echo_date "$*" | tee -a "$LOG_FILE" >/dev/null 2>&1; }

# ---------------------------------------------------------------------------
# 通知（cloudflare-notify）：上线 / 离线推送
# 接口：GET https://ntfy.588816.xyz/send?token=...&title=...&content=...
# 传输设计（照抄 RouterHook 在同款梅林/ASUSGO 固件上的成熟做法）：
#   - RouterHook 的 routerhook_check.sh 直接用裸 `curl -s https://...` 与
#     `curl -H ... -X POST -d ... <https URL>` 推送，在本机固件上工作正常，
#     证明 curl 就在 PATH 里（/koolshare/bin），且固件 HTTPS/CA/系统时间正常。
#   - 因此这里也直接执行裸 curl，不做 command -v / [ -x ] 前置探测——
#     前几版正是被这种探测误判为“缺少客户端”，把可用的 curl 排除了。
#   - 不加 -k / --no-check-certificate：固件 curl 证书正常；且这两个参数
#     busybox wget 不支持，会直接报 unrecognized option 退出。
#   - 用 https：http 会被 Cloudflare 301 跳到 https，busybox wget 不跟随。
#   - 失败时把每个候选的 stderr 首行与 PATH 写入日志，便于一次定位。
#   cloudflare-notify 的推送渠道（企微/钉钉/飞书/Bark 等）在其网页后台配置，
#   插件只把消息发到 /send，由服务端分发，插件不关心渠道。
# 去重：上次推送的连接状态写入 /tmp，仅在状态翻转时通知，避免看门狗刷屏。
# ---------------------------------------------------------------------------
NOTIFY_URL="https://ntfy.588816.xyz/send"
NOTIFY_STATE=/tmp/${NAME}.notify_state
NOTIFY_SOURCE="${NAME}"

# 纯 shell URL 编码：逐字节转 %XX（od 是 busybox 标配，无需 python/perl）
urlencode() {
    printf '%s' "$1" | od -An -tx1 -v | tr -d ' \n' | sed 's/../%&/g'
}

# 用 HTTP 客户端请求 URL。$1=完整 URL。成功返回 0，失败返回 1。
# 诊断写入 _http_diag，供 send_notify 输出。关键：直接执行，不前置探测。
http_get() {
    _url="$1"
    _http_diag=""
    _errfile="/tmp/${NAME}.http_err.$$"

    # 1) curl：裸命令，靠 PATH 查找，与 RouterHook 完全一致
    : > "$_errfile" 2>/dev/null
    curl -s -m 15 -o /dev/null "$_url" 2>>"$_errfile"
    if [ $? -eq 0 ]; then
        _http_diag="OK via curl"
        rm -f "$_errfile"; return 0
    fi
    _cerr=$(sed -n '1p' "$_errfile" 2>/dev/null | tr -d '\r')
    _http_diag="curl失败[${_cerr:-无错误信息}]"

    # 2) wget：裸命令（部分固件 curl 不可用时的兜底）
    : > "$_errfile" 2>/dev/null
    wget -q -O /dev/null "$_url" 2>>"$_errfile"
    if [ $? -eq 0 ]; then
        _http_diag="OK via wget"
        rm -f "$_errfile"; return 0
    fi
    _werr=$(sed -n '1p' "$_errfile" 2>/dev/null | tr -d '\r')
    _http_diag="${_http_diag}; wget失败[${_werr:-无错误信息}]"

    # 3) busybox wget：注意不带 --no-check-certificate（busybox 不支持该参数）
    : > "$_errfile" 2>/dev/null
    busybox wget -q -O /dev/null "$_url" 2>>"$_errfile"
    if [ $? -eq 0 ]; then
        _http_diag="OK via busybox wget"
        rm -f "$_errfile"; return 0
    fi
    _berr=$(sed -n '1p' "$_errfile" 2>/dev/null | tr -d '\r')
    _http_diag="${_http_diag}; busybox wget失败[${_berr:-无错误信息}]"

    _http_diag="${_http_diag}; PATH=$PATH"
    rm -f "$_errfile"
    return 1
}

send_notify() {
    _title="$1"
    _body="$2"
    [ -n "$cloudflaretunnel_notify_token" ] || return 0

    # 编码后的 URL 含 token，会出现在客户端命令行（短暂、仅推送瞬间）。
    _q="token=$(urlencode "$cloudflaretunnel_notify_token")"
    _q="${_q}&title=$(urlencode "$_title")"
    _q="${_q}&content=$(urlencode "$_body")"
    _q="${_q}&source=$(urlencode "$NOTIFY_SOURCE")"
    http_get "${NOTIFY_URL}?${_q}" && return 0

    dbg "通知发送失败：$_http_diag"
    return 1
}

# 连接状态翻转时推送：ONLINE=隧道健康，OFFLINE=进程掉线/隧道异常
notify_on_state() {
    [ -n "$cloudflaretunnel_notify_token" ] || return 0
    _prev=$(cat "$NOTIFY_STATE" 2>/dev/null)
    case "$1" in
        ONLINE)
            [ "$_prev" = "ONLINE" ] && return 0
            echo ONLINE > "$NOTIFY_STATE"
            send_notify "Cloudflare Tunnel 已上线" "隧道连接已恢复（HEALTHY），时间 $(date '+%F %T')。"
            dbg "通知：隧道上线"
            ;;
        OFFLINE)
            [ "$_prev" = "OFFLINE" ] && return 0
            echo OFFLINE > "$NOTIFY_STATE"
            # 首次运行（无历史状态）只初始化，不推送“离线”，避免刚安装就误报
            [ -z "$_prev" ] && return 0
            send_notify "Cloudflare Tunnel 已离线" "隧道断开或进程异常，请检查日志，时间 $(date '+%F %T')。"
            dbg "通知：隧道离线"
            ;;
    esac
    return 0
}

# 把运行状态同步进 dbus，前端 GET /_api/cloudflaretunnel 即可一次拿全
set_state() {
    dbus set cloudflaretunnel_status="$1" 2>/dev/null
    dbus set cloudflaretunnel_tunnel="$2" 2>/dev/null
    dbus set cloudflaretunnel_pid="$3" 2>/dev/null
    dbus set cloudflaretunnel_last_act="$(date '+%F %T') $4" 2>/dev/null
}

# 进程存活 + 身份校验：PID 文件 + kill -0 + /proc/<pid>/comm 名称匹配，规避 PID 复用误判
is_running() {
    [ -f "$PID_FILE" ] || return 1
    _pid=$(cat "$PID_FILE" 2>/dev/null)
    [ -n "$_pid" ] || return 1
    kill -0 "$_pid" 2>/dev/null || return 1
    if [ -r "/proc/$_pid/comm" ]; then
        _comm=$(cat "/proc/$_pid/comm" 2>/dev/null)
        case "$_comm" in
            cloudflared*) : ;;
            *) return 1 ;;
        esac
    fi
    return 0
}

# 隧道连通性启发式检测（读取最近日志的 logfmt 关键字）
health() {
    if ! is_running; then echo "DOWN"; return; fi
    [ -f "$LOG_FILE" ] || { echo "UNKNOWN"; return; }
    _recent=$(tail -n 80 "$LOG_FILE" 2>/dev/null)
    [ -z "$_recent" ] && { echo "UNKNOWN"; return; }
    if echo "$_recent" | grep -qiE 'fatal|authentication failed|failed to dial|invalid.*token|unauthorized'; then
        echo "ERROR"
    elif echo "$_recent" | grep -qi 'Registered tunnel connection'; then
        echo "HEALTHY"
    elif echo "$_recent" | grep -qi 'Authentication successful'; then
        echo "CONNECTING"
    else
        echo "UNKNOWN"
    fi
}

# 日志轮转：超过阈值保留尾部 500 行，避免 /tmp 内存盘被写满
rotate_log() {
    [ -f "$LOG_FILE" ] || return 0
    _kb=$(du -k "$LOG_FILE" 2>/dev/null | awk '{print $1}')
    if [ -n "$_kb" ] && [ "$_kb" -gt "$LOG_MAX_KB" ] 2>/dev/null; then
        _tmp="${LOG_FILE}.rot.$$"
        tail -n 500 "$LOG_FILE" > "$_tmp" 2>/dev/null && {
            mv "$_tmp" "$LOG_FILE" 2>/dev/null && dbg "日志已轮转（>${LOG_MAX_KB}KB）"
        }
        rm -f "$_tmp"
    fi
    return 0
}

# Token 写入 root-only 文件，不回显、不进入进程命令行
write_token_file() {
    umask 077
    printf '%s' "$cloudflaretunnel_token" > "$TOKEN_FILE"
    chmod 600 "$TOKEN_FILE" 2>/dev/null
}

start_it() {
    if [ "$cloudflaretunnel_enable" != "1" ]; then
        dbg "插件处于关闭状态，跳过启动"
        set_state "STOPPED" "OFF" "" "未启用"
        return 0
    fi
    [ -x "$CLOUDFLARED" ] || { dbg "错误：cloudflared 不存在或不可执行（路径：$CLOUDFLARED）"; set_state "STOPPED" "ERROR" "" "缺少二进制"; return 1; }
    if is_running; then
        dbg "已在运行（PID $(cat "$PID_FILE")）"
        set_state "RUNNING" "$(health)" "$(cat "$PID_FILE")" "已在运行"
        return 0
    fi

    mkdir -p "$(dirname "$LOG_FILE")"
    rotate_log

    [ -n "$cloudflaretunnel_token" ] || { dbg "错误：Token 为空，请在 Web 页面填写"; set_state "STOPPED" "ERROR" "" "Token 为空"; return 1; }
    write_token_file || { dbg "错误：无法写入 Token 文件"; set_state "STOPPED" "ERROR" "" "Token 文件写入失败"; return 1; }

    set -- tunnel --loglevel "${cloudflaretunnel_loglevel:-info}" --no-autoupdate
    set -- "$@" run --token-file "$TOKEN_FILE"

    if [ -n "$cloudflaretunnel_extra" ]; then
        set -f
        for _x in $cloudflaretunnel_extra; do set -- "$@" "$_x"; done
        set +f
    fi

    nohup "$CLOUDFLARED" "$@" >> "$LOG_FILE" 2>&1 &
    echo $! > "$PID_FILE"
    date +%s > "$RESTART_STAMP" 2>/dev/null
    rm -f "$HEALTH_STATE"
    sleep 3
    if is_running; then
        dbg "已启动 cloudflared（PID $(cat "$PID_FILE")）"
        # 注册看门狗（cru 为梅林标准命令；先删后加保证幂等）
        cru d "$CRON_NAME" 2>/dev/null
        cru a "$CRON_NAME" "*/2 * * * * /koolshare/scripts/${NAME}_config.sh check >/dev/null 2>&1" 2>/dev/null
        set_state "RUNNING" "$(health)" "$(cat "$PID_FILE")" "已启动"
    else
        dbg "错误：cloudflared 启动后立即退出，最近日志："
        tail -n 20 "$LOG_FILE" 2>/dev/null | tee -a "$LOG_FILE" >/dev/null 2>&1
        rm -f "$PID_FILE" "$TOKEN_FILE"
        set_state "STOPPED" "ERROR" "" "启动失败"
        return 1
    fi
}

stop_it() {
    if is_running; then
        _pid=$(cat "$PID_FILE")
        dbg "正在停止 cloudflared（PID $_pid）"
        kill "$_pid" 2>/dev/null
        sleep 2
        kill -9 "$_pid" 2>/dev/null
    fi
    rm -f "$PID_FILE" "$TOKEN_FILE" "$HEALTH_STATE"
    cru d "$CRON_NAME" 2>/dev/null
    set_state "STOPPED" "OFF" "" "已停止"
    # 主动停止：把通知状态标记为 OFFLINE（已初始化），但不推送——用户主动操作无需打扰
    echo OFFLINE > "$NOTIFY_STATE"
    dbg "已停止"
}

restart_it() { stop_it; sleep 1; start_it; }

# 重启冷却：距上次启动不足 N 秒拒绝自动重启，避免重启风暴
cooldown_ok() {
    _now=$(date +%s 2>/dev/null)
    _last=$(cat "$RESTART_STAMP" 2>/dev/null)
    [ -z "$_now" ] && return 0
    case "$_last" in ''|*[!0-9]*) return 0 ;; esac
    _diff=$((_now - _last))
    [ "$_diff" -ge "$RESTART_COOLDOWN_SEC" ]
}

# 看门狗单次检查（cron 每 2 分钟调用，幂等）
watchdog_check() {
    rotate_log
    if [ "$cloudflaretunnel_enable" != "1" ]; then
        set_state "STOPPED" "OFF" "" "未启用"
        return 0
    fi
    if ! is_running; then
        # 仅在状态文件已初始化（曾上线过）时推送离线，避免刚安装就误报
        [ -f "$NOTIFY_STATE" ] && notify_on_state OFFLINE
        if cooldown_ok; then
            dbg "看门狗：进程不存在，重新拉起"
            start_it
        else
            dbg "看门狗：进程不存在，但处于重启冷却期，跳过"
            set_state "STOPPED" "DOWN" "" "冷却中"
        fi
        return 0
    fi

    _h=$(health)
    set_state "RUNNING" "$_h" "$(cat "$PID_FILE")" "运行中"
    case "$_h" in
        HEALTHY)
            rm -f "$HEALTH_STATE"
            notify_on_state ONLINE
            ;;
        DOWN)
            :   # is_running 已确认进程存在，属瞬时竞态
            ;;
        *)
            notify_on_state OFFLINE
            _bad=$(cat "$HEALTH_STATE" 2>/dev/null)
            case "$_bad" in ''|*[!0-9]*) _bad=0 ;; esac
            _bad=$((_bad + 1))
            echo "$_bad" > "$HEALTH_STATE"
            if [ "$_bad" -ge "$UNHEALTHY_RESTART_MIN" ] && cooldown_ok; then
                dbg "看门狗：隧道 $_h 连续 $_bad 次异常，重启"
                restart_it
                rm -f "$HEALTH_STATE"
            else
                dbg "看门狗：隧道 $_h（$_bad/$UNHEALTHY_RESTART_MIN）"
            fi
            ;;
    esac
    return 0
}

# ---------------------------------------------------------------------------
# 参数分发
# ---------------------------------------------------------------------------
_id="$1"
_flag="$2"

# init.d 软链 / cron 直接调用（无 id，动作词在 $1）
case "$_id" in
    start)   [ "$cloudflaretunnel_enable" = "1" ] && start_it; exit 0 ;;
    stop)    stop_it; exit 0 ;;
    restart) restart_it; exit 0 ;;
    check)   watchdog_check >/dev/null 2>&1; exit 0 ;;
esac

# 兼容把 flag 直接放在 $1 的软中心实现
case "$_flag" in
    1|2|3|4|5|6) : ;;
    *)
        case "$_id" in
            1|2|3|4|5|6) _flag="$_id"; _id="0" ;;
        esac
        ;;
esac

case "$_flag" in
    1)  # 提交：配置已由软中心写入 dbus，按开关应用
        http_response "$_id"
        if [ "$cloudflaretunnel_enable" = "1" ]; then
            dbg "===== Web 提交：应用配置并重启 ====="
            restart_it
        else
            stop_it
        fi
        ;;
    2)  # 清除日志
        : > "$LOG_FILE" 2>/dev/null
        dbg "日志已清除"
        http_response "$_id"
        ;;
    3)  # 启动：显式打开开关，否则 enable=0 时 start_it 会直接跳过
        http_response "$_id"
        dbus set cloudflaretunnel_enable=1 2>/dev/null
        cloudflaretunnel_enable=1
        start_it
        ;;
    4)  # 停止：必须同步把开关置 0。软件中心卸载前置检查只读 dbus 的
        #       cloudflaretunnel_enable（ks_app_install.sh: ENABLED=$(dbus get xxx_enable)），
        #       不看进程是否存在。若只杀进程不关开关，用户点“停止”后依然无法卸载。
        http_response "$_id"
        dbus set cloudflaretunnel_enable=0 2>/dev/null
        cloudflaretunnel_enable=0
        stop_it
        ;;
    5)  # 重启：隐式保持启用状态
        http_response "$_id"
        dbus set cloudflaretunnel_enable=1 2>/dev/null
        cloudflaretunnel_enable=1
        restart_it
        ;;
    6)  # 刷新状态：仅同步 dbus 状态，不启停
        if is_running; then
            set_state "RUNNING" "$(health)" "$(cat "$PID_FILE")" "运行中"
        else
            set_state "STOPPED" "$( [ "$cloudflaretunnel_enable" = "1" ] && echo DOWN || echo OFF )" "" "未运行"
        fi
        http_response "$_id"
        ;;
    7)  # 测试通知：立即推送一条测试消息
        http_response "$_id"
        if [ -z "$cloudflaretunnel_notify_token" ]; then
            dbg "测试通知失败：未填写通知 Token"
        elif send_notify "Cloudflare Tunnel 测试消息" "如果你收到这条消息，说明通知配置正确。时间 $(date '+%F %T')。"; then
            dbg "测试通知已发送"
        else
            dbg "测试通知发送失败：请检查 Token / 网络（上方“通知发送失败”行含详细诊断）"
        fi
        ;;
    *)  # 兜底：任何情况都回调，避免前端等待
        http_response "$_id"
        ;;
esac

exit 0
