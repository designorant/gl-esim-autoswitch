local dates = require("esim_autoswitch.dates")

local function roll(...)
  local next, day, periods = dates.roll(...)
  return { next = next, day = day, periods = periods }
end

return {
  ["parse accepts a valid date"] = function(t)
    t.eq(dates.parse("2026-12-07"), { y = 2026, m = 12, d = 7 })
  end,

  ["parse rejects invalid strings"] = function(t)
    t.eq(dates.parse("2026-02-30"), nil, "Feb 30")
    t.eq(dates.parse(""), nil, "empty")
    t.eq(dates.parse(nil), nil, "nil")
    t.eq(dates.parse("2026-13-01"), nil, "month 13")
    t.eq(dates.parse("2026-00-10"), nil, "month 0")
    t.eq(dates.parse("2026-01-00"), nil, "day 0")
    t.eq(dates.parse("2026-1-01"), nil, "short month")
    t.eq(dates.parse(" 2026-01-01"), nil, "leading space")
    t.eq(dates.parse("2026-01-01x"), nil, "trailing junk")
    t.eq(dates.parse(20260101), nil, "number")
  end,

  ["leap years"] = function(t)
    t.ok(dates.parse("2028-02-29"), "2028 is leap")
    t.eq(dates.parse("2027-02-29"), nil, "2027 is not leap")
    t.eq(dates.parse("2100-02-29"), nil, "2100 is not leap")
    t.ok(dates.parse("2000-02-29"), "2000 is leap")
    t.eq(dates.days_in_month(2028, 2), 29)
    t.eq(dates.days_in_month(2100, 2), 28)
    t.eq(dates.days_in_month(2026, 4), 30)
    t.eq(dates.days_in_month(2026, 12), 31)
  end,

  ["format pads fields"] = function(t)
    t.eq(dates.format({ y = 2027, m = 3, d = 5 }), "2027-03-05")
  end,

  ["add_days crosses month, leap day and year end"] = function(t)
    t.eq(dates.add_days("2028-02-28", 1), "2028-02-29")
    t.eq(dates.add_days("2028-02-29", 1), "2028-03-01")
    t.eq(dates.add_days("2100-02-28", 1), "2100-03-01")
    t.eq(dates.add_days("2026-12-31", 1), "2027-01-01")
    t.eq(dates.add_days("2027-01-01", -1), "2026-12-31")
    t.eq(dates.add_days("2026-12-07", 0), "2026-12-07")
  end,

  ["add_days rejects bad input"] = function(t)
    t.eq(dates.add_days("2026-02-30", 1), nil)
    t.eq(dates.add_days("2026-01-01", 1.5), nil)
    t.eq(dates.add_days("2026-01-01", nil), nil)
  end,

  ["add_days matches a naive day counter from 2024 to 2101"] = function(t)
    local y, m, d = 2024, 1, 1
    local n = 0
    while y < 2102 do
      local s = string.format("%04d-%02d-%02d", y, m, d)
      t.eq(dates.add_days("2024-01-01", n), s, "offset " .. n)
      t.eq(dates.add_days(s, -n), "2024-01-01", "back from " .. s)
      d = d + 1
      if d > dates.days_in_month(y, m) then
        d, m = 1, m + 1
        if m > 12 then
          m, y = 1, y + 1
        end
      end
      n = n + 1
    end
  end,

  ["compare"] = function(t)
    t.eq(dates.compare("2026-12-07", "2026-12-08"), -1)
    t.eq(dates.compare("2027-01-01", "2026-12-31"), 1)
    t.eq(dates.compare("2026-12-07", "2026-12-07"), 0)
    t.eq(dates.compare("2026-02-30", "2026-12-07"), nil, "invalid left")
    t.eq(dates.compare("2026-12-07", nil), nil, "invalid right")
  end,

  ["advance 30d across a year end"] = function(t)
    local next, day = dates.advance("2026-12-15", "30d", nil)
    t.eq(next, "2027-01-14")
    t.eq(day, nil)
  end,

  ["advance monthly keeps reset_day 31 through February"] = function(t)
    local n1, d1 = dates.advance("2027-01-31", "monthly", nil)
    t.eq({ n1, d1 }, { "2027-02-28", 31 })
    local n2, d2 = dates.advance(n1, "monthly", d1)
    t.eq({ n2, d2 }, { "2027-03-31", 31 })
    local n3, d3 = dates.advance("2028-01-31", "monthly", nil)
    t.eq({ n3, d3 }, { "2028-02-29", 31 }, "leap February")
    local n4, d4 = dates.advance("2027-04-30", "monthly", 31)
    t.eq({ n4, d4 }, { "2027-05-31", 31 })
  end,

  ["advance monthly rolls over the year"] = function(t)
    local next, day = dates.advance("2026-12-05", "monthly", nil)
    t.eq({ next, day }, { "2027-01-05", 5 })
  end,

  ["advance monthly ignores a bad reset_day"] = function(t)
    local next, day = dates.advance("2027-01-10", "monthly", 40)
    t.eq({ next, day }, { "2027-02-10", 10 })
  end,

  ["advance none, unknown rule and invalid date return nil"] = function(t)
    t.eq(dates.advance("2027-01-05", "none", nil), nil)
    t.eq(dates.advance("2027-01-05", "weekly", nil), nil)
    t.eq(dates.advance("2027-02-30", "30d", nil), nil)
  end,

  ["roll: today before next_reset is not due"] = function(t)
    t.eq(roll("2027-01-05", "30d", nil, "2027-01-04"), { next = "2027-01-05", periods = 0 })
    t.eq(roll("2027-01-05", "none", nil, "2027-01-04"), { next = "2027-01-05", periods = 0 })
  end,

  ["roll: today equal to next_reset is due"] = function(t)
    t.eq(roll("2027-01-05", "30d", nil, "2027-01-05"), { next = "2027-02-04", periods = 1 })
    t.eq(roll("2027-01-05", "monthly", nil, "2027-01-05"), { next = "2027-02-05", day = 5, periods = 1 })
  end,

  ["roll: none with a due date ends resets"] = function(t)
    t.eq(roll("2027-01-05", "none", nil, "2027-03-01"), { periods = 1 })
  end,

  ["roll: several 30d periods missed"] = function(t)
    -- Due dates: 01-05, 02-04, 03-06, 04-05. Today 04-05 makes all four due; next is 05-05.
    t.eq(roll("2027-01-05", "30d", nil, "2027-04-05"), { next = "2027-05-05", periods = 4 })
    t.eq(roll("2027-01-05", "30d", nil, "2027-04-04"), { next = "2027-04-05", periods = 3 })
  end,

  ["roll: 30d across a year end"] = function(t)
    t.eq(roll("2026-12-20", "30d", nil, "2027-01-02"), { next = "2027-01-19", periods = 1 })
  end,

  ["roll: several monthly periods missed keep reset_day"] = function(t)
    t.eq(roll("2027-01-31", "monthly", nil, "2027-04-15"), { next = "2027-04-30", day = 31, periods = 3 })
    t.eq(roll("2027-11-15", "monthly", 15, "2028-02-20"), { next = "2028-03-15", day = 15, periods = 4 })
  end,

  ["roll: invalid input does nothing"] = function(t)
    t.eq(roll("2026-02-30", "30d", nil, "2027-01-01"), { next = "2026-02-30", periods = 0 })
    t.eq(roll(nil, "monthly", nil, "2027-01-01"), { periods = 0 })
    t.eq(roll("2027-01-05", "30d", 5, nil), { next = "2027-01-05", day = 5, periods = 0 })
    t.eq(roll("2027-01-05", "weekly", nil, "2027-03-01"), { next = "2027-01-05", periods = 0 })
  end,
}
