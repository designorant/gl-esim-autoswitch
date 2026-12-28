-- F14: set_config writes a global option (enabled, leave_seed) only when the request sends it, as it already did
-- for profile options. A request without profiles is still refused (the existing rule).
local panel = require("esim_autoswitch.panel")
local input = require("esim_autoswitch.panel_input")
local P = require("panel_fixtures")
local F, C = P.F, P.C

local function sets_of(cur, option)
  local n = 0
  for _, op in ipairs(cur.ops) do
    if op[1] == "set" and op[4] == option then
      n = n + 1
    end
  end
  return n
end

local function order(sections)
  local list = {}
  for _, s in pairs(sections) do
    if s[".type"] == "profile" then
      list[#list + 1] = s
    end
  end
  table.sort(list, function(a, b) return a[".index"] < b[".index"] end)
  local out = {}
  for i, s in ipairs(list) do
    out[i] = s.iccid
  end
  return out
end

return {
  ["an order change alone leaves enabled exactly as stored, even when it changed after the caller read it"] =
    function(t)
      local p, cur = P.router({})
      -- The page read enabled = 1; another admin turns switching off before the order change is saved.
      t.eq(panel.set_config(p, { enabled = false, profiles = { { iccid = F.A }, { iccid = F.B } } }), { ok = true })
      t.eq(cur.committed.main.enabled, "0")
      cur.ops = {}
      t.eq(panel.set_config(p, { profiles = { { iccid = F.B }, { iccid = F.A } } }), { ok = true })
      t.eq(cur.committed.main.enabled, "0", "not turned back on")
      t.eq(order(cur.committed), { F.B, F.A })
      t.eq({ sets_of(cur, "enabled"), sets_of(cur, "leave_seed") }, { 0, 0 })
    end,

  ["a global the config never had stays absent when not sent"] = function(t)
    local p, cur = P.router({})
    t.eq(C.UCI.main.enabled, nil)
    t.eq(panel.set_config(p, { profiles = { { iccid = F.B }, { iccid = F.A } } }), { ok = true })
    t.eq({ cur.committed.main.enabled, cur.committed.main.leave_seed }, { nil, nil })
  end,

  ["a sent global is still checked and written"] = function(t)
    local p, cur = P.router({})
    t.eq(panel.set_config(p, { leave_seed = true, profiles = { { iccid = F.A }, { iccid = F.B } } }), { ok = true })
    t.eq({ cur.committed.main.leave_seed, cur.committed.main.enabled }, { "1", nil })
    local r = panel.set_config(p, { enabled = "yes", profiles = { { iccid = F.A }, { iccid = F.B } } })
    t.eq(r, { ok = false, errors = { "enabled must be true or false" } })
  end,

  ["save_roaming alone is written and nothing else; sent again unchanged it writes nothing"] = function(t)
    local p, cur = P.router({})
    t.eq(panel.set_config(p, { partial = true, save_roaming = true }), { ok = true })
    local want = P.cursor(C.UCI).work
    want.main.save_roaming = "1"
    t.eq(cur.committed, want)
    cur.ops = {}
    t.eq(panel.set_config(p, { partial = true, save_roaming = 1 }), { ok = true })
    t.eq(sets_of(cur, "save_roaming"), 0)
    t.eq(panel.set_config(p, { partial = true, save_roaming = false }), { ok = true })
    t.eq(cur.committed.main.save_roaming, "0")
    t.eq(panel.set_config(p, { partial = true, save_roaming = "yes" }),
      { ok = false, errors = { "save_roaming must be true or false (or 1 or 0)" } })
  end,

  ["save_roaming is refused, with the reason, while outage failover is off"] = function(t)
    local sections = P.cursor(C.UCI).work
    sections.main.outage_minutes = "0"
    local p, cur = P.router({}, nil, { sections = sections })
    local r = panel.set_config(p, { partial = true, save_roaming = true })
    t.eq({ r.ok, #r.errors, cur.committed }, { false, 1, nil })
    t.ok(r.errors[1]:find("needs outage_minutes above 0", 1, true), r.errors[1])
  end,

  ["input.config leaves an unsent global out; a request without profiles is refused as before"] = function(t)
    t.eq(input.config({ profiles = {} }), { profiles = {} })
    t.eq(input.config({ enabled = false, profiles = {} }), { enabled = false, profiles = {} })
    local out, errors = input.config({})
    t.eq(out, nil)
    t.eq(errors, { "profiles must be a list" })
  end,
}
