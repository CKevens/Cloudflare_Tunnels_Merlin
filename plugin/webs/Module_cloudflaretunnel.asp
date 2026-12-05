<!DOCTYPE html>
<html>
<head>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8">
<link rel="stylesheet" type="text/css" href="/index_style.css">
<link rel="stylesheet" type="text/css" href="/form_style.css">
<link rel="stylesheet" type="text/css" href="/res/softcenter.css">
<script src="/js/jquery.js"></script>
<script src="/state.js"></script>
<script src="/general.js"></script>
<script src="/popup.js"></script>
<script src="/res/softcenter.js"></script>
<script>
/* Cloudflare Tunnel - ASUSGO softcenter Web UI（官方 /_api/ 形态） */
var dbus = {};
var _mod = 'cloudflaretunnel';

// E() 由 general.js 提供；此处兜底，避免个别固件缺失
if (typeof E === 'undefined') { E = function(id){ return document.getElementById(id); }; }

// 返回软件中心
// 说明：不同固件的软件中心入口路径不统一（koolshare 的 /Main_Soft_center.asp
// 在 ASUSGO/rogsoft 等固件上不存在，会 404）。插件页通常从软件中心列表进入，
// 因此优先 history.back() 返回来源页，最通用；仅无历史记录时才回退官方路径。
function reload_Soft_Center(){
    try {
        if (window.history.length > 1) {
            window.history.back();
            return;
        }
    } catch (e) {}
    location.href = "/Main_Soft_center.asp";
}

function init(){
    show_menu(menu_hook);
    get_dbus();
    get_log();
}
function menu_hook(){
    tabtitle[tabtitle.length-1] = new Array("", "Cloudflare Tunnel");
    tablink[tablink.length-1]  = new Array("", "Module_cloudflaretunnel.asp");
}

// 读取配置：官方约定 GET /_api/<module> -> {"result":[{...}]}
function get_dbus(){
    $.ajax({
        type: "GET", url: "/_api/" + _mod, dataType: "json", async: false, cache: false,
        success: function(d){
            if (!d || !d.result || !d.result[0]) { return; }
            dbus = d.result[0];
            E(_mod + '_enable').checked = (dbus[_mod + '_enable'] == '1');
            E(_mod + '_token').value    = dbus[_mod + '_token'] || '';
            E(_mod + '_loglevel').value = dbus[_mod + '_loglevel'] || 'info';
            E(_mod + '_extra').value    = dbus[_mod + '_extra'] || '';
            E(_mod + '_notify_token').value = dbus[_mod + '_notify_token'] || '';
            E(_mod + '_notify_url').value   = dbus[_mod + '_notify_url'] || '';
            E('ct_version').textContent = '当前版本：' + (dbus[_mod + '_version'] || '');
            E('ct_last_act').textContent = dbus[_mod + '_last_act'] || '暂无记录';
            render_state(dbus[_mod + '_status'], dbus[_mod + '_tunnel']);
        },
        error: function(){ alert('配置读取失败，请刷新页面重试'); }
    });
}

function render_state(status, tunnel){
    var badge = E('ct_health');
    var map = {
        'HEALTHY':    ['隧道已连通', 'ct-ok'],
        'CONNECTING': ['正在连接', 'ct-warn'],
        'RUNNING':    ['运行中', 'ct-ok'],
        'UNKNOWN':    ['状态未知', 'ct-warn'],
        'DOWN':       ['进程掉线', 'ct-bad'],
        'ERROR':      ['认证/运行异常', 'ct-bad'],
        'OFF':        ['未启用', 'ct-warn']
    };
    var m = map[tunnel] || map[status] || ['检测中', 'ct-warn'];
    badge.textContent = m[0];
    badge.className = 'ct-badge ' + m[1];
    E('ct_status').textContent = '运行状态：' + (status || '-') + '　|　隧道：' + (tunnel || '-');
}

// 写配置：官方约定 POST /_api/ -> {id, method, params:[flag], fields:{...}}
function api(flag, fields, done){
    var id = parseInt(Math.random() * 100000000);
    $.ajax({
        url: '/_api/', type: 'POST', dataType: 'json', async: false, cache: false,
        data: JSON.stringify({
            id: id,
            method: _mod + '_config.sh',
            params: [flag],
            fields: fields || {}
        }),
        success: function(r){
            if (r && r.result == id) {
                setTimeout(function(){ get_dbus(); get_log(); }, 800);
                if (done) done();
            }
        },
        error: function(){ alert('操作提交失败，请重试'); }
    });
}

function collect_fields(){
    var f = {};
    f[_mod + '_enable']    = E(_mod + '_enable').checked ? '1' : '0';
    f[_mod + '_token']     = E(_mod + '_token').value;
    f[_mod + '_loglevel']  = E(_mod + '_loglevel').value;
    f[_mod + '_extra']     = E(_mod + '_extra').value;
    f[_mod + '_notify_token'] = E(_mod + '_notify_token').value;
    f[_mod + '_notify_url']   = E(_mod + '_notify_url').value;
    return f;
}

function save(){ api(1, collect_fields()); }            // 提交并应用
function start_it(){ api(3, {}); }                       // 启动
function stop_it(){ api(4, {}); }                        // 停止
function restart_it(){ api(5, {}); }                     // 重启
function clear_log(){ api(2, {}); }                      // 清除日志
function refresh(){ api(6, {}); }                        // 刷新状态
function test_notify(){ api(7, collect_fields()); }      // 测试通知（先保存 token）
function get_log(){
    $.ajax({
        url: '/_temp/' + _mod + '_log.txt', type: 'GET', dataType: 'html', cache: false,
        success: function(s){
            E('ct_log').value = s || '';
            E('ct_log').scrollTop = E('ct_log').scrollHeight;
        }
    });
}
</script>
<style>
.ct-badge{display:inline-block;padding:2px 10px;border-radius:10px;font-size:12px;margin-left:8px;}
.ct-ok{background:#e6f4ea;color:#137333;}
.ct-warn{background:#fef7e0;color:#b06000;}
.ct-bad{background:#fce8e6;color:#c5221f;}
.ct-hint{color:#888;font-size:12px;}
.ct-logbox{font-family:'Lucida Console',monospace;font-size:11px;width:100%;}
</style>
</head>
<body onload="init();">
<div id="TopBanner"></div>
<div id="Loading" class="popup_bg"></div>
<table class="content" align="center" cellpadding="0" cellspacing="0"><tr>
<td width="17">&nbsp;</td>
<td valign="top" width="202"><div id="mainMenu"></div><div id="subMenu"></div></td>
<td valign="top"><div id="tabMenu" class="submenuBlock"></div>
<table width="98%" border="0" align="left" cellpadding="0" cellspacing="0">
<tr><td align="left" valign="top">
<table width="760px" border="0" cellpadding="5" cellspacing="0" class="FormTitle" id="FormTitle">
<tr><td bgcolor="#4D595D" valign="top">
    <div style="float:left;" class="formfonttitle">Cloudflare Tunnel <span id="ct_version" class="ct-hint"></span></div>
    <div style="float:right; width:15px; height:25px;margin-top:10px">
        <img id="return_btn" onclick="reload_Soft_Center();" align="right" style="cursor:pointer;position:absolute;margin-left:-30px;margin-top:-25px;" title="返回软件中心" src="/images/backprev.png" onMouseOver="this.src='/images/backprevclick.png'" onMouseOut="this.src='/images/backprev.png'"></img>
    </div>
    <div style="margin:10px 5px; clear:both;" class="splitLine"></div>

    <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable">
        <tr>
            <th>启用插件</th>
            <td><input id="cloudflaretunnel_enable" class="switch" type="checkbox"> 开机自启 + 看门狗自愈</td>
        </tr>
        <tr>
            <th>隧道 Token</th>
            <td>
                <input id="cloudflaretunnel_token" class="input_ss_table" style="width:420px" type="password" autocomplete="off" placeholder="Zero Trust → Networks → Tunnels → Configure">
                <div class="ct-hint">仅支持远程 Token 模式；Token 不会出现在进程命令行中。</div>
            </td>
        </tr>
        <tr>
            <th>日志级别</th>
            <td>
                <select id="cloudflaretunnel_loglevel" class="input_ss_table">
                    <option value="debug">debug</option>
                    <option value="info">info</option>
                    <option value="warn">warn</option>
                    <option value="error">error</option>
                </select>
                <span class="ct-hint">建议 info；debug 会产生大量日志。</span>
            </td>
        </tr>
        <tr>
            <th>附加参数</th>
            <td><input id="cloudflaretunnel_extra" class="input_ss_table" style="width:420px" placeholder="例如 --edge-ip-version 4"></td>
        </tr>
        <tr>
            <th>通知方式</th>
            <td>
                <div class="ct-hint" style="margin:0 0 4px;"><b>二选一，推荐第一种</b>：填「通知 Webhook URL」接任意服务（企微 / 钉钉 / 飞书自动识别，国内直连更稳定）；或只填「通知 Token」对接 cloudflare-notify。两者都填时优先用 Webhook URL。留空则不推送。</div>
            </td>
        </tr>
        <tr>
            <th>通知 Webhook URL</th>
            <td>
                <input id="cloudflaretunnel_notify_url" class="input_ss_table" style="width:420px" type="text" autocomplete="off" placeholder="https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=...">
                <div class="ct-hint"><b>推荐：企业微信群机器人 Webhook</b>（群聊 → 右上角「…」→ 群机器人 → 添加 → 复制 Webhook 地址），整条粘贴到本框即可，插件自动用 POST JSON 发送，已实测送达。<br>也支持钉钉 / 飞书群机器人（同样自动识别）、cloudflare-notify 的 <code>/send?token=...</code>、RouterHook 端点、方糖 <code>/&lt;key&gt;.send</code> 等；这类 URL 以 title/content/text/desp/source 参数附加。</div>
            </td>
        </tr>
        <tr>
            <th>通知 Token</th>
            <td>
                <input id="cloudflaretunnel_notify_token" class="input_ss_table" style="width:420px" type="password" autocomplete="off" placeholder="仅 cloudflare-notify 的 SEND_TOKEN">
                <div class="ct-hint">简化方式：只填 SEND_TOKEN 即自动发往 cloudflare-notify（<code>ntfy.588816.xyz</code>）。若日志出现 <code>HTTP 000</code>，说明路由器到该域名链路不通，请改用上方企业微信 Webhook。上线 / 离线 / 状态未知 / 异常都会推送，状态未变化不重复。</div>
            </td>
        </tr>
    </table>

    <div class="apply_gen">
        <input class="button_gen" type="button" onclick="save()" value="提交">
        <input class="button_gen" type="button" onclick="start_it()" value="启动">
        <input class="button_gen" type="button" onclick="stop_it()" value="停止">
        <input class="button_gen" type="button" onclick="restart_it()" value="重启">
        <input class="button_gen" type="button" onclick="refresh()" value="刷新状态">
        <input class="button_gen" type="button" onclick="test_notify()" value="测试通知">
        <input class="button_gen" type="button" onclick="clear_log()" value="清除日志">
    </div>
    <div class="ct-hint" style="margin:6px 0;">更改配置后请先“提交”，再按需“重启”使其生效；看门狗每 2 分钟自动检查并自愈。测试通知会先保存当前填写的配置再发送；日志显示 <code>测试通知成功：服务端已确认接收</code> 才算送达。<br>卸载提示：软件中心要求插件处于“关闭”状态才能卸载。请先点击“停止”（会同时关闭启用开关），再到软件中心卸载；若仍被拦截，请取消勾选“启用插件”并“提交”。</div>

    <div style="margin:10px 5px;" class="splitLine"></div>
    <div style="margin:8px 0;">隧道连通性：<span id="ct_health" class="ct-badge ct-warn">检测中...</span></div>
    <div id="ct_status" class="ct-hint" style="margin-bottom:8px;">运行状态加载中...</div>
    <div class="ct-hint">最近活动：<span id="ct_last_act"></span></div>
    <textarea id="ct_log" class="ct-logbox" rows="14" readonly style="margin-top:8px;"></textarea>
</td></tr></table>
</td></tr></table>
</td><td width="10"></td></tr></table>
<div id="footer"></div>
</body>
</html>
