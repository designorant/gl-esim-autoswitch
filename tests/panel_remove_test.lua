-- set_config's `remove`: the page takes a profile off the managed list. The sections go in the same commit.
local panel = require("esim_autoswitch.panel")
local P = require("panel_fixtures")
local F = P.F

-- Four stored profiles: A, B, C, D in that order.
local FOUR = {
  main = { [".type"] = "main", [".index"] = 0, enabled = "1" },
  a = { [".type"] = "profile", [".index"] = 1, iccid = F.A, name = "Alpha" },
  b = { [".type"] = "profile", [".index"] = 2, iccid = F.B, name = "Beta" },
  c = { [".type"] = "profile", [".index"] = 3, iccid = F.C, name = "Gamma" },
  d = { [".type"] = "profile", [".index"] = 4, iccid = F.D, name = "Delta" },
}

local function count_ops(cur, name)
  local n = 0
  for _, op in ipairs(cur.ops) do
    n = n + (op[1] == name and 1 or 0)
  end
  return n
end

-- The ICCIDs of the committed profile sections, in file order.
local function order(sections)
  local list = {}
  for _, s in pairs(sections) do
    if s[".type"] == "profile" then
      list[#list + 1] = s
    end
  end
  table.sort(list, function(x, y) return x[".index"] < y[".index"] end)
  local out = {}
  for i, s in ipairs(list) do
    out[i] = s.iccid
  end
  return out
end

local function keep(...)
  local out = {}
  for i, iccid in ipairs({ ... }) do
    out[i] = { iccid = iccid }
  end
  return out
end

local function save(req)
  local p, cur = P.router({}, nil, { sections = FOUR })
  return panel.set_config(p, req), cur
end

local function nothing_written(t, cur)
  t.eq(count_ops(cur, "set") + count_ops(cur, "delete") + count_ops(cur, "add") + count_ops(cur, "commit"), 0)
end

return {
  ["remove: one of four is deleted in one commit; the others keep their order and options"] = function(t)
    local r, cur = save({ profiles = keep(F.A, F.C, F.D), remove = { F.B } })
    t.eq(r, { ok = true })
    t.eq(order(cur.committed), { F.A, F.C, F.D })
    t.eq(cur.committed.b, nil)
    t.eq(cur.committed.c.name, "Gamma")
    t.eq(count_ops(cur, "commit"), 1)
  end,

  ["remove: the active profile can be removed like any other"] = function(t)
    -- C.state's active profile is A.
    local p, cur = P.router({ ["/tmp/esim_autoswitch/state.json"] = P.C.state() }, nil, { sections = FOUR })
    t.eq(panel.set_config(p, { profiles = keep(F.B, F.C, F.D), remove = { F.A } }), { ok = true })
    t.eq(order(cur.committed), { F.B, F.C, F.D })
  end,

  ["remove: a removal and a reorder in one request"] = function(t)
    local r, cur = save({ profiles = keep(F.D, F.A, F.B), remove = { F.C } })
    t.eq(r, { ok = true })
    t.eq(order(cur.committed), { F.D, F.A, F.B })
  end,

  ["remove: an ICCID that is not a stored profile is refused and nothing is written"] = function(t)
    local r, cur = save({ profiles = keep(F.A, F.B, F.C, F.D), remove = { F.SEED } })
    t.eq(r, { ok = false, errors = { "cannot remove profile ..." .. F.SEED:sub(-4) .. ": it is not in the config" } })
    nothing_written(t, cur)
  end,

  ["remove: an ICCID both kept and removed is refused before anything is read"] = function(t)
    local r, cur = save({ profiles = keep(F.A, F.B, F.C, F.D), remove = { F.B } })
    t.eq(r, { ok = false, errors = { "profile ..." .. F.B:sub(-4) .. " is both in profiles and in remove" } })
    t.eq(#cur.ops, 0)
  end,

  ["remove: not a list, a bad ICCID or a repeat is refused before anything is read"] = function(t)
    local cases = {
      { remove = "x", err = "remove must be a list of ICCIDs" },
      { remove = { x = F.B }, err = "remove must be a list of ICCIDs" },
      { remove = { F.HOSTILE }, err = "remove 1: not a valid ICCID" },
      { remove = { F.B, F.B }, err = "remove 2: the same ICCID as remove 1" },
    }
    for i, c in ipairs(cases) do
      local r, cur = save({ profiles = keep(F.A, F.C, F.D), remove = c.remove })
      t.eq(r, { ok = false, errors = { c.err } }, "case " .. i)
      t.eq(#cur.ops, 0, "case " .. i)
    end
  end,

  ["remove: every profile may be removed with an empty list"] = function(t)
    local r, cur = save({ profiles = {}, remove = { F.A, F.B, F.C, F.D } })
    t.eq(r, { ok = true })
    t.eq(order(cur.committed), {})
    t.ok(cur.committed.main ~= nil, "main stays")
  end,

  ["remove: without remove, a list that drops a stored profile is still refused"] = function(t)
    local r, cur = save({ profiles = keep(F.A, F.C, F.D) })
    t.eq(r, { ok = false, errors = { "missing profile ..." .. F.B:sub(-4) } })
    nothing_written(t, cur)
  end,
}
