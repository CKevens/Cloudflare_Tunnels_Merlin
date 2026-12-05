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
VERSION=1.0.8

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
# 通知（上线 / 离线 / 异常状态推送）
# 两种配置方式（二选一，notify_url 优先）：
#   A) 通知 Token：仅填 cloudflare-notify 的 SEND_TOKEN，自动拼
#      GET https://ntfy.588816.xyz/send?token=&title=&content=
#   B) 完整 Webhook URL：按 URL 自动识别渠道，不再一律 GET+query：
#      - 企业微信群机器人（qyapi.weixin.qq.com/cgi-bin/webhook/send）
#        → POST JSON {"msgtype":"text","text":{"content":...}}（实测 errcode:0）
#      - 钉钉群机器人（oapi.dingtalk.com/robot/send）→ POST JSON text
#      - 飞书群机器人（open.feishu.cn/.../webhook）→ POST JSON text
#      - cloudflare-notify / RouterHook / 方糖 / 其他 URL → GET + query 参数
# 传输：直接执行裸 curl，不做 command -v 前置探测，不加 -k（同款固件已验证）。
# 关键：curl 对 HTTP 401/500 默认仍返回 0（假成功），必须同时校验 HTTP 2xx
#   和响应体成功标志（ok:true / errcode:0 / success / "code":0）。
# ---------------------------------------------------------------------------
NOTIFY_DEFAULT_URL="https://ntfy.588816.xyz/send"
NOTIFY_STATE=/tmp/${NAME}.notify_state
NOTIFY_SOURCE="${NAME}"

# 纯 shell URL 编码：逐字节转 %XX（od 是 busybox 标配，无需 python/perl）
urlencode() {
    printf '%s' "$1" | od -An -tx1 -v | tr -d ' \n' | sed 's/../%&/g'
}

# JSON 字符串转义：避免标题/正文中的引号、反斜杠破坏 JSON 结构
json_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\r\n' '  '
}

# 去除字符串首尾空白（含空格、Tab、CR/LF）——Web 表单复制粘贴常带入首尾空格，
# 会导致 cloudflare-notify 把 token 判为 invalid token（HTTP 401）。
trim() {
    _s="$1"
    # 去 CR/LF（逐字符，避免依赖 tr -d 的字符类差异）
    _s=$(printf '%s' "$_s" | tr -d '\r\n')
    # 去首尾空格与 Tab
    while :; do
        case "$_s" in
            ' '*|'	'*) _s=${_s#?} ;;
            *) break ;;
        esac
    done
    while :; do
        case "$_s" in
            *' '|*'	') _s=${_s%?} ;;
            *) break ;;
        esac
    done
    printf '%s' "$_s"
}

# Token 脱敏：仅显示前 4 + 后 4 位与长度，便于用户核对是否填对，但不泄露明文
mask_token() {
    _t="$1"
    _len=${#_t}
    if [ "$_len" -le 8 ]; then
        printf '***(len=%s)' "$_len"
        return
    fi
    _head=$(printf '%s' "$_t" | cut -c1-4)
    _tail=$(printf '%s' "$_t" | tail -c 4)
    printf '%s...%s(len=%s)' "$_head" "$_tail" "$_len"
}

# 判断响应体是否表示发送成功。不同 webhook 成功标志不同，任一命中即可。
# $1=响应文件路径；成功返回 0。空响应（很多 webhook 返回空 200）视为成功。
_notify_resp_ok() {
    _rf="$1"
    [ -f "$_rf" ] || return 0
    [ -s "$_rf" ] || return 0                       # 空 body + HTTP 2xx = 成功
    grep -qiE '"ok"[[:space:]]*:[[:space:]]*true' "$_rf" && return 0
    grep -qiE '"errcode"[[:space:]]*:[[:space:]]*0([^0-9]|$)' "$_rf" && return 0
    grep -qiE '"success"[[:space:]]*:[[:space:]]*(true|"success")' "$_rf" && return 0
    grep -qiE '"code"[[:space:]]*:[[:space:]]*0([^0-9]|$)' "$_rf" && return 0
    return 1
}

# 用 HTTP 客户端请求 URL，校验 HTTP 状态与响应体。成功返回 0，失败返回 1。
# 结果诊断写入 _http_diag；响应体首行写入 _http_resp。
http_get() {
    _url="$1"
    _http_diag=""
    _http_resp=""
    _out="/tmp/${NAME}.http_out.$$"
    _errfile="/tmp/${NAME}.http_err.$$"
    : > "$_out" 2>/dev/null; : > "$_errfile" 2>/dev/null

    # 1) curl：裸命令。不用 -f（会丢弃错误响应体），改用 -w 捕获 HTTP 状态码，
    #    再结合响应体成功标志判断——这样 401 的 {"ok":false,"error":...} 能记进日志。
    _codefile="/tmp/${NAME}.code.$$"
    curl -s -m 15 -o "$_out" -w '%{http_code}' "$_url" >"$_codefile" 2>>"$_errfile"
    _crc=$?
    _httpcode=$(cat "$_codefile" 2>/dev/null | tr -d '\r\n')
    rm -f "$_codefile"
    case "$_httpcode" in 2??) _codeok=1 ;; *) _codeok=0 ;; esac
    if [ $_crc -eq 0 ] && [ $_codeok -eq 1 ] && _notify_resp_ok "$_out"; then
        _http_diag="OK via curl (HTTP $_httpcode)"
        rm -f "$_out" "$_errfile"; return 0
    fi
    _cerr=$(sed -n '1p' "$_errfile" 2>/dev/null | tr -d '\r')
    _cresp=$(sed -n '1p' "$_out" 2>/dev/null | tr -d '\r' | cut -c1-160)
    _http_resp="$_cresp"
    _http_diag="curl失败[HTTP ${_httpcode:-?} ${_cerr:-}] 响应[${_cresp:-空}]"

    # curl 已连通（含 4xx/5xx 业务失败）时无需再试 wget，避免日志被三种客户端刷屏。
    # 仅当 curl 完全没拿到 HTTP 状态（000 = 命令不存在 / DNS / TLS / 网络失败）才兜底。
    case "$_httpcode" in
        000|'') : ;;
        *) rm -f "$_out" "$_errfile"; return 1 ;;
    esac

    # 2) wget：裸命令（curl 不可用时的兜底），wget 遇 HTTP 4xx 返回非 0
    : > "$_out" 2>/dev/null; : > "$_errfile" 2>/dev/null
    wget -q -O "$_out" "$_url" 2>>"$_errfile"
    if [ $? -eq 0 ] && _notify_resp_ok "$_out"; then
        _http_diag="OK via wget"
        rm -f "$_out" "$_errfile"; return 0
    fi
    _werr=$(sed -n '1p' "$_errfile" 2>/dev/null | tr -d '\r')
    _wresp=$(sed -n '1p' "$_out" 2>/dev/null | tr -d '\r' | cut -c1-160)
    [ -z "$_http_resp" ] && _http_resp="$_wresp"
    _http_diag="${_http_diag}; wget失败[${_werr:-HTTP或响应校验失败}] 响应[${_wresp:-空}]"

    # 3) busybox wget：不带 --no-check-certificate（busybox 不支持该参数）
    : > "$_out" 2>/dev/null; : > "$_errfile" 2>/dev/null
    busybox wget -q -O "$_out" "$_url" 2>>"$_errfile"
    if [ $? -eq 0 ] && _notify_resp_ok "$_out"; then
        _http_diag="OK via busybox wget"
        rm -f "$_out" "$_errfile"; return 0
    fi
    _berr=$(sed -n '1p' "$_errfile" 2>/dev/null | tr -d '\r')
    _bresp=$(sed -n '1p' "$_out" 2>/dev/null | tr -d '\r' | cut -c1-160)
    [ -z "$_http_resp" ] && _http_resp="$_bresp"
    _http_diag="${_http_diag}; busybox wget失败[${_berr:-HTTP或响应校验失败}] 响应[${_bresp:-空}]"

    case "$_httpcode" in
        000|'') _http_diag="${_http_diag}；域名解析/网络/TLS 失败，建议改用企业微信群机器人 Webhook URL（国内直连）" ;;
    esac
    rm -f "$_out" "$_errfile"
    return 1
}

# POST JSON：企业微信 / 钉钉 / 飞书群机器人只接受 POST JSON，不能套用 GET+query。
# 与 http_get 一样校验 HTTP 2xx + 响应体成功标志，避免假成功。
http_post_json() {
    _url="$1"
    _payload="$2"
    _http_diag=""
    _http_resp=""
    _out="/tmp/${NAME}.http_out.$$"
    _errfile="/tmp/${NAME}.http_err.$$"
    _codefile="/tmp/${NAME}.code.$$"
    : > "$_out" 2>/dev/null; : > "$_errfile" 2>/dev/null

    curl -s -m 15 -o "$_out" -w '%{http_code}' \
        -H 'Content-Type: application/json' -d "$_payload" "$_url" \
        >"$_codefile" 2>>"$_errfile"
    _crc=$?
    _httpcode=$(cat "$_codefile" 2>/dev/null | tr -d '\r\n')
    rm -f "$_codefile"
    case "$_httpcode" in 2??) _codeok=1 ;; *) _codeok=0 ;; esac
    if [ $_crc -eq 0 ] && [ $_codeok -eq 1 ] && _notify_resp_ok "$_out"; then
        _http_diag="OK via curl POST JSON (HTTP $_httpcode)"
        rm -f "$_out" "$_errfile"; return 0
    fi
    _cerr=$(sed -n '1p' "$_errfile" 2>/dev/null | tr -d '\r')
    _cresp=$(sed -n '1p' "$_out" 2>/dev/null | tr -d '\r' | cut -c1-160)
    _http_resp="$_cresp"
    _http_diag="POST JSON失败[HTTP ${_httpcode:-?} ${_cerr:-}] 响应[${_cresp:-空}]"
    case "$_httpcode" in
        000|'') _http_diag="${_http_diag}；域名解析/网络/TLS 失败，建议改用企业微信群机器人 Webhook URL（国内直连）" ;;
    esac
    rm -f "$_out" "$_errfile"
    return 1
}

# 构造 webhook URL 并发送。模式 A=token，模式 B=完整 URL（按域名自动识别渠道）。
send_notify() {
    _title="$1"
    _body="$2"
    _enc_title=$(urlencode "$_title")
    _enc_body=$(urlencode "$_body")
    _enc_src=$(urlencode "$NOTIFY_SOURCE")
    _tok_mask=""
    _sent=1

    if [ -n "$cloudflaretunnel_notify_url" ]; then
        _base=$(trim "$cloudflaretunnel_notify_url")
        case "$_base" in
            *qyapi.weixin.qq.com*|*oapi.dingtalk.com*)
                # 企业微信 / 钉钉群机器人：只接受 POST JSON
                _json="{\"msgtype\":\"text\",\"text\":{\"content\":\"$(json_escape "$_title")\n$(json_escape "$_body")\"}}"
                http_post_json "$_base" "$_json" && _sent=0
                ;;
            *feishu.cn*)
                # 飞书群机器人：POST JSON（字段名为 msg_type）
                _json="{\"msg_type\":\"text\",\"content\":{\"text\":\"$(json_escape "$_title")\n$(json_escape "$_body")\"}}"
                http_post_json "$_base" "$_json" && _sent=0
                ;;
            *)
                # cloudflare-notify / RouterHook / 方糖 / 任意 GET webhook
                case "$_base" in
                    *\?*) _sep='&' ;;
                    *)    _sep='?' ;;
                esac
                _url="${_base}${_sep}title=${_enc_title}&content=${_enc_body}&text=${_enc_title}&desp=${_enc_body}&source=${_enc_src}"
                http_get "$_url" && _sent=0
                ;;
        esac
    elif [ -n "$cloudflaretunnel_notify_token" ]; then
        # 模式 A：cloudflare-notify SEND_TOKEN（先去首尾空白，避免复制粘贴污染）
        _tok=$(trim "$cloudflaretunnel_notify_token")
        _tok_mask=$(mask_token "$_tok")
        _url="${NOTIFY_DEFAULT_URL}?token=$(urlencode "$_tok")&title=${_enc_title}&content=${_enc_body}&source=${_enc_src}"
        http_get "$_url" && _sent=0
    else
        return 0   # 未配置通知，静默跳过
    fi

    [ "$_sent" -eq 0 ] && return 0
    # 401 invalid token：打印脱敏后的实际 Token，便于用户核对是否填对/是否带空格
    case "$_http_resp" in
        *'invalid token'*|*'invalid_token'*|*'Unauthorized'*)
            if [ -n "$_tok_mask" ]; then
                dbg "通知 Token 无效：当前保存值 $_tok_mask（仅供核对，非明文）；请到 cloudflare-notify 后台确认 SEND_TOKEN，重新填入并“提交”。"
            fi
            ;;
    esac
    dbg "通知发送失败：$_http_diag"
    return 1
}

# 状态翻转时推送：ONLINE / OFFLINE / UNKNOWN / ERROR / CONNECTING
# 任一通知方式已配置（token 或完整 URL）才推送；所有状态首次出现也推送，
# 让用户安装后立刻能验证告警链路是否通畅。
_notify_configured() {
    [ -n "$cloudflaretunnel_notify_url" ] || [ -n "$cloudflaretunnel_notify_token" ]
}

notify_on_state() {
    _notify_configured || return 0
    _state="$1"
    _prev=$(cat "$NOTIFY_STATE" 2>/dev/null)
    [ "$_prev" = "$_state" ] && return 0
    echo "$_state" > "$NOTIFY_STATE"
    _ts="$(date '+%F %T')"
    case "$_state" in
        ONLINE)
            send_notify "Cloudflare Tunnel 已上线" "隧道连接已恢复（HEALTHY），时间 $_ts。"
            dbg "通知：隧道上线"
            ;;
        OFFLINE)
            send_notify "Cloudflare Tunnel 已离线" "隧道断开或进程异常，请检查日志，时间 $_ts。"
            dbg "通知：隧道离线"
            ;;
        UNKNOWN)
            send_notify "Cloudflare Tunnel 状态未知" "进程在运行，但暂未从日志确认隧道已注册连接（UNKNOWN），时间 $_ts。"
            dbg "通知：隧道状态未知"
            ;;
        ERROR)
            send_notify "Cloudflare Tunnel 认证/运行异常" "日志检测到认证失败或连接错误（ERROR），请检查 Token，时间 $_ts。"
            dbg "通知：隧道异常"
            ;;
        CONNECTING)
            send_notify "Cloudflare Tunnel 正在连接" "隧道认证成功，正在建立连接（CONNECTING），时间 $_ts。"
            dbg "通知：隧道连接中"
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
# 关键：只分析 cloudflared 自己输出的 logfmt 行（形如 2026-12-05T12:40:47Z INF ...）。
# 绝不能把插件写入的中文诊断行（【2026年12月05日 ...】开头）纳入判断——
# 否则通知失败日志里的 "invalid token" 会被 ERROR 关键字命中，把健康隧道
# 误判成“认证/运行异常”，进而触发 ERROR 通知再次失败，形成自我污染死循环。
health() {
    if ! is_running; then echo "DOWN"; return; fi
    [ -f "$LOG_FILE" ] || { echo "UNKNOWN"; return; }
    # 白名单：仅保留 cloudflared 的标准 logfmt 时间戳行，过滤插件诊断行
    _recent=$(grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}' "$LOG_FILE" 2>/dev/null | tail -n 80)
    if [ -z "$_recent" ]; then
        # 兼容：若固件 grep -E 不支持 {n} 量词，退化为排除【】中文诊断行
        _recent=$(grep -v '【' "$LOG_FILE" 2>/dev/null | tail -n 80)
    fi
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
        *)
            # 按实际健康状态推送（ERROR/UNKNOWN/CONNECTING 各有独立文案），
            # notify_on_state 内部按状态翻转去重，不会刷屏。
            notify_on_state "$_h"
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
    7)  # 测试通知：立即推送一条测试消息（校验送达，不再假成功）
        http_response "$_id"
        if ! _notify_configured; then
            dbg "测试通知失败：请填写通知 Token 或完整 Webhook URL（推荐企业微信群机器人，国内直连不经过 Cloudflare Workers）"
        elif send_notify "Cloudflare Tunnel 测试消息" "如果你收到这条消息，说明通知配置正确。时间 $(date '+%F %T')。"; then
            dbg "测试通知成功：服务端已确认接收（$_http_diag），请查看推送渠道"
        else
            dbg "测试通知失败：$_http_diag"
        fi
        ;;
    *)  # 兜底：任何情况都回调，避免前端等待
        http_response "$_id"
        ;;
esac

exit 0
