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
  // The fields the page edits and sends. Never home_mcc: the status gives the effective home country (config or
  // learned), so the page shows it read-only and set_config keeps a config override because it is never sent.
  var FIELDS = ["total_gb", "roaming_gb", "next_reset", "repeat", "enabled"];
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

  // The page-wide settings: the draft key, its base key, and how to read the router's value. A setting the router
  // does not report (null) is never shown or sent.
  var GLOBALS = [
    { field: "enabled", base: "baseEnabled", param: "enabled", read: function (s) { return s.enabled; } },
    { field: "leaveSeed", base: "baseLeaveSeed", param: "leave_seed",
      read: function (s) { return s.seed && typeof s.seed.leave_seed === "boolean" ? s.seed.leave_seed : null; } }
  ];
  var LEAVE = GLOBALS[1];

  // The draft: what the owner changed this session, never a copy of stored values.
  // edits[iccid] holds only the fields changed; seen[iccid][field] the router's value when that edit was made (to
  // notice a change elsewhere); added[iccid] marks a card profile added to the list; removed[iccid] = { name, isSeed }
  // a configured profile taken off the list (out of `order`, sent as set_config's `remove`); orderMoved: the router's
  // order changed while the owner's order was unsaved.
  H.makeDraft = function (s) {
    if (!H.usable(s)) return null;
    var d = { baseOrder: H.order(s), order: H.order(s), edits: {}, seen: {}, added: {}, removed: {}, orderMoved: false };
    GLOBALS.forEach(function (g) { d[g.field] = d[g.base] = g.read(s); });
    return d;
  };

  function sameList(a, b) { return a.length === b.length && a.every(function (x, i) { return x === b[i]; }); }
  function touched(d, g) { return d[g.field] !== d[g.base]; }
  // Two orders compared on the profiles both hold (a profile added or removed elsewhere is not a reorder).
  function sameShared(a, b) {
    var inB = function (k) { return b.indexOf(k) >= 0; }, inA = function (k) { return a.indexOf(k) >= 0; };
    return sameList(a.filter(inB), b.filter(inA));
  }

  // The order the draft has when the owner did not reorder: the router's order (base) less the removed rows, then the
  // rows added here, in the draft's own order.
  function natural(d, base) {
    var rm = d.removed || {};
    return base.filter(function (k) { return !rm[k]; }).concat(d.order.filter(function (k) { return base.indexOf(k) < 0; }));
  }
  // The owner reordered rows (adding or removing a row is not a reorder).
  H.orderEdited = function (d) { return !!d && !sameList(d.order, natural(d, d.baseOrder)); };

  H.isDirty = function (d) {
    if (!d) return false;
    if (GLOBALS.some(function (g) { return touched(d, g); }) || H.orderEdited(d)) return true;
    if (Object.keys(d.removed || {}).length) return true;
    if (Object.keys(d.edits).some(function (k) { return Object.keys(d.edits[k]).length > 0; })) return true;
    return Object.keys(d.added).some(function (k) { return !d.added[k].saved; });
  };

  // A new status under an existing draft. A clean draft follows the router. A dirty one keeps the owner's edits; every
  // setting the owner did not change follows the router. An order the owner did not edit is the router's latest, less
  // the removed rows, with the rows added here appended. An edited order keeps the owner's; rows the router no longer
  // has drop out and rows it gained are appended (set_config needs every configured ICCID).
  H.rebase = function (d, s) {
    if (!H.usable(s)) return d;
    if (!d || !H.isDirty(d)) return H.makeDraft(s);
    var out = copy(d), configured = {};
    out.seen = out.seen || {};
    out.removed = out.removed || {};
    s.profiles.forEach(function (p) { configured[p.iccid] = true; });
    Object.keys(out.added).forEach(function (k) { if (configured[k] || out.added[k].saved) delete out.added[k]; });
    Object.keys(out.removed).forEach(function (k) { if (!configured[k]) delete out.removed[k]; });
    out.order = out.order.filter(function (k) { return configured[k] || out.added[k]; });
    if (H.orderEdited(d)) H.order(s).forEach(function (k) { if (out.order.indexOf(k) < 0 && !out.removed[k]) out.order.push(k); });
    else { out.order = natural(out, H.order(s)); out.orderMoved = false; }
    Object.keys(out.edits).forEach(function (k) { if (out.order.indexOf(k) < 0) { delete out.edits[k]; delete out.seen[k]; } });
    // A field the router now holds as drafted is no longer an edit: it and its baseline go, so a later edit compares
    // with the router's new value.
    s.profiles.forEach(function (p) {
      var e = out.edits[p.iccid], seen = out.seen[p.iccid] || {}, now = H.baseForm(p);
      if (!e) return;
      Object.keys(e).forEach(function (f) {
        if (same(f, norm(f, now[f]), norm(f, e[f]))) { delete e[f]; delete seen[f]; }
      });
      if (!Object.keys(e).length) { delete out.edits[p.iccid]; delete out.seen[p.iccid]; }
    });
    GLOBALS.forEach(function (g) {
      var v = g.read(s);
      if (!touched(d, g)) out[g.field] = v;
      out[g.base] = v;
    });
    // Only the rows the owner keeps count: a row pending removal moved elsewhere is not an order conflict.
    var kept = function (k) { return !out.removed[k]; }, router = H.order(s).filter(kept);
    if (H.orderEdited(d) && !sameShared(router, d.baseOrder.filter(kept))) out.orderMoved = true;
    if (sameList(out.order, router)) out.orderMoved = false;
    out.baseOrder = H.order(s);
    return out;
  };

  // What changed on the router since the owner edited it, as [{ iccid, field }] ({ field: "order" } for the order).
  // A field counts only while the router's value differs both from what the owner saw and from the owner's value.
  H.conflicts = function (d, s) {
    var out = [];
    if (!d || !H.usable(s)) return out;
    Object.keys(d.edits).forEach(function (k) {
      var live = s.profiles.filter(function (p) { return p.iccid === k; })[0];
      var seen = (d.seen || {})[k] || {}, now = H.baseForm(live || null);
      Object.keys(d.edits[k]).forEach(function (f) {
        if (!own(seen, f)) return;
        var cur = norm(f, now[f]);
        if (!same(f, cur, seen[f]) && !same(f, cur, norm(f, d.edits[k][f]))) out.push({ iccid: k, field: f });
      });
    });
    if (d.orderMoved && H.orderEdited(d)) out.push({ field: "order" });
    return out;
  };

  // What the Edit form shows for a row before any edit: the stored values, rounded for display.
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

  // A form applied to one row of the draft. opened: { base, form }, the stored values and the form as the dialog
  // showed them when it opened. Only the fields the owner changed in the form count (a blank field left alone never
  // sends ""); untouched fields keep the row's earlier edits. A changed field equal to the stored value now is no longer
  // an edit. A changed field whose stored value moved since it was seen is a conflict: { draft: null, conflicts }.
  H.editRow = function (d, iccid, live, opened, form) {
    var now = H.baseForm(live || null), edits = Object.assign({}, d.edits[iccid] || {});
    var seen = Object.assign({}, (d.seen || {})[iccid] || {}), conflicts = [];
    FIELDS.forEach(function (k) {
      if (!own(form, k)) return;
      var v = norm(k, form[k]);
      if (same(k, v, norm(k, opened.form[k]))) return;
      var was = own(seen, k) ? seen[k] : norm(k, opened.base[k]), cur = norm(k, now[k]);
      if (same(k, v, cur)) { delete edits[k]; delete seen[k]; return; }
      if (!same(k, cur, was)) { conflicts.push(k); return; }
      edits[k] = v;
      seen[k] = was;
    });
    if (conflicts.length) return { draft: null, conflicts: conflicts };
    var out = copy(d);
    out.edits[iccid] = edits;
    out.seen = out.seen || {};
    out.seen[iccid] = seen;
    return { draft: out, conflicts: [] };
  };

  // What a dialog remembers when it opens, for H.editRow.
  H.opened = function (live, edits) { return { base: H.baseForm(live || null), form: H.formFor(live || null, edits) }; };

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

  // set_config's params: the order, `enabled` and leave_seed only when the owner changed that switch (an omitted one
  // keeps the router's stored value), per row its ICCID plus only the fields changed here (FIELDS only), and `remove`
  // (the ICCIDs taken off the list, never also in `profiles`) only when there is one.
  H.toParams = function (d) {
    var rm = d.removed || {};
    var out = {
      profiles: d.order.filter(function (k) { return !rm[k]; }).map(function (iccid) {
        var row = { iccid: iccid }, a = d.added[iccid], e = d.edits[iccid] || {};
        if (a && !a.saved) row.enabled = true;
        Object.keys(e).forEach(function (k) { if (FIELDS.indexOf(k) >= 0) row[k] = param(k, e[k]); });
        return row;
      })
    };
    GLOBALS.forEach(function (g) { if (g.param && touched(d, g) && typeof d[g.field] === "boolean") out[g.param] = d[g.field]; });
    if (Object.keys(rm).length) out.remove = Object.keys(rm);
    return out;
  };

  // After a successful save: exactly the payload sent becomes the saved base; later edits stay.
  H.afterSave = function (d, params) {
    var out = copy(d);
    out.seen = out.seen || {};
    GLOBALS.forEach(function (g) { if (g.param && own(params, g.param)) out[g.base] = params[g.param]; });
    out.baseOrder = params.profiles.map(function (r) { return r.iccid; });
    out.orderMoved = false;
    out.removed = out.removed || {};
    (params.remove || []).forEach(function (k) { delete out.removed[k]; });
    params.profiles.forEach(function (r) {
      var e = out.edits[r.iccid], seen = out.seen[r.iccid] || {};
      if (e) {
        Object.keys(e).forEach(function (k) { if (own(r, k) && param(k, e[k]) === r[k]) { delete e[k]; delete seen[k]; } });
        if (!Object.keys(e).length) { delete out.edits[r.iccid]; delete out.seen[r.iccid]; }
      }
      if (out.added[r.iccid]) out.added[r.iccid].saved = true;
    });
    return out;
  };

  // ---- Auto-save requests: one per action, the smallest partial set_config (null: it would change nothing) ----
  // The fields the Edit dialog sends (Use is a switch in the row, never in the dialog).
  var EDIT_FIELDS = ["total_gb", "roaming_gb", "next_reset", "repeat"];
  function partial(extra) { return Object.assign({ partial: true }, extra); }

  // Two lists hold the same ICCIDs (in any order).
  H.sameSet = function (a, b) { return a.length === b.length && a.every(function (k) { return b.indexOf(k) >= 0; }); };

  H.reqMaster = function (s, v) { return v === s.enabled ? null : partial({ enabled: v }); };

  // leave_seed only when the status reports it (a setting the router does not report is never sent).
  H.reqRecovery = function (s, v) {
    var cur = LEAVE.read(s);
    return cur === null || v === cur ? null : partial({ leave_seed: v });
  };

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

  // A pending removal put back into an order: after the nearest of the rows before it that is still in the order, else
  // first. The rows before it are r.after (nearest first) when it was removed from an edited order, else the rows
  // before it in the router's order now (base).
  function putBack(order, iccid, r, base) {
    var i = base.indexOf(iccid), refs = r.after || (i < 0 ? [] : base.slice(0, i).reverse()), at = 0;
    for (var j = 0; j < refs.length; j++) {
      var k = order.indexOf(refs[j]);
      if (k >= 0) { at = k + 1; break; }
    }
    var out = order.slice();
    out.splice(at, 0, iccid);
    return out;
  }
  // The drafted order with every pending removal put back.
  function fullOrder(d) {
    var rm = d.removed || {};
    return Object.keys(rm).reduce(function (o, k) { return putBack(o, k, rm[k], d.baseOrder); }, d.order);
  }

  // A row taken off the list (pure): it leaves the order and its edits go. A configured row becomes a pending removal
  // (info: { name, isSeed }, for the not-managed list); a row added in this draft is only un-added. When the owner had
  // reordered (judged with the pending removals put back), the removal keeps the rows drafted before it, nearest first
  // (after), so Undo puts it back there.
  H.removeRow = function (d, iccid, info) {
    var out = copy(d), full = fullOrder(d);
    var plain = d.baseOrder.concat(full.filter(function (k) { return d.baseOrder.indexOf(k) < 0; }));
    out.removed = out.removed || {};
    out.order = out.order.filter(function (k) { return k !== iccid; });
    delete out.edits[iccid];
    if (out.seen) delete out.seen[iccid];
    var a = out.added[iccid];
    delete out.added[iccid];
    if (a && !a.saved) return out;
    out.removed[iccid] = { name: (info && info.name) || "", isSeed: !!(info && info.isSeed) };
    if (!sameList(full, plain.filter(function (k) { return full.indexOf(k) >= 0; })))
      out.removed[iccid].after = full.slice(0, full.indexOf(iccid)).reverse();
    return out;
  };

  // Undo of a removal (pure): the row comes back with its stored values, at its drafted position when it was removed
  // from an edited order, else at its router position, so an untouched order is unchanged again.
  H.restoreRow = function (d, iccid) {
    if (!d.removed || !d.removed[iccid]) return d;
    var out = copy(d);
    out.order = putBack(out.order, iccid, out.removed[iccid], out.baseOrder);
    delete out.removed[iccid];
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

  // Where focus goes after a save: the master switch when Save is disabled again (saved), else Save to retry.
  H.focusAfterSave = function (ok) { return ok ? "esa-master" : "esa-save"; };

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

  // Rows whose edited reset date is today or earlier: saving resets their counter at once.
  H.resetsNow = function (d, s) {
    return d.order.filter(function (k) {
      var e = d.edits[k];
      return e && e.next_reset && e.next_reset <= s.today;
    });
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

  // The last signal's network type as get_status sends it ("LTE", "5G NSA", "No service"): { text }, or
  // { key: "net_no_service" } for the modem's raw NOSERVICE, or null when there is none.
  H.netType = function (rat) {
    var s = typeof rat === "string" ? rat.trim() : "";
    if (!s) return null;
    if (s.toUpperCase() === "NOSERVICE") return { key: "net_no_service" };
    return { text: s };
  };

  // The last signal: its word, the bars lit (the level, 0-4) and their tone, the radio type and when it was seen.
  H.signalView = function (level, sig, now) {
    var n = Math.max(0, Math.min(4, Number(level) || 0));
    return { word: SIGNAL_WORDS[n], bars: n, tone: n >= 3 ? "success" : n === 2 ? "warning" : "error", rat: sig.rat || "",
      time: H.when(sig.at, now), rsrp: sig.rsrp };
  };

  // One bar: used, limit, fill percent, tone (full at the switch point: limit less the margin), the visible text
  // and, only with a limit, the progressbar's values (percent) and its spoken text ("12.3 of 50.0 GB used").
  H.bar = function (used, limit, marginPct) {
    used = Number(used) || 0;
    var b = { used: used, limit: limit == null ? null : Number(limit), percent: 0, tone: "normal",
      text: { key: "bar_no_limit", values: { used: H.gbShort(used) } }, progress: null };
    if (b.limit == null) return b;
    b.percent = b.limit > 0 ? Math.max(0, Math.min(100, used / b.limit * 100)) : 100;
    if (used >= b.limit * (1 - (Number(marginPct) || 0) / 100)) b.tone = "full";
    var values = { used: H.gbShort(used), limit: H.gbShort(b.limit) };
    b.text = { key: "bar_of", values: values };
    b.progress = { min: 0, max: 100, now: Math.round(b.percent), valueText: { key: "bar_aria", values: values } };
    return b;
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
  H.badge = function (p, isNew) {
    if (isNew) return { key: "state_new", tone: "info" };
    var st = p.state;
    if (st === "active") return { key: "state_active", tone: "success" };
    if (st === "cooldown") return { key: p.cooldown_until ? "state_cooldown" : "state_cooldown_plain",
      values: { time: H.clock(p.cooldown_until) }, tone: "warning" };
    if (st === "exhausted") return { key: "state_exhausted", tone: "error" };
    if (st === "roaming_capped") return { key: "state_roaming_capped", tone: "warning" };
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

  // The view model of one profile row: everything a row layout draws, already in words and numbers.
  H.rowView = function (iccid, i, d, s) {
    var p = s.profiles.filter(function (x) { return x.iccid === iccid; })[0];
    var a = d.added[iccid], e = d.edits[iccid] || {};
    var isNew = !p;
    if (!p) {
      var u = (s.unconfigured || []).filter(function (x) { return x.iccid === iccid; })[0] || {};
      p = { iccid: iccid, name: (a && a.cardName) || u.name || "", total_bytes: 0, roaming_bytes: 0, signal_level: 0,
        is_seed: u.is_seed === true || (!!a && a.isSeed === true) };
    }
    var f = H.formFor(isNew ? null : p, e);
    var limit = function (v) { return v === "" ? null : Number(v) * 1e9; };
    var resetDate = own(e, "next_reset") ? e.next_reset : (p.next_reset || "");
    var sig = p.signal || null;
    var name = H.mask(p.name) || H.last4(iccid);
    return {
      iccid: iccid, position: i + 1, count: d.order.length, last4: H.last4(iccid),
      name: name, isSeed: p.is_seed === true, isNew: isNew, changed: Object.keys(e).length > 0 || (!!a && !a.saved),
      labels: H.rowLabels(name), refs: H.rowRefs(iccid),
      enabled: f.enabled, badge: H.badge(p, isNew),
      total: H.bar(p.total_bytes, limit(f.total_gb), s.margin_pct),
      roaming: H.bar(p.roaming_bytes, limit(f.roaming_gb), s.margin_pct),
      reset: resetDate ? { date: H.dateText(resetDate, s.today), repeat: f.repeat } : null,
      signal: sig ? H.signalView(p.signal_level, sig, s.now) : null,
      canSetUsage: !isNew && s.adjust_pending !== true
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
    return !!s && !s.switch && s.active_kind === "seed" && LEAVE.read(s) !== null;
  };

  // A recovery edit the page no longer shows is never saved: { draft, dropped } with that one edit taken back when the
  // switch is hidden. Other edits stay.
  H.dropHidden = function (d, s) {
    if (!d || !touched(d, LEAVE) || H.recoveryShown(s)) return { draft: d, dropped: false };
    var out = copy(d);
    out[LEAVE.field] = out[LEAVE.base];
    return { draft: out, dropped: true };
  };

  // The header's view model: what runs now (now), the setup-profile part (seed) and the freshness.
  H.headerView = function (s, d, ageS, sinceS) {
    return { enabled: d.enabled, leaveSeed: d.leaveSeed, showLeave: H.recoveryShown(s) && typeof d.leaveSeed === "boolean",
      leaveHelp: H.leaveHelp(s), now: H.nowLine(s),
      seed: s.switch ? null : H.seedView(s, sinceS), fresh: H.freshness(s, ageS), dirty: H.isDirty(d) };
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
    ["stock_cap", "exhausted", "fuse", "no_interface", "unmanaged"].forEach(function (k) {
      if (k === "unmanaged" && inHeader) return;
      if (a[k] === true) out.push({ state: k === "unmanaged" ? "info" : "warning", key: "alert_" + k });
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
    return { actions: "esa-more-" + iccid, up: "esa-up-" + iccid, down: "esa-down-" + iccid };
  };

  // aria-describedby and aria-invalid of a field: its error text first (if any), then its help texts.
  // A reply from set_config or set_usage as a refusal to keep on the page: null when it was accepted.
  H.refusal = function (r, where) {
    if (r && r.ok) return null;
    return { where: where, errors: ((r && r.errors) || []).map(String) };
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

  // Card profiles not in the list yet (and not added in this draft).
  H.unmanaged = function (s, d) {
    return (s.unconfigured || []).filter(function (u) { return d.order.indexOf(u.iccid) < 0; });
  };

  // The "not managed" list: the removals waiting for Save first (removed: true, Undo), then the card's profiles not in
  // the list (Add) when the card list is known. name: masked, or null for an unnamed card profile.
  H.notManaged = function (s, d) {
    var rm = d.removed || {};
    var pending = Object.keys(rm).map(function (k) {
      return { iccid: k, name: H.mask(rm[k].name) || H.last4(k), isSeed: rm[k].isSeed === true, removed: true };
    });
    var card = s.card_known === false ? [] : H.unmanaged(s, d).filter(function (u) { return !rm[u.iccid]; }).map(function (u) {
      return { iccid: u.iccid, name: H.mask(u.name) || null, isSeed: u.is_seed === true, removed: false };
    });
    return pending.concat(card);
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
    ".esa-table thead{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}",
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
    W + "{padding-bottom:20px}",
    W + ".esa-block{margin-bottom:20px}",
    W + ".esa-tips>*{margin-bottom:10px}",
    W + ".esa-muted{color:var(--text-weak);font-size:14px;line-height:1.5}",
    W + ".esa-empty{padding:24px;color:var(--text-weak);font-size:14px;text-align:center}",
    // Header: the left column (the master switch) grows and keeps 280 px, so its help stays on one or two lines; the right
    // column (Now over the Save group, aligned right) is 400 px, room for "Unsaved changes", Discard and Save on one line,
    // and wraps below as a whole when both do not fit (under a 712 px card body). On the setup profile the right column
    // takes the full width: its block holds the recovery switch and Rearm.
    W + ".esa-head{display:flex;flex-wrap:wrap;align-items:flex-start;gap:16px 32px;padding:4px 0}",
    W + ".esa-head-left{display:flex;flex-direction:column;gap:16px;flex:999 1 0;min-width:min(100%,280px)}",
    W + ".esa-head-right{display:flex;flex-direction:column;gap:16px;flex:1 1 400px;min-width:0}",
    W + ".esa-head.is-seed .esa-head-right{flex-basis:100%}",
    W + ".esa-seed-switch{margin-top:12px}",
    W + ".esa-head-switch{display:flex;align-items:center;gap:16px;min-width:0}",
    W + ".esa-head-switch .gl-switch{flex:none}",
    W + ".esa-head-now{min-width:0}",
    W + ".esa-label{color:var(--text-weak);font-size:14px;margin-bottom:4px}",
    W + ".esa-strong{color:var(--text-regular);font-size:16px;font-weight:700;line-height:1.4}",
    W + ".esa-save{display:flex;align-items:center;gap:12px;flex-wrap:wrap;justify-content:flex-end}",
    W + ".esa-save .gl-btn{margin:0;min-width:110px;height:40px}",
    W + ".esa-fresh{color:var(--text-weak);font-size:13px;margin-top:4px}",
    W + ".esa-fresh.is-warning{color:" + INK("warning") + ";font-weight:700}",
    W + ".esa-fresh.is-info{color:" + INK("primary") + ";font-weight:700}",
    // The setup-profile lines under "Now": plain secondary text; the stuck line in the warning ink (4.5:1, see INK).
    W + ".esa-seed-line{margin:4px 0 0;color:var(--text-regular);font-size:14px;line-height:1.5}",
    W + ".esa-seed-line.is-warning{color:" + INK("warning") + ";font-weight:700}",
    W + ".esa-seed-hint{margin:4px 0 0;color:var(--text-weak);font-size:13px;line-height:1.5}",
    W + ".esa-rearm{margin-top:8px}" + W + ".esa-rearm .gl-btn{margin:0;min-width:110px;height:40px}",
    W + ".esa-rearm-tips{margin-top:8px}",
    W + ".esa-dropped{flex:1 1 100%;margin:0;text-align:right;color:var(--text-weak);font-size:13px;line-height:1.5}",
    W + ".esa-unsaved{color:" + INK("warning") + ";font-size:14px;font-weight:700}",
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
    W + ".esa-row.is-changed>td:first-child{box-shadow:inset 3px 0 0 var(--warning)}",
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
    W + ".esa-sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}",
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
    // page's own buttons (Save, Discard, Change order, Add, dialog buttons) get a keyboard ring.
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
    W + ".esa-track{height:6px;border-radius:3px;background:var(--background-badge);overflow:hidden;margin-top:5px}",
    W + ".esa-track>span{display:block;height:100%;border-radius:3px;background:var(--primary)}",
    W + ".esa-bar.is-roaming .esa-track>span{background:var(--warning)}",
    W + ".esa-bar.is-full .esa-track>span{background:var(--error)}",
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

  // gl-switch is a div with role=switch; it gets a tab stop and Enter/Space here.
  render.toggle = function (h, value, label, onChange, opts) {
    opts = opts || {};
    return h("gl-switch", { ref: opts.ref,
      attrs: { value: value, disabled: !!opts.disabled, size: opts.size || "medium", tabindex: opts.disabled ? -1 : 0,
        "aria-label": label, "aria-describedby": opts.describedby },
      on: { change: function (v) { onChange(v); } },
      nativeOn: { keydown: function (ev) {
        if (opts.disabled || (ev.key !== "Enter" && ev.key !== " ")) return;
        ev.preventDefault();
        onChange(!value);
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

  // The header card: the master switch on the left; on the right, "Now" over the Save group. The recovery switch is a
  // rare-case setting: it shows only on the setup profile, inside that state's block (render.seed).
  render.header = function (h, vm, hv) {
    var t = vm.tr, locked = vm.saving;
    return h("gl-card", { staticClass: "esa-block" }, [render.heading(h, 2, t("status_title"), null, true),
      h("div", { staticClass: "esa-head", class: { "is-seed": !!hv.seed } }, [
        h("div", { staticClass: "esa-head-left" }, [h("div", { staticClass: "esa-head-switch" }, [
          render.toggle(h, hv.enabled, t("auto_switching"), function (v) { vm.draft.enabled = v; },
            { disabled: locked, ref: "esa-master" }),
          h("div", [h("div", { staticClass: "esa-strong" }, t("auto_switching")),
            h("div", { staticClass: "esa-muted" }, hv.enabled ? t("auto_on") : t("auto_off"))])
        ])]),
        h("div", { staticClass: "esa-head-right" }, [
          h("div", { staticClass: "esa-head-now" }, [h("div", { staticClass: "esa-label" }, t("now")),
            h("div", { staticClass: "esa-strong" }, t(hv.now.key, hv.now.values))].concat(render.seed(h, vm, hv.seed, hv), [
            h("div", { staticClass: "esa-fresh", class: "is-" + hv.fresh.tone }, t(hv.fresh.key, hv.fresh.values))])),
          render.saveBar(h, vm, hv)
        ])
      ])]);
  };

  // The setup-profile lines under "Now" (H.seedView): the recovery state, the recovery switch (stock gl-switch, its help
  // tied by aria-describedby; only when the status reports leave_seed), Rearm (stock gl-button) when the one attempt is
  // used, the rearm result, and one quiet line on how to switch by hand.
  render.seed = function (h, vm, sv, hv) {
    if (!sv) return [];
    var t = vm.tr, out = sv.lines.map(function (l) {
      return h("p", { staticClass: "esa-seed-line", class: "is-" + l.tone }, t(l.key, l.values));
    });
    if (hv.showLeave) out.push(h("div", { staticClass: "esa-head-switch esa-seed-switch" }, [
      render.toggle(h, hv.leaveSeed, t("leave_seed"), function (v) { vm.draft.leaveSeed = v; },
        { disabled: vm.saving, ref: "esa-leave", describedby: "esa-leave-help" }),
      h("div", [h("div", { staticClass: "esa-strong-sm" }, t("leave_seed")),
        h("div", { staticClass: "esa-muted", attrs: { id: "esa-leave-help" } }, t(hv.leaveHelp.key, hv.leaveHelp.values))])
    ]));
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

  render.saveBar = function (h, vm, hv) {
    var t = vm.tr;
    return h("div", { staticClass: "esa-save" }, [
      // A quiet line (no role): the live region already said it once.
      vm.dropNote ? h("p", { staticClass: "esa-dropped" }, t("seed_edit_dropped")) : null,
      hv.dirty ? h("span", { staticClass: "esa-unsaved" }, t("unsaved")) : null,
      hv.dirty ? render.button(h, t("discard"), vm.discard, { disabled: vm.saving }) : null,
      render.button(h, t("save"), vm.save, { type: "primary", disabled: !hv.dirty || vm.saving || !vm.canSave,
        loading: vm.saving }, { ref: "esa-save" })
    ]);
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
      h("div", { staticClass: "esa-track", attrs: H.barAttrs(b, label, vt) }, [h("span", { style: { width: b.percent + "%" } })])
    ]);
  };

  render.signal = function (h, vm, sg) {
    var t = vm.tr, bars = function (n) {
      return h("span", { staticClass: "esa-bars", class: "is-" + n, attrs: { "aria-hidden": "true" } }, [h("i"), h("i"), h("i"), h("i")]);
    };
    if (!sg) return h("span", { staticClass: "esa-sig is-none" }, [bars(0), h("span", t("no_signal"))]);
    var net = H.netType(sg.rat), detail = (net ? (net.key ? t(net.key) : net.text) + " · " : "") + sg.time;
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
    return h("tr", { key: rv.iccid, staticClass: "esa-row", class: { "is-changed": rv.changed }, attrs: { role: "row" } }, [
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
        function (v) { vm.setEnabled(rv.iccid, v); }, { disabled: locked || ordering, describedby: H.tipId("on") })]),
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

  render.profiles = function (h, vm) {
    var d = vm.draft, s = vm.status, t = vm.tr;
    var rows = d.order.map(function (k, i) { return render.profileRow(h, vm, H.rowView(k, i, d, s)); });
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
    var order = rows.length > 1 ? render.button(h, vm.ordering ? t("done") : t("change_order"), vm.toggleOrdering,
      { disabled: vm.saving }, { slot: "header", ref: "esa-order", staticClass: "esa-order-btn" }) : null;
    return render.card(h, t("profiles_title"), [order, body], "esa-h-profiles");
  };

  // Profiles on the card not managed yet (H.notManaged): Add for a card profile; a removal waiting for Save shows here
  // with a quiet note and Undo, also when the card cannot be read.
  render.unmanaged = function (h, vm) {
    var t = vm.tr, s = vm.status, list = H.notManaged(s, vm.draft);
    var items = list.map(function (u) {
      var name = u.name || t("unnamed"), sub = [h("div", { staticClass: "esa-sub" }, t("iccid_end", { last4: H.last4(u.iccid) }))];
      if (u.removed) sub.push(h("div", { staticClass: "esa-sub" }, t("remove_pending_note")));
      var btn = u.removed
        ? render.button(h, t("undo"), function () { vm.undoRemove(u.iccid); }, { disabled: vm.saving,
          "aria-label": t("undo_label", { name: name }) }, { ref: "esa-undo-" + u.iccid })
        : render.button(h, t("add"), function () { vm.add(u); }, { disabled: vm.saving,
          "aria-label": u.isSeed ? t("add_seed_label", { name: name }) : t("add_label", { name: name }) });
      return h("li", { key: u.iccid }, [h("div", [h("div", { staticClass: "esa-name-line" }, [h("span", { staticClass: "esa-strong-sm" }, name)]
        .concat(render.seedTag(h, vm, u.isSeed)))].concat(sub)), btn]);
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
    { key: "foot_report", href: "https://github.com/designorant/gl-esim-autoswitch/issues/new" },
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
      on: { "update:visible": function (v) { if (!v) vm.closeDialog(); } },
      nativeOn: { keydown: function (ev) { vm.dialogKey(ev, kind); } }
    }, [h("div", { staticClass: "dialog-main" }, body), h("div", { slot: "footer", staticClass: "esa-btns" }, buttons)]);
  };

  render.formRow = function (h, vm, id, label, prop, control) {
    return h("li", [h("label", { attrs: { for: id } }, label),
      h("div", [h("el-form-item", { attrs: { prop: prop } }, [control]), render.fieldError(h, vm, id, prop)])]);
  };

  // Hand-made: an error as text under its field (the stock form item shows it only in a tooltip on focus).
  render.fieldError = function (h, vm, id, key) {
    var e = (vm.formErrors || {})[key];
    return e ? h("p", { staticClass: "esa-field-err", attrs: { id: id + "-err" } }, vm.tr(e)) : null;
  };

  render.input = function (h, vm, id, key, extra, hints) {
    var f = vm.form;
    return h("el-input", { attrs: Object.assign({ id: id, value: f[key], disabled: vm.saving }, extra || {},
      H.fieldAria(id, (vm.formErrors || {})[key], hints)),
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

  // A refusal from the router stays on the page as a list until the next attempt, Discard or closing the dialog.
  render.refused = function (h, vm, where) {
    var r = vm.refused;
    if (!r || r.where !== where) return null;
    if (r.conflict) return h("div", { staticClass: "esa-tips esa-block", attrs: { role: "alert" } },
      [h("gl-tips", { attrs: { state: "warning", tips: vm.tr("err_conflict") } })]);
    var lines = r.errors.length ? r.errors : [""];
    var lead = where === "rearm" ? vm.tr("not_rearmed") : vm.tr("not_saved");
    var cls = where === "usage" ? "esa-dialog-tips" : where === "rearm" ? "esa-tips esa-rearm-tips" : "esa-tips esa-block";
    // The Rearm refusal is not a live alert: the stock message speaks it, and this block stays on the page to read.
    return h("div", { staticClass: cls, attrs: where === "rearm" ? {} : { role: "alert" } },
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
            disabled: vm.saving }, H.fieldAria("esa-repeat", vm.formErrors.repeat)),
            on: { input: function (v) { vm.$set(f, "repeat", v); }, change: function (v) { vm.$set(f, "repeat", v); } } },
            REPEATS.map(function (r) { return h("el-option", { key: r, attrs: { value: r, label: t("repeat_" + r) } }); })))
      ])]),
      render.home(h, vm, H.homeView(vm.liveOf(vm.dialog.iccid))),
      h("p", { staticClass: "esa-note" }, t("name_hint")),
      render.formErrors(h, vm)
    ];
    return render.dialog(h, vm, "edit", name ? t("edit_title", { name: name }) : t("edit"), body, [
      render.button(h, t("cancel"), vm.closeDialog),
      render.button(h, t("apply"), vm.applyEdit, { type: "primary" })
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
      render.button(h, t("cancel"), vm.closeDialog),
      render.button(h, t("set_usage"), vm.applyUsage, { type: "primary", loading: vm.sendingUsage })
    ]);
  };

  render.confirmDialog = function (h, vm) {
    var t = vm.tr, open = vm.dialog && vm.dialog.kind === "confirm";
    var names = open ? vm.dialog.names.join(", ") : "";
    return render.dialog(h, vm, "confirm", t("confirm_title"),
      open ? [h("p", { staticClass: "esa-muted" }, t("confirm_reset", { names: names }))] : [], [
        render.button(h, t("cancel"), vm.closeDialog),
        render.button(h, t("save_and_reset"), function () { vm.closeDialog(); vm.send(); }, { type: "primary" })
      ]);
  };

  // Remove from list: a stock el-dialog. Focus starts on Cancel (H.FIRST_FIELD.remove); Remove changes the draft only.
  render.removeDialog = function (h, vm) {
    var t = vm.tr, dl = vm.dialog, open = !!dl && dl.kind === "remove";
    var body = !open ? [] : [h("p", { staticClass: "esa-muted" }, t("remove_body"))]
      .concat(dl.inUse ? [h("p", { staticClass: "esa-muted" }, t(dl.inUse.key, dl.inUse.values))] : []);
    return render.dialog(h, vm, "remove", open ? t("remove_title", { name: dl.name }) : t("remove"), body, [
      render.button(h, t("cancel"), vm.closeDialog, { id: "esa-remove-cancel" }),
      render.button(h, t("remove"), vm.confirmRemove, { type: "primary" })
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
      return { status: null, draft: null, loading: true, loadError: false, saving: false, sendingUsage: false,
        busy: false, dialog: null, form: {}, formErrors: {}, timer: null, ticker: null, receivedAt: 0, nowMs: 0,
        announce: "", opener: null, refused: null, watched: null, menuFor: null, ordering: false, rearming: false,
        colsOpen: false, dropNote: false };
    },
    watch: {
      dialog: function (next, prev) { this.onDialog(next, prev); }
    },
    computed: {
      canEdit: function () { return H.usable(this.status) && !!this.draft; },
      canSave: function () { return this.canEdit && !this.loadError; }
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
      say: function (text) { this.announce = text === this.announce ? text + "\u00a0" : text; },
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
      // Escape anywhere closes an open column tip, whether hover or focus opened it (WCAG 1.4.13 dismissible).
      onDocKey: function (ev) { if (ev.key === "Escape" || ev.key === "Esc") this.closeTips(); },
      closeTips: function () {
        var refs = this.$refs || {};
        Object.keys(COL_TIPS).forEach(function (c) {
          var tip = refs["esa-tt-" + c];
          if (tip && tip.showPopper && tip.setExpectedState && tip.handleClosePopper) {
            tip.setExpectedState(false);
            tip.handleClosePopper();
          }
        });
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
      fetch: function () {
        var vm = this;
        vm.busy = true;
        return Promise.resolve().then(function () { return vm.rpc("get_status"); }).then(function (s) {
          vm.accept(s);
        }, function () { vm.loadError = true; vm.notice(); })
          .then(function () { vm.loading = false; vm.busy = false; });
      },
      // A get_status reply. Only a usable one feeds the draft; unsaved edits are kept, except a recovery edit whose
      // switch is no longer shown (H.dropHidden): it is dropped and said once, with a quiet line by Save.
      accept: function (s) {
        if (!s || typeof s !== "object") { this.loadError = true; this.notice(); return; }
        this.loadError = false;
        this.status = s;
        this.receivedAt = this.nowMs = this.clock();
        if (!H.usable(s)) { this.notice(); return; }
        var r = H.dropHidden(H.rebase(this.draft, s), s);
        this.draft = r.draft;
        if (r.dropped) this.dropNote = true;
        this.notice(r.dropped ? this.tr("seed_edit_dropped") : "");
        this.checkDialog();
      },
      // P3: a dialog follows its ICCID; when the row is gone it closes and says so.
      checkDialog: function () {
        var dl = this.dialog;
        if (!dl || !dl.iccid) return;
        var gone = dl.kind === "usage" ? !this.liveOf(dl.iccid) : this.draft.order.indexOf(dl.iccid) < 0;
        if (gone) { this.closeDialog(); this.$message.warning(this.tr("row_gone")); }
      },
      liveOf: function (iccid) {
        return ((this.status && this.status.profiles) || []).filter(function (p) { return p.iccid === iccid; })[0];
      },
      nameOf: function (iccid) {
        var i = this.draft.order.indexOf(iccid);
        return i < 0 ? H.last4(iccid) : H.rowView(iccid, i, this.draft, this.status).name;
      },
      discard: function () {
        this.draft = H.makeDraft(this.status);
        this.dropNote = false;
        this.refused = null;
        this.ordering = false;
        this.closeDialog();
        this.say(this.tr("discarded"));
        this.focusAfter("esa-master");
      },
      move: function (iccid, by) {
        if (this.saving) return;
        var next = H.moveBy(this.draft.order, iccid, by);
        if (next.join() === this.draft.order.join()) return;
        this.draft.order = next;
        this.say(this.tr("moved", { name: this.nameOf(iccid), n: next.indexOf(iccid) + 1, count: next.length }));
      },
      // Reorder mode: the header button enters and leaves it; the new order stays an unsaved change.
      toggleOrdering: function () {
        if (this.saving) return;
        this.ordering = !this.ordering;
        this.menuFor = null;
      },
      // A move button: moves the row, then keeps focus on that button (or its counterpart at an end) as the row moves.
      moveRow: function (iccid, dir) {
        var vm = this;
        vm.move(iccid, dir === "up" ? -1 : 1);
        var keep = H.focusAfterMove(vm.draft.order.indexOf(iccid) + 1, vm.draft.order.length, dir);
        vm.$nextTick(function () {
          var el = vm.refEl(H.rowRefs(iccid)[keep]);
          if (el && el.focus) el.focus();
        });
      },
      // The Use switch: an edit of one field, seen against the router's value now (a boolean changed elsewhere can
      // only have changed to the owner's value, so it never conflicts).
      setEnabled: function (iccid, v) {
        if (this.saving) return;
        var p = this.liveOf(iccid), r = H.editRow(this.draft, iccid, p, H.opened(p, this.draft.edits[iccid]), { enabled: v });
        if (r.draft) this.draft = r.draft;
      },
      add: function (u) {
        if (this.saving || this.draft.order.indexOf(u.iccid) >= 0) return;
        this.$set(this.draft.added, u.iccid, { cardName: u.name || "", isSeed: u.is_seed === true || u.isSeed === true });
        this.draft.order = this.draft.order.concat([u.iccid]);
      },
      closeDialog: function () {
        this.dialog = null;
        this.formErrors = {};
        if (this.refused && this.refused.where === "usage") this.refused = null;
      },
      // Focus: into a dialog when it opens, back to its opener (looked up by ref, so by ICCID) when it closes.
      onDialog: function (next, prev) {
        var vm = this;
        if (next && (!prev || prev.kind !== next.kind)) vm.$nextTick(function () { vm.focusFirst(next.kind); });
        else if (!next && prev) vm.$nextTick(function () { vm.focusOpener(); });
      },
      dialogBox: function (kind) {
        var r = this.$refs["esa-dlg-" + kind], el = r && (r.$el || r);
        return el && el.querySelector ? el.querySelector(".el-dialog") || el : null;
      },
      focusables: function (kind) {
        var box = this.dialogBox(kind);
        return box ? Array.prototype.slice.call(box.querySelectorAll(H.FOCUSABLE)) : [];
      },
      focusFirst: function (kind) {
        var id = H.FIRST_FIELD[kind], el = id && typeof document !== "undefined" ? document.getElementById(id) : null;
        el = el || this.focusables(kind)[0];
        if (el) el.focus();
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
      // Tab and Shift+Tab stay inside the open dialog.
      dialogKey: function (ev, kind) {
        if (ev.key !== "Tab") return;
        var list = this.focusables(kind);
        var next = H.trapIndex(list.length, list.indexOf(typeof document !== "undefined" ? document.activeElement : null),
          ev.shiftKey);
        if (next < 0) return;
        ev.preventDefault();
        list[next].focus();
      },
      openEdit: function (iccid) {
        if (this.saving || this.draft.order.indexOf(iccid) < 0) return;
        var opened = H.opened(this.liveOf(iccid), this.draft.edits[iccid]);
        this.form = copy(opened.form);
        this.formErrors = {};
        this.opener = H.rowRefs(iccid).actions;
        this.dialog = { kind: "edit", iccid: iccid, name: this.nameOf(iccid), opened: opened };
      },
      // Apply: only the fields changed in the form. A changed field that also changed on the router since the dialog
      // opened is marked under the field and nothing is applied.
      applyEdit: function () {
        var dl = this.dialog;
        if (!dl || dl.kind !== "edit") return;
        if (this.draft.order.indexOf(dl.iccid) < 0) { this.checkDialog(); return; }
        this.formErrors = H.checkEdit(this.form);
        var ref = this.$refs && this.$refs.editForm;
        if (ref && ref.validate) ref.validate(function () {});
        if (Object.keys(this.formErrors).length) return;
        var r = H.editRow(this.draft, dl.iccid, this.liveOf(dl.iccid), dl.opened, this.form), errs = {};
        if (!r.draft) {
          r.conflicts.forEach(function (k) { errs[k] = "err_conflict"; });
          this.formErrors = errs;
          return;
        }
        this.draft = r.draft;
        this.closeDialog();
      },
      // Remove from list: asks first (a stock dialog); a row added in this draft is simply un-added.
      openRemove: function (iccid) {
        if (this.saving || this.draft.order.indexOf(iccid) < 0) return;
        var a = this.draft.added[iccid], name = this.nameOf(iccid), vm = this;
        if (a && !a.saved) {
          this.draft = H.removeRow(this.draft, iccid);
          this.say(this.tr("unadded", { name: name }));
          this.opener = "esa-h-profiles";
          this.$nextTick(function () { vm.focusOpener(); });
          return;
        }
        this.opener = H.rowRefs(iccid).actions;
        this.dialog = { kind: "remove", iccid: iccid, name: name, inUse: H.removeInUse(this.status, iccid) };
      },
      // Remove in the dialog: a draft change like any other; Save sends it.
      confirmRemove: function () {
        var dl = this.dialog;
        if (!dl || dl.kind !== "remove") return;
        if (this.draft.order.indexOf(dl.iccid) < 0) { this.checkDialog(); return; }
        var p = this.liveOf(dl.iccid);
        this.draft = H.removeRow(this.draft, dl.iccid, { name: (p && p.name) || dl.name, isSeed: !!p && p.is_seed === true });
        this.opener = "esa-h-profiles";
        this.closeDialog();
        this.say(this.tr("removed_pending", { name: dl.name }));
      },
      // Undo in the not-managed list: the row returns with its stored values; focus goes to its ⋯ trigger.
      undoRemove: function (iccid) {
        if (this.saving || !(this.draft.removed || {})[iccid]) return;
        var vm = this;
        this.draft = H.restoreRow(this.draft, iccid);
        this.say(this.tr("restored", { name: this.nameOf(iccid) }));
        this.$nextTick(function () { var el = vm.refEl(H.rowRefs(iccid).actions); if (el && el.focus) el.focus(); });
      },
      openUsage: function (iccid) {
        if (!this.liveOf(iccid) || (this.status && this.status.adjust_pending)) return;
        this.form = { total_gb: "", roaming_gb: "" };
        this.formErrors = {};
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
        vm.sendingUsage = true;
        vm.refused = null;
        return Promise.resolve().then(function () { return vm.rpc("set_usage", H.usageParams(vm.form, dl.iccid)); })
          .then(function (r) {
            vm.report(r, "usage_saved", "usage");
            if (r && r.ok) { vm.closeDialog(); return vm.fetch(); }
          }, function () { vm.report(null, "usage_saved", "usage"); })
          .then(function () { vm.sendingUsage = false; });
      },
      // An edited value that changed on the router meanwhile stops the save: the notice stays (role=alert) and nothing
      // is sent. Discard (or a reload) shows the router's values.
      conflicted: function () {
        if (!H.conflicts(this.draft, this.status).length) return false;
        this.refused = { where: "save", conflict: true, errors: [] };
        return true;
      },
      save: function () {
        if (this.saving || !this.canSave || !H.isDirty(this.draft) || this.conflicted()) return;
        var due = H.resetsNow(this.draft, this.status), vm = this;
        if (due.length) {
          this.opener = "esa-save";
          this.dialog = { kind: "confirm", names: due.map(function (k) { return vm.nameOf(k); }) };
          return;
        }
        return this.send();
      },
      send: function () {
        var vm = this;
        if (vm.saving || !vm.canSave || vm.conflicted()) return;
        var params = H.toParams(vm.draft);
        vm.saving = true;
        vm.ordering = false;
        vm.refused = null;
        var ok = false;
        return Promise.resolve().then(function () { return vm.rpc("set_config", params); }).then(function (r) {
          vm.report(r, "saved", "save");
          ok = !!(r && r.ok);
          if (ok) { vm.draft = H.afterSave(vm.draft, params); vm.dropNote = false; }
        }, function () { vm.report(null, "saved", "save"); })
          .then(function () { vm.saving = false; vm.focusAfter(H.focusAfterSave(ok)); return vm.fetch(); });
      },
      // After Save or Discard the pressed button is disabled or gone: focus moves to a control that is still there,
      // unless the person already moved it elsewhere.
      focusAfter: function (ref) {
        var vm = this;
        vm.$nextTick(function () {
          var a = typeof document !== "undefined" ? document.activeElement : null, save = vm.refEl("esa-save");
          var lost = !a || a === document.body || (save && save.contains && save.contains(a)) || !a.isConnected;
          var el = vm.refEl(ref);
          if (lost && el && el.focus && !el.disabled) el.focus();
        });
      },
      // Rearm: asks the service for one more setup-profile recovery attempt (rearm_seed). Disabled while it is pending;
      // the attempt the owner saw goes with it, a string exactly as get_status gave it. Without one nothing is sent.
      rearm: function (attemptId) {
        var vm = this;
        if (vm.rearming || H.attemptId(attemptId) === null) return;
        vm.rearming = true;
        vm.refused = null;
        return Promise.resolve().then(function () { return vm.rpc("rearm_seed", { attempt_id: attemptId }); })
          .then(function (r) { vm.report(r, "rearmed", "rearm"); }, function () { vm.report(null, "rearmed", "rearm"); })
          .then(function () { vm.rearming = false; return vm.fetch(); });
      },
      report: function (r, okKey, where) {
        this.refused = H.refusal(r, where);
        // The stock message has role=alert, so it is spoken once; the page's own region stays quiet.
        if (r && r.ok) { this.$message.success(this.tr(okKey)); return; }
        var errs = (r && r.errors) || [];
        this.$message.error(this.tr(where === "rearm" ? "not_rearmed" : "not_saved") + (errs.length ? " " + errs.join("; ") : ""));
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
        kids = kids.concat(render.alerts(h, vm), [render.refused(h, vm, "save"),
          render.header(h, vm, H.headerView(vm.status, vm.draft, vm.ageS(), vm.sinceS())), render.profiles(h, vm), render.unmanaged(h, vm),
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
