-- Civil-date arithmetic on "YYYY-MM-DD" strings. Pure: no clock, no os.time.
-- Invalid input never raises: functions return nil (or, for roll, the input unchanged and 0 periods).

local M = {}

local floor = math.floor

local function is_leap(y)
  return (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0
end

function M.days_in_month(y, m)
  if m == 2 then
    return is_leap(y) and 29 or 28
  end
  if m == 4 or m == 6 or m == 9 or m == 11 then
    return 30
  end
  return 31
end

-- days_from_civil and civil_from_days: Howard Hinnant, http://howardhinnant.github.io/date_algorithms.html
local function days_from_civil(y, m, d)
  if m <= 2 then
    y = y - 1
  end
  local era = floor(y / 400)
  local yoe = y - era * 400
  local mp = m > 2 and m - 3 or m + 9
  local doy = floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

local function civil_from_days(z)
  z = z + 719468
  local era = floor(z / 146097)
  local doe = z - era * 146097
  local yoe = floor((doe - floor(doe / 1460) + floor(doe / 36524) - floor(doe / 146096)) / 365)
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + floor(yoe / 4) - floor(yoe / 100))
  local mp = floor((5 * doy + 2) / 153)
  local d = doy - floor((153 * mp + 2) / 5) + 1
  local m = mp < 10 and mp + 3 or mp - 9
  if m <= 2 then
    y = y + 1
  end
  return y, m, d
end

-- Returns {y=, m=, d=} for a valid "YYYY-MM-DD" date, else nil.
function M.parse(s)
  if type(s) ~= "string" then
    return nil
  end
  local ys, ms, ds = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not ys then
    return nil
  end
  local y, m, d = tonumber(ys), tonumber(ms), tonumber(ds)
  if m < 1 or m > 12 or d < 1 or d > M.days_in_month(y, m) then
    return nil
  end
  return { y = y, m = m, d = d }
end

function M.format(t)
  return string.format("%04d-%02d-%02d", t.y, t.m, t.d)
end

local function to_days(s)
  local t = M.parse(s)
  if not t then
    return nil
  end
  return days_from_civil(t.y, t.m, t.d)
end

local function from_days(n)
  local y, m, d = civil_from_days(n)
  return M.format({ y = y, m = m, d = d })
end

local function is_whole(n)
  return type(n) == "number" and n == floor(n) and n > -1e9 and n < 1e9
end

-- s plus n days (n may be negative). nil when s is invalid or n is not a whole number.
function M.add_days(s, n)
  local z = to_days(s)
  if not z or not is_whole(n) then
    return nil
  end
  return from_days(z + n)
end

-- -1, 0 or 1. nil when either date is invalid.
function M.compare(a, b)
  local za, zb = to_days(a), to_days(b)
  if not za or not zb then
    return nil
  end
  if za < zb then
    return -1
  end
  if za > zb then
    return 1
  end
  return 0
end

local function valid_reset_day(n)
  return is_whole(n) and n >= 1 and n <= 31
end

-- One period forward. Returns next, reset_day.
-- "30d": +30 days, reset_day passed through. "monthly": next month on reset_day (default: the day of
-- next_reset), clamped to the month's last day. "none", an unknown rule or an invalid date: nil, reset_day.
function M.advance(next_reset, repeat_rule, reset_day)
  local t = M.parse(next_reset)
  if not t then
    return nil, reset_day
  end
  if repeat_rule == "30d" then
    return M.add_days(next_reset, 30), reset_day
  end
  if repeat_rule ~= "monthly" then
    return nil, reset_day
  end
  local day = valid_reset_day(reset_day) and reset_day or t.d
  local y, m = t.y, t.m + 1
  if m > 12 then
    y, m = y + 1, 1
  end
  local dim = M.days_in_month(y, m)
  return M.format({ y = y, m = m, d = day < dim and day or dim }), day
end

-- Advance until next > today. Returns next, reset_day, periods (resets due; 0 if none).
-- "none" with a due date: nil, reset_day, 1. Invalid dates or an unknown rule: the input unchanged, 0.
function M.roll(next_reset, repeat_rule, reset_day, today)
  local zn, zt = to_days(next_reset), to_days(today)
  if not zn or not zt or zn > zt then
    return next_reset, reset_day, 0
  end
  if repeat_rule == "none" then
    return nil, reset_day, 1
  end
  if repeat_rule == "30d" then
    local periods = floor((zt - zn) / 30) + 1
    return from_days(zn + 30 * periods), reset_day, periods
  end
  if repeat_rule ~= "monthly" then
    return next_reset, reset_day, 0
  end
  -- Each step moves at least 28 days forward, so the loop ends; compare is nil only past year 9999.
  local next, day, periods = next_reset, reset_day, 0
  local c = 0
  while c and c <= 0 do
    next, day = M.advance(next, "monthly", day)
    periods = periods + 1
    c = M.compare(next, today)
  end
  return next, day, periods
end

return M
