#!/bin/sh
# =============================================================================
# ASUSGO / KoolCenter softcenter uninstaller - cloudflaretunnel
# 软件中心调用时参数不可靠，直接执行完整清理，确保菜单注册一并移除
# =============================================================================

source /koolshare/scripts/base.sh 2>/dev/null
alias echo_date='echo 【$(TZ=UTC-8 date -R +%Y年%m月%d日\ %X)】:'
module=cloudflaretunnel

stop_and_clean() {
    local TITLE="Cloudflare Tunnel"

    [ -x /koolshare/scripts/${module}_config.sh ] && \
        sh /koolshare/scripts/${module}_config.sh stop >/dev/null 2>&1
    # 兜底：按进程名清理残留（手动安装 / 旧 PID 路径不一致时 stop 可能漏掉）
    killall cloudflared >/dev/null 2>&1

    # 清理看门狗 cron（兼容旧版连字符标记与新版 cru 下划线任务名）
    cru d cloudflaretunnel_watchdog >/dev/null 2>&1
    if [ -f /var/spool/cron/crontabs/root ]; then
        sed -i '/cloudflaretunnel-watchdog/d; /cloudflaretunnel_watchdog/d' \
            /var/spool/cron/crontabs/root >/dev/null 2>&1
        killall -HUP cron 2>/dev/null || killall -HUP crond 2>/dev/null || true
    fi
    rm -f /tmp/cloudflaretunnel.health /tmp/cloudflaretunnel.lastrestart \
          /tmp/cloudflaretunnel.token /tmp/cloudflaretunnel.pid \
          /tmp/cloudflaretunnel.notify.cfg /tmp/cloudflaretunnel.notify_state

    # 仅删除本插件文件（含 root-only 凭证文件，防止 Token 残留）
    rm -f /koolshare/scripts/${module}_config.sh \
          /koolshare/scripts/uninstall_${module}.sh \
          /koolshare/webs/Module_${module}.asp \
          /koolshare/init.d/S98${module}.sh \
          /koolshare/bin/cloudflared \
          /koolshare/bin/cloudflared-linux-arm \
          /koolshare/res/icon-${module}.png \
          /koolshare/res/${module}.css \
          /koolshare/res/${module}.js

    # 清理软件中心菜单注册键 + 插件配置键
    for _k in version install name title description home home_url; do
        dbus remove softcenter_module_${module}_${_k} 2>/dev/null
    done
    for _k in enable token loglevel extra mode version status tunnel pid last_act log_maxkb unhealthy_min cooldown notify_token; do
        dbus remove ${module}_${_k} 2>/dev/null
    done

    echo_date "${TITLE} 已卸载。"
}

stop_and_clean
exit 0
