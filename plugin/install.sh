#!/bin/sh
# =============================================================================
# ASUSGO / KoolCenter softcenter installer - cloudflaretunnel
# 遵循官方包形态：base.sh / platform_test / echo_date / /tmp/<module> 暂存目录
# 自包含：内置 cloudflared armv7l 静态二进制，无需 Entware / opkg
# =============================================================================

source /koolshare/scripts/base.sh
alias echo_date='echo 【$(TZ=UTC-8 date -R +%Y年%m月%d日\ %X)】:'
DIR=$(cd $(dirname $0); pwd)
module=${DIR##*/}
PLATFORM="hnd"          # 本包为 hnd（博通）平台；qca/mtk/ipq32/ipq64/arm384 需另行发布

exit_install() {
    echo_date "本插件仅支持 ASUSGO【${PLATFORM}】平台，退出安装！"
    rm -rf /tmp/${module}* >/dev/null 2>&1
    exit 1
}

platform_test() {
    [ -d "/koolshare" -a -f "/usr/bin/skipd" ] || exit_install
    [ "$(cat ${DIR}/.valid 2>/dev/null)" = "${PLATFORM}" ] || exit_install
    # 需要更强校验时可用 nvram get productid 对照机型→平台映射表
}

install_now() {
    local TITLE="Cloudflare Tunnel"
    local DESCR="Cloudflare Tunnel 内网穿透插件，通过 Token 远程管理隧道，无需公网 IP，含断线自愈看门狗。"
    local PLVER=$(cat ${DIR}/version)

    # 升级前先停服务：新版 config.sh 优先，兼容旧版脚本名（手动安装可能两版都不在）
    if [ -x /koolshare/scripts/${module}_config.sh ]; then
        sh /koolshare/scripts/${module}_config.sh stop >/dev/null 2>&1
    elif [ -x /koolshare/scripts/${module}.sh ]; then
        sh /koolshare/scripts/${module}.sh stop >/dev/null 2>&1
    fi

    # 兜底：按进程名清理所有残留的 cloudflared（本插件独占该二进制，不会误杀其他进程）。
    # 手动安装/旧版 PID 路径不一致（/var/run vs /tmp）都可能让上面的 stop 漏掉旧进程，
    # 若不清理会出现新旧两个进程用同一 Token 抢同一隧道，浪费资源且看门狗互相干扰。
    killall cloudflared >/dev/null 2>&1
    sleep 1

    # 清理旧版（≤1.3.0）残留：旧脚本名、旧 S99 自启、conf/token、旧日志、旧 cron
    # 以及新旧两套 PID/临时状态文件（旧 /var/run 或 /tmp，新 /tmp）
    rm -f /koolshare/scripts/${module}.sh \
          /koolshare/init.d/S99${module}.sh \
          /koolshare/configs/${module}.conf \
          /koolshare/configs/${module}.token \
          /koolshare/logs/cloudflared.log \
          /koolshare/bin/${module} \
          /koolshare/res/${module}.css /koolshare/res/${module}.js \
          /var/run/${module}.pid /tmp/${module}.pid \
          /tmp/${module}.token /tmp/${module}.health \
          /tmp/${module}.lastrestart
    sed -i '/cloudflaretunnel-watchdog/d; /cloudflaretunnel_watchdog/d' \
        /var/spool/cron/crontabs/root >/dev/null 2>&1
    cru d cloudflaretunnel_watchdog >/dev/null 2>&1

    # 铺文件：脚本 / 页面 / 图标 / 静态资源 / 内置二进制
    # 注意：包内文件名 cloudflared-linux-arm 必须统一落盘为服务脚本所引用的
    # /koolshare/bin/cloudflared，否则 [ -x ] 检查必然失败（历史故障点）。
    mkdir -p /koolshare/res /koolshare/bin /tmp/upload
    cp -rf ${DIR}/res/*      /koolshare/res/
    cp -rf ${DIR}/scripts/*  /koolshare/scripts/
    cp -rf ${DIR}/webs/*     /koolshare/webs/
    cp -f  ${DIR}/bin/cloudflared-linux-arm /koolshare/bin/cloudflared
    rm -f  /koolshare/bin/cloudflared-linux-arm
    cp -f  ${DIR}/uninstall.sh /koolshare/scripts/uninstall_${module}.sh
    # 注意：${module}_*.sh 匹配不到 uninstall_${module}.sh（前缀不同），必须单独 chmod。
    # 否则覆盖安装时 cp -f 保留旧文件权限，卸载脚本若非 755 会导致软件中心无法执行、卸载不掉。
    chmod 755 /koolshare/bin/cloudflared \
              /koolshare/scripts/${module}_*.sh \
              /koolshare/scripts/uninstall_${module}.sh 2>/dev/null

    # 自愈：确保二进制与卸载脚本可执行（tar 内权限 / 旧文件权限可能丢失执行位）
    [ -f /koolshare/bin/cloudflared ] && chmod 755 /koolshare/bin/cloudflared 2>/dev/null
    [ -f /koolshare/scripts/uninstall_${module}.sh ] && \
        chmod 755 /koolshare/scripts/uninstall_${module}.sh 2>/dev/null

    # 开机自启：S98 软链指向 config.sh，固件以 start 参数调用
    [ ! -L "/koolshare/init.d/S98${module}.sh" ] && \
        ln -sf /koolshare/scripts/${module}_config.sh /koolshare/init.d/S98${module}.sh

    # dbus 默认值：仅空键写入，覆盖安装/升级不清空用户已保存的 Token 与开关
    [ -z "$(dbus get ${module}_enable)" ]    && dbus set ${module}_enable=0
    [ -z "$(dbus get ${module}_token)" ]     && dbus set ${module}_token=
    [ -z "$(dbus get ${module}_loglevel)" ]  && dbus set ${module}_loglevel=info
    [ -z "$(dbus get ${module}_extra)" ]     && dbus set ${module}_extra=
    [ -z "$(dbus get ${module}_notify_token)" ] && dbus set ${module}_notify_token=
    # 旧版 local 模式迁移为唯一支持的 remote（不落 conf，模式不再作为用户选项）
    [ "$(dbus get ${module}_mode)" = "local" ] && dbus remove ${module}_mode
    # 清理历史脏值：Token 为 base64，不含空白/控制字符。复制粘贴常带入换行或
    # 首尾空格，被固件 httpdb 原样写进 /_api/ 响应会导致前端 JSON.parse 报
    # "Bad control character in string literal"。覆盖安装时主动剔除。
    for _k in token notify_token; do
        _v=$(dbus get ${module}_${_k} 2>/dev/null)
        [ -n "$_v" ] && dbus set ${module}_${_k}="$(printf '%s' "$_v" | tr -d '\r\n\t' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    done
    dbus set ${module}_version="${PLVER}"

    # 软件中心菜单注册：决定插件能否在列表显示并定位到 Web 页面
    dbus set softcenter_module_${module}_version="${PLVER}"
    dbus set softcenter_module_${module}_install="1"
    dbus set softcenter_module_${module}_name="${module}"
    dbus set softcenter_module_${module}_title="${TITLE}"
    dbus set softcenter_module_${module}_description="${DESCR}"
    dbus set softcenter_module_${module}_home="Module_${module}.asp"
    # 兼容部分固件读取 home_url 的约定
    dbus set softcenter_module_${module}_home_url="Module_${module}.asp"

    echo_date "安装完成！请在软件中心打开 Cloudflare Tunnel，填写 Token 并启用。"
    rm -rf /tmp/${module}* >/dev/null 2>&1
}

platform_test
install_now
