-- Fixtures for the admin page backend: the CLI's fixture router plus a writable fake UCI cursor.
local F = require("io_fixtures")
local C = require("cli_fixtures")

local P = {}

local function copy(t)
  local out = {}
  for k, v in pairs(t) do
    out[k] = type(v) == "table" and copy(v) or v
  end
  return out
end

-- A fake uci cursor over a package table (name -> section). Records every call in ops; fail = {method = true}
-- makes that method return false. Commit copies the working tree into committed. Behaves as the router's libuci
-- did when probed: deleting a missing option returns false; add appends; reorder(pkg, sec, pos) moves a section to
-- the 0-based position pos and renumbers .index.
function P.cursor(sections, fail)
  fail = fail or {}
  local c = { ops = {}, work = copy(sections), committed = nil, n = 0 }
  local function op(...)
    c.ops[#c.ops + 1] = { ... }
  end
  function c:get_all(pkg)
    op("get_all", pkg)
    return pkg == "esim_autoswitch" and copy(self.work) or nil
  end
  function c:get() return nil end
  local function ordered(work)
    local list = {}
    for name, sec in pairs(work) do
      list[#list + 1] = { name = name, index = sec[".index"] }
    end
    table.sort(list, function(a, b) return a.index < b.index end)
    return list
  end
  function c:delete(pkg, name, option)
    op("delete", pkg, name, option)
    if fail.delete or self.work[name] == nil then return false end
    if option ~= nil then
      if self.work[name][option] == nil then return false end
      self.work[name][option] = nil
      return true
    end
    self.work[name] = nil
    return true
  end
  function c:reorder(pkg, name, pos)
    op("reorder", pkg, name, pos)
    if fail.reorder or self.work[name] == nil then return false end
    local list = ordered(self.work)
    for i, e in ipairs(list) do
      if e.name == name then
        table.remove(list, i)
        break
      end
    end
    table.insert(list, math.min(pos + 1, #list + 1), { name = name })
    for i, e in ipairs(list) do
      self.work[e.name][".index"] = i - 1
    end
    return true
  end
  function c:set(pkg, sec, key, value)
    op("set", pkg, sec, key, value)
    if fail.set then return false end
    self.work[sec][key] = value
    return true
  end
  function c:add(pkg, kind)
    op("add", pkg, kind)
    if fail.add then return nil end
    self.n = self.n + 1
    local name = "cfg" .. self.n
    local list = ordered(self.work)
    self.work[name] = { [".type"] = kind, [".index"] = #list > 0 and list[#list].index + 1 or 0 }
    return name
  end
  function c:commit(pkg)
    op("commit", pkg)
    if fail.commit then return false end
    self.committed = copy(self.work)
    return true
  end
  function c:revert(pkg)
    op("revert", pkg)
  end
  return c
end

-- The fixture router with the panel's extra primitive and a shared writable cursor.
-- o: as C.router, plus sections (the UCI package; default C.UCI), fail_uci (cursor failures).
function P.router(files, replies, o)
  o = o or {}
  local cur = P.cursor(o.sections or C.UCI, o.fail_uci)
  local p, out, calls, fs = C.router(files, replies, o)
  if o.uci == nil then
    p.new_cursor = function() return cur end
  end
  return p, cur, fs, calls
end

-- The card list the daemon keeps in the live copy: the seed, A (active, nicknamed Alpha), B (provider name only).
P.CARD = {
  { iccid = F.SEED, class = 1, name = "Seed", active = false },
  { iccid = F.A, class = 2, name = "Alpha", active = true },
  { iccid = F.B, class = 2, name = "Beta's; x", active = false },
}

-- A valid set_config profile for ICCID iccid.
function P.profile(iccid, over)
  local rp = { iccid = iccid, name = "Plan", enabled = true, total_gb = 50, roaming_gb = 30,
    next_reset = "2027-02-06", ["repeat"] = "monthly", home_mcc = "234" }
  for k, v in pairs(over or {}) do
    rp[k] = v
  end
  return rp
end

P.F, P.C = F, C
return P
