// The admin page bundle: loaded the way the panel loads it (eval, completion value), its pure helpers, a render
// of every state with a stub createElement, and its translation keys. Run by scripts/test-ui.sh (node --test).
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
const A = "89000000000000000011", B = "89000000000000000022", C = "89000000000000000033";

function status(over) {
  return Object.assign({
    enabled: true, service_running: true, card_read: true, roaming: false, active_iccid: A, margin_pct: 5,
    today: "2027-01-15", now: 1800000000, alerts: { stock_cap: false, exhausted: false }, config_errors: [],
    profiles: [
      { iccid: A, name: "EE", enabled: true, active: true, on_card: true, total_bytes: 9.6e9, total_limit_bytes: 10e9,
        roaming_bytes: 1e9, roaming_limit_bytes: 4e9, next_reset: "2027-02-01", config_next_reset: "2027-02-01",
        repeat: "monthly", home_mcc: "234", signal: { rat: "LTE", rsrp: -100, at: 1799999990 } },
      { iccid: B, name: B, enabled: false, active: false, on_card: false, total_bytes: 0, roaming_bytes: 0,
        repeat: "none", cooldown_until: 1800000600 }
    ],
    unconfigured: [{ iccid: C, name: "Gamma's" }],
    events: [{ at: 1799990000, kind: "switch_done", from: A, to: B, seconds: 41 },
      { at: 1799990100, kind: "alert", alert: "fuse" }]
  }, over || {});
}

// The text of a vnode tree from the stub h.
function text(n) {
  if (n == null) return "";
  if (typeof n === "string") return n;
  if (Array.isArray(n)) return n.map(text).join(" ");
  const a = (n.data && n.data.attrs) || {};
  return [a.title, a.tips, text(n.children)].filter(Boolean).join(" ");
}
function tags(n, out) {
  out = out || [];
  if (n && typeof n === "object" && !Array.isArray(n)) { out.push(n.tag); tags(n.children, out); }
  if (Array.isArray(n)) n.forEach((c) => tags(c, out));
  return out;
}
function h(tag, data, children) {
  if (children === undefined && (Array.isArray(data) || typeof data === "string")) { children = data; data = {}; }
  return { tag, data: data || {}, children };
}
function lookup(key, values) {
  const v = key.split(".").reduce((o, k) => (o == null ? undefined : o[k]), EN);
  if (typeof v !== "string") throw new Error("missing translation " + key);
  return v.replace(/\{(\w+)\}/g, (_, k) => String(values && values[k] !== undefined ? values[k] : "{" + k + "}"));
}
function vm(over) {
  // Vue binds every method to the instance; so does this stub.
  const v = Object.assign({}, component.data(), { $t: lookup }, over || {});
  for (const [k, fn] of Object.entries(component.methods)) v[k] = fn.bind(v);
  if (v.status && !v.draft) { v.draft = H.draftFrom(v.status); v.base = H.draftFrom(v.status); }
  v.dirty = v.draft ? !H.same(v.draft, v.base) : false;
  return v;
}
function render(v) { return component.render.call(v, h); }

const REGISTERED = new Set(["div", "span", "ul", "li", "p", "label", "gl-title", "gl-card", "gl-button", "gl-switch",
  "gl-tips", "el-dialog", "el-input", "el-select", "el-option"]);

test("the file evaluates to a component with a render function, like the stock bundles", () => {
  assert.strictEqual(typeof component.render, "function");
  assert.strictEqual(component.name, "esim_autoswitch");
  assert.ok(SOURCE.trimStart().startsWith("//") && /\nmodule\.exports = \(function/.test(SOURCE));
});

test("loading, failed and full states render with registered tags only", () => {
  const loading = render(vm({ loading: true }));
  assert.match(text(loading), /Loading/);
  const failed = render(vm({ loading: false }));
  assert.match(text(failed), /Could not read/);
  const full = render(vm({ loading: false, status: status() }));
  const all = tags(full);
  for (const t of all) assert.ok(REGISTERED.has(t), "unregistered tag " + t);
  const s = text(full);
  assert.match(s, /Using EE · at home/);
  assert.match(s, /…0011/);
  assert.match(s, /Cooling down until/);
  assert.match(s, /Not on card/);
  assert.match(s, /Disabled/);
  assert.match(s, /Used up/);
  assert.match(s, /Switched from EE to Profile 0022 in 41 s/);
  assert.match(s, /Too many switches/);
  assert.match(s, /Gamma's · ICCID …0033/);
  assert.doesNotMatch(s, /8900000000000000/);
});

test("empty lists and alerts render their empty and warning states", () => {
  const s = text(render(vm({ loading: false, status: status({ profiles: [], unconfigured: [], events: [],
    card_read: false, alerts: { stock_cap: true }, config_errors: ["main.tick_s: 'x' is not a number"],
    service_running: false }) })));
  assert.match(s, /No profiles are set up yet/);
  assert.match(s, /Nothing has happened yet/);
  assert.match(s, /could not be read/);
  assert.match(s, /data cap is on/);
  assert.match(s, /Settings problem: main.tick_s/);
  assert.match(s, /not running/);
});

test("open dialogs render with labelled inputs", () => {
  const v = vm({ loading: false, status: status() });
  v.openEdit(0);
  const edit = render(v);
  assert.match(text(edit), /Total data \(GB\)/);
  v.openUsage(v.draft.profiles[0]);
  assert.match(text(render(v)), /match what your carrier reports/);
});

test("draftFrom and toParams: empty fields are left out, never null", () => {
  const d = H.draftFrom(status());
  assert.deepStrictEqual(d.profiles[0], { iccid: A, name: "EE", enabled: true, total_gb: "10", roaming_gb: "4",
    next_reset: "2027-02-01", repeat: "monthly", home_mcc: "234" });
  const p = H.toParams(d);
  assert.deepStrictEqual(p.profiles[1], { iccid: B, name: "Profile 0022", enabled: false, repeat: "none" });
  assert.strictEqual(p.profiles[0].total_gb, 10);
  assert.ok(!JSON.stringify(p).includes("null"));
});

test("resetsNow: only a changed date on or before the router's today asks for confirmation", () => {
  const s = status();
  const d = H.draftFrom(s);
  assert.deepStrictEqual(H.resetsNow(d, s), []);
  d.profiles[0].next_reset = "2027-01-15";
  d.profiles[1].next_reset = "2027-01-16";
  assert.deepStrictEqual(H.resetsNow(d, s).map((x) => x.iccid), [A]);
});

test("level: full at the switch point (limit less margin), near within 10 points, ok without a limit", () => {
  assert.strictEqual(H.level(9.5e9, 10e9, 5), "full");
  assert.strictEqual(H.level(8.6e9, 10e9, 5), "near");
  assert.strictEqual(H.level(1e9, 10e9, 5), "ok");
  assert.strictEqual(H.level(5e12, null, 5), "ok");
  assert.strictEqual(H.percent(20, 10), 100);
  assert.strictEqual(H.percent(1, 0), 100);
});

test("checkEdit and checkUsage refuse what the backend would refuse", () => {
  const ok = { name: "EE 100GB", total_gb: "50", roaming_gb: "12.5", next_reset: "2027-01-06", home_mcc: "234" };
  assert.deepStrictEqual(H.checkEdit(ok), []);
  assert.deepStrictEqual(H.checkEdit(Object.assign({}, ok, { name: "a'b" })), ["err_name"]);
  assert.deepStrictEqual(H.checkEdit(Object.assign({}, ok, { roaming_gb: "60" })), ["err_roaming"]);
  assert.deepStrictEqual(H.checkEdit(Object.assign({}, ok, { total_gb: "1e3" })), ["err_gb"]);
  assert.deepStrictEqual(H.checkEdit(Object.assign({}, ok, { home_mcc: "23" })), ["err_mcc"]);
  assert.deepStrictEqual(H.checkUsage({ total_gb: "", roaming_gb: "" }), ["err_gb"]);
  assert.strictEqual(H.safeName("Gamma's (x)"), "Gammas x");
});

test("move and add change only the draft", () => {
  const v = vm({ loading: false, status: status() });
  v.move(0, 1);
  assert.deepStrictEqual(v.draft.profiles.map((p) => p.iccid), [B, A]);
  v.move(0, -1);
  assert.deepStrictEqual(v.draft.profiles.map((p) => p.iccid), [B, A]);
  v.add({ iccid: C, name: "Gamma's" });
  assert.strictEqual(v.draft.profiles[2].name, "Gammas");
  assert.strictEqual(v.status.profiles.length, 2);
});

test("every event kind and alert has English text", () => {
  for (const kind of ["switch_start", "switch_done", "switch_failed", "switch_abandoned", "adopted", "reset",
    "adjust", "alert", "outage", "error", "config", "mystery"]) {
    lookup("esim_autoswitch." + H.eventText({ kind, from: A, to: B, iccid: A }, {})[0], {});
  }
  lookup("esim_autoswitch." + H.eventText({ kind: "adjust", error: "invalid" }, {})[0], {});
  assert.deepStrictEqual(H.eventText({ kind: "state", what: "fresh" }, {}), ["ev_fresh", {}]);
  for (const a of ["stock_cap", "exhausted", "fuse", "no_interface", "unmanaged"]) lookup("esim_autoswitch.alert_" + a);
  for (const r of ["monthly", "30d", "none"]) lookup("esim_autoswitch.repeat_" + r);
  for (const m of SOURCE.matchAll(/\bt\("([a-z_0-9]*[a-z0-9])"/g)) lookup("esim_autoswitch." + m[1], {});
  for (const m of SOURCE.matchAll(/tr\("([a-z_0-9]*[a-z0-9])"/g)) lookup("esim_autoswitch." + m[1], {});
  for (const m of SOURCE.matchAll(/"(err_[a-z]+)"/g)) lookup("esim_autoswitch." + m[1], {});
  assert.strictEqual(EN.menu_esim_autoswitch, "eSIM Auto Switch");
});
