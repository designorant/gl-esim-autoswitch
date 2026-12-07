-- signal_rule: when the daemon reads the modem signal outside the every-10th-tick cadence.
local rule = require("esim_autoswitch.signal_rule")
local EF = require("engine_fixtures")
local A, B = EF.A, EF.B

local LTE = { rat = "LTE", rsrp = -100, at = 1 }
local NR = { rat = "NR5G-SA", raw = { -90 }, at = 1 }
local NOSERVICE = { rat = "NOSERVICE", raw = {} }

return {
  ["want: no active profile never wants a reading"] = function(t)
    t.eq(rule.want({}, nil, nil), false)
    t.eq(rule.want({ [A] = {} }, nil, A), false)
    t.eq(rule.want(nil, nil, nil), false)
  end,

  ["want: a profile with no stored signal wants one"] = function(t)
    t.eq(rule.want({}, A, A), true, "no row")
    t.eq(rule.want({ [A] = { total = 1 } }, A, A), true, "row without signal")
    t.eq(rule.want(nil, A, A), true, "no profiles table")
  end,

  ["want: a stored NOSERVICE wants a new reading"] = function(t)
    t.eq(rule.want({ [A] = { signal = NOSERVICE } }, A, A), true)
  end,

  ["want: a stored reading that shows service does not, whatever its RAT or rsrp"] = function(t)
    t.eq(rule.want({ [A] = { signal = LTE } }, A, A), false, "LTE")
    t.eq(rule.want({ [A] = { signal = NR } }, A, A), false, "NR5G-SA, rsrp nil")
    t.eq(rule.want({ [A] = { signal = { rat = "LTE" } } }, A, A), false, "LTE without rsrp")
  end,

  ["want: a stored signal with no usable rat wants a new reading"] = function(t)
    t.eq(rule.want({ [A] = { signal = { rat = "" } } }, A, A), true, "empty rat")
    t.eq(rule.want({ [A] = { signal = { rsrp = -90 } } }, A, A), true, "no rat")
    t.eq(rule.want({ [A] = { signal = "LTE" } }, A, A), true, "not a table")
  end,

  ["want: the first tick on a profile does, even with a stored reading"] = function(t)
    t.eq(rule.want({ [B] = { signal = LTE } }, B, A), true, "switched from A")
    t.eq(rule.want({ [A] = { signal = LTE } }, A, nil), true, "no previous tick")
    t.eq(rule.want({ [B] = { signal = NR } }, B, A), true, "NR5G-SA, switched from A")
  end,

  ["want: a due activation asks even when the stored reading shows service"] = function(t)
    t.eq(rule.want({ [A] = { signal = LTE } }, A, A, true), true, "due")
    t.eq(rule.want({ [A] = { signal = LTE } }, A, A, false), false, "not due")
    t.eq(rule.want({ [A] = { signal = LTE } }, nil, A, true), false, "no active profile")
  end,

  ["track: the first tick on a profile makes the activation due; a reading that shows service clears it"] = function(t)
    local esim = { active = B, profiles = { { iccid = B } } }
    local prev, due = rule.track(A, false, esim, NOSERVICE)
    t.eq({ prev, due }, { B, true }, "switched to B, no service yet")
    prev, due = rule.track(prev, due, esim, nil)
    t.eq({ prev, due }, { B, true }, "an unreadable signal keeps it due")
    prev, due = rule.track(prev, due, esim, LTE)
    t.eq({ prev, due }, { B, false }, "service clears it")
    prev, due = rule.track(prev, due, esim, nil)
    t.eq({ prev, due }, { B, false }, "and it stays clear")
  end,

  ["track: a reading that shows service on the activation's first tick leaves nothing due"] = function(t)
    local esim = { active = B, profiles = { { iccid = B } } }
    local prev, due = rule.track(A, false, esim, NR)
    t.eq({ prev, due }, { B, false })
  end,

  ["track: an unreadable card keeps both"] = function(t)
    local prev, due = rule.track(A, true, nil, LTE)
    t.eq({ prev, due }, { A, true }, "no card reading")
  end,

  ["track: a valid card reading with no active profile clears prev_active; an unreadable one keeps it"] = function(t)
    local none = { profiles = { { iccid = A }, { iccid = B } } }
    local prev, due = rule.track(A, false, none, nil)
    t.eq({ prev, due }, { nil, false }, "valid, zero active")
    prev, due = rule.track(A, false, { active = A }, nil)
    t.eq({ prev, due }, { A, false }, "malformed reading: unreadable")
    prev, due = rule.track(A, false, nil, nil)
    t.eq({ prev, due }, { A, false }, "no reading")
    local two = { profiles = { { iccid = A, active = true }, { iccid = B, active = true } } }
    prev, due = rule.track(A, false, two, nil)
    t.eq({ prev, due }, { A, false }, "two active rows: not a confirmed zero")
  end,

  ["keep: an NR5G-SA reading (rsrp nil) replaces a stored LTE reading"] = function(t)
    t.eq(rule.keep(LTE, NR), true)
  end,

  ["keep: NOSERVICE never replaces LTE or NR5G-SA"] = function(t)
    t.eq(rule.keep(LTE, NOSERVICE), false, "LTE")
    t.eq(rule.keep(NR, NOSERVICE), false, "NR5G-SA")
  end,

  ["keep: NOSERVICE is stored when nothing is, or NOSERVICE is"] = function(t)
    t.eq(rule.keep(nil, NOSERVICE), true)
    t.eq(rule.keep(NOSERVICE, NOSERVICE), true)
  end,

  ["keep: a service reading replaces a stored NOSERVICE, none, or an older reading"] = function(t)
    t.eq(rule.keep(NOSERVICE, LTE), true, "LTE over NOSERVICE")
    t.eq(rule.keep(NOSERVICE, NR), true, "NR5G-SA over NOSERVICE")
    t.eq(rule.keep(nil, NR), true, "NR5G-SA over nothing")
    t.eq(rule.keep(LTE, { rat = "LTE", rsrp = -120 }), true, "newer LTE")
  end,
}
