#!/bin/sh
# =============================================================================
# ASUSGO / KoolCenter softcenter uninstaller - cloudflaretunnel
# 软件中心调用时参数不可靠，直接执行完整清理，确保菜单注册一并移除。
# 关键：install 键必须置 0（而非仅 remove），否则部分固件前端仍判定为已安装。
# =============================================================================

# 不依赖 base.sh 的 echo_date alias：非交互 shell 中 alias 默认不展开
echo_date() { echo "【$(TZ=UTC-8 date -R +%Y年%m月%d日\ %X)】:" "$*"; }
module=cloudflaretunnel

stop_and_clean() {
    local TITLE="Cloudflare Tunnel"

    # 1) 停服务 + 兜底杀残留进程
    [ -x /koolshare/scripts/${module}_config.sh ] && \
        sh /koolshare/scripts/${module}_config.sh stop >/dev/null 2>&1
    killall cloudflared >/dev/null 2>&1

    # 2) 清看门狗 cron（cru 任务 + 直接 sed 兼容两种注册方式）
    cru d cloudflaretunnel_watchdog >/dev/null 2>&1
    cru d cloudflaretunnel-watchdog >/dev/null 2>&1
    if [ -f /var/spool/cron/crontabs/root ]; then
        sed -i '/cloudflaretunnel-watchdog/d; /cloudflaretunnel_watchdog/d' \
            /var/spool/cron/crontabs/root >/dev/null 2>&1
        killall -HUP cron 2>/dev/null || killall -HUP crond 2>/dev/null || true
    fi
    rm -f /tmp/${module}.health /tmp/${module}.lastrestart \
          /tmp/${module}.token /tmp/${module}.pid \
          /tmp/${module}.notify.cfg /tmp/${module}.notify_state \
          /var/run/${module}.pid /var/run/${module}.token

    # 3) 仅删除本插件文件（含 root-only 凭证文件，防止 Token 残留）
    #    不删除自身：软件中心卸载流程由框架统一收尾，删除自身可能导致框架报错
    rm -f /koolshare/scripts/${module}_config.sh \
          /koolshare/scripts/${module}_sender.sh \
          /koolshare/webs/Module_${module}.asp \
          /koolshare/init.d/S98${module}.sh \
          /koolshare/init.d/S99${module}.sh \
          /koolshare/bin/cloudflared \
          /koolshare/bin/cloudflared-linux-arm \
          /koolshare/res/icon-${module}.png \
          /koolshare/res/${module}.css \
          /koolshare/res/${module}.js

    # 4) 清理插件配置键：动态枚举 dbus，覆盖 config.sh 写入的所有状态键
    for _key in $(dbus list 2>/dev/null | grep "^${module}_" | cut -d= -f1); do
        dbus remove "$_key" >/dev/null 2>&1
    done
    # 兼容固定列表（dbus list 不可用时兜底）
    for _k in enable token loglevel extra mode version status tunnel pid last_act log_maxkb unhealthy_min cooldown notify_token; do
        dbus remove ${module}_${_k} 2>/dev/null
    done

    # 5) 清理软件中心菜单注册键。
    #    install 键：先 remove 再显式 set 0 —— 多数固件前端靠该键的值(1/0)判定是否已安装，
    #    若键不存在，部分版本的软件中心会判定异常、无法从列表移除，导致「卸载不掉」。
    for _k in version name title description home home_url; do
        dbus remove softcenter_module_${module}_${_k} 2>/dev/null
    done
    dbus remove softcenter_module_${module}_install 2>/dev/null
    dbus set softcenter_module_${module}_install=0 >/dev/null 2>&1

    echo_date "${TITLE} 已卸载。"
}

stop_and_clean
exit 0
