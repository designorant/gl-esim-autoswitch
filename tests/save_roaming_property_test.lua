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
-- Disturbed runs: the same cases, each with a few events (disturb): the wall clock steps, back or forward, from 20 minutes
-- to 3 days, in mid-run, at a restart, or at a boot that starts on a wrong clock (clock_ok false until it is set right);
-- and one setting changes. Every bound is counted in elapsed time and starts again at an event: a forward step ends every
-- hold, a longer outage_minutes outlasts them, so the turn may start over. So each event, a profile's reset included, adds
-- to (ii) and (iii) what one visit to each bad profile costs, and STEP, the largest clock step the engine does not notice
-- (it delays an outage by that much).
--
-- One weakness is older than save_roaming and stays out of (i) and (ii): a profile with its roaming cap used is not tried
-- while the network in use is not its home one (policy.candidate_roaming predicts that it would roam). It counts only when
-- the same case stays off a working profile just as long with saving off; the last test shows the smallest one. A saving
-- switch never leads into it: it leaves a profile that is under its total with its home data used, so with roaming data
-- left, and that one stays eligible. A failover can, once an outage everywhere made the daemon reject a working profile
-- with its cap used: saving then takes that one last, so after a profile on another network, from which it is not tried.
-- That is about 1 disturbed run in 10000, and none of these.
local F = require("engine_fixtures")
local W = require("save_roaming_fixtures")
local daemon = require("esim_autoswitch.daemon")
local policy = require("esim_autoswitch.policy")
local util = require("esim_autoswitch.util")
local GB, HOUR, TICK = F.GB, W.HOUR, 300
local unpack = unpack or table.unpack

-- The cases judged; the disturbed ones: a range of the same seeds, wider for a one-off run (PROPERTY_SEEDS="401 3000").
local CASES = 400
local FIRST, LAST = (os.getenv("PROPERTY_SEEDS") or "1 " .. CASES):match("^(%d+) (%d+)$")
FIRST, LAST = tonumber(FIRST), tonumber(LAST)
local PERCENT = {}
for i = 1, 100 do
  PERCENT[i] = i
end
local STEP = 1200
local OPTIONS = { outage_minutes = { 1, 10, 60, 240 }, cooldown_minutes = { 1, 11, 60 }, max_switches_per_hour = { 2, 3, 6 } }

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

-- The longest a turn of the list may take, and the longest stay on a bad profile.
local function turn_of(cfg)
  return #cfg.profiles * (cfg.outage_minutes * 60 + cfg.switch_timeout_s + HOUR)
end

local function stay_of(cfg)
  return cfg.outage_minutes * 60 + 3 * TICK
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
  c.cfg = F.cfg({ save_roaming = true, tick_s = TICK, profiles = c.profiles, outage_minutes = pick(OPTIONS.outage_minutes),
    cooldown_minutes = pick(OPTIONS.cooldown_minutes), max_switches_per_hour = pick(OPTIONS.max_switches_per_hour) })
  c.traffic = pick({ 0, 1e6, 20e6 })
  c.first = pick(iccids) -- where the saving-off runs start
  c.turn = turn_of(c.cfg)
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

local function show(c, events, dark)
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
  out[#out + 1] = dark and dark > 0 and "no coverage for " .. dark .. " ticks" or nil
  for _, e in ipairs(events or {}) do
    local option, value = next(e.set or {})
    out[#out + 1] = (e.at and "tick " .. e.at or "off for " .. e.off .. " ticks") .. ": "
      .. (option and option .. " " .. value or "clock " .. e.step / HOUR .. " h" .. (e.restart and ", restart" or "")
      .. (e.back and ", clock_ok false, set right " .. e.back .. " ticks later" or ""))
  end
  return table.concat(out, "; ")
end

-- dark: no profile has coverage at the moment.
local function step(c, w, dark)
  return F.enables(W.step(w, { add = not dark and c.covered[w.card] and c.traffic or 0, obs = W.join({
    today = os.date("!%Y-%m-%d", w.now), clock_ok = w.clock_ok ~= false }, dark and W.OUT or nil) }))[1]
end

-- The events of a disturbed run of c, in a list: {at = tick} or {off = n: the nth tick spent off a working profile, when an
-- order is easiest to break}, and step = seconds, restart = bool, clock_ok = bool, back = ticks until the clock is set
-- right again, or set = {option = value}. The second value: for how many ticks no profile at all has coverage at first (0
-- in two runs of five), so that the daemon rejects working ones too.
local function disturb(c)
  local pick = picker(c.seed + 1e6)
  local events, ticks = {}, ((1 + c.failures) * c.turn + 12 * HOUR) / TICK
  local function add(e)
    e[pick({ "off", "off", "at" })] = math.ceil(pick({ ticks, c.turn / TICK, 12 }) * pick(PERCENT) / 100)
    events[#events + 1] = e
  end
  for _ = 1, pick({ 1, 1, 2 }) do
    local how = pick({ "run", "restart", "boot" })
    add({ step = pick({ -1, -1, 1 }) * pick({ STEP, HOUR, 6 * HOUR, 24 * HOUR, 72 * HOUR }), restart = how ~= "run",
      clock_ok = how ~= "boot", back = how == "boot" and pick({ 1, 5, 40 }) or nil })
  end
  local option = pick({ "outage_minutes", "outage_minutes", "cooldown_minutes", "max_switches_per_hour" })
  add({ set = { [option] = pick(OPTIONS[option]) } })
  return events, pick({ 0, 0, 5, 20, 60 })
end

local function apply(w, e)
  w.now = w.now + (e.step or 0)
  if e.clock_ok ~= nil then
    w.clock_ok = e.clock_ok
  end
  if e.restart then
    w.state = daemon.restarted(w.state)
    w.tick_no, w.mono = -1, 0
  end
  w.cfg = F.merge(w.cfg, e.set)
end

-- Applies the events due at tick i, with off ticks spent off a working profile; returns how many. left: the events to come.
local function shake(w, left, i, off)
  local n = 0
  for k = #left, 1, -1 do
    local e = left[k]
    if e.at == i or (e.off and off >= e.off) then
      table.remove(left, k)
      apply(w, e)
      n = n + 1
      if e.back then
        left[#left + 1] = { at = i + e.back, step = -e.step, clock_ok = true }
      end
    end
  end
  return n
end

-- Runs a case from c.start and returns what broke (nil: nothing) and whether it was judged to the end: a case in which
-- the last working profile runs out of data is not. events: disturb's, or none.
local function check(c, over, events, dark)
  local w = sim(c, c.start, over)
  local left = { unpack(events or {}) }
  if events then
    w.cfg.profiles = util.deep_copy(c.profiles)
    w.cfg.profiles[1].next_reset, w.cfg.profiles[1].repeat_rule = "2027-01-16", "monthly"
  end
  local turn, stay, hold = c.turn, stay_of(c.cfg), math.max(6 * HOUR, c.turn)
  local limit, cooldown = c.cfg.max_switches_per_hour, c.cfg.cooldown_minutes * 60
  dark = dark or 0
  local span = dark * TICK + (1 + c.failures) * turn
  local least = #c.profiles -- the fewest that worked at a time in the last 12 h: a reset can only add to them
  local since, off, switches, failed, cuts, gap_cuts, shocks, off_ticks = 0, 0, 0, 0, 0, 0, 0, 0
  for i = 1, math.ceil((span + 12 * HOUR) / TICK) do
    local at = i * TICK
    local shaken = shake(w, left, i, off_ticks)
    if shaken > 0 then
      turn, stay, hold = turn_of(w.cfg), math.max(stay, stay_of(w.cfg)), math.min(hold, math.max(6 * HOUR, turn_of(w.cfg)))
      limit, cooldown = math.min(limit, w.cfg.max_switches_per_hour), math.max(cooldown, w.cfg.cooldown_minutes * 60)
      since, shocks = at, shocks + shaken
    end
    local to = step(c, w, i <= dark)
    if #F.events(w.all, "reset") > 0 then
      since, shocks = at, shocks + 1
    end
    w.all = {}
    if i == dark then
      since, shocks = at, shocks + 1
    end
    local n = count_working(c, w.state)
    if n == 0 then
      return nil, false
    end
    local on = i > dark and works(c, w.state, w.card)
    off_ticks = off_ticks + (on and 0 or 1)
    local lost = to ~= nil and to ~= w.card and works(c, w.state, to)
    if on and at <= span then
      failed, cuts, shocks = 0, 0, 0 -- what came before the 12 h counts only while it still keeps the daemon off
    end
    failed = failed + (lost and 1 or 0)
    if to and w.state.switch.resumed then
      cuts, gap_cuts = cuts + 1, gap_cuts + 1
    end
    if on or lost then
      since, gap_cuts = at, 0
    elseif i > dark and at - since > turn + gap_cuts * stay then
      return "(i) off a working profile for more than a turn, " .. turn .. " s", true
    end
    if at > span then
      least = math.min(least, n)
      switches, off = switches + (to and 1 or 0), off + (on and 0 or TICK)
    end
  end
  local working = count_working(c, w.state)
  local bad = #c.profiles - least
  local visits = math.ceil((12 * HOUR + stay) / (hold + stay)) + shocks
  local waits = math.max(0, math.ceil((bad - 1) / limit)) * HOUR
  local again = math.max(cooldown, bad * stay) + HOUR
  local off_max = visits * (bad * stay + waits) + failed * again + cuts * stay + shocks * STEP
  if off > off_max or (not events and c.cfg.outage_minutes <= 60 and failed + cuts == 0 and off > 6 * HOUR) then
    return "(ii) off a working profile for " .. off .. " s of the last 12 h, limit " .. off_max, true
  end
  local switches_max = 2 * visits * bad + (1 + shocks) * working + failed * (bad + 1) + cuts
  if switches > switches_max then
    return "(iii) " .. switches .. " switches in the last 12 h, limit " .. switches_max, true
  end
  return nil, true
end

-- Judges cases first to last, disturbed or not: what broke with saving on but not with it off, how many were judged,
-- and how many stayed off a working profile just as long either way (the older weakness).
local function judge(first, last, disturbed)
  local broken, judged, older = {}, 0, 0
  for seed = first, last do
    local c = generate(seed)
    if c.start then
      local events, dark
      if disturbed then
        events, dark = disturb(c)
      end
      local what, whole = check(c, nil, events, dark)
      judged = judged + (whole and 1 or 0)
      if what and not what:match("^%(iii%)") and check(c, { save_roaming = false }, events, dark) == what then
        older = older + 1
      elseif what then
        broken[#broken + 1] = what .. " :: " .. show(c, events, dark)
      end
    end
  end
  return broken, judged, older
end

return {
  ["saving on: a working profile is reached within a turn of the list, kept most of the time, in few switches"] =
    function(t)
      local broken, judged, older = judge(1, CASES)
      t.eq(table.concat(broken, "\n"), "")
      t.ok(judged > CASES / 2, "cases judged: " .. judged)
      t.ok(older <= judged / 100, "cases with the older weakness: " .. older)
    end,

  ["saving on: the same when the clock steps, the daemon restarts and a setting changes in mid-run"] = function(t)
    local broken, judged, older = judge(FIRST, LAST, true)
    t.eq(table.concat(broken, "\n"), "")
    t.ok(judged > (LAST - FIRST) / 2, "cases judged: " .. judged)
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
