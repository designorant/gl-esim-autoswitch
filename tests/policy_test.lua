local policy = require("esim_autoswitch.policy")

local A = "89000000000000000011"
local B = "89000000000000000022"
local C = "89000000000000000033"
local GB = 1e9
local NOW = 1800000000

local function merge(base, over)
  local out = {}
  for k, v in pairs(base) do
    out[k] = v
  end
  for k, v in pairs(over or {}) do
    out[k] = v
  end
  return out
end

local function cfg(over)
  return merge({ location = "auto", margin_pct = 5, outage_minutes = 10, profiles = {} }, over)
end

local function pcfg(over)
  return merge({ iccid = A, enabled = true, total_bytes = 10 * GB, roaming_bytes = 4 * GB }, over)
end

local function row(iccid, class)
  return { iccid = iccid, class = class or 2, name = "p" }
end

-- eligibility with a default config, a present operational row and home location; over replaces any argument.
local function elig(o)
  o = o or {}
  local present = row(A)
  if o.absent then
    present = nil
  elseif o.present then
    present = o.present
  end
  return policy.eligibility(cfg(o.cfg), pcfg(o.p), o.ps or {}, present, o.roaming or false, o.now or NOW)
end

local function three(over)
  return cfg(merge({ profiles = { pcfg({ iccid = A }), pcfg({ iccid = B }), pcfg({ iccid = C }) } }, over))
end

local ESIM = { active = A, profiles = { row(A), row(B), row(C) } }

-- The observation pick_target reads: the card, the time and the serving MCC.
local function at(esim, now, mcc)
  return { esim = esim, now = now or NOW, mcc = mcc }
end

return {
  ["is_roaming: location home and roaming force the answer"] = function(t)
    t.eq(policy.is_roaming(cfg({ location = "home" }), pcfg(), { reg = "roaming" }, true), false)
    t.eq(policy.is_roaming(cfg({ location = "roaming" }), pcfg(), { reg = "home" }, false), true)
  end,

  ["is_roaming: auto reads registration roaming"] = function(t)
    t.eq(policy.is_roaming(cfg(), pcfg(), { reg = "roaming" }, false), true)
    t.eq(policy.is_roaming(cfg(), pcfg(), { reg = "home" }, true), false)
  end,

  ["is_roaming: auto compares serving MCC with home_mcc"] = function(t)
    local p = pcfg({ home_mcc = "234" })
    t.eq(policy.is_roaming(cfg(), p, { reg = "home", mcc = "262" }, false), true, "differs")
    t.eq(policy.is_roaming(cfg(), p, { reg = "home", mcc = "234" }, true), false, "matches")
    t.eq(policy.is_roaming(cfg(), p, { mcc = "262" }, nil), true, "no registration reading")
  end,

  ["is_roaming: unknown reading keeps the last value"] = function(t)
    t.eq(policy.is_roaming(cfg(), pcfg(), {}, true), true)
    t.eq(policy.is_roaming(cfg(), pcfg(), { reg = "none" }, false), false)
    t.eq(policy.is_roaming(cfg(), pcfg(), { mcc = "262" }, true), true, "MCC without home_mcc")
    t.eq(policy.is_roaming(cfg(), nil, {}, nil), nil, "unconfigured profile, no reading")
  end,

  ["eligibility: a fresh profile is eligible"] = function(t)
    local ok, reason = elig()
    t.eq(ok, true)
    t.eq(reason, nil)
  end,

  ["eligibility: disabled or unconfigured"] = function(t)
    t.eq({ elig({ p = { enabled = false } }) }, { false, "disabled" })
    t.eq({ policy.eligibility(cfg(), nil, {}, row(A), false, NOW) }, { false, "disabled" })
  end,

  ["eligibility: absent from the card"] = function(t)
    t.eq({ elig({ absent = true }) }, { false, "absent" })
  end,

  ["eligibility: a configured setup profile (class 1) is eligible; an unknown class never is"] = function(t)
    t.eq({ elig({ present = row(A, 1) }) }, { true }, "a configured setup profile")
    t.eq({ elig({ present = { iccid = A } }) }, { false, "class" }, "class nil")
    t.eq({ elig({ present = row(A, 3) }) }, { false, "class" })
    t.eq({ elig({ present = row(A, "2") }) }, { true }, "class as a string")
  end,

  ["eligibility: total limit applies the margin"] = function(t)
    t.eq({ elig({ ps = { total = 9.5 * GB - 1 } }) }, { true }, "just under 95%")
    t.eq({ elig({ ps = { total = 9.5 * GB } }) }, { false, "total" }, "at 95%")
    t.eq({ elig({ ps = { total = 10 * GB - 1 }, cfg = { margin_pct = 0 } }) }, { true }, "no margin")
  end,

  ["eligibility: no total limit never yields total"] = function(t)
    t.eq({ elig({ p = { total_bytes = false }, ps = { total = 1e15 } }) }, { true })
    local ok = policy.eligibility(cfg(), { iccid = A, enabled = true }, { total = 1e15 }, row(A), false, NOW)
    t.eq(ok, true, "nil total_bytes")
  end,

  ["eligibility: roaming cap only while roaming"] = function(t)
    t.eq({ elig({ ps = { total = 4 * GB, roaming = 4 * GB }, roaming = true }) }, { false, "roaming" })
    t.eq({ elig({ ps = { total = 4 * GB, roaming = 4 * GB }, roaming = false }) }, { true }, "usable at home")
  end,

  ["eligibility: no roaming cap never yields roaming"] = function(t)
    local p = { iccid = A, enabled = true, total_bytes = 10 * GB }
    local ok = policy.eligibility(cfg(), p, { total = GB, roaming = 1e12 }, row(A), true, NOW)
    t.eq(ok, true)
  end,

  ["eligibility: cooldown until its expiry"] = function(t)
    t.eq({ elig({ ps = { cooldown_until = NOW + 1 } }) }, { false, "cooldown" })
    t.eq({ elig({ ps = { cooldown_until = NOW } }) }, { true }, "expired at now")
  end,

  ["pick_target: first eligible from the top"] = function(t)
    t.eq(policy.pick_target(three(), { profiles = {} }, at(ESIM), false), A)
    local state = { profiles = { [A] = { total = 10 * GB } } }
    t.eq(policy.pick_target(three(), state, at(ESIM), false), B)
  end,

  ["pick_target: skips the excluded profile"] = function(t)
    t.eq(policy.pick_target(three(), { profiles = {} }, at(ESIM), false, A), B)
  end,

  ["pick_target: skips absent and unknown-class profiles"] = function(t)
    local esim = { active = C, profiles = { { iccid = B }, row(C) } }
    t.eq(policy.pick_target(three(), { profiles = {} }, at(esim), false), C)
  end,

  ["pick_target: a roaming-capped profile is chosen at home"] = function(t)
    local state = { profiles = { [A] = { total = 5 * GB, roaming = 4 * GB } } }
    t.eq(policy.pick_target(three(), state, at(ESIM), false), A, "home")
    t.eq(policy.pick_target(three(), state, at(ESIM), true), B, "roaming")
  end,

  ["F2 pick_target: each candidate roams by its own home_mcc"] = function(t)
    local c = three({ profiles = { pcfg({ iccid = A }), pcfg({ iccid = B, home_mcc = "310" }),
      pcfg({ iccid = C, home_mcc = "234" }) } })
    local state = { profiles = { [A] = { total = 10 * GB }, [B] = { total = 4 * GB, roaming = 4 * GB } } }
    t.eq(policy.pick_target(c, state, at(ESIM, NOW, "234"), false), C, "B roams on 234")
    t.eq(policy.pick_target(c, state, at(ESIM, NOW, "310"), true), B, "B is home on 310")
    t.eq(policy.pick_target(c, state, at(ESIM), false), B, "no MCC: the active flag (home)")
    t.eq(policy.pick_target(c, state, at(ESIM), true), C, "no MCC: the active flag (roaming)")
    local home = three({ location = "home", profiles = c.profiles })
    t.eq(policy.pick_target(home, state, at(ESIM, NOW, "234"), true), B, "location home forces every candidate")
  end,

  ["pick_target: all exhausted gives nil"] = function(t)
    local full = { total = 10 * GB }
    local state = { profiles = { [A] = full, [B] = full, [C] = { cooldown_until = NOW + 60 } } }
    t.eq(policy.pick_target(three(), state, at(ESIM), false), nil)
  end,

  ["pick_target: a cooldown expires"] = function(t)
    local state = { profiles = { [A] = { cooldown_until = NOW + 60 } } }
    t.eq(policy.pick_target(three(), state, at(ESIM), false), B, "in cooldown")
    t.eq(policy.pick_target(three(), state, at(ESIM, NOW + 60), false), A, "expired")
  end,

  ["pick_fresh: the first eligible with no hold running; all held, the one rejected first"] = function(t)
    local function pick(a, b, c, exclude)
      local state = { profiles = { [A] = a, [B] = b, [C] = c } }
      return policy.pick_fresh(three(), state, at(ESIM), false, exclude)
    end
    local function held(s, seq)
      return { save_hold_until = type(s) == "number" and NOW + s or s, save_hold_seq = seq }
    end
    t.eq({ pick(), pick(held(60)), pick(held(0)), pick(held("x")) }, { A, B, A, A }, "a hold that ended or is odd is none")
    t.eq({ pick(held(90, 9), held(60, 7), held(70, 8)), pick(held(90, 9), held(60, 7), held(70, 8), B) }, { B, C })
    t.eq(pick(held(60, 9), held(90, 7), held(70, 8)), B, "the order of rejection, not when a hold ends")
    t.eq(pick(held(60, 1), held(60), held(60)), B, "a hold saved without a number is the oldest; a tie: list order")
    t.eq(pick(held(0, 1), held(60, 2), held(60, 3)), A, "a hold that ended is none, whatever its number")
    t.eq(pick(held(90, 2), { save_hold_until = NOW + 60, save_hold_seq = 1, cooldown_until = NOW + 1 },
      { total = 10 * GB }), A, "eligible only")
    t.eq(pick({ total = 10 * GB }, { total = 10 * GB }, { cooldown_until = NOW + 1 }), nil)
  end,

  ["fuse_allows: a fractional limit lets a switch start while fewer than that are recorded"] = function(t)
    local function allows(limit, recorded, n)
      local times = {}
      for i = 1, recorded do
        times[i] = NOW - i
      end
      return policy.fuse_allows({ max_switches_per_hour = limit }, { switch_times = times }, n, NOW)
    end
    t.eq({ allows(2, 1, 1), allows(2, 2, 1), allows(2.5, 2, 1), allows(2.5, 3, 1) }, { true, false, true, false })
    t.eq({ allows(2, 0, 2), allows(2, 1, 2), allows(2.5, 1, 2), allows(2.5, 2, 2) }, { true, false, true, false })
  end,

  ["save_hold_s: six hours, or a full turn of the list when that is longer"] = function(t)
    local function hold(minutes, timeout)
      return policy.save_hold_s(three({ outage_minutes = minutes, switch_timeout_s = timeout }))
    end
    t.eq({ hold(10, 180), hold(57, 180), hold(60, 180), hold(240, 900) }, { 21600, 21600, 22140, 56700 })
  end,

  ["outage: no registration or no IPv4 starts the timer"] = function(t)
    t.eq((policy.outage({}, cfg(), { now = NOW, reg = "none", has_ip = true })), NOW)
    t.eq((policy.outage({}, cfg(), { now = NOW, reg = "home", has_ip = false })), NOW)
    t.eq((policy.outage({ outage_since = NOW - 5 }, cfg(), { now = NOW, reg = "none" })), NOW - 5, "kept")
  end,

  ["outage: limited registration (emergency only, unknown) is out, as on the base branch"] = function(t)
    -- 5G emergency-only, LTE not registered, an IPv4 address kept and the probe off: the outage is timed.
    t.eq({ policy.service(cfg(), { reg = "limited", has_ip = true }) }, { "out", "no_registration" })
    t.eq((policy.outage({}, cfg(), { now = NOW, reg = "limited", has_ip = true })), NOW)
    local _, fired = policy.outage({ outage_since = NOW - 600 }, cfg(), { now = NOW, reg = "limited", has_ip = true })
    t.eq(fired, true)
  end,

  ["outage: service clears the timer"] = function(t)
    local since, fired = policy.outage({ outage_since = NOW - 5 }, cfg(), { now = NOW, reg = "roaming", has_ip = true })
    t.eq(since, nil)
    t.eq(fired, false)
  end,

  ["outage: unknown readings neither start nor clear"] = function(t)
    t.eq((policy.outage({}, cfg(), { now = NOW })), nil, "nil readings")
    t.eq((policy.outage({}, cfg(), { now = NOW, reg = "home" })), nil, "registered, IP unknown")
    t.eq((policy.outage({ outage_since = NOW - 5 }, cfg(), { now = NOW, reg = "home" })), NOW - 5)
  end,

  ["outage: fires after outage_minutes"] = function(t)
    local state = { outage_since = NOW - 600 }
    t.eq({ policy.outage(state, cfg(), { now = NOW - 1, reg = "none" }) }, { NOW - 600, false }, "before")
    t.eq({ policy.outage(state, cfg(), { now = NOW, reg = "none" }) }, { NOW - 600, true }, "at")
    t.eq({ policy.outage(state, cfg(), { now = NOW }) }, { NOW - 600, false }, "unknown reading keeps it, never fires")
  end,

  ["outage: outage_minutes 0 never fires"] = function(t)
    local _, fired = policy.outage({ outage_since = 0 }, cfg({ outage_minutes = 0 }), { now = NOW, reg = "none" })
    t.eq(fired, false)
  end,
}
