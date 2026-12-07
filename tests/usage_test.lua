local usage = require("esim_autoswitch.usage")

local A = "89000000000000000011"
local B = "89000000000000000022"

local function deep_copy(v)
  if type(v) ~= "table" then
    return v
  end
  local out = {}
  for k, x in pairs(v) do
    out[k] = deep_copy(x)
  end
  return out
end

local function delta(last, sample)
  local d, new_last = usage.delta(last, sample)
  return { d = d, last = new_last }
end

return {
  ["delta: first sample sets the baseline"] = function(t)
    local sample = { rx = 1000, tx = 200 }
    local r = delta(nil, sample)
    t.eq(r, { d = { rx = 0, tx = 0 }, last = { rx = 1000, tx = 200 } })
    t.ok(not rawequal(r.last, sample), "new_last is a fresh table")
  end,

  ["delta: normal increase"] = function(t)
    t.eq(delta({ rx = 1000, tx = 200 }, { rx = 1500, tx = 260 }),
      { d = { rx = 500, tx = 60 }, last = { rx = 1500, tx = 260 } })
  end,

  ["delta: unchanged counters give zero"] = function(t)
    t.eq(delta({ rx = 7, tx = 9 }, { rx = 7, tx = 9 }), { d = { rx = 0, tx = 0 }, last = { rx = 7, tx = 9 } })
  end,

  ["delta: restart on one field counts the new value for that field"] = function(t)
    t.eq(delta({ rx = 5000, tx = 300 }, { rx = 120, tx = 350 }),
      { d = { rx = 120, tx = 50 }, last = { rx = 120, tx = 350 } })
  end,

  ["delta: restart on both fields"] = function(t)
    t.eq(delta({ rx = 5000, tx = 300 }, { rx = 40, tx = 10 }),
      { d = { rx = 40, tx = 10 }, last = { rx = 40, tx = 10 } })
  end,

  ["delta: nil sample keeps the baseline"] = function(t)
    local last = { rx = 5000, tx = 300 }
    local r = delta(last, nil)
    t.eq(r, { d = { rx = 0, tx = 0 }, last = { rx = 5000, tx = 300 } })
    t.ok(not rawequal(r.last, last), "kept baseline is a copy")
    t.eq(delta(nil, nil), { d = { rx = 0, tx = 0 } }, "no baseline, no sample")
  end,

  ["delta: a malformed sample counts as no sample"] = function(t)
    local last = { rx = 10, tx = 10 }
    t.eq(delta(last, { rx = 20 }), { d = { rx = 0, tx = 0 }, last = last }, "missing tx")
    t.eq(delta(last, { rx = -1, tx = 20 }), { d = { rx = 0, tx = 0 }, last = last }, "negative")
    t.eq(delta(last, { rx = 0 / 0, tx = 20 }), { d = { rx = 0, tx = 0 }, last = last }, "NaN")
    t.eq(delta(last, { rx = "20", tx = 20 }), { d = { rx = 0, tx = 0 }, last = last }, "string")
  end,

  ["delta: a malformed baseline is replaced"] = function(t)
    t.eq(delta({ rx = "x" }, { rx = 20, tx = 30 }), { d = { rx = 0, tx = 0 }, last = { rx = 20, tx = 30 } })
  end,

  ["delta: values near 2^40 stay exact"] = function(t)
    local base = 2 ^ 40
    local r = delta({ rx = base + 1, tx = base + 3 }, { rx = base + 1 + 123456789, tx = base + 4 })
    t.eq(r.d, { rx = 123456789, tx = 1 })
    t.ok(r.last.rx == 1099511627777 + 123456789, "exact baseline")
  end,

  ["book: home traffic adds to total only"] = function(t)
    local p = usage.book({ [A] = { total = 100, roaming = 10 } }, A, { rx = 40, tx = 2 }, false)
    t.eq(p, { [A] = { total = 142, roaming = 10 } })
  end,

  ["book: roaming traffic adds to total and roaming"] = function(t)
    local p = usage.book({ [A] = { total = 100, roaming = 10 } }, A, { rx = 40, tx = 2 }, true)
    t.eq(p, { [A] = { total = 142, roaming = 52 } })
  end,

  ["book: unknown iccid creates the entry"] = function(t)
    local p = usage.book({ [A] = { total = 1, roaming = 0 } }, B, { rx = 5, tx = 5 }, false)
    t.eq(p, { [A] = { total = 1, roaming = 0 }, [B] = { total = 10, roaming = 0 } })
    t.eq(usage.book(nil, A, { rx = 1, tx = 2 }, true), { [A] = { total = 3, roaming = 3 } }, "nil map")
    t.eq(usage.book({}, A, { rx = 0, tx = 0 }, false), { [A] = { total = 0, roaming = 0 } }, "zero bytes")
  end,

  ["F1 add: books total and roaming bytes separately"] = function(t)
    local before = { [A] = { total = 100, roaming = 10, reset_day = 5 } }
    t.eq(usage.add(before, A, 50, 20), { [A] = { total = 150, roaming = 30, reset_day = 5 } })
    t.eq(before[A].total, 100, "input untouched")
    t.eq(usage.add(nil, B, 7, 0), { [B] = { total = 7, roaming = 0 } }, "creates the entry")
    t.eq(usage.add(before, A, -1, 0 / 0), before, "non-counter amounts add nothing")
  end,
  ["book: nil iccid leaves profiles unchanged"] = function(t)
    local before = { [A] = { total = 1, roaming = 0 } }
    t.eq(usage.book(before, nil, { rx = 5, tx = 5 }, true), before)
  end,

  ["book: keeps the entry's other fields"] = function(t)
    local entry = {
      total = 5, roaming = 1, next_reset = "2027-01-05", reset_day = 5, cfg_next_reset = "2027-01-05",
      cooldown_until = 1800000000, signal = { rsrp = -95, sinr = 12, rat = "LTE", at = 1799999000 },
    }
    local p = usage.book({ [A] = entry }, A, { rx = 1, tx = 1 }, false)
    local want = deep_copy(entry)
    want.total = 7
    t.eq(p[A], want)
  end,

  ["book and reset do not mutate their inputs"] = function(t)
    local profiles = { [A] = { total = 100, roaming = 50, cooldown_until = 9 }, [B] = { total = 3, roaming = 0 } }
    local bytes = { rx = 10, tx = 20 }
    local snapshot, bytes_snapshot = deep_copy(profiles), deep_copy(bytes)
    local booked = usage.book(profiles, A, bytes, true)
    local reset = usage.reset(profiles, A)
    t.eq(profiles, snapshot, "profiles unchanged")
    t.eq(bytes, bytes_snapshot, "bytes unchanged")
    t.ok(not rawequal(booked, profiles) and not rawequal(booked[A], profiles[A]), "book returns new tables")
    t.ok(not rawequal(reset, profiles) and not rawequal(reset[A], profiles[A]), "reset returns new tables")
  end,

  ["book: totals near 2^40 stay exact"] = function(t)
    local p = usage.book({ [A] = { total = 2 ^ 40 + 1, roaming = 2 ^ 40 } }, A, { rx = 999999, tx = 1 }, true)
    t.ok(p[A].total == 1099511627777 + 1000000, "total exact")
    t.ok(p[A].roaming == 1099511627776 + 1000000, "roaming exact")
  end,

  ["reset: zeroes usage, clears cooldown, keeps other fields"] = function(t)
    local p = usage.reset({
      [A] = { total = 900, roaming = 80, cooldown_until = 1800000000, next_reset = "2027-01-05", reset_day = 5 },
      [B] = { total = 1, roaming = 1 },
    }, A)
    t.eq(p, {
      [A] = { total = 0, roaming = 0, next_reset = "2027-01-05", reset_day = 5 },
      [B] = { total = 1, roaming = 1 },
    })
  end,

  ["reset: unknown iccid gets a zeroed entry, nil iccid changes nothing"] = function(t)
    t.eq(usage.reset({}, A), { [A] = { total = 0, roaming = 0 } })
    t.eq(usage.reset({ [A] = { total = 4, roaming = 0 } }, nil), { [A] = { total = 4, roaming = 0 } })
  end,

  ["daemon switch boundary: book to the old profile, then a fresh baseline"] = function(t)
    -- Before enable: sample, book to the old profile, clear the baseline (spec rule 3).
    local d1, _ = usage.delta({ rx = 1000, tx = 100 }, { rx = 1600, tx = 150 })
    local p = usage.book({}, A, d1, false)
    -- First sample after the new profile is confirmed only sets the baseline.
    local d2, last = usage.delta(nil, { rx = 1900, tx = 170 })
    p = usage.book(p, B, d2, false)
    local d3 = usage.delta(last, { rx = 2000, tx = 180 })
    p = usage.book(p, B, d3, false)
    t.eq(p, { [A] = { total = 650, roaming = 0 }, [B] = { total = 110, roaming = 0 } })
  end,

  ["foreign switch: the tick's delta goes to the profile active at the previous tick"] = function(t)
    -- The active ICCID changed outside the daemon; the baseline is kept and the delta books to the old profile.
    local d, last = usage.delta({ rx = 100, tx = 10 }, { rx = 400, tx = 20 })
    local p = usage.book({}, A, d, false)
    local d2 = usage.delta(last, { rx = 500, tx = 25 })
    p = usage.book(p, B, d2, false)
    t.eq(p, { [A] = { total = 310, roaming = 0 }, [B] = { total = 105, roaming = 0 } })
  end,
}
