-- Byte accounting per profile. Pure: returns new tables, never mutates its arguments.
-- Counters are Lua doubles, exact below 2^53 (spec rule 13).

local M = {}

local function is_counter(n)
  return type(n) == "number" and n == n and n >= 0 and n < math.huge
end

local function is_sample(s)
  return type(s) == "table" and is_counter(s.rx) and is_counter(s.tx)
end

local function field_delta(last, now)
  if now < last then
    return now -- the counter restarted: everything it holds is new traffic
  end
  return now - last
end

-- delta(last, sample) -> {rx, tx}, new_last.
-- No valid sample: zero delta, baseline kept. No valid baseline: zero delta, the sample becomes the baseline.
function M.delta(last, sample)
  local zero = { rx = 0, tx = 0 }
  local has_last = is_sample(last)
  if not is_sample(sample) then
    return zero, has_last and { rx = last.rx, tx = last.tx } or nil
  end
  local new_last = { rx = sample.rx, tx = sample.tx }
  if not has_last then
    return zero, new_last
  end
  return { rx = field_delta(last.rx, sample.rx), tx = field_delta(last.tx, sample.tx) }, new_last
end

local function copy(tbl)
  local out = {}
  for k, v in pairs(tbl or {}) do
    out[k] = v
  end
  return out
end

-- Returns a new profiles map whose entry for iccid is fn(copy of the entry, or a new one).
local function update_entry(profiles, iccid, fn)
  local out = copy(profiles)
  if iccid == nil then
    return out
  end
  local entry = copy(out[iccid])
  entry.total = entry.total or 0
  entry.roaming = entry.roaming or 0
  out[iccid] = fn(entry)
  return out
end

-- add(profiles, iccid, total, roaming) -> profiles'. Adds total to the entry's total and roaming to its roaming.
-- An amount that is not a valid counter adds nothing. Creates the entry when missing. iccid nil: an unchanged copy.
function M.add(profiles, iccid, total, roaming)
  total = is_counter(total) and total or 0
  roaming = is_counter(roaming) and roaming or 0
  return update_entry(profiles, iccid, function(entry)
    entry.total = entry.total + total
    entry.roaming = entry.roaming + roaming
    return entry
  end)
end

-- book(profiles, iccid, bytes, roaming) -> profiles'. Adds rx+tx to total, and to roaming when the flag is true.
-- Creates the entry when missing. iccid nil: an unchanged copy.
function M.book(profiles, iccid, bytes, roaming)
  local n = 0
  if is_sample(bytes) then
    n = bytes.rx + bytes.tx
  end
  return M.add(profiles, iccid, n, roaming and n or 0)
end

-- reset(profiles, iccid) -> profiles'. Zeroes total and roaming, clears cooldown_until, keeps other fields.
-- An unknown iccid gets a new zeroed entry. iccid nil: an unchanged copy.
function M.reset(profiles, iccid)
  return update_entry(profiles, iccid, function(entry)
    entry.total = 0
    entry.roaming = 0
    entry.cooldown_until = nil
    return entry
  end)
end

return M
