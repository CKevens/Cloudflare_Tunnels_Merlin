/* Cloudflare Tunnel - softcenter Web UI logic
 * Loaded as /res/cloudflaretunnel.js by Module_cloudflaretunnel.asp.
 * Exposes window.CT namespace; the ASP page calls CT.init() on load.
 */
(function () {
    var SCRIPT = '/koolshare/scripts/cloudflaretunnel.sh';

    function $(id) { return document.getElementById(id); }

    // Escape server-injected strings before embedding into JS single-quoted literals.
    function esc(s) {
        return String(s == null ? '' : s)
            .replace(/\\/g, '\\\\')
            .replace(/'/g, "\\'")
            .replace(/</g, '\\x3c')
            .replace(/>/g, '\\x3e')
            .replace(/\r/g, '')
            .replace(/\n/g, '\\n');
    }

    function parseKV(data) {
        var o = {};
        String(data || '').split(/\r?\n/).forEach(function (line) {
            var i = line.indexOf('=');
            if (i > 0) o[line.slice(0, i)] = line.slice(i + 1);
        });
        return o;
    }

    function setBadge(text, cls) {
        var b = $('ct_health_badge');
        if (!b) return;
        b.textContent = text;
        b.className = 'ct-badge ' + cls;
    }

    function runCmd(cmd) {
        return $.ajax({
            url: '/cgi-bin/softcenter_cmd.cgi',
            type: 'GET',
            data: { cmd: SCRIPT + ' ' + cmd },
            dataType: 'text', timeout: 20000,
            headers: { 'X-Requested-With': 'XMLHttpRequest' }
        });
    }

    function refreshStatus() {
        $.ajax({
            url: '/cgi-bin/softcenter_cmd.cgi',
            type: 'GET',
            data: { cmd: SCRIPT + ' status' },
            dataType: 'text', timeout: 15000,
            headers: { 'X-Requested-With': 'XMLHttpRequest' },
            success: function (data) {
                if ($('ct_status')) $('ct_status').innerText = data;
                var kv = parseKV(data);
                if (kv.VERSION && $('ct_ver')) $('ct_ver').textContent = 'v' + kv.VERSION;
                var h = kv.TUNNEL || 'UNKNOWN';
                if (h === 'HEALTHY') setBadge('HEALTHY · 隧道已连通', 'ct-ok');
                else if (h === 'RUNNING' || h === 'CONNECTING') setBadge(h + ' · 连接中', 'ct-warn');
                else if (h === 'DOWN') setBadge('DOWN · 未运行', 'ct-bad');
                else setBadge(h + ' · 状态未知', 'ct-warn');
            },
            error: function () {
                if ($('ct_status')) $('ct_status').innerText = '状态获取失败';
            }
        });
    }

    // Save uses /applydb.cgi (softcenter standard), token stays in POST body.
    function saveCfg() {
        var form = document.form;
        form.cloudflaretunnel_enable.value   = $('ct_enable').checked ? '1' : '0';
        form.cloudflaretunnel_mode.value     = 'remote';
        form.cloudflaretunnel_token.value    = $('ct_token').value;
        form.cloudflaretunnel_loglevel.value = $('ct_loglevel').value;
        form.cloudflaretunnel_extra.value    = $('ct_extra').value;
        form.submit(); // target=hidden_frame, no page reload
    }

    function initForm() {
        $('ct_enable').checked   = (document.form.cloudflaretunnel_enable.value === '1');
        $('ct_token').value      = esc(document.form.cloudflaretunnel_token.value) || '';
        $('ct_loglevel').value   = esc(document.form.cloudflaretunnel_loglevel.value) || 'info';
        $('ct_extra').value      = esc(document.form.cloudflaretunnel_extra.value) || '';
    }

    function bind() {
        $('ct_save').addEventListener('click', function () {
            saveCfg();
            setTimeout(function () {
                var apply = $('ct_enable').checked
                    ? window.confirm('配置已保存。是否立即重启插件以应用更改？') : false;
                if (apply) runCmd('restart').always(refreshStatus);
                else refreshStatus();
            }, 500);
        });
        $('ct_start').addEventListener('click', function () { runCmd('start').always(refreshStatus); });
        $('ct_stop').addEventListener('click', function () { runCmd('stop').always(refreshStatus); });
        $('ct_restart').addEventListener('click', function () { runCmd('restart').always(refreshStatus); });
        $('ct_refresh').addEventListener('click', refreshStatus);
        $('ct_logbtn').addEventListener('click', function () {
            $('ct_log').style.display = 'block';
            $.ajax({
                url: '/cgi-bin/softcenter_cmd.cgi', type: 'GET',
                data: { cmd: SCRIPT + ' log 100' }, dataType: 'text',
                headers: { 'X-Requested-With': 'XMLHttpRequest' },
                success: function (data) { $('ct_log').innerText = data; }
            });
        });
    }

    window.CT = {
        init: function () {
            if (!window.jQuery) { alert('jQuery 未加载，请刷新页面重试。'); return; }
            initForm();
            bind();
            refreshStatus();
        },
        esc: esc,
        refreshStatus: refreshStatus
    };
})();
