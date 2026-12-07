-- signal_rule: when the daemon reads the modem signal outside the every-10th-tick cadence.
local rule = require("esim_autoswitch.signal_rule")
local EF = require("engine_fixtures")
local A, B = EF.A, EF.B

local LTE = { rat = "LTE", rsrp = -100, at = 1 }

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

  ["want: NOSERVICE or a reading without rsrp wants a new one"] = function(t)
    t.eq(rule.want({ [A] = { signal = { rat = "NOSERVICE", raw = {} } } }, A, A), true)
    t.eq(rule.want({ [A] = { signal = { rat = "LTE" } } }, A, A), true)
  end,

  ["want: a stored rsrp on the same profile as last tick does not"] = function(t)
    t.eq(rule.want({ [A] = { signal = LTE } }, A, A), false)
  end,

  ["want: the first tick on a profile does, even with a stored rsrp"] = function(t)
    t.eq(rule.want({ [B] = { signal = LTE } }, B, A), true, "switched from A")
    t.eq(rule.want({ [A] = { signal = LTE } }, A, nil), true, "no previous tick")
  end,

  ["keep: a reading without rsrp never replaces one with an rsrp"] = function(t)
    t.eq(rule.keep(LTE, { rat = "NOSERVICE", raw = {} }), false)
    t.eq(rule.keep(LTE, { rat = "NR5G-SA", raw = { -90 } }), false)
  end,

  ["keep: any reading is kept when none is stored or the stored one has no rsrp"] = function(t)
    t.eq(rule.keep(nil, { rat = "NOSERVICE", raw = {} }), true)
    t.eq(rule.keep({ rat = "NOSERVICE", raw = {} }, { rat = "NOSERVICE", raw = {} }), true)
  end,

  ["keep: a reading with an rsrp always replaces"] = function(t)
    t.eq(rule.keep(LTE, { rat = "LTE", rsrp = -120 }), true)
    t.eq(rule.keep(nil, { rat = "LTE", rsrp = -120 }), true)
  end,
}
