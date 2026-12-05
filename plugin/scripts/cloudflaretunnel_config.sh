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
# 状态通知公共发送模块（rogsoft 官方 sender 范式：被 source 调用）
source /koolshare/scripts/cloudflaretunnel_sender.sh 2>/dev/null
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
REGISTERED_FLAG=/tmp/cloudflaretunnel.registered   # 隧道曾成功注册的持久标记（不随日志滚动丢失）
RESTART_STAMP=/tmp/cloudflaretunnel.lastrestart
CRON_NAME=cloudflaretunnel_watchdog

LOG_MAX_KB=${cloudflaretunnel_log_maxkb:-2048}
UNHEALTHY_RESTART_MIN=${cloudflaretunnel_unhealthy_min:-5}
RESTART_COOLDOWN_SEC=${cloudflaretunnel_cooldown:-300}
VERSION=1.0.2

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
# 状态通知（上线 / 离线 / 异常）——发送实现在 cloudflaretunnel_sender.sh
# 这里只负责：状态翻转判定 + 组装消息 + 调用 sender。单通知平台。
# ---------------------------------------------------------------------------
NOTIFY_STATE=/tmp/${NAME}.notify_state

# 是否配置了通知（只认 SEND_TOKEN）
_notify_configured() { ct_notify_configured; }

# 状态翻转时推送一次。msg_type 对齐官方命名，便于服务端/日志识别事件类型。
notify_on_state() {
    _notify_configured || return 0
    _state="$1"
    _prev=$(cat "$NOTIFY_STATE" 2>/dev/null)
    [ "$_prev" = "$_state" ] && return 0
    echo "$_state" > "$NOTIFY_STATE"
    _ts="$(date '+%F %T')"
    case "$_state" in
        ONLINE)     _mt=tunnelONLINE;    _t='Cloudflare Tunnel 已上线';     _c="隧道连接已恢复（HEALTHY），时间 $_ts。" ;;
        OFFLINE)    _mt=tunnelOFFLINE;   _t='Cloudflare Tunnel 已离线';     _c="隧道断开或进程异常，请检查日志，时间 $_ts。" ;;
        UNKNOWN)    _mt=tunnelUNKNOWN;   _t='Cloudflare Tunnel 状态待确认';   _c="进程在运行，暂时未从日志确认隧道注册（可能刚启动或后端服务暂不可达），隧道未重启、会自动恢复，时间 $_ts。" ;;
        ERROR)      _mt=tunnelERROR;     _t='Cloudflare Tunnel 认证/运行异常'; _c="日志检测到认证失败或连接错误（ERROR），请检查隧道 Token，时间 $_ts。" ;;
        CONNECTING) _mt=tunnelCONNECTING; _t='Cloudflare Tunnel 正在连接';  _c="隧道认证成功，正在建立连接（CONNECTING），时间 $_ts。" ;;
        *) return 0 ;;
    esac
    if cloudflaretunnel_send_msg "$_mt" "$_t" "$_c"; then
        dbg "通知已送达（$_mt）：$_t"
    else
        dbg "通知失败（$_mt）：$_ct_last_diag"
    fi
    return 0
}

# 测试通知：manuINFO（对齐官方手动推送事件名）
test_notify() {
    if ! _notify_configured; then
        dbg '测试通知失败：请先填写通知平台的 SEND_TOKEN 并“提交”'
        return 1
    fi
    if cloudflaretunnel_send_msg manuINFO 'Cloudflare Tunnel 测试消息' "如果你收到这条消息，说明通知配置正确。时间 $(date '+%F %T')。"; then
        dbg '测试通知成功：服务端已确认接收（'$_ct_last_diag'），请查看通知平台收件箱'
        return 0
    fi
    dbg "测试通知失败：$_ct_last_diag"
    return 1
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

# 隧道连通性检测（v1.0.2 重构）
#
# 核心原则：区分「隧道本身是否连通」与「后端 origin 服务是否可达」——
#   * 隧道连通 = cloudflared 到 Cloudflare 边缘的连接，由 "Registered tunnel connection" 证明。
#   * 后端不可达 = "Unable to reach the origin service" / "connection refused" / "dial tcp ..."。
#     这是用户自己局域网服务（如 192.168.50.1:4200）没开或拒绝，cloudflared 会自动重试，
#     与隧道健康无关。旧版把这类 ERR 刷屏后 "Registered" 被挤出 tail 窗口 → 误判 UNKNOWN →
#     看门狗累积后重启健康隧道，造成「一会断一会连」的假象。本版彻底修正。
#
# 实现要点：
#   1. 只用 cloudflared 的 logfmt 行（形如 2026-12-05T12:40:47Z INF ...），过滤插件中文诊断行，
#      避免通知失败日志里的 "invalid token" 自我污染健康判定。
#   2. 致命错误只认「认证/令牌/边缘连接失败」，明确排除 origin 服务错误。
#   3. 曾成功注册写入持久标记 REGISTERED_FLAG，不随日志滚动/清除丢失——一旦注册过，
#      只要进程还活着且无致命错误，就判 HEALTHY（边缘重连由 cloudflared 自己负责）。
health() {
    if ! is_running; then echo "DOWN"; return; fi
    [ -f "$LOG_FILE" ] || { echo "UNKNOWN"; return; }

    # 白名单：仅保留 cloudflared 标准 logfmt 时间戳行，过滤插件【】中文诊断行
    _recent=$(grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}T' "$LOG_FILE" 2>/dev/null | tail -n 80)
    if [ -z "$_recent" ]; then
        _recent=$(grep -v '【' "$LOG_FILE" 2>/dev/null | tail -n 80)
    fi

    # 1) 致命错误（会让隧道真正不可用）：认证失败 / 令牌无效 / 未授权 / 连边缘失败。
    #    刻意不含 "failed to dial"、"connection refused"、"originService" 等——
    #    那些是后端服务错误，必须排除。
    if [ -n "$_recent" ] && echo "$_recent" | grep -qiE 'fatal|authentication failed|invalid.*token|unauthorized|could not connect to the edge'; then
        rm -f "$REGISTERED_FLAG" 2>/dev/null
        echo "ERROR"
        return
    fi

    # 2) 曾成功注册？扫描「整个日志」而非最近 80 行，找到就写持久标记。
    if [ ! -f "$REGISTERED_FLAG" ]; then
        if grep -qi 'Registered tunnel connection' "$LOG_FILE" 2>/dev/null; then
            date +%s > "$REGISTERED_FLAG" 2>/dev/null
        fi
    fi
    # 3) 已有注册标记且无致命错误 → 隧道是连通的（进程活着即可）
    [ -f "$REGISTERED_FLAG" ] && { echo "HEALTHY"; return; }

    # 4) 认证成功但尚未注册连接 → 连接中
    if [ -n "$_recent" ] && echo "$_recent" | grep -qi 'Authentication successful'; then
        echo "CONNECTING"
        return
    fi
    echo "UNKNOWN"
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
    rm -f "$HEALTH_STATE" "$REGISTERED_FLAG"
    sleep 3
    if is_running; then
        dbg "已启动 cloudflared（PID $(cat "$PID_FILE")）"
        # 注册看门狗（cru 为梅林标准命令；先删后加保证幂等）
        # 自检周期 1 分钟（cron 最小粒度），异常发现更快。
        cru d "$CRON_NAME" 2>/dev/null
        cru a "$CRON_NAME" "*/1 * * * * /koolshare/scripts/${NAME}_config.sh check >/dev/null 2>&1" 2>/dev/null
        _h0="$(health)"
        set_state "RUNNING" "$_h0" "$(cat "$PID_FILE")" "已启动"
        # 启动后立即推送当前状态，让用户即时确认告警链路是否通畅
        case "$_h0" in
            HEALTHY) notify_on_state ONLINE ;;
            ERROR)   notify_on_state ERROR ;;
            UNKNOWN|CONNECTING) notify_on_state "$_h0" ;;
        esac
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
    rm -f "$PID_FILE" "$TOKEN_FILE" "$HEALTH_STATE" "$REGISTERED_FLAG"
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

# 看门狗单次检查（cron 每 1 分钟调用，幂等）
watchdog_check() {
    rotate_log
    if [ "$cloudflaretunnel_enable" != "1" ]; then
        set_state "STOPPED" "OFF" "" "未启用"
        return 0
    fi
    if ! is_running; then
        # 进程掉线即推送 OFFLINE（notify_on_state 内部按状态翻转去重）
        notify_on_state OFFLINE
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
        CONNECTING)
            # 认证成功、正在注册连接：正常过程，清计数、不重启、不误报为故障
            rm -f "$HEALTH_STATE"
            notify_on_state CONNECTING
            ;;
        UNKNOWN)
            # 关键修复：UNKNOWN 只表示「暂时没从日志确认注册」，不等于故障。
            # 常见原因：刚启动尚未注册、后端 origin 服务拒绝连接刷屏、日志被清。
            # 进程还活着就交给 cloudflared 自己恢复，绝不据此重启健康隧道——
            # 这正是旧版「一会断一会连」的根源。
            rm -f "$HEALTH_STATE"
            notify_on_state UNKNOWN
            ;;
        ERROR)
            # 只有明确的认证/边缘连接故障才计入重启（避免误杀健康隧道）
            notify_on_state ERROR
            _bad=$(cat "$HEALTH_STATE" 2>/dev/null)
            case "$_bad" in ''|*[!0-9]*) _bad=0 ;; esac
            _bad=$((_bad + 1))
            echo "$_bad" > "$HEALTH_STATE"
            if [ "$_bad" -ge "$UNHEALTHY_RESTART_MIN" ] && cooldown_ok; then
                dbg "看门狗：隧道 ERROR 连续 $_bad 次，重启"
                restart_it
                rm -f "$HEALTH_STATE"
            else
                dbg "看门狗：隧道 ERROR（$_bad/$UNHEALTHY_RESTART_MIN）"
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
    7)  # 测试通知：manuINFO，校验服务端确认接收（不再假成功）
        http_response "$_id"
        test_notify
        ;;
    *)  # 兜底：任何情况都回调，避免前端等待
        http_response "$_id"
        ;;
esac

exit 0
