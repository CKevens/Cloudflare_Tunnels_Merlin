#!/bin/sh
# =============================================================================
# cloudflaretunnel_sender.sh - 状态通知公共发送模块（仅 cloudflare-notify）
# 遵循 rogsoft 官方 sender 范式：被其他脚本 source 调用，不单独执行。
#
# 用法：
#   source /koolshare/scripts/cloudflaretunnel_sender.sh
#   cloudflaretunnel_send_msg <msg_type> <title> <content>
#     msg_type 对齐官方命名：tunnelONLINE / tunnelOFFLINE / tunnelERROR /
#                            tunnelUNKNOWN / tunnelCONNECTING / manuINFO(测试)
#
# 配置（仅一个，DBus 单一数据源）：
#   cloudflaretunnel_notify_token = 通知平台的 SEND_TOKEN
#   留空则不推送。插件自动发往下方 CT_SEND_URL 端点。
#
# 设计要点（对照官方 routerhook_sender.sh / pushplus_check.sh）：
#   - 裸 curl，零 command -v / [ -x ] 前置探测（同款固件 base.sh 已证明 curl 可用）
#   - curl 对 HTTP 401/500 默认仍返回 0（假成功）：必须用 -w 捕获状态码 +
#     解析响应体 ok:true 双重校验才算送达
#   - Token 写入 600 权限的配置变量，不拼进 ps 可见的持久命令行；GET 方式下
#     token 在 URL query 中（cloudflare-notify 官方就是这么设计的）
#   - 成功/失败用 logger 记录（官方惯例），摘要也回写插件日志供 Web 页查看
# =============================================================================

# 发送端点与来源标识
CT_SEND_URL="https://ntfy.588816.xyz/send"
CT_SEND_SOURCE="cloudflaretunnel"

# 说明（v1.1.2）：不再用 shell（od/sed）自行做 URL 编码。
# 历史故障：busybox 的 od -An -tx1 -v 会输出地址前缀 → token 被编成 %00... → 401；
# 改用的 sed '\{6,\}' 区间量词在 busybox sed 又不支持 → 管道断流 → title/content 变空 → 400。
# 最终方案：交给 curl 内置的 --data-urlencode 编码（固件 curl 已由 base.sh 证明可用），
# 彻底不依赖 od/sed，中文/空格/& 全部由 curl 正确编码。

# 去除首尾空白（空格/Tab/CR/LF）——Web 表单复制粘贴最易把 token 带脏，导致 401
_ct_trim() {
    _s="$1"
    _s=$(printf '%s' "$_s" | tr -d '\r\n')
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

# Token 脱敏：前 4 + 后 4 + 长度，便于核对但不泄露明文
_ct_mask_token() {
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

# 是否配置了通知（只认 Token，单平台）
ct_notify_configured() {
    [ -n "$(_ct_trim "$cloudflaretunnel_notify_token" 2>/dev/null)" ]
}

# 解析 cloudflare-notify 的成功响应：{"ok":true,...}
_ct_resp_ok() {
    _rf="$1"
    [ -f "$_rf" ] || return 1
    [ -s "$_rf" ] || return 1
    grep -qiE '"ok"[[:space:]]*:[[:space:]]*true' "$_rf" && return 0
    return 1
}

# 发送一条消息。成功返回 0，失败返回 1。
# _ct_last_diag / _ct_last_resp 供调用方读取诊断。
cloudflaretunnel_send_msg() {
    _msg_type="$1"
    _title="$2"
    _content="$3"
    _ct_last_diag=""
    _ct_last_resp=""

    _tok=$(_ct_trim "$cloudflaretunnel_notify_token" 2>/dev/null)
    if [ -z "$_tok" ]; then
        _ct_last_diag="未配置 SEND_TOKEN，跳过"
        return 0
    fi

    _out="/tmp/${NAME:-cloudflaretunnel}.snd_out.$$"
    _errfile="/tmp/${NAME:-cloudflaretunnel}.snd_err.$$"
    _codefile="/tmp/${NAME:-cloudflaretunnel}.snd_code.$$"
    : > "$_out" 2>/dev/null; : > "$_errfile" 2>/dev/null

    # curl -G --data-urlencode：由 curl 负责 URL 编码（中文/空格/& 全部安全），
    # 彻底不依赖 busybox 的 od/sed（历史 401/400 根因）。-w 捕获 HTTP 状态码，
    # 响应体保留在 $_out 供 ok:true 校验与 401 诊断。
    curl -s -m 15 -G \
        --data-urlencode "token=$_tok" \
        --data-urlencode "title=$_title" \
        --data-urlencode "content=$_content" \
        --data-urlencode "source=$CT_SEND_SOURCE" \
        --data-urlencode "type=$_msg_type" \
        -o "$_out" -w '%{http_code}' "$CT_SEND_URL" >"$_codefile" 2>>"$_errfile"
    _crc=$?
    _httpcode=$(cat "$_codefile" 2>/dev/null | tr -d '\r\n')
    rm -f "$_codefile"
    _cresp=$(sed -n '1p' "$_out" 2>/dev/null | tr -d '\r' | cut -c1-160)
    _ct_last_resp="$_cresp"

    case "$_httpcode" in
        2??) _codeok=1 ;;
        *)   _codeok=0 ;;
    esac
    if [ $_crc -eq 0 ] && [ $_codeok -eq 1 ] && _ct_resp_ok "$_out"; then
        _ct_last_diag="OK (HTTP $_httpcode, msg_type=$_msg_type)"
        logger "[cloudflaretunnel]: ${_msg_type} 推送成功！"
        rm -f "$_out" "$_errfile"
        return 0
    fi

    _cerr=$(sed -n '1p' "$_errfile" 2>/dev/null | tr -d '\r')
    _ct_last_diag="失败[HTTP ${_httpcode:-?} ${_cerr:-}] 响应[${_cresp:-空}]"
    # 401 invalid token：打印脱敏值供核对，不泄露明文（官方 logger 惯例）
    case "$_cresp" in
        *'invalid token'*|*'invalid_token'*|*'Unauthorized'*)
            _ct_last_diag="${_ct_last_diag}；Token 无效，当前保存值 $(_ct_mask_token "$_tok")（非明文），请核对 SEND_TOKEN 后重新提交"
            ;;
    esac
    logger "[cloudflaretunnel]: ${_msg_type} 推送失败！${_ct_last_diag}"
    rm -f "$_out" "$_errfile"
    return 1
}
