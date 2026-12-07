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
        roaming_limit_bytes: 30000000000, roaming_percent: 8.3, signal: { at: 1799999960, rat: "LTE", rsrp: -97 },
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
  assert.ok(s.includes("Lost service · retry after " + hm(1800001800))); // Q5 ruling: was "Resting until"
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
    assert.strictEqual(v.draft, null);
    const tree = render(v);
    const tags = find(tree, () => true).map((n) => n.tag);
    for (const t of ["gl-switch", "el-input", "el-select", "el-dialog", "GlDropdown"]) assert.ok(!tags.includes(t), t);
    const buttons = find(tree, (n) => n.tag === "gl-button").map(text);
    assert.deepStrictEqual(buttons, ["Try again"]);
    assert.ok(find(tree, (n) => n.tag === "gl-tips" && n.data.attrs.state === "error").length === 1);
  }
});

test("P1: a draft exists only from a good status; a bad reply later keeps the edits but locks Save", () => {
  assert.strictEqual(H.makeDraft({ ok: false }), null);
  assert.strictEqual(H.makeDraft(status({ config_unreadable: true })), null);
  const v = ready();
  v.move(B, -1);
  v.accept({ ok: false, errors: ["x"] });
  assert.strictEqual(v.canEdit, false);
  assert.deepStrictEqual(v.draft.order, [B, A, C]);
  v.accept(status());
  assert.strictEqual(v.canSave, true);
  assert.deepStrictEqual(v.draft.order, [B, A, C]);
});

test("P2: Save with no field edits sends only the order and ICCIDs", () => {
  const v = ready();
  v.move(C, -1);
  assert.deepStrictEqual(H.toParams(v.draft), { profiles: [{ iccid: A }, { iccid: C }, { iccid: B }] });
});

test("P2: an edit sends only the fields changed; rounded display values are never re-sent", () => {
  const v = ready({ status: null });
  v.accept(status({ profiles: status().profiles.map((p) => p.iccid === A ? Object.assign({}, p, { total_limit_bytes: 50000400000 }) : p) }));
  v.openEdit(A);
  assert.strictEqual(v.form.total_gb, "50");
  v.form.roaming_gb = "25";
  v.applyEdit();
  assert.deepStrictEqual(H.toParams(v.draft).profiles[0], { iccid: A, roaming_gb: 25 });
  v.openEdit(A);
  v.form.roaming_gb = "30";
  v.applyEdit();
  assert.deepStrictEqual(H.toParams(v.draft).profiles[0], { iccid: A });
  v.openEdit(C);
  v.form.total_gb = "";
  v.form.repeat = "monthly";
  v.applyEdit();
  assert.deepStrictEqual(H.toParams(v.draft).profiles[2], { iccid: C, total_gb: "", repeat: "monthly" });
  v.setEnabled(C, true);
  assert.strictEqual(H.toParams(v.draft).profiles[2].enabled, true);
  assert.ok(!JSON.stringify(H.toParams(v.draft)).includes("null"));
  assert.ok(!JSON.stringify(H.toParams(v.draft)).includes("name"));
});

test("P2: Add sends the new ICCID with enabled and never a name (names come from the card)", () => {
  const v = ready({ status: null });
  v.accept(status({ unconfigured: [{ iccid: D, name: "Gamma's (x)" }] }));
  v.add({ iccid: D, name: "Gamma's (x)" });
  assert.deepStrictEqual(H.toParams(v.draft).profiles[3], { iccid: D, enabled: true });
  assert.match(text(render(v)), /New, not saved/);
  assert.strictEqual(H.unmanaged(v.status, v.draft).length, 0);
});

test("P3: dialogs address rows by ICCID; a row that disappears closes its dialog with a message", () => {
  const v = ready();
  v.openEdit(C);
  v.move(C, -1);
  v.move(C, -1);
  v.form.total_gb = "12";
  v.applyEdit();
  assert.deepStrictEqual(v.draft.edits[C], { total_gb: "12" });
  assert.deepStrictEqual(v.draft.edits[A], undefined);
  v.openUsage(B);
  v.accept(status({ profiles: status().profiles.filter((p) => p.iccid !== B) }));
  assert.strictEqual(v.dialog, null);
  assert.deepStrictEqual(v.messages.map((m) => m[0]), ["warning"]);
});

test("P4: while saving, inputs, reorder and Save are locked; success saves exactly the payload sent", async () => {
  let resolve;
  const saved = status();
  saved.profiles = [saved.profiles[0], saved.profiles[2], saved.profiles[1]];
  const v = ready({ replies: { set_config: () => new Promise((r) => { resolve = r; }), get_status: () => Promise.resolve(saved) } });
  v.openEdit(A);
  v.form.total_gb = "60";
  v.applyEdit();
  v.move(C, -1);
  const pending = v.save();
  assert.strictEqual(v.saving, true);
  const tree = render(v);
  const save = find(tree, (n) => n.tag === "gl-button" && text(n) === "Save")[0];
  assert.strictEqual(save.data.attrs.disabled, true);
  assert.strictEqual(find(tree, (n) => n.data.staticClass === "esa-move-btn" && !n.data.attrs.disabled).length, 0);
  assert.strictEqual(find(tree, (n) => n.data.ref === "esa-order")[0].data.attrs.disabled, true);
  for (const dd of find(tree, (n) => n.tag === "GlDropdown")) assert.strictEqual(dd.data.attrs.disabled, true);
  for (const sw of find(tree, (n) => n.tag === "gl-switch")) assert.strictEqual(sw.data.attrs.disabled, true);
  v.move(A, 1);
  v.openEdit(B);
  v.toggleOrdering();
  v.moveRow(B, "up");
  assert.deepStrictEqual(v.draft.order, [A, C, B]);
  assert.strictEqual(v.ordering, false);
  assert.strictEqual(v.dialog, null);
  v.poll();
  assert.strictEqual(v.calls.filter((c) => c[0] === "get_status").length, 0);
  await new Promise((r) => setImmediate(r));
  resolve({ ok: true });
  await pending;
  assert.deepStrictEqual(v.calls[0], ["set_config", { profiles: [{ iccid: A, total_gb: 60 }, { iccid: C }, { iccid: B }] }]);
  assert.strictEqual(v.saving, false);
  assert.deepStrictEqual(v.draft.edits, {});
  assert.deepStrictEqual(v.draft.baseOrder, [A, C, B]);
  assert.strictEqual(H.isDirty(v.draft), false);
});

test("P4: afterSave keeps an edit made after the payload was built; a refusal keeps every edit", async () => {
  const s = status();
  const d = H.makeDraft(s);
  d.edits[A] = { total_gb: "60" };
  const sent = H.toParams(d);
  d.edits[A] = { total_gb: "70" };
  assert.deepStrictEqual(H.afterSave(d, sent).edits, { [A]: { total_gb: "70" } });
  const v = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: ["profile 1: x"] }),
    get_status: () => Promise.resolve(status()) } });
  v.setEnabled(C, true);
  await v.save();
  assert.deepStrictEqual(v.draft.edits[C], { enabled: true });
  assert.deepStrictEqual(v.messages[0], ["error", "Not saved. profile 1: x"]);
});

test("P4: polling never overwrites unsaved edits; it follows the router when clean", () => {
  const v = ready();
  v.setEnabled(C, true);
  v.accept(status({ enabled: false }));
  // Flipped by the G1(a) ruling: the master switch was not edited, so the draft follows the router (was: stays true).
  assert.strictEqual(v.draft.enabled, false);
  assert.deepStrictEqual(v.draft.edits[C], { enabled: true });
  assert.strictEqual(H.isDirty(v.draft), true);
  const w = ready();
  w.accept(status({ enabled: false, profiles: status().profiles.slice().reverse() }));
  assert.strictEqual(w.draft.enabled, false);
  assert.deepStrictEqual(w.draft.order, [C, B, A]);
  const d = H.rebase(Object.assign(H.makeDraft(status()), { enabled: false }),
    status({ profiles: status().profiles.concat([{ iccid: D, name: "x", enabled: true, state: "ready", total_bytes: 0, roaming_bytes: 0 }]) }));
  assert.deepStrictEqual(d.order, [A, B, C, D]);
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

test("P6: a reset date of today or earlier asks first, in a stock el-dialog; Cancel sends nothing", async () => {
  const v = ready({ replies: { set_config: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(status()) } });
  v.openEdit(B);
  v.form.next_reset = "2027-01-15";
  v.applyEdit();
  v.save();
  assert.deepStrictEqual(v.dialog, { kind: "confirm", names: ["Backup"] });
  assert.strictEqual(v.calls.length, 0);
  const dlg = find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0];
  assert.match(text(dlg), /The reset date of Backup is today or earlier/);
  assert.ok(!/confirm\(/.test(SOURCE));
  v.closeDialog();
  assert.strictEqual(v.calls.length, 0);
  v.openEdit(B);
  v.form.next_reset = "2027-01-16";
  v.applyEdit();
  assert.deepStrictEqual(H.resetsNow(v.draft, v.status), []);
});

test("P7: unsaved changes show beside Save, with Discard; Discard returns to the router's values", () => {
  const v = ready();
  assert.doesNotMatch(text(render(v)), /Unsaved changes/);
  v.draft.enabled = false;
  const s = text(find(render(v), (n) => n.data.staticClass === "esa-save"));
  assert.match(s, /Unsaved changes/);
  assert.match(s, /Discard/);
  v.discard();
  assert.strictEqual(v.draft.enabled, true);
  assert.strictEqual(H.isDirty(v.draft), false);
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
  const s = status(), d = H.makeDraft(s);
  const r = H.rowView(B, 1, d, s);
  assert.deepStrictEqual([r.position, r.count, r.last4, r.name], [2, 3, "…0022", "Backup"]);
  assert.deepStrictEqual(r.badge, { key: "state_cooldown", values: { time: hm(1800001800) }, tone: "warning" });
  assert.strictEqual(r.total.tone, "full");
  assert.strictEqual(r.total.percent, 100);
  assert.strictEqual(r.roaming.limit, null);
  assert.strictEqual(r.signal, null);
  const a = H.rowView(A, 0, d, s);
  assert.deepStrictEqual(a.signal, { word: "good", bars: 3, tone: "success", rat: "LTE", time: hm(1799999960), rsrp: -97 });
  assert.deepStrictEqual(a.reset, { date: "6 Feb", repeat: "monthly" });
  assert.deepStrictEqual([0, 1, 2, 4, 9].map((n) => [H.signalView(n, {}).bars, H.signalView(n, {}).tone]),
    [[0, "error"], [1, "error"], [2, "warning"], [4, "success"], [4, "success"]]);
  assert.strictEqual(H.rowView(C, 2, d, s).reset, null);
  d.edits[A] = { total_gb: "100" };
  assert.strictEqual(H.rowView(A, 0, d, s).total.limit, 100e9);
  assert.strictEqual(H.rowView(A, 0, d, s).changed, true);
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
  for (const k of ["stock_cap", "exhausted", "fuse", "no_interface", "unmanaged"]) used.add("alert_" + k);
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
  const dirty = ready();
  dirty.move(B, -1);
  const edit = ready();
  edit.openEdit(A);
  const usage = ready();
  usage.openUsage(A);
  const confirm = ready();
  confirm.dialog = { kind: "confirm", names: ["Backup"] };
  const saving = ready({ saving: true });
  const ordering = ready();
  ordering.toggleOrdering();
  const failed = vm({ loading: false });
  failed.accept({ ok: false, errors: ["x"] });
  const removing = ready();
  removing.openRemove(A);
  const removed = ready();
  removed.openRemove(B);
  removed.confirmRemove();
  // Q3: a recovery edit dropped when the card left the Seed Profile (the quiet line by Save).
  const dropped = readyWith(seedStatus({ leave_seed: false }));
  dropped.draft.leaveSeed = true;
  dropped.accept(status());
  return { clean, dirty, edit, usage, confirm, saving, ordering, failed, removing, removed, dropped };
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
  v.toggleOrdering();
  const ord = render(v);
  const ordNames = controls(ord).map((n) => nameOf(n, ord));
  for (const want of ["Move Travel EU up", "Move Travel EU down", "Move Spare down", "Done"]) assert.ok(ordNames.includes(want), want);
  assert.deepStrictEqual(H.rowLabels("X", 2, 4).actions, { key: "actions_label", values: { name: "X" } });
  assert.deepStrictEqual(H.rowView(B, 1, H.makeDraft(status()), status()).labels.up,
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
  v.move(C, -1);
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
  v.applyEdit();
  v.save();
  assert.strictEqual(v.opener, "esa-save");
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
  v.applyEdit();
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

test("T4: a refused save or usage stays listed in a role=alert region until the next attempt, Discard or close", async () => {
  assert.strictEqual(H.refusal({ ok: true }, "save"), null);
  assert.deepStrictEqual(H.refusal({ ok: false, errors: ["a", "b"] }, "save"), { where: "save", errors: ["a", "b"] });
  assert.deepStrictEqual(H.refusal(null, "usage"), { where: "usage", errors: [] });
  let reply = { ok: false, errors: ["profile 1: x", "profile 2: y"] };
  const v = ready({ replies: { set_config: () => Promise.resolve(reply), get_status: () => Promise.resolve(status()),
    set_usage: () => Promise.resolve({ ok: false }) } });
  v.setEnabled(C, true);
  await v.save();
  const alerts = () => find(render(v), (n) => n.data.attrs && n.data.attrs.role === "alert");
  const lines = find(alerts(), (n) => n.tag === "gl-tips").map((n) => n.data.attrs.tips);
  assert.ok(lines.includes("Not saved. profile 1: x") && lines.includes("Not saved. profile 2: y"));
  v.discard();
  assert.strictEqual(v.refused, null);
  v.openUsage(A);
  v.form.total_gb = "3";
  await v.applyUsage();
  assert.ok(v.dialog);
  assert.match(text(find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)), /Not saved\./);
  v.closeDialog();
  assert.strictEqual(v.refused, null);
  reply = { ok: true };
  v.setEnabled(C, true);
  v.refused = { where: "save", errors: ["old"] };
  await v.save();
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

test("T5: announcements for stale and back, a switch, a drag, Discard and Save; none on first load", async () => {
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
  v.moveRow(A, "down");
  v.moveRow(A, "down");
  assert.strictEqual(v.announce, "Travel EU moved to position 3 of 3.");
  v.discard();
  assert.strictEqual(v.announce, "Changes discarded.");
  v.discard();
  assert.strictEqual(v.announce.trim(), "Changes discarded.");
  assert.notStrictEqual(v.announce, "Changes discarded.");
  v.setEnabled(C, true);
  const before = v.announce;
  await v.save();
  assert.strictEqual(v.announce, before, "Saved is spoken by the stock role=alert message only");
  assert.deepStrictEqual(v.messages[v.messages.length - 1], ["success", "Saved. The router uses the new settings within a minute."]);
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

test("reorder mode: Change order shows move buttons first in each row, hides the menu, locks Use; Done keeps the order unsaved", () => {
  const v = ready();
  let tree = render(v);
  const btn = () => find(render(v), (n) => n.data.ref === "esa-order")[0];
  assert.strictEqual(btn().data.slot, "header");
  assert.strictEqual(text(btn()), "Change order");
  assert.strictEqual(find(tree, (n) => n.data.staticClass === "esa-move-btn").length, 0);
  assert.ok(!/drag|Drag/.test(JSON.stringify(EN)) && !/GlDraggableSort|esa-handle/.test(SOURCE));
  btn().data.on.click();
  assert.strictEqual(text(btn()), "Done");
  tree = render(v);
  const rows = find(tree, (n) => n.data.staticClass === "esa-row");
  const first = find(rows[0], (n) => n.data.staticClass === "esa-c-ord")[0].children[0].children[0];
  assert.strictEqual(first.data.staticClass, "esa-move");
  const moves = find(tree, (n) => n.data.staticClass === "esa-move-btn");
  assert.deepStrictEqual(moves.map((n) => [n.data.attrs["aria-label"], n.data.attrs.disabled]),
    [["Move Travel EU up", true], ["Move Travel EU down", false], ["Move Backup up", false], ["Move Backup down", false],
      ["Move Spare up", false], ["Move Spare down", true]]);
  assert.strictEqual(find(tree, (n) => n.tag === "GlDropdown").length, 0);
  for (const sw of find(rows, (n) => n.tag === "gl-switch")) assert.strictEqual(sw.data.attrs.disabled, true);
  const log = [];
  v.$refs = { [H.rowRefs(A).up]: fakeEl("A up", log), [H.rowRefs(A).down]: fakeEl("A down", log),
    [H.rowRefs(C).up]: fakeEl("C up", log), [H.rowRefs(C).down]: fakeEl("C down", log) };
  moves[1].data.on.click();
  assert.deepStrictEqual(v.draft.order, [B, A, C]);
  assert.strictEqual(v.announce, "Travel EU moved to position 2 of 3.");
  assert.deepStrictEqual(log, ["A down"]);
  v.moveRow(A, "down");
  assert.deepStrictEqual(v.draft.order, [B, C, A]);
  assert.deepStrictEqual(log, ["A down", "A up"]);
  v.moveRow(C, "up");
  v.moveRow(C, "up");
  assert.deepStrictEqual(v.draft.order, [C, B, A]);
  assert.deepStrictEqual(log.slice(2), ["C down", "C down"]);
  assert.match(text(find(render(v), (n) => n.data.staticClass === "esa-sr")), /Spare moved to position 1 of 3/);
  btn().data.on.click();
  assert.strictEqual(v.ordering, false);
  assert.strictEqual(H.isDirty(v.draft), true);
  assert.match(text(find(render(v), (n) => n.data.staticClass === "esa-save")), /Unsaved changes/);
  v.toggleOrdering();
  v.discard();
  assert.strictEqual(v.ordering, false);
  assert.deepStrictEqual(v.draft.order, [A, B, C]);
});

test("L4: narrow widths stack each row from a container query and the panel's 768 px breakpoint; header kept for readers", () => {
  const css = (SOURCE.match(/var CSS = \[([\s\S]*?)\]\.join\(""\);/) || [])[1];
  assert.ok(/"@container esa-profiles \(max-width:760px\)\{" \+ STACK/.test(css));
  assert.ok(/"@media screen and \(max-width:768px\)\{" \+ STACK/.test(css));
  const stack = (SOURCE.match(/var STACK = \[([\s\S]*?)\]\.map/) || [])[1];
  assert.match(stack, /\.esa-table thead\{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect/);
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

test("L5: after Save or Discard, focus moves to a control still there, unless it already moved elsewhere", async () => {
  assert.strictEqual(H.focusAfterSave(true), "esa-master");
  assert.strictEqual(H.focusAfterSave(false), "esa-save");
  const log = [];
  let reply = { ok: true };
  const v = ready({ replies: { set_config: () => Promise.resolve(reply), get_status: () => Promise.resolve(status()) } });
  const master = fakeEl("master", log), save = fakeEl("save", log, { contains: (x) => x === save });
  v.$refs = { "esa-master": { $el: master }, "esa-save": { $el: save } };
  assert.strictEqual(find(render(v), (n) => n.tag === "gl-switch")[0].data.ref, "esa-master");
  const body = {};
  global.document = { activeElement: body, body };
  v.setEnabled(C, true);
  await v.save();
  assert.deepStrictEqual(log, ["master"]);
  reply = { ok: false, errors: ["x"] };
  v.setEnabled(C, true);
  await v.save();
  assert.deepStrictEqual(log, ["master", "save"]);
  v.discard();
  assert.deepStrictEqual(log, ["master", "save", "master"]);
  global.document = { activeElement: { name: "elsewhere", isConnected: true }, body };
  v.setEnabled(C, true);
  v.discard();
  delete global.document;
  assert.strictEqual(log.length, 3);
});

test("L1: Change order shows only with two or more rows; each state is a dot and a word; signal bars light by level", () => {
  const one = vm({ loading: false });
  one.accept(status({ profiles: [status().profiles[0]] }));
  assert.strictEqual(find(render(one), (n) => n.data.ref === "esa-order").length, 0);
  const tree = render(ready());
  const states = find(tree, (n) => n.data.staticClass === "esa-state").map((n) => [n.data.class, text(n)]);
  assert.deepStrictEqual(states, [["is-success", "In use"], ["is-warning", "Lost service · retry after " + hm(1800001800)], ["is-plain", "Off"]]);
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
    v.applyEdit();
    v.setEnabled(A, false);
    const row = H.toParams(v.draft).profiles.find((r) => r.iccid === A);
    assert.deepStrictEqual(row, { iccid: A, total_gb: 75, enabled: false }, JSON.stringify(c.over));
  }
  // An added card profile has no status row: not known yet, and its payload has no home_mcc either.
  const v = ready();
  v.add({ iccid: D, name: "New plan" });
  v.openEdit(D);
  assert.match(text(render(v)), /Home network: not known yet/);
  v.form.total_gb = "5";
  v.applyEdit();
  assert.deepStrictEqual(H.toParams(v.draft).profiles.find((r) => r.iccid === D), { iccid: D, enabled: true, total_gb: 5 });
  // toParams sends only the page's own fields, whatever a draft holds.
  const d = H.makeDraft(status());
  d.edits[A] = { home_mcc: "234", total_gb: "1" };
  assert.deepStrictEqual(H.toParams(d).profiles[0], { iccid: A, total_gb: 1 });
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
  for (const k of ["state_active", "state_ready", "state_exhausted", "state_roaming_capped", "state_cooldown_plain",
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
    ["Report a problem", "https://github.com/designorant/gl-esim-autoswitch/issues/new"],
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

test("G1a: an order change after switching was turned off elsewhere does not turn it back on", async () => {
  const v = ready({ replies: { set_config: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(status({ enabled: false })) } });
  v.move(C, -1);
  v.accept(status({ enabled: false }));
  assert.strictEqual(v.draft.enabled, false);
  assert.strictEqual(H.isDirty(v.draft), true);
  await v.save();
  assert.deepStrictEqual(v.calls[0], ["set_config", { profiles: [{ iccid: A }, { iccid: C }, { iccid: B }] }]);
});

test("K2 set_config: enabled goes only when the owner changed the master switch; leave_seed only when they changed that one", async () => {
  const seed = { leave_seed: false, recovery_used: false };
  // Order only (and a profile edit): neither setting is sent.
  const v = readyWith(status({ seed }));
  v.move(C, -1);
  v.openEdit(A);
  v.form.roaming_gb = "25";
  v.applyEdit();
  let params = H.toParams(v.draft);
  assert.ok(!("enabled" in params) && !("leave_seed" in params), JSON.stringify(params));
  await v.save();
  assert.ok(!("enabled" in v.calls[0][1]) && !("leave_seed" in v.calls[0][1]), "the request carries neither");
  // Master switch only.
  const m = readyWith(status({ seed }));
  m.draft.enabled = false;
  params = H.toParams(m.draft);
  assert.strictEqual(params.enabled, false);
  assert.ok(!("leave_seed" in params));
  // Recovery switch only.
  const l = readyWith(status({ seed }));
  l.draft.leaveSeed = true;
  params = H.toParams(l.draft);
  assert.strictEqual(params.leave_seed, true);
  assert.ok(!("enabled" in params));
  // After a save of the master switch, the saved value is the base: the next save sends it no more.
  const after = H.afterSave(m.draft, H.toParams(m.draft));
  assert.strictEqual(after.baseEnabled, false);
  assert.ok(!("enabled" in H.toParams(after)));
  // Changing it back to the router's value is no change.
  m.draft.enabled = true;
  assert.ok(!("enabled" in H.toParams(m.draft)));
});

test("G1a: a setting the owner changed is kept across polls and sent; an untouched leave_seed is never sent", () => {
  const seed = (on) => ({ leave_seed: on, recovery_used: false });
  // Q3 ruling: the recovery switch is edited only on the Seed Profile (elsewhere a recovery edit is dropped), so the
  // replies are on the Seed Profile.
  const v = vm({ loading: false });
  v.accept(seedStatus(seed(false)));
  v.draft.enabled = false;
  v.accept(seedStatus(seed(true)));
  assert.strictEqual(v.draft.enabled, false);
  assert.strictEqual(v.draft.leaveSeed, true, "untouched leave_seed follows the router");
  assert.ok(!("leave_seed" in H.toParams(v.draft)));
  assert.strictEqual(H.toParams(v.draft).enabled, false);
  assert.ok(!("leave_seed" in H.toParams(v.draft)));
  v.draft.leaveSeed = false;
  v.accept(seedStatus(seed(true)));
  assert.strictEqual(H.toParams(v.draft).leave_seed, false);
  // Changed elsewhere to the owner's own value: nothing left to send, no conflict.
  v.accept(seedStatus(seed(false), { enabled: false }));
  assert.strictEqual(H.isDirty(v.draft), false);
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), []);
});

test("G1b: a blank cap left alone never sends \"\" after a cap was set elsewhere (Sol's scenario)", async () => {
  const blank = withProfile(C, { total_limit_bytes: undefined });
  const v = vm({ loading: false, replies: { set_config: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(blank) } });
  v.accept(blank);
  v.openEdit(C);
  assert.strictEqual(v.form.total_gb, "");
  v.accept(withProfile(C, { total_limit_bytes: 50e9 }));
  v.form.repeat = "monthly";
  v.applyEdit();
  assert.strictEqual(v.dialog, null);
  assert.deepStrictEqual(v.draft.edits[C], { repeat: "monthly" });
  await v.save();
  const row = v.calls[0][1].profiles.find((r) => r.iccid === C);
  assert.deepStrictEqual(row, { iccid: C, repeat: "monthly" });
  assert.ok(!("total_gb" in row));
});

test("G1c: a field edited in the dialog that changed elsewhere since it opened is marked and not applied", () => {
  const v = ready();
  v.openEdit(C);
  v.accept(withProfile(C, { total_limit_bytes: 20e9 }));
  v.form.total_gb = "15";
  v.applyEdit();
  assert.strictEqual(v.dialog.kind, "edit", "stays open");
  assert.deepStrictEqual(v.formErrors, { total_gb: "err_conflict" });
  assert.strictEqual(v.draft.edits[C], undefined);
  const tree = render(v);
  assert.match(text(find(tree, (n) => n.data.attrs && n.data.attrs.id === "esa-total-err")),
    /Changed elsewhere since you opened this\. Reload to see the current values\./);
  assert.strictEqual(find(tree, (n) => n.tag === "el-input" && n.data.attrs.id === "esa-total")[0].data.attrs["aria-invalid"], "true");
  // Typing the value set elsewhere is no conflict and no edit.
  v.form.total_gb = "20";
  v.applyEdit();
  assert.strictEqual(v.dialog, null);
  assert.deepStrictEqual(v.draft.edits[C] || {}, {});
});

test("G1c: Save stops with the notice when an applied edit changed on the router meanwhile; nothing is sent", async () => {
  const v = ready({ replies: { set_config: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(status()) } });
  v.openEdit(C);
  v.form.total_gb = "15";
  v.applyEdit();
  v.accept(withProfile(C, { total_limit_bytes: 20e9 }));
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), [{ iccid: C, field: "total_gb" }]);
  await v.save();
  assert.strictEqual(v.calls.length, 0);
  const alert = find(render(v), (n) => n.data.attrs && n.data.attrs.role === "alert" && /Changed elsewhere/.test(text(n)));
  assert.strictEqual(alert.length, 1);
  assert.strictEqual(find(alert[0], (n) => n.tag === "gl-tips")[0].data.attrs.state, "warning");
  v.discard();
  assert.strictEqual(v.refused, null);
});

test("G1c: a reorder elsewhere while the owner's order is unsaved is a conflict; an added profile is not", () => {
  const v = ready();
  v.move(C, -1);
  v.accept(status({ profiles: status().profiles.concat([{ iccid: D, name: "x", enabled: true, state: "ready", total_bytes: 0, roaming_bytes: 0 }]) }));
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), []);
  const p = status().profiles;
  v.accept(status({ profiles: [p[1], p[0], p[2]] }));
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), [{ field: "order" }]);
  v.save();
  assert.strictEqual(v.calls.length, 0);
  assert.strictEqual(v.refused.conflict, true);
});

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

test("G4: the switch is part of the draft and Save sends leave_seed; Discard puts it back; locked while saving", async () => {
  const s = seedStatus({ leave_seed: false }); // M7: the switch shows on the Seed Profile only
  let resolve;
  const v = readyWith(s, { replies: { set_config: () => new Promise((r) => { resolve = r; }), get_status: () => Promise.resolve(s) } });
  const sw = () => find(render(v), (n) => n.tag === "gl-switch" && n.data.attrs["aria-label"] === "Leave the Seed Profile automatically")[0];
  sw().data.on.change(true);
  assert.strictEqual(v.draft.leaveSeed, true);
  assert.strictEqual(H.isDirty(v.draft), true);
  assert.match(text(find(render(v), (n) => n.data.staticClass === "esa-save")), /Unsaved changes/);
  v.discard();
  assert.strictEqual(v.draft.leaveSeed, false);
  sw().data.nativeOn.keydown({ key: " ", preventDefault() {} });
  assert.strictEqual(v.draft.leaveSeed, true);
  const pending = v.save();
  assert.strictEqual(sw().data.attrs.disabled, true);
  await new Promise((r) => setImmediate(r));
  resolve({ ok: true });
  await pending;
  assert.deepStrictEqual(v.calls[0], ["set_config", { profiles: [{ iccid: A }, { iccid: B }, { iccid: C }], leave_seed: true }]);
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
  // A failed save keeps its live alert block.
  const save = ready({ replies: { set_config: () => Promise.resolve({ ok: false, errors: ["bad"] }), get_status: () => Promise.resolve(status()) } });
  save.move(C, -1);
  await save.save();
  assert.strictEqual(find(render(save), (n) => n.data.attrs && n.data.attrs.role === "alert" && /Not saved/.test(text(n))).length, 1);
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
  v.add(s.unconfigured[1]);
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
  v.add(s.unconfigured[0]);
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

// ---- M1: Remove from list (a draft change; set_config's `remove`) ----

function removeRow(v, iccid) {
  v.openRemove(iccid);
  assert.strictEqual(v.dialog.kind, "remove");
  v.confirmRemove();
}
const saveOk = () => ({ set_config: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(status()) });

test("M1 payload: removing one profile sends `remove` with its ICCID and leaves it out of `profiles`", async () => {
  const v = ready({ replies: saveOk() });
  removeRow(v, B);
  assert.deepStrictEqual(v.draft.order, [A, C], "the row leaves the table at once");
  assert.strictEqual(H.isDirty(v.draft), true);
  assert.deepStrictEqual(H.toParams(v.draft), { profiles: [{ iccid: A }, { iccid: C }], remove: [B] });
  await v.save();
  assert.deepStrictEqual(v.calls[0], ["set_config", { profiles: [{ iccid: A }, { iccid: C }], remove: [B] }]);
  assert.deepStrictEqual(v.draft.removed, {}, "the saved removal is no longer pending");
});

test("M1 payload: remove plus a reorder sends both; the removed row is never in `profiles`; a poll keeps the removal", () => {
  const v = ready();
  removeRow(v, A);
  v.move(C, -1);
  v.accept(status());
  assert.deepStrictEqual(v.draft.order, [C, B], "a poll does not bring the removed row back");
  const params = H.toParams(v.draft);
  assert.deepStrictEqual(params, { profiles: [{ iccid: C }, { iccid: B }], remove: [A] });
  assert.ok(!params.profiles.some((r) => r.iccid === A));
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), []);
});

test("M1 payload: remove then Undo sends nothing; Discard restores; a removed row's edits are dropped", async () => {
  const v = ready({ replies: saveOk() });
  v.openEdit(B);
  v.form.total_gb = "33";
  v.applyEdit();
  removeRow(v, B);
  assert.strictEqual(v.draft.edits[B], undefined, "its edits go with it");
  v.undoRemove(B);
  assert.deepStrictEqual(v.draft.order, [A, B, C], "back at its place");
  assert.deepStrictEqual(v.draft.removed, {});
  assert.strictEqual(H.isDirty(v.draft), false);
  await v.save();
  assert.strictEqual(v.calls.length, 0, "nothing to send");
  removeRow(v, C);
  v.discard();
  assert.deepStrictEqual(v.draft.order, [A, B, C]);
  assert.deepStrictEqual(v.draft.removed, {});
  // A profile added in this draft and removed again is only un-added: no dialog, no `remove`.
  v.add({ iccid: D, name: "New plan" });
  v.openRemove(D);
  assert.strictEqual(v.dialog, null);
  assert.deepStrictEqual(v.draft.order, [A, B, C]);
  assert.ok(!("remove" in H.toParams(v.draft)));
  assert.strictEqual(H.isDirty(v.draft), false);
});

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
  assert.deepStrictEqual(v.draft.order, [A, B, C]);
  assert.strictEqual(H.isDirty(v.draft), false);
  assert.strictEqual(v.opener, H.rowRefs(B).actions, "Cancel returns focus to the row's ⋯ trigger");
  v.openRemove(A);
  dlg = find(render(v), (n) => n.tag === "el-dialog" && n.data.attrs.visible)[0];
  assert.match(text(dlg.children[0]), /It is the profile in use: the daemon will not switch away from it\./);
  v.confirmRemove();
  assert.strictEqual(v.opener, "esa-h-profiles", "after removal focus goes to the profiles heading");
  assert.match(v.announce, /Travel EU will be removed from the list when you save\./);
});

test("M1 not managed list: a pending removal shows there with 'Will be removed on Save' and a named Undo, even when the card is unknown", () => {
  const v = ready();
  removeRow(v, B);
  const card = () => find(render(v), (n) => n.tag === "gl-card" && /not managed yet/.test(text(n)))[0];
  const s = text(card());
  assert.match(s, /Backup/);
  assert.match(s, /Will be removed on Save/);
  assert.match(s, /New plan/, "the card's own unmanaged profiles stay listed");
  const undo = find(card(), (n) => n.tag === "gl-button" && text(n) === "Undo")[0];
  assert.strictEqual(undo.data.attrs["aria-label"], "Undo removing Backup");
  assert.strictEqual(find(render(v), (n) => n.tag === "tr" && n.data.key === B).length, 0, "not in the table");
  undo.data.on.click();
  assert.match(v.announce, /Backup is back in the list\./);
  assert.deepStrictEqual(v.draft.order, [A, B, C]);
  const u = readyWith(status({ card_known: false, unconfigured: [] }));
  removeRow(u, C);
  const t = text(find(render(u), (n) => n.tag === "gl-card" && /not managed yet/.test(text(n)))[0]);
  assert.match(t, /Spare/);
  assert.match(t, /Will be removed on Save/);
  assert.match(t, /could not be read/);
});

test("M1 names: the menu's third item is 'Remove from list', named after its profile; the dialog and Undo have names", () => {
  const tree = render(ready());
  const dd = find(tree, (n) => n.tag === "GlDropdown")[1];
  const items = find(dd, (n) => (n.data.attrs || {}).role === "menuitem");
  assert.deepStrictEqual(items.map(text), ["Edit", "Set usage", "Remove from list"]);
  assert.strictEqual(items[2].data.attrs["aria-label"], "Remove Backup from the list");
  const v = ready();
  removeRow(v, B);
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

test("M3 (Astra): only the master switch changed, a reorder elsewhere is adopted: no conflict, the payload has the router's order", async () => {
  const p = status().profiles;
  const v = ready({ replies: saveOk() });
  v.draft.enabled = false;
  v.accept(status({ profiles: [p[1], p[0], p[2]] }));
  assert.deepStrictEqual(v.draft.order, [B, A, C]);
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), []);
  await v.save();
  assert.deepStrictEqual(v.calls[0], ["set_config", { enabled: false, profiles: [{ iccid: B }, { iccid: A }, { iccid: C }] }]);
});

test("M3: a field edit or a removal is not an order edit; each poll's order is the one sent", () => {
  const p = status().profiles;
  const v = ready();
  v.setEnabled(C, true);
  v.accept(status({ profiles: [p[2], p[0], p[1]] }));
  assert.deepStrictEqual(H.toParams(v.draft).profiles.map((r) => r.iccid), [C, A, B]);
  v.accept(status({ profiles: [p[1], p[2], p[0]] }));
  assert.deepStrictEqual(H.toParams(v.draft).profiles, [{ iccid: B }, { iccid: C, enabled: true }, { iccid: A }]);
  removeRow(v, A);
  v.accept(status({ profiles: [p[0], p[2], p[1]] }));
  assert.deepStrictEqual(v.draft.order, [C, B]);
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), []);
});

test("M3 (Sol ui:116): an added profile is appended to the router's latest order; a reorder elsewhere is no conflict", () => {
  const p = status().profiles;
  const v = ready();
  v.add({ iccid: D, name: "New plan" });
  v.accept(status({ profiles: [p[2], p[1], p[0]] }));
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), []);
  assert.deepStrictEqual(H.toParams(v.draft).profiles, [{ iccid: C }, { iccid: B }, { iccid: A }, { iccid: D, enabled: true }]);
  // Once the owner reorders, the owner's order stays and a reorder elsewhere is a conflict (G1c).
  v.move(D, -1);
  assert.strictEqual(H.orderEdited(v.draft), true);
  v.accept(status({ profiles: [p[0], p[1], p[2]] }));
  assert.deepStrictEqual(v.draft.order, [C, B, D, A]);
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), [{ field: "order" }]);
});

test("M4 (Sol ui:166): when the router reaches the drafted value, that edit and its baseline clear; a later edit compares with the new value", () => {
  const v = ready();
  v.openEdit(C);
  v.form.total_gb = "20";
  v.applyEdit();
  assert.deepStrictEqual(v.draft.edits[C], { total_gb: "20" });
  v.accept(withProfile(C, { total_limit_bytes: 20e9 }));
  assert.strictEqual(v.draft.edits[C], undefined, "the router holds the drafted value: no edit left");
  assert.strictEqual((v.draft.seen[C] || {}).total_gb, undefined, "and no baseline");
  assert.strictEqual(H.isDirty(v.draft), false);
  v.openEdit(C);
  assert.strictEqual(v.form.total_gb, "20");
  v.form.total_gb = "30";
  v.applyEdit();
  assert.strictEqual(v.dialog, null, "no conflict");
  assert.deepStrictEqual(v.draft.edits[C], { total_gb: "30" });
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), []);
  // Other fields of the same row stay drafted.
  v.setEnabled(C, true);
  v.accept(withProfile(C, { total_limit_bytes: 30e9 }));
  assert.deepStrictEqual(v.draft.edits[C], { enabled: true });
});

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

test("M5c: header card: switches left; Now over the actions in one right column; stacks switches, Now, actions when narrow", () => {
  const v = ready();
  v.move(C, -1);
  const hd = head(render(v));
  assert.deepStrictEqual(kidsOf(hd).map((n) => n.data.staticClass), ["esa-head-left", "esa-head-right"]);
  assert.deepStrictEqual(kidsOf(kidsOf(hd)[1]).map((n) => n.data.staticClass), ["esa-head-now", "esa-save"]);
  const css = (SOURCE.match(/var CSS = \[([\s\S]*?)\]\.join\(""\);/) || [])[1];
  const rule = (sel) => (new RegExp('W \\+ "' + sel.replace(/[.]/g, "\\.") + '\\{([^}]*)\\}').exec(css) || [])[1] || "";
  // The left column grows and keeps a minimum, so its help lines stay long; the right column has its own width and
  // wraps below as a whole when both do not fit.
  assert.match(rule(".esa-head-left"), /flex:999 1 0/);
  // Review fix: the right column holds the dirty Save group on one line (about 370 px); 280 + 32 + 400 fits 730 px.
  assert.match(rule(".esa-head-left"), /min-width:min\(100%,280px\)/);
  assert.match(rule(".esa-head-right"), /flex:1 1 400px/);
  assert.match(rule(".esa-head-right"), /flex-direction:column/);
  assert.match(rule(".esa-save"), /justify-content:flex-end/);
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

test("M7: keyboard order on the setup profile is master switch, recovery switch, Rearm, Save", () => {
  const v = readyWith(seedStatus({ recovery_used: true, attempt_id: "1765087405.1" }));
  v.draft.leaveSeed = false;
  const names = controls(head(render(v))).map((n) => nameOf(n, render(v)));
  assert.deepStrictEqual(names, ["Automatic switching", LEAVE, "Rearm", "Discard", "Save"]);
  const plain = readyWith(seedStatus({}));
  assert.deepStrictEqual(controls(head(render(plain))).map((n) => nameOf(n, render(plain))), ["Automatic switching", LEAVE, "Save"]);
});

test("M6: README's Admin page covers Remove from list, what Use off means, the last save wins, and where the recovery switch shows", () => {
  const readme = fs.readFileSync(path.join(ROOT, "README.md"), "utf8");
  const admin = readme.slice(readme.indexOf("## Admin page"), readme.indexOf("\n## ", readme.indexOf("## Admin page") + 1));
  assert.match(admin, /\*\*Remove from list\*\*/);
  assert.match(admin, /Will be removed on Save/);
  assert.match(admin, /\*\*Undo\*\*/);
  assert.match(admin, /stays in the list and keeps counting, but the daemon never switches to it/);
  assert.match(admin, /the last save wins\s+if two people save between refreshes/);
  assert.match(admin, /The switch appears only while the card is on its Seed Profile/);
  assert.doesNotMatch(admin, /The page never removes a profile/);
});

test("review fixes: Add from the rendered list keeps the setup-profile tag; an order no longer edited drops a stale order conflict", () => {
  const v = readyWith(status({ unconfigured: [{ iccid: SEED, name: "Setup", is_seed: true }] }));
  const card = find(render(v), (n) => n.tag === "gl-card" && /not managed yet/.test(text(n)))[0];
  find(card, (n) => n.tag === "gl-button" && text(n) === "Add")[0].data.on.click();
  assert.strictEqual(v.draft.added[SEED].isSeed, true);
  const p = status().profiles;
  const w = ready();
  w.move(C, -1);
  w.accept(status({ profiles: [p[1], p[0], p[2]] }));
  assert.strictEqual(w.draft.orderMoved, true);
  // The owner adds a profile and moves rows to the router's new order: no longer an order edit (the added row is
  // appended), so the stale conflict must go; a later reorder is made against the order shown.
  w.add({ iccid: D, name: "New plan" });
  w.move(B, -1);
  w.move(B, -1);
  assert.deepStrictEqual(w.draft.order, [B, A, C, D]);
  w.accept(status({ profiles: [p[1], p[0], p[2]] }));
  w.move(C, -1);
  assert.deepStrictEqual(H.conflicts(w.draft, w.status), [], "the owner's new order is made against the order now shown");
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

const ids = (d) => H.toParams(d).profiles.map((r) => r.iccid);

test("Q1: Undo puts a row back at its drafted position when the order was edited (B,A,C less B; C,A,B less C)", () => {
  const v = ready();
  v.move(B, -1);
  assert.deepStrictEqual(v.draft.order, [B, A, C]);
  removeRow(v, B);
  v.undoRemove(B);
  assert.deepStrictEqual(v.draft.order, [B, A, C]);
  assert.strictEqual(H.isDirty(v.draft), true, "the reorder is still an unsaved change");
  assert.deepStrictEqual(ids(v.draft), [B, A, C]);
  assert.ok(!("remove" in H.toParams(v.draft)));
  const w = ready();
  w.move(C, -1);
  w.move(C, -1);
  assert.deepStrictEqual(w.draft.order, [C, A, B]);
  removeRow(w, C);
  w.undoRemove(C);
  assert.deepStrictEqual(w.draft.order, [C, A, B]);
  assert.strictEqual(H.isDirty(w.draft), true);
  assert.deepStrictEqual(ids(w.draft), [C, A, B]);
});

test("Q1: Undo with the order not edited puts the row back at the router's position, and the draft is clean", () => {
  const v = ready();
  removeRow(v, B);
  v.undoRemove(B);
  assert.deepStrictEqual(v.draft.order, [A, B, C]);
  assert.strictEqual(H.isDirty(v.draft), false);
  // The router's order moved while B waited for removal: B goes back where the router has it now.
  const p = status().profiles;
  const w = ready();
  removeRow(w, B);
  w.accept(status({ profiles: [p[2], p[1], p[0]] }));
  assert.deepStrictEqual(w.draft.order, [C, A]);
  w.undoRemove(B);
  assert.deepStrictEqual(w.draft.order, [C, B, A]);
  assert.strictEqual(H.isDirty(w.draft), false, "equal to the router state: clean");
});

test("Q1: two removals from an edited order come back to it in either Undo order", () => {
  for (const undo of [[B, A], [A, B]]) {
    const v = ready();
    v.move(B, -1);
    removeRow(v, B);
    removeRow(v, A);
    assert.deepStrictEqual(v.draft.order, [C]);
    assert.deepStrictEqual(H.toParams(v.draft), { profiles: [{ iccid: C }], remove: [B, A] });
    v.undoRemove(undo[0]);
    v.undoRemove(undo[1]);
    assert.deepStrictEqual(v.draft.order, [B, A, C], undo.join());
    assert.strictEqual(H.isDirty(v.draft), true);
    assert.deepStrictEqual(ids(v.draft), [B, A, C]);
  }
});

const P4 = { active: false, enabled: true, iccid: D, name: "Fourth", on_card: true, repeat: "none", roaming_bytes: 0,
  signal_level: 0, state: "ready", total_bytes: 0, used_percent: 0 };
function four(order) {
  const all = status().profiles.concat([P4]);
  return status({ profiles: (order || [A, B, C, D]).map((k) => all.find((p) => p.iccid === k)), unconfigured: [] });
}

test("Q2 (Astra): a remote move of a row pending removal is not an order conflict (remove C, swap A/B; C moved to the front)", () => {
  const p = status().profiles;
  const v = ready();
  removeRow(v, C);
  v.move(B, -1);
  v.accept(status({ profiles: [p[2], p[0], p[1]] }));
  assert.deepStrictEqual(v.draft.order, [B, A]);
  assert.strictEqual(v.draft.orderMoved, false);
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), []);
});

test("Q2 (Sol): swap A/B and remove D; another admin moves only D to the front: Save is not blocked; a real move of a kept row still is", async () => {
  const v = readyWith(four(), { replies: { set_config: () => Promise.resolve({ ok: true }), get_status: () => Promise.resolve(four([D, A, B, C])) } });
  v.move(B, -1);
  removeRow(v, D);
  v.accept(four([D, A, B, C]));
  assert.deepStrictEqual(H.conflicts(v.draft, v.status), []);
  await v.save();
  assert.deepStrictEqual(v.calls[0], ["set_config", { profiles: [{ iccid: B }, { iccid: A }, { iccid: C }], remove: [D] }]);
  const w = readyWith(four());
  w.move(B, -1);
  removeRow(w, D);
  w.accept(four([C, A, B, D]));
  assert.deepStrictEqual(H.conflicts(w.draft, w.status), [{ field: "order" }], "C moved among the kept rows: a conflict");
});

const DROPPED = "The Seed Profile recovery change was dropped: the card is no longer on its Seed Profile.";
const leaveSwitch = (v) => find(render(v), (n) => n.tag === "gl-switch" && n.data.attrs["aria-label"] === LEAVE)[0];
const saveGroup = (v) => find(render(v), (n) => n.data.staticClass === "esa-save")[0];

test("Q3: the card leaves the Seed Profile with an unsaved recovery edit: that edit is dropped and said once; other edits stay", async () => {
  const v = readyWith(seedStatus({ leave_seed: false }), { replies: saveOk() });
  leaveSwitch(v).data.on.change(true);
  v.move(C, -1);
  assert.strictEqual(H.toParams(v.draft).leave_seed, true);
  v.accept(status({ seed: { leave_seed: false, recovery_used: false } }));
  assert.strictEqual(leaveSwitch(v), undefined, "the switch is gone");
  assert.ok(!("leave_seed" in H.toParams(v.draft)), JSON.stringify(H.toParams(v.draft)));
  assert.deepStrictEqual(v.draft.order, [A, C, B], "the reorder is untouched");
  assert.strictEqual(H.isDirty(v.draft), true);
  assert.ok(v.announce.includes(DROPPED), v.announce);
  assert.strictEqual(v.announce, "Now using Travel EU. " + DROPPED, "one string: the switch, then the dropped edit");
  const line = find(saveGroup(v), (n) => n.data.staticClass === "esa-dropped")[0];
  assert.strictEqual(text(line), DROPPED);
  assert.strictEqual((line.data.attrs || {}).role, undefined, "a quiet line, not a second alert");
  const said = v.announce;
  v.accept(status({ seed: { leave_seed: false, recovery_used: false } }));
  assert.strictEqual(v.announce, said, "said once");
  await v.save();
  assert.ok(!("leave_seed" in v.calls[0][1]));
  assert.strictEqual(find(saveGroup(v), (n) => n.data.staticClass === "esa-dropped").length, 0, "a successful Save clears the line");
});

test("Q3: a recovery edit that was the only change: the draft is clean, the line still shows; a pending switch hides and drops it too; Discard clears the line", () => {
  const v = readyWith(seedStatus({ leave_seed: false }));
  leaveSwitch(v).data.on.change(true);
  v.accept(status({ seed: { leave_seed: false, recovery_used: false } }));
  assert.strictEqual(H.isDirty(v.draft), false);
  assert.strictEqual(text(find(saveGroup(v), (n) => n.data.staticClass === "esa-dropped")), DROPPED);
  const w = readyWith(seedStatus({ leave_seed: false }));
  leaveSwitch(w).data.on.change(true);
  w.move(C, -1);
  w.accept(seedStatus({ leave_seed: false }, { switch: { from: SEED, to: A, started_at: 1799999990 } }));
  assert.strictEqual(leaveSwitch(w), undefined);
  assert.ok(!("leave_seed" in H.toParams(w.draft)));
  assert.ok(w.announce.includes(DROPPED));
  w.discard();
  assert.strictEqual(find(saveGroup(w), (n) => n.data.staticClass === "esa-dropped").length, 0);
  // An untouched switch that disappears drops nothing and says nothing.
  const u = readyWith(seedStatus({ leave_seed: false }));
  u.accept(status({ seed: { leave_seed: false, recovery_used: false } }));
  assert.ok(!u.announce.includes(DROPPED));
});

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

test("Q5: a profile in cooldown reads 'Lost service · retry after HH:MM'; the State tip names exactly the states the page shows", () => {
  const E = EN.esim_autoswitch;
  const s = text(render(ready()));
  assert.ok(s.includes("Lost service · retry after " + hm(1800001800)), "the row's state");
  assert.doesNotMatch(s, /Resting/);
  assert.strictEqual(text(render(ready())).includes("Lost service: this profile had no mobile connection and is skipped until the time shown."), true);
  const labels = new Set();
  for (const st of ["active", "cooldown", "exhausted", "roaming_capped", "disabled", "not_on_card", "ready", "something_new", undefined]) {
    for (const p of [{ state: st, cooldown_until: 1800001800 }, { state: st }]) {
      const b = H.badge(p, false);
      // The timed cooldown is the plain state with its time after it.
      labels.add(b.key === "state_cooldown" ? E.state_cooldown_plain : E[b.key]);
      if (b.key === "state_cooldown") assert.ok(lookup("esim_autoswitch." + b.key, b.values).startsWith(E.state_cooldown_plain + " · "));
    }
  }
  labels.add(E[H.badge({ state: "ready" }, true).key]);
  const named = new Set([...E.tip_state.matchAll(/'([^']+)'/g)].map((m) => m[1]));
  assert.deepStrictEqual([...named].sort(), [...labels].sort());
  assert.ok(E.tip_state.endsWith("Lost service: this profile had no mobile connection and is skipped until the time shown."));
});

test("Q6 H.netType: the network type as get_status sends it; the raw NOSERVICE reads 'No service'; nothing for none", () => {
  assert.deepStrictEqual(H.netType("NOSERVICE"), { key: "net_no_service" });
  assert.deepStrictEqual(H.netType(" noservice "), { key: "net_no_service" });
  for (const t of ["No service", "LTE", "5G", "5G NSA", "3G"]) assert.deepStrictEqual(H.netType(t), { text: t });
  for (const t of [undefined, null, "", "  ", 5]) assert.strictEqual(H.netType(t), null, String(t));
  assert.strictEqual(EN.esim_autoswitch.net_no_service, "No service");
});

test("Q6: the Last signal cell shows the network type in its text and its name, 'No service' for the raw NOSERVICE", () => {
  const cell = (rat) => {
    const v = readyWith(withProfile(A, { signal: { at: 1799999960, rat: rat, rsrp: -97 } }));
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
