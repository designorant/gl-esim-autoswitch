// The eSIM Auto Switch page for the GL.iNet admin panel (firmware 4.8.5). Hand-written, no build step.
// Contract (the panel's loader, app.js loadViewBeforeEnter): it fetches /views/gl-sdk4-ui-<view>.common.js and
// eval()s it; the completion value of the file is the Vue 2 component. Stock bundles end the same way, with
// `module.exports=<component>`. The runtime has no template compiler, so the page uses render functions.
// Globals it relies on, all registered by app.js: $rpcRequest, $message, $t, gl-title, gl-card, gl-button,
// gl-switch, gl-tips, el-dialog, el-input, el-select, el-option.
// Pure helpers live in H and are exported as component.helpers for tests/ui (node --test).
module.exports = (function () {
  "use strict";

  var NS = "esim_autoswitch.";
  var NAME_RE = /^[A-Za-z0-9 ._-]+$/;
  var POLL_MS = 10000;
  var COLORS = { total: "#5272f7", roaming: "#00c8b5", near: "#f5a623", full: "#e04c7e" };

  var H = {};

  H.last4 = function (iccid) { return "…" + String(iccid || "").slice(-4); };

  H.gb = function (bytes) {
    var n = Number(bytes) / 1e9;
    if (!isFinite(n) || n < 0) n = 0;
    return n >= 100 ? n.toFixed(0) : n.toFixed(1);
  };

  // ok, near (within 10 points of the switch point) or full (at the switch point: limit less the margin).
  H.level = function (used, limit, marginPct) {
    if (limit == null) return "ok";
    var point = limit * (1 - (Number(marginPct) || 0) / 100);
    if (used >= point) return "full";
    if (used >= point - limit * 0.1) return "near";
    return "ok";
  };

  H.percent = function (used, limit) {
    if (limit == null) return 0;
    if (!(limit > 0)) return used > 0 ? 100 : 0;
    return Math.max(0, Math.min(100, (used / limit) * 100));
  };

  // A name the backend accepts: the characters it allows, at most 32.
  H.safeName = function (s) {
    var out = String(s || "").replace(/[^A-Za-z0-9 ._-]/g, "").trim().slice(0, 32);
    return out || "Profile";
  };

  function gbField(bytes) { return bytes == null ? "" : String(Math.round(bytes / 1e6) / 1000); }

  // The editable copy of the settings, from a get_status reply. Empty fields are "".
  H.draftFrom = function (status) {
    return {
      enabled: status.enabled === true,
      profiles: (status.profiles || []).map(function (p) {
        return {
          iccid: p.iccid, name: p.name === p.iccid ? "Profile " + p.iccid.slice(-4) : H.safeName(p.name),
          enabled: p.enabled !== false, total_gb: gbField(p.total_limit_bytes),
          roaming_gb: gbField(p.roaming_limit_bytes), next_reset: p.config_next_reset || "",
          repeat: p.repeat || "none", home_mcc: p.home_mcc || ""
        };
      })
    };
  };

  // set_config's params: empty fields left out (the router's RPC layer refuses null), numbers as numbers.
  H.toParams = function (draft) {
    return {
      enabled: draft.enabled === true,
      profiles: draft.profiles.map(function (d) {
        var p = { iccid: d.iccid, name: d.name, enabled: d.enabled === true, repeat: d.repeat || "none" };
        if (String(d.total_gb).trim() !== "") p.total_gb = Number(d.total_gb);
        if (String(d.roaming_gb).trim() !== "") p.roaming_gb = Number(d.roaming_gb);
        if (d.next_reset) p.next_reset = d.next_reset;
        if (d.home_mcc) p.home_mcc = d.home_mcc;
        return p;
      })
    };
  };

  H.same = function (a, b) { return JSON.stringify(a) === JSON.stringify(b); };

  // Profiles whose reset date changed to today or earlier: saving resets their counter at once.
  H.resetsNow = function (draft, status) {
    var old = {};
    (status.profiles || []).forEach(function (p) { old[p.iccid] = p.config_next_reset || ""; });
    return draft.profiles.filter(function (d) {
      return d.next_reset && d.next_reset !== old[d.iccid] && d.next_reset <= status.today;
    });
  };

  function isGb(s) { return /^\d+(\.\d{1,3})?$/.test(String(s).trim()) && Number(s) <= 1e6; }

  // Errors (translation keys) for the edit form.
  H.checkEdit = function (f) {
    var e = [];
    if (!NAME_RE.test(f.name) || !f.name.trim() || f.name.length > 32) e.push("err_name");
    if (String(f.total_gb).trim() !== "" && !isGb(f.total_gb)) e.push("err_gb");
    if (String(f.roaming_gb).trim() !== "" && !isGb(f.roaming_gb)) e.push("err_gb");
    if (isGb(f.total_gb) && isGb(f.roaming_gb) && Number(f.roaming_gb) > Number(f.total_gb)) e.push("err_roaming");
    if (f.next_reset && !/^\d{4}-\d{2}-\d{2}$/.test(f.next_reset)) e.push("err_date");
    if (f.home_mcc && !/^\d{3}$/.test(f.home_mcc)) e.push("err_mcc");
    return e;
  };

  H.checkUsage = function (f) {
    var e = [];
    if (!isGb(f.total_gb)) e.push("err_gb");
    if (String(f.roaming_gb).trim() !== "" && !isGb(f.roaming_gb)) e.push("err_gb");
    if (isGb(f.total_gb) && isGb(f.roaming_gb) && Number(f.roaming_gb) > Number(f.total_gb)) e.push("err_roaming");
    return e;
  };

  H.time = function (epoch) {
    var d = new Date(epoch * 1000);
    if (isNaN(d.getTime())) return "";
    return d.toLocaleString(undefined, { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
  };

  // One event in plain words: [translation key, values]. names: iccid -> name.
  H.eventText = function (e, names) {
    function n(iccid) { return names[iccid] || H.last4(iccid); }
    var k = e.kind;
    var why = e.reason === "outage" ? (e.cause || "outage") : e.reason;
    if (k === "switch_start") return ["ev_switch_start", { from: n(e.from), to: n(e.to), why: why }];
    if (k === "switch_done") return ["ev_switch_done", { from: n(e.from), to: n(e.to), s: e.seconds }];
    if (k === "switch_failed") return ["ev_switch_failed", { from: n(e.from), to: n(e.to), why: e.reason }];
    if (k === "switch_abandoned") return ["ev_switch_abandoned", { from: n(e.from), to: n(e.to) }];
    if (k === "adopted") return ["ev_adopted", { from: n(e.from), to: n(e.to) }];
    if (k === "reset") return ["ev_reset", { name: n(e.iccid), date: e.next_reset || "-" }];
    if (k === "adjust" && e.error) return ["ev_adjust_bad", {}];
    if (k === "adjust") return ["ev_adjust", { name: n(e.iccid), total: H.gb(e.total), roaming: H.gb(e.roaming) }];
    if (k === "alert") return ["ev_alert", { alert: e.alert }];
    if (k === "outage") return ["ev_outage", { name: n(e.iccid), why: e.cause || "-" }];
    if (k === "error") return ["ev_error", { what: e.what || "-", message: e.message || "" }];
    if (k === "config") return ["ev_config", { error: e.error || "" }];
    if (k === "state" && e.what === "fresh") return ["ev_fresh", {}];
    return ["ev_other", { kind: String(k) }];
  };

  H.alertKeys = function (status) {
    var a = status.alerts || {};
    return ["stock_cap", "exhausted", "fuse", "no_interface", "unmanaged"].filter(function (k) { return a[k] === true; });
  };

  var CSS = [
    "#esim-autoswitch-wrapper{padding:20px 0}",
    "#esim-autoswitch-wrapper .esa-card{margin-bottom:20px}",
    "#esim-autoswitch-wrapper .esa-head{display:flex;flex-wrap:wrap;align-items:center;gap:20px;justify-content:space-between}",
    "#esim-autoswitch-wrapper .esa-head-main{display:flex;align-items:center;gap:12px}",
    "#esim-autoswitch-wrapper .esa-sub{color:var(--text-weak);font-size:13px}",
    "#esim-autoswitch-wrapper .esa-strong{color:var(--text-regular);font-size:15px;font-weight:700}",
    "#esim-autoswitch-wrapper .esa-tips>*{margin-bottom:10px}",
    "#esim-autoswitch-wrapper .esa-row{display:grid;grid-template-columns:36px minmax(150px,1.2fr) minmax(220px,2fr) minmax(130px,1fr) auto;gap:16px;align-items:center;padding:16px 4px;border-bottom:1px solid var(--divider)}",
    "#esim-autoswitch-wrapper .esa-row:last-child{border-bottom:0}",
    "#esim-autoswitch-wrapper .esa-pos{width:30px;height:30px;border-radius:50%;background:var(--divider);display:flex;align-items:center;justify-content:center;font-weight:700;color:var(--text-regular)}",
    "#esim-autoswitch-wrapper .esa-name{font-weight:700;color:var(--text-regular);font-size:15px;word-break:break-word}",
    "#esim-autoswitch-wrapper .esa-badges{display:flex;flex-wrap:wrap;gap:6px;margin-top:6px}",
    "#esim-autoswitch-wrapper .esa-badge{font-size:12px;padding:1px 8px;border-radius:10px;background:var(--divider);color:var(--text-regular)}",
    "#esim-autoswitch-wrapper .esa-badge.is-active{background:rgba(0,200,181,.15);color:#00a896}",
    "#esim-autoswitch-wrapper .esa-badge.is-warn{background:rgba(245,166,35,.15);color:#b7770f}",
    "#esim-autoswitch-wrapper .esa-badge.is-bad{background:rgba(224,76,126,.12);color:#e04c7e}",
    "#esim-autoswitch-wrapper .esa-bar-label{display:flex;justify-content:space-between;font-size:13px;color:var(--text-weak);margin-top:6px}",
    "#esim-autoswitch-wrapper .esa-bar{height:8px;border-radius:4px;background:var(--divider);overflow:hidden;margin-top:4px}",
    "#esim-autoswitch-wrapper .esa-bar>span{display:block;height:100%;border-radius:4px}",
    "#esim-autoswitch-wrapper .esa-actions{display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end}",
    "#esim-autoswitch-wrapper .esa-actions .gl-btn{min-width:64px;height:32px}",
    "#esim-autoswitch-wrapper .esa-log li{display:flex;gap:16px;padding:10px 4px;border-bottom:1px solid var(--divider);font-size:14px;color:var(--text-regular)}",
    "#esim-autoswitch-wrapper .esa-log li>span:first-child{flex:0 0 120px;color:var(--text-weak)}",
    "#esim-autoswitch-wrapper .esa-empty{padding:16px 4px;color:var(--text-weak);font-size:14px}",
    "#esim-autoswitch-wrapper .esa-unmanaged li{display:flex;justify-content:space-between;align-items:center;padding:10px 4px;border-bottom:1px solid var(--divider)}",
    ".esa-dialog .esa-field{display:block;margin-bottom:14px}",
    ".esa-dialog .esa-field>span{display:block;font-size:13px;margin-bottom:6px}",
    ".esa-dialog .esa-errors{color:#e04c7e;font-size:13px;margin-top:6px}",
    ".esa-dialog .esa-note{font-size:13px;margin-bottom:14px}",
    ".esa-dialog .esa-footer{display:flex;gap:10px;justify-content:flex-end}",
    "@media (max-width:900px){#esim-autoswitch-wrapper .esa-row{grid-template-columns:36px 1fr}}"
  ].join("");

  function injectStyle() {
    if (typeof document === "undefined" || document.getElementById("esim-autoswitch-style")) return;
    var el = document.createElement("style");
    el.id = "esim-autoswitch-style";
    el.textContent = CSS;
    document.head.appendChild(el);
  }

  var render = {};

  // A keyboard-reachable gl-switch (the stock one is a clickable div).
  render.toggle = function (h, vm, value, label, onChange) {
    function flip() { onChange(!value); }
    return h("gl-switch", {
      attrs: { value: value, tabindex: 0, "aria-label": label },
      on: { change: function (v) { onChange(v); } },
      nativeOn: { keydown: function (ev) {
        if (ev.key === "Enter" || ev.key === " ") { ev.preventDefault(); flip(); }
      } }
    });
  };

  render.header = function (h, vm) {
    var s = vm.status, d = vm.draft, t = vm.tr;
    var active = (s.profiles || []).filter(function (p) { return p.active; })[0];
    var line = active ? t("using", { name: active.name }) + " · " + (s.roaming ? t("roaming") : t("home"))
      : (s.active_iccid ? t("using_unmanaged", { id: H.last4(s.active_iccid) }) : t("no_active"));
    if (s.switch) line = t("switching", { to: vm.nameOf(s.switch.to) });
    if (s.service_running === false) line = t("service_stopped");
    return h("gl-card", { staticClass: "esa-card" }, [h("div", { staticClass: "esa-head" }, [
      h("div", { staticClass: "esa-head-main" }, [
        render.toggle(h, vm, d.enabled, t("auto_switching"), function (v) { d.enabled = v; }),
        h("div", [h("div", { staticClass: "esa-strong" }, t("auto_switching")),
          h("div", { staticClass: "esa-sub" }, d.enabled ? t("auto_on") : t("auto_off"))])
      ]),
      h("div", [h("div", { staticClass: "esa-sub" }, t("now")), h("div", { staticClass: "esa-strong" }, line)]),
      h("div", { staticClass: "esa-actions" }, [
        vm.dirty ? h("span", { staticClass: "esa-sub", attrs: { role: "status" } }, t("unsaved")) : null,
        vm.dirty ? h("gl-button", { on: { click: vm.discard } }, t("discard")) : null,
        h("gl-button", { attrs: { type: "primary", disabled: !vm.dirty || vm.saving, loading: vm.saving },
          on: { click: vm.save } }, t("save"))
      ])
    ])]);
  };

  render.alerts = function (h, vm) {
    var s = vm.status, t = vm.tr;
    var items = H.alertKeys(s).map(function (k) {
      return h("gl-tips", { attrs: { state: "warning", tips: t("alert_" + k) } });
    });
    (s.config_errors || []).forEach(function (e) {
      items.push(h("gl-tips", { attrs: { state: "error", tips: t("config_error", { error: e }) } }));
    });
    if (s.card_read === false) items.push(h("gl-tips", { attrs: { state: "info", tips: t("card_unknown") } }));
    return items.length ? h("div", { staticClass: "esa-tips", attrs: { role: "alert" } }, items) : null;
  };

  render.bar = function (h, vm, label, used, limit, kind) {
    var lvl = H.level(used, limit, vm.status.margin_pct);
    var color = lvl === "full" ? COLORS.full : lvl === "near" ? COLORS.near : COLORS[kind];
    var text = H.gb(used) + " / " + (limit == null ? vm.tr("no_limit") : H.gb(limit) + " GB");
    return h("div", [
      h("div", { staticClass: "esa-bar-label" }, [h("span", label), h("span", text)]),
      h("div", { staticClass: "esa-bar", attrs: { role: "img", "aria-label": label + ": " + text } },
        [h("span", { style: { width: H.percent(used, limit) + "%", background: color } })])
    ]);
  };

  render.badges = function (h, vm, p, row) {
    var t = vm.tr, out = [];
    function b(cls, text) { out.push(h("span", { staticClass: "esa-badge", class: cls }, text)); }
    if (p.active) b("is-active", t("badge_active"));
    if (p.cooldown_until) b("is-warn", t("badge_cooldown", { time: H.time(p.cooldown_until) }));
    if (!row.enabled) b("", t("badge_disabled"));
    if (p.on_card === false) b("is-bad", t("badge_not_on_card"));
    if (H.level(p.total_bytes, p.total_limit_bytes, vm.status.margin_pct) === "full") b("is-bad", t("badge_used_up"));
    return h("div", { staticClass: "esa-badges" }, out);
  };

  render.profile = function (h, vm, row, i) {
    var t = vm.tr, p = vm.liveOf(row.iccid) || { total_bytes: 0, roaming_bytes: 0 };
    var n = vm.draft.profiles.length;
    var reset = p.next_reset ? t("resets_on", { date: p.next_reset }) + (row.repeat !== "none" ? " · " +
      t("repeat_" + row.repeat) : "") : t("no_reset");
    var sig = p.signal ? t("signal", { rat: p.signal.rat || "-", rsrp: p.signal.rsrp, time: H.time(p.signal.at) })
      : t("no_signal");
    return h("div", { staticClass: "esa-row", key: row.iccid }, [
      h("div", { staticClass: "esa-pos", attrs: { "aria-label": t("position", { n: i + 1 }) } }, String(i + 1)),
      h("div", [h("div", { staticClass: "esa-name" }, row.name),
        h("div", { staticClass: "esa-sub" }, "ICCID " + H.last4(row.iccid)), render.badges(h, vm, p, row)]),
      h("div", [render.bar(h, vm, t("total"), p.total_bytes, row.total_gb === "" ? null : row.total_gb * 1e9, "total"),
        render.bar(h, vm, t("roaming_used"), p.roaming_bytes, row.roaming_gb === "" ? null : row.roaming_gb * 1e9, "roaming")]),
      h("div", [h("div", { staticClass: "esa-sub" }, reset), h("div", { staticClass: "esa-sub" }, sig)]),
      h("div", { staticClass: "esa-actions" }, [
        h("gl-button", { attrs: { disabled: i === 0, "aria-label": t("move_up_label", { name: row.name }) },
          on: { click: function () { vm.move(i, -1); } } }, "↑"),
        h("gl-button", { attrs: { disabled: i === n - 1, "aria-label": t("move_down_label", { name: row.name }) },
          on: { click: function () { vm.move(i, 1); } } }, "↓"),
        h("gl-button", { on: { click: function () { vm.openEdit(i); } } }, t("edit")),
        h("gl-button", { attrs: { disabled: vm.status.adjust_pending === true || !vm.liveOf(row.iccid) },
          on: { click: function () { vm.openUsage(row); } } }, t("set_usage"))
      ])
    ]);
  };

  render.profiles = function (h, vm) {
    var rows = vm.draft.profiles.map(function (row, i) { return render.profile(h, vm, row, i); });
    var body = rows.length ? rows : [h("div", { staticClass: "esa-empty" }, vm.tr("no_profiles"))];
    if (vm.status.adjust_pending) body.unshift(h("gl-tips", { attrs: { state: "info", tips: vm.tr("adjust_pending") } }));
    return h("gl-card", { staticClass: "esa-card", attrs: { title: vm.tr("profiles_title") } }, body);
  };

  render.unmanaged = function (h, vm) {
    var t = vm.tr, taken = {};
    vm.draft.profiles.forEach(function (d) { taken[d.iccid] = true; });
    var list = (vm.status.unconfigured || []).filter(function (u) { return !taken[u.iccid]; });
    var body = list.length ? h("ul", { staticClass: "esa-unmanaged" }, list.map(function (u) {
      return h("li", { key: u.iccid }, [h("span", (u.name || t("unnamed")) + " · ICCID " + H.last4(u.iccid)),
        h("gl-button", { on: { click: function () { vm.add(u); } } }, t("add"))]);
    })) : h("div", { staticClass: "esa-empty" }, vm.status.card_read === false ? t("card_unknown") : t("none_unmanaged"));
    return h("gl-card", { staticClass: "esa-card", attrs: { title: t("unmanaged_title") } }, [body]);
  };

  render.log = function (h, vm) {
    var t = vm.tr, names = vm.names();
    var events = (vm.status.events || []).slice().reverse();
    var body = events.length ? h("ul", { staticClass: "esa-log" }, events.map(function (e, i) {
      var x = H.eventText(e, names);
      if (x[0] === "ev_alert") x[1].alert = t("alert_" + x[1].alert);
      return h("li", { key: i }, [h("span", H.time(e.at)), h("span", t(x[0], x[1]))]);
    })) : h("div", { staticClass: "esa-empty" }, t("no_events"));
    return h("gl-card", { staticClass: "esa-card", attrs: { title: t("log_title") } }, [body]);
  };

  render.field = function (h, vm, id, label, model, key, extra) {
    return h("label", { staticClass: "esa-field", attrs: { for: id } }, [h("span", label),
      h("el-input", { attrs: Object.assign({ id: id }, extra || {}), props: { value: model[key] },
        on: { input: function (v) { model[key] = v; } } })]);
  };

  render.dialog = function (h, vm, name, title, body, onOk, okText) {
    return h("el-dialog", {
      attrs: { title: title, visible: vm.dialog === name, "close-on-click-modal": false, "append-to-body": true,
        "custom-class": "esa-dialog" },
      on: { "update:visible": function (v) { if (!v) vm.dialog = null; } }
    }, body.concat([h("div", { slot: "footer", staticClass: "esa-footer" }, [
      h("gl-button", { on: { click: function () { vm.dialog = null; } } }, vm.tr("cancel")),
      h("gl-button", { attrs: { type: "primary" }, on: { click: onOk } }, okText || vm.tr("ok"))])]));
  };

  render.errors = function (h, vm) {
    return vm.formErrors.length ? h("div", { staticClass: "esa-errors", attrs: { role: "alert" } },
      vm.formErrors.map(function (k) { return h("div", vm.tr(k)); })) : null;
  };

  render.editDialog = function (h, vm) {
    var f = vm.form, t = vm.tr;
    if (vm.dialog !== "edit") return render.dialog(h, vm, "edit", t("edit_title"), [], function () {});
    return render.dialog(h, vm, "edit", t("edit_title"), [
      render.field(h, vm, "esa-name", t("f_name"), f, "name", { maxlength: 32 }),
      render.field(h, vm, "esa-total", t("f_total"), f, "total_gb", { inputmode: "decimal", placeholder: t("no_limit") }),
      render.field(h, vm, "esa-roaming", t("f_roaming"), f, "roaming_gb", { inputmode: "decimal", placeholder: t("no_limit") }),
      render.field(h, vm, "esa-reset", t("f_reset"), f, "next_reset", { type: "date" }),
      h("label", { staticClass: "esa-field", attrs: { for: "esa-repeat" } }, [h("span", t("f_repeat")),
        h("el-select", { attrs: { id: "esa-repeat" }, props: { value: f.repeat }, on: { input: function (v) { f.repeat = v; } } },
          ["monthly", "30d", "none"].map(function (r) {
            return h("el-option", { key: r, props: { value: r, label: t("repeat_" + r) } });
          }))]),
      render.field(h, vm, "esa-mcc", t("f_mcc"), f, "home_mcc", { maxlength: 3, inputmode: "numeric", placeholder: "234" }),
      h("div", { staticClass: "esa-field" }, [h("span", t("f_enabled")),
        render.toggle(h, vm, f.enabled, t("f_enabled"), function (v) { f.enabled = v; })]),
      render.errors(h, vm)
    ], vm.applyEdit, t("apply"));
  };

  render.usageDialog = function (h, vm) {
    var f = vm.form, t = vm.tr;
    if (vm.dialog !== "usage") return render.dialog(h, vm, "usage", t("usage_title"), [], function () {});
    return render.dialog(h, vm, "usage", t("usage_title"), [
      h("p", { staticClass: "esa-note" }, t("usage_note")),
      render.field(h, vm, "esa-used-total", t("f_used_total"), f, "total_gb", { inputmode: "decimal" }),
      render.field(h, vm, "esa-used-roaming", t("f_used_roaming"), f, "roaming_gb", { inputmode: "decimal" }),
      render.errors(h, vm)
    ], vm.applyUsage, t("save"));
  };

  render.confirmDialog = function (h, vm) {
    var names = (vm.confirmList || []).map(function (d) { return d.name; }).join(", ");
    return render.dialog(h, vm, "confirm", vm.tr("confirm_title"),
      [h("p", { staticClass: "esa-note" }, vm.tr("confirm_reset", { names: names }))],
      function () { vm.dialog = null; vm.send(); }, vm.tr("save_and_reset"));
  };

  var component = {
    name: "esim_autoswitch",
    data: function () {
      return { status: null, draft: null, base: null, loading: true, loadError: false, saving: false,
        busy: false, dialog: null, form: {}, formIndex: -1, formErrors: [], confirmList: [], timer: null };
    },
    computed: {
      dirty: function () { return !!this.draft && !H.same(this.draft, this.base); }
    },
    created: function () {
      injectStyle();
      document.addEventListener("visibilitychange", this.onVisible);
      this.fetch();
      this.timer = setInterval(this.poll, POLL_MS);
    },
    beforeDestroy: function () {
      clearInterval(this.timer);
      this.timer = null;
      document.removeEventListener("visibilitychange", this.onVisible);
    },
    methods: {
      tr: function (key, values) { return this.$t(NS + key, values); },
      rpc: function (method, params) {
        return this.$rpcRequest("call", ["sid", "esim_autoswitch", method, params || {}]);
      },
      onVisible: function () { if (document.visibilityState === "visible") this.poll(); },
      poll: function () { if (document.visibilityState !== "hidden" && !this.busy) this.fetch(); },
      fetch: function () {
        var vm = this;
        vm.busy = true;
        return vm.rpc("get_status").then(function (s) {
          if (!s || s.ok === false || !Array.isArray(s.profiles)) throw s || {};
          var wasDirty = vm.dirty;
          vm.status = s;
          vm.loadError = false;
          var fresh = H.draftFrom(s);
          if (!vm.draft || !wasDirty) { vm.draft = fresh; vm.base = H.draftFrom(s); }
          else { vm.base = fresh; } // unsaved edits stay; the next save replaces what the router has
        }).catch(function () { vm.loadError = true; })
          .then(function () { vm.loading = false; vm.busy = false; });
      },
      liveOf: function (iccid) {
        return (this.status.profiles || []).filter(function (p) { return p.iccid === iccid; })[0];
      },
      names: function () {
        var out = {};
        (this.status.unconfigured || []).forEach(function (u) { if (u.name) out[u.iccid] = u.name; });
        (this.draft.profiles || []).forEach(function (d) { out[d.iccid] = d.name; });
        return out;
      },
      nameOf: function (iccid) { return this.names()[iccid] || H.last4(iccid); },
      discard: function () { this.draft = H.draftFrom(this.status); this.base = H.draftFrom(this.status); },
      move: function (i, by) {
        var list = this.draft.profiles, j = i + by;
        if (j < 0 || j >= list.length) return;
        list.splice(j, 0, list.splice(i, 1)[0]);
      },
      add: function (u) {
        this.draft.profiles.push({ iccid: u.iccid, name: H.safeName(u.name || "Profile " + u.iccid.slice(-4)),
          enabled: true, total_gb: "", roaming_gb: "", next_reset: "", repeat: "monthly", home_mcc: "" });
      },
      openEdit: function (i) {
        this.formIndex = i;
        this.form = Object.assign({}, this.draft.profiles[i]);
        this.formErrors = [];
        this.dialog = "edit";
      },
      applyEdit: function () {
        this.formErrors = H.checkEdit(this.form);
        if (this.formErrors.length) return;
        var f = this.form;
        this.$set(this.draft.profiles, this.formIndex, Object.assign({}, f, {
          name: f.name.trim(), total_gb: String(f.total_gb).trim(), roaming_gb: String(f.roaming_gb).trim() }));
        this.dialog = null;
      },
      openUsage: function (row) {
        var p = this.liveOf(row.iccid);
        this.form = { iccid: row.iccid, total_gb: H.gb(p.total_bytes), roaming_gb: H.gb(p.roaming_bytes) };
        this.formErrors = [];
        this.dialog = "usage";
      },
      applyUsage: function () {
        var vm = this, f = vm.form;
        vm.formErrors = H.checkUsage(f);
        if (vm.formErrors.length) return;
        var params = { iccid: f.iccid, total_gb: Number(f.total_gb) };
        if (String(f.roaming_gb).trim() !== "") params.roaming_gb = Number(f.roaming_gb);
        vm.rpc("set_usage", params).then(function (r) {
          vm.report(r, "usage_saved");
          if (r && r.ok) { vm.dialog = null; vm.fetch(); }
        }).catch(function () {});
      },
      save: function () {
        this.confirmList = H.resetsNow(this.draft, this.status);
        if (this.confirmList.length) { this.dialog = "confirm"; return; }
        this.send();
      },
      send: function () {
        var vm = this;
        vm.saving = true;
        vm.rpc("set_config", H.toParams(vm.draft)).then(function (r) {
          vm.report(r, "saved");
          if (r && r.ok) { vm.base = JSON.parse(JSON.stringify(vm.draft)); return vm.fetch(); }
        }).catch(function () {}).then(function () { vm.saving = false; });
      },
      report: function (r, okKey) {
        if (r && r.ok) { this.$message.success(this.tr(okKey)); return; }
        var errs = (r && r.errors) || [];
        this.$message.error(this.tr("save_failed") + (errs.length ? " " + errs.join("; ") : ""));
      }
    },
    render: function (h) {
      var vm = this, t = vm.tr, kids = [h("gl-title", { attrs: { title: t("title") } })];
      if (vm.loading && !vm.status) {
        kids.push(h("gl-card", [h("div", { staticClass: "esa-empty", attrs: { role: "status" } }, t("loading"))]));
      } else if (!vm.status) {
        kids.push(h("gl-card", [h("div", { staticClass: "esa-empty", attrs: { role: "alert" } }, t("load_failed")),
          h("gl-button", { on: { click: vm.fetch } }, t("retry"))]));
      } else {
        if (vm.loadError) kids.push(h("gl-tips", { attrs: { state: "warning", tips: t("stale") } }));
        kids.push(render.header(h, vm), render.alerts(h, vm), render.profiles(h, vm), render.unmanaged(h, vm),
          render.log(h, vm), render.editDialog(h, vm), render.usageDialog(h, vm), render.confirmDialog(h, vm));
      }
      return h("div", { attrs: { id: "esim-autoswitch-wrapper" } }, kids);
    },
    helpers: H
  };
  return component;
})();
