#!/bin/sh
# ASUSGO / koolshare softcenter uninstall entry for cloudflaretunnel
# Software Center calls this script with no reliable args; perform full cleanup
# directly so menu registration is always removed.

MODULE=cloudflaretunnel
BASE=/koolshare
RES="$BASE/res"

stop_and_clean() {
    [ -x "$BASE/scripts/${MODULE}.sh" ] && "$BASE/scripts/${MODULE}.sh" stop >/dev/null 2>&1

    # 清理看门狗 cron 与健康状态临时文件
    _cron=/var/spool/cron/crontabs/root
    if [ -f "$_cron" ]; then
        _tmp="$_cron.ct.$$"
        grep -v "cloudflaretunnel-watchdog" "$_cron" > "$_tmp" 2>/dev/null && cat "$_tmp" > "$_cron" 2>/dev/null
        rm -f "$_tmp"
        killall -HUP cron 2>/dev/null || killall -HUP crond 2>/dev/null || true
    fi
    rm -f /tmp/cloudflaretunnel.health /tmp/cloudflaretunnel.lastrestart

    rm -f "$BASE/scripts/${MODULE}.sh" \
          "$BASE/webs/Module_${MODULE}.asp" \
          "$BASE/init.d/S99${MODULE}.sh" \
          "$BASE/configs/${MODULE}.conf" \
          "$BASE/configs/${MODULE}.token" \
          "$BASE/bin/cloudflared" \
          "$BASE/bin/${MODULE}" \
          "$RES/icon-${MODULE}.png" \
          "$RES/${MODULE}.css" \
          "$RES/${MODULE}.js" \
          "$BASE/config.json.js" \
          /var/run/${MODULE}.pid

    # 清理软件中心菜单注册键
    for _k in name title description home_url version install; do
        dbus remove "softcenter_module_${MODULE}_${_k}" 2>/dev/null
    done
    dbus remove "softcenter_module_${MODULE}" 2>/dev/null
    for _k in enable mode token name loglevel extra; do
        dbus remove "${MODULE}_${_k}" 2>/dev/null
    done
    echo "[${MODULE}] uninstalled."
}

stop_and_clean
exit 0
