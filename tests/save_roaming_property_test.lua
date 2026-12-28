-- Property: with save_roaming on, the daemon is never kept off a profile that works. A few hundred generated routers run
-- through the real engine; a failure prints its seed and settings (generate(seed) builds the same case again).
--
-- A profile works when it has coverage and may stay active on the network it registers on (policy.usable). Every case
-- starts on one, at home, saving on, and runs a full turn of the list, one more for each switch planned to fail to a
-- covered profile, and then the 12 h that (ii) and (iii) judge. bad: how many profiles do not work.
--
--   turn    profiles * (outage_minutes + switch_timeout_s + 1 h): the longest a turn of the list may take.
--   stay    outage_minutes + 3 ticks: the time on a bad profile (the switch, the first reading without service, the outage).
--   waits   the time at the hourly limit per turn. A saving switch starts with two free slots, so of the bad + 1 switches
--           out and back at most bad - 1 wait: ceil((bad - 1) / limit) hours.
--   visits  how often one bad profile is active within 12 h. It is held for max(6 h, turn) when it is left, and not taken
--           before that while a working one can be: ceil((12 h + stay) / (hold + stay)).
--   again   what one failed switch to a working profile adds: its cooldown, or another turn (bad * stay), and an hour at
--           the limit. In switches: bad + 1.
--   cut     a daemon restart in the middle of a switch: the target is not held for it, and the outage counts from zero.
--           It adds one stay and one switch.
--
--   (i)     off a working profile for at most turn + cuts * stay, counted again from a failed switch to a working one.
--   (ii)    in the last 12 h, off a working profile for at most visits * (bad * stay + waits) + failed * again + cuts *
--           stay. With outage_minutes up to 60 and nothing failed or cut, also on a working one for at least half of them.
--   (iii)   in the last 12 h, at most 2 * visits * bad + working + failed * (bad + 1) + cuts switches: one to and one from
--           a bad profile per visit, and saving leaves each working profile for another working one only once.
--
-- One weakness is older than save_roaming and stays out of (i): a profile with its roaming cap used is not tried while
-- the network in use is not its home one (policy.candidate_roaming predicts that it would roam). It counts only when
-- the same case breaks (i) with saving off as well; the last test shows the smallest one. Saving never leads into it: it
-- leaves a profile that is under its total with its home data used, so with roaming data left, and that one stays eligible.
local F = require("engine_fixtures")
local W = require("save_roaming_fixtures")
local policy = require("esim_autoswitch.policy")
local util = require("esim_autoswitch.util")
local GB, HOUR, TICK = F.GB, W.HOUR, 300
local unpack = unpack or table.unpack

local CASES = 400

-- A Park-Miller generator: the same numbers on every Lua. Returns pick(list) -> one of its values.
local function picker(seed)
  local x = seed * 7919 % 2147483646 + 1
  local function next_int(n)
    x = x * 16807 % 2147483647
    return math.floor(x / 2147483647 * n) + 1
  end
  for _ = 1, 5 do
    next_int(2)
  end
  return function(list)
    return list[next_int(#list)]
  end
end

local function shuffled(list, pick)
  local left, out = { unpack(list) }, {}
  while #left > 0 do
    local v = pick(left)
    out[#out + 1] = v
    for i = #left, 1, -1 do
      if left[i] == v then
        table.remove(left, i)
      end
    end
  end
  return out
end

-- What the modem reads while a profile is active. Without coverage: no network at all, or one that passes no data.
local function reading(pick, covered, home_mcc)
  if not covered and pick({ true, false }) then
    return W.OUT
  end
  local mcc = pick({ home_mcc, home_mcc, "234", "235" })
  return { mcc = mcc, reg = mcc == home_mcc and "home" or "roaming", data_ok = covered == true }
end

local function works(c, state, iccid)
  local p = util.find_profile(c.cfg, iccid)
  local roaming = c.at[iccid].mcc ~= p.home_mcc
  return c.covered[iccid] == true and policy.usable(c.cfg, p, state.profiles[iccid], F.row(iccid), roaming)
end

local function count_working(c, state)
  local n = 0
  for _, p in ipairs(c.cfg.profiles) do
    n = n + (works(c, state, p.iccid) and 1 or 0)
  end
  return n
end

local function generate(seed)
  local pick = picker(seed)
  local all = { F.A, F.B, F.C, F.D, W.E }
  local iccids = shuffled({ unpack(all, 1, pick({ 2, 3, 4, 5 })) }, pick)
  local c = { seed = seed, at = {}, covered = {}, fails = {}, usage = {}, failures = 0, profiles = {} }
  local by_luck = shuffled(iccids, pick)
  for i = 1, pick({ 1, 2 }) do
    c.covered[by_luck[i]] = true
  end
  for _, iccid in ipairs(iccids) do
    local mcc = pick({ "234", "234", "235" })
    c.profiles[#c.profiles + 1] = W.plan(iccid, { home_mcc = mcc })
    c.at[iccid] = reading(pick, c.covered[iccid], mcc)
    local roaming = pick({ 0, 0, 10, 28.4, 28.5, 30 })
    c.usage[iccid] = W.used(roaming + pick({ 0, 10, 18.9, 19, 19, 20 }), roaming)
    c.fails[iccid] = {}
    for _ = 1, pick({ 0, 0, 1, 2 }) do
      table.insert(c.fails[iccid], pick({ "fail", "timeout", "restart" }))
      c.failures = c.failures + (c.covered[iccid] and 1 or 0)
    end
  end
  c.cfg = F.cfg({ save_roaming = true, tick_s = TICK, profiles = c.profiles, outage_minutes = pick({ 1, 10, 60, 240 }),
    cooldown_minutes = pick({ 1, 11, 60 }), max_switches_per_hour = pick({ 2, 3, 6 }) })
  c.traffic = pick({ 0, 1e6, 20e6 })
  c.first = pick(iccids) -- where the saving-off runs start
  c.turn = #iccids * (c.cfg.outage_minutes * 60 + c.cfg.switch_timeout_s + HOUR)
  for _, iccid in ipairs(iccids) do
    if works(c, { profiles = c.usage }, iccid) then
      c.start = c.start or iccid
    end
  end
  return c
end

local function sim(c, start, over)
  local w = W.world(c.usage, { cfg = F.merge(c.cfg, over), profiles = c.profiles, card = start,
    state = { active_iccid = start, roaming = c.at[start].reg == "roaming" } })
  w.dt, w.at, w.fails = TICK, c.at, util.deep_copy(c.fails)
  return w
end

local function show(c)
  local out = { "seed " .. c.seed }
  for _, k in ipairs({ "outage_minutes", "cooldown_minutes", "max_switches_per_hour" }) do
    out[#out + 1] = k .. " " .. c.cfg[k]
  end
  out[#out + 1] = "traffic " .. c.traffic
  for _, p in ipairs(c.profiles) do
    local at, u = c.at[p.iccid], c.usage[p.iccid]
    out[#out + 1] = p.iccid:sub(-2) .. (c.start == p.iccid and "*" or "") .. "{home " .. p.home_mcc .. ", on "
      .. tostring(at.mcc) .. (c.covered[p.iccid] and "" or ", dead") .. ", used " .. u.total / GB .. "/" .. u.roaming / GB
      .. ", fails " .. table.concat(c.fails[p.iccid], "+") .. "}"
  end
  return table.concat(out, "; ")
end

local function step(c, w)
  return F.enables(W.step(w, { add = c.covered[w.card] and c.traffic or 0 }))[1]
end

-- Runs a case from c.start and returns what broke (nil: nothing) and whether it was judged to the end: a case in which
-- the last working profile runs out of data is not.
local function check(c, over)
  local w = sim(c, c.start, over)
  local span = (1 + c.failures) * c.turn
  local stay = c.cfg.outage_minutes * 60 + 3 * TICK
  local since, off, switches, failed, cuts, gap_cuts = w.now, 0, 0, 0, 0, 0
  for i = 1, math.ceil((span + 12 * HOUR) / TICK) do
    local to = step(c, w)
    if count_working(c, w.state) == 0 then
      return nil, false
    end
    local on = works(c, w.state, w.card)
    local lost = to ~= nil and to ~= w.card and works(c, w.state, to)
    if on and i * TICK <= span then
      failed, cuts = 0, 0 -- what failed before the 12 h counts only while it still keeps the daemon off
    end
    failed = failed + (lost and 1 or 0)
    if to and w.state.switch.resumed then
      cuts, gap_cuts = cuts + 1, gap_cuts + 1
    end
    if on or lost then
      since, gap_cuts = w.now, 0
    elseif w.now - since > c.turn + gap_cuts * stay then
      return "(i) off a working profile for more than a turn, " .. c.turn .. " s", true
    end
    if i * TICK > span then
      switches, off = switches + (to and 1 or 0), off + (on and 0 or TICK)
    end
  end
  local cfg, working = c.cfg, count_working(c, w.state)
  local bad = #c.profiles - working
  local visits = math.ceil((12 * HOUR + stay) / (math.max(6 * HOUR, c.turn) + stay))
  local waits = math.max(0, math.ceil((bad - 1) / cfg.max_switches_per_hour)) * HOUR
  local again = math.max(cfg.cooldown_minutes * 60, bad * stay) + HOUR
  local off_max = visits * (bad * stay + waits) + failed * again + cuts * stay
  if off > off_max or (cfg.outage_minutes <= 60 and failed + cuts == 0 and off > 6 * HOUR) then
    return "(ii) off a working profile for " .. off .. " s of the last 12 h, limit " .. off_max, true
  end
  local switches_max = 2 * visits * bad + working + failed * (bad + 1) + cuts
  if switches > switches_max then
    return "(iii) " .. switches .. " switches in the last 12 h, limit " .. switches_max, true
  end
  return nil, true
end

return {
  ["saving on: a working profile is reached within a turn of the list, kept most of the time, in few switches"] =
    function(t)
      local broken, judged, older = {}, 0, 0
      for seed = 1, CASES do
        local c = generate(seed)
        if c.start then
          local what, whole = check(c)
          judged = judged + (whole and 1 or 0)
          if what and what:match("^%(i%)") and check(c, { save_roaming = false }) == what then
            older = older + 1
          elseif what then
            broken[#broken + 1] = what .. " :: " .. show(c)
          end
        end
      end
      t.eq(table.concat(broken, "\n"), "")
      t.ok(judged > CASES / 2, "cases judged: " .. judged)
      t.ok(older <= judged / 100, "cases with the older weakness: " .. older)
    end,

  ["saving off: every switch goes where pick_target says, whatever holds are left from before"] = function(t)
    local switches = 0
    for seed = 1, CASES do
      local c = generate(seed)
      local off, held = { save_roaming = false }, util.deep_copy(c)
      for i, p in ipairs(c.profiles) do
        held.usage[p.iccid].save_hold_until = F.T0 + (seed * i % 5) * 6 * HOUR
      end
      local w, h = sim(c, c.first, off), sim(held, c.first, off)
      for _ = 1, 6 * HOUR / TICK do
        local from = w.card
        local to = step(c, w)
        t.eq(step(held, h), to, "with old holds :: " .. show(c))
        if to then
          switches = switches + 1
          local at = c.at[from]
          local obs = { now = w.now, mcc = at.mcc, reg = at.reg, esim = F.esim(from, { F.row(F.A), F.row(F.B), F.row(F.C),
            F.row(F.D), F.row(W.E) }) }
          t.eq(to, policy.pick_target(w.cfg, w.state, obs, w.state.roaming, from), show(c))
        end
      end
    end
    t.ok(switches > CASES, "switches compared: " .. switches)
  end,

  ["older than saving: with its roaming cap used, a profile is not tried from a network that is not its home one"] =
    function(t)
      -- A is out of data. B's cap is used, but on its own network it would be at home.
      local function run(save)
        local w = W.world({ [F.A] = W.used(48), [F.B] = W.used(30, 30) }, { cfg = { save_roaming = save },
          profiles = { W.plan(F.A, { home_mcc = "234" }), W.plan(F.B, { home_mcc = "235" }) } })
        w.at = { [F.A] = { mcc = "234" }, [F.B] = { mcc = "235" } }
        return { W.run(w, HOUR), w.state.alerts.exhausted }
      end
      t.eq({ run(true), run(false) }, { { {}, true }, { {}, true } })
    end,
}
