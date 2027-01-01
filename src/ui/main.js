Ext.namespace("SYNO.SDS.Syno_Toolbox");

// -----------------------------------------------------------------
// App entry point 
// -----------------------------------------------------------------
Ext.define("SYNO.SDS._ThirdParty.App.Syno_Toolbox", {
    extend: "SYNO.SDS.AppInstance",
    appWindowName: "SYNO.SDS.Syno_Toolbox.MainWindow",
    constructor: function() {
        this.callParent(arguments);
    }
});

// -----------------------------------------------------------------
// Shared API helper (ported unchanged from CPUTemp's pattern)
// -----------------------------------------------------------------
SYNO.SDS.Syno_Toolbox.API_PATH = "/webman/3rdparty/Syno_Toolbox/api.cgi";
SYNO.SDS.Syno_Toolbox.APP_PATH = "/webman/3rdparty/Syno_Toolbox/";

SYNO.SDS.Syno_Toolbox.apiCall = function(action, params, method, callback) {
    // 4-arg form: apiCall(action, params, method, cb)
    // 3-arg form (GET, matches CPUTemp): apiCall(action, params, cb)
    if (typeof method === "function") {
        callback = method;
        method = "GET";
    }
    Ext.Ajax.request({
        url: SYNO.SDS.Syno_Toolbox.API_PATH,
        method: method || "GET",
        // A satellite is read over SSH and also checks for an SRM update
        timeout: action === "satelliteinfo" ? 90000 : 30000,
        params: Ext.apply({ action: action, _ts: new Date().getTime() }, params || {}),
        success: function(response) {
            var resp;
            try {
                resp = Ext.decode(response.responseText);
            } catch (e) {
                resp = { success: false, message: "Bad response from api.cgi" };
            }
            callback(resp);
        },
        failure: function() {
            callback({ success: false, message: "Request to api.cgi failed" });
        }
    });
};

// -----------------------------------------------------------------
// Main window
// -----------------------------------------------------------------
Ext.define("SYNO.SDS.Syno_Toolbox.MainWindow", {
    extend: "SYNO.SDS.AppWindow",

    constructor: function(a) {
        this.appInstance = a.appInstance;
        this.modules = [];       // raw manifest+state entries from getstate
        this.dirty = false;
        SYNO.SDS.Syno_Toolbox.MainWindow.superclass.constructor.call(this, Ext.apply({
            layout: "fit",
            resizable: true,
            cls: "syno-app-win toolbox-win",
            maximizable: true,
            minimizable: true,
            showHelp: false,
            width: 720,
            height: 570,
            minWidth: 720,
            minHeight: 570,
            html: this.buildHtml(),
            listeners: {
                afterrender: { fn: this.onAfterRender, scope: this }
            }
        }, a));
    },

    buildHtml: function() {
        return [
            '<style>',
            '  .tb-body { display:flex; flex-direction:column; height:100%; padding:8px; box-sizing:border-box; }',
            '  .tb-toolbar { flex:0 0 auto; padding-bottom:8px; display:flex; align-items:center; gap:8px; }',
            '  .tb-toolbar button { padding:6px 20px; cursor:pointer; border-radius:4px; font-size:13px; font-weight:bold; border:1px solid #1B8AED; background-color:#1B8AED; color:#fff; }',
            '  .tb-toolbar button:hover { background-color:#057FEB; }',
            '  .tb-toolbar button:disabled { opacity:0.5; cursor:default; }',
            '  .tb-status { font-size:13px; color:#888; }',
            '  .tb-spinner { display:none; vertical-align:middle; margin-right:0px; }',
            '  .tb-spinner.show { display:inline-block; }',
            '  .tb-tabs { flex:0 0 auto; display:flex; gap:2px; border-bottom:1px solid #e0e0e0; margin-bottom:0; }',
            '  .tb-tab { padding:8px 18px; cursor:pointer; border:none; background:none; font-size:13px; font-weight:bold; color:#888; border-bottom:2px solid transparent; }',
            '  .tb-tab:hover { color:#1B8AED; }',
            '  .tb-tab.tb-tab-active { color:#1B8AED; border-bottom-color:#1B8AED; }',
            '  .tb-list { flex:1 1 auto; overflow:auto; border:1px solid #e0e0e0; border-top:none; border-radius:0 0 4px 4px; scrollbar-color:#8b8b8b #f1f1f1; }',
            '  .tb-panel { display:none; height:100%; }',
            '  .tb-panel.tb-panel-active { display:block; }',
            '  .tb-iframe { width:100%; height:100%; min-height:400px; border:none; display:block; }',
            '  .tb-inactive .tb-iframe { pointer-events:none; }',
            '  .tb-row { display:flex; align-items:flex-start; gap:12px; padding:10px 12px; border-bottom:1px solid #eee; }',
            '  .tb-row:last-child { border-bottom:none; }',
            // Satellite rows look like Info rows but aren't .tb-row, so
            // Save and wireRows don't treat them as modules
            '  .tb-sat-row { padding:10px 12px 10px 62px; border-bottom:1px solid #eee; }',
            '  .tb-sat-row:last-child { border-bottom:none; }',
            '  .tb-sat-msg { padding:20px; color:#999; font-size:13px; }',
            '  .tb-sat-select { padding:3px 5px; font-size:12px; border:1px solid #ccc; border-radius:3px; }',
            '  .tb-row-main { flex:1 1 auto; }',
            '  .tb-row-name { font-weight:bold; font-size:13px; }',
            '  .tb-row-controls { margin-top:6px; display:flex; flex-wrap:wrap; align-items:center; gap:8px; font-size:12px; color:#555; }',
            '  .tb-row-controls input[type=text], .tb-row-controls input[type=number], .tb-row-controls input[type=password], .tb-row-controls select { padding:3px 5px; font-size:12px; border:1px solid #ccc; border-radius:3px; }',
            '  .tb-row-controls button, .tb-pkg-bar button, .tb-cpu-settings { padding:4px 10px; font-size:12px; border:1px solid #ccc; border-radius:3px; background:#f7f7f7; cursor:pointer; }',
            '  .tb-row-controls button:hover:not(:disabled), .tb-pkg-bar button:hover, .tb-cpu-settings:hover { border-color:#1B8AED; color:#1B8AED; }',
            '  .tb-row-result { margin-top:6px; font-family:Verdana,Arial,sans-serif; font-size:12px; color:#777; white-space:pre-wrap; -webkit-user-select:text; -moz-user-select:text; -ms-user-select:text; user-select:text; }',
            '  .tb-row-result-monospace { margin-top:6px; font-family:Consolas,Monaco,"Courier New",monospace; font-size:14px; color:#777; white-space:pre-wrap; -webkit-user-select:text; -moz-user-select:text; -ms-user-select:text; user-select:text; }',
            '  .tb-toggle { width:38px; height:20px; position:relative; display:inline-block; flex:0 0 auto; }',
            '  .tb-toggle.tb-toggle-hidden { visibility:hidden; }',
            '  .tb-toggle input { opacity:0; width:0; height:0; }',
            '  .tb-toggle .tb-slider { position:absolute; inset:0; background:#ccc; border-radius:20px; cursor:pointer; transition:.15s; }',
            '  .tb-toggle .tb-slider:before { content:""; position:absolute; height:16px; width:16px; left:2px; top:2px; background:#fff; border-radius:50%; transition:.15s; }',
            '  .tb-toggle input:checked + .tb-slider { background:#1B8AED; }',
            '  .tb-toggle input:checked + .tb-slider:before { transform:translateX(18px); }',
            '  .tb-toggle.tb-toggle-unsupported .tb-slider { background:#e7b9c0; cursor:not-allowed; opacity:0.8; }',
            '  .tb-picker-backdrop { display:none; position:absolute; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.45); z-index:1000; align-items:center; justify-content:center; }',
            '  .tb-picker-backdrop.open { display:flex; }',
            '  .tb-picker { position:relative; background:#fff; color:#222; width:560px; max-width:90%; border-radius:6px; box-shadow:0 4px 24px rgba(0,0,0,0.35); display:flex; flex-direction:column; }',
            '  .tb-picker-header { padding:12px 16px; border-bottom:1px solid #eee; font-weight:bold; font-size:14px; display:flex; justify-content:space-between; align-items:center; }',
            '  .tb-picker-close { border:none; background:none; font-size:16px; cursor:pointer; color:#666; line-height:1; padding:4px; }',
            '  .tb-picker-close:hover { color:#000; }',
            '  .tb-picker-body { height:280px; min-height:280px; overflow-y:auto; padding:6px 0; }',
            '  .tb-picker-item { padding:7px 16px; cursor:pointer; font-size:13px; }',
            '  .tb-picker-item:hover { background:#f0f6ff; }',
            '  .tb-picker-msg { padding:16px; color:#888; font-size:13px; }',
            '  .tb-picker-footer { padding:12px 16px 16px 16px; border-top:1px solid #eee; display:flex; flex-direction:column; gap:8px; }',
            '  .tb-picker-path { align-self:flex-start; font-size:13px; color:#888; word-break:break-all; margin:8px 0; min-height:17px; }',
            '  .tb-picker-select { align-self:flex-end; padding:5px 18px; border:1px solid #1B8AED; background:#1B8AED; color:#fff; border-radius:4px; cursor:pointer; font-weight:bold; font-size:13px; }',
            '  .tb-picker-select:disabled { border-color:#ccc; background:#ccc; cursor:default; }',
            '  .tb-wolset-backdrop { display:none; position:absolute; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.45); z-index:1000; align-items:center; justify-content:center; }',
            '  .tb-wolset-backdrop.open { display:flex; }',
            '  .tb-wolset { position:relative; background:#fff; color:#222; width:480px; max-width:90%; border-radius:6px; box-shadow:0 4px 24px rgba(0,0,0,0.35); display:flex; flex-direction:column; }',
            '  .tb-wolset-header { padding:12px 16px; border-bottom:1px solid #eee; font-weight:bold; font-size:14px; display:flex; justify-content:space-between; align-items:center; }',
            '  .tb-wolset-close { border:none; background:none; font-size:16px; cursor:pointer; color:#666; line-height:1; padding:4px; }',
            '  .tb-wolset-close:hover { color:#000; }',
            '  .tb-wolset-body { max-height:320px; overflow-y:auto; padding:6px 0; }',
            '  .tb-wolset-item { display:block; padding:6px 16px; font-size:13px; cursor:pointer; }',
            '  .tb-wolset-item:hover { background:#f0f6ff; }',
            '  .tb-wolset-item input { margin-right:8px; }',
            '  .tb-wolset-msg { padding:16px; color:#888; font-size:13px; }',
            '  .tb-wolset-footer { padding:12px 16px 16px 16px; border-top:1px solid #eee; display:flex; justify-content:space-between; align-items:center; gap:12px; }',
            '  .tb-wolset-hint { font-size:12px; color:#888; }',
            '  .tb-wolset-save { padding:5px 18px; border:1px solid #1B8AED; background:#1B8AED; color:#fff; border-radius:4px; cursor:pointer; font-weight:bold; font-size:13px; flex:0 0 auto; }',
            '  .tb-wolset-save:disabled { opacity:0.5; cursor:default; }',
            '  .tb-cpu-header { align-items:center; flex:0 0 auto; }',
            '  .tb-cpu-header .tb-row-main { display:flex; align-items:center; }',
            '  .tb-cpu-settings { flex:0 0 auto; margin-left:auto; }',
            '  .tb-cpu-frame-wrap { flex:1 1 auto; min-height:0; }',
            '  .tb-cpu-disabled-msg { display:flex; align-items:center; justify-content:center; height:100%; color:#999; font-size:13px; padding:0 24px; text-align:center; }',
            '  .tb-panel[data-panel="cpu_usage"] { display:none; flex-direction:column; height:100%; }',
            '  .tb-panel[data-panel="cpu_usage"].tb-panel-active { display:flex; }',
            '  .tb-panel[data-panel="packages"] { display:none; flex-direction:column; height:100%; }',
            '  .tb-panel[data-panel="packages"].tb-panel-active { display:flex; }',
            '  .tb-panel[data-panel="snapshots"] { display:none; flex-direction:column; height:100%; }',
            '  .tb-panel[data-panel="snapshots"].tb-panel-active { display:flex; }',
            '  .tb-snap-frame-wrap { flex:1 1 auto; min-height:0; }',
            '  .tb-snap-frame-wrap .tb-iframe { min-height:0; }',
            '  .tb-snapset-backdrop { display:none; position:absolute; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.45); z-index:1000; align-items:center; justify-content:center; }',
            '  .tb-snapset-backdrop.open { display:flex; }',
            '  .tb-snapset { position:relative; background:#fff; color:#222; width:420px; max-width:90%; border-radius:6px; box-shadow:0 4px 24px rgba(0,0,0,0.35); display:flex; flex-direction:column; }',
            '  .tb-snapset-header { padding:12px 16px; border-bottom:1px solid #eee; font-weight:bold; font-size:14px; display:flex; justify-content:space-between; align-items:center; }',
            '  .tb-snapset-close { border:none; background:none; font-size:16px; cursor:pointer; color:#666; line-height:1; padding:4px; }',
            '  .tb-snapset-close:hover { color:#000; }',
            '  .tb-snapset-tools { padding:8px 16px 0 16px; display:flex; gap:8px; }',
            '  .tb-snapset-tools button { padding:3px 10px; font-size:12px; border:1px solid #ccc; border-radius:3px; background:#f7f7f7; cursor:pointer; }',
            '  .tb-snapset-tools button:hover { border-color:#1B8AED; color:#1B8AED; }',
            '  .tb-snapset-body { max-height:320px; overflow-y:auto; padding:6px 0; }',
            '  .tb-snapset-item { display:block; padding:6px 16px; font-size:13px; cursor:pointer; }',
            '  .tb-snapset-item:hover { background:#f0f6ff; }',
            '  .tb-snapset-item input { margin-right:8px; }',
            '  .tb-snapset-msg { padding:16px; color:#888; font-size:13px; }',
            '  .tb-snapset-footer { padding:12px 16px 16px 16px; border-top:1px solid #eee; display:flex; justify-content:space-between; align-items:center; gap:12px; }',
            '  .tb-snapset-hint { font-size:12px; color:#888; }',
            '  .tb-snapset-save { padding:5px 18px; border:1px solid #1B8AED; background:#1B8AED; color:#fff; border-radius:4px; cursor:pointer; font-weight:bold; font-size:13px; flex:0 0 auto; }',
            '  .tb-snapset-save:disabled { opacity:0.5; cursor:default; }',
            '  .tb-pkg-bar { flex:0 0 auto; display:flex; align-items:center; gap:8px; padding:8px 12px; border-bottom:1px solid #eee; }',
            '  .tb-pkg-frame-wrap { flex:1 1 auto; min-height:0; }',
            '  .tb-pkg-frame-wrap .tb-iframe { min-height:0; }',
            '  .tb-recent-backdrop { display:none; position:absolute; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.45); z-index:1000; align-items:center; justify-content:center; }',
            '  .tb-recent-backdrop.open { display:flex; }',
            '  .tb-recent { position:relative; background:#fff; color:#222; width:680px; max-width:94%; border-radius:6px; box-shadow:0 4px 24px rgba(0,0,0,0.35); display:flex; flex-direction:column; }',
            '  .tb-recent-header { padding:12px 16px; border-bottom:1px solid #eee; font-weight:bold; font-size:14px; display:flex; justify-content:space-between; align-items:center; }',
            '  .tb-recent-close { border:none; background:none; font-size:16px; cursor:pointer; color:#666; line-height:1; padding:4px; }',
            '  .tb-recent-close:hover { color:#000; }',
            '  .tb-recent-body { max-height:360px; min-height:120px; overflow:auto; padding:10px 16px; font-family:Verdana,Arial,sans-serif; font-size:12px; color:#555; white-space:pre-wrap; word-break:break-all; -webkit-user-select:text; -moz-user-select:text; -ms-user-select:text; user-select:text; }',
            '  .tb-row[data-module-id="failed_logins"] .tb-row-main { display:flex; flex-wrap:wrap; align-items:center; column-gap:12px; }',
            '  .tb-row[data-module-id="failed_logins"] .tb-row-name { flex:0 0 100%; }',
            '  .tb-row[data-module-id="failed_logins"] .tb-row-result { order:1; }',
            '  .tb-row[data-module-id="failed_logins"] .tb-row-controls { order:2; }',
            '  .tb-row[data-module-id="check_internet_access"] .tb-row-main { display:flex; flex-wrap:wrap; align-items:center; column-gap:12px; }',
            '  .tb-row[data-module-id="check_internet_access"] .tb-row-name { flex:0 0 100%; }',
            '  .tb-row[data-module-id="check_internet_access"] .tb-row-result { order:1; }',
            '  .tb-row[data-module-id="check_internet_access"] .tb-row-controls { order:2; margin-top:6px; }',
            '  .tb-fl-backdrop { display:none; position:absolute; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.45); z-index:1000; align-items:center; justify-content:center; }',
            '  .tb-fl-backdrop.open { display:flex; }',
            '  .tb-fl { position:relative; background:#fff; color:#222; width:680px; max-width:94%; border-radius:6px; box-shadow:0 4px 24px rgba(0,0,0,0.35); display:flex; flex-direction:column; }',
            '  .tb-fl-header { padding:12px 16px; border-bottom:1px solid #eee; font-weight:bold; font-size:14px; display:flex; justify-content:space-between; align-items:center; }',
            '  .tb-fl-close { border:none; background:none; font-size:16px; cursor:pointer; color:#666; line-height:1; padding:4px; }',
            '  .tb-fl-close:hover { color:#000; }',
            '  .tb-fl-bar { padding:8px 16px; border-bottom:1px solid #eee; display:flex; align-items:center; gap:8px; font-size:12px; color:#555; }',
            '  .tb-fl-bar select { padding:3px 5px; font-size:12px; border:1px solid #ccc; border-radius:3px; }',
            '  .tb-fl-note { margin-left:auto; color:#888; }',
            '  .tb-fl-body { max-height:360px; min-height:120px; overflow:auto; padding:0 16px 10px 16px; font-size:12px; color:#555; -webkit-user-select:text; -moz-user-select:text; -ms-user-select:text; user-select:text; }',
            '  .tb-fl-table { width:100%; border-collapse:collapse; }',
            '  .tb-fl-table th { position:sticky; top:0; background:#fff; text-align:left; padding:8px 10px 6px 0; border-bottom:1px solid #ddd; font-weight:bold; }',
            '  .tb-fl-table td { padding:4px 10px 4px 0; border-bottom:1px solid #f0f0f0; word-break:break-all; }',
            '  .tb-fl-table tr.tb-fl-recent td { background:#fff6d6; }',
            '  .tb-fl-svc-dsm { color:#1565c0; font-weight:normal; }',
            '  .tb-fl-svc-ssh { color:#e65100; font-weight:normal; }',
            '  .tb-fl-yes { color:#d32f2f; font-weight:normal; }',
            '  .tb-fl-disabled { color:inherit; }',
            '  .tb-fl-legend { display:inline-block; width:10px; height:10px; background:#fff6d6; border:1px solid #e0cf90; margin:0 4px 0 12px; vertical-align:middle; }',
            '  .tb-cpuset-backdrop { display:none; position:absolute; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.45); z-index:1000; align-items:center; justify-content:center; }',
            '  .tb-cpuset-backdrop.open { display:flex; }',
            '  .tb-cpuset { position:relative; background:#fff; color:#222; width:420px; max-width:90%; border-radius:6px; box-shadow:0 4px 24px rgba(0,0,0,0.35); display:flex; flex-direction:column; }',
            '  .tb-cpuset-header { padding:12px 16px; border-bottom:1px solid #eee; font-weight:bold; font-size:14px; display:flex; justify-content:space-between; align-items:center; }',
            '  .tb-cpuset-close { border:none; background:none; font-size:16px; cursor:pointer; color:#666; line-height:1; padding:4px; }',
            '  .tb-cpuset-close:hover { color:#000; }',
            '  .tb-cpuset-body { padding:10px; font-size:13px; }',
            '  .tb-cpuset-hint { font-size:12px; color:#888; margin-top:10px; }',
            '  .tb-cpuset-footer { padding:10px 10px 10px 10px; border-top:1px solid #eee; display:flex; justify-content:space-between; align-items:center; }',
            '  .tb-cpuset-savestatus { display:flex; align-items:center; gap:6px; font-size:13px; color:#888; }',
            '  .tb-cpuset-spinner { margin-right:0; }',
            '  .tb-cpuset-save { padding:5px 18px; border:1px solid #1B8AED; background:#1B8AED; color:#fff; border-radius:4px; cursor:pointer; font-weight:bold; font-size:13px; }',
            '  .tb-cpuset-save:disabled { opacity:0.5; cursor:default; }',
            '  .tb-backupset-backdrop { display:none; position:absolute; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.45); z-index:1000; align-items:center; justify-content:center; }',
            '  .tb-backupset-backdrop.open { display:flex; }',
            '  .tb-backupset { position:relative; background:#fff; color:#222; width:420px; max-width:90%; border-radius:6px; box-shadow:0 4px 24px rgba(0,0,0,0.35); display:flex; flex-direction:column; }',
            '  .tb-backupset-header { padding:12px 16px; border-bottom:1px solid #eee; font-weight:bold; font-size:14px; display:flex; justify-content:space-between; align-items:center; }',
            '  .tb-backupset-close { border:none; background:none; font-size:16px; cursor:pointer; color:#666; line-height:1; padding:4px; }',
            '  .tb-backupset-close:hover { color:#000; }',
            '  .tb-backupset-body { padding:10px; font-size:13px; }',
            '  .tb-backupset-body input[type=text], .tb-backupset-body select { padding:3px 5px; font-size:12px; border:1px solid #ccc; border-radius:3px; }',
            '  .tb-backupset-context { font-size:12px; color:#1B8AED; font-weight:bold; margin-bottom:8px; }',
            '  .tb-backupset-hint { font-size:12px; color:#888; margin-top:10px; }',
            '  .tb-backupset-footer { padding:10px 10px 10px 10px; border-top:1px solid #eee; display:flex; justify-content:space-between; align-items:center; }',
            '  .tb-backupset-savestatus { display:flex; align-items:center; gap:6px; font-size:13px; color:#888; }',
            '  .tb-backupset-spinner { margin-right:0; }',
            '  .tb-backupset-save { padding:5px 18px; border:1px solid #1B8AED; background:#1B8AED; color:#fff; border-radius:4px; cursor:pointer; font-weight:bold; font-size:13px; }',
            '  .tb-backupset-save:disabled { opacity:0.5; cursor:default; }',
            '  .tb-viewlog { width:720px; }',
            '  .tb-viewlog-text { margin:0; padding:8px; height:360px; overflow:auto; background:#f7f7f7; border:1px solid #ddd; border-radius:3px; font-family:Consolas,Menlo,monospace; font-size:12px; line-height:1.4; white-space:pre-wrap; word-break:break-all; user-select:text; -webkit-user-select:text; cursor:text; }',
            '  .tb-viewlog-btn { padding:5px 14px; border:1px solid #1B8AED; background:#fff; color:#1B8AED; border-radius:4px; cursor:pointer; font-weight:bold; font-size:13px; margin-left:6px; }',
            '</style>',
            '<div class="tb-body">',
            '  <div class="tb-toolbar">',
            '    <button type="button" class="tb-save" disabled>Save</button>',
            '    <button type="button" class="tb-refresh">Refresh</button>',
            '    <img class="tb-spinner" src="/webman/3rdparty/Syno_Toolbox/images/wait_triangle_blue_40p.gif" alt="" width="20" height="20">',
            '    <span class="tb-status"></span>',
            '  </div>',
            '  <div class="tb-tabs">',
            '    <button type="button" class="tb-tab tb-tab-active" data-category="info">Info</button>',
            '    <button type="button" class="tb-tab" data-category="satellite" style="display:none;">Satellite</button>',
            '    <button type="button" class="tb-tab" data-category="tools">Tools</button>',
            '    <button type="button" class="tb-tab" data-category="packages">Packages</button>',
            '    <button type="button" class="tb-tab" data-category="snapshots">Snapshots</button>',
            '    <button type="button" class="tb-tab" data-category="cpu_usage">CPU Usage</button>',
            '    <button type="button" class="tb-tab" data-category="help">Help</button>',
            '    <button type="button" class="tb-tab" data-category="about">About</button>',
            '  </div>',
            '  <div class="tb-list">',
            '    <div class="tb-panel tb-panel-active" data-panel="info"><div style="padding:20px;color:#999;">Loading&hellip;</div></div>',
            '    <div class="tb-panel" data-panel="satellite">',
            '      <div class="tb-pkg-bar">',
            '        <select class="tb-sat-select"></select>',
            '      </div>',
            '      <div class="tb-sat-body"></div>',
            '    </div>',
            '    <div class="tb-panel" data-panel="tools"></div>',
            '    <div class="tb-panel" data-panel="packages">',
            '      <div class="tb-pkg-bar">',
            '        <button type="button" class="tb-pkg-recent-installed">Recently Installed</button>',
            '        <button type="button" class="tb-pkg-recent-upgraded">Recently Upgraded</button>',
            '        <button type="button" class="tb-pkg-depends">Dependent Packages</button>',
            '        <button type="button" class="tb-pkg-volumes">Package Volumes</button>',
            '      </div>',
            '      <div class="tb-pkg-frame-wrap"></div>',
            '    </div>',
            '    <div class="tb-panel" data-panel="snapshots">',
            '      <div class="tb-pkg-bar">',
            '        <button type="button" class="tb-snap-settings">Settings</button>',
            '      </div>',
            '      <div class="tb-snap-frame-wrap"></div>',
            '    </div>',
            '    <div class="tb-panel" data-panel="cpu_usage">',
            '      <div class="tb-row tb-cpu-header" data-module-id="cpu_usage">',
            '        <label class="tb-toggle">',
            '          <input type="checkbox" class="tb-enabled">',
            '          <span class="tb-slider"></span>',
            '        </label>',
            '        <div class="tb-row-main">',
            '          <div class="tb-row-name">CPU Usage</div>',
            '        </div>',
            '        <button type="button" class="tb-cpu-settings">Settings</button>',
            '        <input type="hidden" class="tb-cpu-interval">',
            '      </div>',
            '      <div class="tb-cpu-frame-wrap"></div>',
            '    </div>',
            '    <div class="tb-panel" data-panel="help"></div>',
            '    <div class="tb-panel" data-panel="about"></div>',
            '  </div>',
            '  <div class="tb-picker-backdrop">',
            '    <div class="tb-picker">',
            '      <div class="tb-picker-header"><span>Select Folder</span><button type="button" class="tb-picker-close" aria-label="Close">\u00d7</button></div>',
            '      <div class="tb-picker-body"></div>',
            '      <div class="tb-picker-footer"><span class="tb-picker-path"></span><button type="button" class="tb-picker-select">Select This Folder</button></div>',
            '    </div>',
            '  </div>',
            '  <div class="tb-wolset-backdrop">',
            '    <div class="tb-wolset">',
            '      <div class="tb-wolset-header"><span>Hidden Devices</span><button type="button" class="tb-wolset-close" aria-label="Close">\u00d7</button></div>',
            '      <div class="tb-wolset-body"></div>',
            '      <div class="tb-wolset-footer"><span class="tb-wolset-hint">Checked devices are hidden from the Send WOL list</span><button type="button" class="tb-wolset-save">Save</button></div>',
            '    </div>',
            '  </div>',
            '  <div class="tb-snapset-backdrop">',
            '    <div class="tb-snapset">',
            '      <div class="tb-snapset-header"><span>Snapshot Check Settings</span><button type="button" class="tb-snapset-close" aria-label="Close">\u00d7</button></div>',
            '      <div class="tb-snapset-tools"><button type="button" class="tb-snapset-all">Select all</button><button type="button" class="tb-snapset-none">Select none</button></div>',
            '      <div class="tb-snapset-body"></div>',
            '      <div class="tb-snapset-footer"><span class="tb-snapset-hint">Only ticked shared folders are checked. New Btrfs shared folders are ticked by default.</span><span class="tb-snapset-status tb-snapset-hint"></span><button type="button" class="tb-snapset-save" disabled>Save</button></div>',
            '    </div>',
            '  </div>',
            '  <div class="tb-snapset-backdrop tb-flset-backdrop">',
            '    <div class="tb-snapset">',
            '      <div class="tb-snapset-header"><span>Failed Logins Settings</span><button type="button" class="tb-snapset-close tb-flset-close" aria-label="Close">\u00d7</button></div>',
            '      <div class="tb-snapset-body" style="padding:14px 16px;font-size:13px;"><label>Show the latest <select class="tb-flset-max"><option value="100">100</option><option value="200">200</option><option value="300">300</option><option value="400">400</option><option value="500">500</option></select> failed logins in View, however old they are.</label></div>',
            '      <div class="tb-snapset-footer"><span class="tb-snapset-hint">Older entries depend on Log Center keeping them.</span><span class="tb-snapset-status tb-snapset-hint tb-flset-status"></span><button type="button" class="tb-snapset-save tb-flset-save">Save</button></div>',
            '    </div>',
            '  </div>',
            '  <div class="tb-recent-backdrop">',
            '    <div class="tb-recent">',
            '      <div class="tb-recent-header"><span class="tb-recent-title"></span><button type="button" class="tb-recent-close" aria-label="Close">\u00d7</button></div>',
            '      <div class="tb-recent-body"></div>',
            '    </div>',
            '  </div>',
            '  <div class="tb-cpuset-backdrop">',
            '    <div class="tb-cpuset">',
            '      <div class="tb-cpuset-header"><span>CPU Usage Settings</span><button type="button" class="tb-cpuset-close" aria-label="Close">\u00d7</button></div>',
            '      <div class="tb-cpuset-body">',
            '        <label>Sample every:</label> <select class="tb-cpuset-minute"></select>',
            '        <div class="tb-cpuset-hint">Changing this and clicking Save updates the DSM Task Scheduler entry to match.</div>',
            '      </div>',
            '      <div class="tb-cpuset-footer">',
            '        <span class="tb-cpuset-savestatus">',
            '          <img class="tb-spinner tb-cpuset-spinner" src="/webman/3rdparty/Syno_Toolbox/images/wait_triangle_blue_40p.gif" alt="" width="16" height="16">',
            '          <span class="tb-cpuset-status"></span>',
            '        </span>',
            '        <button type="button" class="tb-cpuset-save">Save</button>',
            '      </div>',
            '    </div>',
            '  </div>',
            '  <div class="tb-backupset-backdrop">',
            '    <div class="tb-backupset">',
            '      <div class="tb-backupset-header"><span>Backup Transfer Settings</span><button type="button" class="tb-backupset-close" aria-label="Close">\u00d7</button></div>',
            '      <div class="tb-backupset-body">',
            '        <div class="tb-backupset-context"></div>',
            '        <label>Shared secret:</label> <input type="text" class="tb-backupset-secret" autocomplete="off" placeholder="No secret set" style="width:220px;">',
            '        <div class="tb-backupset-hint">Authenticates backup transfers between NAS running Syno Toolbox - set the same secret on every NAS involved.</div>',
            '        <div class="tb-backupset-keep-wrap" style="border-top:1px dashed #ddd;margin-top:12px;padding-top:8px;">',
            '          <label>Keep backups:</label> <select class="tb-backupset-keep"><option value="0">Unlimited</option><option value="10">Latest 10</option><option value="20">Latest 20</option><option value="30">Latest 30</option></select>',
            '          <div class="tb-backupset-hint">Per NAS and DSM version, including backups received from other NAS. Older ones are deleted after the next backup.</div>',
            '        </div>',
            '        <div class="tb-remote-block" data-prefix="remote_" style="border-top:1px dashed #ddd;margin-top:12px;padding-top:8px;">',
            '          <label><input type="checkbox" class="tb-remote-backup"> Remote backup</label>',
            '          <div class="tb-remote-fields" style="margin-top:4px;display:flex;flex-wrap:wrap;align-items:center;gap:6px;">',
            '            <select class="tb-remote-select" style="min-width:220px;"><option value="">Searching\u2026</option></select>',
            '            <input type="hidden" class="tb-remote-ip" value="">',
            '            <input type="hidden" class="tb-remote-port" value="">',
            '            <input type="hidden" class="tb-remote-label" value="">',
            '          </div>',
            '        </div>',
            '        <div class="tb-remote-block" data-prefix="remote2_" style="border-top:1px dashed #ddd;margin-top:8px;padding-top:8px;">',
            '          <label><input type="checkbox" class="tb-remote-backup"> 2nd remote backup</label>',
            '          <div class="tb-remote-fields" style="margin-top:4px;display:flex;flex-wrap:wrap;align-items:center;gap:6px;">',
            '            <select class="tb-remote-select" style="min-width:220px;"><option value="">Searching\u2026</option></select>',
            '            <input type="hidden" class="tb-remote-ip" value="">',
            '            <input type="hidden" class="tb-remote-port" value="">',
            '            <input type="hidden" class="tb-remote-label" value="">',
            '          </div>',
            '        </div>',
            '      </div>',
            '      <div class="tb-backupset-footer">',
            '        <span class="tb-backupset-savestatus">',
            '          <img class="tb-spinner tb-backupset-spinner" src="/webman/3rdparty/Syno_Toolbox/images/wait_triangle_blue_40p.gif" alt="" width="16" height="16">',
            '          <span class="tb-backupset-status"></span>',
            '        </span>',
            '        <button type="button" class="tb-backupset-save">Save</button>',
            '      </div>',
            '    </div>',
            '  </div>',
            '  <div class="tb-backupset-backdrop tb-viewlog-backdrop">',
            '    <div class="tb-backupset tb-viewlog">',
            '      <div class="tb-backupset-header"><span class="tb-viewlog-title">Log</span><button type="button" class="tb-backupset-close tb-viewlog-close" aria-label="Close">\u00d7</button></div>',
            '      <div class="tb-backupset-body"><pre class="tb-viewlog-text"></pre></div>',
            '      <div class="tb-backupset-footer">',
            '        <span class="tb-backupset-savestatus"><span class="tb-viewlog-status"></span></span>',
            '        <span><button type="button" class="tb-viewlog-btn tb-viewlog-copy">Copy</button><button type="button" class="tb-viewlog-btn tb-viewlog-refresh">Refresh</button></span>',
            '      </div>',
            '    </div>',
            '  </div>',
            '  <div class="tb-fl-backdrop">',
            '    <div class="tb-fl">',
            '      <div class="tb-fl-header"><span>Failed logins</span><button type="button" class="tb-fl-close" aria-label="Close">\u00d7</button></div>',
            '      <div class="tb-fl-bar"><label>Order:</label> <select class="tb-fl-sort"><option value="time">Newest first</option><option value="ip">Group by IP address</option></select><span class="tb-fl-legend"></span>last&nbsp;24&nbsp;hr<span class="tb-fl-note"></span></div>',
            '      <div class="tb-fl-body"></div>',
            '    </div>',
            '  </div>',
            '</div>'
        ].join("");
    },

    onAfterRender: function() {
        var el = this.body.dom;
        this.listEl = el.querySelector(".tb-list");
        this.infoPanel = el.querySelector('.tb-panel[data-panel="info"]');
        this.toolsPanel = el.querySelector('.tb-panel[data-panel="tools"]');
        this.satPanel = el.querySelector('.tb-panel[data-panel="satellite"]');
        this.satSelect = el.querySelector(".tb-sat-select");
        this.satBody = el.querySelector(".tb-sat-body");
        Ext.fly(this.satSelect).on("change", this.loadSatelliteInfo, this);
        this.packagesPanel = el.querySelector('.tb-panel[data-panel="packages"]');
        this.cpuUsagePanel = el.querySelector('.tb-panel[data-panel="cpu_usage"]');
        this.helpPanel = el.querySelector('.tb-panel[data-panel="help"]');
        this.aboutPanel = el.querySelector('.tb-panel[data-panel="about"]');
        this.statusEl = el.querySelector(".tb-status");
        this.spinnerEl = el.querySelector(".tb-spinner");
        this.saveBtn = el.querySelector(".tb-save");

        Ext.fly(el.querySelector(".tb-refresh")).on("click", (function() { this.loadState(false); }).createDelegate(this));
        Ext.fly(this.saveBtn).on("click", this.onSave, this);

        Ext.each(el.querySelectorAll(".tb-tab"), function(tabBtn) {
            Ext.fly(tabBtn).on("click", (function() { this.switchTab(tabBtn.getAttribute("data-category")); }).createDelegate(this));
        }, this);

        this.pickerBackdrop = el.querySelector(".tb-picker-backdrop");
        this.pickerBody = el.querySelector(".tb-picker-body");
        this.pickerPathEl = el.querySelector(".tb-picker-path");
        this.pickerSelectBtn = el.querySelector(".tb-picker-select");
        Ext.fly(el.querySelector(".tb-picker-close")).on("click", this.closeFolderPicker, this);
        Ext.fly(el.querySelector(".tb-picker-select")).on("click", this.pickerSelectCurrent, this);
        Ext.fly(this.pickerBackdrop).on("click", (function(ev) {
            if (ev.getTarget() === this.pickerBackdrop) { this.closeFolderPicker(); }
        }).createDelegate(this));

        this.wolsetBackdrop = el.querySelector(".tb-wolset-backdrop");
        this.wolsetBody = el.querySelector(".tb-wolset-body");
        Ext.fly(el.querySelector(".tb-wolset-close")).on("click", this.closeWolSettings, this);
        Ext.fly(el.querySelector(".tb-wolset-save")).on("click", this.saveWolSettings, this);
        Ext.fly(this.wolsetBackdrop).on("click", (function(ev) {
            if (ev.getTarget() === this.wolsetBackdrop) { this.closeWolSettings(); }
        }).createDelegate(this));

        this.pkgFrameWrap = el.querySelector(".tb-pkg-frame-wrap");
        this.recentBackdrop = el.querySelector(".tb-recent-backdrop");
        this.recentTitleEl = el.querySelector(".tb-recent-title");
        this.recentBodyEl = el.querySelector(".tb-recent-body");
        Ext.fly(el.querySelector(".tb-pkg-recent-installed")).on("click", (function() {
            this.openRecentModal("pkg_recent_installed", "Recently Installed");
        }).createDelegate(this));
        Ext.fly(el.querySelector(".tb-pkg-recent-upgraded")).on("click", (function() {
            this.openRecentModal("pkg_recent_upgraded", "Recently Upgraded");
        }).createDelegate(this));
        Ext.fly(el.querySelector(".tb-pkg-depends")).on("click", (function() {
            this.openRecentModal("pkg_depends", "Dependent Packages");
        }).createDelegate(this));
        Ext.fly(el.querySelector(".tb-pkg-volumes")).on("click", (function() {
            this.openRecentModal("pkg_volumes", "Package Volumes");
        }).createDelegate(this));
        Ext.fly(el.querySelector(".tb-recent-close")).on("click", this.closeRecentModal, this);
        Ext.fly(this.recentBackdrop).on("click", (function(ev) {
            if (ev.getTarget() === this.recentBackdrop) { this.closeRecentModal(); }
        }).createDelegate(this));

        this.flBackdrop = el.querySelector(".tb-fl-backdrop");
        this.flBodyEl = el.querySelector(".tb-fl-body");
        this.flSortEl = el.querySelector(".tb-fl-sort");
        this.flNoteEl = el.querySelector(".tb-fl-note");
        this.flsetBackdrop = el.querySelector(".tb-flset-backdrop");
        this.flsetMaxEl = el.querySelector(".tb-flset-max");
        this.flsetStatusEl = el.querySelector(".tb-flset-status");
        this.flsetSaveBtn = el.querySelector(".tb-flset-save");
        Ext.fly(el.querySelector(".tb-flset-close")).on("click", this.closeFailedLoginsSettings, this);
        Ext.fly(this.flsetSaveBtn).on("click", this.saveFailedLoginsSettings, this);
        Ext.fly(this.flsetBackdrop).on("click", (function(ev) {
            if (ev.getTarget() === this.flsetBackdrop) { this.closeFailedLoginsSettings(); }
        }).createDelegate(this));
        Ext.fly(el.querySelector(".tb-fl-close")).on("click", this.closeFailedLoginsModal, this);
        Ext.fly(this.flSortEl).on("change", this.renderFailedLogins, this);
        Ext.fly(this.flBackdrop).on("click", (function(ev) {
            if (ev.getTarget() === this.flBackdrop) { this.closeFailedLoginsModal(); }
        }).createDelegate(this));

        this.snapPanel = el.querySelector('.tb-panel[data-panel="snapshots"]');
        this.snapFrameWrap = el.querySelector(".tb-snap-frame-wrap");
        this.snapsetBackdrop = el.querySelector(".tb-snapset-backdrop");
        this.snapsetBody = el.querySelector(".tb-snapset-body");
        this.snapsetStatusEl = el.querySelector(".tb-snapset-status");
        this.snapsetSaveBtn = el.querySelector(".tb-snapset-save");
        Ext.fly(el.querySelector(".tb-snap-settings")).on("click", this.openSnapshotSettings, this);
        Ext.fly(el.querySelector(".tb-snapset-close")).on("click", this.closeSnapshotSettings, this);
        Ext.fly(this.snapsetSaveBtn).on("click", this.saveSnapshotSettings, this);
        Ext.fly(el.querySelector(".tb-snapset-all")).on("click", (function() { this.setAllSnapshotChecks(true); }).createDelegate(this));
        Ext.fly(el.querySelector(".tb-snapset-none")).on("click", (function() { this.setAllSnapshotChecks(false); }).createDelegate(this));
        Ext.fly(this.snapsetBackdrop).on("click", (function(ev) {
            if (ev.getTarget() === this.snapsetBackdrop) { this.closeSnapshotSettings(); }
        }).createDelegate(this));

        this.cpuFrameWrap = el.querySelector(".tb-cpu-frame-wrap");
        this.cpuEnabledCheckbox = el.querySelector('.tb-row[data-module-id="cpu_usage"] .tb-enabled');
        Ext.fly(this.cpuEnabledCheckbox).on("change", (function() {
            this.setDirty(true);
            this.refreshCPUUsageDisplay();
        }).createDelegate(this));
        this.cpusetBackdrop = el.querySelector(".tb-cpuset-backdrop");
        this.cpusetStatusEl = el.querySelector(".tb-cpuset-status");
        this.cpusetSpinnerEl = el.querySelector(".tb-cpuset-spinner");
        this.cpusetMinuteSelect = el.querySelector(".tb-cpuset-minute");
        // DSM's own Task Scheduler UI only offers these 7 values for a
        // minute-repeat schedule (confirmed on both DSM6 and DSM7) -
        // matching that exactly rather than an arbitrary 1-60 range,
        // since task_setup.sh's --interval-type=minute rejects anything
        // outside this set too.
        [1, 5, 10, 15, 20, 25, 30].forEach((function(m) {
            var opt = document.createElement("option");
            opt.value = m;
            opt.textContent = m + (m === 1 ? " minute" : " minutes");
            this.cpusetMinuteSelect.appendChild(opt);
        }).bind(this));
        Ext.fly(el.querySelector(".tb-cpu-settings")).on("click", this.openCPUUsageSettings, this);
        Ext.fly(el.querySelector(".tb-cpuset-close")).on("click", this.closeCPUUsageSettings, this);
        Ext.fly(el.querySelector(".tb-cpuset-save")).on("click", this.saveCPUUsageSettings, this);
        Ext.fly(this.cpusetBackdrop).on("click", (function(ev) {
            if (ev.getTarget() === this.cpusetBackdrop) { this.closeCPUUsageSettings(); }
        }).createDelegate(this));

        this.backupsetBackdrop = el.querySelector(".tb-backupset-backdrop");
        this.backupsetStatusEl = el.querySelector(".tb-backupset-status");
        this.backupsetSpinnerEl = el.querySelector(".tb-backupset-spinner");
        this.backupsetSecretInput = el.querySelector(".tb-backupset-secret");
        this.backupsetKeepWrap = el.querySelector(".tb-backupset-keep-wrap");
        this.backupsetKeepSelect = el.querySelector(".tb-backupset-keep");
        Ext.fly(el.querySelector(".tb-backupset-close")).on("click", this.closeBackupSettings, this);
        Ext.fly(el.querySelector(".tb-backupset-save")).on("click", this.saveBackupSettings, this);
        Ext.fly(this.backupsetBackdrop).on("click", (function(ev) {
            if (ev.getTarget() === this.backupsetBackdrop) { this.closeBackupSettings(); }
        }).createDelegate(this));

        this.viewlogBackdrop = el.querySelector(".tb-viewlog-backdrop");
        this.viewlogTitleEl = el.querySelector(".tb-viewlog-title");
        this.viewlogTextEl = el.querySelector(".tb-viewlog-text");
        this.viewlogStatusEl = el.querySelector(".tb-viewlog-status");
        Ext.fly(el.querySelector(".tb-viewlog-close")).on("click", this.closeViewLog, this);
        Ext.fly(el.querySelector(".tb-viewlog-refresh")).on("click", function() { this.loadViewLog(); }, this);
        Ext.fly(el.querySelector(".tb-viewlog-copy")).on("click", this.copyViewLog, this);
        Ext.fly(this.viewlogBackdrop).on("click", (function(ev) {
            if (ev.getTarget() === this.viewlogBackdrop) { this.closeViewLog(); }
        }).createDelegate(this));

        // DSM's desktop chrome suppresses the native right-click menu
        // globally (likely a document-level listener, same instinct as
        // the user-select:none override above). Stopping propagation
        // here keeps it from reaching that handler, so Copy etc. shows
        // up normally over our own content.
        Ext.fly(el).on("contextmenu", function(ev) { ev.stopPropagation(); });

        // Same idea for text selection itself (reported broken on DSM 6):
        // if DSM's chrome also listens for selectstart globally and calls
        // preventDefault, our user-select:text CSS can't override that at
        // the JS level - stopping propagation here keeps the event from
        // ever reaching that listener.
        Ext.fly(el).on("selectstart", function(ev) { ev.stopPropagation(); });

        // Click-to-front for iframe content (Packages, Snapshots, CPU Usage,
        // Help, About). A click inside an iframe goes to the iframe's own
        // document and never reaches DSM's window-activation handler in this
        // document, so a partly covered window stays behind. While this
        // window is inactive the "tb-inactive" class makes the iframes
        // click-through (pointer-events:none); the click then lands on the
        // element underneath, bubbles up as normal, and DSM brings the
        // window to the front. Once active the class is removed and the
        // iframes are interactive again.
        this.tbBodyEl = el;
        this.on("activate", this.tbMarkActive, this);
        this.on("deactivate", this.tbMarkInactive, this);
        // Clicking inside our own window (outside the iframes) means it is
        // about to be, or already is, the active one.
        Ext.fly(el).on("mousedown", this.tbMarkActive, this);
        // Fallback in case activate/deactivate don't fire: a mousedown
        // anywhere else in the DSM desktop document means another window
        // or the desktop was clicked, so ours is no longer active.
        this.tbDocMouseDown = (function(ev) {
            if (this.el && !this.el.dom.contains(ev.getTarget())) { this.tbMarkInactive(); }
        }).createDelegate(this);
        Ext.getDoc().on("mousedown", this.tbDocMouseDown);

        this.loadState(true);
    },

    tbMarkActive: function() {
        if (this.tbBodyEl) { Ext.fly(this.tbBodyEl).removeClass("tb-inactive"); }
    },

    tbMarkInactive: function() {
        if (this.tbBodyEl) { Ext.fly(this.tbBodyEl).addClass("tb-inactive"); }
    },

    switchTab: function(category) {
        var el = this.body.dom;
        Ext.each(el.querySelectorAll(".tb-tab"), function(tabBtn) {
            Ext.fly(tabBtn)[tabBtn.getAttribute("data-category") === category ? "addClass" : "removeClass"]("tb-tab-active");
        });
        Ext.each(el.querySelectorAll(".tb-panel"), function(panelEl) {
            Ext.fly(panelEl)[panelEl.getAttribute("data-panel") === category ? "addClass" : "removeClass"]("tb-panel-active");
        });
        if (category === "packages") { this.ensurePackagesLoaded(); }
        if (category === "satellite") { this.ensureSatelliteLoaded(); }
        if (category === "snapshots") { this.ensureSnapshotsLoaded(); }
        if (category === "cpu_usage") { this.refreshCPUUsageDisplay(); }
        if (category === "help") { this.ensureHelpLoaded(); }
        if (category === "about") { this.ensureAboutLoaded(); }

        // .tb-list's overflow:auto is needed for tabs like Info/Tools
        // that can have more rows than fit - but CPU Usage always
        // exactly fills its space by design (flexbox), so any
        // scrollbar there is a sub-pixel rounding artifact, never
        // legitimate overflow. Force it off specifically for this tab
        // instead of chasing an exact zero-overflow layout.
        this.listEl.style.overflow = (category === "cpu_usage" || category === "packages" || category === "snapshots") ? "hidden" : "";
    },

    // ---------------------------------------------------------------
    // Satellite tab: SRM mesh satellites. The tab stays hidden unless the
    // router has satellites in mesh.conf (reading that needs no SSH). A
    // satellite is only contacted when the tab is showing, one at a time.
    // satReqId discards a response that arrives after a newer request.
    // ---------------------------------------------------------------
    loadSatelliteList: function() {
        this.satLoaded = false;
        SYNO.SDS.Syno_Toolbox.apiCall("listsatellites", {}, (function(resp) {
            if (!this.satSelect) { return; }
            var list = (resp && resp.success && resp.result) || [];
            var tabBtn = this.body.dom.querySelector('.tb-tab[data-category="satellite"]');
            var previous = this.satSelect.value;
            tabBtn.style.display = list.length ? "" : "none";
            this.satSelect.innerHTML = list.map(function(s) {
                // The default name already starts with the model, e.g. MR2200ac-XXXXXX
                var label = s.name || s.serial;
                return '<option value="' + Ext.util.Format.htmlEncode(s.serial) + '">' + Ext.util.Format.htmlEncode(label) + '</option>';
            }).join("");
            if (list.some(function(s) { return s.serial === previous; })) { this.satSelect.value = previous; }
            var showing = this.satPanel.className.indexOf("tb-panel-active") !== -1;
            if (showing && !list.length) { this.switchTab("info"); }
            else if (showing) { this.loadSatelliteInfo(); }
        }).createDelegate(this));
    },

    ensureSatelliteLoaded: function() {
        if (this.satLoaded) { return; }
        this.loadSatelliteInfo();
    },

    loadSatelliteInfo: function() {
        var serial = this.satSelect.value;
        var reqId = (this.satReqId = (this.satReqId || 0) + 1);
        if (!serial) { return; }
        this.satLoaded = true;
        this.satBody.innerHTML = '<div class="tb-sat-msg">Loading\u2026</div>';
        SYNO.SDS.Syno_Toolbox.apiCall("satelliteinfo", { serial: serial }, (function(resp) {
            if (reqId !== this.satReqId || !this.satBody) { return; }
            var result = resp && resp.success && resp.result;
            if (!result || result.offline) {
                var msg = result ? "Offline" : ((resp && resp.message) || "Could not read satellite information");
                this.satLoaded = false;  // try again on the next visit
                this.satBody.innerHTML = '<div class="tb-sat-msg">' + Ext.util.Format.htmlEncode(msg) + '</div>';
                return;
            }
            this.satBody.innerHTML = result.sections.map(function(s) {
                return '<div class="tb-sat-row"><div class="tb-row-name">' + Ext.util.Format.htmlEncode(s.name) +
                    '</div><div class="tb-row-result tb-row-result-monospace">' + Ext.util.Format.htmlEncode(s.text) + '</div></div>';
            }).join("");
        }).createDelegate(this));
    },

    // ---------------------------------------------------------------
    // Snapshots tab: bin/modules/snapshot_check.sh prints a complete
    // HTML document, fetched through the ordinary authenticated `run`
    // action (module id snapshot_check) and shown in an iframe via
    // srcdoc. Deliberately NOT a separate text/html api.cgi action like
    // pkgupdateshtml/cpuusagehtml: those are open to anyone because an
    // iframe can't send DSM's X-SYNO-TOKEN, and this page lists which
    // shares lack immutable snapshots. The iframe is sandboxed with no
    // permissions - the page needs no scripts.
    //
    // The check takes a few seconds (several synology commands per
    // share), so it only runs when the tab is opened with no current
    // result, and Refresh marks the result stale (re-running at once
    // if this tab is the one being looked at). snapReqId discards a
    // response that arrives after a newer request started.
    // ---------------------------------------------------------------
    ensureSnapshotsLoaded: function() {
        if (this.snapLoaded) { return; }
        this.loadSnapshots();
    },

    loadSnapshots: function() {
        var reqId = (this.snapReqId = (this.snapReqId || 0) + 1);
        this.snapLoaded = true;
        this.snapFrameWrap.innerHTML =
            '<div style="display:flex;align-items:center;justify-content:center;height:100%;color:#888;font-size:13px;">' +
            '<img src="/webman/3rdparty/Syno_Toolbox/images/wait_triangle_blue_40p.gif" alt="" width="28" height="28" style="margin-right:10px;">' +
            'Checking snapshots&hellip;</div>';

        SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: "snapshot_check" }, (function(resp) {
            if (reqId !== this.snapReqId) { return; }
            if (resp && resp.success && resp.result) {
                var frame = document.createElement("iframe");
                frame.className = "tb-iframe";
                frame.setAttribute("sandbox", "");
                frame.srcdoc = resp.result;
                this.snapFrameWrap.innerHTML = "";
                this.snapFrameWrap.appendChild(frame);
            } else {
                this.snapLoaded = false;   // let the next visit try again
                var msg = document.createElement("div");
                msg.style.cssText = "display:flex;align-items:center;justify-content:center;height:100%;color:#c00;font-size:13px;padding:0 24px;text-align:center;";
                // textContent, not innerHTML - the message may carry command output
                msg.textContent = "Snapshot check failed: " + ((resp && resp.message) || "no output");
                this.snapFrameWrap.innerHTML = "";
                this.snapFrameWrap.appendChild(msg);
            }
        }).createDelegate(this));
    },

    // ---------------------------------------------------------------
    // Snapshots Settings window: pick which shared folders the check
    // looks at. Same idea as the WOL "Hidden Devices" window, but the
    // saved list is the UNticked folders (conf key
    // snapshot_check_excluded, a pipe-separated list), so a Btrfs
    // shared folder created later is ticked - checked - by default.
    //
    // The checklist comes from the hidden snapshot_shares module
    // (snapshot_check.sh --list: Btrfs shares only) through the
    // ordinary `run` action. Save sends ONLY snapshot_check_excluded
    // - the backend's save writes just the keys it is given, so this
    // doesn't commit anything else that is waiting on the toolbar's
    // own Save button - then re-runs the check.
    // ---------------------------------------------------------------
    getSnapExcluded: function() {
        var mod = this.findModule("snapshot_check");
        var raw = (mod && mod.current_fields && mod.current_fields.excluded) || "";
        return raw.split("|").filter(function(n) { return n !== ""; });
    },

    setAllSnapshotChecks: function(checked) {
        Ext.each(this.snapsetBody.querySelectorAll(".tb-snapset-check"), function(cb) { cb.checked = checked; });
    },

    openSnapshotSettings: function() {
        var reqId = (this.snapsetReqId = (this.snapsetReqId || 0) + 1);
        this.snapsetBody.innerHTML = '<div class="tb-snapset-msg">Loading\u2026</div>';
        this.snapsetStatusEl.textContent = "";
        this.snapsetSaveBtn.disabled = true;
        Ext.fly(this.snapsetBackdrop).addClass("open");

        SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: "snapshot_shares" }, (function(resp) {
            if (reqId !== this.snapsetReqId) { return; }
            var names = null;
            if (resp && resp.success) {
                try { names = JSON.parse(resp.result); } catch (e) { names = null; }
            }
            if (!Array.isArray(names)) {
                this.snapsetBody.innerHTML = '<div class="tb-snapset-msg">Could not list shared folders: ' +
                    Ext.util.Format.htmlEncode((resp && resp.message) || "unexpected response") + '</div>';
                return;
            }
            if (!names.length) {
                this.snapsetBody.innerHTML = '<div class="tb-snapset-msg">No shared folders on a Btrfs volume.</div>';
                return;
            }
            var excluded = this.getSnapExcluded();
            this.snapsetBody.innerHTML = names.map(function(name) {
                var checked = excluded.indexOf(name) === -1 ? " checked" : "";
                return '<label class="tb-snapset-item"><input type="checkbox" class="tb-snapset-check" value="' +
                    Ext.util.Format.htmlEncode(name) + '"' + checked + '> ' +
                    Ext.util.Format.htmlEncode(name) + '</label>';
            }).join("");
            this.snapsetSaveBtn.disabled = false;
        }).createDelegate(this));
    },

    closeSnapshotSettings: function() {
        this.snapsetReqId = (this.snapsetReqId || 0) + 1;
        Ext.fly(this.snapsetBackdrop).removeClass("open");
    },

    saveSnapshotSettings: function() {
        var excluded = [];
        Ext.each(this.snapsetBody.querySelectorAll(".tb-snapset-check"), function(cb) {
            if (!cb.checked) { excluded.push(cb.value); }
        });
        var value = excluded.join("|");

        this.snapsetSaveBtn.disabled = true;
        this.snapsetStatusEl.textContent = "Saving\u2026";
        SYNO.SDS.Syno_Toolbox.apiCall("save", { form_json: Ext.encode({ snapshot_check_excluded: value }) }, "POST", (function(saveResp) {
            if (!saveResp || !saveResp.success) {
                this.snapsetSaveBtn.disabled = false;
                this.snapsetStatusEl.textContent = (saveResp && saveResp.message) || "Failed to save";
                return;
            }
            // keep the module's cached state in step, so reopening Settings
            // before the next Refresh shows what was just saved
            var mod = this.findModule("snapshot_check");
            if (mod) {
                mod.current_fields = mod.current_fields || {};
                mod.current_fields.excluded = value;
            }
            this.closeSnapshotSettings();
            this.loadSnapshots();
        }).createDelegate(this));
    },

    // ---------------------------------------------------------------
    // Packages tab button row: each button runs a hidden module
    // (pkg_recent_installed / pkg_recent_upgraded, both bin/modules/
    // pkg_recent.sh) through the ordinary `run` action - same pattern
    // as disable_ssh_root - and shows its output in a modal. Output is
    // fetched on click, so nothing extra runs on open/Refresh.
    // recentReqId discards a late response if the modal was closed or
    // switched to the other button in the meantime.
    // ---------------------------------------------------------------
    openRecentModal: function(moduleId, title) {
        var reqId = (this.recentReqId = (this.recentReqId || 0) + 1);
        this.recentTitleEl.textContent = title;
        this.recentBodyEl.textContent = "Loading\u2026";
        Ext.fly(this.recentBackdrop).addClass("open");

        SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: moduleId }, (function(resp) {
            if (reqId !== this.recentReqId) { return; }
            // textContent, not innerHTML - log lines are untrusted text
            this.recentBodyEl.textContent = (resp && resp.success)
                ? (resp.result || "(no output)")
                : "Error: " + ((resp && resp.message) || "unknown");
        }).createDelegate(this));
    },

    closeRecentModal: function() {
        this.recentReqId = (this.recentReqId || 0) + 1;
        Ext.fly(this.recentBackdrop).removeClass("open");
    },

    // [View] on the Failed Logins row: fetches failed_logins_list (JSON as a
    // string in resp.result), then builds the table with textContent only -
    // usernames are attacker-controlled. flReqId discards a late response
    // if the modal was closed in the meantime.
    openFailedLoginsModal: function() {
        var reqId = (this.flReqId = (this.flReqId || 0) + 1);
        this.flRows = [];
        this.flTotal = 0;
        this.flRecovered = 0;
        this.flSortEl.value = "time";
        this.flNoteEl.textContent = "";
        this.flNoteEl.title = "";
        this.flBodyEl.textContent = "Loading\u2026";
        Ext.fly(this.flBackdrop).addClass("open");

        SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: "failed_logins_list" }, (function(resp) {
            if (reqId !== this.flReqId) { return; }
            if (!resp || !resp.success) {
                this.flBodyEl.textContent = "Error: " + ((resp && resp.message) || "unknown");
                return;
            }
            var data = null;
            try { data = Ext.decode(resp.result); } catch (e) { data = null; }
            if (!data || !Ext.isArray(data.rows)) {
                // script printed a plain-text message (e.g. cannot read the log)
                this.flBodyEl.textContent = resp.result || "(no output)";
                return;
            }
            this.flRows = data.rows;
            this.flTotal = data.total || data.rows.length;
            this.flRecovered = data.recovered || 0;
            this.renderFailedLogins();
            // Entries can age out of the 24 hr window after the row was last
            // run. If the modal now disagrees with the row, refresh the row.
            if ((this.flTotal !== (this.flCount || 0) || (data.recent || 0) !== (this.flRecent || 0)) && this.listEl) {
                var flRow = this.listEl.querySelector('.tb-row[data-module-id="failed_logins"]');
                var flChk = flRow && flRow.querySelector(".tb-enabled");
                if (flRow && flChk && flChk.checked) { this.runModule("failed_logins", flRow); }
            }
        }).createDelegate(this));
    },

    closeFailedLoginsModal: function() {
        this.flReqId = (this.flReqId || 0) + 1;
        Ext.fly(this.flBackdrop).removeClass("open");
    },

    // Sort key so IPv4 addresses order numerically and group together.
    ipKey: function(ip) {
        var m = /^(\d+)\.(\d+)\.(\d+)\.(\d+)$/.exec(ip || "");
        if (!m) { return "1" + (ip || ""); }
        return "0" + [m[1], m[2], m[3], m[4]].map(function(n) { return ("000" + n).slice(-3); }).join(".");
    },

    renderFailedLogins: function() {
        var self = this;
        var rows = (this.flRows || []).slice();
        if (this.flSortEl.value === "ip") {
            rows.sort(function(a, b) {
                var ka = self.ipKey(a.ip), kb = self.ipKey(b.ip);
                if (ka !== kb) { return ka < kb ? -1 : 1; }
                return a.time < b.time ? 1 : (a.time > b.time ? -1 : 0);   // newest first within an IP
            });
        }
        var flNote = this.flTotal > rows.length
            ? "Showing latest " + rows.length + " of " + this.flTotal : "";
        // Rows the Connection log no longer holds, recovered from Syno
        // Toolbox's own history and Log Center's Settings History (see
        // failed_logins.sh)
        if (this.flRecovered > 0) {
            flNote += (flNote ? ". " : "") + this.flRecovered + " recovered from history";
        }
        this.flNoteEl.textContent = flNote;
        this.flNoteEl.title = this.flRecovered > 0
            ? "DSM has reset its Connection log, so these older entries come from Syno Toolbox's own history and Log Center's Settings History. Settings History times are when Log Center detected the login, and for those entries Account exists is checked now."
            : "";

        if (!rows.length) {
            this.flBodyEl.textContent = "No failed login attempts recorded";
            return;
        }
        var table = document.createElement("table");
        table.className = "tb-fl-table";
        var headRow = table.createTHead().insertRow();
        ["Time", "Service", "Username", "IP address", "Account exists"].forEach(function(h) {
            var th = document.createElement("th");
            th.textContent = h;
            headRow.appendChild(th);
        });
        var tbody = document.createElement("tbody");
        rows.forEach(function(r) {
            var tr = tbody.insertRow();
            if (r.recent) { tr.className = "tb-fl-recent"; }
            var acct = !r.known ? "No" : (r.account === "deleted" ? "No (deleted)" : (r.account === "disabled" ? "Yes (disabled)" : (r.account === "enabled" ? "Yes (enabled)" : "Yes")));
            [r.time, r.service, r.username, r.ip, acct].forEach(function(v, i) {
                var td = tr.insertCell();
                td.textContent = v;
                if (i === 1) { td.className = v === "SSH" ? "tb-fl-svc-ssh" : (v === "DSM" || v === "SRM" ? "tb-fl-svc-dsm" : ""); }
                if (i === 4 && r.known) { td.className = (r.account === "disabled" || r.account === "deleted") ? "tb-fl-disabled" : "tb-fl-yes"; }
            });
        });
        table.appendChild(tbody);
        this.flBodyEl.innerHTML = "";
        this.flBodyEl.appendChild(table);
    },

    // Packages shows the live pkg_updates.html written by pkg_updates.sh
    // (run when the window opens and again on every Refresh - see
    // loadState below; nothing runs it at package start anymore).
    // Unlike Help/About's static docs, this content goes stale, so first
    // visit just shows whatever was last generated; reloadPackagesPanel()
    // is what forces a fresh iframe load, called again once that run
    // completes.
    ensurePackagesLoaded: function() {
        if (this.pkgFrameWrap.firstChild) { return; }
        if (this.pkgError) { this.showPackagesError(this.pkgError); return; }
        this.reloadPackagesPanel();
    },

    // Shown when the pkg_updates run failed. Without this the iframe's
    // fallback page (a spinner, for "file not generated yet") is all that
    // is ever displayed, so a failing pkg_updates.sh looks like an endless
    // "Loading...". textContent, not innerHTML - the message is script output.
    showPackagesError: function(msg) {
        var div = document.createElement("div");
        div.style.cssText = "height:100%;box-sizing:border-box;overflow:auto;padding:16px 24px;color:#c00;font-size:13px;white-space:pre-wrap;word-break:break-all;-webkit-user-select:text;-moz-user-select:text;-ms-user-select:text;user-select:text;";
        div.textContent = "Package check failed: " + msg;
        this.pkgFrameWrap.innerHTML = "";
        this.pkgFrameWrap.appendChild(div);
    },

    // Shown immediately on Refresh, before the run's response comes
    // back - see loadState. Same spinner image as the toolbar's own
    // "Loading..." indicator (.tb-spinner), rather than a second,
    // differently-styled spinner just for this panel.
    showPackagesLoading: function() {
        this.pkgFrameWrap.innerHTML =
            '<div style="display:flex;align-items:center;justify-content:center;height:100%;color:#888;font-size:13px;">' +
            '<img src="/webman/3rdparty/Syno_Toolbox/images/wait_triangle_blue_40p.gif" alt="" width="28" height="28" style="margin-right:10px;">' +
            'Loading&hellip;</div>';
    },

    // Loads api.cgi's pkgupdateshtml action directly as the iframe
    // document - that action sends a real text/html header (see
    // api.cgi), unlike every other action's JSON envelope, since an
    // iframe needs an actual HTML document, not JSON to parse.
    reloadPackagesPanel: function() {
        this.pkgFrameWrap.innerHTML = '<iframe class="tb-iframe" src="' +
            SYNO.SDS.Syno_Toolbox.API_PATH + '?action=pkgupdateshtml&_ts=' + new Date().getTime() + '"></iframe>';
    },

    // Syncs the toggle + hidden interval field from getstate's fresh
    // module data - called after every renderList() (initial open,
    // Refresh, and post-save), mirroring what renderRow() would do for
    // a normal row's initial checked/value state.
    applyCPUUsageState: function() {
        var mod = this.findModule("cpu_usage");
        if (!mod || !this.cpuEnabledCheckbox) { return; }
        this.cpuEnabledCheckbox.checked = mod.current_enabled === "yes";
        var intervalEl = this.body.dom.querySelector(".tb-cpu-interval");
        if (intervalEl) {
            intervalEl.value = (mod.current_fields && mod.current_fields.minute) ||
                (mod.schedule && mod.schedule.default_repeat_minute) || 5;
        }
        this.refreshCPUUsageDisplay();
    },

    // CPU Usage shows the static cpu_chart.html written by
    // generate_cpu_chart.sh, which cpu_usage.sh's own Task Scheduler
    // task keeps up to date on its own - unlike Packages, nothing here
    // ever needs a privileged "run" call from the UI, since the file's
    // freshness doesn't depend on this window being open. Because of
    // that, cpu_usage is special-cased out of wireRows'/refreshAfterSave's
    // generic live-module run-on-toggle logic (see those functions) -
    // toggling this checkbox should only show/hide the frame locally,
    // never trigger a sample.
    //
    // Reads the checkbox's own current DOM state rather than a cached
    // JS variable, so it's always correct regardless of whether it was
    // just toggled, just loaded from getstate, or just saved.
    refreshCPUUsageDisplay: function() {
        if (!this.cpuFrameWrap || !this.cpuEnabledCheckbox) { return; }
        if (this.cpuEnabledCheckbox.checked) {
            this.cpuFrameWrap.innerHTML = '<iframe class="tb-iframe" src="' +
                SYNO.SDS.Syno_Toolbox.API_PATH + '?action=cpuusagehtml&_ts=' + new Date().getTime() + '"></iframe>';
        } else {
            this.cpuFrameWrap.innerHTML =
                '<div class="tb-cpu-disabled-msg">CPU usage logging is turned off. Enable it and click Save to start logging CPU usage.</div>';
        }
    },

    // ---------------------------------------------------------------
    // CPU Usage Settings modal - same persistence pattern as the WOL
    // Settings modal (saveWolSettings): write the chosen value into a
    // hidden field on the row, then go through the normal full-form
    // save() rather than a partial one. Persists to toolbox.conf via
    // cpu_usage_minute, which synotoolbox_api.sh's save action reads
    // (via the generic sync_scheduled_task) to create/update the real
    // DSM Task Scheduler entry - confirmed working on both DSM6/7.
    // ---------------------------------------------------------------
    openCPUUsageSettings: function() {
        var intervalEl = this.body.dom.querySelector(".tb-cpu-interval");
        var current = (intervalEl && parseInt(intervalEl.value, 10)) || 5;
        this.cpusetMinuteSelect.value = current;
        if (this.cpusetStatusEl) { this.cpusetStatusEl.textContent = ""; }
        Ext.fly(this.cpusetBackdrop).addClass("open");
    },

    closeCPUUsageSettings: function() {
        Ext.fly(this.cpusetBackdrop).removeClass("open");
    },

    saveCPUUsageSettings: function() {
        var intervalEl = this.body.dom.querySelector(".tb-cpu-interval");
        if (!intervalEl) { this.closeCPUUsageSettings(); return; }
        intervalEl.value = this.cpusetMinuteSelect.value;

        var saveBtn = this.cpusetBackdrop.querySelector(".tb-cpuset-save");
        saveBtn.disabled = true;
        if (this.cpusetStatusEl) { this.cpusetStatusEl.textContent = "Saving\u2026"; }
        if (this.cpusetSpinnerEl) { Ext.fly(this.cpusetSpinnerEl).addClass("show"); }

        var formData = this.collectFormJson();
        SYNO.SDS.Syno_Toolbox.apiCall("save", { form_json: Ext.encode(formData) }, "POST", (function(saveResp) {
            saveBtn.disabled = false;
            if (this.cpusetSpinnerEl) { Ext.fly(this.cpusetSpinnerEl).removeClass("show"); }
            if (!saveResp || !saveResp.success) {
                if (this.cpusetStatusEl) { this.cpusetStatusEl.textContent = (saveResp && saveResp.message) || "Failed to save"; }
                return;
            }
            if (this.cpusetStatusEl) { this.cpusetStatusEl.textContent = ""; }
            this.setDirty(false);
            this.closeCPUUsageSettings();
        }).createDelegate(this));
    },

    // ---------------------------------------------------------------
    // Backup Transfer Settings modal - one modal, opened from three
    // different rows (DSM Configuration Backup, Backup Synoboot Image,
    // Backup MTD Image). The shared secret (config_backup_shared_secret)
    // really is global - one value, used by all three, all NAS. The two
    // remote destinations are NOT global, each of the three tools has 
    // its own pair, stored under its own module id(config_backup_remote_*,
    // synoboot_backup_remote_*, mtd_backup_remote_*) - getstate/save need
    // no changes for this, since both are already fully generic over
    // "${id}_*" keys.
    //
    // this.backupsetActiveModId tracks which module's destinations are
    // currently loaded into the modal, so Save (and an ordinary main-
    // toolbar Save, via collectFormJson) know which module's keys to
    // write the remote-block fields under. It defaults to
    // "config_backup" and gets reset there on every Refresh (see
    // wireConfigBackupRow) - opening Synoboot's or MTD's own Settings
    // switches it until the next Refresh or a different Settings click.
    // The secret itself is untouched by any of this - it's read from/
    // written to config_backup's own hidden .tb-backup-secret field
    // regardless of which module is active, since there's exactly one
    // shared value and one DOM location for it.
    // ---------------------------------------------------------------
    seedBackupSettingsFor: function(mod) {
        var f = mod.current_fields || {};
        this.backupsetActiveModId = mod.id;
        this.backupsetContextEl = this.backupsetContextEl || this.backupsetBackdrop.querySelector(".tb-backupset-context");
        if (this.backupsetContextEl) { this.backupsetContextEl.textContent = (mod.name || mod.id); }

        Ext.each(this.backupsetBackdrop.querySelectorAll(".tb-remote-block"), function(block) {
            var prefix = block.getAttribute("data-prefix"); // "remote_" or "remote2_"
            var backupCb = block.querySelector(".tb-remote-backup");
            var ipHidden = block.querySelector(".tb-remote-ip");
            var portHidden = block.querySelector(".tb-remote-port");
            var labelHidden = block.querySelector(".tb-remote-label");

            backupCb.checked = f[prefix + "backup"] === "yes";
            ipHidden.value = f[prefix + "ip"] || "";
            portHidden.value = f[prefix + "toolbox_port"] || "";
            labelHidden.value = f[prefix + "label"] || "";
        });
    },

    // Renders both dropdowns from whatever NAS list scanToolboxNas last
    // found - does NOT run a scan itself. Settings can be opened/
    // switched between as fast as the user likes with no network call
    // involved at all, so there's nothing left to race.
    populateRemoteDropdowns: function() {
        this.renderRemoteOptions(this.lastDiscoveredNas || []);
    },

    // The only place discovertoolboxnas is actually called - see its
    // call site in renderList for why (package open / Refresh only).
    // Re-renders the dropdowns with the fresh result only if the modal
    // is currently open; if it's closed there's no visible dropdown to
    // update, and the next time it's opened populateRemoteDropdowns
    // will already have this scan's result cached.
    scanToolboxNas: function() {
        this.backupScanInFlight = true;
        this.updateBackupScanSpinner();

        SYNO.SDS.Syno_Toolbox.apiCall("discovertoolboxnas", {}, (function(resp) {
            this.backupScanInFlight = false;
            this.updateBackupScanSpinner();

            var found = (resp && resp.success && resp.result) || [];
            this.lastDiscoveredNas = found;
            if (this.backupsetBackdrop && Ext.fly(this.backupsetBackdrop).hasClass("open")) {
                this.renderRemoteOptions(found);
            }
        }).createDelegate(this));
    },

    // Same pattern as updateWolSpinner, but toggles all three rows'
    // spinners together (DSM Configuration Backup, Backup Synoboot
    // Image, Backup MTD Image all share the .tb-backup-scan-spinner
    // class) since they all reflect the one scan in scanToolboxNas.
    //
    // The same spinner also shows while that row's own backup is being made
    // or copied to the other NAS (this.backupBusy[moduleId], set by
    // watchBackupCopy and onSave below), so it stays on until both are done.
    updateBackupScanSpinner: function() {
        var self = this;
        if (!this.toolsPanel) { return; }
        var busyMap = this.backupBusy || {};
        Ext.each(this.toolsPanel.querySelectorAll(".tb-backup-scan-spinner"), function(spinnerEl) {
            var rowEl = spinnerEl.parentNode;
            while (rowEl && !(rowEl.getAttribute && rowEl.getAttribute("data-module-id"))) { rowEl = rowEl.parentNode; }
            var busy = rowEl && busyMap[rowEl.getAttribute("data-module-id")];
            Ext.fly(spinnerEl)[(self.backupScanInFlight || busy) ? "addClass" : "removeClass"]("show");
        });
    },

    // Backup rows whose spinner follows a backup or copy in progress
    isBackupModuleId: function(id) {
        return id === "config_backup" || id === "synoboot_backup" || id === "mtd_backup";
    },

    setBackupBusy: function(moduleId, busy) {
        this.backupBusy = this.backupBusy || {};
        this.backupBusy[moduleId] = !!busy;
        this.updateBackupScanSpinner();
    },

    // The backup scripts copy to the other NAS from a detached process, after
    // Save has already returned. While that copy runs their `check` output
    // contains "Copying to remote NAS" (see tb_copy_running in the scripts),
    // so this keeps the row's spinner on and re-runs `check` every 5 seconds,
    // showing its output, until the line disappears (or 3 hours pass).
    // Started after Save and whenever a check finds a copy already running
    // (window opened or Refreshed mid-copy). One watcher per module.
    watchBackupCopy: function(moduleId) {
        var self = this;
        this.backupWatch = this.backupWatch || {};
        if (this.backupWatch[moduleId]) { return; }
        this.backupWatch[moduleId] = true;
        this.setBackupBusy(moduleId, true);
        var started = new Date().getTime();

        var finish = function() {
            self.backupWatch[moduleId] = false;
            self.setBackupBusy(moduleId, false);
        };
        var poll = function() {
            if (!self.listEl || !document.body.contains(self.listEl)) { finish(); return; }
            SYNO.SDS.Syno_Toolbox.apiCall("check", { module_id: moduleId }, function(resp) {
                var rowEl = self.listEl && self.listEl.querySelector('.tb-row[data-module-id="' + moduleId + '"]');
                if (!rowEl) { finish(); return; }
                var resultEl = rowEl.querySelector('[data-result-for="' + moduleId + '"]');
                var text = (resp && resp.success) ? String(resp.result || "") : "";
                if (resultEl) {
                    resultEl.innerHTML = resp && resp.success
                        ? self.safeResultHtml(text || "(no output)")
                        : self.safeResultHtml("Error: " + ((resp && resp.message) || "unknown"));
                }
                if (/Copying to remote NAS/.test(text) && (new Date().getTime() - started) < 3 * 60 * 60 * 1000) {
                    setTimeout(poll, 5000);
                } else {
                    finish();
                }
            });
        };
        setTimeout(poll, 3000);
    },

    // Mod-agnostic - works purely off the modal's current DOM state
    // (each block's hidden .tb-remote-ip etc.) plus whatever NAS list
    // is passed in.
    renderRemoteOptions: function(found) {
        var self = this;
        Ext.each(this.backupsetBackdrop.querySelectorAll(".tb-remote-block"), function(block) {
            var select = block.querySelector(".tb-remote-select");
            var ipHidden = block.querySelector(".tb-remote-ip");
            var portHidden = block.querySelector(".tb-remote-port");
            var labelHidden = block.querySelector(".tb-remote-label");
            var savedIp = ipHidden.value;

            var optsHtml = '<option value="">None</option>';
            var matchedSaved = false;
            optsHtml += found.map(function(nas) {
                var hostname = nas.toolbox_hostname || nas.hostname || nas.ip;
                var selected = nas.ip === savedIp ? " selected" : "";
                if (selected) { matchedSaved = true; }
                return '<option value="' + Ext.util.Format.htmlEncode(nas.ip) + '"' +
                    ' data-port="' + Ext.util.Format.htmlEncode(String(nas.toolbox_port || 5001)) + '"' +
                    ' data-label="' + Ext.util.Format.htmlEncode(hostname) + '"' +
                    selected + '>' +
                    Ext.util.Format.htmlEncode(hostname + " (" + nas.ip + ")") + '</option>';
            }).join("");

            if (savedIp && !matchedSaved) {
                optsHtml += '<option value="' + Ext.util.Format.htmlEncode(savedIp) + '"' +
                    ' data-port="' + Ext.util.Format.htmlEncode(portHidden.value || "5001") + '"' +
                    ' data-label="' + Ext.util.Format.htmlEncode(labelHidden.value || savedIp) + '"' +
                    ' selected>' +
                    Ext.util.Format.htmlEncode((labelHidden.value || savedIp) + " (" + savedIp + ") \u2013 not found this scan") + '</option>';
            }

            select.innerHTML = optsHtml;

            select.onchange = function() {
                var opt = select.options[select.selectedIndex];
                ipHidden.value = select.value;
                portHidden.value = opt ? (opt.getAttribute("data-port") || "") : "";
                labelHidden.value = opt ? (opt.getAttribute("data-label") || "") : "";
                self.setDirty(true);
            };
        });
    },

    openBackupSettings: function(mod) {
        if (!mod) { return; }
        this.seedBackupSettingsFor(mod);
        this.populateRemoteDropdowns();

        var secretEl = this.body.dom.querySelector(".tb-backup-secret");
        if (this.backupsetSecretInput) { this.backupsetSecretInput.value = secretEl ? secretEl.value : ""; }
        // "Keep backups" only applies to DSM Configuration Backup
        var keepEl = this.body.dom.querySelector(".tb-backup-keep");
        this.backupsetKeepSelect.value = (keepEl && keepEl.value) || "0";
        if (this.backupsetKeepSelect.selectedIndex < 0) { this.backupsetKeepSelect.value = "0"; }
        this.backupsetKeepWrap.style.display = mod.id === "config_backup" ? "" : "none";
        if (this.backupsetStatusEl) { this.backupsetStatusEl.textContent = ""; }
        Ext.fly(this.backupsetBackdrop).addClass("open");
    },

    closeBackupSettings: function() {
        Ext.fly(this.backupsetBackdrop).removeClass("open");
    },

    // View Log: shows the last lines of the module's own log
    // (config_backup.log, synoboot_backup.log or mtd_backup.log).
    openViewLog: function(mod) {
        if (!mod) { return; }
        this.viewlogModuleId = mod.id;
        this.viewlogTitleEl.textContent = (mod.name || mod.id) + " log";
        this.viewlogTextEl.textContent = "";
        Ext.fly(this.viewlogBackdrop).addClass("open");
        this.loadViewLog();
    },

    closeViewLog: function() {
        Ext.fly(this.viewlogBackdrop).removeClass("open");
    },

    loadViewLog: function() {
        var moduleId = this.viewlogModuleId;
        if (!moduleId) { return; }
        this.viewlogStatusEl.textContent = "Loading...";
        SYNO.SDS.Syno_Toolbox.apiCall("getlog", { module_id: moduleId }, (function(resp) {
            if (moduleId !== this.viewlogModuleId) { return; }
            if (!resp || !resp.success) {
                this.viewlogStatusEl.textContent = (resp && resp.message) || "Could not read the log";
                return;
            }
            var text = (resp.result && resp.result.log) || "";
            this.viewlogTextEl.textContent = text || "Nothing logged yet.";
            this.viewlogTextEl.scrollTop = this.viewlogTextEl.scrollHeight;
            this.viewlogStatusEl.textContent = text ? "Last 500 lines" : "";
        }).createDelegate(this));
    },

    copyViewLog: function() {
        var ta = document.createElement("textarea");
        ta.value = this.viewlogTextEl.textContent;
        ta.style.position = "fixed";
        ta.style.opacity = "0";
        document.body.appendChild(ta);
        ta.select();
        var ok = false;
        try { ok = document.execCommand("copy"); } catch (e) { ok = false; }
        document.body.removeChild(ta);
        this.viewlogStatusEl.textContent = ok ? "Copied" : "Copy failed - select the text and copy it";
    },

    // Re-fetches getstate and updates this.modules only - no full DOM
    // rebuild (renderList), no re-running module checks, no WOL scan or
    // pkg_updates regeneration (unlike loadState, which does all of
    // that and is much too heavy to trigger just because Backup
    // Transfer Settings changed). Needed because Settings reads from
    // mod.current_fields, a point-in-time snapshot fetched at page
    // load/last Refresh - without refreshing it after a save,
    // toolbox.conf ends up correctly written but the in-memory
    // snapshot goes stale, so reopening ANY Settings dialog (even a
    // different module's) shows what was there BEFORE that save -
    // which looks exactly like the save silently failed or reverted,
    // even though it didn't.
    // Patches this.modules directly from a just-saved formData object,
    // rather than round-tripping to getstate to ask the server what it
    // just wrote. Safe because synotoolbox_api.sh's save case has no
    // per-field validation - every key it's given gets tb_set verbatim
    // - so a successful save response means every key in formData is
    // now genuinely in toolbox.conf, exactly as sent. This is what
    // actually fixes the stale-Settings-data bug together with looking
    // up the module fresh (via findModule) at click time in wireRows:
    // that fix makes the click handler READ this.modules fresh, but
    // this.modules itself still has to actually BE fresh for that to
    // matter. A getstate re-fetch would also work but adds a real
    // network round-trip (the visible 1-2s delay before Settings closed)
    // for data we already have in hand.
    //
    // Matches each formData key against the LONGEST module id it starts
    // with (not just the first match) so this can't misattribute a
    // field if a future module id ever happens to be a prefix of
    // another's (e.g. "config" vs "config_backup") - not a real
    // collision today, just not something to rely on staying that way.
    applyFormDataToModules: function(formData) {
        var modules = this.modules || [];
        Object.keys(formData).forEach(function(key) {
            var bestMod = null, bestLen = -1;
            for (var i = 0; i < modules.length; i++) {
                var prefix = modules[i].id + "_";
                if (key.indexOf(prefix) === 0 && prefix.length > bestLen) {
                    bestMod = modules[i];
                    bestLen = prefix.length;
                }
            }
            if (bestMod) {
                bestMod.current_fields = bestMod.current_fields || {};
                bestMod.current_fields[key.slice(bestLen)] = formData[key];
            }
        });
    },

    saveBackupSettings: function() {
        var secretEl = this.body.dom.querySelector(".tb-backup-secret");
        if (!secretEl) { this.closeBackupSettings(); return; }
        secretEl.value = this.backupsetSecretInput ? this.backupsetSecretInput.value : "";
        var keepEl = this.body.dom.querySelector(".tb-backup-keep");
        if (keepEl && this.backupsetActiveModId === "config_backup") { keepEl.value = this.backupsetKeepSelect.value; }

        var saveBtn = this.backupsetBackdrop.querySelector(".tb-backupset-save");
        saveBtn.disabled = true;
        if (this.backupsetStatusEl) { this.backupsetStatusEl.textContent = "Saving\u2026"; }
        if (this.backupsetSpinnerEl) { Ext.fly(this.backupsetSpinnerEl).addClass("show"); }

        var formData = this.collectFormJson();
        SYNO.SDS.Syno_Toolbox.apiCall("save", { form_json: Ext.encode(formData) }, "POST", (function(saveResp) {
            saveBtn.disabled = false;
            if (this.backupsetSpinnerEl) { Ext.fly(this.backupsetSpinnerEl).removeClass("show"); }
            if (!saveResp || !saveResp.success) {
                if (this.backupsetStatusEl) { this.backupsetStatusEl.textContent = (saveResp && saveResp.message) || "Failed to save"; }
                return;
            }
            if (this.backupsetStatusEl) { this.backupsetStatusEl.textContent = ""; }
            this.setDirty(false);
            this.applyFormDataToModules(formData);
            this.closeBackupSettings();
        }).createDelegate(this));
    },

    // Help/About just embed the package's static HTML docs in an iframe.
    // Loaded lazily on first visit to the tab rather than at open, since
    // most sessions never click them.
    // Added cache busting " + Date.now()" so user see the latest version
    // after an package update.
    ensureHelpLoaded: function() {
        if (this.helpPanel.firstChild) { return; }
        this.helpPanel.innerHTML = '<iframe class="tb-iframe" src="' +
            SYNO.SDS.Syno_Toolbox.APP_PATH + 'help/syno_toolbox_tools_help.html?_=' + Date.now() + '"></iframe>';
    },

    ensureAboutLoaded: function() {
        if (this.aboutPanel.firstChild) { return; }
        this.aboutPanel.innerHTML = '<iframe class="tb-iframe" src="' +
            SYNO.SDS.Syno_Toolbox.APP_PATH + 'help/syno_toolbox_overview.html?_=' + Date.now() + '"></iframe>';
    },

    // ---------------------------------------------------------------
    // Folder picker - routed entirely through our own privileged backend
    // (listshares / listfolder actions), not the Synology webapi directly.
    // Backend already runs as root, so it can just read the filesystem -
    // no SynoToken, no DSM 6 vs 7 API-version branching, and everything
    // stays in real /volumeN/... paths end to end (no virtual-path
    // mapping needed, since neither listshares nor listfolder ever
    // returns a FileStation-style virtual path).
    // ---------------------------------------------------------------
    openFolderPicker: function(inputEl) {
        this.pickerTargetInput = inputEl;
        this.pickerCurrentReal = "";
        this.pickerPathEl.textContent = "";
        Ext.fly(this.pickerBackdrop).addClass("open");
        this.pickerLoadShares();
    },

    closeFolderPicker: function() {
        Ext.fly(this.pickerBackdrop).removeClass("open");
    },

    pickerLoadShares: function() {
        this.pickerCurrentReal = "";
        this.pickerPathEl.textContent = "";
        this.pickerSelectBtn.disabled = true;
        this.pickerBody.innerHTML = '<div class="tb-picker-msg">Loading\u2026</div>';
        SYNO.SDS.Syno_Toolbox.apiCall("listshares", {}, (function(resp) {
            if (!resp || !resp.success || !resp.result || !resp.result.length) {
                this.pickerBody.innerHTML = '<div class="tb-picker-msg">' +
                    ((resp && resp.message) || "No shared folders found.") + '</div>';
                return;
            }
            this.pickerBody.innerHTML = resp.result.map(function(share) {
                return '<div class="tb-picker-item" data-path="' + Ext.util.Format.htmlEncode(share.path) + '">\uD83D\uDCC1 ' +
                    Ext.util.Format.htmlEncode(share.name) + '</div>';
            }).join("");
            this.pickerWireItems();
        }).createDelegate(this));
    },

    pickerLoadFolder: function(path) {
        this.pickerCurrentReal = path;
        this.pickerPathEl.textContent = path.replace(/^\/volume\d+/, "") || "/";
        this.pickerSelectBtn.disabled = false;
        this.pickerBody.innerHTML = '<div class="tb-picker-msg">Loading\u2026</div>';
        SYNO.SDS.Syno_Toolbox.apiCall("listfolder", { path: path }, (function(resp) {
            if (!resp || !resp.success) {
                this.pickerBody.innerHTML = '<div class="tb-picker-msg" style="color:#c00;">' +
                    Ext.util.Format.htmlEncode((resp && resp.message) || "Could not list this folder.") + '</div>' +
                    '<div class="tb-picker-item" data-back="shares">\u2b05\ufe0f Shares</div>';
                this.pickerWireItems();
                return;
            }
            var html = '<div class="tb-picker-item" data-back="shares">\u2b05\ufe0f Shares</div>';
            var parent = path.substring(0, path.lastIndexOf("/")) || "/";
            if (parent.split("/").length > 2) {
                html += '<div class="tb-picker-item" data-path="' + Ext.util.Format.htmlEncode(parent) + '">\u2b06\ufe0f .. (up)</div>';
            }
            resp.result.forEach(function(f) {
                html += '<div class="tb-picker-item" data-path="' + Ext.util.Format.htmlEncode(f.path) + '">\uD83D\uDCC1 ' +
                    Ext.util.Format.htmlEncode(f.name) + '</div>';
            });
            this.pickerBody.innerHTML = html;
            this.pickerWireItems();
        }).createDelegate(this));
    },

    pickerWireItems: function() {
        var self = this;
        Ext.each(this.pickerBody.querySelectorAll(".tb-picker-item"), function(item) {
            Ext.fly(item).on("click", function() {
                if (item.getAttribute("data-back") === "shares") {
                    self.pickerLoadShares();
                    return;
                }
                self.pickerLoadFolder(item.getAttribute("data-path"));
            });
        });
    },

    pickerSelectCurrent: function() {
        if (!this.pickerCurrentReal || !this.pickerTargetInput) { return; }
        this.pickerTargetInput.value = this.pickerCurrentReal;
        this.setDirty(true);
        this.closeFolderPicker();
    },

    setStatus: function(msg, busy) {
        if (this.statusEl) { this.statusEl.textContent = msg || ""; }
        if (this.spinnerEl) {
            if (busy && msg) {
                Ext.fly(this.spinnerEl).addClass("show");
            } else {
                Ext.fly(this.spinnerEl).removeClass("show");
            }
        }
    },

    setDirty: function(dirty) {
        this.dirty = dirty;
        this.saveBtn.disabled = !dirty;
    },

    // ---------------------------------------------------------------
    // Load module state and render rows
    // ---------------------------------------------------------------
    loadState: function(isInitial) {
        this.setStatus("Loading\u2026", true);

        // discoverwol: only on package open, not on a manual Refresh -
        // the arp-scan behind this takes ~4.5s, so Refresh (meant to
        // feel instant) never triggers it. Fire-and-forget: we don't
        // wait on its response or let it hold up getstate's own render
        // below - the WOL dropdown just picks up fresher results next
        // time it's populated, once the backgrounded scan finishes.
        if (isInitial) {
            SYNO.SDS.Syno_Toolbox.apiCall("discoverwol", {}, function() {});
            this.startWolScanPolling();
        }

        // Regenerates pkg_updates.html for the Packages tab - runs both
        // when the window opens and on every explicit Refresh, since
        // nothing at package start generates it anymore (modules.json's
        // pkg_updates trigger is "on_save", not "boot"). On a manual
        // Refresh, show the loading placeholder right away if the tab's
        // already been visited, so a slow update check (curling 3
        // endpoints per package) doesn't just leave the old table
        // sitting there looking frozen until it's done. Skipped on
        // initial open - nothing's rendered yet for firstChild to be
        // stale.
        if (!isInitial && this.pkgFrameWrap && this.pkgFrameWrap.firstChild) {
            this.showPackagesLoading();
        }
        // Snapshots: a manual Refresh makes the last result stale. Re-run
        // now if the Snapshots tab is showing, otherwise on its next visit.
        if (!isInitial) {
            this.snapLoaded = false;
            if (this.snapPanel && this.snapPanel.className.indexOf("tb-panel-active") !== -1) {
                this.loadSnapshots();
            }
        }

        this.loadSatelliteList();

        this.pkgError = "";
        SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: "pkg_updates" }, (function(resp) {
            if (!this.pkgFrameWrap) { return; }
            if (resp && resp.success) {
                if (this.pkgFrameWrap.firstChild) { this.reloadPackagesPanel(); }
            } else {
                // Remember it so a first visit to the tab shows it too
                this.pkgError = (resp && resp.message) || "unknown error";
                if (this.pkgFrameWrap.firstChild) { this.showPackagesError(this.pkgError); }
            }
        }).createDelegate(this));

        SYNO.SDS.Syno_Toolbox.apiCall("getstate", {}, (function(resp) {
            if (!resp || !resp.success) {
                this.setStatus((resp && resp.message) || "Failed to load state");
                this.infoPanel.innerHTML = '<div style="padding:20px;color:#c00;">Could not load modules.</div>';
                this.toolsPanel.innerHTML = "";
                return;
            }
            this.modules = resp.result || [];
            this.dsmBuild = parseInt(resp.dsm_build, 10) || 0;
            this.renderList();
            this.applyCPUUsageState();
            this.setStatus("");
            this.setDirty(false);
        }).createDelegate(this));
    },

    renderList: function() {
        var self = this;
        var infoMods = this.modules.filter(function(m) { return m.category === "info" && !m.hidden_row; });
        var toolsMods = this.modules.filter(function(m) { return m.category === "tools" && !m.hidden_row; });

        var infoHtml = infoMods.map(this.renderRow, this).join("");
        var toolsHtml = toolsMods.map(this.renderRow, this).join("");

        // A tab whose modules are all "disabled" in modules.json (getstate
        // leaves those out) has nothing to show, so hide it. This is how the
        // SRM package loses the Snapshots and CPU Usage tabs: its build marks
        // their modules disabled. On DSM the modules are present, so the tabs
        // stay.
        var presentCategories = {};
        this.modules.forEach(function(m) { presentCategories[m.category] = true; });
        ["snapshots", "cpu_usage"].forEach(function(cat) {
            var tabBtn = self.body.dom.querySelector('.tb-tab[data-category="' + cat + '"]');
            if (tabBtn) { tabBtn.style.display = presentCategories[cat] ? "" : "none"; }
        });

        this.infoPanel.innerHTML = infoHtml || '<div style="padding:20px;color:#999;">No info modules.</div>';
        this.toolsPanel.innerHTML = toolsHtml || '<div style="padding:20px;color:#999;">No tool modules.</div>';
        this.wireRows();

        // discovertoolboxnas only runs from here - renderList's only two
        // call sites are the initial load and an explicit Refresh click
        // (confirmed - it's called nowhere else). Firing this scan again
        // on every Settings-button click (the old behaviour) meant a
        // ~3s UDP broadcast could still be in flight when the user
        // switched to a different module's Settings, and the late
        // response would land and re-render using whatever context
        // happened to be active by then - see populateRemoteDropdowns.
        this.scanToolboxNas();
    },

    // ---------------------------------------------------------------
    // Row rendering per control type
    // ---------------------------------------------------------------
    renderRow: function(mod) {
        var checked = mod.current_enabled === "yes" ? "checked" : "";
        var controlsHtml = this.renderControls(mod);
        var hasCheckArgs = !!(mod.check_args && mod.check_args !== null);
        var resultClass = mod.result_style === "monospace" ? "tb-row-result tb-row-result-monospace" : "tb-row-result";
        var resultHtml = (mod.control === "toggle-display" || mod.control === "toggle-run" || mod.control === "toggle-wol-selector" || hasCheckArgs || mod.live === true)
            ? '<div class="' + resultClass + '" data-result-for="' + mod.id + '"></div>'
            : "";
        // Pure info modules - live display with no real enable/disable
        // action behind them - have a toggle that doesn't gate anything,
        // so hide it (visibility, not display, to keep row alignment).
        // toggle-wol-selector is the same story for a different reason:
        // it's a one-shot "send now" action fired by its own button, not
        // a persistent enabled/disabled state, so the toggle is unused.
        var toggleHiddenClass = ((mod.live === true && hasCheckArgs) || mod.control === "toggle-wol-selector" || mod.control === "toggle-password-prompt") ? " tb-toggle-hidden" : "";
        // "requires" not met on this NAS/DSM (see getstate in
        // synotoolbox_api.sh): the row still renders, and its check
        // output explains why, but the toggle can't be turned on.
        var unsupported = mod.unsupported === true;

        return [
            '<div class="tb-row" data-module-id="' + mod.id + '">',
            '  <label class="tb-toggle' + toggleHiddenClass + (unsupported ? ' tb-toggle-unsupported' : '') + '"' + (unsupported ? ' title="Not supported on this Synology model or DSM version"' : '') + '>',
            '    <input type="checkbox" class="tb-enabled" ' + checked + (unsupported ? ' disabled' : '') + '>',
            '    <span class="tb-slider"></span>',
            '  </label>',
            '  <div class="tb-row-main">',
            '    <div class="tb-row-name">' + Ext.util.Format.htmlEncode(mod.name) + '</div>',
            controlsHtml ? '    <div class="tb-row-controls">' + controlsHtml + '</div>' : "",
            resultHtml,
            '  </div>',
            '</div>'
        ].join("");
    },

    // Extra per-control-type fields, alongside the universal enable toggle.
    renderControls: function(mod) {
        var f = mod.current_fields || {};
        switch (mod.control) {

            case "vmm-resource-limits":
                // Empty = automatic (VMM's own default). Saved to toolbox.conf
                // as vmm_resource_limits_cpu_ratio / _max_networks; the script
                // reads and validates them from there.
                // Both settings are drop-downs (Automatic = empty). A saved
                // value that is not in a list is added so it is never lost.
                var vmmSelect = function(cls, vals, cur) {
                    cur = String(cur || "");
                    vals = vals.slice();
                    if (cur !== "" && vals.indexOf(cur) === -1) { vals.push(cur); }
                    return '<select class="' + cls + '">' + vals.map(function(v) {
                        return '<option value="' + Ext.util.Format.htmlEncode(v) + '"' + (v === cur ? " selected" : "") + '>' +
                            (v === "" ? "Automatic" : Ext.util.Format.htmlEncode(v)) + '</option>';
                    }).join("") + '</select>';
                };
                return '<label>CPU commit ratio:</label> ' +
                    vmmSelect("tb-vmm-cpu", ["", "1", "2", "3", "4", "5", "6", "7", "8", "10", "12", "16"], f.cpu_ratio) +
                    '<label style="margin-left:24px;">Maximum virtual networks:</label> ' +
                    vmmSelect("tb-vmm-networks", ["", "4", "8", "16", "32", "64", "128", "256", "512", "1024", "2048", "4096"], f.max_networks);

            case "toggle-schedule":
                return this.renderHourSelect(mod.schedule && mod.schedule.default_repeat_hour, f.hour);

            case "toggle-config-backup":
                return this.renderConfigBackupControls(mod, f);

            case "toggle-filepicker":
                // Backup Synoboot Image / Backup MTD Image share this
                // control type. Settings here opens the SAME modal as
                // DSM Configuration Backup's - the shared secret and 2
                // remote NAS destinations are one global "where do my
                // backups go" setting, not per-backup-type. Only config
                //_backup's own row actually seeds the modal's fields
                // from current_fields (see wireConfigBackupRow) - this
                // button just opens it.
                return '<label>' + (mod.filepicker && mod.filepicker.label || "Path") + ':</label> ' +
                    '<input type="text" class="tb-path" placeholder="/volume1/backup" value="' + Ext.util.Format.htmlEncode(f.path || "") + '" style="width:200px;">' +
                    ' <button type="button" class="tb-browse">Browse</button>' +
                    ' <button type="button" class="tb-backup-settings" title="Set the shared secret and remote NAS destinations used for backup transfers">Settings</button>' +
                    ' <button type="button" class="tb-backup-viewlog" title="Show this module\'s log">View Log</button>' +
                    ' <img class="tb-spinner tb-backup-scan-spinner" src="/webman/3rdparty/Syno_Toolbox/images/wait_triangle_blue_40p.gif" alt="" width="16" height="16" style="margin-left:6px;">';

            case "toggle-volume-numeric":
                // 0 is a valid value (enables sequential I/O), so don't use || fallbacks here
                var def = (mod.numeric && mod.numeric.default !== undefined) ? mod.numeric.default : 0;
                var min = (mod.numeric && mod.numeric.min !== undefined) ? mod.numeric.min : 0;
                var kbVal = (f.kb !== undefined && f.kb !== null && f.kb !== "") ? f.kb : def;
                return '<div class="tb-volumes-wrap" data-source="listvolumes"><span style="color:#999;">Loading volumes\u2026</span></div>' +
                    ' <label>' + (mod.numeric && mod.numeric.label || "Value") + ':</label> ' +
                    '<input type="number" class="tb-kb" min="' + min + '" value="' + kbVal + '">';

            case "toggle-selector":
                var opts = (mod.selector && mod.selector.options) || [];
                var currentMode = f.mode || (opts[0] && opts[0].value);
                var optHtml = opts.map(function(o) {
                    var sel = o.value === currentMode ? " selected" : "";
                    return '<option value="' + o.value + '"' + sel + '>' + o.label + '</option>';
                }).join("");
                var sec = mod.selector && mod.selector.secondary_toggle;
                var secChecked = sec && f.raidf1 === sec.value ? " checked" : "";
                return '<select class="tb-mode">' + optHtml + '</select>' +
                    (sec ? ' <label><input type="checkbox" class="tb-raid-f1"' + secChecked + '> ' + sec.label + '</label>' : "");

            case "toggle-wol-selector":
                var hiddenMacs = (mod.current_fields && mod.current_fields.hidden_macs) || "[]";
                return '<select class="tb-wol-mac" style="min-width:240px;"><option value="">Loading devices\u2026</option></select>' +
                    ' <button type="button" class="tb-send-wol">Send WOL</button>' +
                    ' <button type="button" class="tb-wol-settings" title="Choose which devices to hide from the list">Settings</button>' +
                    ' <img class="tb-spinner tb-wol-spinner" src="/webman/3rdparty/Syno_Toolbox/images/wait_triangle_blue_40p.gif" alt="" width="16" height="16" style="margin-left:6px;">' +
                    ' <span class="tb-wol-status" style="color:#888;"></span>' +
                    '<input type="hidden" class="tb-wol-hidden-macs" value="' + Ext.util.Format.htmlEncode(hiddenMacs) + '">';

            case "toggle-password-prompt":
                return '<label>Enter your admin password:</label> ' +
                    '<input type="password" class="tb-admin-password" autocomplete="off" data-lpignore="true" data-1p-ignore data-bwignore="true" style="width:160px;">' +
                    ' <button type="button" class="tb-enable-ssh-root">Enable</button>' +
                    (mod.companion_id ? ' <button type="button" class="tb-disable-ssh-root" data-companion-id="' + mod.companion_id + '">Disable</button>' : '') +
                    ' <span class="tb-ssh-status" style="color:#888;"></span>';

            case "toggle-failed-logins":
                return '<button type="button" class="tb-failed-logins-view">View</button> ' +
                    '<button type="button" class="tb-failed-logins-settings">Settings</button>';

            default:
                // Check Access from Internet keeps its last results in
                // check_internet_access.log - View shows it (getlog).
                if (mod.id === "check_internet_access") {
                    return '<button type="button" class="tb-backup-viewlog" title="Show the results of the last check">View</button>';
                }
                return "";
        }
    },

    // config_backup's real shape: a local target dir, plus up to 2 optional
    // remote backup destinations - each an NAS running Syno_Toolbox,
    // chosen from a discovery dropdown (populated by discovertoolboxnas)
    // rather than typed IP/port/dir/user fields. Transfer itself goes
    // through Syno_Toolbox's own receive_backup endpoint (HTTPS, shared
    // secret set via the Settings modal below), not SSH/scp - so there's
    // no remote/local user or remote dir to configure per NAS. The two
    // remote blocks themselves live inside the Settings modal (below the
    // shared secret), not in this row - their saved values get filled in
    // by wireConfigBackupRow, since this function has no access to the
    // modal's persistent DOM elements and the modal's static markup has
    // no access to this row's current_fields.
    renderConfigBackupControls: function(mod, f) {
        return this.renderFrequencySelect(mod.schedule && mod.schedule.default_frequency, f.frequency) +
            '<input type="hidden" class="tb-backup-secret" value="' + Ext.util.Format.htmlEncode(f.shared_secret || "") + '">' +
            '<input type="hidden" class="tb-backup-keep" value="' + Ext.util.Format.htmlEncode(f.keep_qty || "0") + '">' +
            '<div style="width:100%;display:flex;align-items:center;gap:8px;">' +
            '<label>Backup destination path:</label>' +
            '<input type="text" class="tb-target-dir" placeholder="/volume1/backup" value="' + Ext.util.Format.htmlEncode(f.target_dir || "") + '" style="width:200px;">' +
            '<button type="button" class="tb-browse-target-dir">Browse</button>' +
            '<button type="button" class="tb-backup-settings" title="Set the shared secret and remote NAS destinations used for backup transfers">Settings</button>' +
            '<button type="button" class="tb-backup-viewlog" title="Show this module\'s log">View Log</button>' +
            '<img class="tb-spinner tb-backup-scan-spinner" src="/webman/3rdparty/Syno_Toolbox/images/wait_triangle_blue_40p.gif" alt="" width="16" height="16">' +
            '</div>';
    },

    renderHourSelect: function(defaultHour, currentHour) {
        var selectedHour = parseInt(currentHour, 10) || defaultHour || 6;
        var opts = "";
        for (var h = 1; h <= 12; h++) {
            opts += '<option value="' + h + '"' + (h === selectedHour ? " selected" : "") + '>Every ' + h + ' hour' + (h > 1 ? "s" : "") + '</option>';
        }
        return '<label>Frequency:</label> <select class="tb-hour">' + opts + '</select>';
    },

    // Simple Weekly/Monthly choice for config_backup - DSM's own Task
    // Scheduler has no "every N weeks/months" concept (Daily/Weekly/
    // Monthly are the only repeat modes, each just picking day(s)/
    // ordinal, not a count), so this is an either/or rather than a
    // numeric interval like renderHourSelect. Both options run at a
    // fixed time (Monday 00:00, or the first occurrence of the month)
    // with no further configuration - see task_setup.sh's build_schedule.
    //
    // "Monthly" is only offered on build 64570+ - DSM 6, 7.0, and 7.1
    // (all below that build) have no monthly repeat mode in Task
    // Scheduler at all, confirmed 2026-09-13. If a previously-saved
    // value is "month" but this build doesn't support it, the browser
    // just falls back to the first rendered option ("week") since
    // nothing in the list matches - self-correcting on the next save.
    renderFrequencySelect: function(defaultFrequency, currentFrequency) {
        var selected = currentFrequency || defaultFrequency || "week";
        var opts = [
            { value: "week", label: "Weekly (Monday at 00:00)" },
            { value: "month", label: "Monthly (First Monday at 00:00)" }
        ];
        if ((this.dsmBuild || 0) < 64570) {
            opts = opts.filter(function(o) { return o.value !== "month"; });
        }
        var optsHtml = opts.map(function(o) {
            return '<option value="' + o.value + '"' + (o.value === selected ? " selected" : "") + '>' + o.label + '</option>';
        }).join("");
        return '<label>Frequency:</label> <select class="tb-frequency">' + optsHtml + '</select>';
    },

    // ---------------------------------------------------------------
    // Wire per-row events after render
    // ---------------------------------------------------------------
    wireRows: function() {
        var rows = this.listEl.querySelectorAll(".tb-row");
        Ext.each(rows, function(rowEl) {
            var moduleId = rowEl.getAttribute("data-module-id");
            if (moduleId === "cpu_usage") { return; } // wired once in onAfterRender + applyCPUUsageState - see refreshCPUUsageDisplay's comment for why it opts out of the generic live-module run-on-toggle logic below
            var mod = this.findModule(moduleId);
            var checkbox = rowEl.querySelector(".tb-enabled");
            var hasCheckArgs = !!(mod && mod.check_args && mod.check_args !== null);

            Ext.fly(checkbox).on("change", (function() {
                this.setDirty(true);
                // "live" modules re-run their result on toggle, but only
                // while enabled - unlike check_args modules (below), which
                // always reflect the NAS's actual state regardless of the
                // toggle.
                if (mod && mod.live === true && !hasCheckArgs) {
                    if (checkbox.checked) {
                        this.runModule(moduleId, rowEl);
                    } else {
                        var resultEl = rowEl.querySelector('[data-result-for="' + moduleId + '"]');
                        if (resultEl) { resultEl.textContent = ""; }
                    }
                }
            }).createDelegate(this));

            Ext.each(rowEl.querySelectorAll("input, select"), function(field) {
                if (field === checkbox) { return; }
                Ext.fly(field).on("change", (function() { this.setDirty(true); }).createDelegate(this));
            }, this);

            if (hasCheckArgs) {
                // Always reflects the NAS's real current state, regardless
                // of whether this module's toggle is on or off.
                this.checkModule(moduleId, rowEl);
            } else if (mod && mod.live === true && checkbox.checked) {
                // Live modules (no check_args) only show a result while
                // their own toggle is enabled.
                this.runModule(moduleId, rowEl);
            }

            var volumesWrap = rowEl.querySelector(".tb-volumes-wrap");
            if (volumesWrap) {
                this.populateVolumes(volumesWrap, mod, rowEl);
            }

            var browseBtn = rowEl.querySelector(".tb-browse");
            if (browseBtn) {
                var pathInput = rowEl.querySelector(".tb-path");
                Ext.fly(browseBtn).on("click", (function() { this.openFolderPicker(pathInput); }).createDelegate(this));
            }

            var browseTargetDirBtn = rowEl.querySelector(".tb-browse-target-dir");
            if (browseTargetDirBtn) {
                var targetDirInput = rowEl.querySelector(".tb-target-dir");
                Ext.fly(browseTargetDirBtn).on("click", (function() { this.openFolderPicker(targetDirInput); }).createDelegate(this));
            }

            if (mod && mod.control === "toggle-config-backup") {
                this.wireConfigBackupRow(rowEl, mod);
            }

            // Settings button is generic across any row that renders one
            // (config_backup, and Synoboot/MTD's toggle-filepicker rows) -
            // all three open the same global Backup Transfer Settings
            // modal, but only config_backup's own row above seeds its
            // fields (see wireConfigBackupRow) - re-seeding it here for
            // every row that has this button would let whichever row
            // wires last stomp on the values the others just set, since
            // Synoboot/MTD's current_fields don't carry these keys at all.
            var backupSettingsBtn = rowEl.querySelector(".tb-backup-settings");
            if (backupSettingsBtn) {
                // Looks up the module fresh at click time (via moduleId,
                // a stable string) rather than closing over the `mod`
                // object captured above at wire time. applyFormDataToModules
                // (called after a Settings-modal save) patches fields on
                // the SAME module objects already in this.modules, but
                // this closure never re-reads from this.modules at all -
                // it holds a direct reference to whatever `mod` was at
                // wire time - so without this fix, `mod` here would
                // still point at the object from whenever wireRows last
                // ran, permanently missing anything patched into it
                // since. That's exactly what made a just-saved change
                // look like it reverted on reopen.
                Ext.fly(backupSettingsBtn).on("click", (function() { this.openBackupSettings(this.findModule(moduleId)); }).createDelegate(this));
            }
            var viewLogBtn = rowEl.querySelector(".tb-backup-viewlog");
            if (viewLogBtn) {
                Ext.fly(viewLogBtn).on("click", (function() { this.openViewLog(this.findModule(moduleId)); }).createDelegate(this));
            }

            if (mod && mod.control === "toggle-wol-selector") {
                var wolSelect = rowEl.querySelector(".tb-wol-mac");
                if (wolSelect) { this.populateWolDevices(wolSelect, mod); }
                this.wireSendWolRow(rowEl, moduleId);
                this.updateWolSpinner();
                this.applyWolScanMessage();

                var wolSettingsBtn = rowEl.querySelector(".tb-wol-settings");
                if (wolSettingsBtn) {
                    Ext.fly(wolSettingsBtn).on("click", (function() { this.openWolSettings(moduleId); }).createDelegate(this));
                }
            }

            if (mod && mod.control === "toggle-password-prompt") {
                this.wireEnableSshRootRow(rowEl, moduleId);
            }

            if (mod && mod.control === "toggle-failed-logins") {
                var flViewBtn = rowEl.querySelector(".tb-failed-logins-view");
                if (flViewBtn) {
                    Ext.fly(flViewBtn).on("click", (function() { this.openFailedLoginsModal(); }).createDelegate(this));
                    var flSetBtn = rowEl.querySelector(".tb-failed-logins-settings");
                    if (flSetBtn) { Ext.fly(flSetBtn).on("click", (function() { this.openFailedLoginsSettings(); }).createDelegate(this)); }

                    // View is only useful when there are failed logins to look at.
                    // The count comes from the hidden failed_logins_count module
                    // (prints a bare integer), so this works in any language.
                    var flToggle = rowEl.querySelector(".tb-enabled");
                    this.applyFailedLoginsView();
                    Ext.fly(flToggle).on("change", (function() {
                        this.flCount = 0;      // stale until the next run says otherwise
                        this.applyFailedLoginsView(); // turning ON re-runs failed_logins, whose runModule hook refreshes the count
                    }).createDelegate(this));
                }
            }

        }, this);
    },

    // ---------------------------------------------------------------
    // Volume checkboxes (seq_io) - populated from listvolumes
    // ---------------------------------------------------------------
    populateVolumes: function(wrapEl, mod, rowEl) {
        SYNO.SDS.Syno_Toolbox.apiCall("listvolumes", {}, (function(resp) {
            if (!resp || !resp.success || !resp.result || !resp.result.length) {
                wrapEl.innerHTML = '<span style="color:#c00;">No mounted volumes found</span>';
                return;
            }
            var current = ((mod.current_fields && mod.current_fields.volumes) || "").split(",");
            wrapEl.innerHTML = resp.result.map(function(vol) {
                var checked = current.indexOf(vol) !== -1 ? "checked" : "";
                return '<label style="margin-right:10px;"><input type="checkbox" class="tb-volume-cb" value="' + vol + '" ' + checked + '> ' + vol + '</label>';
            }).join("");
            Ext.each(wrapEl.querySelectorAll(".tb-volume-cb"), function(cb) {
                Ext.fly(cb).on("change", (function() { this.setDirty(true); }).createDelegate(this));
            }, this);
        }).createDelegate(this));
    },

    // ---------------------------------------------------------------
    // Discovery spinner: polls wolscanstatus (the status file
    // discoverwol's setsid'd wrapper maintains) until the scan is no
    // longer "running", then refreshes the dropdown and hides the
    // spinner - covers both a populated list and a script error, since
    // either way the scan has stopped being "in flight".
    // ---------------------------------------------------------------
    startWolScanPolling: function() {
        this.wolScanInFlight = true;
        this.wolScanResult = null;
        this.updateWolSpinner();

        var attempts = 0;
        var maxAttempts = 20; // ~30s at 1.5s/poll - generous safety cap over the ~5s scans seen so far
        var poll = (function() {
            attempts++;
            SYNO.SDS.Syno_Toolbox.apiCall("wolscanstatus", {}, (function(resp) {
                var status = resp && resp.success && resp.result && resp.result.status;
                if (status === "running" && attempts < maxAttempts) {
                    setTimeout(poll, 1500);
                    return;
                }
                this.wolScanInFlight = false;
                this.updateWolSpinner();

                // Stored rather than written to the DOM directly here -
                // a fast scan (like an immediate "arp-scan not found"
                // failure) can reach this point before the page's own
                // getstate()/renderList() has finished its first render,
                // in which case the row (and .tb-wol-status) doesn't
                // exist yet. A one-shot write would just be silently
                // lost with nothing to retry it. Storing the result and
                // having every row render reapply it (same pattern as
                // updateWolSpinner/wolScanInFlight) means it shows up
                // whenever the row actually exists, regardless of which
                // finished first.
                this.wolScanResult = { status: status, rc: resp && resp.result && resp.result.rc };
                this.applyWolScanMessage();

                var wolSelect = this.toolsPanel && this.toolsPanel.querySelector(".tb-wol-mac");
                var mod = this.modules.filter(function(m) { return m.control === "toggle-wol-selector"; })[0];
                if (wolSelect && mod) { this.populateWolDevices(wolSelect, mod); }
            }).createDelegate(this));
        }).createDelegate(this);
        setTimeout(poll, 1500);
    },

    applyWolScanMessage: function() {
        var statusEl = this.toolsPanel && this.toolsPanel.querySelector(".tb-wol-status");
        if (!statusEl || !this.wolScanResult) { return; }

        var status = this.wolScanResult.status;
        if (status === "error") {
            var rc = this.wolScanResult.rc;
            statusEl.textContent = "Device discovery failed" + (rc !== undefined ? " (exit code " + rc + ")" : "") + " - see toolbox.log";
        } else if (status === "running") {
            // hit maxAttempts while still running - not a script
            // failure, just longer than expected
            statusEl.textContent = "Device discovery is taking longer than expected";
        } else {
            statusEl.textContent = "";
        }
    },

    updateWolSpinner: function() {
        var spinnerEl = this.toolsPanel && this.toolsPanel.querySelector(".tb-wol-spinner");
        if (!spinnerEl) { return; }
        Ext.fly(spinnerEl)[this.wolScanInFlight ? "addClass" : "removeClass"]("show");
    },

    getWolHiddenMacs: function() {
        var el = this.toolsPanel && this.toolsPanel.querySelector(".tb-wol-hidden-macs");
        if (!el || !el.value) { return []; }
        try {
            var parsed = JSON.parse(el.value);
            return Array.isArray(parsed) ? parsed : [];
        } catch (e) {
            return [];
        }
    },

    // ---------------------------------------------------------------
    // Send WOL row: dropdown of previously-discovered devices (from
    // discover_ip_macs.sh's persistent store), populated via a
    // listwoldevices action - same shape as populateVolumes/listvolumes.
    // Devices in the hidden-macs list (set via the Settings modal) are
    // filtered out here; the Settings modal itself shows the full,
    // unfiltered list so devices can be un-hidden again.
    // ---------------------------------------------------------------
    populateWolDevices: function(selectEl, mod) {
        SYNO.SDS.Syno_Toolbox.apiCall("listwoldevices", {}, (function(resp) {
            if (!resp || !resp.success || !resp.result || !resp.result.length) {
                selectEl.innerHTML = '<option value="">No devices discovered yet</option>';
                return;
            }
            var hidden = this.getWolHiddenMacs();
            var visible = resp.result.filter(function(dev) { return hidden.indexOf(dev.mac) === -1; });
            if (!visible.length) {
                selectEl.innerHTML = '<option value="">All discovered devices are hidden</option>';
                return;
            }
            var current = (mod.current_fields && mod.current_fields.mac) || "";
            selectEl.innerHTML = visible.map(function(dev) {
                var label = dev.mac + (dev.host ? " - " + dev.host : "") + (dev.ip ? " (" + dev.ip + ")" : "");
                var sel = dev.mac === current ? " selected" : "";
                return '<option value="' + Ext.util.Format.htmlEncode(dev.mac) + '"' + sel + '>' +
                    Ext.util.Format.htmlEncode(label) + '</option>';
            }).join("");
        }).createDelegate(this));
    },

    // Send is a one-shot action, independent of the main Save button:
    // it (1) persists the selected mac to conf via the normal save()
    // call, the same generic write path config_backup's fields use, so
    // it's remembered as current_fields.mac next time this row renders,
    // then (2) calls run, which (per seq_io's {volumes}/{kb} precedent)
    // is expected to substitute {mac} in run_args from that just-saved
    // conf field. Note this reuses the *full* form (collectFormJson),
    // same as the main Save button - clicking Send also commits any
    // other unsaved edits currently sitting in the form.
    wireSendWolRow: function(rowEl, moduleId) {
        var btn = rowEl.querySelector(".tb-send-wol");
        var statusEl = rowEl.querySelector(".tb-wol-status");
        var resultEl = rowEl.querySelector('[data-result-for="' + moduleId + '"]');
        if (!btn) { return; }

        Ext.fly(btn).on("click", (function() {
            var selectEl = rowEl.querySelector(".tb-wol-mac");
            if (!selectEl || !selectEl.value) {
                if (statusEl) { statusEl.textContent = "Select a device first"; }
                return;
            }

            btn.disabled = true;
            if (statusEl) { statusEl.textContent = "Sending\u2026"; }
            if (resultEl) { resultEl.textContent = ""; }

            var formData = this.collectFormJson();
            SYNO.SDS.Syno_Toolbox.apiCall("save", { form_json: Ext.encode(formData) }, "POST", (function(saveResp) {
                if (!saveResp || !saveResp.success) {
                    btn.disabled = false;
                    if (statusEl) { statusEl.textContent = (saveResp && saveResp.message) || "Failed to save selection"; }
                    return;
                }
                this.setDirty(false);

                SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: moduleId }, (function(runResp) {
                    btn.disabled = false;
                    if (statusEl) { statusEl.textContent = ""; }
                    if (resultEl) {
                        resultEl.innerHTML = runResp && runResp.success
                            ? this.safeResultHtml(runResp.result || "(no output)")
                            : this.safeResultHtml("Error: " + ((runResp && runResp.message) || "unknown"));
                    }
                }).createDelegate(this));
            }).createDelegate(this));
        }).createDelegate(this));
    },

    // One-shot action, independent of Save and of collectFormJson() -
    // unlike send_wol's mac, the password must never enter toolbox.conf
    // or run_args' {field} substitution (both land it in a config file
    // and/or a privileged process's argv - see enable_ssh_root's note
    // in modules.json). Posted directly to `run` as its own field;
    // synotoolbox_api.sh's run case special-cases this module id to pipe
    // it via stdin instead of resolving it through run_module_script.
    wireEnableSshRootRow: function(rowEl, moduleId) {
        var btn = rowEl.querySelector(".tb-enable-ssh-root");
        var pwField = rowEl.querySelector(".tb-admin-password");
        var statusEl = rowEl.querySelector(".tb-ssh-status");
        var resultEl = rowEl.querySelector('[data-result-for="' + moduleId + '"]');
        if (!btn || !pwField) { return; }

        var disableBtn = rowEl.querySelector(".tb-disable-ssh-root");
        if (disableBtn) {
            Ext.fly(disableBtn).on("click", (function() {
                var companionId = disableBtn.getAttribute("data-companion-id");
                disableBtn.disabled = true;
                if (statusEl) { statusEl.textContent = "Disabling\u2026"; }
                if (resultEl) { resultEl.textContent = ""; }

                SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: companionId }, "POST", (function(resp) {
                    disableBtn.disabled = false;
                    if (statusEl) { statusEl.textContent = ""; }
                    if (resultEl) {
                        resultEl.innerHTML = resp && resp.success
                            ? this.safeResultHtml(resp.result || "(no output)")
                            : this.safeResultHtml("Error: " + ((resp && resp.message) || "unknown"));
                    }
                }).createDelegate(this));
            }).createDelegate(this));
        }


        Ext.fly(btn).on("click", (function() {
            var pw = pwField.value;
            if (statusEl) { statusEl.textContent = ""; }
            if (resultEl) { resultEl.textContent = ""; }
            if (!pw) {
                if (statusEl) { statusEl.textContent = "Enter the admin password first"; }
                return;
            }
            btn.disabled = true;
            if (statusEl) { statusEl.textContent = "Enabling\u2026"; }
            if (resultEl) { resultEl.textContent = ""; }

            SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: moduleId, admin_password: pw }, "POST", (function(resp) {
                btn.disabled = false;
                if (statusEl) { statusEl.textContent = ""; }
                pwField.value = "";
                if (resultEl) {
                    resultEl.innerHTML = resp && resp.success
                        ? this.safeResultHtml(resp.result || "(no output)")
                        : this.safeResultHtml("Error: " + ((resp && resp.message) || "unknown"));
                }
            }).createDelegate(this));
        }).createDelegate(this));
    },

    // ---------------------------------------------------------------
    // Settings modal: pick which discovered devices to hide from the
    // Send WOL dropdown. Shows the full, unfiltered listwoldevices
    // result (so a previously-hidden device can be found and
    // un-hidden again) with checkboxes pre-checked from the row's
    // current hidden-macs list.
    // ---------------------------------------------------------------
    openWolSettings: function(moduleId) {
        this.wolsetModuleId = moduleId;
        this.wolsetBody.innerHTML = '<div class="tb-wolset-msg">Loading\u2026</div>';
        Ext.fly(this.wolsetBackdrop).addClass("open");

        SYNO.SDS.Syno_Toolbox.apiCall("listwoldevices", {}, (function(resp) {
            if (!resp || !resp.success || !resp.result || !resp.result.length) {
                this.wolsetBody.innerHTML = '<div class="tb-wolset-msg">No devices discovered yet.</div>';
                return;
            }
            var hidden = this.getWolHiddenMacs();
            this.wolsetBody.innerHTML = resp.result.map(function(dev) {
                var label = dev.mac + (dev.host ? " - " + dev.host : "") + (dev.ip ? " (" + dev.ip + ")" : "");
                var checked = hidden.indexOf(dev.mac) !== -1 ? " checked" : "";
                return '<label class="tb-wolset-item"><input type="checkbox" class="tb-wolset-check" value="' +
                    Ext.util.Format.htmlEncode(dev.mac) + '"' + checked + '> ' +
                    Ext.util.Format.htmlEncode(label) + '</label>';
            }).join("");
        }).createDelegate(this));
    },

    closeWolSettings: function() {
        Ext.fly(this.wolsetBackdrop).removeClass("open");
    },

    // Same persistence pattern as Send WOL's own flow: write the
    // chosen value into the row's hidden field, then go through the
    // normal full-form save() rather than a partial one - a partial
    // save missing other modules' _enabled keys risks the enable-diff
    // loop reading them as "disabled". Refreshes the dropdown and
    // closes the modal once saved.
    saveWolSettings: function() {
        var moduleId = this.wolsetModuleId;
        var hiddenMacs = [];
        Ext.each(this.wolsetBody.querySelectorAll(".tb-wolset-check:checked"), function(cb) {
            hiddenMacs.push(cb.value);
        });

        var hiddenEl = this.toolsPanel && this.toolsPanel.querySelector(".tb-wol-hidden-macs");
        if (!hiddenEl) { this.closeWolSettings(); return; }
        hiddenEl.value = JSON.stringify(hiddenMacs);

        var saveBtn = this.wolsetBackdrop.querySelector(".tb-wolset-save");
        saveBtn.disabled = true;

        var formData = this.collectFormJson();
        SYNO.SDS.Syno_Toolbox.apiCall("save", { form_json: Ext.encode(formData) }, "POST", (function(saveResp) {
            saveBtn.disabled = false;
            if (!saveResp || !saveResp.success) {
                var statusEl = this.toolsPanel && this.toolsPanel.querySelector(".tb-wol-status");
                if (statusEl) { statusEl.textContent = (saveResp && saveResp.message) || "Failed to save hidden devices"; }
                return;
            }
            this.setDirty(false);
            this.closeWolSettings();

            var wolSelect = this.toolsPanel && this.toolsPanel.querySelector(".tb-wol-mac");
            var mod = this.modules.filter(function(m) { return m.id === moduleId; })[0];
            if (wolSelect && mod) { this.populateWolDevices(wolSelect, mod); }
        }).createDelegate(this));
    },

    // ---------------------------------------------------------------
    // config_backup's own row: runs on every Refresh (unlike Synoboot/
    // MTD's Settings buttons, which only touch the modal on click), so
    // the modal always resets back to reflecting config_backup's own
    // saved remote destinations by default after a Refresh - meaning an
    // ordinary Save that never opens Settings still submits
    // config_backup's own unchanged values, not stale leftovers from
    // whichever module's Settings was last opened before the refresh.
    // See seedBackupSettingsFor/populateRemoteDropdowns for what this
    // actually does - both are shared with openBackupSettings, since
    // this is functionally identical to "open Settings for config_backup"
    // minus actually opening the modal.
    // ---------------------------------------------------------------
    wireConfigBackupRow: function(rowEl, mod) {
        this.seedBackupSettingsFor(mod);
        this.populateRemoteDropdowns();
    },

    findModule: function(id) {
        for (var i = 0; i < this.modules.length; i++) {
            if (this.modules[i].id === id) { return this.modules[i]; }
        }
        return null;
    },

    // Escapes module output by default, then selectively re-enables a single,
    // tightly-matched <a href="https://...">label</a> pattern - the only HTML
    // a module's check/run output is allowed to carry. Everything else in the
    // string stays escaped, so module output can never inject arbitrary HTML.
    safeResultHtml: function(text) {
        var escaped = Ext.util.Format.htmlEncode(text);
        return escaped
            .replace(
                /&lt;a href=&quot;(https:\/\/[^&"]+)&quot;&gt;([^&<]*)&lt;\/a&gt;/g,
                '<a href="$1" target="_blank" rel="noopener noreferrer">$2</a>'
            )
            .replace(/^(WARNING:.*)$/gm, '<span style="color:#d32f2f;">$1</span>')  // Red
            .replace(/^(NOTICE:.*)$/gm, '<span style="color:#FF7F27;">$1</span>')   // Orange
            .replace(/^([ \t]*Status: Ongoing)$/gm, '<span style="color:#FF7F27;">$1</span>')  // Orange
            .replace(/^([ \t]*Severity: Critical)$/gm, '<span style="color:#d32f2f;">$1</span>')   // Red
            .replace(/^([ \t]*Severity: Important)$/gm, '<span style="color:#FF7F27;">$1</span>')  // Orange
            .replace(/^([ \t]*Severity: Moderate)$/gm, '<span style="color:#E0A800;">$1</span>')   // Yellow
            .replace(/^([ \t]*Severity: Low)$/gm, '<span style="color:#00B0F0;">$1</span>')        // Cyan
            .replace(/^([ \t]*Severity: Not Affected)$/gm, '<span style="color:#777;">$1</span>')  // Grey (same as .tb-row-result)
            .replace(/^([ \t]*Severity: Not affected)$/gm, '<span style="color:#777;">$1</span>'); // Grey (same as .tb-row-result)
    },

    // Failed Logins Settings: how many entries [View] shows (100-500),
    // stored as conf key failed_logins_list_max_rows, which the hidden
    // failed_logins_list module passes to the script as {max_rows}.
    openFailedLoginsSettings: function() {
        var mod = this.findModule("failed_logins_list");
        var v = (mod && mod.current_fields && mod.current_fields.max_rows) || "100";
        this.flsetMaxEl.value = /^[1-5]00$/.test(v) ? v : "100";
        this.flsetStatusEl.textContent = "";
        this.flsetSaveBtn.disabled = false;
        Ext.fly(this.flsetBackdrop).addClass("open");
    },

    closeFailedLoginsSettings: function() {
        Ext.fly(this.flsetBackdrop).removeClass("open");
    },

    saveFailedLoginsSettings: function() {
        var value = this.flsetMaxEl.value;
        this.flsetSaveBtn.disabled = true;
        this.flsetStatusEl.textContent = "Saving\u2026";
        SYNO.SDS.Syno_Toolbox.apiCall("save", { form_json: Ext.encode({ failed_logins_list_max_rows: value }) }, "POST", (function(saveResp) {
            if (!saveResp || !saveResp.success) {
                this.flsetSaveBtn.disabled = false;
                this.flsetStatusEl.textContent = (saveResp && saveResp.message) || "Failed to save";
                return;
            }
            var mod = this.findModule("failed_logins_list");
            if (mod) {
                mod.current_fields = mod.current_fields || {};
                mod.current_fields.max_rows = value;
            }
            this.closeFailedLoginsSettings();
        }).createDelegate(this));
    },

    // Failed Logins [View] button: shown only when the toggle is on AND the
    // last failed_logins_count run returned a number above 0. Anything that
    // is not a plain integer (errors, unreadable log) counts as 0.
    updateFailedLoginsView: function() {
        var reqId = (this.flCountReqId = (this.flCountReqId || 0) + 1);
        SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: "failed_logins_count" }, (function(resp) {
            if (reqId !== this.flCountReqId) { return; } // a newer request superseded this one
            // "<all-time total> <last-24-hr total>"; anything else counts as none
            var txt = (resp && resp.success) ? String(resp.result || "").replace(/^\s+|\s+$/g, "") : "";
            var m = /^(\d+)\s+(\d+)$/.exec(txt);
            this.flCount = m ? parseInt(m[1], 10) : 0;
            this.flRecent = m ? parseInt(m[2], 10) : 0;
            this.applyFailedLoginsView();
        }).createDelegate(this));
    },

    applyFailedLoginsView: function() {
        if (!this.listEl) { return; }
        var rowEl = this.listEl.querySelector('.tb-row[data-module-id="failed_logins"]');
        if (!rowEl) { return; }
        var btn = rowEl.querySelector(".tb-failed-logins-view");
        var toggle = rowEl.querySelector(".tb-enabled");
        if (!btn || !toggle) { return; }
        btn.style.display = (toggle.checked && (this.flCount || 0) > 0) ? "" : "none";
        var setBtn = rowEl.querySelector(".tb-failed-logins-settings");
        if (setBtn) { setBtn.style.display = toggle.checked ? "" : "none"; }
    },

    runModule: function(moduleId, rowEl) {
        var resultEl = rowEl.querySelector('[data-result-for="' + moduleId + '"]');
        if (resultEl) { resultEl.textContent = "Running\u2026"; }
        // Ask for the count at the same time as the summary so [View] appears
        // together with the text instead of a round trip later.
        if (moduleId === "failed_logins") { this.updateFailedLoginsView(); }
        SYNO.SDS.Syno_Toolbox.apiCall("run", { module_id: moduleId }, (function(resp) {
            if (!resultEl) { return; }
            resultEl.innerHTML = resp && resp.success
                ? this.safeResultHtml(resp.result || "(no output)")
                : this.safeResultHtml("Error: " + ((resp && resp.message) || "unknown"));
        }).createDelegate(this));
    },

    // Runs a module's check_args and shows the result - this reflects the
    // NAS's actual current state and always runs regardless of whether
    // the module's own toggle is enabled or disabled.
    checkModule: function(moduleId, rowEl) {
        var resultEl = rowEl.querySelector('[data-result-for="' + moduleId + '"]');
        if (resultEl) { resultEl.textContent = "Checking\u2026"; }
        SYNO.SDS.Syno_Toolbox.apiCall("check", { module_id: moduleId }, (function(resp) {
            if (!resultEl) { return; }
            resultEl.innerHTML = resp && resp.success
                ? this.safeResultHtml(resp.result || "(no output)")
                : this.safeResultHtml("Error: " + ((resp && resp.message) || "unknown"));
            // A backup is being copied to another NAS right now: keep the
            // spinner on and keep checking until it has finished
            if (resp && resp.success && this.isBackupModuleId(moduleId) &&
                /Copying to remote NAS/.test(String(resp.result || ""))) {
                this.watchBackupCopy(moduleId);
            }
        }).createDelegate(this));
    },

    // ---------------------------------------------------------------
    // Collect current row state into the flat key=value shape
    // synotoolbox_api.sh's save action expects.
    // ---------------------------------------------------------------
    collectFormJson: function() {
        var self = this;
        var form = {};
        var rows = this.listEl.querySelectorAll(".tb-row");
        Ext.each(rows, function(rowEl) {
            var id = rowEl.getAttribute("data-module-id");
            var checkbox = rowEl.querySelector(".tb-enabled");
            form[id + "_enabled"] = checkbox.checked ? "yes" : "no";

            var hourEl = rowEl.querySelector(".tb-hour");
            if (hourEl) { form[id + "_hour"] = hourEl.value; }

            var frequencyEl = rowEl.querySelector(".tb-frequency");
            if (frequencyEl) { form[id + "_frequency"] = frequencyEl.value; }

            if (rowEl.getAttribute("data-module-id") === "config_backup" ||
                rowEl.querySelector(".tb-target-dir")) {
                var targetDirEl = rowEl.querySelector(".tb-target-dir");
                if (targetDirEl) { form[id + "_target_dir"] = targetDirEl.value; }

                var secretEl = rowEl.querySelector(".tb-backup-secret");
                if (secretEl) { form[id + "_shared_secret"] = secretEl.value; }

                var keepEl = rowEl.querySelector(".tb-backup-keep");
                if (keepEl) { form[id + "_keep_qty"] = keepEl.value; }

                // The two remote blocks live in the Settings modal now (a
                // page-level singleton), not in this row - see
                // wireConfigBackupRow/openBackupSettings. They belong to
                // whichever module's Settings is currently loaded into the
                // modal (self.backupsetActiveModId), NOT necessarily
                // config_backup - each of the three backup tools has its
                // own separate remote destinations, only the shared secret
                // above is actually config_backup's alone.
                var activeModId = self.backupsetActiveModId || "config_backup";
                Ext.each(self.backupsetBackdrop.querySelectorAll(".tb-remote-block"), function(block) {
                    var prefix = block.getAttribute("data-prefix"); // "remote_" or "remote2_"
                    var backupCb = block.querySelector(".tb-remote-backup");
                    form[activeModId + "_" + prefix + "backup"] = backupCb && backupCb.checked ? "yes" : "no";
                    form[activeModId + "_" + prefix + "ip"] = block.querySelector(".tb-remote-ip").value;
                    form[activeModId + "_" + prefix + "toolbox_port"] = block.querySelector(".tb-remote-port").value;
                    form[activeModId + "_" + prefix + "label"] = block.querySelector(".tb-remote-label").value;
                    // This UI only ever builds toolbox-method destinations
                    // (no SSH/File Station fields exist here anymore) - has
                    // to be written explicitly on every save, otherwise a
                    // fresh install falls through to the script's "ssh"
                    // default with none of the fields SSH needs, and an
                    // older install keeps whatever stale method value it
                    // had from before this redesign.
                    form[activeModId + "_" + prefix + "method"] = "toolbox";
                });
            }

            var pathEl = rowEl.querySelector(".tb-path");
            if (pathEl) { form[id + "_path"] = pathEl.value; }

            var volumesWrap = rowEl.querySelector(".tb-volumes-wrap");
            if (volumesWrap) {
                var vols = [];
                Ext.each(volumesWrap.querySelectorAll(".tb-volume-cb:checked"), function(cb) { vols.push(cb.value); });
                form[id + "_volumes"] = vols.join(",");
            }

            var kbEl = rowEl.querySelector(".tb-kb");
            if (kbEl) { form[id + "_kb"] = kbEl.value; }

            // VMM Resource Limits: empty = automatic. The script validates them.
            var vmmCpuEl = rowEl.querySelector(".tb-vmm-cpu");
            if (vmmCpuEl) { form[id + "_cpu_ratio"] = vmmCpuEl.value.trim(); }
            var vmmNetEl = rowEl.querySelector(".tb-vmm-networks");
            if (vmmNetEl) { form[id + "_max_networks"] = vmmNetEl.value.trim(); }

            var modeEl = rowEl.querySelector(".tb-mode");
            if (modeEl) { form[id + "_mode"] = modeEl.value; }

            var raidF1El = rowEl.querySelector(".tb-raid-f1");
            if (raidF1El) { form[id + "_raidf1"] = raidF1El.checked ? "raidf1" : ""; }

            var wolMacEl = rowEl.querySelector(".tb-wol-mac");
            if (wolMacEl) { form[id + "_mac"] = wolMacEl.value; }

            var wolHiddenEl = rowEl.querySelector(".tb-wol-hidden-macs");
            if (wolHiddenEl) { form[id + "_hidden_macs"] = wolHiddenEl.value; }

            var cpuIntervalEl = rowEl.querySelector(".tb-cpu-interval");
            if (cpuIntervalEl) { form[id + "_minute"] = cpuIntervalEl.value; }
        });

        // failed_logins_history is a hidden scheduled module that has no row
        // of its own: it follows the Failed Logins toggle, so its Task
        // Scheduler entry exists exactly while Failed Logins is switched on
        if (form.failed_logins_enabled !== undefined) {
            form.failed_logins_history_enabled = form.failed_logins_enabled;
        }
        return form;
    },

    onSave: function() {
        this.setStatus("Saving\u2026", true);
        this.saveBtn.disabled = true;
        var formData = this.collectFormJson();
        var changedIds = this.computeChangedModuleIds(formData);
        var formJson = Ext.encode(formData);
        // Save runs a newly enabled backup before it returns, so show the
        // backup rows' spinner from now (it carries on through the copy to
        // the other NAS - see watchBackupCopy)
        var backupIds = changedIds.filter(function(id) {
            return this.isBackupModuleId(id) && formData[id + "_enabled"] === "yes";
        }, this);
        backupIds.forEach(function(id) { this.setBackupBusy(id, true); }, this);
        SYNO.SDS.Syno_Toolbox.apiCall("save", { form_json: formJson }, "POST", (function(resp) {
            if (resp && resp.success) {
                this.setStatus("Saved");
                this.refreshAfterSave(changedIds, resp.results || {});
            } else {
                backupIds.forEach(function(id) { this.setBackupBusy(id, false); }, this);
                this.setStatus((resp && resp.message) || "Failed to save");
                this.saveBtn.disabled = false;
            }
        }).createDelegate(this));
    },

    // Which modules' _enabled state actually flipped, compared to what was
    // loaded (i.e. what the backend's own save-diff will have acted on).
    // Only these need their result text refreshed - editing seq_io's kb
    // value without toggling it, for example, doesn't change any other
    // row and shouldn't touch it.
    computeChangedModuleIds: function(formData) {
        var changed = [];
        this.modules.forEach(function(mod) {
            if (formData[mod.id + "_enabled"] !== mod.current_enabled) {
                changed.push(mod.id);
                return;
            }
            // Modules with "rerun_on_change" in the manifest are re-applied by
            // the backend when they stay enabled but one of their own fields
            // changed (seq_io's volumes/kb), so their result text needs
            // refreshing too. Mirrors synotoolbox_api.sh's CHANGED_KEYS rule.
            if (mod.rerun_on_change === true && mod.current_enabled === "yes") {
                var prefix = mod.id + "_";
                var curFields = mod.current_fields || {};
                var fieldChanged = Object.keys(formData).some(function(key) {
                    if (key.indexOf(prefix) !== 0 || key === prefix + "enabled") { return false; }
                    var cur = curFields[key.substring(prefix.length)];
                    return String(formData[key]) !== String(cur === undefined || cur === null ? "" : cur);
                });
                if (fieldChanged) { changed.push(mod.id); }
            }
        });
        return changed;
    },

    // Re-fetches state (cheap - one JSON call) to refresh the baseline for
    // the next Save's diff, but does NOT rebuild the DOM or re-run
    // listvolumes/listshares/discovernas/check/run for every row. Only the
    // rows whose enabled state actually changed this save get their result
    // text re-run, since those are the only ones the backend just acted on.
    // save()'s own captured output is shown directly when present (this is
    // the only place the "hard refresh" style messages can ever appear -
    // check_args is a read-only probe and never prints them). checkModule
    // is only a fallback for modules like restore_fan_speed that have no
    // disable_args, so save() ran nothing for them to capture.
    refreshAfterSave: function(changedIds, results) {
        var backupIds = changedIds.filter(this.isBackupModuleId, this);
        SYNO.SDS.Syno_Toolbox.apiCall("getstate", {}, (function(resp) {
            this.setDirty(false);
            if (!resp || !resp.success) {
                backupIds.forEach(function(id) { this.setBackupBusy(id, false); }, this);
                return;
            }
            this.modules = resp.result || [];
            this.dsmBuild = parseInt(resp.dsm_build, 10) || 0;

            var cpuMod = this.findModule("cpu_usage");
            var cpuNewlyEnabled = changedIds.indexOf("cpu_usage") !== -1 &&
                cpuMod && cpuMod.current_enabled === "yes";

            if (cpuNewlyEnabled) {
                // Seed one 0.0 point before the iframe reload inside
                // applyCPUUsageState, so the first load already shows
                // it instead of the "waiting for first sample"
                // fallback - see seedcpuusage in api.cgi and
                // cpu_usage.sh's "seed" arg.
                SYNO.SDS.Syno_Toolbox.apiCall("seedcpuusage", {}, (function() {
                    this.applyCPUUsageState();
                }).createDelegate(this));
            } else {
                this.applyCPUUsageState();
            }

            changedIds.forEach(function(id) {
                if (id === "cpu_usage") { return; } // handled by applyCPUUsageState above - no backend run needed, see refreshCPUUsageDisplay's comment
                var rowEl = this.listEl.querySelector('.tb-row[data-module-id="' + id + '"]');
                var mod = this.findModule(id);
                if (!rowEl || !mod) { return; }
                var hasCheckArgs = !!(mod.check_args && mod.check_args !== null);

                // save() output that is empty/whitespace-only counts as "nothing
                // captured" so check_args modules still fall through to checkModule
                // instead of showing "(no output)" (e.g. seq_io after Disable -> Save).
                var savedOut = (results && results[id] !== undefined) ? String(results[id]) : undefined;
                var hasSavedOut = savedOut !== undefined && savedOut.replace(/\s+/g, "") !== "";

                if (hasSavedOut) {
                    var resultEl = rowEl.querySelector('[data-result-for="' + id + '"]');
                    if (resultEl) { resultEl.innerHTML = this.safeResultHtml(savedOut); }
                    if (id === "failed_logins") { this.updateFailedLoginsView(); }
                } else if (hasCheckArgs) {
                    this.checkModule(id, rowEl);
                } else if (mod.live === true) {
                    var checkbox = rowEl.querySelector(".tb-enabled");
                    if (checkbox && checkbox.checked) {
                        // failed_logins already ran when its toggle was switched on
                        if (id === "failed_logins") { this.applyFailedLoginsView(); }
                        else { this.runModule(id, rowEl); }
                    } else {
                        var resultEl2 = rowEl.querySelector('[data-result-for="' + id + '"]');
                        if (resultEl2) { resultEl2.textContent = ""; }
                    }
                } else if (savedOut !== undefined) {
                    var resultEl3 = rowEl.querySelector('[data-result-for="' + id + '"]');
                    if (resultEl3) { resultEl3.innerHTML = this.safeResultHtml("(no output)"); }
                }
            }, this);

            // A backup that was just enabled may still be copying to another
            // NAS: the watcher keeps the spinner on and the status current
            // until it has finished. One that was just disabled has nothing
            // to wait for.
            backupIds.forEach(function(id) {
                var m = this.findModule(id);
                if (m && m.current_enabled === "yes") {
                    this.watchBackupCopy(id);
                } else {
                    this.setBackupBusy(id, false);
                }
            }, this);
        }).createDelegate(this));
    },

    onClose: function() {
        if (this.tbDocMouseDown) {
            Ext.getDoc().un("mousedown", this.tbDocMouseDown);
            this.tbDocMouseDown = null;
        }
        SYNO.SDS.Syno_Toolbox.MainWindow.superclass.onClose.apply(this, arguments);
        this.doClose();
        return true;
    }
});
