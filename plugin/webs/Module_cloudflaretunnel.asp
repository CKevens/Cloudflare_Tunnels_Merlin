<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
<html xmlns="http://www.w3.org/1999/xhtml">
<head>
<meta http-equiv="X-UA-Compatible" content="IE=Edge"/>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
<meta HTTP-EQUIV="Pragma" CONTENT="no-cache"/>
<meta HTTP-EQUIV="Expires" CONTENT="-1"/>
<title>软件中心 - Cloudflare Tunnel</title>
<link rel="stylesheet" type="text/css" href="index_style.css"/>
<link rel="stylesheet" type="text/css" href="form_style.css"/>
<link rel="stylesheet" type="text/css" href="usp_style.css"/>
<link rel="stylesheet" type="text/css" href="/res/cloudflaretunnel.css"/>
<script type="text/javascript" src="/state.js"></script>
<script type="text/javascript" src="/popup.js"></script>
<script type="text/javascript" src="/help.js"></script>
<script type="text/javascript" src="/validator.js"></script>
<script type="text/javascript" src="/js/jquery.js"></script>
<script type="text/javascript" src="/general.js"></script>
<script type="text/javascript" src="/dbconf?p=cloudflaretunnel_&v=<% uptime(); %>"></script>
<script type="text/javascript" src="/res/cloudflaretunnel.js"></script>
</head>
<!-- app/skin attributes let Software Center apply the correct theme skin -->
<body app="softcenter" skin="asus" onload="CT.init();">
<iframe name="hidden_frame" id="hidden_frame" src="" width="0" height="0" frameborder="0" style="display:none"></iframe>
<form method="post" name="form" action="/applydb.cgi?p=cloudflaretunnel_" target="hidden_frame">
<input type="hidden" name="current_page" value="Module_cloudflaretunnel.asp" />
<input type="hidden" name="cloudflaretunnel_enable" />
<input type="hidden" name="cloudflaretunnel_mode" />
<input type="hidden" name="cloudflaretunnel_token" />
<input type="hidden" name="cloudflaretunnel_loglevel" />
<input type="hidden" name="cloudflaretunnel_extra" />

<div class="ct-wrap">
  <div class="ct-card">
    <h3>Cloudflare Tunnel 设置 <span id="ct_ver" class="ct-hint"></span></h3>
    <p class="ct-hint">通过 Token 远程管理隧道，将内网服务安全暴露到公网（无需公网 IP）。仅支持远程 Token 模式。</p>

    <div class="ct-row">
      <span class="ct-label">插件开关：</span>
      <input type="checkbox" id="ct_enable" /> 启用（开机自启 + 看门狗自愈）
    </div>
    <div class="ct-row">
      <span class="ct-label">隧道 Token：</span>
      <input type="password" id="ct_token" class="ct-input" autocomplete="off" placeholder="Zero Trust → Networks → Tunnels → Configure 复制的 Token" />
    </div>
    <div class="ct-row">
      <span class="ct-label">日志级别：</span>
      <select id="ct_loglevel">
        <option value="debug">debug</option>
        <option value="info">info</option>
        <option value="warn">warn</option>
        <option value="error">error</option>
      </select>
      <span class="ct-hint">建议 info；debug 会产生大量日志。</span>
    </div>
    <div class="ct-row">
      <span class="ct-label">附加参数：</span>
      <input type="text" id="ct_extra" class="ct-input" placeholder="例如 --edge-ip-version 4" />
    </div>

    <div class="ct-row">
      <button type="button" class="ct-btn btn btn-primary" id="ct_save">保存并应用</button>
      <button type="button" class="ct-btn btn btn-success" id="ct_start">启动</button>
      <button type="button" class="ct-btn btn btn-warning" id="ct_stop">停止</button>
      <button type="button" class="ct-btn btn btn-default" id="ct_restart">重启</button>
    </div>
    <p class="ct-hint">保存后若插件处于启用状态，可选择立即重启使配置生效；看门狗每 2 分钟自动检查，异常时自愈。</p>
  </div>

  <div class="ct-card">
    <h3>运行状态</h3>
    <div class="ct-hint">隧道连通性：<span id="ct_health_badge" class="ct-badge ct-warn">检测中...</span></div>
    <div id="ct_status" class="ct-status">加载中...</div>
    <button type="button" class="ct-btn btn btn-default" id="ct_refresh">刷新状态</button>
    <button type="button" class="ct-btn btn btn-default" id="ct_logbtn">查看日志</button>
    <div id="ct_log" class="ct-status" style="display:none;"></div>
  </div>
</div>
</form>
</body>
</html>
