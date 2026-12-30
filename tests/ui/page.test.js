// The admin page bundle: loaded the way the panel loads it (eval, completion value), its pure helpers, its
// methods on a stub instance, a render of every state with a stub createElement, and its translation keys.
// Run by scripts/test-ui.sh (node --test). Fake ICCIDs only.
"use strict";
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.join(__dirname, "..", "..");
const SOURCE = fs.readFileSync(path.join(ROOT, "ui", "esim_autoswitch.js"), "utf8");
const EN = JSON.parse(fs.readFileSync(path.join(ROOT, "ui", "esim_autoswitch.en.json"), "utf8"));

// As app.js does: `const component = eval(res.data)` inside a webpack module that has a `module` binding.
function load() {
  const module = { exports: {} }; // eslint-disable-line no-unused-vars
  return eval(SOURCE); // eslint-disable-line no-eval
}
const component = load();
const H = component.helpers;
const A = "89000000000000000011", B = "89000000000000000022", C = "89000000000000000033", D = "89000000000000000044";

// The contract's example get_status reply (ui-contract.md), fake ICCIDs.
function status(over) {
  return Object.assign({
    active_iccid: A, active_name: "Travel EU", adjust_pending: false,
    alerts: { exhausted: false, fuse: true, no_interface: false, stock_cap: true, unmanaged: false },
    active_kind: "managed", active_label: "Travel EU", card_known: true, config_errors: [], config_unreadable: false, enabled: true,
    events: [
      { at: 1799996441, from: B, kind: "switch_done", seconds: 41, text: "Switched from Backup to Travel EU in 41 s.", to: A },
      { at: 1799996400, from: B, kind: "switch_start", reason: "total", text: "Switching from Backup to Travel EU: its data limit is reached.", to: A }
    ],
    has_state: true, margin_pct: 5, now: 1800000000,
    profiles: [
      { active: true, config_name: "Travel 50", config_next_reset: "2027-02-06", enabled: true, home_mcc: "234", iccid: A,
        name: "Travel EU", next_reset: "2027-02-06", on_card: true, repeat: "monthly", roaming_bytes: 2500000000,
        roaming_limit_bytes: 30000000000, roaming_percent: 8.3, signal: { at: 1799999960, rat: "LTE", rat_label: "LTE", rsrp: -97 },
        signal_level: 3, state: "active", total_bytes: 12345678901, total_limit_bytes: 50000000000, used_percent: 24.7 },
      { active: false, config_name: "Backup", cooldown_until: 1800001800, enabled: true, iccid: B, name: "Backup", on_card: true,
        repeat: "none", roaming_bytes: 0, signal_level: 0, state: "cooldown", total_bytes: 20000000000,
        total_limit_bytes: 20000000000, used_percent: 100 },
      { active: false, enabled: false, iccid: C, name: "Spare", on_card: true, repeat: "none", roaming_bytes: 0,
        signal_level: 0, state: "disabled", total_bytes: 0, total_limit_bytes: 10000000000, used_percent: 0 }
    ],
    roaming: true, service_running: true, state_age_s: 10, state_saved_at: 1799999990, tick_s: 30, today: "2027-01-15",
    unconfigured: [{ iccid: D, name: "New plan" }]
  }, over || {});
}

// Local clock text, as the page shows it in the browser's time zone.
function hm(epoch) { const d = new Date(epoch * 1000); return String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0"); }

function text(n) {
  if (n == null) return "";
  if (typeof n === "string") return n;
  if (Array.isArray(n)) return n.map(text).join(" ");
  const a = (n.data && n.data.attrs) || {};
  return [a.title, a.tips, a.content, text(n.children)].filter(Boolean).join(" ");
}
function walk(n, fn) {
  if (Array.isArray(n)) return n.forEach((c) => walk(c, fn));
  if (n && typeof n === "object") { fn(n); walk(n.children, fn); }
}
function find(n, pred) { const out = []; walk(n, (x) => { if (pred(x)) out.push(x); }); return out; }
function h(tag, data, children) {
  if (children === undefined && (Array.isArray(data) || typeof data === "string")) { children = data; data = {}; }
  return { tag, data: data || {}, children };
}
function lookup(key, values) {
  const v = key.split(".").reduce((o, k) => (o == null ? undefined : o[k]), EN);
  if (typeof v !== "string") throw new Error("missing translation " + key);
  return v.replace(/\{(\w+)\}/g, (_, k) => String(values && values[k] !== undefined ? values[k] : "{" + k + "}"));
}
// A stub instance: data, bound methods, computed getters, $set, $message, a recording $rpcRequest.
function vm(over) {
  const v = Object.assign({}, component.data(), over || {});
  v.$t = lookup;
  v.$set = (o, k, val) => { o[k] = val; };
  v.$nextTick = (fn) => { fn(); };
  v.messages = [];
  v.$message = { success: (m) => v.messages.push(["success", m]), error: (m) => v.messages.push(["error", m]),
    warning: (m) => v.messages.push(["warning", m]) };
  v.calls = [];
  v.replies = v.replies || {};
  v.$rpcRequest = (_, args) => {
    v.calls.push([args[2], JSON.parse(JSON.stringify(args[3]))]);
    const r = v.replies[args[2]];
    return typeof r === "function" ? r(args[3]) : Promise.resolve(r);
  };
  for (const [k, fn] of Object.entries(component.methods)) v[k] = fn.bind(v);
  for (const [k, fn] of Object.entries(component.computed)) Object.defineProperty(v, k, { get: fn.bind(v) });
  return v;
}
function ready(over) {
  const v = vm(Object.assign({ loading: false }, over));
  v.accept(status());
  return v;
}
function render(v) { return component.render.call(v, h); }

const REGISTERED = new Set(["div", "span", "ul", "li", "p", "b", "i", "label", "time", "button", "h1", "h2",
  "table", "thead", "tbody", "tr", "th", "td", "gl-title", "gl-card", "gl-button",
  "gl-switch", "gl-tips", "gl-wireless-signal", "gl-number-input", "gl-ellipsis-tooltip",
  "el-dialog", "el-form", "el-form-item", "el-input", "el-select", "el-option", "el-tooltip", "GlDropdown", "GlDropdownItem", "GlCollapse", "a"]);

test("the file evaluates to a component with a render function, like the stock bundles", () => {
  assert.strictEqual(typeof component.render, "function");
  assert.strictEqual(component.name, "esim_autoswitch");
  assert.ok(SOURCE.trimStart().startsWith("//") && /\nmodule\.exports = \(function/.test(SOURCE));
});

test("heading: 'eSIM' as written, gl-title told not to capitalize (its default upper-cases the first letter)", () => {
  const tree = render(ready());
  const title = find(tree, (n) => n.tag === "gl-title")[0];
  assert.strictEqual(title.data.attrs.title, undefined);
  assert.strictEqual(text(find(title, (n) => n.tag === "h1")), "eSIM Auto Switch");
  assert.ok(find(tree, (n) => n.tag === "gl-card").every((n) => !(n.data.attrs || {}).title), "no title beside the h2 slot");
  assert.strictEqual(title.data.attrs.capitalize, false);
  assert.strictEqual(EN.menu_esim_autoswitch, "eSIM Auto Switch");
  const all = JSON.stringify(EN);
  assert.doesNotMatch(all, /ESIM|Esim|esim [A-Z]/);
});

test("full page renders with registered tags only, plain words, last 4 digits only", () => {
  const tree = render(ready());
  walk(tree, (n) => assert.ok(REGISTERED.has(n.tag), "unregistered tag " + n.tag));
  const s = text(tree);
  assert.match(s, /Using Travel EU · roaming/);
  assert.match(s, /ICCID …0011/);
  assert.match(s, /In use/);
  assert.ok(s.includes("Skipped until " + hm(1800001800))); // B2 wording: was "Lost service · retry after", before that "Resting until"
  assert.match(s, /Off/);
  assert.match(s, /Resets on\s+6 Feb, monthly/);
  assert.ok(s.includes("Good LTE · " + hm(1799999960)));
  assert.match(s, /Signal strength \(RSRP\): -97 dBm/);
  assert.match(s, /12\.3 of 50\.0 GB/);
  assert.match(s, /Switched from Backup to Travel EU in 41 s\./);
  assert.match(s, /New plan ICCID …0044/);
  assert.match(s, /Too many switches/);
  assert.doesNotMatch(s, /\d{12,}/);
  assert.doesNotMatch(s, /rsrp|signal_level|total_gb|undefined|null|\{\w+\}/);
});

test("event log keeps the backend's newest-first order and shows its text", () => {
  const s = text(find(render(ready()), (n) => n.data.staticClass === "esa-log"));
  assert.ok(s.indexOf("Switched from") < s.indexOf("Switching from"));
});

test("P1: a failed get_status shows the error state with no editable control and no Save", async () => {
  for (const reply of [Promise.reject(new Error("net")), Promise.resolve({ ok: false, errors: ["internal error; see logread"] }),
    Promise.resolve(status({ config_unreadable: true, enabled: undefined }))]) {
    const v = vm({ replies: { get_status: () => reply } });
    await v.fetch();
    assert.strictEqual(v.canEdit, false);
    const tree = render(v);
    const tags = find(tree, () => true).map((n) => n.tag);
    for (const t of ["gl-switch", "el-input", "el-select", "el-dialog", "GlDropdown"]) assert.ok(!tags.includes(t), t);
    const buttons = find(tree, (n) => n.tag === "gl-button").map(text);
    assert.deepStrictEqual(buttons, ["Try again"]);
    assert.ok(find(tree, (n) => n.tag === "gl-tips" && n.data.attrs.state === "error").length === 1);
  }
});

test("P3: dialogs address rows by ICCID; a row that disappears closes its dialog with a message", () => {
  const v = ready();
  v.openEdit(C);
  assert.strictEqual(v.dialog.iccid, C);
  v.closeDialog();
  v.openUsage(B);
  v.accept(status({ profiles: status().profiles.filter((p) => p.iccid !== B) }));
  assert.strictEqual(v.dialog, null);
  assert.deepStrictEqual(v.messages.map((m) => m[0]), ["warning"]);
});

test("P5: Set usage starts empty, shows exact counts and sends only what was typed", async () => {
  const v = ready({ replies: { set_usage: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(status()) } });
  v.openUsage(A);
  assert.deepStrictEqual(v.form, { total_gb: "", roaming_gb: "" });
  assert.match(text(render(v)), /Counted now: 12\.346 GB in total, 2\.500 GB of it roaming\./);
  v.applyUsage();
  assert.deepStrictEqual(v.formErrors, { total_gb: "err_usage_empty" });
  v.form.roaming_gb = "13";
  v.applyUsage();
  assert.deepStrictEqual(v.formErrors, { roaming_gb: "err_roaming_used" });
  v.form.roaming_gb = "2.5";
  await v.applyUsage();
  assert.deepStrictEqual(v.calls[0], ["set_usage", { iccid: A, roaming_gb: 2.5 }]);
  assert.strictEqual(v.dialog, null);
  assert.deepStrictEqual(H.usageParams({ total_gb: " 3 ", roaming_gb: "" }, B), { iccid: B, total_gb: 3 });
  assert.deepStrictEqual(H.checkUsage({ total_gb: "1", roaming_gb: "2" }, {}), { roaming_gb: "err_roaming_used" });
});

test("P6: a reset date of today or earlier asks first, in a stock el-dialog; Cancel returns to the Edit dialog and sends nothing", async () => {
  const v = ready({ replies: { set_config: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(status()) } });
  v.openEdit(B);
  v.form.next_reset = "2027-01-15";
  v.saveEdit();
  assert.strictEqual(v.dialog.kind, "confirm");
  assert.strictEqual(v.dialog.iccid, B, "row-gone still closes it");
  assert.strictEqual(v.calls.length, 0);
  const dlg = find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0];
  assert.match(text(dlg), /The reset date of Backup is today or earlier/);
  assert.ok(!/confirm\(/.test(SOURCE));
  find(dlg, (n) => n.tag === "gl-button" && text(n) === "Cancel")[0].data.on.click();
  assert.strictEqual(v.dialog.kind, "edit");
  assert.strictEqual(v.form.next_reset, "2027-01-15", "the form is kept");
  v.saveEdit();
  v.dismiss();
  assert.strictEqual(v.dialog.kind, "edit", "Escape on the question is Cancel too");
  assert.strictEqual(v.calls.length, 0);
  v.saveEdit();
  await v.confirmReset();
  assert.deepStrictEqual(v.calls[0], ["set_config", { partial: true, profiles: [{ iccid: B, next_reset: "2027-01-15" }] }]);
  assert.strictEqual(v.dialog, null);
  const p = status().profiles[1];
  assert.strictEqual(H.resetsNow(H.reqEdit(p, H.formFor(p), Object.assign(H.formFor(p), { next_reset: "2027-01-16" })), status()), false);
});

test("P8: loading and empty blocks have their own states", () => {
  assert.match(text(render(vm({ loading: true }))), /Loading…/);
  const v = vm({ loading: false });
  v.accept(status({ profiles: [], unconfigured: [], events: [], card_known: false, service_running: false,
    alerts: {}, config_errors: ["main.tick_s: 'x' is not a number"] }));
  const s = text(render(v));
  assert.match(s, /No profiles are set up yet/);
  assert.match(s, /Nothing has happened yet/);
  assert.match(s, /eSIM card could not be read/);
  assert.match(s, /Not updating: the service may be stopped/);
  assert.match(s, /Settings problem: main\.tick_s/);
});

test("P8: inputs carry ids that their labels point at; switches and buttons have names", () => {
  const v = ready();
  v.openEdit(A);
  const tree = render(v);
  const ids = new Set(find(tree, (n) => ["el-input", "el-select", "gl-number-input"].includes(n.tag)).map((n) => n.data.attrs.id));
  const fors = find(tree, (n) => n.tag === "label").map((n) => n.data.attrs.for);
  assert.deepStrictEqual([...ids].sort(), ["esa-repeat", "esa-reset", "esa-roaming", "esa-total"]);
  for (const id of ids) assert.ok(fors.includes(id), id);
  for (const sw of find(tree, (n) => n.tag === "gl-switch")) {
    assert.ok(sw.data.attrs["aria-label"]);
    assert.strictEqual(sw.data.attrs.tabindex, 0);
  }
  for (const b of find(tree, (n) => n.tag === "gl-button")) assert.ok(text(b).trim() || b.data.attrs["aria-label"]);
});

test("Repeats select gets its value and an English placeholder through attrs (the panel's wrapper has no value prop)", () => {
  const v = ready();
  v.openEdit(A);
  const sel = find(render(v), (n) => n.tag === "el-select")[0];
  assert.strictEqual(sel.data.attrs.value, "monthly");
  assert.strictEqual(sel.data.attrs.placeholder, "Choose");
  assert.strictEqual(sel.data.props, undefined);
  const opts = find(sel, (n) => n.tag === "el-option").map((n) => n.data.attrs.label);
  assert.deepStrictEqual(opts, ["Every month", "Every 30 days", "Never"]);
});

test("Edit has no name field; the dialog says where names change; a closing dialog lets clicks through", () => {
  const v = ready();
  v.openEdit(A);
  const dlg = find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0];
  assert.strictEqual(dlg.data.attrs.title, "Edit Travel EU");
  assert.match(text(dlg), /Change it in eSIM Management/);
  assert.ok(!find(dlg, (n) => n.data.attrs && n.data.attrs.id === "esa-name").length);
  assert.ok(/esa-dialog-wrap\.dialog-fade-leave-active\{pointer-events:none\}/.test(SOURCE));
  v.closeDialog();
  v.openUsage(B);
  assert.strictEqual(v.dialog.kind, "usage");
});

test("checkEdit refuses what the backend would refuse", () => {
  const ok = { total_gb: "50", roaming_gb: "12.5", next_reset: "2027-01-06", repeat: "monthly" };
  assert.deepStrictEqual(H.checkEdit(ok), {});
  assert.deepStrictEqual(H.checkEdit(Object.assign({}, ok, { roaming_gb: "60" })), { roaming_gb: "err_roaming" });
  assert.deepStrictEqual(H.checkEdit(Object.assign({}, ok, { total_gb: "1e3" })), { total_gb: "err_gb" });
  assert.deepStrictEqual(H.checkEdit(Object.assign({}, ok, { total_gb: "1.2345" })), { total_gb: "err_gb" });
  assert.deepStrictEqual(H.checkEdit(Object.assign({}, ok, { next_reset: "2027-02-30" })), { next_reset: "err_date" });
  assert.deepStrictEqual(H.checkEdit(Object.assign({}, ok, { repeat: "" })), { repeat: "err_repeat" });
});

test("rowView and headerView: words and numbers for any layout", () => {
  const s = status(), d = H.view(s);
  const r = H.rowView(B, 1, d, s);
  assert.deepStrictEqual([r.position, r.count, r.last4, r.name], [2, 3, "…0022", "Backup"]);
  assert.deepStrictEqual(r.badge, { key: "state_cooldown", values: { time: hm(1800001800) }, tone: "warning" });
  assert.strictEqual(r.total.tone, "full");
  assert.strictEqual(r.total.percent, 100);
  assert.strictEqual(r.roaming.limit, null);
  assert.strictEqual(r.signal, null);
  const a = H.rowView(A, 0, d, s);
  assert.deepStrictEqual(a.signal, { word: "good", bars: 3, tone: "success", net: { text: "LTE" }, time: hm(1799999960), rsrp: -97 });
  assert.deepStrictEqual(a.reset, { date: "6 Feb", repeat: "monthly" });
  assert.deepStrictEqual([0, 1, 2, 4, 9].map((n) => [H.signalView(n, {}).bars, H.signalView(n, {}).tone]),
    [[0, "error"], [1, "error"], [2, "warning"], [4, "success"], [4, "success"]]);
  assert.strictEqual(H.rowView(C, 2, d, s).reset, null);
  d.edits[A] = { total_gb: "100" };
  assert.strictEqual(H.rowView(A, 0, d, s).total.limit, 100e9);
  assert.deepStrictEqual(H.headerView(s, d).now, { key: "now_using_roaming", values: { name: "Travel EU" } });
  assert.deepStrictEqual(H.headerView(status({ switch: { from: A, to: B, started_at: 1 } }), d).now,
    { key: "now_switching", values: { to: "Backup" } });
  assert.strictEqual(H.dateText("2028-03-01", "2027-01-15"), "1 Mar 2028");
});

test("every translation key the page uses exists, and every key in the file is used", () => {
  const used = new Set();
  for (const m of SOURCE.matchAll(/\bt\("([a-z_0-9]+)"[,)]/g)) used.add(m[1]);
  for (const m of SOURCE.matchAll(/\btr\("([a-z_0-9]+)"[,)]/g)) used.add(m[1]);
  for (const m of SOURCE.matchAll(/key: "([a-z_0-9]+)"(?=\s*[,}])/g)) used.add(m[1]);
  for (const m of SOURCE.matchAll(/"(err_[a-z_]+)"/g)) used.add(m[1]);
  for (const k of ["stock_cap", "exhausted", "roaming_spent", "fuse", "no_interface", "unmanaged"]) used.add("alert_" + k);
  for (const r of ["monthly", "30d", "none"]) { used.add("repeat_" + r); used.add("repeat_" + r + "_short"); }
  for (const w of ["very_weak", "weak", "fair", "good", "excellent"]) used.add("signal_" + w);
  for (const c of ["ord", "name", "state", "use", "reset", "sig", "on", "act"]) used.add("col_" + c);
  for (const c of ["state", "use", "reset", "sig", "on"]) used.add("tip_" + c);
  for (const k of ["foot_report", "foot_source", "foot_sponsor"]) used.add(k);
  for (const k of ["state_cooldown", "state_cooldown_plain", "load_failed", "config_unreadable", "fresh_s", "fresh_min", "fresh_stopped",
    "fresh_switching",
    "now_using_home", "now_using_roaming", "now_using_roaming_in", "saved", "usage_saved", "rearmed", "home_note_learned", "home_note_config",
    "home_note_unknown"]) used.add(k);
  for (const k of used) lookup("esim_autoswitch." + k, {});
  const unused = Object.keys(EN.esim_autoswitch).filter((k) => !used.has(k));
  assert.deepStrictEqual(unused, []);
});

test("the exhausted alert shows the service's reason, not a fixed one", () => {
  const why = "No profile can be used now: the active one has no service and 3 wait out a cooldown. No limit set here is reached.";
  const list = H.alertList(status({ alerts: { exhausted: true }, alert_text: { exhausted: why } }));
  assert.deepStrictEqual(list.map((a) => lookup("esim_autoswitch." + a.key, a.values)),
    [why + " The router stays on the current one."]);
});

test("freshness: counts up between polls, warns past 3 ticks or when stopped, says Switching during a switch", () => {
  const s = status();
  assert.deepStrictEqual(H.freshness(s, 12.7), { key: "fresh_s", values: { n: 12 }, tone: "plain" });
  assert.deepStrictEqual(H.freshness(s, 75), { key: "fresh_min", values: { n: 1 }, tone: "plain" });
  assert.strictEqual(H.freshness(s, 90).key, "fresh_min");
  assert.deepStrictEqual(H.freshness(s, 91), { key: "fresh_stopped", tone: "warning" });
  assert.strictEqual(H.freshness(status({ service_running: false }), 0).key, "fresh_stopped");
  assert.deepStrictEqual(H.freshness(status({ service_running: false, switch: { from: A, to: B, started_at: 1 } }), 0),
    { key: "fresh_switching", tone: "info" });
  assert.deepStrictEqual(H.freshness(status({ switch: { from: A, to: B, started_at: 1 } }), 5), { key: "fresh_switching", tone: "info" });
  assert.strictEqual(H.freshness(status(), null).key, "fresh_stopped");
  assert.strictEqual(H.ageAt(status(), 2.5), 12.5);
  assert.strictEqual(H.ageAt(status({ state_age_s: undefined }), 2), null);
  assert.strictEqual(H.ageAt(status({ state_age_s: "x" }), 2), null);
  assert.strictEqual(H.ageAt(null, 2), null);
  let ms = 1000000;
  const v = vm({ loading: false });
  v.clock = () => ms;
  v.accept(status());
  assert.match(text(render(v)), /Updated 10 s ago/);
  ms += 12000;
  v.tick();
  assert.match(text(render(v)), /Updated 22 s ago/);
  ms += 70000;
  v.tick();
  assert.match(text(render(v)), /Not updating: the service may be stopped/);
  v.accept(status({ state_age_s: 3 }));
  assert.match(text(render(v)), /Updated 3 s ago/);
  v.accept(status({ state_age_s: undefined, state_saved_at: undefined }));
  assert.match(text(render(v)), /Not updating: the service may be stopped/);
});

// The accessible name of a control in the stub tree: aria-label, aria-labelledby, a dialog title, its own text, or a
// <label for> elsewhere in the same tree pointing at its id.
const FIELDS_TAGS = new Set(["el-input", "el-select", "gl-number-input", "input", "select", "textarea"]);
const CONTROL_TAGS = new Set(["gl-button", "gl-switch", "button", "el-dialog", ...FIELDS_TAGS]);
const CONTROL_ROLES = new Set(["button", "switch", "menuitem", "checkbox", "progressbar", "menu", "dialog"]);
function controls(tree) {
  return find(tree, (n) => CONTROL_TAGS.has(n.tag) || CONTROL_ROLES.has(((n.data && n.data.attrs) || {}).role));
}
function nameOf(n, tree) {
  const a = n.data.attrs || {};
  if (a["aria-label"] || a["aria-labelledby"]) return a["aria-label"] || a["aria-labelledby"];
  if (n.tag === "el-dialog") return a.title;
  if (FIELDS_TAGS.has(n.tag)) {
    const label = find(tree, (x) => x.tag === "label" && x.data.attrs && x.data.attrs.for === a.id)[0];
    return label ? text(label).trim() : "";
  }
  return text(n.children).trim();
}
function pageStates() {
  const clean = ready();
  const edit = ready();
  edit.openEdit(A);
  const usage = ready();
  usage.openUsage(A);
  const confirm = ready();
  confirm.openEdit(B);
  confirm.form.next_reset = "2027-01-15";
  confirm.saveEdit();
  const saving = ready({ saving: true, pending: "use" });
  const ordering = ready();
  ordering.startOrder();
  const failed = vm({ loading: false });
  failed.accept({ ok: false, errors: ["x"] });
  const removing = ready();
  removing.openRemove(A);
  const refused = ready();
  refused.openEdit(A);
  refused.report({ ok: false, errors: ["profile 1: total_gb must be a number from 0 to 1000000, or \"\" for none", "x"] }, "edit",
    refused.dialog, { iccid: A, order: [A, B, C], rows: [A] });
  return { clean, edit, usage, confirm, saving, ordering, failed, removing, refused };
}

test("T2: every button, switch, field, menu item and dialog in every state has an accessible name", () => {
  for (const [state, v] of Object.entries(pageStates())) {
    const tree = render(v);
    const list = controls(tree);
    assert.ok(list.length > 0, state);
    for (const n of list) assert.ok(nameOf(n, tree), state + ": no name on " + n.tag + " " + JSON.stringify(n.data.attrs || {}));
  }
});

test("T2: row controls are named after their profile; the master switch after what it does", () => {
  const tree = render(ready());
  const names = controls(tree).map((n) => nameOf(n, tree));
  for (const want of ["Automatic switching", "Use Travel EU for switching", "Edit Travel EU", "Set usage for Travel EU",
    "Actions for Travel EU", "Change order"]) {
    assert.ok(names.includes(want), want);
  }
  const v = ready();
  v.startOrder();
  const ord = render(v);
  const ordNames = controls(ord).map((n) => nameOf(n, ord));
  for (const want of ["Move Travel EU up", "Move Travel EU down", "Move Spare down", "Cancel", "Done"]) assert.ok(ordNames.includes(want), want);
  assert.deepStrictEqual(H.rowLabels("X", 2, 4).actions, { key: "actions_label", values: { name: "X" } });
  assert.deepStrictEqual(H.rowView(B, 1, H.view(status()), status()).labels.up,
    { key: "move_up_label", values: { name: "Backup" } });
});

test("T1: a bar with a limit is a progressbar with values and spoken text; without one it is plain text", () => {
  const b = H.bar(31.4e9, 50e9, 5);
  assert.deepStrictEqual(b.progress, { min: 0, max: 100, now: 63, valueText: { key: "bar_aria", values: { used: "31.4", limit: "50.0" } } });
  assert.deepStrictEqual(H.barAttrs(b, "Total", "31.4 of 50.0 GB used"), { role: "progressbar", "aria-label": "Total",
    "aria-valuemin": 0, "aria-valuemax": 100, "aria-valuenow": 63, "aria-valuetext": "31.4 of 50.0 GB used" });
  assert.strictEqual(H.bar(60e9, 50e9, 5).progress.now, 100);
  assert.deepStrictEqual(H.bar(60e9, 50e9, 5).progress.valueText.values, { used: "60.0", limit: "50.0" });
  const none = H.bar(2.5e9, null, 5);
  assert.strictEqual(none.progress, null);
  assert.deepStrictEqual(none.text, { key: "bar_no_limit", values: { used: "2.5" } });
  assert.deepStrictEqual(H.barAttrs(none, "Total", ""), { "aria-hidden": "true" });
  const tree = render(ready());
  const bars = find(tree, (n) => n.data.staticClass === "esa-track");
  const roles = bars.map((n) => n.data.attrs.role || "none");
  assert.deepStrictEqual(roles, ["progressbar", "progressbar", "progressbar", "none", "progressbar", "none"]);
  assert.strictEqual(bars[0].data.attrs["aria-valuetext"], "12.3 of 50.0 GB used");
  assert.match(text(find(tree, (n) => n.data.staticClass === "esa-bar")[3]), /0\.0 GB, no limit/);
});

// A focusable stand-in: records which element got focus.
function fakeEl(name, log, over) { return Object.assign({ name, disabled: false, focus() { log.push(name); } }, over || {}); }

test("T3: Tab and Shift+Tab wrap inside a dialog; elsewhere the browser moves focus", () => {
  assert.strictEqual(H.trapIndex(3, 2, false), 0);
  assert.strictEqual(H.trapIndex(3, 0, true), 2);
  assert.strictEqual(H.trapIndex(3, 1, false), -1);
  assert.strictEqual(H.trapIndex(3, -1, false), 0);
  assert.strictEqual(H.trapIndex(3, -1, true), 2);
  assert.strictEqual(H.trapIndex(0, -1, false), -1);
  const log = [], els = ["a", "b", "c"].map((n) => fakeEl(n, log));
  const v = ready();
  v.$refs = { "esa-dlg-edit": { $el: { querySelector: () => ({ querySelectorAll: (q) => { assert.strictEqual(q, H.FOCUSABLE); return els; } }) } } };
  global.document = { activeElement: els[2] };
  let prevented = 0;
  v.dialogKey({ key: "Tab", shiftKey: false, preventDefault: () => prevented++ }, "edit");
  global.document = { activeElement: els[1] };
  v.dialogKey({ key: "Tab", shiftKey: false, preventDefault: () => prevented++ }, "edit");
  v.dialogKey({ key: "Escape", preventDefault: () => prevented++ }, "edit");
  delete global.document;
  assert.deepStrictEqual(log, ["a"]);
  assert.strictEqual(prevented, 1);
  const dlg = find(render(v), (n) => n.tag === "el-dialog");
  assert.deepStrictEqual(dlg.map((n) => n.data.ref), ["esa-dlg-edit", "esa-dlg-usage", "esa-dlg-confirm", "esa-dlg-remove"]);
  assert.ok(dlg.every((n) => typeof n.data.nativeOn.keydown === "function"));
});

test("T3: opening focuses the first field; closing returns focus to the opener by ICCID, even after a reorder", () => {
  const log = [], ticks = [];
  const v = ready();
  v.$nextTick = (fn) => ticks.push(fn);
  const run = () => { while (ticks.length) ticks.shift()(); };
  global.document = { getElementById: (id) => fakeEl("#" + id, log) };
  v.openEdit(C);
  v.onDialog(v.dialog, null);
  run();
  assert.deepStrictEqual(log, ["#esa-total"]);
  v.accept(status({ profiles: [2, 0, 1].map((i) => status().profiles[i]) }));
  const tree = render(v);
  assert.ok(find(tree, (n) => (n.data.attrs || {}).role === "menuitem" && n.data.attrs["aria-label"] === "Edit Spare").length);
  const more = find(tree, (n) => n.tag === "button" && n.data.attrs["aria-label"] === "Actions for Spare")[0];
  assert.strictEqual(more.data.ref, H.rowRefs(C).actions);
  assert.ok(!find(tree, (n) => n.data.attrs && n.data.attrs.id).some((n) => /\d{12,}/.test(n.data.attrs.id)));
  v.$refs = { [H.rowRefs(C).actions]: { $el: fakeEl("edit C", log) }, [H.rowRefs(A).actions]: { $el: fakeEl("edit A", log) } };
  const prev = v.dialog;
  v.closeDialog();
  v.onDialog(null, prev);
  run();
  assert.deepStrictEqual(log, ["#esa-total", "edit C"]);
  v.openUsage(A);
  v.onDialog(v.dialog, null);
  run();
  assert.strictEqual(log[2], "#esa-used-total");
  v.$refs = { [H.rowRefs(A).actions]: { $el: fakeEl("usage A", log, { disabled: true }) }, "esa-h-profiles": fakeEl("heading", log) };
  v.onDialog(null, v.dialog);
  run();
  assert.strictEqual(log[3], "heading");
  delete global.document;
  v.dialog = null;
  v.openEdit(B);
  v.form.next_reset = "2027-01-15";
  v.saveEdit();
  assert.strictEqual(v.dialog.kind, "confirm");
  assert.strictEqual(v.opener, H.rowRefs(B).actions, "the question keeps the row's ⋯ trigger as the opener");
});

test("T3: help texts are tied to their fields; units are in the labels", () => {
  const v = ready();
  v.openEdit(A);
  let tree = render(v);
  assert.match(text(find(tree, (n) => n.tag === "label" && n.data.attrs.for === "esa-total")), /\(GB\)/);
  v.closeDialog();
  v.openUsage(A);
  tree = render(v);
  for (const inp of find(tree, (n) => n.tag === "el-input")) {
    assert.strictEqual(inp.data.attrs["aria-describedby"], "esa-usage-now esa-usage-note");
    assert.match(text(find(tree, (n) => n.tag === "label" && n.data.attrs.for === inp.data.attrs.id)), /\(GB\)/);
  }
});

test("T4: a field error is text under its field, tied by aria-describedby and aria-invalid", () => {
  assert.deepStrictEqual(H.fieldAria("x", null), { "aria-invalid": "false" });
  assert.deepStrictEqual(H.fieldAria("x", "err_gb", ["h"]), { "aria-invalid": "true", "aria-describedby": "x-err h" });
  const v = ready();
  v.openEdit(A);
  v.form.roaming_gb = "60";
  v.form.next_reset = "2027-02-30";
  v.saveEdit();
  assert.strictEqual(v.calls.length, 0);
  const tree = render(v);
  const roam = find(tree, (n) => n.tag === "el-input" && n.data.attrs.id === "esa-roaming")[0];
  assert.strictEqual(roam.data.attrs["aria-invalid"], "true");
  assert.strictEqual(roam.data.attrs["aria-describedby"], "esa-roaming-err");
  assert.strictEqual(text(find(tree, (n) => n.data.attrs && n.data.attrs.id === "esa-roaming-err")),
    "The roaming part cannot be more than the total.");
  assert.strictEqual(find(tree, (n) => n.data.attrs && n.data.attrs.id === "esa-reset")[0].data.attrs["aria-describedby"],
    "esa-reset-err");
  assert.strictEqual(find(tree, (n) => n.data.attrs && n.data.attrs.id === "esa-total")[0].data.attrs["aria-invalid"], "false");
  const summary = find(tree, (n) => n.data.attrs && n.data.attrs.role === "alert" && n.data.staticClass === "esa-dialog-tips");
  assert.strictEqual(summary.length, 1);
  assert.match(text(summary), /roaming part.*real date/);
  v.closeDialog();
  v.openUsage(A);
  v.applyUsage();
  const u = render(v);
  assert.strictEqual(find(u, (n) => n.data.attrs && n.data.attrs.id === "esa-used-total")[0].data.attrs["aria-describedby"],
    "esa-used-total-err esa-usage-now esa-usage-note");
  assert.match(text(find(u, (n) => n.data.attrs && n.data.attrs.id === "esa-used-total-err")), /Type the used total/);
});

test("T4: a refusal is said once by the stock message; a dialog keeps it on screen with no second live alert until the next attempt or close", async () => {
  assert.strictEqual(H.refusal({ ok: true }, "use"), null);
  assert.deepStrictEqual(H.refusal({ ok: false, errors: ["a", "b"] }, "use"), { where: "use", errors: ["a", "b"], fields: {} });
  assert.deepStrictEqual(H.refusal(null, "usage"), { where: "usage", errors: [], fields: {} });
  const above = "profile 2.roaming_gb: '30' is above total_gb '10': a roaming cap cannot be more than the total";
  const date = "profile 1: the reset date is not a valid YYYY-MM-DD date", rep = "profile 1: repeat must be monthly, 30d or none";
  // Editing B (stored position 2, the request's only row): V6 matches by the contract's numbering, so the scope is given.
  assert.deepStrictEqual(H.refusal({ ok: false, errors: [above, date, rep, "the config could not be saved"] }, "edit", { iccid: B, order: [A, B, C], rows: [B] }),
    { where: "edit", errors: ["the config could not be saved"], fields: { roaming_gb: above, next_reset: date, repeat: rep } });
  const v = ready({ replies: { set_usage: () => Promise.resolve({ ok: false, errors: ["used total must be a number from 0 to 1000000"] }) } });
  v.openUsage(A);
  v.form.total_gb = "3";
  await v.applyUsage();
  assert.ok(v.dialog);
  const dlg = find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0];
  assert.match(text(dlg), /Not saved\. used total must be a number/);
  assert.strictEqual(find(dlg, (n) => n.data.attrs && n.data.attrs.role === "alert").length, 0, "no second live alert");
  assert.deepStrictEqual(v.messages, [["error", "Not saved. used total must be a number from 0 to 1000000"]]);
  v.closeDialog();
  assert.strictEqual(v.refused, null);
});

// Nodes with their ancestors, to see whether a node sits inside a live region.
function withAncestors(n, fn, up) {
  up = up || [];
  if (Array.isArray(n)) return n.forEach((c) => withAncestors(c, fn, up));
  if (n && typeof n === "object") { fn(n, up); withAncestors(n.children, fn, up.concat([n])); }
}
const isLive = (n) => { const a = (n.data && n.data.attrs) || {}; return !!a["aria-live"] || ["status", "alert", "log"].includes(a.role); };

test("T5: one polite live region; the once-a-second counter is outside every live region and never writes to it", () => {
  let ms = 1000000;
  const v = vm({ loading: false });
  v.clock = () => ms;
  v.accept(status({ state_age_s: 0 }));
  const tree = render(v);
  const live = find(tree, (n) => (n.data.attrs || {})["aria-live"]);
  assert.strictEqual(live.length, 1);
  assert.strictEqual(live[0].data.attrs["aria-live"], "polite");
  let freshInLive = null;
  withAncestors(tree, (n, up) => { if (n.data.staticClass === "esa-fresh") freshInLive = isLive(n) || up.some(isLive); });
  assert.strictEqual(freshInLive, false);
  const before = v.announce;
  for (let i = 0; i < 85; i++) { ms += 1000; v.tick(); }
  assert.match(text(render(v)), /Updated 1 min ago/);
  assert.strictEqual(v.announce, before);
  for (const st of [vm({ loading: true }), (() => { const f = vm({ loading: false }); f.accept({ ok: false }); return f; })()]) {
    assert.strictEqual(find(render(st), (n) => (n.data.attrs || {})["aria-live"]).length, 1);
  }
});

test("T5: announcements for stale and back, a switch and a move; none on first load; a switch that applies is not announced", async () => {
  assert.strictEqual(H.announcement(null, H.watchState(status(), 0, false)), null);
  const ok = H.watchState(status(), 0, false);
  assert.deepStrictEqual(ok, { active: A, name: "Travel EU", fresh: "ok", stale: false });
  assert.deepStrictEqual(H.announcement(ok, H.watchState(status(), 95, false)), { key: "fresh_stopped" });
  assert.deepStrictEqual(H.announcement(H.watchState(status(), 95, false), ok), { key: "announce_back" });
  assert.deepStrictEqual(H.announcement(ok, H.watchState(status({ active_iccid: B }), 0, false)),
    { key: "announce_switched", values: { name: "Backup" } });
  assert.deepStrictEqual(H.announcement(ok, H.watchState(status(), 0, true)), { key: "stale" });
  assert.strictEqual(H.announcement(ok, H.watchState(status(), 30, false)), null);
  let ms = 1000000;
  const v = vm({ loading: false, replies: { set_config: () => Promise.resolve({ ok: true }),
    get_status: () => Promise.resolve(status({ active_iccid: B })) } });
  v.clock = () => ms;
  v.accept(status());
  assert.strictEqual(v.announce, "");
  ms += 95000;
  v.tick();
  assert.strictEqual(v.announce, "Not updating: the service may be stopped");
  v.accept(status({ active_iccid: B }));
  assert.strictEqual(v.announce, "Now using Backup.");
  v.accept({ ok: false });
  v.accept("x");
  assert.match(v.announce, /did not answer/);
  v.accept(status({ active_iccid: B }));
  assert.strictEqual(v.announce, "Updating again.");
  v.startOrder();
  v.moveRow(A, "down");
  v.moveRow(A, "down");
  assert.strictEqual(v.announce, "Travel EU moved to position 3 of 3.");
  v.cancelOrder();
  const before = v.announce;
  await v.setEnabled(C, true);
  assert.strictEqual(v.calls[0][0], "set_config");
  assert.strictEqual(v.announce, before, "the switch's own state is the feedback");
  assert.deepStrictEqual(v.messages, [], "no Saved message for a switch");
});

test("T6: the stock GlDropdown is keyboard operable from outside: named trigger, menu roles, arrows, Escape, focus return", () => {
  assert.strictEqual(H.menuIndex(2, 1, "ArrowDown"), 0);
  assert.strictEqual(H.menuIndex(2, 0, "ArrowUp"), 1);
  assert.strictEqual(H.menuIndex(3, 1, "Home"), 0);
  assert.strictEqual(H.menuIndex(3, 1, "End"), 2);
  assert.strictEqual(H.menuIndex(3, 1, "x"), -1);
  const log = [], ticks = [];
  const v = ready();
  v.$nextTick = (fn) => ticks.push(fn);
  const run = () => { while (ticks.length) ticks.shift()(); };
  let tree = render(v);
  const dd = find(tree, (n) => n.tag === "GlDropdown")[1];
  const trigger = find(dd, (n) => n.tag === "button")[0];
  assert.strictEqual(trigger.data.slot, "label");
  assert.strictEqual(trigger.data.attrs["aria-haspopup"], "menu");
  assert.strictEqual(trigger.data.attrs["aria-expanded"], "false");
  assert.strictEqual(find(dd, (n) => (n.data.attrs || {}).role === "menu")[0].data.attrs["aria-label"], "Actions for Backup");
  const items = find(dd, (n) => (n.data.attrs || {}).role === "menuitem");
  assert.deepStrictEqual(items.map((n) => [text(n), n.data.attrs.tabindex, n.data.attrs["aria-disabled"]]),
    [["Edit", -1, "false"], ["Set usage", -1, "false"], ["Remove from list", -1, "false"]]);
  // M1 (owner request) adds the third item, Remove from list; the first two are unchanged.
  assert.deepStrictEqual(items.map((n) => n.data.attrs["aria-label"]), ["Edit Backup", "Set usage for Backup", "Remove Backup from the list"]);
  const calls = [];
  let clicked = 0;
  v.$refs = { ["esa-dd-" + B]: { doShow: () => calls.push("show"), doClose: () => calls.push("close"), $el: { contains: () => false } },
    ["esa-mi-" + B + "-0"]: fakeEl("up", log, { click: () => clicked++ }), ["esa-mi-" + B + "-1"]: fakeEl("down", log),
    ["esa-mi-" + B + "-2"]: fakeEl("remove", log),
    [H.rowRefs(B).actions]: fakeEl("trigger", log), ["esa-menu-" + B]: { contains: (x) => x && (x.name === "up" || x.name === "down" || x.name === "remove") } };
  const key = (k) => ({ key: k, preventDefault() { this.prevented = true; } });
  trigger.data.on.keydown(key("ArrowDown"));
  assert.deepStrictEqual(calls, ["show"]);
  find(tree, (n) => n.tag === "GlDropdown")[1].data.on.show();
  run();
  assert.strictEqual(v.menuFor, B);
  assert.strictEqual(find(find(render(v), (n) => n.tag === "GlDropdown")[1], (n) => n.tag === "button")[0].data.attrs["aria-expanded"], "true");
  assert.deepStrictEqual(log, ["up"]);
  items[0].data.on.keydown(key("ArrowDown"));
  items[1].data.on.keydown(key("ArrowDown"));
  items[2].data.on.keydown(key("ArrowDown"));
  assert.deepStrictEqual(log, ["up", "down", "remove", "up"]);
  items[0].data.on.keydown(key("Enter"));
  assert.strictEqual(clicked, 1);
  const esc = key("Escape");
  items[1].data.on.keydown(esc);
  assert.ok(esc.prevented);
  assert.deepStrictEqual(calls, ["show", "close"]);
  global.document = { activeElement: v.$refs["esa-mi-" + B + "-1"], body: {} };
  dd.data.on.close();
  run();
  assert.strictEqual(v.menuFor, null);
  assert.strictEqual(log[log.length - 1], "trigger");
  global.document = { activeElement: { name: "elsewhere" }, body: {} };
  dd.data.on.show();
  run();
  dd.data.on.close();
  run();
  delete global.document;
  assert.notStrictEqual(log[log.length - 1], "trigger");
});

test("T7: h1 then h2 headings in stock title slots; profiles and log are lists; log times carry datetime", () => {
  const tree = render(ready());
  const heads = find(tree, (n) => /^h[1-6]$/.test(n.tag)).map((n) => [n.tag, text(n)]);
  assert.deepStrictEqual(heads, [["h1", "eSIM Auto Switch"], ["h2", "Status"], ["h2", "Profiles, in switching order"],
    ["h2", "Profiles on the card not managed yet"], ["h2", "Switch log"]]);
  assert.strictEqual(find(tree, (n) => n.tag === "h1")[0].data.slot, "title");
  assert.ok(find(tree, (n) => n.tag === "h2" && n.data.slot !== "title").every((n) => /esa-sr/.test(n.data.staticClass)));
  const table = find(tree, (n) => n.tag === "table")[0];
  assert.strictEqual(table.data.attrs.role, "table");
  assert.strictEqual(table.data.attrs["aria-labelledby"], "esa-h-profiles");
  assert.strictEqual(find(tree, (n) => n.tag === "h2" && (n.data.attrs || {}).id === "esa-h-profiles").length, 1);
  const cols = find(table, (n) => n.tag === "th");
  // A header's name is its word (aria-labelledby), not its (i) button's name.
  const named = (n) => text(find(n, (x) => x.data.attrs && x.data.attrs.id === n.data.attrs["aria-labelledby"])).trim();
  assert.deepStrictEqual(cols.map((n) => [n.data.attrs.role, named(n)]), [["columnheader", "Position"], ["columnheader", "Profile"],
    ["columnheader", "State"], ["columnheader", "Usage"], ["columnheader", "Resets"], ["columnheader", "Last signal"],
    ["columnheader", "Use"], ["columnheader", "Actions"]]);
  const rows = find(table, (n) => n.data.staticClass === "esa-row");
  assert.deepStrictEqual(rows.map((n) => [n.tag, n.data.attrs.role, n.children.length]), [["tr", "row", 8], ["tr", "row", 8], ["tr", "row", 8]]);
  assert.ok(rows.every((r) => r.children.every((c) => c.tag === "td" && c.data.attrs.role === "cell")));
  assert.ok(find(table, (n) => n.data.staticClass === "esa-bars").every((n) => n.data.attrs["aria-hidden"] === "true"));
  const times = find(find(tree, (n) => n.data.staticClass === "esa-log"), (n) => n.tag === "time");
  assert.deepStrictEqual(times.map((n) => n.data.attrs.datetime), ["2027-01-15T07:00:41.000Z", "2027-01-15T07:00:00.000Z"]);
  assert.strictEqual(H.isoTime("x"), "");
  assert.strictEqual(find(tree, (n) => n.data.ref === "esa-h-profiles")[0].data.attrs.tabindex, -1);
});

test("T8: the page's own CSS adds no transition or animation outside a prefers-reduced-motion guard", () => {
  const css = (SOURCE.match(/var CSS = \[([\s\S]*?)\]\.join\(""\);/) || [])[1];
  assert.ok(css && css.includes(".esa-row"));
  const unguarded = css.replace(/@media[^{]*prefers-reduced-motion[^{]*\{[^}]*\}/g, "");
  assert.doesNotMatch(unguarded, /transition|animation|@keyframes/);
});

test("reorder: pure moves and ends; the focus helper keeps the pressed button or its counterpart", () => {
  assert.deepStrictEqual(H.moveTo([A, B, C], 0, 2), [B, C, A]);
  assert.deepStrictEqual(H.moveTo([A, B, C], 2, 0), [C, A, B]);
  assert.deepStrictEqual(H.moveTo([A, B, C], 0, 3), [A, B, C]);
  assert.deepStrictEqual(H.moveBy([A, B, C], A, -1), [A, B, C]);
  assert.deepStrictEqual(H.moveBy([A, B, C], C, 1), [A, B, C]);
  assert.deepStrictEqual(H.moveBy([A, B, C], B, 1), [A, C, B]);
  assert.strictEqual(H.focusAfterMove(2, 3, "up"), "up");
  assert.strictEqual(H.focusAfterMove(1, 3, "up"), "down");
  assert.strictEqual(H.focusAfterMove(3, 3, "down"), "up");
  assert.strictEqual(H.focusAfterMove(2, 3, "down"), "down");
});

test("reorder mode: Change order shows move buttons first in each row, hides the menu, takes Use out; Cancel and Done in the header", () => {
  const v = ready();
  let tree = render(v);
  const btn = () => find(render(v), (n) => n.data.ref === "esa-order")[0];
  assert.strictEqual(btn().data.slot, "header");
  assert.strictEqual(text(btn()), "Change order");
  assert.strictEqual(find(tree, (n) => n.data.staticClass === "esa-move-btn").length, 0);
  assert.ok(!/drag|Drag/.test(JSON.stringify(EN)) && !/GlDraggableSort|esa-handle/.test(SOURCE));
  btn().data.on.click();
  tree = render(v);
  const hdr = find(tree, (n) => n.data.staticClass === "esa-order-btns")[0];
  assert.strictEqual(hdr.data.slot, "header");
  assert.deepStrictEqual(find(hdr, (n) => n.tag === "gl-button").map(text), ["Cancel", "Done"]);
  const rows = find(tree, (n) => n.data.staticClass === "esa-row");
  const first = find(rows[0], (n) => n.data.staticClass === "esa-c-ord")[0].children[0].children[0];
  assert.strictEqual(first.data.staticClass, "esa-move");
  const moves = find(tree, (n) => n.data.staticClass === "esa-move-btn");
  assert.deepStrictEqual(moves.map((n) => [n.data.attrs["aria-label"], n.data.attrs.disabled]),
    [["Move Travel EU up", true], ["Move Travel EU down", false], ["Move Backup up", false], ["Move Backup down", false],
      ["Move Spare up", false], ["Move Spare down", true]]);
  assert.strictEqual(find(tree, (n) => n.tag === "GlDropdown").length, 0);
  for (const sw of find(rows, (n) => n.tag === "gl-switch")) assert.deepStrictEqual([sw.data.attrs.disabled, sw.data.attrs.tabindex], [true, -1]);
  const log = [];
  v.$refs = { [H.rowRefs(A).up]: fakeEl("A up", log), [H.rowRefs(A).down]: fakeEl("A down", log),
    [H.rowRefs(C).up]: fakeEl("C up", log), [H.rowRefs(C).down]: fakeEl("C down", log) };
  moves[1].data.on.click();
  assert.deepStrictEqual(v.work, [B, A, C]);
  assert.strictEqual(v.announce, "Travel EU moved to position 2 of 3.");
  assert.deepStrictEqual(log, ["A down"]);
  v.moveRow(A, "down");
  assert.deepStrictEqual(v.work, [B, C, A]);
  assert.deepStrictEqual(log, ["A down", "A up"]);
  v.moveRow(C, "up");
  v.moveRow(C, "up");
  assert.deepStrictEqual(v.work, [C, B, A]);
  assert.deepStrictEqual(log.slice(2), ["C down", "C down"]);
  assert.match(text(find(render(v), (n) => n.data.staticClass === "esa-sr")), /Spare moved to position 1 of 3/);
  assert.deepStrictEqual(v.calls, [], "moves stay local to the mode");
});

test("L4: narrow widths stack each row from a container query and the panel's 768 px breakpoint; header kept for readers", () => {
  const css = (SOURCE.match(/var CSS = \[([\s\S]*?)\]\.join\(""\);/) || [])[1];
  assert.ok(/"@container esa-profiles \(max-width:760px\)\{" \+ STACK/.test(css));
  assert.ok(/"@media screen and \(max-width:768px\)\{" \+ STACK/.test(css));
  const stack = (SOURCE.match(/var STACK = \[([\s\S]*?)\]\.map/) || [])[1];
  assert.match(stack, /\.esa-table thead\{position:absolute;width:1px;height:1px;margin:-1px;padding:0;overflow:hidden;clip:rect/);
  assert.doesNotMatch(stack, /thead\{display:none/);
  assert.match(stack.replace(/" \+\s+"/g, ""), /grid-template-areas:'ord name on' 'ord state state' 'ord use use' 'ord reset act' 'ord sig act'/);
  assert.match(css, /\.esa-more-btn\{[^}]*width:40px;height:40px/);
  assert.match(css, /\.esa-move\{display:flex;flex-direction:column;gap:6px/);
  assert.match(css, /\.esa-move-btn\{[^}]*width:24px;height:18px/, "24 px wide, 18 px tall, 6 px apart: 24 px circles do not overlap");
  assert.match(stack, /"\.esa-move\{gap:0\}", "\.esa-move-btn\{width:40px;height:40px\}"/, "40 px targets when stacked");
  assert.match(css, /\.esa-pos\{width:24px;height:24px;border-radius:50%;background:" \+ WASH\(9, "var\(--background-card\)"\)/);
  assert.match(css, /\.esa-order-btn\{[^}]*height:40px/);
  assert.match(css, /\.esa-more-btn\{[^}]*border:0;/);
  assert.match(css, /\.esa-more-btn:focus-visible\{outline:2px solid/);
  assert.match(css, /\.esa-table-wrap\{container-type:inline-size;container-name:esa-profiles\}/);
});

test("L1: Change order shows only with two or more rows; each state is a dot and a word; signal bars light by level", () => {
  const one = vm({ loading: false });
  one.accept(status({ profiles: [status().profiles[0]] }));
  assert.strictEqual(find(render(one), (n) => n.data.ref === "esa-order").length, 0);
  const tree = render(ready());
  const states = find(tree, (n) => n.data.staticClass === "esa-state").map((n) => [n.data.class, text(n)]);
  assert.deepStrictEqual(states, [["is-success", "In use"], ["is-warning", "Skipped until " + hm(1800001800)], ["is-plain", "Off"]]);
  const bars = find(tree, (n) => n.data.staticClass === "esa-bars").map((n) => n.data.class);
  assert.deepStrictEqual(bars, ["is-3", "is-0", "is-0"]);
  assert.deepStrictEqual(find(tree, (n) => n.data.staticClass === "esa-sig").map((n) => n.data.class), ["is-success"]);
  assert.match(SOURCE, /\.esa-state\.is-success\{color:" \+ INK\("success"\)/);
});

test("focus rings: the page's own CSS styles keyboard focus with :focus-visible, never a ring on bare :focus", () => {
  const css = (SOURCE.match(/var CSS = \[([\s\S]*?)\]\.join\(""\);/) || [])[1];
  const rules = css.match(/[^"{}]*:focus[^{"]*\{[^}]*\}/g) || [];
  assert.ok(rules.length >= 4);
  for (const r of rules) {
    const bare = /:focus(?![-\w(])/.test(r.split("{")[0]);
    if (bare) assert.match(r, /\{outline:0\}$/, "bare :focus may only remove the ring: " + r);
  }
  assert.match(css, /\.esa-more-btn:focus-visible\{outline:2px solid/);
  assert.match(css, /\.esa-move-btn:focus-visible \.esa-move-ico\{outline:2px solid/);
  assert.match(css, /\.esa-menuitem:focus-visible\{outline:2px solid/);
  assert.match(css, /\.gl-btn:focus-visible\{outline:2px solid/, "stock gl-button has no ring of its own");
  assert.match(css, /\.esa-tip:focus-visible\{outline:2px solid/);
  assert.match(css, /\.esa-foot-link:focus-visible\{outline:2px solid/);
});

// The status's home_mcc is the effective value (config or learned): sending it back would pin a learned code as a
// config override. The page shows it read-only and never sends home_mcc.
test("P1 home: the Edit dialog shows the home network read-only and no save payload has home_mcc, in every source case", () => {
  const UK = { iso: "GB", name: "United Kingdom" };
  const cases = [
    { over: { home_mcc: "234", home_source: "learned", home_country: UK }, line: "Home network: United Kingdom",
      note: "Read from the eSIM card. Data used on networks in other countries counts as roaming." },
    { over: { home_mcc: "234", home_source: "config", home_country: UK }, line: "Home network: United Kingdom",
      note: "Set in the config file." },
    { over: { home_mcc: "214", home_source: "config", home_country: undefined }, line: "Home network: country code 214",
      note: "Set in the config file." },
    { over: { home_mcc: "999", home_source: "learned", home_country: undefined }, line: "Home network: country code 999",
      note: "Read from the eSIM card. Data used on networks in other countries counts as roaming." },
    { over: { home_mcc: undefined, home_source: "unknown", home_country: undefined }, line: "Home network: not known yet",
      note: "Read from the eSIM card the first time this profile is active." }
  ];
  for (const c of cases) {
    const s = status();
    Object.assign(s.profiles[0], c.over);
    const v = vm({ loading: false });
    v.accept(s);
    v.openEdit(A);
    const dlg = find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0];
    assert.strictEqual(text(find(dlg, (n) => n.data.staticClass === "esa-home-line")).replace(/\s+/g, " "), c.line);
    assert.strictEqual(text(find(dlg, (n) => n.data.staticClass === "esa-home-note")), c.note);
    assert.strictEqual(find(dlg, (n) => n.tag === "gl-number-input" || (n.data.attrs || {}).id === "esa-mcc").length, 0);
    assert.ok(!/\p{Regional_Indicator}/u.test(text(dlg)), "no flags");
    assert.strictEqual(Object.prototype.hasOwnProperty.call(v.form, "home_mcc"), false);
    v.form.total_gb = "75";
    v.form.home_mcc = "310"; // even a stray form value is never sent
    assert.deepStrictEqual(H.reqEdit(s.profiles[0], v.dialog.opened, v.form), { partial: true, profiles: [{ iccid: A, total_gb: 75 }] },
      JSON.stringify(c.over));
  }
  assert.deepStrictEqual(H.homeView(undefined), { known: false, name: null, mcc: "", note: "home_note_unknown" });
});

test("P2 header: the state line names the serving network's country when roaming, and falls back without one", () => {
  const ES = { iso: "ES", name: "Spain" };
  const head = (over) => {
    const v = vm({ loading: false });
    v.accept(status(over));
    return text(find(render(v), (n) => n.data.staticClass === "esa-head-now"));
  };
  assert.match(head({ roaming: true, network_mcc: "214", network_country: ES }), /Using Travel EU · roaming in Spain/);
  assert.match(head({ roaming: false, network_mcc: "234", network_country: { iso: "GB", name: "United Kingdom" } }),
    /Using Travel EU · at home/);
  assert.doesNotMatch(head({ roaming: false, network_country: ES }), /Spain/);
  const plain = head({ roaming: true, network_mcc: "999" });
  assert.match(plain, /Using Travel EU · roaming(?! in)/);
  assert.deepStrictEqual(H.usingLine("X", true, { iso: "ES" }), { key: "now_using_roaming", values: { name: "X" } });
  assert.deepStrictEqual(H.usingLine("X", true, ES), { key: "now_using_roaming_in", values: { name: "X", country: "Spain" } });
  assert.deepStrictEqual(H.usingLine("X", false, ES), { key: "now_using_home", values: { name: "X" } });
});

const tipsOf = (tree) => find(tree, (n) => n.tag === "th").map((th) => ({ th, tt: find(th, (n) => n.tag === "el-tooltip")[0],
  btn: find(th, (n) => n.tag === "button")[0] }));

test("P3 tips: State, Usage, Resets, Last signal and Use headers carry a named (i) button in the stock el-tooltip", () => {
  const tree = render(ready());
  const got = tipsOf(tree).filter((x) => x.tt).map((x) => [x.btn.data.attrs["aria-label"], x.tt.data.attrs.content]);
  const E = EN.esim_autoswitch;
  assert.deepStrictEqual(got, [["About State", E.tip_state], ["About Usage", E.tip_use], ["About Resets", E.tip_reset],
    ["About Last signal", E.tip_sig], ["About Use", E.tip_on]]);
  for (const { th, btn } of tipsOf(tree)) {
    if (!btn) continue;
    assert.strictEqual(btn.data.attrs.type, "button");
    assert.strictEqual(btn.data.attrs.tabindex, undefined, "keyboard reachable: no tabindex -1 as on the stock icon");
    assert.strictEqual(find(th, (n) => n.tag === "el-tooltip")[0].data.attrs.tabindex, 0, "el-tooltip writes its tabindex prop");
    assert.ok(find(btn, (n) => n.data.staticClass === "iconfont icon-info" && n.data.attrs["aria-hidden"] === "true").length);
    // aria-describedby points at an always-present text with the tooltip's words.
    const target = find(tree, (n) => n.data.attrs && n.data.attrs.id === btn.data.attrs["aria-describedby"]);
    assert.strictEqual(target.length, 1);
    assert.strictEqual(text(target), find(th, (n) => n.tag === "el-tooltip")[0].data.attrs.content);
  }
  for (const c of ["Position", "Profile", "Actions"]) {
    const x = tipsOf(tree).find((y) => text(y.th).includes(c));
    assert.strictEqual(x.tt, undefined, c + " has no tip");
  }
});

test("P3 tips: the wording uses the page's own words for states and roaming", () => {
  const E = EN.esim_autoswitch;
  for (const k of ["state_active", "state_ready", "state_exhausted", "state_roaming_capped", "state_roaming_saved", "state_cooldown_plain",
    "state_disabled", "state_not_on_card"]) assert.ok(E.tip_state.includes(E[k]), k);
  assert.ok(E.tip_use.includes(E.roaming_used));
  assert.ok(E.tip_on.startsWith(E.state_disabled));
});

test("P3 tips: Escape closes an open tip; el-tooltip's aria-describedby is pointed back at the page's own text", () => {
  const v = ready();
  const calls = [];
  const tip = (open) => ({ showPopper: open, setExpectedState: (x) => calls.push(["expect", x]),
    handleClosePopper: () => calls.push(["close"]) });
  v.$refs = { "esa-tt-state": tip(true), "esa-tt-use": tip(false) };
  v.onDocKey({ key: "Enter" });
  assert.deepStrictEqual(calls, []);
  v.onDocKey({ key: "Escape" });
  assert.deepStrictEqual(calls, [["expect", false], ["close"]], "only the open tip closes");
  const attrs = { "data-esa-tip": "sig", "aria-describedby": "el-tooltip-1234" };
  const btn = { getAttribute: (k) => attrs[k], setAttribute: (k, x) => { attrs[k] = x; } };
  v.$el = { querySelectorAll: (sel) => (sel === "[data-esa-tip]" ? [btn] : []) };
  v.pointTips();
  assert.strictEqual(attrs["aria-describedby"], "esa-tip-sig");
  assert.strictEqual(typeof component.mounted, "function");
  assert.strictEqual(typeof component.updated, "function");
});

test("P3 header: the column headers use the stock table's values (14px, bold, --text-subtitle, divider)", () => {
  const rule = /"\.esa-table th\{([^}]*)\}/.exec(SOURCE.replace(/" \+\s*"/g, ""));
  assert.ok(rule, "th rule");
  for (const d of ["font-size:14px", "font-weight:700", "color:var(--text-subtitle)", "text-transform:none",
    // Flipped by the G7 ruling (body cells take the stock 12px 0 + 5px): the header's sides follow them to the stock
    // .cell's 5px so the text still lines up (was 22px 10px, matched to the old 10px body cells).
    "border-bottom:1px solid var(--divider)", "padding:22px 5px"]) assert.ok(rule[1].includes(d), d);
});

test("P3 phone: stacked rows show the same explanations in the stock GlCollapse; the clipped header's buttons take no focus", () => {
  const v = ready();
  let tree = render(v);
  const col = find(tree, (n) => n.tag === "GlCollapse")[0];
  const btn = find(col, (n) => n.tag === "button")[0];
  assert.strictEqual(btn.data.slot, "title");
  assert.strictEqual(btn.data.attrs["aria-expanded"], "false");
  assert.strictEqual(text(btn), "What the columns mean");
  const E = EN.esim_autoswitch;
  const items = find(col, (n) => n.tag === "li").map((li) => text(li).replace(/\s+/g, " ").trim());
  assert.deepStrictEqual(items, ["State " + E.tip_state, "Usage " + E.tip_use, "Resets " + E.tip_reset,
    "Last signal " + E.tip_sig, "Use " + E.tip_on]);
  col.data.on.input(["cols"]);
  assert.strictEqual(v.colsOpen, true);
  tree = render(v);
  assert.strictEqual(find(find(tree, (n) => n.tag === "GlCollapse")[0], (n) => n.tag === "button")[0].data.attrs["aria-expanded"], "true");
  col.data.on.input([]);
  assert.strictEqual(v.colsOpen, false);
  const css = SOURCE.replace(/" \+\s*"/g, "");
  assert.match(css, /\.esa-cols-help\{display:none/);
  assert.match(css, /\.esa-table thead \.esa-tip\{display:none\}", "\.esa-cols-help\{display:block\}"/);
});

test("P4: at phone width the dialog fields sit under their labels (a stock rule's 10 px margin is cancelled)", () => {
  const narrow = /@media screen and \(max-width:480px\)\{(.*?)"\s*\]/s.exec(SOURCE)[1];
  assert.match(narrow, /\.esa-form>li>div\{width:100%;max-width:none;margin-left:0\}/);
});

test("P5 footer: name, licence and three links, exact plain URLs, new tab with rel and a spoken new-tab hint", () => {
  const tree = render(ready());
  const foot = find(tree, (n) => n.data.staticClass === "esa-foot")[0];
  assert.ok(foot, "footer");
  const links = find(foot, (n) => n.tag === "a");
  assert.deepStrictEqual(links.map((a) => [text(a.children[0]), a.data.attrs.href]), [
    ["Report a problem", "https://github.com/designorant/gl-esim-autoswitch/issues/new/choose"],
    ["Source code", "https://github.com/designorant/gl-esim-autoswitch"],
    ["Sponsor", "https://github.com/sponsors/designorant"]]);
  for (const a of links) {
    assert.doesNotMatch(a.data.attrs.href, /[?#]/, "no query string or fragment");
    assert.strictEqual(a.data.attrs.target, "_blank");
    assert.strictEqual(a.data.attrs.rel, "noopener noreferrer");
    assert.match(a.data.staticClass, /\bdocs-link\b/, "stock link class");
    assert.strictEqual(text(find(a, (n) => n.data.staticClass === "esa-sr")).trim(), "(opens in a new tab)");
  }
  const words = text(foot).replace(/\s+/g, " ");
  assert.match(words, /^gl-esim-autoswitch · Open source \(MIT\) · Report a problem/);
  assert.doesNotMatch(words, /\d{4}/, "no router data, no invented version");
  // The last thing before the dialogs: under the switch log card.
  const kids = tree.children;
  assert.strictEqual(kids.indexOf(foot), kids.findIndex((n) => n && n.tag === "el-dialog") - 1);
});

test("P4 keyboard: the last-signal tooltip stays in the Tab order (el-tooltip gets tabindex 0) and its figure is in text", () => {
  const tree = render(ready());
  const tips = find(tree, (n) => n.tag === "el-tooltip" && find(n, (x) => x.data.staticClass === "esa-sig").length);
  assert.ok(tips.length >= 1);
  for (const tt of tips) {
    assert.strictEqual(tt.data.attrs.tabindex, 0);
    assert.strictEqual(text(find(tt, (x) => x.data.staticClass === "esa-sr")).trim(), tt.data.attrs.content);
  }
});

// ---- G1: save safety ----

function withProfile(iccid, over) {
  return status({ profiles: status().profiles.map((p) => p.iccid === iccid ? Object.assign({}, p, over) : p) });
}

test("G2: 'Of which Roaming' is capitalised exactly so in the bar, its column help and both dialogs", () => {
  const E = EN.esim_autoswitch;
  for (const k of ["roaming_used", "tip_use", "f_roaming", "f_used_roaming"]) assert.ok(E[k].includes("Of which Roaming"), k);
  assert.doesNotMatch(JSON.stringify(EN), /[Oo]f which roaming/);
  const v = ready();
  assert.match(text(render(v)), /Of which Roaming/);
  const bars = find(render(v), (n) => n.data.attrs && n.data.attrs.role === "progressbar").map((n) => n.data.attrs["aria-label"]);
  assert.ok(bars.includes("Of which Roaming"));
});

// ---- G3: setup-profile (seed) states in the header ----

const SEED = "89000000000000000055";
function seedStatus(seed, over) {
  return status(Object.assign({ active_iccid: SEED, active_kind: "seed", active_label: "Setup", roaming: false,
    unconfigured: [{ iccid: D, name: "New plan" }, { iccid: SEED, name: "Setup", is_seed: true }],
    seed: Object.assign({ leave_seed: true, recovery_used: false }, seed) }, over || {}));
}
function headNow(v) { return text(find(render(v), (n) => n.data.staticClass === "esa-head-now")); }
function readyWith(s, over) { const v = vm(Object.assign({ loading: false }, over)); v.accept(s); return v; }

test("G3 seed, recovery off: the setup-profile line, 'Automatic recovery is off.' and the quiet hint", () => {
  const s = headNow(readyWith(seedStatus({ leave_seed: false })));
  assert.match(s, /The card is on its Seed Profile \(Setup\)\. No data plan is active\./);
  assert.match(s, /Automatic recovery is off\./);
  assert.match(s, /To switch now, enable a profile in eSIM Management\./);
  assert.doesNotMatch(s, /Rearm|Switching to/);
});

test("G3 seed, countdown: minutes on the router's clock, counting down locally, 'shortly' under a minute, never negative", () => {
  let ms = 5000000;
  const v = readyWith(seedStatus({ dead_since: 1799999700, switch_at: 1800000300, target_name: "Travel EU" }), {});
  v.clock = () => ms;
  v.accept(seedStatus({ dead_since: 1799999700, switch_at: 1800000300, target_name: "Travel EU" }));
  assert.match(headNow(v), /No mobile connection\. Switching to Travel EU in about 5 min\./);
  ms += 150000; v.tick();
  assert.match(headNow(v), /in about 3 min\./);
  ms += 120000; v.tick();
  assert.match(headNow(v), /Switching to Travel EU shortly\./);
  ms += 600000; v.tick();
  assert.match(headNow(v), /shortly\./);
  assert.doesNotMatch(headNow(v), /-\d/);
  assert.deepStrictEqual(H.countdown({ now: 100, seed: { switch_at: 100 + 3600 } }, 0), { key: "seed_countdown", n: 60 });
  assert.deepStrictEqual(H.countdown({ now: 100, seed: { switch_at: 50 } }, 0), { key: "seed_countdown_soon", n: 0 });
});

test("G3 seed, waiting: no countdown before the timer runs", () => {
  const s = headNow(readyWith(seedStatus({})));
  assert.match(s, /Waiting for several minutes without a mobile connection before switching\./);
  assert.match(s, /enable a profile in eSIM Management/);
});

test("G3 seed, stuck: a warning line and a stock Rearm button that sends attempt_id, shows the result, and is disabled while pending", async () => {
  let resolve;
  const stuck = seedStatus({ recovery_used: true, attempt_id: "1765087405.1" });
  const v = readyWith(stuck, { replies: { rearm_seed: () => new Promise((r) => { resolve = r; }), get_status: () => Promise.resolve(stuck) } });
  const tree = render(v);
  const line = find(tree, (n) => n.data.staticClass === "esa-seed-line")[0];
  assert.strictEqual(text(line), "The card went back to its Seed Profile after a recovery attempt. Automatic recovery is stopped.");
  assert.strictEqual(line.data.class, "is-warning");
  const btn = find(tree, (n) => n.tag === "gl-button" && text(n) === "Rearm")[0];
  assert.ok(btn && !btn.data.attrs.disabled);
  btn.data.on.click();
  assert.strictEqual(v.rearming, true);
  assert.strictEqual(find(render(v), (n) => n.tag === "gl-button" && text(n) === "Rearm")[0].data.attrs.disabled, true);
  btn.data.on.click();
  await new Promise((r) => setImmediate(r));
  assert.deepStrictEqual(v.calls[0], ["rearm_seed", { attempt_id: "1765087405.1" }]);
  assert.strictEqual(v.calls.filter((c) => c[0] === "rearm_seed").length, 1, "a second press while pending sends nothing");
  resolve({ ok: false, errors: ["a rearm request is already waiting; it is applied within one check"] });
  for (let i = 0; i < 5; i++) await new Promise((r) => setImmediate(r));
  assert.strictEqual(v.rearming, false);
  const alert = find(render(v), (n) => /esa-rearm-tips/.test(n.data.staticClass || "") && /Not rearmed\./.test(text(n)));
  assert.strictEqual(alert.length, 1);
  assert.match(text(alert[0]), /already waiting/);
  const ok = readyWith(stuck, { replies: { rearm_seed: () => Promise.resolve({ ok: true }),
    get_status: () => Promise.resolve(stuck) } });
  await ok.rearm("1765087405.1");
  assert.deepStrictEqual(ok.calls[0], ["rearm_seed", { attempt_id: "1765087405.1" }]);
  assert.deepStrictEqual(ok.messages[0], ["success", "Rearmed. The service allows one more attempt within a minute."]);
  const failed = readyWith(stuck, { replies: { rearm_seed: () => Promise.reject(new Error("net")), get_status: () => Promise.resolve(stuck) } });
  await failed.rearm("1765087405.1");
  assert.strictEqual(failed.rearming, false);
});

test("K1 rearm: attempt_id goes through as the status's own string; a missing or non-string id disables Rearm with a hint and sends nothing", async () => {
  const rearmBtn = (v) => find(render(v), (n) => n.tag === "gl-button" && text(n) === "Rearm")[0];
  const good = readyWith(seedStatus({ recovery_used: true, attempt_id: "1800000000.1" }));
  assert.ok(!rearmBtn(good).data.attrs.disabled);
  assert.doesNotMatch(headNow(good), /Reload to try again\./);
  rearmBtn(good).data.on.click();
  await new Promise((r) => setImmediate(r));
  assert.deepStrictEqual(good.calls[0], ["rearm_seed", { attempt_id: "1800000000.1" }]);
  assert.strictEqual(typeof good.calls[0][1].attempt_id, "string");
  for (const bad of [{}, { attempt_id: 7 }, { attempt_id: "" }, { attempt_id: null }]) {
    const v = readyWith(seedStatus(Object.assign({ recovery_used: true }, bad)));
    const btn = rearmBtn(v);
    assert.strictEqual(btn.data.attrs.disabled, true, JSON.stringify(bad));
    assert.match(headNow(v), /Reload to try again\./);
    const hint = find(render(v), (n) => n.data.attrs && n.data.attrs.id === btn.data.attrs["aria-describedby"]);
    assert.match(text(hint), /Reload to try again\./, "the button is described by the hint");
    btn.data.on.click();
    await v.rearm(bad.attempt_id);
    assert.strictEqual(v.calls.filter((c) => c[0] === "rearm_seed").length, 0, "no request: " + JSON.stringify(bad));
    assert.strictEqual(v.rearming, false);
  }
});

test("G3 unmanaged and unknown: plain lines, no profile claims", () => {
  const um = headNow(readyWith(status({ active_iccid: SEED, active_kind: "unmanaged", active_label: "Other" })));
  assert.match(um, /Using Other, which is not in the list below\. It is counted but never switched away from\./);
  const nolabel = headNow(readyWith(status({ active_iccid: SEED, active_kind: "unmanaged", active_label: undefined })));
  assert.match(nolabel, /Using …0055, which is not in the list below/);
  const unk = headNow(readyWith(status({ active_kind: "unknown" })));
  assert.match(unk, /Could not read the card\./);
  assert.doesNotMatch(unk, /Travel EU|roaming|Seed Profile/);
});

test("G3 words: never 'registered' or 'bearer' on the page", () => {
  assert.doesNotMatch(JSON.stringify(EN), /registered|bearer/i);
});

test("G3 live region: entering the setup profile, its recovery state and unknown are spoken once; the countdown is not", () => {
  let ms = 1000000;
  const v = vm({ loading: false });
  v.clock = () => ms;
  v.accept(status());
  v.accept(seedStatus({ leave_seed: false }));
  assert.strictEqual(v.announce, "The card is on its Seed Profile (Setup). No data plan is active. Automatic recovery is off.");
  v.accept(seedStatus({ switch_at: 1800000300, target_name: "Travel EU" }));
  assert.match(v.announce, /Switching to Travel EU in about 5 min\./);
  const before = v.announce;
  for (let i = 0; i < 70; i++) { ms += 1000; v.tick(); }
  assert.match(headNow(v), /in about 4 min/);
  assert.strictEqual(v.announce, before);
  v.accept(seedStatus({ recovery_used: true }));
  assert.match(v.announce, /Automatic recovery is stopped\./);
  v.accept(status({ active_kind: "unknown" }));
  assert.match(v.announce, /Could not read the card\./);
  v.accept(status());
  assert.strictEqual(v.announce, "Now using Travel EU.");
});

// ---- G4: the recovery switch ----

test("G4: a named stock gl-switch under the master switch, with its help tied by aria-describedby; absent without seed", () => {
  // Flipped by the M7 ruling: the recovery switch shows only on the setup profile, in that state's block (was: always,
  // under the master switch in the left column). Its name, value, tab stop and help are unchanged.
  const v = readyWith(seedStatus({ leave_seed: false }));
  const tree = render(v);
  const sws = find(find(tree, (n) => n.data.staticClass === "esa-head")[0], (n) => n.tag === "gl-switch");
  assert.deepStrictEqual(sws.map((n) => n.data.attrs["aria-label"]), ["Automatic switching", "Leave the Seed Profile automatically"]);
  const sw = sws[1];
  assert.strictEqual(sw.data.attrs.value, false);
  assert.strictEqual(sw.data.attrs.tabindex, 0);
  assert.strictEqual(sw.data.attrs["aria-describedby"], "esa-leave-help");
  assert.strictEqual(text(find(tree, (n) => n.data.attrs && n.data.attrs.id === "esa-leave-help")),
    "After 10 minutes with no mobile connection on the Seed Profile, switch to the first profile in the list. Tries once.");
  assert.strictEqual(find(render(ready()), (n) => n.tag === "gl-switch" && n.data.attrs["aria-label"] === "Leave the Seed Profile automatically").length, 0);
});

test("K3 minutes: the help and the waiting line use seed.outage_minutes; 1 is singular; a missing value keeps the old wording", () => {
  const help = (v) => text(find(render(v), (n) => n.data.attrs && n.data.attrs.id === "esa-leave-help"));
  const tail = " with no mobile connection on the Seed Profile, switch to the first profile in the list. Tries once.";
  // M7: the help shows with the switch, on the setup profile only.
  assert.strictEqual(help(readyWith(seedStatus({ leave_seed: false, outage_minutes: 15 }))), "After 15 minutes" + tail);
  assert.strictEqual(help(readyWith(seedStatus({ leave_seed: false, outage_minutes: 1 }))), "After 1 minute" + tail);
  for (const bad of [undefined, null, "10", 0, NaN]) {
    assert.strictEqual(help(readyWith(seedStatus({ leave_seed: false, outage_minutes: bad }))),
      "After 10 minutes" + tail, "fallback for " + String(bad));
  }
  assert.match(headNow(readyWith(seedStatus({ outage_minutes: 15 }))), /Waiting for 15 minutes without a mobile connection before switching\./);
  assert.match(headNow(readyWith(seedStatus({ outage_minutes: 1 }))), /Waiting for 1 minute without a mobile connection before switching\./);
  assert.match(headNow(readyWith(seedStatus({}))), /Waiting for several minutes without a mobile connection before switching\./);
  const spoken = ready();
  spoken.accept(seedStatus({ outage_minutes: 15 }));
  assert.match(spoken.announce, /Waiting for 15 minutes without a mobile connection before switching\./);
});

test("K4 one message: the header's unmanaged line replaces the 'not in the list below' alert; there is no second alert block", () => {
  const unmanaged = status({ active_iccid: SEED, active_kind: "unmanaged", active_label: "Other", alerts: { unmanaged: true } });
  const v = readyWith(unmanaged);
  const all = text(render(v));
  assert.strictEqual(all.split("is not in the list below").length - 1, 1, "the header line only");
  assert.match(headNow(v), /Using Other, which is not in the list below\./);
  assert.ok(!H.alertList(unmanaged).some((a) => a.key === "alert_unmanaged"));
  assert.strictEqual(find(render(v), (n) => n.tag === "gl-tips" && /The profile in use is not in the list below/.test(text(n))).length, 0);
  // No active_kind and an active profile that is not listed: the header says it, so the alert does not.
  const bare = status({ active_kind: undefined, active_iccid: SEED, alerts: { unmanaged: true } });
  assert.match(headNow(readyWith(bare)), /not in the list below/);
  assert.ok(!H.alertList(bare).some((a) => a.key === "alert_unmanaged"));
});

test("K4 the alert stays where the header does not say it: a switch in progress, an unknown card", () => {
  // A switch in progress replaces the header's line: the alert is then the only voice.
  const switching = status({ active_kind: "unmanaged", alerts: { unmanaged: true }, switch: { to: B } });
  assert.ok(H.alertList(switching).some((a) => a.key === "alert_unmanaged"));
  // The header does not name it (unknown card): the alert stays.
  const unknown = status({ active_kind: "unknown", alerts: { unmanaged: true } });
  assert.ok(H.alertList(unknown).some((a) => a.key === "alert_unmanaged"));
});

test("K4 rearm failure: spoken once (the stock message); the in-page block stays but is no second live alert; success keeps the stock message", async () => {
  const stuck = seedStatus({ recovery_used: true, attempt_id: "1765087405.1" });
  const failed = readyWith(stuck, { replies: { rearm_seed: () => Promise.resolve({ ok: false, errors: ["a rearm request is already waiting"] }),
    get_status: () => Promise.resolve(stuck) } });
  await failed.rearm("1765087405.1");
  const tree = render(failed);
  const block = find(tree, (n) => /esa-rearm-tips/.test(n.data.staticClass || ""));
  assert.strictEqual(block.length, 1, "the in-page block stays, once");
  assert.match(text(block[0]), /Not rearmed\. a rearm request is already waiting/);
  assert.strictEqual(find(tree, (n) => n.data.attrs && n.data.attrs.role === "alert" && /Not rearmed/.test(text(n))).length, 0,
    "no live alert besides the stock message");
  assert.strictEqual(failed.messages.length, 1, "the stock message call stays");
  assert.strictEqual(failed.messages[0][0], "error");
  assert.strictEqual(failed.announce, "", "the page's own region adds nothing");
  // A refused switch: the stock message only, no block of the page's own.
  const save = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: ["bad"] }), get_status: () => Promise.resolve(status()) } });
  await save.setMaster(false);
  assert.strictEqual(find(render(save), (n) => /Not saved/.test(text(n)) && n.tag === "gl-tips").length, 0);
  assert.deepStrictEqual(save.messages, [["error", "Not saved. bad"]]);
  const ok = readyWith(stuck, { replies: { rearm_seed: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(stuck) } });
  await ok.rearm("1765087405.1");
  assert.deepStrictEqual(ok.messages[0], ["success", "Rearmed. The service allows one more attempt within a minute."]);
});

// ---- G5: the setup-profile tag ----

test("G5: a configured setup profile and a setup profile on the card carry a 'Setup profile' tag; Add is named for it", () => {
  const s = status({ profiles: status().profiles.map((p) => p.iccid === B ? Object.assign({}, p, { is_seed: true }) : p),
    unconfigured: [{ iccid: D, name: "New plan" }, { iccid: SEED, name: "Setup", is_seed: true }] });
  const v = readyWith(s);
  const tree = render(v);
  const rows = find(tree, (n) => n.tag === "tr" && n.data.staticClass === "esa-row");
  const tagged = rows.filter((r) => find(r, (n) => n.data.staticClass === "esa-tag").length).map((r) => r.data.key);
  assert.deepStrictEqual(tagged, [B]);
  assert.strictEqual(text(find(rows[1], (n) => n.data.staticClass === "esa-tag")), "Seed Profile");
  const list = find(tree, (n) => n.data.staticClass === "esa-plain-list")[0];
  const items = find(list, (n) => n.tag === "li");
  assert.strictEqual(find(items[0], (n) => n.data.staticClass === "esa-tag").length, 0);
  assert.strictEqual(text(find(items[1], (n) => n.data.staticClass === "esa-tag")), "Seed Profile");
  const labels = find(list, (n) => n.tag === "gl-button").map((b) => b.data.attrs["aria-label"]);
  assert.deepStrictEqual(labels, ["Add New plan to the list", "Add Seed Profile Setup"]);
  // Added: the row comes from the router's next status, with its tag.
  v.accept(Object.assign({}, s, { profiles: s.profiles.concat([{ iccid: SEED, name: "Setup", is_seed: true, enabled: true, state: "ready",
    total_bytes: 0, roaming_bytes: 0, signal_level: 0 }]), unconfigured: [s.unconfigured[0]] }));
  const added = find(render(v), (n) => n.tag === "tr" && n.data.key === SEED)[0];
  assert.strictEqual(text(find(added, (n) => n.data.staticClass === "esa-tag")), "Seed Profile");
  assert.ok(/\.esa-tag\{[^}]*border:1px solid currentColor[^}]*color:" \+ INK\("primary"\)/.test(SOURCE), "outlined, INK colour");
});

// ---- G6: identifier masking ----

test("G6: mask keeps short numbers and shows a 12+ digit run as … and its last four", () => {
  assert.strictEqual(H.mask("Plan 89000000000000000066"), "Plan …0066");
  assert.strictEqual(H.mask("Vodafone 5G 2024"), "Vodafone 5G 2024");
  assert.strictEqual(H.mask("123456789012"), "…9012");
  assert.strictEqual(H.mask("12345678901"), "12345678901");
  assert.strictEqual(H.mask("a 234150000000001 b 89000000000000000077"), "a …0001 b …0077");
  assert.strictEqual(H.mask(undefined), undefined);
});

test("G6: names carrying an ICCID never show it, in text or in any accessible label, in every place a name appears", () => {
  const LONG = "89000000000000000066", SHOWN = "…0066";
  const s = seedStatus({ switch_at: 1800000300, target_name: "To " + LONG }, {
    active_label: LONG,
    profiles: status().profiles.map((p) => p.iccid === A ? Object.assign({}, p, { name: "Card " + LONG }) : p),
    unconfigured: [{ iccid: D, name: LONG }, { iccid: SEED, name: LONG, is_seed: true }] });
  const v = readyWith(s);
  v.openEdit(A);
  const tree = render(v);
  const all = [];
  walk(tree, (n) => { for (const val of Object.values((n.data && n.data.attrs) || {})) all.push(String(val)); });
  const body = text(tree);
  for (const str of all.concat([body])) assert.doesNotMatch(str, /\d{12,}/, str);
  assert.match(body, /Seed Profile \(…0066\)/);
  assert.match(body, /Switching to To …0066 in about/);
  assert.ok(all.includes("Edit Card " + SHOWN) && all.includes("Actions for Card " + SHOWN) && all.includes("Add Seed Profile " + SHOWN));
  assert.ok(all.includes("Use Card " + SHOWN + " for switching"));
  const w = H.watchState(s, 0, false, 0);
  assert.strictEqual(w.name, SHOWN);
  assert.strictEqual(H.watchState(status({ profiles: s.profiles }), 0, false).name, "Card " + SHOWN);
  v.accept(Object.assign({}, s, { profiles: s.profiles.concat([{ iccid: D, name: LONG, enabled: true, state: "ready",
    total_bytes: 0, roaming_bytes: 0, signal_level: 0 }]), unconfigured: [s.unconfigured[1]] }));
  // An added row (refs are Vue-only and keep the ICCID; nothing in the DOM does).
  const row = find(render(v), (n) => n.tag === "tr" && n.data.key === D)[0];
  const rowAttrs = [];
  walk(row, (n) => { for (const val of Object.values((n.data && n.data.attrs) || {})) rowAttrs.push(String(val)); });
  for (const str of rowAttrs.concat([text(row)])) assert.doesNotMatch(str, /\d{12,}/, str);
  assert.match(text(row), /…0066/);
});

// ---- G7: footer, body cells, the last-signal element ----

test("G7 footer: the version when get_status gives one; the footer shows under the loading and error states too", async () => {
  const foot = (v) => text(find(render(v), (n) => n.data.staticClass === "esa-foot")[0]).replace(/\s+/g, " ");
  assert.match(foot(readyWith(status({ version: "0.1.0" }))), /^gl-esim-autoswitch 0\.1\.0 · Open source \(MIT\)/);
  assert.match(foot(ready()), /^gl-esim-autoswitch · Open source/);
  assert.match(foot(readyWith(status({ version: "x'); alert(1)" }))), /^gl-esim-autoswitch · /, "odd version strings are not shown");
  assert.strictEqual(H.version({ version: 1 }), null);
  const loading = vm({ loading: true });
  assert.match(foot(loading), /Report a problem/);
  const failed = vm({ replies: { get_status: () => Promise.resolve({ ok: false, errors: ["internal error; see logread"] }) } });
  await failed.fetch();
  const tree = render(failed);
  assert.ok(find(tree, (n) => n.data.staticClass === "esa-error-card").length);
  assert.match(foot(failed), /Source code/);
});

test("G7 table: body cells use the stock body padding (12px 0 plus 5px inside)", () => {
  // The wide layout's rule (the stacked layout zeroes the padding in its own rule).
  const rule = /W \+ "\.esa-table td\{padding:([^;]*);/.exec(SOURCE);
  assert.ok(rule && rule[1] === "12px 5px", rule && rule[1]);
});

test("G7 signal: the focusable last-signal element has role img and a name that says the word, when and the figure", () => {
  const sig = find(render(ready()), (n) => n.data.staticClass === "esa-sig" && n.data.attrs && n.data.attrs.tabindex === 0);
  assert.strictEqual(sig.length, 1);
  assert.strictEqual(sig[0].data.attrs.role, "img");
  assert.strictEqual(sig[0].data.attrs["aria-label"], "Last signal: Good, LTE · " + hm(1799999960) + ". Signal strength (RSRP): -97 dBm");
});

test("G3 review: a switch leaving the setup profile is spoken as switching, then the profile in use; master off means recovery off", () => {
  let ms = 1000000;
  const v = vm({ loading: false });
  v.clock = () => ms;
  v.accept(status());
  const counting = seedStatus({ switch_at: 1800000300, target_name: "Travel EU" });
  v.accept(counting);
  v.accept(Object.assign({}, counting, { switch: { from: SEED, to: A, started_at: 1800000300 } }));
  assert.strictEqual(v.announce, "Switching profile…");
  v.accept(status());
  assert.strictEqual(v.announce, "Now using Travel EU.");
  const off = headNow(readyWith(seedStatus({ switch_at: 1800000300, target_name: "Travel EU" }, { enabled: false })));
  assert.match(off, /Automatic recovery is off\./);
  assert.doesNotMatch(off, /Switching to|Waiting/);
  assert.match(headNow(readyWith(seedStatus({ leave_seed: false, recovery_used: true }))), /Automatic recovery is off\./,
    "off wins over a used attempt: no Rearm while recovery is off");
});

// ---- M1: Remove from list (set_config's `remove`) ----


test("M1 dialog: stock el-dialog with the exact title and body, the in-use sentence only for the profile in use; Cancel changes nothing", () => {
  const v = ready();
  v.openRemove(B);
  let dlg = find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0];
  assert.strictEqual(dlg.data.attrs.title, "Remove Backup from the list?");
  const body = text(dlg.children[0]);
  assert.match(body, /The daemon stops managing this profile\. Its limits and reset date are deleted\. Its usage count is kept and comes back if you add the profile again\./);
  assert.doesNotMatch(body, /profile in use/);
  assert.deepStrictEqual(find(dlg, (n) => n.tag === "gl-button").map(text), ["Cancel", "Remove"]);
  assert.strictEqual(H.FIRST_FIELD.remove, "esa-remove-cancel");
  assert.strictEqual(find(dlg, (n) => n.tag === "gl-button")[0].data.attrs.id, "esa-remove-cancel", "focus starts on Cancel");
  v.closeDialog();
  assert.deepStrictEqual(v.calls, [], "Cancel sends nothing");
  assert.strictEqual(v.opener, H.rowRefs(B).actions, "Cancel returns focus to the row's ⋯ trigger");
  v.openRemove(A);
  dlg = find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0];
  assert.match(text(dlg.children[0]), /It is the profile in use: the daemon will not switch away from it\./);
});

test("M1 names: the menu's third item is 'Remove from list', named after its profile; the dialog has names", () => {
  const tree = render(ready());
  const dd = find(tree, (n) => n.tag === "GlDropdown")[1];
  const items = find(dd, (n) => (n.data.attrs || {}).role === "menuitem");
  assert.deepStrictEqual(items.map(text), ["Edit", "Set usage", "Remove from list"]);
  assert.strictEqual(items[2].data.attrs["aria-label"], "Remove Backup from the list");
  const v = ready();
  v.openRemove(A);
  const t2 = render(v);
  for (const n of controls(t2)) assert.ok(nameOf(n, t2), "no name on " + n.tag + " " + JSON.stringify(n.data.attrs || {}));
});

test("M2: 'Use: off' explained: the Use column help says it keeps counting and points to Remove from list; each Use switch is described by it", () => {
  const E = EN.esim_autoswitch;
  assert.strictEqual(E.tip_on, "Off: stays in the list and keeps counting, but the daemon never switches to it. To take it off the list, use Remove from list.");
  assert.ok(E.tip_on.includes(E.remove_from_list));
  const tree = render(ready());
  const sw = find(tree, (n) => n.tag === "gl-switch" && /^Use .* for switching$/.test(n.data.attrs["aria-label"]));
  assert.strictEqual(sw.length, 3);
  for (const n of sw) assert.strictEqual(n.data.attrs["aria-describedby"], H.tipId("on"));
  assert.match(text(find(tree, (n) => n.data.attrs && n.data.attrs.id === H.tipId("on"))), /To take it off the list, use Remove from list\./);
});

// ---- M3: an order the owner did not edit follows the router ----

// ---- M5: header ----

test("M5a: on the setup profile the 'not in the list below' notice does not render: the header says it (as for kind unmanaged)", () => {
  for (const seed of [{ leave_seed: false }, { leave_seed: true, recovery_used: true, attempt_id: "1.1" }]) {
    const s = seedStatus(seed, { alerts: { unmanaged: true } });
    assert.ok(!H.alertList(s).some((a) => a.key === "alert_unmanaged"), JSON.stringify(seed));
    assert.strictEqual(find(render(readyWith(s)), (n) => n.tag === "gl-tips" && /The profile in use is not in the list below/.test(text(n))).length, 0);
  }
});

test("M5b: while a switch is pending, Now says 'Switching to <target>…' for every kind of profile being left, never 'Using'", () => {
  const sw = { from: A, to: B, started_at: 1799999990 };
  const setupConfigured = status({ switch: sw, active_kind: "managed",
    profiles: status().profiles.map((p) => p.iccid === A ? Object.assign({}, p, { is_seed: true, name: "DXY-BICS" }) : p) });
  const cases = [setupConfigured, status({ switch: sw, active_kind: "unmanaged", active_iccid: SEED }),
    seedStatus({ switch_at: 1800000300, target_name: "Backup" }, { switch: { from: SEED, to: B, started_at: 1 } }),
    status({ switch: sw, active_kind: "unknown" }), status({ switch: sw, active_kind: "none", active_iccid: undefined })];
  for (const s of cases) {
    const now = headNow(readyWith(s));
    assert.match(now, /Switching to Backup…/, s.active_kind);
    assert.doesNotMatch(now, /Using|at home|Seed Profile \(/, s.active_kind);
  }
});

const LEAVE = "Leave the Seed Profile automatically";
const head = (tree) => find(tree, (n) => n.data.staticClass === "esa-head")[0];
const kidsOf = (n) => (n.children || []).filter(Boolean);

test("M5c: header card: the master switch left, Now right; stacks the switch over Now when narrow", () => {
  const v = ready();
  const hd = head(render(v));
  assert.deepStrictEqual(kidsOf(hd).map((n) => n.data.staticClass), ["esa-head-left", "esa-head-right"]);
  assert.deepStrictEqual(kidsOf(kidsOf(hd)[1]).map((n) => n.data.staticClass), ["esa-head-now"]);
  const css = (SOURCE.match(/var CSS = \[([\s\S]*?)\]\.join\(""\);/) || [])[1];
  const rule = (sel) => (new RegExp('W \\+ "' + sel.replace(/[.]/g, "\\.") + '\\{([^}]*)\\}').exec(css) || [])[1] || "";
  // The left column grows and keeps a minimum, so its help lines stay long; the right column has its own width and
  // wraps below as a whole when both do not fit.
  assert.match(rule(".esa-head-left"), /flex:999 1 0/);
  // 280 + 32 + 400 fits a 730 px card body.
  assert.match(rule(".esa-head-left"), /min-width:min\(100%,280px\)/);
  assert.match(rule(".esa-head-right"), /flex:1 1 400px/);
  assert.match(rule(".esa-head-right"), /flex-direction:column/);
  const narrow = /@media screen and \(max-width:768px\)\{(.*?)"\s*,\s*\n?\s*"@media screen and \(max-width:480px\)/s.exec(SOURCE)[1];
  assert.match(narrow, /\.esa-head-left\{flex:1 1 100%/);
  assert.match(narrow, /\.esa-head-right\{flex:1 1 100%/);
  assert.match(narrow, /\.esa-head-now\{[^}]*border-top/);
});

test("M7: the recovery switch shows only on the setup profile, inside its block under the status lines; the left column holds only the master switch", () => {
  const seed = { leave_seed: false, recovery_used: false };
  for (const s of [status({ seed }), status({ seed, active_kind: "unmanaged", active_iccid: SEED }),
    status({ seed, active_kind: "none", active_iccid: undefined }), status({ seed, active_kind: "unknown" })]) {
    const tree = render(readyWith(s));
    assert.strictEqual(find(tree, (n) => n.tag === "gl-switch" && n.data.attrs["aria-label"] === LEAVE).length, 0, s.active_kind);
    assert.deepStrictEqual(find(find(tree, (n) => n.data.staticClass === "esa-head-left")[0], (n) => n.tag === "gl-switch")
      .map((n) => n.data.attrs["aria-label"]), ["Automatic switching"]);
  }
  const tree = render(readyWith(seedStatus({ leave_seed: false })));
  const now = find(tree, (n) => n.data.staticClass === "esa-head-now")[0];
  const sw = find(now, (n) => n.tag === "gl-switch");
  assert.deepStrictEqual(sw.map((n) => n.data.attrs["aria-label"]), [LEAVE]);
  assert.strictEqual(sw[0].data.attrs["aria-describedby"], "esa-leave-help");
  const order = [];
  walk(now, (n) => { if (n.data.staticClass === "esa-seed-line") order.push("line"); if (n.tag === "gl-switch") order.push("switch"); });
  assert.deepStrictEqual(order, ["line", "switch"], "under the status lines");
  assert.deepStrictEqual(find(find(tree, (n) => n.data.staticClass === "esa-head-left")[0], (n) => n.tag === "gl-switch").length, 1);
});

test("M7: keyboard order on the setup profile is master switch, recovery switch, Rearm; no Save", () => {
  const v = readyWith(seedStatus({ recovery_used: true, attempt_id: "1765087405.1" }));
  const names = controls(head(render(v))).map((n) => nameOf(n, render(v)));
  assert.deepStrictEqual(names, ["Automatic switching", LEAVE, "Rearm"]);
  const plain = readyWith(seedStatus({}));
  assert.deepStrictEqual(controls(head(render(plain))).map((n) => nameOf(n, render(plain))), ["Automatic switching", LEAVE]);
});

test("M6/B3: README's Admin page covers auto-save, Remove from list, Change order's Done and Cancel, what Use off means, and where the recovery switch shows", () => {
  const readme = fs.readFileSync(path.join(ROOT, "README.md"), "utf8");
  const admin = readme.slice(readme.indexOf("## Admin page"), readme.indexOf("\n## ", readme.indexOf("## Admin page") + 1));
  assert.match(admin, /\*\*Remove from list\*\*/);
  assert.match(admin, /stays in the list and keeps counting, but the daemon never switches to it/);
  assert.match(admin, /There is no Save button for the page: each control applies as soon as you use it/);
  assert.match(admin, /the control goes back to the router's value and the router's reason shows once/);
  assert.match(admin, /\*\*Done\*\* sends the new order once/);
  assert.match(admin, /\*\*Cancel\*\* \(or Escape\) leaves the mode and sends nothing/);
  assert.doesNotMatch(admin, /Will be removed on Save|\*\*Undo\*\*|last save wins|[Uu]nsaved|Changed elsewhere|\*\*Discard\*\*|until \*\*Save\*\*/);
  assert.match(admin, /The switch appears only while the card is on its Seed Profile/);
  assert.doesNotMatch(admin, /The page never removes a profile/);
});

test("M8: the stock eSIM Management terms: 'Seed Profile' everywhere on the page and in README's Admin page, never 'setup profile'", () => {
  const all = JSON.stringify(EN);
  assert.doesNotMatch(all, /setup[ -]profile/i);
  assert.doesNotMatch(all, /seed profile/, "capitalised as the stock page does");
  const E = EN.esim_autoswitch;
  assert.strictEqual(E.seed_tag, "Seed Profile");
  assert.strictEqual(E.leave_seed, "Leave the Seed Profile automatically");
  assert.strictEqual(E.now_seed, "The card is on its Seed Profile ({name}). No data plan is active.");
  assert.strictEqual(E.add_seed_label, "Add Seed Profile {name}");
  assert.strictEqual(E.seed_stuck, "The card went back to its Seed Profile after a recovery attempt. Automatic recovery is stopped.");
  assert.strictEqual(E.leave_seed_help_n, "After {n} minutes with no mobile connection on the Seed Profile, switch to the first profile in the list. Tries once.");
  const s = text(render(readyWith(seedStatus({ recovery_used: true, attempt_id: "1.1" }))));
  assert.doesNotMatch(s, /setup[ -]profile/i);
  const readme = fs.readFileSync(path.join(ROOT, "README.md"), "utf8");
  const admin = readme.slice(readme.indexOf("## Admin page"), readme.indexOf("\n## ", readme.indexOf("## Admin page") + 1));
  assert.doesNotMatch(admin, /setup[ -]profile/i);
  assert.match(admin, /Seed Profile/);
});

// ---- Round 4 ----




const removeBody = (v) => text(find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0].children[0]);

test("Q4: removing the profile in use: a Normal Profile keeps its sentence; a Seed Profile says when the daemon leaves it", () => {
  const NORMAL = "It is the profile in use: the daemon will not switch away from it.";
  const v = ready();
  v.openRemove(A);
  assert.ok(removeBody(v).includes(NORMAL));
  const seedIn = (sd) => status({ active_iccid: A, active_kind: "seed", seed: Object.assign({ leave_seed: true, recovery_used: false }, sd),
    profiles: status().profiles.map((p) => p.iccid === A ? Object.assign({}, p, { is_seed: true }) : p) });
  const lead = "It is the profile in use. As an unmanaged Seed Profile, the daemon leaves it only if Seed Profile recovery is on and it has had no mobile connection";
  for (const [sd, tail] of [[{ outage_minutes: 15 }, " for 15 minutes."], [{ outage_minutes: 1 }, " for 1 minute."], [{}, "."], [{ outage_minutes: "x" }, "."]]) {
    const w = readyWith(seedIn(sd));
    w.openRemove(A);
    const body = removeBody(w);
    assert.ok(body.includes(lead + tail), JSON.stringify(sd) + ": " + body);
    assert.ok(!body.includes(NORMAL));
  }
  const u = ready();
  u.openRemove(B);
  assert.doesNotMatch(removeBody(u), /profile in use/);
});

test("Q4: README's Admin page qualifies removing the profile in use for a Seed Profile", () => {
  const readme = fs.readFileSync(path.join(ROOT, "README.md"), "utf8");
  const admin = readme.slice(readme.indexOf("## Admin page"), readme.indexOf("\n## ", readme.indexOf("## Admin page") + 1)).replace(/\s+/g, " ");
  assert.match(admin, /Removing the profile in use is allowed: the daemon then never switches away from it, unless it is the card's Seed Profile/);
  assert.match(admin, /only if Seed Profile recovery is on and it has had no mobile connection for `outage_minutes`/);
  assert.doesNotMatch(admin, /setup[ -]profile/i, "line breaks included");
});

test("Q5/B2: a profile in cooldown reads 'Skipped until HH:MM'; the State tip names exactly the states the page shows and says why", () => {
  const E = EN.esim_autoswitch;
  const s = text(render(ready()));
  assert.ok(s.includes("Skipped until " + hm(1800001800)), "the row's state");
  assert.doesNotMatch(s, /Resting|Lost service|retry after/);
  assert.strictEqual(s.includes("Skipped: this profile lost service or a switch to it failed. The daemon will not try it again until the time shown."), true);
  const labels = new Set();
  for (const st of ["active", "cooldown", "exhausted", "roaming_capped", "roaming_saved", "disabled", "not_on_card", "ready", "something_new", undefined]) {
    for (const p of [{ state: st, cooldown_until: 1800001800 }, { state: st }]) {
      const b = H.badge(p);
      // The timed cooldown is the plain state with its time after it.
      labels.add(b.key === "state_cooldown" ? E.state_cooldown_plain : E[b.key]);
      if (b.key === "state_cooldown") assert.ok(lookup("esim_autoswitch." + b.key, b.values).startsWith(E.state_cooldown_plain + " until "));
    }
  }
  const named = new Set([...E.tip_state.matchAll(/'([^']+)'/g)].map((m) => m[1]));
  assert.deepStrictEqual([...named].sort(), [...labels].sort());
  assert.ok(E.tip_state.endsWith("Skipped: this profile lost service or a switch to it failed. The daemon will not try it again until the time shown."));
});

test("Q6/B2 H.netType: rat_label when get_status gives it; else the stored word, the raw NOSERVICE reading 'No service'; nothing for none", () => {
  assert.deepStrictEqual(H.netType("NR5G-SA", "5G"), { text: "5G" });
  assert.deepStrictEqual(H.netType("NOSERVICE", "No service"), { text: "No service" });
  assert.deepStrictEqual(H.netType("LTE", " "), { text: "LTE" }, "a blank label falls back");
  assert.deepStrictEqual(H.netType("NOSERVICE"), { key: "net_no_service" });
  assert.deepStrictEqual(H.netType(" noservice "), { key: "net_no_service" });
  for (const t of ["No service", "LTE", "5G", "5G NSA", "3G"]) assert.deepStrictEqual(H.netType(t), { text: t });
  for (const t of [undefined, null, "", "  ", 5]) assert.strictEqual(H.netType(t), null, String(t));
  assert.strictEqual(EN.esim_autoswitch.net_no_service, "No service");
});

test("Q6: the Last signal cell shows the network type in its text and its name, 'No service' for the raw NOSERVICE", () => {
  const cell = (rat, label) => {
    const v = readyWith(withProfile(A, { signal: { at: 1799999960, rat: rat, rat_label: label, rsrp: -97 } }));
    const sig = find(render(v), (n) => n.data.staticClass === "esa-sig")[0];
    return { shown: text(find(sig, (n) => n.data.staticClass === "esa-sig-s")), name: sig.data.attrs["aria-label"] };
  };
  for (const [rat, want] of [["NOSERVICE", "No service"], ["5G NSA", "5G NSA"], ["No service", "No service"]]) {
    const c = cell(rat);
    assert.strictEqual(c.shown, want + " · " + hm(1799999960), rat);
    assert.ok(c.name.includes(want + " · " + hm(1799999960)), c.name);
    assert.doesNotMatch(c.shown + c.name, /NOSERVICE/);
  }
  assert.strictEqual(cell(undefined).shown, hm(1799999960));
  // B2: rat_label is shown when present (the service maps the modem's word).
  for (const [rat, label] of [["NR5G-SA", "5G"], ["NR5G-NSA", "5G NSA"], ["WCDMA", "3G"], ["NOSERVICE", "No service"]]) {
    assert.strictEqual(cell(rat, label).shown, label + " · " + hm(1799999960), rat);
  }
});

// ---- Auto-save (owner decision): every action sends the smallest partial set_config at once ----
const live = (iccid, s) => (s || status()).profiles.filter((p) => p.iccid === iccid)[0];

test("A1: the master and recovery switches send only their own global, and nothing when unchanged", () => {
  const s = status({ seed: { leave_seed: false, recovery_used: false, outage_minutes: 10 } });
  assert.deepStrictEqual(H.reqMaster(s, false), { partial: true, enabled: false });
  assert.strictEqual(H.reqMaster(s, true), null);
  assert.deepStrictEqual(H.reqRecovery(s, true), { partial: true, leave_seed: true });
  assert.strictEqual(H.reqRecovery(s, false), null);
  assert.strictEqual(H.reqRecovery(status(), true), null, "no leave_seed in the status: never sent");
});

test("A1: Use sends one profile with only enabled; nothing when it already has that value", () => {
  assert.deepStrictEqual(H.reqUse(live(C), true), { partial: true, profiles: [{ iccid: C, enabled: true }] });
  assert.strictEqual(H.reqUse(live(C), false), null);
  assert.deepStrictEqual(H.reqUse(live(A), false), { partial: true, profiles: [{ iccid: A, enabled: false }] });
});

test("A1: Edit sends only the fields changed in the dialog; a blank field left alone never sends \"\"; never name or enabled", () => {
  const p = Object.assign({}, live(C), { total_limit_bytes: undefined });
  const opened = H.baseForm(p);
  assert.strictEqual(opened.total_gb, "");
  assert.deepStrictEqual(H.reqEdit(p, opened, Object.assign({}, opened, { roaming_gb: "2.5" })),
    { partial: true, profiles: [{ iccid: C, roaming_gb: 2.5 }] });
  assert.deepStrictEqual(H.reqEdit(p, opened, Object.assign({}, opened, { repeat: "monthly", next_reset: "2027-03-01" })),
    { partial: true, profiles: [{ iccid: C, next_reset: "2027-03-01", repeat: "monthly" }] });
  assert.strictEqual(H.reqEdit(p, opened, Object.assign({}, opened)), null, "nothing changed: nothing sent");
  // A cap set elsewhere after the dialog opened: the blank field the owner left alone is not sent.
  const later = Object.assign({}, p, { total_limit_bytes: 20000000000 });
  assert.strictEqual(H.reqEdit(later, opened, Object.assign({}, opened)), null);
  // Clearing a cap sends "" (delete the option); a rounded display value is never re-sent.
  const a = Object.assign({}, live(A), { total_limit_bytes: 50000400000 }), oa = H.baseForm(a);
  assert.deepStrictEqual(H.reqEdit(a, oa, Object.assign({}, oa, { total_gb: "" })), { partial: true, profiles: [{ iccid: A, total_gb: "" }] });
  assert.strictEqual(H.reqEdit(a, oa, Object.assign({}, oa, { total_gb: " 50 " })), null);
  // A field typed back to the router's current value is no change.
  assert.strictEqual(H.reqEdit(later, opened, Object.assign({}, opened, { total_gb: "20" })), null);
  const r = H.reqEdit(p, opened, Object.assign({}, opened, { enabled: true, name: "x", roaming_gb: "1" }));
  assert.deepStrictEqual(r, { partial: true, profiles: [{ iccid: C, roaming_gb: 1 }] });
});

test("A1: Add, Remove and order send the smallest partial request; never a name", () => {
  assert.deepStrictEqual(H.reqAdd({ iccid: D, name: "New plan" }), { partial: true, profiles: [{ iccid: D, enabled: true }] });
  assert.deepStrictEqual(H.reqRemove(B), { partial: true, remove: [B] });
  const s = status();
  assert.deepStrictEqual(H.reqOrder(s, [C, A, B]), { partial: true, order: [C, A, B] });
  assert.strictEqual(H.reqOrder(s, [A, B, C]), null, "the stored order: nothing sent");
  assert.strictEqual(H.reqOrder(s, [A, B]), null, "not a permutation of the stored set: never sent");
  assert.strictEqual(H.reqOrder(s, [A, B, D]), null);
  assert.strictEqual(H.sameSet([A, B, C], [C, A, B]), true);
  assert.strictEqual(H.sameSet([A, B, C], [A, B, D]), false);
  for (const r of [H.reqAdd({ iccid: D, name: "n" }), H.reqRemove(B), H.reqOrder(s, [C, B, A])])
    assert.ok(!/name|null/.test(JSON.stringify(r)), JSON.stringify(r));
});

// ---- B1: auto-save. One request per action, locked while in flight, optimistic until the router's next status ----
const sets = (v) => v.calls.filter((c) => c[0] === "set_config").map((c) => c[1]);
function deferred() { let resolve; const p = new Promise((r) => { resolve = r; }); return { p, resolve }; }
const flush = () => new Promise((r) => setImmediate(r));
async function settle() { for (let i = 0; i < 10; i++) await flush(); }
const okReplies = (over) => Object.assign({ set_config: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(status()) }, over || {});
const ROW_D = { iccid: D, name: "New plan", enabled: true, state: "ready", repeat: "none", total_bytes: 0, roaming_bytes: 0, signal_level: 0 };
const LIST_CHANGED = "The list changed on the router. Reload and try again.";
const visibleDialog = (v) => find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0];

test("B1: each action sends exactly its H.req* request, once; an action that changes nothing sends nothing", async () => {
  const p = (k) => live(k);
  const cases = [
    ["master switch", (v) => { find(render(v), (n) => n.data.ref === "esa-master")[0].data.on.change(false); return settle(); },
      H.reqMaster(status(), false)],
    ["Use", (v) => { find(render(v), (n) => n.data.ref === H.rowRefs(C).use)[0].data.on.change(true); return settle(); },
      H.reqUse(p(C), true)],
    ["Add", (v) => { find(render(v), (n) => n.data.ref === "esa-add-" + D)[0].data.on.click(); return settle(); }, H.reqAdd({ iccid: D })],
    ["Remove", (v) => { v.openRemove(B); return v.confirmRemove(); }, H.reqRemove(B)],
    ["Edit", (v) => { v.openEdit(A); v.form.total_gb = "60"; return v.saveEdit(); },
      H.reqEdit(p(A), H.formFor(p(A)), Object.assign(H.formFor(p(A)), { total_gb: "60" }))],
    ["order", (v) => { v.startOrder(); v.moveRow(C, "up"); return v.doneOrder(); }, H.reqOrder(status(), [A, C, B])]
  ];
  for (const [name, act, want] of cases) {
    const v = ready({ replies: okReplies() });
    await act(v);
    assert.ok(want && want.partial === true, name);
    assert.deepStrictEqual(sets(v), [want], name);
    assert.strictEqual(v.saving, false, name);
  }
  const r = readyWith(seedStatus({ leave_seed: false }), { replies: okReplies({ get_status: () => Promise.resolve(seedStatus({ leave_seed: true })) }) });
  find(render(r), (n) => n.data.ref === "esa-leave")[0].data.on.change(true);
  await settle();
  assert.deepStrictEqual(sets(r), [{ partial: true, leave_seed: true }]);
  const n = ready({ replies: okReplies() });
  await n.setMaster(true);
  await n.setEnabled(A, true);
  n.openEdit(A);
  await n.saveEdit();
  assert.strictEqual(n.dialog, null, "an untouched Edit closes");
  n.startOrder();
  await n.doneOrder();
  assert.strictEqual(n.ordering, false, "an unchanged order leaves the mode");
  assert.deepStrictEqual(n.calls, []);
});

test("B1: every control is locked from the send until the follow-up get_status lands (no queue); a locked switch keeps its tab stop", async () => {
  const w = deferred(), g = deferred();
  const v = ready({ replies: { set_config: () => w.p, get_status: () => g.p } });
  const pending = v.setEnabled(C, true);
  assert.strictEqual(v.saving, true);
  const tree = render(v);
  for (const sw of find(tree, (n) => n.tag === "gl-switch")) assert.deepStrictEqual([sw.data.attrs.disabled, sw.data.attrs.tabindex], [true, 0]);
  for (const dd of find(tree, (n) => n.tag === "GlDropdown")) assert.strictEqual(dd.data.attrs.disabled, true);
  assert.strictEqual(find(tree, (n) => n.data.ref === "esa-order")[0].data.attrs.disabled, true);
  assert.strictEqual(find(tree, (n) => n.data.ref === "esa-add-" + D)[0].data.attrs.disabled, true);
  await v.setMaster(false);
  await v.add({ iccid: D });
  v.openEdit(A);
  v.openRemove(A);
  v.startOrder();
  v.poll();
  assert.strictEqual(v.dialog, null);
  assert.strictEqual(v.ordering, false);
  assert.deepStrictEqual(v.calls.map((c) => c[0]), ["set_config"]);
  let called = 0;
  v.setMaster = () => { called++; };
  let prevented = false;
  find(render(v), (n) => n.data.ref === "esa-master")[0].data.nativeOn.keydown({ key: " ", preventDefault() { prevented = true; } });
  assert.deepStrictEqual([called, prevented], [0, true], "Space on a locked switch does nothing (and does not scroll)");
  w.resolve({ ok: true });
  await flush();
  assert.deepStrictEqual(v.calls.map((c) => c[0]), ["set_config", "get_status"], "re-polls at once");
  assert.strictEqual(v.saving, true, "still locked until the re-poll lands");
  g.resolve(status({ profiles: status().profiles.map((x) => x.iccid === C ? Object.assign({}, x, { enabled: true, state: "ready" }) : x) }));
  await pending;
  assert.strictEqual(v.saving, false);
  assert.strictEqual(v.overlay, null);
  assert.ok(find(render(v), (n) => n.tag === "gl-switch").every((sw) => sw.data.attrs.disabled === false));
});

test("B1: the new value shows at once, survives a poll that lands meanwhile and yields to the follow-up reply; a late reply never wins", async () => {
  const w = deferred(), old = deferred(), follow = deferred();
  let gets = 0;
  const v = ready({ replies: { set_config: () => w.p, get_status: () => (++gets === 1 ? old.p : follow.p) } });
  v.fetch();
  const pending = v.setEnabled(C, true);
  const useC = () => H.rowView(C, 2, v.view(), v.status).enabled;
  assert.strictEqual(useC(), true, "shown at once");
  old.resolve(status({ enabled: false }));
  await flush();
  assert.ok(v.held, "a reply that lands while the request is in flight is held");
  assert.strictEqual(v.status.enabled, true);
  w.resolve({ ok: true });
  await flush();
  assert.strictEqual(useC(), true);
  follow.resolve(status({ profiles: status().profiles.map((x) => x.iccid === C ? Object.assign({}, x, { enabled: true }) : x) }));
  await pending;
  assert.strictEqual(v.overlay, null);
  assert.strictEqual(useC(), true, "now from the router");
  assert.strictEqual(v.status.enabled, true, "the older held reply was dropped");
  assert.strictEqual(v.held, null);
  const x = vm({ loading: false });
  x.land(2, status({ enabled: false }), false);
  x.land(1, status({ enabled: true }), false);
  assert.strictEqual(x.status.enabled, false);
  x.land(1, null, true);
  assert.strictEqual(x.loadError, false, "a late failure is dropped too");
  // A failed follow-up leaves the value up until a later reply is accepted.
  const y = ready({ replies: { set_config: () => Promise.resolve({ ok: true }), get_status: () => Promise.reject(new Error("net")) } });
  await y.setMaster(false);
  assert.deepStrictEqual([y.view().enabled, y.loadError, y.saving], [false, true, false]);
  y.land(y.fetchSeq + 1, status({ enabled: false }), false);
  assert.strictEqual(y.overlay, null);
});

test("B1: a refusal takes the control back to the router's value, shows the router's text once and keeps focus on the control", async () => {
  const w = deferred(), poll = deferred();
  const v = ready({ replies: { set_config: () => w.p, get_status: () => poll.p } });
  const log = [];
  v.$refs = { [H.rowRefs(C).use]: fakeEl("use C", log), "esa-master": fakeEl("master", log) };
  v.fetch();
  const pending = v.setEnabled(C, true);
  poll.resolve(status({ enabled: false }));
  await flush();
  assert.strictEqual(v.status.enabled, true, "held while in flight");
  w.resolve({ ok: false, errors: ["profile 3: enabled must be true or false"] });
  const r = await pending;
  assert.strictEqual(r.ok, false);
  assert.strictEqual(v.status.enabled, false, "the held reply is applied once the request settles");
  assert.strictEqual(H.rowView(C, 2, v.view(), v.status).enabled, false, "back to the router's value");
  assert.deepStrictEqual(v.messages, [["error", "Not saved. profile 3: enabled must be true or false"]]);
  assert.strictEqual(find(render(v), (n) => n.tag === "gl-tips" && /Not saved/.test(text(n))).length, 0, "shown once");
  assert.deepStrictEqual(log, ["use C"]);
  assert.deepStrictEqual(v.calls.map((c) => c[0]), ["get_status", "set_config"], "no re-poll after a refusal");
  const x = ready({ replies: { set_config: () => Promise.reject(new Error("net")) } });
  await x.setMaster(false);
  assert.deepStrictEqual([x.view().enabled, x.saving], [true, false]);
  assert.deepStrictEqual(x.messages, [["error", "Not saved."]]);
});

test("B1 Add: applies at once; after the re-poll the row is in the table, focus is on its ⋯ trigger and it is announced", async () => {
  const added = status({ profiles: status().profiles.concat([ROW_D]), unconfigured: [] });
  const w = deferred();
  const v = ready({ replies: { set_config: () => w.p, get_status: () => Promise.resolve(added) } });
  const log = [];
  v.$refs = { [H.rowRefs(D).actions]: fakeEl("more D", log) };
  const addBtn = () => find(render(v), (n) => n.data.ref === "esa-add-" + D)[0];
  addBtn().data.on.click();
  await flush();
  assert.deepStrictEqual([addBtn().data.attrs.loading, addBtn().data.attrs.disabled], [true, false], "the stock loading state");
  assert.deepStrictEqual(sets(v), [{ partial: true, profiles: [{ iccid: D, enabled: true }] }]);
  w.resolve({ ok: true });
  await settle();
  assert.strictEqual(find(render(v), (n) => n.tag === "tr" && n.data.key === D).length, 1);
  assert.deepStrictEqual(log, ["more D"]);
  assert.strictEqual(v.announce, "New plan added to the list.");
  const y = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: ["at most 32 profiles"] }) } });
  const ylog = [];
  y.$refs = { ["esa-add-" + D]: fakeEl("add D", ylog) };
  await y.add({ iccid: D, name: "New plan" });
  assert.deepStrictEqual(ylog, ["add D"], "focus back on Add");
  assert.deepStrictEqual(y.messages, [["error", "Not saved. at most 32 profiles"]]);
  assert.strictEqual(y.announce, "");
});

test("B1 Remove: Remove applies at once with its loading state, closes on success, focus to the heading, announced; a refusal stays in the dialog", async () => {
  const w = deferred();
  const v = ready({ replies: { set_config: () => w.p, get_status: () => Promise.resolve(status({ profiles: status().profiles.filter((p) => p.iccid !== B) })) } });
  v.openRemove(B);
  const pending = v.confirmRemove();
  assert.deepStrictEqual(find(visibleDialog(v), (n) => n.tag === "gl-button").map((b) => [text(b), !!b.data.attrs.loading, !!b.data.attrs.disabled]),
    [["Cancel", false, true], ["Remove", true, false]]);
  v.dismiss();
  assert.strictEqual(v.dialog.kind, "remove", "Escape waits for the router");
  assert.deepStrictEqual(v.view().order, [A, C], "the row leaves the table at once");
  w.resolve({ ok: true });
  await pending;
  assert.strictEqual(v.dialog, null);
  assert.strictEqual(v.opener, "esa-h-profiles");
  assert.strictEqual(v.announce, "Backup removed from the list.");
  assert.ok(!v.messages.some((m) => m[0] === "warning"), "its own removal is not 'no longer in the list'");
  assert.doesNotMatch(JSON.stringify(EN), /on Save|Undo|Unsaved|Discard/);
  const x = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: ["cannot remove profile ...0022: it is not in the config"] }) } });
  x.openRemove(B);
  await x.confirmRemove();
  assert.strictEqual(x.dialog.kind, "remove");
  assert.match(text(visibleDialog(x)), /Not saved\. cannot remove profile/);
  assert.deepStrictEqual(x.view().order, [A, B, C]);
  x.closeDialog();
  assert.strictEqual(x.refused, null);
});

test("B1 Edit: Save sends only the fields changed in the dialog and closes on success; router errors show in the dialog under their fields", async () => {
  const w = deferred();
  const v = ready({ replies: { set_config: () => w.p, get_status: () => Promise.resolve(status()) } });
  v.openEdit(A);
  assert.deepStrictEqual(find(visibleDialog(v), (n) => n.tag === "gl-button").map(text), ["Cancel", "Save"]);
  v.form.roaming_gb = "25";
  const pending = v.saveEdit();
  await flush();
  assert.deepStrictEqual(sets(v), [{ partial: true, profiles: [{ iccid: A, roaming_gb: 25 }] }]);
  assert.strictEqual(find(visibleDialog(v), (n) => n.data.ref === "esa-edit-save")[0].data.attrs.loading, true);
  v.dismiss();
  assert.strictEqual(v.dialog.kind, "edit", "Escape waits for the router");
  assert.strictEqual(H.rowView(A, 0, v.view(), v.status).roaming.limit, 25e9, "the row shows the new cap at once");
  w.resolve({ ok: true });
  await pending;
  assert.strictEqual(v.dialog, null);
  assert.deepStrictEqual(v.messages, [["success", "Saved. The router uses the new settings within a minute."]]);
  const above = "profile 1.roaming_gb: '45' is above total_gb '40': a roaming cap cannot be more than the total";
  const x = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: [above, "the config could not be saved"] }) } });
  x.openEdit(A);
  x.form.roaming_gb = "45";
  await x.saveEdit();
  assert.strictEqual(x.dialog.kind, "edit");
  const dlg = visibleDialog(x);
  const roam = find(dlg, (n) => n.tag === "el-input" && n.data.attrs.id === "esa-roaming")[0];
  assert.deepStrictEqual([roam.data.attrs["aria-invalid"], roam.data.attrs["aria-describedby"]], ["true", "esa-roaming-err"]);
  assert.strictEqual(text(find(dlg, (n) => n.data.attrs && n.data.attrs.id === "esa-roaming-err")), above);
  assert.deepStrictEqual(find(dlg, (n) => n.tag === "gl-tips").map(text), ["Not saved. the config could not be saved"]);
  assert.strictEqual(find(dlg, (n) => n.data.attrs && n.data.attrs.role === "alert").length, 0, "no second live alert");
  assert.strictEqual(x.messages.length, 1);
});

test("B1 order: Cancel sends nothing; polls keep the working order; Done sends it once with its loading state; a refusal keeps the mode", async () => {
  const w = deferred();
  const v = ready({ replies: { set_config: () => w.p, get_status: () => Promise.resolve(status({ profiles: [2, 0, 1].map((i) => status().profiles[i]) })) } });
  const log = [];
  v.$refs = { "esa-order": fakeEl("order", log) };
  v.startOrder();
  v.moveRow(C, "up");
  v.cancelOrder();
  assert.strictEqual(v.ordering, false);
  assert.deepStrictEqual(v.view().order, [A, B, C]);
  assert.deepStrictEqual([v.calls, log], [[], ["order", "order"]], "Done takes focus on entry; Change order on Cancel");
  v.startOrder();
  v.moveRow(C, "up");
  v.moveRow(C, "up");
  v.accept(status({ profiles: [1, 0, 2].map((i) => status().profiles[i]) }));
  assert.strictEqual(v.ordering, true);
  assert.deepStrictEqual(v.view().order, [C, A, B], "a poll does not reorder the working list");
  const pending = v.doneOrder();
  const done = find(render(v), (n) => n.data.ref === "esa-order")[0];
  assert.deepStrictEqual([text(done), done.data.attrs.loading], ["Done", true]);
  assert.strictEqual(find(render(v), (n) => n.data.ref === "esa-order-cancel")[0].data.attrs.disabled, true);
  v.onDocKey({ key: "Escape" });
  assert.strictEqual(v.ordering, true, "Escape does not cancel while Done is in flight");
  w.resolve({ ok: true });
  await pending;
  assert.deepStrictEqual(sets(v), [{ partial: true, order: [C, A, B] }]);
  assert.strictEqual(v.ordering, false);
  assert.strictEqual(v.announce, "Order saved.");
  assert.deepStrictEqual(log, ["order", "order", "order", "order"]);
  const x = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: ["the config could not be saved"] }) } });
  x.startOrder();
  x.moveRow(B, "up");
  await x.doneOrder();
  assert.strictEqual(x.ordering, true);
  assert.deepStrictEqual(x.work, [B, A, C]);
  assert.deepStrictEqual(x.messages, [["error", "Not saved. the config could not be saved"]]);
  x.onDocKey({ key: "Escape" });
  assert.strictEqual(x.ordering, false, "Escape is Cancel");
  assert.strictEqual(x.calls.length, 1);
});

test("B1 order: when the set of profiles changes on the router, the mode ends with the router's own wording, said once", async () => {
  assert.strictEqual(EN.esim_autoswitch.list_changed, LIST_CHANGED);
  assert.ok(SOURCE.includes('"' + LIST_CHANGED + '"'), "the page matches the router's text byte for byte");
  const v = ready();
  const log = [];
  v.$refs = { "esa-order": fakeEl("order", log) };
  v.startOrder();
  v.moveRow(C, "up");
  v.accept(status({ profiles: status().profiles.slice(0, 2) }));
  assert.strictEqual(v.ordering, false);
  assert.deepStrictEqual(v.messages, [["warning", LIST_CHANGED]]);
  assert.deepStrictEqual(log, ["order", "order"]);
  const w = deferred(), poll = deferred();
  const x = ready({ replies: { set_config: () => w.p, get_status: () => poll.p } });
  x.startOrder();
  x.moveRow(C, "up");
  x.fetch();
  const pending = x.doneOrder();
  poll.resolve(status({ profiles: status().profiles.concat([ROW_D]), unconfigured: [] }));
  await flush();
  w.resolve({ ok: false, errors: [LIST_CHANGED] });
  await pending;
  assert.strictEqual(x.ordering, false);
  assert.deepStrictEqual(x.messages, [["warning", LIST_CHANGED]], "one message, not two");
  // Done with a set that differs from the router's (a status that landed meanwhile): leaves with the wording, sends nothing.
  const z = ready();
  z.startOrder();
  z.moveRow(C, "up");
  z.status = status({ profiles: status().profiles.concat([ROW_D]), unconfigured: [] });
  await z.doneOrder();
  assert.deepStrictEqual([z.ordering, z.calls, z.messages], [false, [], [["warning", LIST_CHANGED]]]);
  // The order mode takes Add out (a new row would change the set the working order holds); a switch's follow-up that
  // shows a changed set still ends the mode.
  const a = ready({ replies: okReplies({ get_status: () => Promise.resolve(status({ profiles: status().profiles.slice(0, 2), enabled: false })) }) });
  a.startOrder();
  assert.strictEqual(find(render(a), (n) => n.data.ref === "esa-add-" + D)[0].data.attrs.disabled, true);
  await a.add({ iccid: D });
  assert.deepStrictEqual(a.calls, []);
  await a.setMaster(false);
  assert.deepStrictEqual([a.ordering, a.messages], [false, [["warning", LIST_CHANGED]]]);
  const y = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: [LIST_CHANGED] }) } });
  y.startOrder();
  y.moveRow(C, "up");
  await y.doneOrder();
  assert.strictEqual(y.ordering, false);
  assert.deepStrictEqual(y.messages, [["warning", LIST_CHANGED]]);
});

test("B1 header: no Save, no Discard, no unsaved hint; the master switch left, Now right", () => {
  const tree = render(ready());
  assert.deepStrictEqual(controls(head(tree)).map((n) => nameOf(n, tree)), ["Automatic switching"]);
  assert.doesNotMatch(text(tree), /Unsaved|Discard/);
  const inDialogs = new Set(find(find(tree, (n) => n.tag === "el-dialog"), (n) => n.tag === "gl-button"));
  assert.strictEqual(find(tree, (n) => n.tag === "gl-button" && text(n) === "Save" && !inDialogs.has(n)).length, 0, "Save only in the Edit dialog");
  assert.doesNotMatch(EN.esim_autoswitch.stale + EN.esim_autoswitch.usage_note, /Save/);
});

// ---- B4: accessibility of the auto-save flows ----
test("B4: names hold in every in-flight state; a switch that applies says nothing; a refusal is said once, never by a live block", async () => {
  const adding = ready({ saving: true, pending: "add:" + D });
  const ordering = ready();
  ordering.startOrder();
  Object.assign(ordering, { saving: true, pending: "order" });
  const removing = ready();
  removing.openRemove(B);
  Object.assign(removing, { saving: true, pending: "remove" });
  const editing = ready();
  editing.openEdit(A);
  Object.assign(editing, { saving: true, pending: "edit" });
  for (const [state, v] of Object.entries({ adding, ordering, removing, editing })) {
    const tree = render(v);
    for (const n of controls(tree)) assert.ok(nameOf(n, tree), state + ": no name on " + n.tag + " " + JSON.stringify(n.data.attrs || {}));
  }
  for (const act of [(v) => v.setMaster(false), (v) => v.setEnabled(C, true)]) {
    const v = ready({ replies: okReplies() });
    await act(v);
    assert.deepStrictEqual([v.announce, v.messages], ["", []], "the switch's state is the feedback, not 'Saved'");
  }
  const r = readyWith(seedStatus({ leave_seed: false }), { replies: okReplies({ get_status: () => Promise.resolve(seedStatus({ leave_seed: true })) }) });
  await r.setRecovery(true);
  assert.deepStrictEqual(r.messages, []);
  assert.doesNotMatch(r.announce, /Saved/);
  for (const act of [(v) => v.setMaster(false), (v) => v.add({ iccid: D }), (v) => { v.startOrder(); v.moveRow(B, "up"); return v.doneOrder(); },
    (v) => { v.openRemove(B); return v.confirmRemove(); }, (v) => { v.openEdit(A); v.form.total_gb = "60"; return v.saveEdit(); }]) {
    const v = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: ["nope"] }) } });
    await act(v);
    assert.deepStrictEqual(v.messages, [["error", "Not saved. nope"]]);
    assert.strictEqual(find(render(v), (n) => n.data.attrs && n.data.attrs.role === "alert" && /nope/.test(text(n))).length, 0);
    assert.doesNotMatch(v.announce, /nope/);
  }
});

test("B4: focus never jumps after a re-poll or a switch that applies; it moves only from a control that went away", async () => {
  const log = [], refs = {};
  for (const k of [A, B, C]) for (const [n, ref] of Object.entries(H.rowRefs(k))) refs[ref] = fakeEl(n + " " + k, log);
  Object.assign(refs, { "esa-master": fakeEl("master", log), "esa-order": fakeEl("order", log), "esa-h-profiles": fakeEl("heading", log) });
  const v = ready({ replies: okReplies() });
  v.$refs = refs;
  v.accept(status({ profiles: [2, 0, 1].map((i) => status().profiles[i]), enabled: false }));
  await v.setEnabled(C, true);
  await v.setMaster(false);
  assert.deepStrictEqual(log, []);
  global.document = { body: {}, activeElement: { isConnected: true, disabled: false } };
  try {
    v.startOrder();
    v.accept(status({ profiles: status().profiles.slice(0, 2) }));
    assert.strictEqual(v.ordering, false);
    assert.deepStrictEqual(log, [], "focus the person moved elsewhere stays there");
    v.startOrder();
    document.activeElement = document.body;
    delete v.$refs["esa-order"];
    v.accept(status({ profiles: status().profiles.slice(0, 1) }));
    assert.deepStrictEqual(log, ["heading"], "from a move button that went away to the profiles heading");
  } finally {
    delete global.document;
  }
});

// ---- Fix round 1 (review-page-astra) ----
const failedFollowUp = () => okReplies({ get_status: () => Promise.reject(new Error("net")) });
const clickRef = (v, ref) => find(render(v), (n) => n.data.ref === ref)[0].data.on.click();

test("V1: after a write whose follow-up get_status fails, reversing it at once sends the reverse request (every action)", async () => {
  const m = ready({ replies: failedFollowUp() });
  find(render(m), (n) => n.data.ref === "esa-master")[0].data.on.change(false);
  await settle();
  assert.deepStrictEqual([m.loadError, m.saving], [true, false]);
  find(render(m), (n) => n.data.ref === "esa-master")[0].data.on.change(true);
  await settle();
  assert.deepStrictEqual(sets(m), [{ partial: true, enabled: false }, { partial: true, enabled: true }], "master");
  const r = readyWith(seedStatus({ leave_seed: false }), { replies: failedFollowUp() });
  await r.setRecovery(true);
  await r.setRecovery(false);
  assert.deepStrictEqual(sets(r), [{ partial: true, leave_seed: true }, { partial: true, leave_seed: false }], "recovery");
  const u = ready({ replies: failedFollowUp() });
  await u.setEnabled(C, true);
  await u.setEnabled(C, false);
  assert.deepStrictEqual(sets(u), [H.reqUse(live(C), true), H.reqUse(Object.assign({}, live(C), { enabled: true }), false)], "Use");
  const e = ready({ replies: failedFollowUp() });
  e.openEdit(A);
  e.form.total_gb = "60";
  e.form.next_reset = "2027-03-01";
  await e.saveEdit();
  e.openEdit(A);
  assert.deepStrictEqual([e.form.total_gb, e.form.next_reset], ["60", "2027-03-01"], "the dialog opens on the acknowledged values");
  e.form.total_gb = "50";
  await e.saveEdit();
  assert.deepStrictEqual(sets(e), [{ partial: true, profiles: [{ iccid: A, total_gb: 60, next_reset: "2027-03-01" }] },
    { partial: true, profiles: [{ iccid: A, total_gb: 50 }] }], "Edit");
  const a = ready({ replies: failedFollowUp() });
  clickRef(a, "esa-add-" + D);
  await settle();
  assert.strictEqual(find(render(a), (n) => n.data.ref === "esa-add-" + D).length, 0, "the added row left the not-managed list");
  assert.strictEqual(find(render(a), (n) => n.tag === "tr" && n.data.key === D).length, 1, "and is a row");
  a.openRemove(D);
  await a.confirmRemove();
  assert.deepStrictEqual(sets(a), [H.reqAdd({ iccid: D }), H.reqRemove(D)], "Add, then Remove");
  const x = ready({ replies: failedFollowUp() });
  x.openRemove(B);
  await x.confirmRemove();
  clickRef(x, "esa-add-" + B);
  await settle();
  assert.deepStrictEqual(sets(x), [H.reqRemove(B), H.reqAdd({ iccid: B })], "Remove, then Add");
  const o = ready({ replies: failedFollowUp() });
  o.startOrder();
  o.moveRow(C, "up");
  await o.doneOrder();
  o.startOrder();
  assert.deepStrictEqual(o.work, [A, C, B], "Change order starts from the acknowledged order");
  o.moveRow(C, "down");
  await o.doneOrder();
  assert.deepStrictEqual(sets(o), [{ partial: true, order: [A, C, B] }, { partial: true, order: [A, B, C] }], "order");
  // The next router reply reconciles: it replaces the local status.
  o.land(o.fetchSeq + 1, status(), false);
  assert.deepStrictEqual([o.view().order, o.loadError], [[A, B, C], false]);
});

test("V2: Done sends nothing when the working order is the entry order, whatever polls reported; it sends only the owner's change", async () => {
  const bac = () => status({ profiles: [1, 0, 2].map((i) => status().profiles[i]) });
  const v = ready({ replies: okReplies() });
  v.startOrder();
  v.accept(bac());
  await v.doneOrder();
  assert.deepStrictEqual([v.ordering, v.calls], [false, []], "moved nothing: nothing sent over B-A-C");
  v.accept(status());
  v.startOrder();
  v.moveRow(C, "up");
  v.moveRow(C, "down");
  v.accept(bac());
  await v.doneOrder();
  assert.deepStrictEqual([v.ordering, v.calls], [false, []], "moves the owner undid: nothing sent");
  v.accept(status());
  v.startOrder();
  v.moveRow(C, "up");
  v.accept(bac());
  await v.doneOrder();
  assert.deepStrictEqual(sets(v), [{ partial: true, order: [A, C, B] }], "a real change goes as the owner's order");
});

test("V3: a late reply closes or marks only the dialog that sent it, if still open; never another (Set usage, Edit, Remove)", async () => {
  const tips = (v) => find(visibleDialog(v), (n) => n.tag === "gl-tips").map(text);
  for (const ok of [true, false]) {
    const u = deferred();
    const v = ready({ replies: okReplies({ set_usage: () => u.p }) });
    v.openUsage(A);
    v.form.total_gb = "1";
    const pending = v.applyUsage();
    v.closeDialog();
    v.openEdit(B);
    v.form.total_gb = "99";
    u.resolve(ok ? { ok: true } : { ok: false, errors: ["nope"] });
    await pending;
    await settle();
    assert.deepStrictEqual([v.dialog && v.dialog.kind, v.dialog && v.dialog.iccid, v.form.total_gb], ["edit", B, "99"], "usage ok=" + ok);
    assert.deepStrictEqual(tips(v), [], "nothing marked in Edit B");
    const w = deferred();
    const x = ready({ replies: okReplies({ set_usage: () => w.p }) });
    x.openUsage(A);
    x.form.total_gb = "1";
    const p2 = x.applyUsage();
    x.closeDialog();
    x.openUsage(B);
    const setBtn = () => find(visibleDialog(x), (n) => n.tag === "gl-button" && text(n) === "Set usage")[0];
    assert.notStrictEqual(setBtn().data.attrs.loading, true, "another usage dialog is not shown as sending");
    w.resolve(ok ? { ok: true } : { ok: false, errors: ["nope"] });
    await p2;
    await settle();
    assert.deepStrictEqual([x.dialog && x.dialog.kind, x.dialog && x.dialog.iccid], ["usage", B]);
    assert.deepStrictEqual(tips(x), [], "nothing marked in usage B");
  }
  for (const ok of [true, false]) {
    for (const start of [(v) => { v.openEdit(A); v.form.roaming_gb = "45"; return v.saveEdit(); }, (v) => { v.openRemove(B); return v.confirmRemove(); }]) {
      const w = deferred();
      const v = ready({ replies: okReplies({ set_config: () => w.p }) });
      const log = [];
      v.$refs = { "esa-edit-save": fakeEl("save", log), "esa-remove-ok": fakeEl("remove", log) };
      const pending = start(v);
      v.closeDialog();
      v.openUsage(C);
      w.resolve(ok ? { ok: true } : { ok: false, errors: ["profile 1.roaming_gb: '45' is above total_gb '40'", "nope"] });
      await pending;
      await settle();
      assert.deepStrictEqual([v.dialog && v.dialog.kind, v.dialog && v.dialog.iccid], ["usage", C], "ok=" + ok);
      assert.strictEqual(v.opener, H.rowRefs(C).actions);
      assert.deepStrictEqual(tips(v), []);
      assert.deepStrictEqual(log, [], "focus is not pulled to a closed dialog's button");
      assert.strictEqual(v.messages.length + (/removed from the list/.test(v.announce) ? 1 : 0), 1, "the result is still said once");
    }
  }
});

// A dialog's DOM for focus tests: the stock .el-dialog box (role=dialog, named by its title) and its controls.
function fakeDialog(doc, log, controls) {
  const el = (name, over) => Object.assign({ name, isConnected: true, disabled: false, focus() { log.push(name); doc.activeElement = this; } }, over || {});
  const box = el("dialog", { attrs: {}, setAttribute(k, val) { this.attrs[k] = String(val); }, getAttribute(k) { return k in this.attrs ? this.attrs[k] : null; },
    querySelectorAll: () => Object.values(btns).filter((b) => !b.disabled) });
  const btns = {};
  for (const c of controls) btns[c] = el(c);
  return { box, btns, ref: { $el: { querySelector: () => box } } };
}

test("V4: while a dialog's request is in flight, focus parks on the dialog, Tab stays in it, Escape waits; then focus returns to the pressed button", async () => {
  const doc = { body: { name: "body" }, activeElement: null };
  doc.activeElement = doc.body;
  global.document = doc;
  try {
    for (const [kind, open, press, okRef] of [
      ["remove", (v) => v.openRemove(B), (v) => v.confirmRemove(), "esa-remove-ok"],
      ["edit", (v) => { v.openEdit(A); v.form.total_gb = "60"; }, (v) => v.saveEdit(), "esa-edit-save"],
      ["usage", (v) => { v.openUsage(A); v.form.total_gb = "1"; }, (v) => v.applyUsage(), "esa-usage-ok"]]) {
      const w = deferred(), log = [], ticks = [];
      const v = ready({ replies: okReplies({ set_config: () => w.p, set_usage: () => w.p }) });
      v.$nextTick = (fn) => ticks.push(fn);
      const run = () => { while (ticks.length) ticks.shift()(); };
      const d = fakeDialog(doc, log, ["cancel", "ok"]);
      v.$refs = { ["esa-dlg-" + kind]: d.ref, [okRef]: d.btns.ok };
      open(v);
      run();
      d.btns.ok.focus();
      log.length = 0;
      const pending = press(v);
      const btns = find(visibleDialog(v), (n) => n.tag === "gl-button");
      assert.ok(btns.every((b) => b.data.attrs.disabled || b.data.attrs.loading), kind + ": every button is disabled or loading");
      assert.ok(find(visibleDialog(v), (n) => n.tag === "el-input").every((n) => n.data.attrs.disabled === true), kind + ": fields locked");
      Object.values(d.btns).forEach((b) => { b.disabled = true; });
      run();
      assert.deepStrictEqual([log, doc.activeElement, d.box.attrs.tabindex], [["dialog"], d.box, "-1"], kind + ": focus parks on the dialog");
      let prevented = 0;
      v.dialogKey({ key: "Tab", shiftKey: false, preventDefault: () => prevented++ }, kind);
      v.dialogKey({ key: "Tab", shiftKey: true, preventDefault: () => prevented++ }, kind);
      assert.deepStrictEqual([prevented, doc.activeElement], [2, d.box], kind + ": Tab stays in the dialog");
      v.dismiss();
      assert.strictEqual(v.dialog && v.dialog.kind, kind, kind + ": Escape waits for the router");
      w.resolve({ ok: false, errors: ["nope"] });
      await pending;
      await settle();
      Object.values(d.btns).forEach((b) => { b.disabled = false; });
      run();
      assert.strictEqual(doc.activeElement, d.btns.ok, kind + ": focus back on the pressed button");
      assert.strictEqual(v.dialog && v.dialog.kind, kind);
    }
  } finally {
    delete global.document;
  }
});

test("V4: Reset usage now? then Save and reset: the Edit dialog comes back in flight and focus parks on it, not on a disabled field", async () => {
  const doc = { body: { name: "body" }, activeElement: null, getElementById: () => ({ disabled: true, focus() {} }) };
  doc.activeElement = doc.body;
  global.document = doc;
  try {
    const w = deferred(), log = [], ticks = [];
    const v = ready({ replies: okReplies({ set_config: () => w.p }) });
    v.$nextTick = (fn) => ticks.push(fn);
    const run = () => { while (ticks.length) ticks.shift()(); };
    const d = fakeDialog(doc, log, []);
    v.$refs = { "esa-dlg-edit": d.ref };
    v.openEdit(B);
    v.form.next_reset = "2027-01-15";
    v.saveEdit();
    const back = v.dialog.back;
    const pending = v.confirmReset();
    v.onDialog(v.dialog, { kind: "confirm" });
    assert.strictEqual(v.dialog, back);
    run();
    assert.strictEqual(doc.activeElement, d.box);
    w.resolve({ ok: true });
    await pending;
  } finally {
    delete global.document;
  }
});

test("V8: header: no visible 'Now'; the status line sits level with the title and 'Updated' with the help line, in every state; a named group", () => {
  const css = (SOURCE.match(/var CSS = \[([\s\S]*?)\]\.join\(""\);/) || [])[1];
  const rule = (sel) => (new RegExp('W \\+ "' + sel.replace(/[.]/g, "\\.") + '\\{([^}]*)\\}').exec(css) || [])[1] || "";
  assert.strictEqual(EN.esim_autoswitch.now, undefined, "the 'Now' label is gone");
  assert.strictEqual(EN.esim_autoswitch.current_profile, "Current profile");
  const states = { managed: status(), seed: seedStatus({ leave_seed: false }), stuck: seedStatus({ recovery_used: true, attempt_id: "1.1" }),
    unmanaged: status({ active_iccid: SEED, active_kind: "unmanaged", active_label: "Other" }), unknown: status({ active_kind: "unknown" }) };
  for (const [name, s] of Object.entries(states)) {
    const tree = render(readyWith(s));
    const left = find(tree, (n) => n.data.staticClass === "esa-head-left")[0];
    const block = find(tree, (n) => n.data.staticClass === "esa-head-now")[0];
    assert.deepStrictEqual([block.data.attrs.role, block.data.attrs["aria-label"]], ["group", "Current profile"], name);
    assert.ok(!/(^|\s)Now(\s|$)/.test(text(head(tree))), name + ": no 'Now' text");
    assert.strictEqual(find(head(tree), (n) => n.data.staticClass === "esa-label").length, 0, name);
    const leftText = find(left, (n) => n.data.staticClass === "esa-strong" || n.data.staticClass === "esa-muted").map((n) => n.data.staticClass);
    const lines = kidsOf(block).map((n) => n.data.staticClass);
    assert.deepStrictEqual(leftText, ["esa-strong", "esa-muted"], name);
    assert.deepStrictEqual(lines.slice(0, 2), ["esa-strong", "esa-fresh"], name + ": status line, then Updated, as title then help");
  }
  // The same line boxes: the status line uses the title's class; Updated the help line's size and height, no margin.
  assert.match(rule(".esa-muted"), /font-size:14px;line-height:1\.5/);
  assert.match(rule(".esa-fresh"), /font-size:14px;line-height:1\.5/);
  assert.doesNotMatch(rule(".esa-fresh"), /margin/);
  // The Seed Profile block stays beside the switch on wide screens; stacked, it sits under it with the usual gap.
  assert.doesNotMatch(css, /is-seed \.esa-head-right\{flex-basis:100%/);
  const narrow = /@media screen and \(max-width:768px\)\{(.*?)"\s*,\s*\n?\s*"@media screen and \(max-width:480px\)/s.exec(SOURCE)[1];
  assert.match(narrow, /\.esa-head-right\{flex:1 1 100%/);
});

test("V5: Rearm stays locked until its refresh settles (one send per attempt); focus that was on it returns to Rearm, else recovery, else master", async () => {
  const stuck = seedStatus({ recovery_used: true, attempt_id: "1765087405.1" });
  const doc = { body: { name: "body" }, activeElement: null };
  global.document = doc;
  try {
    const cases = [["rearm", stuck, ["esa-rearm", "esa-leave", "esa-master"]],
      ["leave", seedStatus({ recovery_used: false }), ["esa-leave", "esa-master"]],
      ["master", status(), ["esa-master"]]];
    for (const [want, after, there] of cases) {
      const g = deferred(), log = [];
      const v = readyWith(stuck, { replies: { rearm_seed: () => Promise.resolve({ ok: true }), get_status: () => g.p } });
      const el = (name) => ({ name, isConnected: true, disabled: false, focus() { log.push(name); doc.activeElement = this; } });
      const rearmBtn = el("rearm");
      v.$refs = { "esa-rearm": rearmBtn };
      doc.activeElement = rearmBtn;
      const pending = v.rearm("1765087405.1");
      await settle();
      assert.deepStrictEqual(v.calls.map((c) => c[0]), ["rearm_seed", "get_status"]);
      assert.strictEqual(v.rearming, true, "locked while the refresh is pending");
      v.rearm("1765087405.1");
      await flush();
      assert.strictEqual(v.calls.filter((c) => c[0] === "rearm_seed").length, 1, "no second send of the same attempt_id");
      doc.activeElement = doc.body; // the loading button is natively disabled: the browser drops its focus
      v.$refs = {};
      for (const r of there) v.$refs[r] = r === "esa-rearm" ? rearmBtn : el(r.slice(4));
      g.resolve(after);
      await pending;
      assert.strictEqual(v.rearming, false);
      assert.deepStrictEqual(log, [want], "focus to " + want);
    }
    // Focus the person moved elsewhere stays there.
    const v = readyWith(stuck, { replies: { rearm_seed: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(stuck) } });
    const log = [];
    const other = { isConnected: true, disabled: false, focus() { log.push("other"); } };
    v.$refs = { "esa-rearm": { isConnected: true, disabled: false, focus() { log.push("rearm"); } } };
    doc.activeElement = other;
    await v.rearm("1765087405.1");
    assert.deepStrictEqual(log, []);
  } finally {
    delete global.document;
  }
});

test("V6: a router error marks an Edit field only when its profile (by the contract's numbering) and field are the ones edited", async () => {
  const capB = "profile 2.roaming_gb: '30' is above total_gb '10': a roaming cap cannot be more than the total";
  const invalid = (v, id) => find(visibleDialog(v), (n) => n.tag === "el-input" && n.data.attrs.id === id)[0].data.attrs["aria-invalid"];
  const summary = (v) => find(visibleDialog(v), (n) => n.tag === "gl-tips").map(text);
  const a = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: [capB] }) } });
  a.openEdit(A);
  a.form.roaming_gb = "5";
  await a.saveEdit();
  assert.strictEqual(invalid(a, "esa-roaming"), "false", "B's cap is not A's field");
  assert.deepStrictEqual(summary(a), ["Not saved. " + capB]);
  const b = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: [capB, "profile 1: total_gb must be a number from 0 to 1000000, or \"\" for none"] }) } });
  b.openEdit(B);
  b.form.roaming_gb = "10";
  await b.saveEdit();
  assert.deepStrictEqual([invalid(b, "esa-roaming"), invalid(b, "esa-total")], ["true", "true"], "stored position 2 and request row 1 are B");
  assert.deepStrictEqual(summary(b), []);
  // Numbered by the stored order when the request went: a poll that reorders meanwhile does not move the error.
  const w = deferred(), poll = deferred();
  const capA = "profile 1.roaming_gb: '45' is above total_gb '40': a roaming cap cannot be more than the total";
  const c = ready({ replies: { set_config: () => w.p, get_status: () => poll.p } });
  c.fetch();
  c.openEdit(A);
  c.form.roaming_gb = "45";
  const pending = c.saveEdit();
  poll.resolve(status({ profiles: [1, 0, 2].map((i) => status().profiles[i]) }));
  await flush();
  w.resolve({ ok: false, errors: [capA, "profile 3.total_gb: 'x' is not a number 0-1000000; profile disabled"] });
  await pending;
  assert.deepStrictEqual(H.order(c.status), [B, A, C], "the held poll was applied");
  assert.strictEqual(invalid(c, "esa-roaming"), "true");
  assert.strictEqual(invalid(c, "esa-total"), "false");
  assert.deepStrictEqual(summary(c), ["Not saved. profile 3.total_gb: 'x' is not a number 0-1000000; profile disabled"]);
  // Without knowing the request, nothing is matched: every error stays in the summary.
  assert.deepStrictEqual(H.refusal({ ok: false, errors: [capB] }, "edit"), { where: "edit", errors: [capB], fields: {} });
});

test("V7: the Remove dialog's in-use sentence follows the latest status while it is open", () => {
  const inUse = EN.esim_autoswitch.remove_in_use;
  const v = ready();
  v.openRemove(B);
  assert.doesNotMatch(removeBody(v), new RegExp(inUse.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")));
  v.accept(status({ active_iccid: B, active_name: "Backup", active_label: "Backup" }));
  assert.ok(removeBody(v).includes(inUse), "the daemon switched to it: the warning shows");
  v.accept(status());
  assert.ok(!removeBody(v).includes(inUse), "and goes when it switched away");
});

test("V3/V4: Set usage's in-flight lock stays on its own dialog; a late refusal never wipes another dialog's refusal", async () => {
  const g = deferred();
  const v = ready({ replies: okReplies({ set_usage: () => Promise.resolve({ ok: true }), get_status: () => g.p }) });
  v.openUsage(A);
  v.form.total_gb = "1";
  const pending = v.applyUsage();
  await settle();
  assert.strictEqual(v.dialog, null, "closed on success; its refresh is still pending");
  v.openEdit(B);
  assert.ok(find(visibleDialog(v), (n) => n.tag === "el-input").every((n) => n.data.attrs.disabled === false), "Edit B's fields are free");
  v.closeDialog();
  v.openUsage(B);
  const dlg = visibleDialog(v);
  assert.ok(find(dlg, (n) => n.tag === "el-input").every((n) => n.data.attrs.disabled === false), "usage B's fields are free");
  assert.strictEqual(find(dlg, (n) => n.tag === "gl-button" && text(n) === "Cancel")[0].data.attrs.disabled, false);
  g.resolve(status());
  await pending;
  const w = deferred();
  const x = ready({ replies: okReplies({ set_usage: () => w.p }) });
  x.openUsage(A);
  x.form.total_gb = "1";
  const p2 = x.applyUsage();
  x.closeDialog();
  x.openEdit(B);
  x.report({ ok: false, errors: ["B's own"] }, "edit", x.dialog);
  w.resolve({ ok: false, errors: ["late"] });
  await p2;
  assert.deepStrictEqual(find(visibleDialog(x), (n) => n.tag === "gl-tips").map(text), ["Not saved. B's own"]);
  assert.deepStrictEqual(x.messages.map((m) => m[1]), ["Not saved. B's own", "Not saved. late"], "the late one is still said once");
});

test("page root: vertical padding matches a stock page (padding 20px 0 puts the title 25 px below the scroll container)", () => {
  const css = (SOURCE.match(/var CSS = \[([\s\S]*?)\]\.join\(""\);/) || [])[1];
  const root = css.match(/"\s*\{([^}]*padding[^}]*)\}"/);
  assert.ok(root, "root rule with padding exists");
  assert.match(root[1], /(^|;)padding-top:20px(;|$)/);
  assert.match(root[1], /(^|;)padding-bottom:20px(;|$)/);
  assert.doesNotMatch(root[1], /(^|;)padding:/, "horizontal padding stays untouched");
});

test("P2 double scroll: the root is a positioned ancestor and every visually hidden rule uses the full clip pattern", () => {
  const css = (SOURCE.match(/var CSS = \[([\s\S]*?)\]\.join\(""\);/) || [])[1];
  assert.match(css, /W \+ "\{[^}]*position:relative[;}]/, "root is position:relative so absolute .esa-sr stays inside the scroll container");
  const clipped = SOURCE.match(/[^"{};]*\{[^}]*clip:rect[^}]*\}/g) || [];
  assert.ok(clipped.length >= 2, "found .esa-sr and the clipped table header");
  const full = ["position:absolute", "width:1px", "height:1px", "margin:-1px", "padding:0", "overflow:hidden",
    "clip:rect(0 0 0 0)", "clip-path:inset(50%)", "white-space:nowrap", "border:0"];
  for (const rule of clipped) {
    for (const decl of full) assert.ok(rule.split(/[{;}]/).includes(decl), rule + " lacks " + decl);
    assert.doesNotMatch(rule, /display:none|visibility:hidden/);
  }
  assert.ok(clipped.some((r) => /\.esa-sr\b/.test(r)));
  assert.ok(clipped.some((r) => /thead/.test(r)));
});

// ---- Save roaming data (main.save_roaming) ----
const SAVE = "Save roaming data";
const saveSwitch = (v) => find(render(v), (n) => n.tag === "gl-switch" && n.data.attrs["aria-label"] === SAVE)[0];
const saving = (on, over) => status(Object.assign({ save_roaming: on }, over || {}));

test("save roaming: the switch follows Automatic switching, shows the router's value, and has a name and a description", () => {
  for (const on of [true, false]) {
    const tree = render(readyWith(saving(on)));
    const sws = find(head(tree), (n) => n.tag === "gl-switch");
    assert.deepStrictEqual(sws.map((n) => nameOf(n, tree)), ["Automatic switching", SAVE], "keyboard order");
    const at = sws[1].data.attrs;
    assert.deepStrictEqual([at.value, at.disabled, at.tabindex], [on, false, 0]);
    assert.strictEqual(text(find(tree, (n) => n.data.attrs && n.data.attrs.id === at["aria-describedby"])),
      "At home, moves on before home use eats into the roaming data.");
  }
  assert.ok(saveSwitch(readyWith(seedStatus({}, { save_roaming: true }))), "on the Seed Profile too");
});

test("save roaming: no switch when the router does not report the setting, and nothing is ever sent", async () => {
  for (const x of [undefined, null, "1", 1]) {
    const v = readyWith(saving(x), { replies: okReplies() });
    assert.strictEqual(saveSwitch(v), undefined, String(x));
    await v.setSaveRoaming(true);
    assert.deepStrictEqual(v.calls, [], String(x));
  }
});

test("save roaming: by click or key it sends only its own setting, shows the new value at once and is locked until the router answers", async () => {
  const key = (k) => ({ key: k, preventDefault() {} });
  const acts = { click: (n) => n.data.on.change(true), Enter: (n) => n.data.nativeOn.keydown(key("Enter")),
    Space: (n) => n.data.nativeOn.keydown(key(" ")) };
  for (const [name, act] of Object.entries(acts)) {
    const g = deferred();
    const v = readyWith(saving(false), { replies: okReplies({ get_status: () => g.p }) });
    act(saveSwitch(v));
    await settle();
    const at = saveSwitch(v).data.attrs;
    assert.deepStrictEqual([at.value, at.disabled, at.tabindex], [true, true, 0], name);
    saveSwitch(v).data.nativeOn.keydown(key("Enter"));
    g.resolve(saving(true));
    await settle();
    assert.deepStrictEqual(sets(v), [{ partial: true, save_roaming: true }], name);
    assert.deepStrictEqual([saveSwitch(v).data.attrs.value, saveSwitch(v).data.attrs.disabled], [true, false], name);
    assert.deepStrictEqual(v.messages, [], name);
  }
});

test("save roaming: after a write whose follow-up fails, turning it back sends the reverse request", async () => {
  const v = readyWith(saving(false), { replies: failedFollowUp() });
  await v.setSaveRoaming(true);
  assert.strictEqual(saveSwitch(v).data.attrs.value, true);
  await v.setSaveRoaming(false);
  assert.deepStrictEqual(sets(v), [{ partial: true, save_roaming: true }, { partial: true, save_roaming: false }]);
});

test("save roaming: a refusal puts the switch back, shows the router's reason once and returns focus to it", async () => {
  const why = "save_roaming needs outage_minutes above 0", log = [];
  const v = readyWith(saving(false), { replies: { set_config: () => Promise.resolve({ ok: false, errors: [why] }) } });
  v.$refs = { [saveSwitch(v).data.ref]: fakeEl("save", log), "esa-master": fakeEl("master", log) };
  saveSwitch(v).data.on.change(true);
  await settle();
  assert.deepStrictEqual([saveSwitch(v).data.attrs.value, saveSwitch(v).data.attrs.disabled], [false, false]);
  assert.deepStrictEqual(v.messages, [["error", "Not saved. " + why]]);
  assert.deepStrictEqual(log, ["save"]);
});

test("save roaming: takes no input while Automatic switching is off, keeps its value, and comes back with it", async () => {
  const v = readyWith(saving(true, { enabled: false }),
    { replies: okReplies({ get_status: () => Promise.resolve(saving(true)) }) });
  const sw = saveSwitch(v);
  assert.deepStrictEqual([sw.data.attrs.value, sw.data.attrs.disabled], [true, true]);
  sw.data.nativeOn.keydown({ key: "Enter", preventDefault() {} });
  await settle();
  assert.deepStrictEqual(v.calls, []);
  await v.setMaster(true);
  assert.deepStrictEqual([saveSwitch(v).data.attrs.value, saveSwitch(v).data.attrs.disabled], [true, false]);
});

test("save roaming: a profile kept for roaming and the spent home data say so in plain words", () => {
  const s = saving(true, { alerts: { roaming_spent: true, fuse: true, exhausted: false } });
  s.profiles[2] = Object.assign({}, s.profiles[2], { enabled: true, state: "roaming_saved" });
  assert.deepStrictEqual(H.rowView(C, 2, H.view(s), s).badge, { key: "state_roaming_saved", tone: "plain" });
  const tree = render(readyWith(s));
  const cells = find(tree, (n) => n.tag === "td" && text(n).trim() === "Kept for roaming");
  assert.strictEqual(cells.length, 1, "the row's state");
  assert.deepStrictEqual(find(tree, (n) => n.tag === "gl-tips").map((n) => [n.data.attrs.state, text(n)]), [
    ["warning", "This profile has used its home data and no other can take over now. Use at home comes out of its roaming data."],
    ["warning", "Too many switches in the last hour. Switching is paused for now."]]);
  assert.match(EN.esim_autoswitch.tip_state, /Kept for roaming: its home data is used, so the rest is saved for trips\. At home it is still used when /);
});

// The bars of row i as the page draws them: what a screen reader hears, and where the home data mark stands (null: none).
function barsOf(v, i) {
  return find(render(v), (n) => n.data.staticClass === "esa-bar").slice(i * 2, i * 2 + 2).map((bar) => {
    const marks = find(bar, (n) => n.data.style && n.data.style.left !== undefined);
    assert.ok(marks.length <= 1 && marks.every((m) => m.data.attrs["aria-hidden"] === "true"), "one silent mark at most");
    const track = find(bar, (n) => n.data.attrs && n.data.attrs.role === "progressbar")[0];
    return { said: track ? track.data.attrs["aria-valuetext"] : null, mark: marks.length ? marks[0].data.style.left : null };
  });
}
const PLAIN = { said: "12.3 of 50.0 GB used", mark: null };
const MARKED = { said: "12.3 of 50.0 GB used, home data ends at 20.0 GB", mark: "40%" };
const limits = (on, total, cap) => {
  const s = saving(on);
  s.profiles[0] = Object.assign({}, s.profiles[0], { total_limit_bytes: total, roaming_limit_bytes: cap });
  return s;
};

test("home data mark: with saving on, the Total bar marks and says where home data ends; the Roaming bar never does", () => {
  const v = readyWith(saving(true));
  assert.deepStrictEqual(barsOf(v, 0), [MARKED, { said: "2.5 of 30.0 GB used", mark: null }]);
  assert.deepStrictEqual(barsOf(readyWith(saving(true, { enabled: false })), 0)[0], MARKED, "it follows the setting, not the master switch");
  assert.deepStrictEqual(barsOf(readyWith(limits(true, 50e9, 0)), 0)[0],
    { said: "12.3 of 50.0 GB used, home data ends at 50.0 GB", mark: "100%" }, "a cap of 0");
});

test("home data mark: none with saving off or not reported, a limit missing, or no home data", () => {
  for (const on of [false, undefined, null, 1]) assert.deepStrictEqual(barsOf(readyWith(saving(on)), 0)[0], PLAIN, String(on));
  for (const [name, total, cap] of [["no cap", 50e9, null], ["cap = total", 50e9, 50e9], ["cap above total", 50e9, 60e9],
    ["no total", null, 30e9], ["total 0", 0, 0], ["total 0, no cap", 0, null]]) {
    const bar = barsOf(readyWith(limits(true, total, cap)), 0)[0];
    assert.strictEqual(bar.mark, null, name);
    assert.doesNotMatch(String(bar.said), /home data/, name);
  }
});

test("home data mark: small limits keep their exact place, and home data above zero is never said to end at 0.0", () => {
  assert.deepStrictEqual(barsOf(readyWith(limits(true, 1.4e6, 0.7e6)), 0)[0],
    { said: "12.3 of 0.0 GB used, home data ends at 0.001 GB", mark: "50%" }, "0.0014 and 0.0007 GB, alike in the form");
  assert.deepStrictEqual(barsOf(readyWith(limits(true, 1e9, 0.99e9)), 0)[0],
    { said: "12.3 of 1.0 GB used, home data ends at 0.010 GB", mark: "1%" });
  assert.deepStrictEqual(barsOf(readyWith(limits(true, 0.4e6, 0.2e6)), 0)[0],
    { said: "12.3 of 0.0 GB used, home data ends at 0.001 GB", mark: "50%" }, "below the finer format too");
});

test("home data mark: it follows the switch at once and goes back when the router refuses", async () => {
  for (const [from, before, after] of [[false, PLAIN, MARKED], [true, MARKED, PLAIN]]) {
    const g = deferred();
    const v = readyWith(saving(from), { replies: { set_config: () => g.p } });
    assert.deepStrictEqual(barsOf(v, 0)[0], before);
    saveSwitch(v).data.on.change(!from);
    await settle();
    assert.deepStrictEqual(barsOf(v, 0)[0], after, "before the router answers");
    g.resolve({ ok: false, errors: ["no"] });
    await settle();
    assert.deepStrictEqual(barsOf(v, 0)[0], before, "after the refusal");
  }
});

test("home data mark: limits edited to the same value leave no home data, before and after the router answers", async () => {
  const g = deferred();
  const v = readyWith(limits(true, 50e9, 16001000000), { replies: { set_config: () => g.p, get_status: () => Promise.resolve(limits(true, 16001000000, 16001000000)) } });
  assert.notStrictEqual(barsOf(v, 0)[0].mark, null);
  v.openEdit(A);
  v.form.total_gb = "16.001";
  v.saveEdit();
  await settle();
  const none = { said: "12.3 of 16.0 GB used", mark: null };
  assert.deepStrictEqual(barsOf(v, 0)[0], none, "while it is saved");
  g.resolve({ ok: true });
  await settle();
  assert.deepStrictEqual(barsOf(v, 0)[0], none, "saved");
});

test("home data mark: it moves at once with limits the owner saves", async () => {
  const g = deferred();
  const v = readyWith(saving(true), { replies: { set_config: () => g.p } });
  v.openEdit(A);
  v.form.roaming_gb = "10";
  v.saveEdit();
  await settle();
  assert.deepStrictEqual(barsOf(v, 0)[0], { said: "12.3 of 50.0 GB used, home data ends at 40.0 GB", mark: "80%" });
  g.resolve({ ok: false, errors: ["no"] });
  await settle();
  assert.deepStrictEqual(barsOf(v, 0)[0], MARKED);
});
