// The eSIM Auto Switch page for the GL.iNet admin panel (firmware 4.8.5). Hand-written, no build step.
// Contract (the panel's loader, app.js loadViewBeforeEnter): it fetches /views/gl-sdk4-ui-<view>.common.js and
// eval()s it; the completion value of the file is the Vue 2 component. Stock bundles end the same way, with
// `module.exports=<component>`. The runtime has no template compiler, so the page uses render functions.
// Stock components used (registered by app.js): gl-title, gl-card, gl-button, gl-switch, gl-tips,
// gl-ellipsis-tooltip, GlDropdown, GlCollapse, el-dialog, el-form, el-form-item,
// el-input, el-select, el-option, el-tooltip. Values reach the panel's el-select wrapper only through attrs.
// Layout: logic lives in the pure helpers H (exported as component.helpers for tests/ui, node --test). H.rowView
// and H.headerView build view models; render.profileRow (a table row that stacks when narrow) and render.header
// draw them.
module.exports = (function () {
  "use strict";

  var NS = "esim_autoswitch.";
  var POLL_MS = 10000;
  var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  var GB_FIELDS = { total_gb: true, roaming_gb: true };
  var REPEATS = ["monthly", "30d", "none"];

  var H = {};

  function own(o, k) { return Object.prototype.hasOwnProperty.call(o, k); }
  function copy(o) { return JSON.parse(JSON.stringify(o)); }
  function pad2(n) { return (n < 10 ? "0" : "") + n; }
  function trim(s) { return String(s == null ? "" : s).trim(); }

  H.last4 = function (iccid) { return "…" + String(iccid || "").slice(-4); };

  // A name as the page shows it: every run of 12 or more digits (an ICCID, an IMSI) becomes "…" and its last 4 digits.
  // Applied where names enter the view models (rowView, headerView, seedView, watchState, the Add list).
  H.mask = function (name) {
    return name == null ? name : String(name).replace(/\d{12,}/g, function (run) { return H.last4(run); });
  };

  // Exact GB with 3 decimals (the contract's display rule for byte counts).
  H.gb3 = function (bytes) {
    var n = Number(bytes) / 1e9;
    return (isFinite(n) && n > 0 ? n : 0).toFixed(3);
  };

  // A short GB figure for bars: one decimal, none from 100 GB.
  H.gbShort = function (bytes) {
    var n = Number(bytes) / 1e9;
    if (!isFinite(n) || n < 0) n = 0;
    return n >= 100 ? n.toFixed(0) : n.toFixed(1);
  };

  // Where home data ends, as spoken: gbShort, or the exact format where that says 0.0 (at least its smallest step).
  function homeGb(bytes) {
    var short = H.gbShort(bytes);
    return bytes > 0 && Number(short) === 0 ? H.gb3(Math.max(bytes, 1e6)) : short;
  }

  // A limit as an input shows it: GB, at most 3 decimals, "" for no limit.
  H.limitInput = function (bytes) {
    return bytes == null ? "" : String(Math.round(Number(bytes) / 1e6) / 1000);
  };

  // A status the page may edit from: a real reply whose config was read.
  H.usable = function (s) {
    return !!s && s.ok !== false && Array.isArray(s.profiles) && s.config_unreadable !== true &&
      typeof s.enabled === "boolean";
  };

  H.order = function (s) { return s.profiles.map(function (p) { return p.iccid; }); };

  // The switches an older router may not report, by set_config field: the name in the page's view, and the part of the
  // status that holds the field.
  var OPTIONAL = {
    leave_seed: { view: "leaveSeed", holder: function (s) { return s.seed; } },
    save_roaming: { view: "saveRoaming", holder: function (s) { return s; } }
  };

  // An optional setting as the router reports it, or null: a setting the router does not report is never shown or sent.
  function optionOf(s, k) {
    var at = OPTIONAL[k].holder(s);
    return at && typeof at[k] === "boolean" ? at[k] : null;
  }

  function sameList(a, b) { return a.length === b.length && a.every(function (x, i) { return x === b[i]; }); }

  // What the Edit form shows for a row: the stored values, rounded for display.
  H.baseForm = function (p) {
    p = p || {};
    return { total_gb: H.limitInput(p.total_limit_bytes), roaming_gb: H.limitInput(p.roaming_limit_bytes),
      next_reset: p.config_next_reset || "", repeat: p.repeat || "none", enabled: p.enabled !== false };
  };

  H.formFor = function (p, edits) { return Object.assign(H.baseForm(p), edits || {}); };

  function norm(k, v) { return k === "enabled" ? v === true : trim(v); }
  function same(k, a, b) {
    if (GB_FIELDS[k] && a !== "" && b !== "" && isFinite(Number(a)) && isFinite(Number(b))) return Number(a) === Number(b);
    return a === b;
  }

  function isGb(s) { return /^\d{1,7}(\.\d{1,3})?$/.test(trim(s)) && Number(s) <= 1e6; }
  function realDate(s) {
    var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
    if (!m) return false;
    var d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
    return d.getUTCFullYear() === +m[1] && d.getUTCMonth() === +m[2] - 1 && d.getUTCDate() === +m[3];
  }

  // Errors of the Edit form, as { field: translation key }.
  H.checkEdit = function (f) {
    var e = {};
    if (trim(f.total_gb) !== "" && !isGb(f.total_gb)) e.total_gb = "err_gb";
    if (trim(f.roaming_gb) !== "" && !isGb(f.roaming_gb)) e.roaming_gb = "err_gb";
    else if (isGb(f.total_gb) && isGb(f.roaming_gb) && Number(f.roaming_gb) > Number(f.total_gb)) e.roaming_gb = "err_roaming";
    if (trim(f.next_reset) !== "" && !realDate(trim(f.next_reset))) e.next_reset = "err_date";
    if (REPEATS.indexOf(f.repeat) < 0) e.repeat = "err_repeat";
    return e;
  };

  function param(k, v) { return GB_FIELDS[k] && v !== "" ? Number(v) : v; }

  // ---- Auto-save requests: one per action, the smallest partial set_config (null: it would change nothing) ----
  // The fields the Edit dialog sends (Use is a switch in the row, never in the dialog). Never home_mcc: the status
  // gives the effective home country (config or learned), so the page shows it read-only and set_config keeps a
  // config override because it is never sent.
  var EDIT_FIELDS = ["total_gb", "roaming_gb", "next_reset", "repeat"];
  function partial(extra) { return Object.assign({ partial: true }, extra); }

  // Two lists hold the same ICCIDs (in any order).
  H.sameSet = function (a, b) { return a.length === b.length && a.every(function (k) { return b.indexOf(k) >= 0; }); };

  H.reqMaster = function (s, v) { return v === s.enabled ? null : partial({ enabled: v }); };

  function reqOption(s, k, v) {
    var cur = optionOf(s, k), req = {};
    req[k] = v;
    return cur === null || v === cur ? null : partial(req);
  }
  H.reqRecovery = function (s, v) { return reqOption(s, "leave_seed", v); };
  H.reqSaveRoaming = function (s, v) { return reqOption(s, "save_roaming", v); };

  H.reqUse = function (p, v) { return (p.enabled !== false) === v ? null : partial({ profiles: [{ iccid: p.iccid, enabled: v }] }); };

  // The Edit dialog's Save. opened: the form as the dialog showed it. Only the fields the owner changed in the dialog
  // count (a blank field left alone never sends ""), and only where they differ from the router's value now.
  H.reqEdit = function (p, opened, form) {
    var now = H.baseForm(p), row = { iccid: p.iccid };
    EDIT_FIELDS.forEach(function (k) {
      if (!own(form, k)) return;
      var v = norm(k, form[k]);
      if (same(k, v, norm(k, opened[k])) || same(k, v, norm(k, now[k]))) return;
      row[k] = param(k, v);
    });
    return Object.keys(row).length > 1 ? partial({ profiles: [row] }) : null;
  };

  // A card profile added to the list: on for switching, as before; never a name (names come from the card).
  H.reqAdd = function (u) { return partial({ profiles: [{ iccid: u.iccid, enabled: true }] }); };

  H.reqRemove = function (iccid) { return partial({ remove: [iccid] }); };

  // The whole stored order, rearranged; null when it is the stored order or not a permutation of the stored ICCIDs.
  H.reqOrder = function (s, order) {
    var stored = H.order(s);
    return !H.sameSet(stored, order) || sameList(stored, order) ? null : partial({ order: order.slice() });
  };

  // The router's refusal of an order whose set of profiles is not the stored one.
  var LIST_CHANGED = "The list changed on the router. Reload and try again.";
  H.listChanged = function (r) { return !!r && Array.isArray(r.errors) && r.errors.indexOf(LIST_CHANGED) >= 0; };

  // A request that sets a reset date of today or earlier: saving it resets the counter at once.
  H.resetsNow = function (req, s) {
    return ((req && req.profiles) || []).some(function (r) {
      return typeof r.next_reset === "string" && r.next_reset !== "" && r.next_reset <= s.today;
    });
  };

  // The optimistic value of a request (pure): what the page shows from the send until a get_status issued after it
  // is accepted. { enabled?, leaveSeed?, saveRoaming?, edits: { iccid: sent fields }, removed: { iccid: true }, order? }.
  H.overlayOf = function (req) {
    var ov = { edits: {}, removed: {} };
    if (own(req, "enabled")) ov.enabled = req.enabled;
    Object.keys(OPTIONAL).forEach(function (k) { if (own(req, k)) ov[OPTIONAL[k].view] = req[k]; });
    (req.profiles || []).forEach(function (r) {
      var e = {};
      Object.keys(r).forEach(function (k) { if (k !== "iccid") e[k] = r[k]; });
      ov.edits[r.iccid] = e;
    });
    (req.remove || []).forEach(function (k) { ov.removed[k] = true; });
    if (req.order) ov.order = req.order.slice();
    return ov;
  };

  // The status after the router took req (pure): the page builds its next request from it until the next reply comes,
  // so a write whose follow-up get_status failed is reversed by the reverse request. Fields map as get_status reports
  // them: GB to bytes ("" deletes), next_reset to config_next_reset. An added card profile becomes a row (its name and
  // Seed Profile tag from unconfigured, usage unknown until the next reply); a removed one on a known card goes back
  // to unconfigured.
  var BYTES = { total_gb: "total_limit_bytes", roaming_gb: "roaming_limit_bytes" };
  H.afterWrite = function (s, req) {
    var out = copy(s), rm = req.remove || [], unc = out.unconfigured || [];
    if (own(req, "enabled")) out.enabled = req.enabled;
    Object.keys(OPTIONAL).forEach(function (k) {
      var at = OPTIONAL[k].holder(out);
      if (own(req, k) && at) at[k] = req[k];
    });
    out.profiles = out.profiles.filter(function (p) {
      if (rm.indexOf(p.iccid) < 0) return true;
      if (out.card_known !== false && p.on_card === true) {
        unc.push(p.is_seed === true ? { iccid: p.iccid, name: p.name, is_seed: true } : { iccid: p.iccid, name: p.name });
      }
      return false;
    });
    (req.profiles || []).forEach(function (r) {
      var p = out.profiles.filter(function (x) { return x.iccid === r.iccid; })[0];
      if (!p) {
        var u = unc.filter(function (x) { return x.iccid === r.iccid; })[0] || {};
        p = { iccid: r.iccid, name: u.name || "", enabled: true, repeat: "none", on_card: true, total_bytes: 0,
          roaming_bytes: 0, signal_level: 0 };
        if (u.is_seed === true) p.is_seed = true;
        out.profiles.push(p);
        unc = unc.filter(function (x) { return x.iccid !== r.iccid; });
      }
      Object.keys(r).forEach(function (k) {
        var v = r[k];
        if (BYTES[k]) { if (v === "") delete p[BYTES[k]]; else p[BYTES[k]] = Number(v) * 1e9; }
        else if (k === "next_reset") { if (v === "") { delete p.config_next_reset; delete p.next_reset; } else p.config_next_reset = p.next_reset = v; }
        else if (k !== "iccid") p[k] = v;
      });
    });
    out.unconfigured = unc;
    if (req.order) {
      out.profiles = req.order.map(function (k) { return out.profiles.filter(function (p) { return p.iccid === k; })[0]; })
        .filter(Boolean);
    }
    return out;
  };

  // What the page shows (pure): the router's status under an overlay (ov) and the order mode's working order (work),
  // as { enabled, leaveSeed, saveRoaming, order, edits }. Rows are stored profiles only: the wanted order keeps the stored ICCIDs it
  // names, then any it lacks in the router's order; a removal in flight is left out.
  H.view = function (s, ov, work) {
    ov = ov || { edits: {}, removed: {} };
    var stored = H.order(s), rm = ov.removed || {};
    var want = (work || ov.order || stored).filter(function (k) { return stored.indexOf(k) >= 0; });
    var order = want.concat(stored.filter(function (k) { return want.indexOf(k) < 0; }))
      .filter(function (k) { return !rm[k]; });
    var out = { enabled: own(ov, "enabled") ? ov.enabled : s.enabled, order: order, edits: ov.edits || {} };
    Object.keys(OPTIONAL).forEach(function (k) {
      var name = OPTIONAL[k].view;
      out[name] = own(ov, name) ? ov[name] : optionOf(s, k);
    });
    return out;
  };

  // The Remove dialog's line for the profile in use, as { key, values }, or null for another profile. The daemon never
  // switches away from a Normal Profile in use; an unmanaged Seed Profile it leaves through Seed Profile recovery.
  H.removeInUse = function (s, iccid) {
    if (!s || s.active_iccid !== iccid) return null;
    var p = s.profiles.filter(function (x) { return x.iccid === iccid; })[0];
    if (!p || p.is_seed !== true) return { key: "remove_in_use" };
    var m = H.outageMinutes(s.seed);
    if (m === null) return { key: "remove_in_use_seed" };
    if (m === 1) return { key: "remove_in_use_seed_one", values: { n: m } };
    return { key: "remove_in_use_seed_n", values: { n: m } };
  };

  // Reorder, pure: the item at `from` moves to `to`; out-of-range moves return the list unchanged.
  H.moveTo = function (list, from, to) {
    if (from < 0 || from >= list.length || to < 0 || to >= list.length || from === to) return list.slice();
    var out = list.slice();
    out.splice(to, 0, out.splice(from, 1)[0]);
    return out;
  };

  H.moveBy = function (list, item, by) { var i = list.indexOf(item); return i < 0 ? list.slice() : H.moveTo(list, i, i + by); };

  // After a move button is pressed: the button that keeps focus ("up" or "down"). The pressed one, unless the row
  // reached the end it moved towards, where that button is disabled and its counterpart takes focus.
  H.focusAfterMove = function (position, count, dir) {
    if (dir === "up" && position <= 1) return "down";
    if (dir === "down" && position >= count) return "up";
    return dir;
  };

  // Usage correction: only the fields typed; errors as { field: key }.
  H.checkUsage = function (f, p) {
    var e = {}, t = trim(f.total_gb), r = trim(f.roaming_gb);
    if (t === "" && r === "") e.total_gb = "err_usage_empty";
    if (t !== "" && !isGb(t)) e.total_gb = "err_gb";
    if (r !== "" && !isGb(r)) e.roaming_gb = "err_gb";
    if (!e.total_gb && !e.roaming_gb && r !== "") {
      var cap = t !== "" ? Number(t) * 1e9 : Number((p || {}).total_bytes) || 0;
      if (Number(r) * 1e9 > cap) e.roaming_gb = "err_roaming_used";
    }
    return e;
  };

  H.usageParams = function (f, iccid) {
    var out = { iccid: iccid };
    if (trim(f.total_gb) !== "") out.total_gb = Number(f.total_gb);
    if (trim(f.roaming_gb) !== "") out.roaming_gb = Number(f.roaming_gb);
    return out;
  };

  // "6 Jan", or "6 Jan 2028" outside the router's current year.
  H.dateText = function (ymd, today) {
    var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(ymd || "");
    if (!m) return "";
    var out = Number(m[3]) + " " + MONTHS[Number(m[2]) - 1];
    return String(today || "").slice(0, 4) === m[1] ? out : out + " " + m[1];
  };

  // A machine-readable time for <time datetime>, "" for a bad epoch.
  H.isoTime = function (epoch) {
    var d = new Date(Number(epoch) * 1000);
    return isNaN(d.getTime()) ? "" : d.toISOString();
  };

  H.clock = function (epoch) {
    var d = new Date(epoch * 1000);
    return isNaN(d.getTime()) ? "" : pad2(d.getHours()) + ":" + pad2(d.getMinutes());
  };

  // "7 Dec, 04:08" in the browser's time zone.
  H.time = function (epoch) {
    var d = new Date(epoch * 1000);
    if (isNaN(d.getTime())) return "";
    return d.getDate() + " " + MONTHS[d.getMonth()] + ", " + H.clock(epoch);
  };

  // A recent moment as "04:18", an older one as "6 Dec".
  H.when = function (epoch, now) {
    var d = new Date(epoch * 1000);
    if (isNaN(d.getTime())) return "";
    if (now != null && now - epoch < 86400 && now >= epoch) return H.clock(epoch);
    return d.getDate() + " " + MONTHS[d.getMonth()];
  };

  var SIGNAL_WORDS = ["very_weak", "weak", "fair", "good", "excellent"];

  // The last signal's network type: get_status's display form (signal.rat_label: "LTE", "5G", "No service") as
  // { text } when present. Else, from an older service, the stored word (signal.rat): { key: "net_no_service" } for
  // the modem's raw NOSERVICE, { text } for any other, or null when there is none.
  H.netType = function (rat, label) {
    var l = typeof label === "string" ? label.trim() : "";
    if (l) return { text: l };
    var s = typeof rat === "string" ? rat.trim() : "";
    if (!s) return null;
    if (s.toUpperCase() === "NOSERVICE") return { key: "net_no_service" };
    return { text: s };
  };

  // The last signal: its word, the bars lit (the level, 0-4) and their tone, the network type (H.netType) and when it
  // was seen.
  H.signalView = function (level, sig, now) {
    var n = Math.max(0, Math.min(4, Number(level) || 0));
    return { word: SIGNAL_WORDS[n], bars: n, tone: n >= 3 ? "success" : n === 2 ? "warning" : "error", net: H.netType(sig.rat, sig.rat_label),
      time: H.when(sig.at, now), rsrp: sig.rsrp };
  };

  // One bar: used, limit, fill percent, tone (full at the switch point: limit less the margin), the visible text
  // and, only with a limit, the progressbar's values (percent) and its spoken text ("12.3 of 50.0 GB used").
  // homeEnd (optional, H.homeEnd): the bytes at which home data ends; its mark's place (percent), also spoken.
  H.bar = function (used, limit, marginPct, homeEnd) {
    used = Number(used) || 0;
    var b = { used: used, limit: limit == null ? null : Number(limit), percent: 0, tone: "normal", mark: null,
      text: { key: "bar_no_limit", values: { used: H.gbShort(used) } }, progress: null };
    if (b.limit == null) return b;
    b.percent = b.limit > 0 ? Math.max(0, Math.min(100, used / b.limit * 100)) : 100;
    if (used >= b.limit * (1 - (Number(marginPct) || 0) / 100)) b.tone = "full";
    var values = { used: H.gbShort(used), limit: H.gbShort(b.limit) };
    b.text = { key: "bar_of", values: values };
    b.progress = { min: 0, max: 100, now: Math.round(b.percent), valueText: { key: "bar_aria", values: values } };
    if (homeEnd == null) return b;
    b.mark = homeEnd / b.limit * 100;
    b.progress.valueText = { key: "bar_aria_home", values: Object.assign({ home: homeGb(homeEnd) }, values) };
    return b;
  };

  // Where a profile's home data ends (bytes): the total less the roaming cap, while Save roaming data is on (saving).
  // null: nothing to mark (saving off or not reported, a limit missing, or no home data).
  H.homeEnd = function (total, cap, saving) {
    return saving === true && total != null && cap != null && cap >= 0 && cap < total ? total - cap : null;
  };

  // The attributes of a bar's track: a named progressbar with a limit; without one, decoration only.
  H.barAttrs = function (b, label, valueText) {
    if (!b.progress) return { "aria-hidden": "true" };
    return { role: "progressbar", "aria-label": label, "aria-valuemin": b.progress.min, "aria-valuemax": b.progress.max,
      "aria-valuenow": b.progress.now, "aria-valuetext": valueText };
  };

  // The read-only home network of the Edit dialog: { known, name, mcc, note }. name is the country's name or null
  // (then the page says "country code 234"); note is a translation key: where the value comes from.
  H.homeView = function (p) {
    p = p || {};
    var mcc = /^\d{3}$/.test(String(p.home_mcc || "")) ? String(p.home_mcc) : "";
    if (!mcc) return { known: false, name: null, mcc: "", note: "home_note_unknown" };
    return { known: true, name: (p.home_country && p.home_country.name) || null, mcc: mcc,
      note: p.home_source === "config" ? "home_note_config" : "home_note_learned" };
  };

  // A state badge: translation key, values, tone (success, warning, error, plain).
  H.badge = function (p) {
    var st = p.state;
    if (st === "active") return { key: "state_active", tone: "success" };
    if (st === "cooldown") return { key: p.cooldown_until ? "state_cooldown" : "state_cooldown_plain",
      values: { time: H.clock(p.cooldown_until) }, tone: "warning" };
    if (st === "exhausted") return { key: "state_exhausted", tone: "error" };
    if (st === "roaming_capped") return { key: "state_roaming_capped", tone: "warning" };
    if (st === "roaming_saved") return { key: "state_roaming_saved", tone: "plain" };
    if (st === "disabled") return { key: "state_disabled", tone: "plain" };
    if (st === "not_on_card") return { key: "state_not_on_card", tone: "error" };
    return { key: "state_ready", tone: "plain" };
  };

  // The accessible names of a row's controls, as { control: { key, values } }; every layout uses these.
  H.rowLabels = function (name) {
    var v = { name: name };
    return { toggle: { key: "use_profile", values: v }, edit: { key: "edit_label", values: v },
      usage: { key: "set_usage_label", values: v }, actions: { key: "actions_label", values: v },
      up: { key: "move_up_label", values: v }, down: { key: "move_down_label", values: v },
      remove: { key: "remove_label", values: v } };
  };

  // The view model of one profile row: everything a row layout draws, already in words and numbers. v: the page's view
  // (H.view); a request in flight shows its values (v.edits).
  H.rowView = function (iccid, i, v, s) {
    var p = s.profiles.filter(function (x) { return x.iccid === iccid; })[0] ||
      { iccid: iccid, name: "", total_bytes: 0, roaming_bytes: 0, signal_level: 0 };
    var e = v.edits[iccid] || {};
    var f = H.formFor(p, e);
    // A limit in whole bytes: the one being saved, as the router will read it, else the router's exact one (the form's
    // value is rounded).
    var limit = function (k) { return !own(e, k) ? p[BYTES[k]] : e[k] === "" ? null : Math.round(Number(e[k]) * 1e9); };
    var total = limit("total_gb"), cap = limit("roaming_gb");
    var resetDate = own(e, "next_reset") ? e.next_reset : (p.next_reset || "");
    var sig = p.signal || null;
    var name = H.mask(p.name) || H.last4(iccid);
    return {
      iccid: iccid, position: i + 1, count: v.order.length, last4: H.last4(iccid),
      name: name, isSeed: p.is_seed === true,
      labels: H.rowLabels(name), refs: H.rowRefs(iccid),
      enabled: f.enabled, badge: H.badge(p),
      total: H.bar(p.total_bytes, total, s.margin_pct, H.homeEnd(total, cap, v.saveRoaming)),
      roaming: H.bar(p.roaming_bytes, cap, s.margin_pct),
      reset: resetDate ? { date: H.dateText(resetDate, s.today), repeat: f.repeat } : null,
      signal: sig ? H.signalView(p.signal_level, sig, s.now) : null,
      canSetUsage: s.adjust_pending !== true
    };
  };

  // "Using X · roaming in Spain" (the serving network's country when the status names it, else "· roaming"), or
  // "Using X · at home".
  H.usingLine = function (name, roaming, country) {
    if (!roaming) return { key: "now_using_home", values: { name: name } };
    if (country && country.name) return { key: "now_using_roaming_in", values: { name: name, country: country.name } };
    return { key: "now_using_roaming", values: { name: name } };
  };

  // The active profile's card label (active_label), else "…1234".
  H.activeLabel = function (s) { return H.mask(s.active_label) || H.last4(s.active_iccid); };

  // Minutes left until the router's switch_at, on the router's clock (s.now plus the seconds since the reply arrived):
  // { key: "seed_countdown", n } from one minute, "seed_countdown_soon" under it; never negative.
  H.countdown = function (s, sinceS) {
    var left = Number(s.seed.switch_at) - (Number(s.now) + Math.max(0, Number(sinceS) || 0));
    if (!isFinite(left) || left < 60) return { key: "seed_countdown_soon", n: 0 };
    return { key: "seed_countdown", n: Math.round(left / 60) };
  };

  // The latch id rearm_seed needs, exactly as get_status gave it: a non-empty string, else null (the service refuses a
  // number and a missing id, so Rearm waits for the next status).
  H.attemptId = function (v) { return typeof v === "string" && v !== "" ? v : null; };

  // The setup-profile part of the header while the card is on its setup profile (active_kind "seed"), or null.
  // phase: off (leave_seed or switching is off: the daemon acts only with both, seed.lua), stuck (the one attempt is used; Rearm), countdown (switch_at present) or waiting.
  // lines: { key, values, tone } under the main line; rearm: the attempt to rearm (stuck only).
  H.seedView = function (s, sinceS) {
    if (s.active_kind !== "seed") return null;
    var sd = s.seed || {}, out = { phase: "waiting", lines: [], rearm: null };
    if (sd.leave_seed !== true || s.enabled !== true) {
      out.phase = "off";
      out.lines.push({ key: "seed_recovery_off", tone: "plain" });
    } else if (sd.recovery_used === true) {
      out.phase = "stuck";
      out.lines.push({ key: "seed_stuck", tone: "warning" });
      out.rearm = { attemptId: H.attemptId(sd.attempt_id) };
    } else if (sd.switch_at != null) {
      var c = H.countdown(s, sinceS);
      out.phase = "countdown";
      // switch_at comes only with a target, so a name or its last digits is there.
      out.lines.push({ key: c.key, values: { name: H.mask(sd.target_name) || "…" + (sd.target_iccid_tail || ""), n: c.n }, tone: "plain" });
    } else {
      var m = H.outageMinutes(sd);
      if (m === null) out.lines.push({ key: "seed_waiting", tone: "plain" });
      else if (m === 1) out.lines.push({ key: "seed_waiting_one", values: { n: m }, tone: "plain" });
      else out.lines.push({ key: "seed_waiting_n", values: { n: m }, tone: "plain" });
    }
    return out;
  };

  // The minutes the service waits with no mobile connection before leaving the setup profile (seed.outage_minutes):
  // a positive number, else null (the older wording is shown).
  H.outageMinutes = function (sd) {
    var m = sd ? sd.outage_minutes : null;
    return typeof m === "number" && isFinite(m) && m > 0 ? m : null;
  };

  // The recovery switch's help line, as { key, values }.
  H.leaveHelp = function (s) {
    var m = H.outageMinutes(s.seed);
    if (m === null) return { key: "leave_seed_help" };
    if (m === 1) return { key: "leave_seed_help_one", values: { n: m } };
    return { key: "leave_seed_help_n", values: { n: m } };
  };

  // The main line of the header ("Now"): what runs, as { key, values }. active_kind decides: seed and unknown have their
  // own lines; unmanaged a plain one; managed, none (and a status without active_kind) name the profile in use.
  H.nowLine = function (s) {
    var names = {};
    s.profiles.forEach(function (p) { names[p.iccid] = H.mask(p.name); });
    (s.unconfigured || []).forEach(function (u) { if (u.name) names[u.iccid] = H.mask(u.name); });
    var nameOf = function (k) { return names[k] || H.last4(k); }, kind = s.active_kind;
    if (s.switch && s.switch.to) return { key: "now_switching", values: { to: nameOf(s.switch.to) } };
    if (kind === "seed") return { key: "now_seed", values: { name: H.activeLabel(s) } };
    if (kind === "unknown") return { key: "now_unknown" };
    if (kind === "unmanaged") return { key: "now_using_unmanaged", values: { name: H.activeLabel(s) } };
    if (s.active_iccid && names[s.active_iccid] && s.profiles.some(function (p) { return p.iccid === s.active_iccid; }))
      return H.usingLine(nameOf(s.active_iccid), s.roaming, s.network_country);
    if (s.active_iccid) return { key: "now_using_unmanaged", values: { name: nameOf(s.active_iccid) } };
    return { key: "now_none" };
  };

  // The recovery switch is on the page: the card is on its Seed Profile, no switch is pending (the Seed Profile block is
  // hidden then) and the status reports leave_seed.
  H.recoveryShown = function (s) {
    return !!s && !s.switch && s.active_kind === "seed" && optionOf(s, "leave_seed") !== null;
  };

  // The header's view model from the page's view (H.view): what runs now (now), the setup-profile part (seed) and the
  // freshness.
  H.headerView = function (s, v, ageS, sinceS) {
    return { enabled: v.enabled, leaveSeed: v.leaveSeed, showLeave: H.recoveryShown(s) && typeof v.leaveSeed === "boolean",
      saveRoaming: v.saveRoaming, showSave: typeof v.saveRoaming === "boolean", leaveHelp: H.leaveHelp(s), now: H.nowLine(s),
      seed: s.switch ? null : H.seedView(s, sinceS), fresh: H.freshness(s, ageS) };
  };

  // The page-level phase of the active profile, for the live region: a setup-profile phase, unmanaged or unknown;
  // null for a managed profile. The main line and the line under it are spoken when the phase changes.
  H.phase = function (s, sinceS) {
    if (!s || s.switch) return null;
    var sv = H.seedView(s, sinceS);
    if (sv) return { phase: "seed_" + sv.phase, say: { key: "now_seed", values: { name: H.activeLabel(s) }, also: sv.lines[0] } };
    if (s.active_kind === "unknown") return { phase: "unknown", say: { key: "now_unknown" } };
    if (s.active_kind === "unmanaged") return { phase: "unmanaged",
      say: { key: "now_using_unmanaged", values: { name: H.activeLabel(s) } } };
    return null;
  };

  // The age of the router's state copy now: get_status's state_age_s at reply time plus the seconds since the reply
  // arrived. null when the reply has no state_age_s (no state could be read).
  H.ageAt = function (s, sinceReplyS) {
    var a = s ? Number(s.state_age_s) : NaN;
    if (!s || s.state_age_s == null || !isFinite(a)) return null;
    return Math.max(0, a) + Math.max(0, Number(sinceReplyS) || 0);
  };

  // How fresh the page's data is, from the state copy's age (H.ageAt). A switch in progress can block the service for up
  // to 100 s, so while one is pending it says so. Otherwise stale past 3 ticks, when the service is not running, or when
  // no state could be read.
  H.freshness = function (s, ageS) {
    if (s.switch) return { key: "fresh_switching", tone: "info" };
    var tick = Number(s.tick_s) || 30;
    if (ageS == null || s.service_running === false || ageS > 3 * tick) return { key: "fresh_stopped", tone: "warning" };
    var age = Math.floor(ageS);
    if (age < 60) return { key: "fresh_s", values: { n: age }, tone: "plain" };
    return { key: "fresh_min", values: { n: Math.floor(age / 60) }, tone: "plain" };
  };

  // Warnings above the profiles, in the order they matter. The unmanaged alert is left out while the header already
  // says it: its "Using ..., which is not in the list below" line, or the setup-profile line (the service raises
  // unmanaged there whenever leaving the setup profile is off): one message, in the header.
  H.alertList = function (s) {
    var out = [], a = s.alerts || {}, line = H.nowLine(s).key;
    var inHeader = line === "now_using_unmanaged" || line === "now_seed";
    ["stock_cap", "exhausted", "roaming_spent", "fuse", "no_interface", "unmanaged"].forEach(function (k) {
      if (k === "unmanaged" && inHeader) return;
      if (a[k] === true) out.push({ state: k === "unmanaged" ? "info" : "warning", key: "alert_" + k,
        values: { why: (s.alert_text || {})[k] } }); // why: the service's words; only alert_exhausted shows them
    });
    (s.config_errors || []).forEach(function (e) { out.push({ state: "error", key: "config_error", values: { error: e } }); });
    if (s.card_known === false) out.push({ state: "info", key: "card_unknown" });
    if (s.adjust_pending) out.push({ state: "info", key: "adjust_pending" });
    return out;
  };

  // Dialog focus. The stock el-dialog has role=dialog, aria-modal, its title as name and closes on Escape; it does not
  // move, keep or return focus, so the page does. FIRST_FIELD: the field focused on open (none: the first control).
  H.FIRST_FIELD = { edit: "esa-total", usage: "esa-used-total", confirm: null, remove: "esa-remove-cancel" };
  H.FOCUSABLE = "a[href],button:not([disabled]),input:not([disabled]),select:not([disabled]),textarea:not([disabled])," +
    "[tabindex]:not([tabindex='-1'])";

  // Tab inside a dialog with n focusable controls, from index idx (-1: focus is outside them): the index to move to,
  // or -1 to let the browser move as usual.
  H.trapIndex = function (n, idx, shift) {
    if (n < 1) return -1;
    if (idx < 0) return shift ? n - 1 : 0;
    if (!shift && idx === n - 1) return 0;
    if (shift && idx === 0) return n - 1;
    return -1;
  };

  // A menu's next item for a key, wrapping (ArrowDown, ArrowUp, Home, End), or -1 for any other key.
  H.menuIndex = function (n, idx, key) {
    if (n < 1) return -1;
    if (key === "ArrowDown") return (idx + 1) % n;
    if (key === "ArrowUp") return (idx - 1 + n) % n;
    if (key === "Home") return 0;
    if (key === "End") return n - 1;
    return -1;
  };

  // The refs (Vue only, never in the DOM) of the controls that open a row's dialogs; focus returns to them on close.
  H.rowRefs = function (iccid) {
    return { actions: "esa-more-" + iccid, up: "esa-up-" + iccid, down: "esa-down-" + iccid, use: "esa-use-" + iccid };
  };

  // aria-describedby and aria-invalid of a field: its error text first (if any), then its help texts.
  // A reply from set_config, set_usage or rearm_seed as a refusal to keep on screen: null when it was accepted. For the
  // Edit dialog (scope: H.editScope of its request) an error about the profile being edited and one of its fields goes
  // under that field (fields); every other error stays in errors, as does each one when the scope is unknown.
  H.refusal = function (r, where, scope) {
    if (r && r.ok) return null;
    var out = { where: where, errors: [], fields: {} };
    ((r && r.errors) || []).map(String).forEach(function (e) {
      var at = where === "edit" && scope ? H.errorTarget(e, scope) : null;
      var f = at && at.iccid === scope.iccid ? at.field : null;
      if (f && !out.fields[f]) out.fields[f] = e;
      else out.errors.push(e);
    });
    return out;
  };

  // What an Edit request's errors are numbered by (ui-contract.md, set_config with partial): input errors
  // ("profile N: …") by the request's profiles (rows), config validation errors ("profile N.field: …") by the stored
  // order when the request went (order: the page's last status, taken before the send).
  H.editScope = function (s, req, iccid) {
    return { iccid: iccid, order: H.order(s), rows: ((req && req.profiles) || []).map(function (r) { return r.iccid; }) };
  };

  // The profile and Edit field a router error is about, as { iccid, field }, or null when it names neither.
  H.errorTarget = function (e, scope) {
    var m = /^profile (\d+)\.(total_gb|roaming_gb|next_reset|repeat)\b/.exec(e);
    if (m) return { iccid: scope.order[Number(m[1]) - 1], field: m[2] };
    m = /^profile (\d+): (.*)$/.exec(e);
    var f = m ? H.errorField(m[2]) : null;
    return f ? { iccid: scope.rows[Number(m[1]) - 1], field: f } : null;
  };

  // The Edit field an error's text names (its option word, or "reset date"), or null.
  H.errorField = function (e) {
    var m = /\b(total_gb|roaming_gb|next_reset|repeat)\b/.exec(String(e));
    return m ? m[1] : /reset date/.test(String(e)) ? "next_reset" : null;
  };

  H.fieldAria = function (id, errKey, hintIds) {
    var ids = (errKey ? [id + "-err"] : []).concat(hintIds || []);
    var out = { "aria-invalid": errKey ? "true" : "false" };
    if (ids.length) out["aria-describedby"] = ids.join(" ");
    return out;
  };

  // What the live region watches between replies and ticks.
  // phase (present only away from a managed profile): H.phase, compared by name only, so a countdown's minutes never
  // make it speak.
  H.watchState = function (s, ageS, loadError, sinceS) {
    if (!s || !Array.isArray(s.profiles)) return { active: null, name: "", fresh: "ok", stale: !!loadError };
    var p = s.profiles.filter(function (x) { return x.iccid === s.active_iccid; })[0];
    var u = (s.unconfigured || []).filter(function (x) { return x.iccid === s.active_iccid; })[0];
    var f = H.freshness(s, ageS);
    var out = { active: s.active_iccid || null, name: H.mask((p && p.name) || (u && u.name)) || H.last4(s.active_iccid),
      fresh: f.tone === "plain" ? "ok" : f.key, stale: !!loadError };
    var ph = H.phase(s, sinceS);
    if (ph) { out.phase = ph.phase; out.say = ph.say; }
    return out;
  };

  // The one announcement for a change between two watch states, as { key, values, also? }, or null. Nothing on first
  // load. A new phase (setup profile, its recovery state, unmanaged, unknown) is spoken before a plain switch.
  H.announcement = function (prev, next) {
    if (!prev || !next) return null;
    if (next.stale !== prev.stale) return next.stale ? { key: "stale" } : { key: "announce_back" };
    if (next.phase && next.phase !== prev.phase) return next.say;
    if (next.active && prev.active && next.active !== prev.active) return { key: "announce_switched", values: { name: next.name } };
    if (next.fresh !== prev.fresh) return next.fresh === "ok" ? { key: "announce_back" } : { key: next.fresh };
    // Back on a managed profile (the same ICCID read again, or the card readable again): say which one is in use.
    // Last, so a switch starting from the setup profile is spoken as "Switching profile…", not as a profile in use.
    if (prev.phase && !next.phase && next.active) return { key: "announce_switched", values: { name: next.name } };
    return null;
  };

  // Card profiles not in the list yet.
  H.unmanaged = function (s) {
    var stored = H.order(s);
    return (s.unconfigured || []).filter(function (u) { return stored.indexOf(u.iccid) < 0; });
  };

  // The "not managed" list: the card's profiles not in the list (Add) when the card list is known. name: masked, or
  // null for an unnamed card profile.
  H.notManaged = function (s) {
    if (s.card_known === false) return [];
    return H.unmanaged(s).map(function (u) { return { iccid: u.iccid, name: H.mask(u.name) || null, isSeed: u.is_seed === true }; });
  };

  // ---- styles: theme variables only, so the panel's light and dark themes both apply ----
  var W = "#esim-autoswitch-wrapper ";
  // Badges and the position number are outlined on the card: the tinted -background tokens left small text under
  // 4.5:1 in the dark theme (measured). Small coloured text (badges, warnings, errors): the theme colour mixed half with the theme's regular text colour,
  // which is dark in the light theme and light in the dark one, so it reaches 4.5:1 in both. Fills keep the bright colour.
  function INK(tone) { return "color-mix(in srgb,var(--" + tone + ") 50%,var(--text-regular))"; }
  // A faint wash of the theme's text colour: hover backgrounds and the position disc. It is light on the light card
  // and a little lighter than the dark card, so --text-regular on it keeps its contrast in both themes.
  function WASH(pct, over) { return "color-mix(in srgb,var(--text-regular) " + pct + "%," + (over || "transparent") + ")"; }
  // Narrow: each table row becomes a stacked block (identity and Use; state; bars; resets and signal beside the menu).
  // Explicit table roles in the markup keep the row/cell semantics when display changes; the header row stays for
  // screen readers, clipped. Applied by a container query on the profiles card (the sidebar makes the viewport a poor
  // guide) and by the panel's 768 px breakpoint for browsers without container queries.
  var STACK = [
    ".esa-table,.esa-table tbody{display:block}",
    ".esa-table thead{position:absolute;width:1px;height:1px;margin:-1px;padding:0;overflow:hidden;clip:rect(0 0 0 0);clip-path:inset(50%);white-space:nowrap;border:0}",
    ".esa-row{display:grid;grid-template-columns:auto minmax(0,1fr) auto;grid-template-areas:'ord name on' 'ord state state' " +
      "'ord use use' 'ord reset act' 'ord sig act';gap:10px 12px;padding:16px 0}",
    ".esa-table td{display:block;padding:0;width:auto;min-width:0}",
    ".esa-c-ord{grid-area:ord}", ".esa-c-ord>div{flex-direction:column;align-items:center}",
    ".esa-c-name{grid-area:name;align-self:center}", ".esa-c-state{grid-area:state}", ".esa-c-use{grid-area:use}",
    ".esa-c-reset{grid-area:reset}", ".esa-c-sig{grid-area:sig}", ".esa-c-on{grid-area:on}",
    ".esa-c-act{grid-area:act;align-self:center}",
    ".esa-name{max-width:none}", ".esa-ph{display:inline}",
    ".esa-move{gap:0}", ".esa-move-btn{width:40px;height:40px}",
    ".esa-sig-w,.esa-sig-s{display:inline;font-size:13px}", ".esa-sig-s::before{content:' · ' / ''}",
    // The clipped header row keeps its names for screen readers, but its (i) buttons must not take invisible focus:
    // the explanations list above the rows takes their place.
    ".esa-table thead .esa-tip{display:none}", ".esa-cols-help{display:block}"
  ].map(function (r) { return W + r; }).join("");
  var CSS = [
    W + "{position:relative;padding-top:20px;padding-bottom:20px}",
    W + ".esa-block{margin-bottom:20px}",
    W + ".esa-tips>*{margin-bottom:10px}",
    W + ".esa-muted{color:var(--text-weak);font-size:14px;line-height:1.5}",
    W + ".esa-empty{padding:24px;color:var(--text-weak);font-size:14px;text-align:center}",
    // Header: the left column (the master switch) grows and keeps 280 px, so its help stays on one or two lines; the right
    // column (the current profile) is 400 px and wraps below as a whole when both do not fit (under a 712 px card body),
    // also on the Seed Profile. Side by side, both start at the top: the status line has the title's line box
    // (.esa-strong) and "Updated" the help's (.esa-muted: 14px, 1.5), so their baselines are level.
    W + ".esa-head{display:flex;flex-wrap:wrap;align-items:flex-start;gap:16px 32px;padding:4px 0}",
    W + ".esa-head-left{display:flex;flex-direction:column;gap:16px;flex:999 1 0;min-width:min(100%,280px)}",
    W + ".esa-head-right{display:flex;flex-direction:column;gap:16px;flex:1 1 400px;min-width:0}",
    W + ".esa-seed-switch{margin-top:12px}",
    W + ".esa-head-switch{display:flex;align-items:center;gap:16px;min-width:0}",
    W + ".esa-head-switch .gl-switch{flex:none}",
    W + ".esa-head-now{min-width:0}",
    W + ".esa-strong{color:var(--text-regular);font-size:16px;font-weight:700;line-height:1.4}",
    W + ".esa-fresh{color:var(--text-weak);font-size:14px;line-height:1.5}",
    W + ".esa-fresh.is-warning{color:" + INK("warning") + ";font-weight:700}",
    W + ".esa-fresh.is-info{color:" + INK("primary") + ";font-weight:700}",
    // The Seed Profile lines in the header: plain secondary text; the stuck line in the warning ink (4.5:1, see INK).
    W + ".esa-seed-line{margin:4px 0 0;color:var(--text-regular);font-size:14px;line-height:1.5}",
    W + ".esa-seed-line.is-warning{color:" + INK("warning") + ";font-weight:700}",
    W + ".esa-seed-hint{margin:4px 0 0;color:var(--text-weak);font-size:13px;line-height:1.5}",
    W + ".esa-rearm{margin-top:8px}" + W + ".esa-rearm .gl-btn{margin:0;min-width:110px;height:40px}",
    W + ".esa-rearm-tips{margin-top:8px}",
    // The profiles table (hand-made in the stock table look: gl-table is ElTable, whose fixed columns cannot stack).
    // No gutter of our own: gl-card's container pads 20 px, and the first and last cells drop their side padding, so the
    // table lines up with the card header's title and button (the stock eSIM page pads its cells 15px 10px the same way).
    W + ".esa-table-wrap{container-type:inline-size;container-name:esa-profiles}",
    W + ".esa-table{width:100%;border-collapse:collapse;border-spacing:0;table-layout:auto}",
    // Column headers in the stock table look (the Clients page's el-table, measured): th 12px 0 plus .cell 10px 5px,
    // 14px, bold (the UA th weight), var(--text-subtitle), no case change, 1px var(--divider) under the row. The stock
    // classes need an .el-table ancestor, whose overflow:hidden would clip the edge controls' focus rings, so the values
    // are written here; the side padding is the stock .cell's 5px, as in the body cells, so header text lines up.
    W + ".esa-table th{padding:22px 5px;text-align:left;font-weight:700;font-size:14px;line-height:normal;" +
      "color:var(--text-subtitle);text-transform:none;border-bottom:1px solid var(--divider);white-space:nowrap}",
    // The (i) beside a header: the stock icon-info glyph (as on the Clients page) in a 24 px native button.
    W + ".esa-tip{display:inline-flex;align-items:center;justify-content:center;width:24px;height:24px;margin:-4px 0 -4px 2px;" +
      "padding:0;border:0;border-radius:4px;background:none;color:inherit;cursor:pointer;vertical-align:middle;font:inherit}",
    W + ".esa-tip .iconfont{font-size:14px;font-weight:400}",
    W + ".esa-tip:focus{outline:0}",
    W + ".esa-tip:hover,.esa-tip:focus-visible{background:" + WASH(10) + "}",
    W + ".esa-tip:focus-visible{outline:2px solid var(--primary);outline-offset:1px}",
    // The column explanations for the stacked layout, where the header row is not shown.
    W + ".esa-cols-help{display:none;border-bottom:1px solid var(--divider);padding:4px 0 8px}",
    W + ".esa-cols-btn{padding:8px 0;border:0;background:none;color:var(--text-regular);font:inherit;font-size:14px;cursor:pointer}",
    W + ".esa-cols-btn:focus{outline:0}" + W + ".esa-cols-btn:focus-visible{outline:2px solid var(--primary);outline-offset:2px}",
    W + ".esa-cols-list{margin:0;padding:0;list-style:none;font-size:13px;line-height:1.5;color:var(--text-weak)}",
    W + ".esa-cols-list>li{padding:4px 0}" + W + ".esa-cols-list b{color:var(--text-regular)}",
    // Body cells in the stock table's measure (td 12px 0 plus .cell 0 5px inside), so rows match stock tables.
    W + ".esa-table td{padding:12px 5px;text-align:left;vertical-align:middle;color:var(--text-regular);font-size:14px}",
    W + ".esa-table tr>:first-child{padding-left:0}" + W + ".esa-table tr>:last-child{padding-right:0}",
    W + ".esa-row{border-bottom:1px solid var(--divider)}",
    W + ".esa-row:last-child{border-bottom:0}",
    W + ".esa-c-ord{width:46px;white-space:nowrap}",
    W + ".esa-c-ord>div{display:flex;align-items:center;gap:10px}",
    // Fixed widths for the short columns; Usage, the one auto column, takes the rest.
    W + ".esa-c-name{width:150px}",
    W + ".esa-c-state{width:110px}",
    W + ".esa-c-reset{width:100px;line-height:1.4}",
    W + ".esa-c-sig{width:110px}",
    W + ".esa-c-on{width:56px}",
    W + ".esa-c-act{width:40px}",
    W + ".esa-ph{display:none}",
    W + ".esa-order-btn{margin:0;min-width:110px;height:40px}",
    W + ".esa-order-btns{display:flex;flex-wrap:wrap;gap:12px;justify-content:flex-end}",
    // Move buttons: a compact pair. Each button is the hit area (24 x 18 px, 6 px apart, so 24 px circles on their
    // centres do not overlap: WCAG 2.5.8 spacing); the 22 x 18 px glyph box inside is what shows. Stacked: 40 x 40 by size.
    W + ".esa-move{display:flex;flex-direction:column;gap:6px;flex:none}",
    W + ".esa-move-btn{display:inline-flex;align-items:center;justify-content:center;width:24px;height:18px;padding:0;" +
      "border:0;background:none;color:var(--text-weak);cursor:pointer;font-size:11px;line-height:1}",
    W + ".esa-move-ico{display:inline-flex;align-items:center;justify-content:center;width:22px;height:18px;border-radius:4px}",
    // Focus rings use :focus-visible only: keyboard focus shows a ring, a mouse click (and focus the page sets after one) does not.
    W + ".esa-move-btn:focus{outline:0}",
    W + ".esa-move-btn:hover .esa-move-ico,.esa-move-btn:focus-visible .esa-move-ico{background:" + WASH(10) + ";color:var(--text-regular)}",
    W + ".esa-move-btn:focus-visible .esa-move-ico{outline:2px solid var(--primary);outline-offset:1px}",
    W + ".esa-move-btn:disabled{color:var(--icon-disabled);cursor:not-allowed}",
    W + ".esa-move-btn:disabled .esa-move-ico{background:none}",
    W + ".esa-move-btn.is-down .iconfont{display:inline-block;transform:rotate(180deg)}",
    W + ".esa-h{font:inherit;color:inherit;margin:0;padding:0;letter-spacing:inherit;text-transform:inherit}",
    W + ".esa-list,.esa-plain-list,.esa-log{margin:0;padding:0;list-style:none}",
    W + ".esa-sr{position:absolute;width:1px;height:1px;margin:-1px;padding:0;overflow:hidden;clip:rect(0 0 0 0);clip-path:inset(50%);white-space:nowrap;border:0}",
    W + ".esa-more{display:inline-flex;align-items:center;justify-content:center;min-width:40px;height:40px;cursor:pointer;" +
      "color:var(--icon)}",
    W + ".esa-more-btn{display:inline-flex;align-items:center;justify-content:center;width:40px;height:40px;padding:0;" +
      "border:0;border-radius:5px;background:none;color:var(--text-weak);cursor:pointer;font:inherit}",
    W + ".esa-more-btn:hover,.esa-more-btn:focus-visible{background:" + WASH(10) + ";color:var(--text-regular)}",
    W + ".esa-more-btn:focus-visible{outline:2px solid var(--primary);outline-offset:2px}",
    W + ".esa-more-btn:disabled{color:var(--icon-disabled);background:none;cursor:not-allowed}",
    // The dropdown's popper is appended to <body>, outside the wrapper.
    ".gl-dropdown-wrapper .esa-menuitem:focus{outline:0}" +
      ".gl-dropdown-wrapper .esa-menuitem:focus-visible{outline:2px solid var(--primary);outline-offset:2px}",
    W + ".esa-h:focus:not(:focus-visible){outline:0}",
    // The stock gl-button shows no focus at all (outline none, same look focused; measured on Cancel/Apply), so the
    // page's own buttons (Change order, Cancel, Done, Add, dialog buttons) get a keyboard ring.
    W + ".gl-btn:focus-visible{outline:2px solid var(--primary);outline-offset:2px}",
    // The position: a light filled disc with the number in the regular text colour (the design's stock .num look).
    W + ".esa-pos{width:24px;height:24px;border-radius:50%;background:" + WASH(9, "var(--background-card)") + ";" +
      "color:var(--text-regular);display:inline-flex;align-items:center;justify-content:center;font-weight:400;font-size:13px;flex:none}",
    W + ".esa-name{display:block;max-width:220px;font-weight:700;color:var(--text-regular);font-size:15px;overflow:hidden;" +
      "text-overflow:ellipsis;white-space:nowrap}",
    W + ".esa-name-line{display:flex;align-items:center;flex-wrap:wrap;gap:4px 8px;min-width:0}",
    W + ".esa-name-line .esa-name{min-width:0;flex:0 1 auto}",
    W + ".esa-tag{display:inline-block;flex:none;padding:0 6px;border:1px solid currentColor;border-radius:10px;" +
      "color:" + INK("primary") + ";font-size:12px;font-weight:400;line-height:18px;white-space:nowrap}",
    W + ".esa-sub{color:var(--text-weak);font-size:13px;margin-top:2px}",
    // The state: the stock dot-and-word pattern (gl-card's .dot is scoped CSS, so it is drawn here). The dot keeps the
    // bright theme colour; the word uses INK so small text reaches 4.5:1.
    W + ".esa-state{display:inline-flex;align-items:baseline;gap:8px;color:var(--text-weak);line-height:1.4}",
    W + ".esa-state::before{content:'';width:8px;height:8px;border-radius:50%;background:var(--icon);flex:none;" +
      "align-self:center}",
    W + ".esa-state.is-success{color:" + INK("success") + ";font-weight:700}",
    W + ".esa-state.is-success::before{background:var(--success)}",
    W + ".esa-state.is-warning{color:" + INK("warning") + "}",
    W + ".esa-state.is-warning::before{background:var(--warning)}",
    W + ".esa-state.is-error{color:" + INK("error") + "}",
    W + ".esa-state.is-error::before{background:var(--error)}",
    W + ".esa-state.is-info{color:" + INK("primary") + "}",
    W + ".esa-state.is-info::before{background:var(--primary)}",
    W + ".esa-bar+.esa-bar{margin-top:10px}",
    W + ".esa-bar-label{display:flex;justify-content:space-between;flex-wrap:wrap;gap:0 8px;font-size:13px;color:var(--text-weak)}",
    W + ".esa-bar-label b{color:var(--text-regular);font-weight:400;white-space:nowrap}",
    W + ".esa-rail{position:relative;margin-top:5px}",
    W + ".esa-track{height:6px;border-radius:3px;background:var(--background-badge);overflow:hidden}",
    W + ".esa-track>span{display:block;height:100%;border-radius:3px;background:var(--primary)}",
    W + ".esa-bar.is-roaming .esa-track>span{background:var(--warning)}",
    W + ".esa-bar.is-full .esa-track>span{background:var(--error)}",
    // Where home data ends. Beside the track, which clips; it stands out 3px above and below, so it shows on any fill.
    W + ".esa-home-mark{position:absolute;top:-3px;width:2px;height:12px;margin-left:-1px;background:var(--text-regular);box-shadow:0 0 0 1px var(--background-card);pointer-events:none}",
    // Hand-made cellular bars: the stock gl-wireless-signal draws a Wi-Fi fan. Decoration only; the word carries the level.
    W + ".esa-sig{display:inline-flex;align-items:center;gap:8px;color:var(--text-regular)}",
    W + ".esa-bars{display:inline-flex;align-items:flex-end;gap:2px;height:13px;flex:none}",
    W + ".esa-bars i{width:3px;background:var(--icon-disabled);border-radius:1px}",
    W + ".esa-bars i:nth-child(1){height:4px}" + W + ".esa-bars i:nth-child(2){height:7px}" +
      W + ".esa-bars i:nth-child(3){height:10px}" + W + ".esa-bars i:nth-child(4){height:13px}",
    [1, 2, 3, 4].map(function (n) {
      return ["success", "warning", "error"].map(function (tone) {
        return W + ".esa-sig.is-" + tone + " .esa-bars.is-" + n + " i:nth-child(-n+" + n + "){background:var(--" + tone + ")}";
      }).join("");
    }).join(""),
    W + ".esa-sig-w,.esa-sig-s{display:block}",
    W + ".esa-sig-s{font-size:12px;color:var(--text-weak);white-space:nowrap}",
    W + ".esa-sig.is-none{color:var(--text-weak)}",
    W + ".esa-plain-list>li{display:flex;align-items:center;justify-content:space-between;gap:12px;padding:14px 0;" +
      "border-bottom:1px solid var(--divider);color:var(--text-regular);font-size:14px}",
    W + ".esa-plain-list>li:last-child{border-bottom:0}",
    W + ".esa-plain-list>li>div{min-width:0;overflow-wrap:anywhere}",
    W + ".esa-plain-list .gl-btn{margin:0;min-width:110px;height:40px}",
    W + ".esa-strong-sm{font-weight:700;color:var(--text-regular);font-size:15px}",
    W + ".esa-log>li{display:grid;grid-template-columns:160px minmax(0,1fr);gap:16px;padding:14px 0;" +
      "border-bottom:1px solid var(--divider);font-size:14px;line-height:1.5;color:var(--text-regular);overflow-wrap:anywhere}",
    W + ".esa-log>li:last-child{border-bottom:0}",
    W + ".esa-log time{color:var(--text-weak)}",
    // Footer: secondary text; links keep the stock .docs-link class with INK colour (plain --primary is 4.11:1 on the
    // light card, measured) and an underline so they do not rely on colour alone.
    W + ".esa-foot{display:flex;flex-wrap:wrap;justify-content:center;gap:4px 8px;margin:4px 0 0;padding:0 10px;" +
      "color:var(--text-weak);font-size:13px;line-height:1.6;text-align:center}",
    W + ".esa-foot-link{color:" + INK("primary") + ";text-decoration:underline;text-underline-offset:2px;font-size:13px}",
    W + ".esa-foot-link:focus{outline:0}" + W + ".esa-foot-link:focus-visible{outline:2px solid var(--primary);outline-offset:2px;border-radius:2px}",
    W + ".esa-error-card{padding:24px}",
    W + ".esa-error-card .gl-btn{margin:16px 0 0}",
    W + ".esa-dialog-wrap.dialog-fade-leave-active{pointer-events:none}",
    W + ".esa-form>li{display:flex;align-items:center;justify-content:space-between;gap:16px;padding:6px 10px}",
    W + ".esa-form>li>label{color:var(--text-weak);flex:1;font-size:14px}",
    W + ".esa-form>li>div{width:55%;max-width:240px;min-width:150px}",
    W + ".esa-form .el-form-item{margin-bottom:0}",
    W + ".esa-form .el-input__inner{height:40px;line-height:40px}",
    W + ".esa-field-err{color:" + INK("error") + ";font-size:13px;line-height:1.4;margin:4px 0 0}",
    W + ".esa-note{color:var(--text-weak);font-size:13px;line-height:1.5;padding:6px 10px}",
    W + ".esa-home{padding:10px 10px 6px}",
    W + ".esa-home p{margin:0}",
    W + ".esa-home-line{color:var(--text-regular);font-size:14px;line-height:1.5}",
    W + ".esa-home-line b{font-weight:700}",
    W + ".esa-home-note{color:var(--text-weak);font-size:13px;line-height:1.5;margin-top:2px}",
    W + ".esa-note+.gl-tips,.esa-dialog-tips{margin:10px}",
    W + ".esa-btns{display:flex;justify-content:center;gap:12px;width:100%}",
    W + ".esa-btns .gl-btn{margin:0;min-width:124px;height:40px}",
    "@container esa-profiles (max-width:760px){" + STACK + "}",
    "@media screen and (max-width:768px){" + STACK +

      W + ".esa-head-left{flex:1 1 100%;min-width:0}" +
      W + ".esa-head-right{flex:1 1 100%}" +
      W + ".esa-head-now{padding-top:12px;border-top:1px solid var(--divider)}" +
      W + ".esa-log>li{grid-template-columns:minmax(0,1fr);gap:2px;padding:12px 0}" +
      W + ".esa-plain-list>li{padding:12px 0;flex-wrap:wrap}" + "}",
    "@media screen and (max-width:480px){" +
      W + ".esa-form>li{flex-direction:column;align-items:stretch;gap:6px}" +
      // A stock narrow rule gives the field's box margin-left:10px, which put inputs 10 px right of their labels (measured).
      W + ".esa-form>li>div{width:100%;max-width:none;margin-left:0}" +
      W + ".esa-btns .gl-btn{min-width:0;flex:1}" + "}"
  ].join("");

  function injectStyle() {
    if (typeof document === "undefined" || document.getElementById("esim-autoswitch-style")) return;
    var el = document.createElement("style");
    el.id = "esim-autoswitch-style";
    el.textContent = CSS;
    document.head.appendChild(el);
  }

  // ---- render: stock components first; hand-made parts are named ----
  var render = {};

  // gl-switch is a div with role=switch; it gets a tab stop and Enter/Space here. disabled (locked while a request is
  // in flight) keeps the tab stop, so a focused switch stays focused; off (not usable in this mode) takes it away.
  render.toggle = function (h, value, label, onChange, opts) {
    opts = opts || {};
    var locked = !!opts.disabled || !!opts.off;
    return h("gl-switch", { ref: opts.ref,
      attrs: { value: value, disabled: locked, size: opts.size || "medium", tabindex: opts.off ? -1 : 0,
        "aria-label": label, "aria-describedby": opts.describedby },
      on: { change: function (v) { onChange(v); } },
      nativeOn: { keydown: function (ev) {
        if (ev.key !== "Enter" && ev.key !== " ") return;
        ev.preventDefault();
        if (!locked) onChange(!value);
      } }
    });
  };

  // A real heading inside a stock title slot, in the stock look (the slot's own font and colour); sr: visually hidden.
  render.heading = function (h, level, text, slot, sr) {
    return h("h" + level, { slot: slot || undefined, staticClass: sr ? "esa-h esa-sr" : "esa-h" }, text);
  };

  // A stock gl-card whose title is an h2; ref: a heading that takes focus when its target is gone (tabindex -1).
  render.card = function (h, title, body, ref) {
    var head = h("h2", { slot: "title", ref: ref, staticClass: "esa-h", attrs: ref ? { id: ref, tabindex: -1 } : {} }, title);
    return h("gl-card", { staticClass: "esa-block" }, [head].concat(body));
  };

  render.button = function (h, text, onClick, attrs, extra) {
    return h("gl-button", Object.assign({ attrs: attrs || {}, on: { click: onClick } }, extra || {}), text);
  };

  // A secondary setting: a stock gl-switch beside its title and its help, tied by aria-describedby.
  // o: { value, label, help, onChange, ref, disabled, off, staticClass }.
  render.setting = function (h, o) {
    var helpId = o.ref + "-help";
    return h("div", { staticClass: o.staticClass || "esa-head-switch" }, [
      render.toggle(h, o.value, o.label, o.onChange, { disabled: o.disabled, off: o.off, ref: o.ref, describedby: helpId }),
      h("div", [h("div", { staticClass: o.staticClass ? "esa-strong-sm" : "esa-strong" }, o.label),
        h("div", { staticClass: "esa-muted", attrs: { id: helpId } }, o.help)])
    ]);
  };

  // The header card: the master switch on the left, the current profile on the right: a group named by a hidden label
  // (no visible "Now"). Its status line and "Updated" use the line boxes of the switch's title and help, so each sits
  // level with its counterpart. "Save roaming data" is under the master switch when the status reports it, and takes no
  // input while that is off: the daemon then switches nothing. The recovery switch is a rare-case setting: it shows only
  // on the Seed Profile, in that block under "Updated" (render.seed). Each switch applies at once.
  render.header = function (h, vm, hv) {
    var t = vm.tr, locked = vm.saving;
    return h("gl-card", { staticClass: "esa-block" }, [render.heading(h, 2, t("status_title"), null, true),
      h("div", { staticClass: "esa-head" }, [
        h("div", { staticClass: "esa-head-left" }, [h("div", { staticClass: "esa-head-switch" }, [
          render.toggle(h, hv.enabled, t("auto_switching"), function (v) { vm.setMaster(v); },
            { disabled: locked, ref: "esa-master" }),
          h("div", [h("div", { staticClass: "esa-strong" }, t("auto_switching")),
            h("div", { staticClass: "esa-muted" }, hv.enabled ? t("auto_on") : t("auto_off"))])
        ]), hv.showSave ? render.setting(h, { value: hv.saveRoaming, label: t("save_roaming"), help: t("save_roaming_help"),
          onChange: function (v) { vm.setSaveRoaming(v); }, disabled: locked, off: !hv.enabled, ref: "esa-save-roaming" }) : null]),
        h("div", { staticClass: "esa-head-right" }, [
          h("div", { staticClass: "esa-head-now", attrs: { role: "group", "aria-label": t("current_profile") } }, [
            h("div", { staticClass: "esa-strong" }, t(hv.now.key, hv.now.values)),
            h("div", { staticClass: "esa-fresh", class: "is-" + hv.fresh.tone }, t(hv.fresh.key, hv.fresh.values))
          ].concat(render.seed(h, vm, hv.seed, hv)))
        ])
      ])]);
  };

  // The Seed Profile lines under "Updated" (H.seedView): the recovery state, the recovery switch (stock gl-switch, its help
  // tied by aria-describedby; only when the status reports leave_seed), Rearm (stock gl-button) when the one attempt is
  // used, the rearm result, and one quiet line on how to switch by hand.
  render.seed = function (h, vm, sv, hv) {
    if (!sv) return [];
    var t = vm.tr, out = sv.lines.map(function (l) {
      return h("p", { staticClass: "esa-seed-line", class: "is-" + l.tone }, t(l.key, l.values));
    });
    if (hv.showLeave) out.push(render.setting(h, { value: hv.leaveSeed, label: t("leave_seed"),
      help: t(hv.leaveHelp.key, hv.leaveHelp.values), onChange: function (v) { vm.setRecovery(v); }, disabled: vm.saving,
      ref: "esa-leave", staticClass: "esa-head-switch esa-seed-switch" }));
    if (sv.rearm) {
      var id = sv.rearm.attemptId, attrs = { disabled: id === null || vm.rearming || vm.saving, loading: vm.rearming };
      if (id === null) attrs["aria-describedby"] = "esa-rearm-hint";
      out.push(h("div", { staticClass: "esa-rearm" }, [render.button(h, t("rearm"), function () { vm.rearm(id); }, attrs, { ref: "esa-rearm" })]));
      if (id === null) out.push(h("p", { staticClass: "esa-seed-hint", attrs: { id: "esa-rearm-hint" } }, t("rearm_unavailable")));
    }
    out.push(render.refused(h, vm, "rearm"));
    out.push(h("p", { staticClass: "esa-seed-hint" }, t("seed_hint")));
    return out;
  };

  render.alerts = function (h, vm) {
    var items = H.alertList(vm.status).map(function (a, i) {
      return h("gl-tips", { key: "a" + i, attrs: { state: a.state, tips: vm.tr(a.key, a.values) } });
    });
    // The stale tip is outside the alert: the page's polite region announces its coming and going once.
    var stale = vm.loadError ? h("div", { staticClass: "esa-tips esa-block" },
      [h("gl-tips", { attrs: { state: "warning", tips: vm.tr("stale") } })]) : null;
    var list = items.length ? h("div", { staticClass: "esa-tips esa-block", attrs: { role: "alert" } }, items) : null;
    return [stale, list];
  };

  // Hand-made: the panel has no progress bar (el-progress is not registered; gl-percent-circle is a ring).
  render.bar = function (h, vm, label, b, kind) {
    var t = vm.tr, vt = b.progress ? t(b.progress.valueText.key, b.progress.valueText.values) : "";
    // With a progressbar, it carries the label and the figures; the visible line would only repeat them.
    return h("div", { staticClass: "esa-bar", class: ["is-" + kind, b.tone === "full" ? "is-full" : ""] }, [
      h("div", { staticClass: "esa-bar-label", attrs: b.progress ? { "aria-hidden": "true" } : {} },
        [h("span", label), h("b", t(b.text.key, b.text.values))]),
      h("div", { staticClass: "esa-rail" }, [
        h("div", { staticClass: "esa-track", attrs: H.barAttrs(b, label, vt) }, [h("span", { style: { width: b.percent + "%" } })]),
        b.mark == null ? null : h("span", { staticClass: "esa-home-mark", style: { left: b.mark + "%" }, attrs: { "aria-hidden": "true" } })
      ])
    ]);
  };

  render.signal = function (h, vm, sg) {
    var t = vm.tr, bars = function (n) {
      return h("span", { staticClass: "esa-bars", class: "is-" + n, attrs: { "aria-hidden": "true" } }, [h("i"), h("i"), h("i"), h("i")]);
    };
    if (!sg) return h("span", { staticClass: "esa-sig is-none" }, [bars(0), h("span", t("no_signal"))]);
    var net = sg.net, detail = (net ? (net.key ? t(net.key) : net.text) + " · " : "") + sg.time;
    var tip = sg.rsrp != null ? t("signal_tip", { rsrp: sg.rsrp }) : t("signal_tip_none");
    // tabindex 0 on el-tooltip: it writes its own tabindex prop onto the span (the panel's gave -1, so the figure was
    // out of the Tab order). The figure is also in hidden text: el-tooltip's popper is absent until the first show.
    // role img with a name: the span takes focus (for the tooltip), so it needs a role; the name says it all at once.
    var name = t("signal_label", { word: t("signal_" + sg.word), detail: detail, tip: tip });
    return h("el-tooltip", { attrs: { content: tip, placement: "top", tabindex: 0 } }, [
      h("span", { staticClass: "esa-sig", class: "is-" + sg.tone, attrs: { tabindex: 0, role: "img", "aria-label": name } }, [
      bars(sg.bars), h("span", [h("span", { staticClass: "esa-sig-w" }, t("signal_" + sg.word)),
        h("span", { staticClass: "esa-sig-s" }, detail), h("span", { staticClass: "esa-sr" }, " " + tip)])])]);
  };

  // Reorder mode: "Move <name> up" / "Move <name> down" at the front of each row. Hand-made native buttons: gl-button
  // ignores a second click within 500 ms (it debounces) and is a 90 px pill; the stock icon font has the arrow.
  render.moveButtons = function (h, vm, rv) {
    var t = vm.tr, locked = vm.saving;
    var one = function (dir, off) {
      return h("button", { ref: rv.refs[dir], staticClass: "esa-move-btn", class: "is-" + dir,
        attrs: { type: "button", disabled: locked || off, "aria-label": t(rv.labels[dir].key, rv.labels[dir].values) },
        on: { click: function () { vm.moveRow(rv.iccid, dir); } } },
        [h("span", { staticClass: "esa-move-ico", attrs: { "aria-hidden": "true" } }, [h("span", { staticClass: "iconfont icon-arrow-up" })])]);
    };
    return h("div", { staticClass: "esa-move" }, [one("up", rv.position === 1), one("down", rv.position === rv.count)]);
  };

  // A row's actions (Edit, Set usage, Remove from list) in the stock GlDropdown, made keyboard operable from outside it: our native button is its reference (Enter/Space click it, the popover toggles), our
  // menuitems sit inside its items (a click bubbles to the item's own handler), and the page moves focus in and out.
  render.moreMenu = function (h, vm, rv) {
    var t = vm.tr, locked = vm.saving, k = rv.iccid, open = vm.menuFor === k;
    var name = t(rv.labels.actions.key, rv.labels.actions.values);
    var items = [{ key: "edit", label: rv.labels.edit, run: function () { vm.openEdit(k); }, off: false },
      { key: "set_usage", label: rv.labels.usage, run: function () { vm.openUsage(k); }, off: !rv.canSetUsage },
      { key: "remove_from_list", label: rv.labels.remove, run: function () { vm.openRemove(k); }, off: false }];
    return h("GlDropdown", { staticClass: "esa-more", ref: "esa-dd-" + k, attrs: { disabled: locked },
      on: { show: function () { vm.menuShown(k); }, close: function () { vm.menuClosed(k); } } }, [
      h("button", { slot: "label", ref: rv.refs.actions, staticClass: "esa-more-btn", attrs: { type: "button", disabled: locked,
        "aria-label": name, "aria-haspopup": "menu", "aria-expanded": open ? "true" : "false" },
        on: { keydown: function (ev) { vm.menuTriggerKey(ev, k); } } },
        [h("span", { staticClass: "iconfont icon-action", attrs: { "aria-hidden": "true" } })]),
      h("div", { ref: "esa-menu-" + k, attrs: { role: "menu", "aria-label": name } }, items.map(function (it, i) {
        return h("GlDropdownItem", { key: it.key, attrs: { disabled: it.off }, on: { click: function () { if (!it.off) it.run(); } } }, [
          h("div", { ref: "esa-mi-" + k + "-" + i, staticClass: "esa-menuitem", attrs: { role: "menuitem", tabindex: -1,
            "aria-label": t(it.label.key, it.label.values), "aria-disabled": it.off ? "true" : "false" },
            on: { keydown: function (ev) { vm.menuItemKey(ev, k, i, items.length); } } }, t(it.key))]);
      }))
    ]);
  };

  // One profile row of the table. Layout only: every value comes from H.rowView. role attributes keep the table
  // semantics when the narrow layout changes the cells' display.
  render.profileRow = function (h, vm, rv) {
    var t = vm.tr, locked = vm.saving, ordering = vm.ordering;
    var cell = function (col, kids) { return h("td", { staticClass: "esa-c-" + col, attrs: { role: "cell" } }, kids); };
    var when = rv.reset ? [h("span", { staticClass: "esa-ph" }, t("resets_lead") + " "),
      h("span", rv.reset.date + ", " + t("repeat_" + rv.reset.repeat + "_short"))] : [h("span", t("no_reset"))];
    return h("tr", { key: rv.iccid, staticClass: "esa-row", attrs: { role: "row" } }, [
      cell("ord", [h("div", [ordering ? render.moveButtons(h, vm, rv) : null,
        h("span", { staticClass: "esa-pos" }, String(rv.position))])]),
      cell("name", [h("div", { staticClass: "esa-name-line" }, [
        h("gl-ellipsis-tooltip", { staticClass: "esa-name", attrs: { content: rv.name } }, rv.name)].concat(render.seedTag(h, vm, rv.isSeed))),
        h("div", { staticClass: "esa-sub" }, t("iccid_end", { last4: rv.last4 }))]),
      cell("state", [h("span", { staticClass: "esa-state", class: "is-" + rv.badge.tone }, t(rv.badge.key, rv.badge.values))]),
      cell("use", [render.bar(h, vm, t("total"), rv.total, "total"), render.bar(h, vm, t("roaming_used"), rv.roaming, "roaming")]),
      cell("reset", when),
      cell("sig", [render.signal(h, vm, rv.signal)]),
      cell("on", [render.toggle(h, rv.enabled, t(rv.labels.toggle.key, rv.labels.toggle.values),
        function (v) { vm.setEnabled(rv.iccid, v); }, { disabled: locked, off: ordering, ref: rv.refs.use, describedby: H.tipId("on") })]),
      cell("act", [ordering ? null : render.moreMenu(h, vm, rv)])
    ]);
  };

  var COLUMNS = ["ord", "name", "state", "use", "reset", "sig", "on", "act"];
  // The columns that carry an explanation, as { column: translation key }.
  var COL_TIPS = { state: "tip_state", use: "tip_use", reset: "tip_reset", sig: "tip_sig", on: "tip_on" };
  H.COL_TIPS = COL_TIPS;
  H.tipId = function (c) { return "esa-tip-" + c; };

  // A column's (i): a native button (the stock icon is an <i> with tabindex -1, not reachable by keyboard) inside the
  // stock el-tooltip, which shows the text on hover and focus and keeps it open while the pointer is on it. el-tooltip
  // points aria-describedby at its popper, which is not in the document before the first show, so the page points it
  // back at an always-present text (pointTips); Escape closes the tip (closeTips).
  render.colTip = function (h, vm, c) {
    var t = vm.tr;
    // tabindex 0: el-tooltip writes its tabindex prop onto the button, and the panel's ElTooltip gave it -1 (measured).
    return h("el-tooltip", { ref: "esa-tt-" + c, attrs: { content: t(COL_TIPS[c]), placement: "top", tabindex: 0 } }, [
      h("button", { staticClass: "esa-tip", attrs: { type: "button", "data-esa-tip": c, "aria-label": t("tip_label",
        { col: t("col_" + c) }), "aria-describedby": H.tipId(c) } },
        [h("span", { staticClass: "iconfont icon-info", attrs: { "aria-hidden": "true" } })])]);
  };

  // The explanations as text: the targets of the buttons' aria-describedby (hidden, so read only as descriptions).
  render.tipTexts = function (h, vm) {
    return h("div", { attrs: { hidden: "hidden" } }, Object.keys(COL_TIPS).map(function (c) {
      return h("span", { key: c, attrs: { id: H.tipId(c) } }, vm.tr(COL_TIPS[c]));
    }));
  };

  // The stacked layout hides the header row, so the same explanations sit above the rows in the stock GlCollapse,
  // opened by a native button in its title slot (its own header is a clickable div; the click bubbles to it).
  render.colsHelp = function (h, vm) {
    var t = vm.tr, open = vm.colsOpen;
    return h("GlCollapse", { staticClass: "esa-cols-help", attrs: { name: "cols", value: open ? ["cols"] : [] },
      on: { input: function (v) { vm.colsOpen = Array.isArray(v) && v.indexOf("cols") >= 0; } } }, [
      h("button", { slot: "title", staticClass: "esa-cols-btn", attrs: { type: "button", "aria-expanded": open ? "true" : "false",
        "aria-controls": "esa-cols-list" } }, t("cols_help")),
      h("ul", { staticClass: "esa-cols-list", attrs: { id: "esa-cols-list", role: "list" } }, Object.keys(COL_TIPS).map(function (c) {
        return h("li", { key: c }, [h("b", t("col_" + c)), " " + t(COL_TIPS[c])]);
      }))
    ]);
  };

  // Hand-made: the "Setup profile" tag beside a name (the panel registers no tag or badge component). Outlined, in the
  // primary ink (INK: 4.5:1 in both themes), like the page's other small coloured text.
  render.seedTag = function (h, vm, on) {
    return on ? [h("span", { staticClass: "esa-tag" }, vm.tr("seed_tag"))] : [];
  };

  render.profiles = function (h, vm, v) {
    var s = vm.status, t = vm.tr;
    var rows = v.order.map(function (k, i) { return render.profileRow(h, vm, H.rowView(k, i, v, s)); });
    var head = h("thead", { attrs: { role: "rowgroup" } }, [h("tr", { attrs: { role: "row" } }, COLUMNS.map(function (c) {
      var hidden = c === "ord" || c === "act";
      // aria-labelledby keeps the header's name to its word; the (i) button's own name is "About <column>".
      return h("th", { key: c, staticClass: "esa-c-" + c, attrs: { role: "columnheader", scope: "col",
        "aria-labelledby": "esa-col-" + c } },
        [h("span", { staticClass: hidden ? "esa-sr" : null, attrs: { id: "esa-col-" + c } }, t("col_" + c)),
          COL_TIPS[c] ? render.colTip(h, vm, c) : null]);
    }))]);
    var body = rows.length ? h("div", { staticClass: "esa-table-wrap" }, [render.colsHelp(h, vm), render.tipTexts(h, vm),
      h("table", { staticClass: "esa-table",
      attrs: { role: "table", "aria-labelledby": "esa-h-profiles" } }, [head, h("tbody", { attrs: { role: "rowgroup" } }, rows)])])
      : h("div", { staticClass: "esa-empty" }, t("no_profiles"));
    return render.card(h, t("profiles_title"), [rows.length > 1 || vm.ordering ? render.orderButtons(h, vm) : null, body],
      "esa-h-profiles");
  };

  // The card header's order buttons: Change order; in the mode, Cancel (nothing is sent) and Done (sends the new order
  // once, in the stock loading state). Done and Change order share the ref focus returns to.
  render.orderButtons = function (h, vm) {
    var t = vm.tr;
    if (!vm.ordering) return render.button(h, t("change_order"), vm.startOrder, { disabled: vm.saving },
      { slot: "header", ref: "esa-order", staticClass: "esa-order-btn" });
    return h("div", { slot: "header", staticClass: "esa-order-btns" }, [
      render.button(h, t("cancel"), vm.cancelOrder, { disabled: vm.saving }, { ref: "esa-order-cancel", staticClass: "esa-order-btn" }),
      render.button(h, t("done"), vm.doneOrder, sendAttrs(vm, "order"), { ref: "esa-order", staticClass: "esa-order-btn" })
    ]);
  };

  // Profiles on the card not managed yet (H.notManaged), each with Add. Add applies at once.
  render.unmanaged = function (h, vm) {
    var t = vm.tr, s = vm.status;
    var items = H.notManaged(s).map(function (u) {
      var name = u.name || t("unnamed");
      var btn = render.button(h, t("add"), function () { vm.add(u); }, sendAttrs(vm, "add:" + u.iccid, { type: "default",
        disabled: (vm.saving && vm.pending !== "add:" + u.iccid) || vm.ordering,
        "aria-label": u.isSeed ? t("add_seed_label", { name: name }) : t("add_label", { name: name }) }), { ref: "esa-add-" + u.iccid });
      return h("li", { key: u.iccid }, [h("div", [h("div", { staticClass: "esa-name-line" }, [h("span", { staticClass: "esa-strong-sm" }, name)]
        .concat(render.seedTag(h, vm, u.isSeed))), h("div", { staticClass: "esa-sub" }, t("iccid_end", { last4: H.last4(u.iccid) }))]), btn]);
    });
    var body = [];
    if (items.length) body.push(h("ul", { staticClass: "esa-plain-list", attrs: { role: "list" } }, items));
    if (s.card_known === false) body.push(h("div", { staticClass: "esa-empty" }, t("card_unknown")));
    else if (!items.length) body.push(h("div", { staticClass: "esa-empty" }, t("none_unmanaged")));
    return render.card(h, t("unmanaged_title"), body);
  };

  render.log = function (h, vm) {
    var t = vm.tr, events = vm.status.events || [];
    var body = events.length ? h("ul", { staticClass: "esa-log", attrs: { role: "list" } }, events.map(function (e, i) {
      return h("li", { key: i }, [h("time", { attrs: { datetime: H.isoTime(e.at) } }, H.time(e.at)),
        h("span", e.text || t("event_unknown"))]);
    })) : h("div", { staticClass: "esa-empty" }, t("no_events"));
    return render.card(h, t("log_title"), [body]);
  };

  // The project footer links: plain URLs, never with router data or a query string.
  H.FOOT_LINKS = [
    { key: "foot_report", href: "https://github.com/designorant/gl-esim-autoswitch/issues/new/choose" },
    { key: "foot_source", href: "https://github.com/designorant/gl-esim-autoswitch" },
    { key: "foot_sponsor", href: "https://github.com/sponsors/designorant" }
  ];

  // The package version for the footer: get_status's `version` when it is a short plain string, else null.
  H.version = function (s) {
    var v = s && s.version;
    return typeof v === "string" && /^[0-9A-Za-z.+_-]{1,32}$/.test(v) ? v : null;
  };

  // A quiet line under the last card, in every state (loading, error, normal). Links: the stock .docs-link class,
  // opening a new tab (said in hidden text). The version shows when get_status gives one.
  render.footer = function (h, vm) {
    var t = vm.tr, sep = function () { return h("span", { staticClass: "esa-foot-sep", attrs: { "aria-hidden": "true" } }, "·"); };
    var ver = H.version(vm.status);
    var parts = [h("span", ver ? t("foot_name_version", { version: ver }) : t("foot_name")), sep(), h("span", t("foot_licence"))];
    H.FOOT_LINKS.forEach(function (l) {
      parts.push(sep(), h("a", { staticClass: "docs-link esa-foot-link", attrs: { href: l.href, target: "_blank",
        rel: "noopener noreferrer" } }, [t(l.key), h("span", { staticClass: "esa-sr" }, " " + t("new_tab"))]));
    });
    return h("p", { staticClass: "esa-foot" }, parts);
  };

  // A stock dialog: el-dialog with .dialog-main (the panel's padding and scrolling) and a .btns footer.
  render.dialog = function (h, vm, kind, title, body, buttons) {
    var open = !!vm.dialog && vm.dialog.kind === kind;
    return h("el-dialog", {
      staticClass: "esa-dialog-wrap", ref: "esa-dlg-" + kind,
      attrs: { title: title, visible: open, "close-on-click-modal": false, "show-close": false },
      on: { "update:visible": function (v) { if (!v) vm.dismiss(); } },
      nativeOn: { keydown: function (ev) { vm.dialogKey(ev, kind); } }
    }, [h("div", { staticClass: "dialog-main" }, body), h("div", { slot: "footer", staticClass: "esa-btns" }, buttons)]);
  };

  render.formRow = function (h, vm, id, label, prop, control) {
    return h("li", [h("label", { attrs: { for: id } }, label),
      h("div", [h("el-form-item", { attrs: { prop: prop } }, [control]), render.fieldError(h, vm, id, prop)])]);
  };

  // Hand-made: an error as text under its field (the stock form item shows it only in a tooltip on focus).
  render.fieldError = function (h, vm, id, key) {
    var e = vm.fieldErr(key);
    return e ? h("p", { staticClass: "esa-field-err", attrs: { id: id + "-err" } }, e) : null;
  };

  render.input = function (h, vm, id, key, extra, hints) {
    var f = vm.form;
    return h("el-input", { attrs: Object.assign({ id: id, value: f[key], disabled: vm.saving || vm.inFlight(vm.dialog) },
      extra || {},
      H.fieldAria(id, vm.fieldErr(key), hints)),
      on: { input: function (v) { vm.$set(f, key, v); } } });
  };

  // Element rules from the pure checks, so the stock form item shows its own error tooltip and red border.
  function rulesFor(check) {
    var rule = function (field) {
      return [{ trigger: ["blur", "change"], validator: function (r, v, cb) {
        var e = check()[field];
        cb(e ? new Error(NS + e) : undefined);
      } }];
    };
    return { total_gb: rule("total_gb"), roaming_gb: rule("roaming_gb"), next_reset: rule("next_reset"),
      repeat: rule("repeat") };
  }

  // A refusal from the router stays in its dialog (or by Rearm) until the next attempt or closing the dialog; an Edit
  // error about a field is under that field instead. No live role: the stock message already said it (report).
  render.refused = function (h, vm, where) {
    var r = vm.refused;
    if (!r || r.where !== where || (r.dialog && r.dialog !== vm.dialog)) return null;
    if (!r.errors.length && Object.keys(r.fields).length) return null;
    var lines = r.errors.length ? r.errors : [""];
    var lead = where === "rearm" ? vm.tr("not_rearmed") : vm.tr("not_saved");
    return h("div", { staticClass: where === "rearm" ? "esa-tips esa-rearm-tips" : "esa-dialog-tips" },
      lines.map(function (e, i) {
        return h("gl-tips", { key: "r" + i, attrs: { state: "error", tips: lead + (e ? " " + e : "") } });
      }));
  };

  render.formErrors = function (h, vm) {
    var keys = Object.keys(vm.formErrors || {});
    if (!keys.length) return null;
    var seen = {};
    return h("div", { staticClass: "esa-dialog-tips", attrs: { role: "alert" } }, keys.map(function (k) {
      var key = vm.formErrors[k];
      if (seen[key]) return null;
      seen[key] = true;
      return h("gl-tips", { attrs: { state: "error", tips: vm.tr(key) } });
    }));
  };

  render.editDialog = function (h, vm) {
    var t = vm.tr, f = vm.form, open = vm.dialog && vm.dialog.kind === "edit";
    var name = open ? vm.dialog.name : "";
    var body = !open ? [] : [
      h("el-form", { ref: "editForm", attrs: { model: f, rules: rulesFor(function () { return H.checkEdit(vm.form); }) },
        nativeOn: { submit: function (ev) { ev.preventDefault(); } } }, [h("ul", { staticClass: "esa-form" }, [
        render.formRow(h, vm, "esa-total", t("f_total"), "total_gb",
          render.input(h, vm, "esa-total", "total_gb", { inputmode: "decimal", placeholder: t("no_limit") })),
        render.formRow(h, vm, "esa-roaming", t("f_roaming"), "roaming_gb",
          render.input(h, vm, "esa-roaming", "roaming_gb", { inputmode: "decimal", placeholder: t("no_limit") })),
        render.formRow(h, vm, "esa-reset", t("f_reset"), "next_reset",
          render.input(h, vm, "esa-reset", "next_reset", { type: "date" })),
        render.formRow(h, vm, "esa-repeat", t("f_repeat"), "repeat",
          h("el-select", { attrs: Object.assign({ id: "esa-repeat", value: f.repeat, placeholder: t("choose"),
            disabled: vm.saving }, H.fieldAria("esa-repeat", vm.fieldErr("repeat"))),
            on: { input: function (v) { vm.$set(f, "repeat", v); }, change: function (v) { vm.$set(f, "repeat", v); } } },
            REPEATS.map(function (r) { return h("el-option", { key: r, attrs: { value: r, label: t("repeat_" + r) } }); })))
      ])]),
      render.home(h, vm, H.homeView(vm.liveOf(vm.dialog.iccid))),
      h("p", { staticClass: "esa-note" }, t("name_hint")),
      render.formErrors(h, vm), render.refused(h, vm, "edit")
    ];
    return render.dialog(h, vm, "edit", name ? t("edit_title", { name: name }) : t("edit"), body, [
      render.button(h, t("cancel"), vm.closeDialog, { disabled: vm.saving }),
      render.button(h, t("save"), vm.saveEdit, sendAttrs(vm, "edit"), { ref: "esa-edit-save" })
    ]);
  };

  // The home network, read-only text (no field: the page never sends home_mcc). Hand-made: plain text in the dialog.
  render.home = function (h, vm, hv) {
    var t = vm.tr, line = !hv.known ? [t("home_unknown")]
      : [t("home_line") + " ", h("b", hv.name || t("home_code", { mcc: hv.mcc }))];
    return h("div", { staticClass: "esa-home" }, [h("p", { staticClass: "esa-home-line" }, line),
      h("p", { staticClass: "esa-home-note" }, t(hv.note))]);
  };

  var USAGE_HINTS = ["esa-usage-now", "esa-usage-note"];

  render.usageDialog = function (h, vm) {
    var t = vm.tr, open = vm.dialog && vm.dialog.kind === "usage";
    var p = open ? vm.liveOf(vm.dialog.iccid) : null;
    var body = !open || !p ? [] : [
      h("p", { staticClass: "esa-note", attrs: { id: "esa-usage-now" } },
        t("usage_now", { total: H.gb3(p.total_bytes), roaming: H.gb3(p.roaming_bytes) })),
      h("ul", { staticClass: "esa-form" }, [
        h("li", [h("label", { attrs: { for: "esa-used-total" } }, t("f_used_total")),
          h("div", [render.input(h, vm, "esa-used-total", "total_gb", { inputmode: "decimal", placeholder: t("keep") },
            USAGE_HINTS), render.fieldError(h, vm, "esa-used-total", "total_gb")])]),
        h("li", [h("label", { attrs: { for: "esa-used-roaming" } }, t("f_used_roaming")),
          h("div", [render.input(h, vm, "esa-used-roaming", "roaming_gb", { inputmode: "decimal", placeholder: t("keep") },
            USAGE_HINTS), render.fieldError(h, vm, "esa-used-roaming", "roaming_gb")])])
      ]),
      h("p", { staticClass: "esa-note", attrs: { id: "esa-usage-note" } }, t("usage_note")),
      render.formErrors(h, vm), render.refused(h, vm, "usage")
    ];
    return render.dialog(h, vm, "usage", open ? t("usage_title", { name: vm.dialog.name }) : t("set_usage"), body, [
      render.button(h, t("cancel"), vm.closeDialog, { disabled: vm.inFlight(vm.dialog) }),
      render.button(h, t("set_usage"), vm.applyUsage,
        { type: "primary", loading: !!vm.sendingUsage && vm.sendingUsage === vm.dialog }, { ref: "esa-usage-ok" })
    ]);
  };

  // "Reset usage now?" between the Edit dialog's Save and the send. Cancel returns to the Edit dialog.
  render.confirmDialog = function (h, vm) {
    var t = vm.tr, open = vm.dialog && vm.dialog.kind === "confirm";
    return render.dialog(h, vm, "confirm", t("confirm_title"),
      open ? [h("p", { staticClass: "esa-muted" }, t("confirm_reset", { names: vm.dialog.name }))] : [], [
        render.button(h, t("cancel"), vm.cancelReset),
        render.button(h, t("save_and_reset"), vm.confirmReset, { type: "primary" })
      ]);
  };

  // A dialog's primary button: the stock loading state while its request is in flight; every other control is
  // disabled then.
  function sendAttrs(vm, what, extra) {
    var busy = vm.pending === what;
    return Object.assign({ type: "primary", loading: busy, disabled: vm.saving && !busy }, extra || {});
  }

  // Remove from list: a stock el-dialog. Focus starts on Cancel (H.FIRST_FIELD.remove); Remove applies at once and
  // the dialog closes when the router took it; a refusal stays in the dialog.
  // The in-use sentence comes from the latest status on every render: the daemon may switch while the dialog is open.
  render.removeDialog = function (h, vm) {
    var t = vm.tr, dl = vm.dialog, open = !!dl && dl.kind === "remove", inUse = open ? H.removeInUse(vm.status, dl.iccid) : null;
    var body = !open ? [] : [h("p", { staticClass: "esa-muted" }, t("remove_body"))]
      .concat(inUse ? [h("p", { staticClass: "esa-muted" }, t(inUse.key, inUse.values))] : [],
        [render.refused(h, vm, "remove")]);
    return render.dialog(h, vm, "remove", open ? t("remove_title", { name: dl.name }) : t("remove"), body, [
      render.button(h, t("cancel"), vm.closeDialog, { id: "esa-remove-cancel", disabled: vm.saving }),
      render.button(h, t("remove"), vm.confirmRemove, sendAttrs(vm, "remove"), { ref: "esa-remove-ok" })
    ]);
  };

  render.errorCard = function (h, vm) {
    var t = vm.tr, s = vm.status, errs = (s && s.errors) || [];
    var key = s && s.config_unreadable ? "config_unreadable" : "load_failed";
    return h("gl-card", { staticClass: "esa-block" }, [h("div", { staticClass: "esa-error-card", attrs: { role: "alert" } }, [
      h("gl-tips", { attrs: { state: "error", tips: t(key) + (errs.length ? " " + errs.join("; ") : "") } }),
      render.button(h, t("retry"), vm.fetch, { loading: vm.busy })
    ])]);
  };

  var component = {
    name: "esim_autoswitch",
    data: function () {
      // overlay: the optimistic value of the request in flight (H.overlayOf), shown until a get_status issued after
      // the write (number overlayUntil or later) is accepted. fetchSeq / acceptedSeq number the get_status calls;
      // held: a reply that landed while a request was in flight. pending: what is in flight ("use", "add:<iccid>", ...).
      // work: the order mode's working order; entry: the order when the mode started. sendingUsage: the usage dialog whose
      // set_usage is in flight.
      return { status: null, loading: true, loadError: false, saving: false, sendingUsage: null,
        busy: false, dialog: null, form: {}, formErrors: {}, timer: null, ticker: null, receivedAt: 0, nowMs: 0,
        announce: "", opener: null, refused: null, watched: null, menuFor: null, ordering: false, rearming: false,
        colsOpen: false, overlay: null, overlayUntil: 0, fetchSeq: 0, acceptedSeq: 0, held: null, pending: null, work: null,
        entry: null };
    },
    watch: {
      dialog: function (next, prev) { this.onDialog(next, prev); }
    },
    computed: {
      canEdit: function () { return H.usable(this.status); }
    },
    created: function () {
      injectStyle();
      if (typeof document !== "undefined") {
        document.addEventListener("visibilitychange", this.onVisible);
        document.addEventListener("keydown", this.onDocKey);
      }
      this.fetch();
      this.timer = setInterval(this.poll, POLL_MS);
      this.ticker = setInterval(this.tick, 1000);
    },
    beforeDestroy: function () {
      clearInterval(this.timer);
      clearInterval(this.ticker);
      this.timer = null;
      this.ticker = null;
      if (typeof document !== "undefined") {
        document.removeEventListener("visibilitychange", this.onVisible);
        document.removeEventListener("keydown", this.onDocKey);
      }
    },
    mounted: function () { this.pointTips(); },
    updated: function () { this.pointTips(); },
    methods: {
      tr: function (key, values) { return this.$t(NS + key, values); },
      clock: function () { return Date.now(); },
      tick: function () {
        if (typeof document !== "undefined" && document.visibilityState === "hidden") return;
        this.nowMs = this.clock();
        this.notice();
      },
      // Writes to the live region; the same text twice is made different so it is spoken again.
      say: function (text) { this.announce = text === this.announce ? text + " " : text; },
      // Announces a switch, the freshness warning coming or going, and the router not answering (or answering again);
      // extra (optional) is said after it in the same message, so neither overwrites the other.
      notice: function (extra) {
        var next = H.watchState(this.status, this.ageS(), this.loadError, this.sinceS()), a = H.announcement(this.watched, next);
        var parts = a ? [this.tr(a.key, a.values) + (a.also ? " " + this.tr(a.also.key, a.also.values) : "")] : [];
        this.watched = next;
        if (extra) parts.push(extra);
        if (parts.length) this.say(parts.join(" "));
      },
      // Seconds since the last reply arrived (the page's own clock).
      sinceS: function () { return this.receivedAt ? (this.nowMs - this.receivedAt) / 1000 : 0; },
      ageS: function () { return H.ageAt(this.status, this.sinceS()); },
      rpc: function (method, params) {
        return this.$rpcRequest("call", ["sid", "esim_autoswitch", method, params || {}]);
      },
      // Escape anywhere closes an open column tip, whether hover or focus opened it (WCAG 1.4.13 dismissible). With no
      // tip open and no dialog, it cancels the order mode.
      onDocKey: function (ev) {
        if (ev.key !== "Escape" && ev.key !== "Esc") return;
        if (!this.closeTips() && this.ordering && !this.dialog) this.cancelOrder();
      },
      // Closes every open column tip; true when one was open.
      closeTips: function () {
        var refs = this.$refs || {}, was = false;
        Object.keys(COL_TIPS).forEach(function (c) {
          var tip = refs["esa-tt-" + c];
          if (tip && tip.showPopper && tip.setExpectedState && tip.handleClosePopper) {
            was = true;
            tip.setExpectedState(false);
            tip.handleClosePopper();
          }
        });
        return was;
      },
      // el-tooltip sets aria-describedby to its popper's id when it mounts; point each (i) back at its own text.
      pointTips: function () {
        var root = this.$el;
        if (!root || !root.querySelectorAll) return;
        Array.prototype.forEach.call(root.querySelectorAll("[data-esa-tip]"), function (b) {
          var want = H.tipId(b.getAttribute("data-esa-tip"));
          if (b.getAttribute("aria-describedby") !== want) b.setAttribute("aria-describedby", want);
        });
      },
      onVisible: function () { if (document.visibilityState === "visible") this.poll(); },
      poll: function () {
        if (typeof document !== "undefined" && document.visibilityState === "hidden") return;
        if (!this.busy && !this.saving) this.fetch();
      },
      // Every get_status is numbered (land): a late reply never overwrites a newer one.
      fetch: function () {
        var vm = this, n = ++vm.fetchSeq;
        vm.busy = true;
        return Promise.resolve().then(function () { return vm.rpc("get_status"); })
          .then(function (s) { vm.land(n, s, false); }, function () { vm.land(n, null, true); })
          .then(function () { if (n === vm.fetchSeq) { vm.loading = false; vm.busy = false; } });
      },
      // Reply n of get_status. One older than the last accepted is dropped, its failure too. While a request is in
      // flight, a reply issued before its follow-up is held and applied when the request settles (release).
      land: function (n, s, failed) {
        if (n <= this.acceptedSeq) return;
        if (this.saving && (!this.overlayUntil || n < this.overlayUntil)) {
          if (!this.held || n > this.held.n) this.held = { n: n, s: s, failed: failed };
          return;
        }
        this.acceptedSeq = n;
        if (failed) { this.loadError = true; this.notice(); return; }
        this.accept(s, n);
      },
      release: function () {
        var x = this.held;
        this.held = null;
        if (x) this.land(x.n, x.s, x.failed);
      },
      // A get_status reply. n: its number; a reply issued after the last write settled ends that write's overlay.
      accept: function (s, n) {
        if (!s || typeof s !== "object") { this.loadError = true; this.notice(); return; }
        this.loadError = false;
        this.status = s;
        this.receivedAt = this.nowMs = this.clock();
        if (this.overlay && this.overlayUntil && n >= this.overlayUntil) this.overlay = null;
        if (!H.usable(s)) { this.notice(); return; }
        // The order mode keeps its working order through polls; when the set of profiles changed, it ends (Done's own
        // follow-up excepted: Done ends the mode itself).
        if (this.ordering && this.pending !== "order" && !H.sameSet(H.order(s), this.work)) this.leaveOrder(true);
        this.notice();
        this.checkDialog();
      },
      // What the page shows: the router's status under the request in flight and the order mode's working order.
      view: function () { return H.view(this.status, this.overlay, this.ordering ? this.work : null); },
      // A dialog follows its ICCID; when the row is gone it closes and says so. Not while a request is in flight: its
      // own dialog closes when it settles.
      checkDialog: function () {
        var dl = this.dialog;
        if (!dl || !dl.iccid || this.saving) return;
        if (!this.liveOf(dl.iccid)) { this.closeDialog(); this.$message.warning(this.tr("row_gone")); }
      },
      liveOf: function (iccid) {
        return ((this.status && this.status.profiles) || []).filter(function (p) { return p.iccid === iccid; })[0];
      },
      nameOf: function (iccid) { var p = this.liveOf(iccid); return (p && H.mask(p.name)) || H.last4(iccid); },
      // One action, one set_config (a null request changes nothing and sends nothing). The control shows the new value
      // at once (the overlay) and keeps it until the follow-up get_status is accepted; every control stays locked
      // until that reply lands, because the requests are built from the router's last status. A refusal or an error
      // takes the overlay back, so the control shows the router's value, and is shown once (report). A write the router
      // took goes into the local status at once (H.afterWrite), so the next request is right even when the follow-up
      // fails; the next reply replaces it.
      // opts: { focus: the ref that keeps focus on failure, done(reply): after a success and its re-poll,
      // refused(reply): true when it handled the refusal itself, dialog: the dialog that sent it (a refusal marks it and
      // takes focus back only while that same dialog is open), scope: what its errors are numbered by (H.editScope) }.
      apply: function (req, what, opts) {
        var vm = this, reply = null;
        opts = opts || {};
        if (!req || vm.saving || !vm.canEdit) return Promise.resolve(null);
        vm.saving = true;
        vm.pending = what;
        vm.overlay = H.overlayOf(req);
        vm.overlayUntil = 0;
        vm.refused = null;
        if (opts.dialog) vm.park(opts.dialog.kind);
        return Promise.resolve().then(function () { return vm.rpc("set_config", req); })
          .then(function (r) { reply = r; }, function () { reply = null; })
          .then(function () {
            if (reply && reply.ok) {
              vm.status = H.afterWrite(vm.status, req);
              vm.overlayUntil = vm.fetchSeq + 1;
              return vm.fetch();
            }
            vm.overlay = null;
          })
          .then(function () {
            var ok = !!(reply && reply.ok);
            vm.saving = false;
            vm.pending = null;
            vm.release();
            if (ok) { if (opts.done) opts.done(reply); }
            else if (!(opts.refused && opts.refused(reply))) {
              vm.report(reply, what, opts.dialog, opts.scope);
              if (opts.focus && (!opts.dialog || vm.dialog === opts.dialog)) vm.focusAfter(opts.focus);
            }
            vm.checkDialog();
            return ok ? reply : reply || { ok: false, errors: [] };
          });
      },
      setMaster: function (v) { return this.apply(H.reqMaster(this.status, v), "master", { focus: "esa-master" }); },
      setRecovery: function (v) { return this.apply(H.reqRecovery(this.status, v), "recovery", { focus: "esa-leave" }); },
      setSaveRoaming: function (v) {
        return this.apply(H.reqSaveRoaming(this.status, v), "save_roaming", { focus: "esa-save-roaming" });
      },
      // The Use switch of a row.
      setEnabled: function (iccid, v) {
        var p = this.liveOf(iccid);
        if (!p || this.ordering) return Promise.resolve(null);
        return this.apply(H.reqUse(p, v), "use", { focus: H.rowRefs(iccid).use });
      },
      // Add: the row arrives with the re-poll; focus goes to its ⋯ trigger and the addition is said. Not in the order
      // mode: a new row would change the set the working order holds.
      add: function (u) {
        var vm = this, k = u.iccid;
        if (vm.ordering || vm.liveOf(k)) return Promise.resolve(null);
        return vm.apply(H.reqAdd(u), "add:" + k, { focus: "esa-add-" + k, done: function () {
          if (!vm.liveOf(k)) { vm.focusAfter("esa-add-" + k); return; }
          vm.say(vm.tr("added", { name: vm.nameOf(k) }));
          vm.focusAfter(H.rowRefs(k).actions);
        } });
      },
      // Escape and the dialog's own close: a dialog whose request is in flight stays, so its refusal has a place.
      // Closing "Reset usage now?" returns to the Edit dialog.
      dismiss: function () {
        var dl = this.dialog;
        if (!dl) return;
        if (dl.kind === "confirm") { this.cancelReset(); return; }
        if (this.inFlight(dl)) return;
        this.closeDialog();
      },
      // The dialog's own request is in flight: its controls are disabled and it waits for the router.
      inFlight: function (dl) {
        if (!dl) return false;
        if (dl.kind === "usage") return !!this.sendingUsage && this.sendingUsage === dl;
        return (dl.kind === "edit" || dl.kind === "remove") && this.saving && this.pending === dl.kind;
      },
      closeDialog: function () {
        this.dialog = null;
        this.formErrors = {};
        if (this.refused && this.refused.where !== "rearm") this.refused = null;
      },
      // Focus: into a dialog when it opens, back to its opener (looked up by ref, so by ICCID) when it closes.
      onDialog: function (next, prev) {
        var vm = this;
        if (next && (!prev || prev.kind !== next.kind)) vm.$nextTick(function () { vm.focusFirst(next.kind); });
        else if (!next && prev) vm.$nextTick(function () { vm.focusOpener(); });
      },
      dialogBox: function (kind) {
        var r = (this.$refs || {})["esa-dlg-" + kind], el = r && (r.$el || r);
        return el && el.querySelector ? el.querySelector(".el-dialog") || el : null;
      },
      focusables: function (kind) {
        var box = this.dialogBox(kind);
        return box ? Array.prototype.slice.call(box.querySelectorAll(H.FOCUSABLE)) : [];
      },
      // While a dialog's request is in flight its controls are disabled; focus goes to the dialog itself instead (park).
      focusFirst: function (kind) {
        if (this.inFlight(this.dialog)) { this.focusBox(kind); return; }
        var id = H.FIRST_FIELD[kind], el = id && typeof document !== "undefined" ? document.getElementById(id) : null;
        el = el || this.focusables(kind)[0];
        if (el) el.focus();
      },
      // The stock .el-dialog box (role=dialog, named by its title), made focusable by script only (tabindex -1).
      focusBox: function (kind) {
        var box = this.dialogBox(kind);
        if (!box || !box.focus) return;
        if (box.getAttribute && box.getAttribute("tabindex") === null) box.setAttribute("tabindex", "-1");
        box.focus();
      },
      // A dialog sends: after the next render its buttons are disabled, so focus lost from them parks on the dialog,
      // where Tab stays (dialogKey) until a control is back.
      park: function (kind) {
        var vm = this;
        vm.$nextTick(function () { if (vm.focusLost()) vm.focusBox(kind); });
      },
      focusOpener: function () {
        var refs = this.$refs || {}, keys = [this.opener, "esa-h-profiles"];
        for (var i = 0; i < keys.length; i++) {
          var r = keys[i] && refs[keys[i]], el = r && (r.$el || r);
          if (el && el.focus && !el.disabled) { el.focus(); return; }
        }
      },
      // The row actions menu (GlDropdown). Opening moves focus to its first item; closing returns it to the trigger
      // unless the person already moved focus elsewhere (a click outside).
      refEl: function (name) { var r = (this.$refs || {})[name]; return r ? r.$el || r : null; },
      // Focus was lost: on the body, on an element that went away, on a button that became disabled (a loading button
      // is natively disabled) or parked on the open dialog while its request was in flight (park).
      focusLost: function () {
        var a = typeof document !== "undefined" ? document.activeElement : null;
        var box = this.dialog ? this.dialogBox(this.dialog.kind) : null;
        return !a || a === document.body || !a.isConnected || a.disabled === true || (!!box && a === box);
      },
      // After the next render, focus to ref (else the first of fallback, a ref or a list, that can take it) only when
      // focus was lost (focusLost). Focus the person moved elsewhere stays there, so a re-poll never moves it.
      focusAfter: function (ref, fallback) {
        var vm = this, refs = [ref].concat(fallback || []);
        vm.$nextTick(function () {
          if (!vm.focusLost()) return;
          for (var i = 0; i < refs.length; i++) {
            var el = vm.refEl(refs[i]);
            if (el && el.focus && !el.disabled) { el.focus(); return; }
          }
        });
      },
      menuShown: function (k) {
        var vm = this;
        vm.menuFor = k;
        vm.$nextTick(function () { var el = vm.refEl("esa-mi-" + k + "-0"); if (el) el.focus(); });
      },
      menuClosed: function (k) {
        var vm = this;
        if (vm.menuFor === k) vm.menuFor = null;
        vm.$nextTick(function () {
          if (vm.dialog) return;
          var a = typeof document !== "undefined" ? document.activeElement : null;
          var dd = vm.refEl("esa-dd-" + k), menu = vm.refEl("esa-menu-" + k);
          var lost = !a || a === document.body || (dd && dd.contains && dd.contains(a)) || (menu && menu.contains && menu.contains(a));
          var btn = vm.refEl(H.rowRefs(k).actions);
          if (lost && btn && !btn.disabled) btn.focus();
        });
      },
      menuTriggerKey: function (ev, k) {
        if (ev.key !== "ArrowDown" && ev.key !== "ArrowUp") return;
        ev.preventDefault();
        var dd = (this.$refs || {})["esa-dd-" + k];
        if (dd && dd.doShow) dd.doShow();
      },
      menuItemKey: function (ev, k, i, n) {
        var dd = (this.$refs || {})["esa-dd-" + k];
        if (ev.key === "Enter" || ev.key === " ") {
          ev.preventDefault();
          var el = this.refEl("esa-mi-" + k + "-" + i);
          if (el && el.click) el.click();
          return;
        }
        if (ev.key === "Escape" || ev.key === "Tab") {
          ev.preventDefault();
          if (dd && dd.doClose) dd.doClose();
          return;
        }
        var next = H.menuIndex(n, i, ev.key);
        if (next < 0) return;
        ev.preventDefault();
        var to = this.refEl("esa-mi-" + k + "-" + next);
        if (to) to.focus();
      },
      // Tab and Shift+Tab stay inside the open dialog; with every control disabled (in flight), on the dialog itself.
      dialogKey: function (ev, kind) {
        if (ev.key !== "Tab") return;
        var list = this.focusables(kind);
        if (!list.length && this.dialogBox(kind)) { ev.preventDefault(); this.focusBox(kind); return; }
        var next = H.trapIndex(list.length, list.indexOf(typeof document !== "undefined" ? document.activeElement : null),
          ev.shiftKey);
        if (next < 0) return;
        ev.preventDefault();
        list[next].focus();
      },
      // Change order: a working order, local to the page until Done. Polls do not reorder it (H.view). Done takes the
      // place of the pressed button, so focus goes there.
      startOrder: function () {
        if (this.saving || !this.canEdit) return;
        this.work = H.order(this.status);
        this.entry = this.work.slice();
        this.ordering = true;
        this.menuFor = null;
        this.focusAfter("esa-order");
      },
      // Leaves the mode; changed: the set of profiles changed on the router, said with the router's own words.
      leaveOrder: function (changed) {
        this.ordering = false;
        this.work = null;
        this.entry = null;
        if (changed) this.$message.warning(this.tr("list_changed"));
        this.focusAfter("esa-order", "esa-h-profiles");
      },
      // Cancel (and Escape): nothing is sent.
      cancelOrder: function () {
        if (!this.ordering || this.saving) return;
        this.leaveOrder();
      },
      // Done: the order goes once when the owner changed it from the order at entry (moves undone count as none, and
      // an order a poll reported meanwhile is never overwritten by an untouched list). A refusal keeps the mode, unless
      // it says the list changed.
      doneOrder: function () {
        var vm = this;
        if (!vm.ordering || vm.saving) return;
        if (!H.sameSet(H.order(vm.status), vm.work)) { vm.leaveOrder(true); return; }
        var req = sameList(vm.work, vm.entry || []) ? null : H.reqOrder(vm.status, vm.work);
        if (!req) { vm.cancelOrder(); return; }
        return vm.apply(req, "order", { focus: "esa-order",
          done: function () { vm.leaveOrder(); vm.say(vm.tr("order_saved")); },
          refused: function (r) {
            if (!H.listChanged(r)) return false;
            if (vm.ordering) vm.leaveOrder(true);
            return true;
          } });
      },
      move: function (iccid, by) {
        if (this.saving || !this.ordering) return;
        var next = H.moveBy(this.work, iccid, by);
        if (next.join() === this.work.join()) return;
        this.work = next;
        this.say(this.tr("moved", { name: this.nameOf(iccid), n: next.indexOf(iccid) + 1, count: next.length }));
      },
      // A move button: moves the row, then keeps focus on that button (or its counterpart at an end) as the row moves.
      moveRow: function (iccid, dir) {
        var vm = this;
        vm.move(iccid, dir === "up" ? -1 : 1);
        if (!vm.ordering) return;
        var keep = H.focusAfterMove(vm.work.indexOf(iccid) + 1, vm.work.length, dir);
        vm.$nextTick(function () {
          var el = vm.refEl(H.rowRefs(iccid)[keep]);
          if (el && el.focus) el.focus();
        });
      },
      openEdit: function (iccid) {
        var p = this.liveOf(iccid);
        if (this.saving || !p) return;
        this.form = H.formFor(p);
        this.formErrors = {};
        this.refused = null;
        this.opener = H.rowRefs(iccid).actions;
        this.dialog = { kind: "edit", iccid: iccid, name: this.nameOf(iccid), opened: copy(this.form) };
      },
      // The Edit dialog's Save: only the fields changed in the dialog. A reset date of today or earlier asks first.
      saveEdit: function () {
        var vm = this, dl = vm.dialog;
        if (!dl || dl.kind !== "edit" || vm.saving) return;
        var p = vm.liveOf(dl.iccid);
        if (!p) { vm.checkDialog(); return; }
        vm.formErrors = H.checkEdit(vm.form);
        vm.refused = null;
        var ref = vm.$refs && vm.$refs.editForm;
        if (ref && ref.validate) ref.validate(function () {});
        if (Object.keys(vm.formErrors).length) return;
        var req = H.reqEdit(p, dl.opened, vm.form);
        if (!req) { vm.closeDialog(); return; }
        if (H.resetsNow(req, vm.status)) { vm.dialog = { kind: "confirm", iccid: dl.iccid, name: dl.name, back: dl, req: req }; return; }
        return vm.sendEdit(req, dl);
      },
      // dl: the Edit dialog that sends; a late reply closes or marks only that dialog, while it is open.
      sendEdit: function (req, dl) {
        var vm = this;
        return vm.apply(req, "edit", { focus: "esa-edit-save", dialog: dl, scope: H.editScope(vm.status, req, dl.iccid),
          done: function () {
            if (vm.dialog === dl) vm.closeDialog();
            vm.$message.success(vm.tr("saved"));
          } });
      },
      // "Reset usage now?": Save and reset sends from the Edit dialog; Cancel returns to it with its form.
      confirmReset: function () {
        var dl = this.dialog;
        if (!dl || dl.kind !== "confirm" || this.saving) return;
        this.dialog = dl.back;
        return this.sendEdit(dl.req, dl.back);
      },
      cancelReset: function () {
        var dl = this.dialog;
        if (dl && dl.kind === "confirm") this.dialog = dl.back;
      },
      // Remove from list: asks first (a stock dialog); its Remove applies at once.
      openRemove: function (iccid) {
        if (this.saving || !this.liveOf(iccid)) return;
        this.refused = null;
        this.opener = H.rowRefs(iccid).actions;
        this.dialog = { kind: "remove", iccid: iccid, name: this.nameOf(iccid) };
      },
      confirmRemove: function () {
        var vm = this, dl = vm.dialog;
        if (!dl || dl.kind !== "remove" || vm.saving) return;
        if (!vm.liveOf(dl.iccid)) { vm.checkDialog(); return; }
        return vm.apply(H.reqRemove(dl.iccid), "remove", { focus: "esa-remove-ok", dialog: dl, done: function () {
          if (vm.dialog === dl) {
            vm.opener = "esa-h-profiles";
            vm.closeDialog();
          }
          vm.say(vm.tr("removed", { name: dl.name }));
        } });
      },
      openUsage: function (iccid) {
        if (!this.liveOf(iccid) || (this.status && this.status.adjust_pending)) return;
        this.form = { total_gb: "", roaming_gb: "" };
        this.formErrors = {};
        this.refused = null;
        this.opener = H.rowRefs(iccid).actions;
        this.dialog = { kind: "usage", iccid: iccid, name: this.nameOf(iccid) };
      },
      applyUsage: function () {
        var vm = this, dl = vm.dialog;
        if (!dl || dl.kind !== "usage" || vm.sendingUsage) return;
        var p = vm.liveOf(dl.iccid);
        if (!p) { vm.checkDialog(); return; }
        vm.formErrors = H.checkUsage(vm.form, p);
        if (Object.keys(vm.formErrors).length) return;
        vm.sendingUsage = dl;
        vm.refused = null;
        vm.park("usage");
        var failed = function (r) {
          vm.report(r, "usage", dl);
          if (vm.dialog === dl) vm.focusAfter("esa-usage-ok");
        };
        return Promise.resolve().then(function () { return vm.rpc("set_usage", H.usageParams(vm.form, dl.iccid)); })
          .then(function (r) {
            if (!(r && r.ok)) { vm.sendingUsage = null; failed(r); return; }
            vm.$message.success(vm.tr("usage_saved"));
            if (vm.dialog === dl) vm.closeDialog();
            return vm.fetch();
          }, function () { vm.sendingUsage = null; failed(null); })
          .then(function () { vm.sendingUsage = null; });
      },
      // Rearm: asks the service for one more Seed Profile recovery attempt (rearm_seed). Disabled until its refresh
      // settles, so the same attempt is never sent twice; the attempt the owner saw goes with it, a string exactly as
      // get_status gave it. Without one nothing is sent. Focus that was on Rearm (a loading button loses it) returns to
      // Rearm, else to the recovery switch, else to the master switch.
      rearm: function (attemptId) {
        var vm = this;
        if (vm.rearming || H.attemptId(attemptId) === null) return;
        var a = typeof document !== "undefined" ? document.activeElement : null, btn = vm.refEl("esa-rearm");
        var had = !!a && !!btn && (a === btn || (!!btn.contains && btn.contains(a)));
        vm.rearming = true;
        vm.refused = null;
        return Promise.resolve().then(function () { return vm.rpc("rearm_seed", { attempt_id: attemptId }); })
          .then(function (r) {
            if (r && r.ok) vm.$message.success(vm.tr("rearmed"));
            else vm.report(r, "rearm");
          }, function () { vm.report(null, "rearm"); })
          .then(function () { return vm.fetch(); })
          .then(function () {
            vm.rearming = false;
            if (had) vm.focusAfter("esa-rearm", ["esa-leave", "esa-master"]);
          });
      },
      // A refusal: the stock message (role=alert) says it once; in a dialog and by Rearm it also stays on screen as a
      // block without a live role (render.refused), an Edit error under its field.
      // dialog: the dialog that sent the request; its block shows only in that same dialog. scope: H.refusal's.
      // A late refusal for a dialog that closed is only said; it never replaces what the open dialog shows.
      report: function (r, where, dialog, scope) {
        if (!dialog || this.dialog === dialog) {
          this.refused = H.refusal(r, where, scope);
          if (this.refused) this.refused.dialog = dialog || null;
        }
        var errs = (r && r.errors) || [];
        this.$message.error(this.tr(where === "rearm" ? "not_rearmed" : "not_saved") + (errs.length ? " " + errs.join("; ") : ""));
      },
      // A field's error text: the form check first, else the router's refusal about that field.
      fieldErr: function (key) {
        var e = (this.formErrors || {})[key], r = this.refused;
        if (e) return this.tr(e);
        return r && r.where === "edit" && (!r.dialog || r.dialog === this.dialog) && r.fields[key] ? r.fields[key] : "";
      }
    },
    render: function (h) {
      var vm = this, t = vm.tr, kids = [h("gl-title", { attrs: { capitalize: false } },
        [render.heading(h, 1, t("title"), "title")])];
      if (vm.loading && !vm.status) {
        kids.push(h("gl-card", { staticClass: "esa-block" }, [h("div", { staticClass: "esa-empty" }, t("loading"))]), render.footer(h, vm));
      } else if (!vm.canEdit) {
        kids.push(render.errorCard(h, vm), render.footer(h, vm));
      } else {
        var v = vm.view();
        kids = kids.concat(render.alerts(h, vm), [
          render.header(h, vm, H.headerView(vm.status, v, vm.ageS(), vm.sinceS())), render.profiles(h, vm, v), render.unmanaged(h, vm),
          render.log(h, vm), render.footer(h, vm), render.editDialog(h, vm), render.usageDialog(h, vm), render.confirmDialog(h, vm),
          render.removeDialog(h, vm)]);
      }
      // The page's one polite live region, in every state. The "Updated N s ago" counter is never inside it.
      kids.push(h("div", { staticClass: "esa-sr", attrs: { "aria-live": "polite", role: "status" } }, vm.announce));
      return h("div", { attrs: { id: "esim-autoswitch-wrapper" } }, kids);
    },
    helpers: H
  };
  return component;
})();
