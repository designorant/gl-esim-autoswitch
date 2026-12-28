-- The MQTT state message: panel.get_status turned into a flat table of named fields. Pure: reads only its arguments.
-- build(st, keys, last_switch) -> {field = string | number}. st: panel.get_status's result; keys: ICCID -> entity
--   key (mqtt_memory.lua); last_switch: the newest finished switch in words, or nil. Fields: the component ids of
--   mqtt_discovery.lua, plus <key>_profile (the display name). A profile without a key is left out.
-- devices(list) -> {field = value}   <key>_data and <key>_device (the name) for each of mqtt_devices.published's list.
-- A whitelist: every field is named here and nothing of st passes through as it is. Never a full ICCID.
-- A value that is not known is left out (Home Assistant shows "unknown"), never sent as 0:
--   service not running: active eSIM, network, signal, country, roaming, switching, and a profile's state "active"
--   no saved state: usage and percents
--   signal older than SIGNAL_TICKS ticks: network, dBm and level; a reading without an RSRP: dBm and level
--   no serving network, or no roaming decision by the switcher yet: roaming
--   a number out of its range (a damaged state file)
-- Numbers are rounded and bounded (bounded, gb), so the encoded message never holds 12 digits in a row either.
-- text(s) -> s safe to send: no control characters, no run of 12 or more digits (util.mask), valid UTF-8 (one bad
--   byte would make Home Assistant drop the whole message), at most MAX_TEXT bytes, cut between characters.

local card = require("esim_autoswitch.card")
local dates = require("esim_autoswitch.dates")
local event_text = require("esim_autoswitch.event_text")
local observe = require("esim_autoswitch.io.observe")
local state_mod = require("esim_autoswitch.state")
local util = require("esim_autoswitch.util")

local M = {}

M.MAX_TEXT = 255 -- Home Assistant's longest state

-- signal.at marks the last good reading, and a settled profile is read only every SLOW_EVERY ticks: older than that
-- plus the usual slack means a scheduled reading failed.
M.SIGNAL_TICKS = observe.SLOW_EVERY + card.STALE

-- The length of the UTF-8 character at byte i, or nil when the bytes there are not one (RFC 3629's table).
local function char_len(s, i)
  local a, b = s:byte(i, i + 1)
  if a < 0x80 then
    return 1
  end
  local n = (a >= 0xC2 and a <= 0xDF and 2) or (a >= 0xE0 and a <= 0xEF and 3) or (a >= 0xF0 and a <= 0xF4 and 4)
  if not n or not s:sub(i + 1, i + n - 1):match("^" .. ("[\128-\191]"):rep(n - 1) .. "$")
    or (a == 0xE0 and b < 0xA0) or (a == 0xED and b > 0x9F) or (a == 0xF0 and b < 0x90)
    or (a == 0xF4 and b > 0x8F) then
    return nil
  end
  return n
end

function M.text(s)
  if s == nil then
    return nil
  end
  s = util.mask((tostring(s):gsub("[%c]", " ")))
  local out, size, i = {}, 0, 1
  while i <= #s do
    local n = char_len(s, i)
    local c = n and s:sub(i, i + n - 1) or "?"
    if size + #c > M.MAX_TEXT then
      break
    end
    out[#out + 1], size, i = c, size + #c, i + (n or 1)
  end
  return table.concat(out)
end

M.RSRP_MIN, M.RSRP_MAX = -200, 0 -- dBm

-- v rounded to 1/step when it is a number from lo to hi, else nil (NaN too).
local function bounded(v, lo, hi, step)
  if type(v) ~= "number" or not (v >= lo and v <= hi) then
    return nil
  end
  return math.floor(v * step + 0.5) / step
end

local function on_off(v)
  return v and "ON" or "OFF"
end

-- Bytes as GB with 3 decimals. A size no plan has (a damaged state file) is unknown.
local function gb(bytes)
  if not state_mod.is_bytes(bytes) or bytes >= 1e18 then
    return nil
  end
  return math.floor(bytes / 1e6 + 0.5) / 1000
end

-- An epoch as ISO 8601 in UTC.
local function iso(at)
  if type(at) ~= "number" or not (at >= 0 and at < 253402300800) then -- up to the year 9999
    return nil
  end
  local days = math.floor(at / 86400)
  local s = math.floor(at - days * 86400)
  return string.format("%sT%02d:%02d:%02dZ", dates.add_days("1970-01-01", days), math.floor(s / 3600),
    math.floor(s / 60) % 60, s % 60)
end

local function problem_text(st)
  local words = {}
  for _, name in ipairs(state_mod.ALERTS) do
    if st.alerts[name] then
      words[#words + 1] = event_text.ALERTS[name]
    end
  end
  if #words > 0 then
    return table.concat(words, " "), true
  elseif #st.config_errors > 0 then
    return table.concat(st.config_errors, "; "), true
  end
  return st.config_unreadable and "The settings cannot be read." or "All good", st.config_unreadable == true
end

-- What only a running service knows.
local function live(out, st)
  out.active_esim = M.text(st.active_name)
  out.switching = on_off(st.switch ~= nil)
  local country = st.network_country
  out.country = M.text(country and country.name or st.network_mcc)
  if st.network_mcc ~= nil and st.roaming_known then
    out.roaming = on_off(st.roaming)
  end
  for _, row in ipairs(st.profiles) do
    local sig = row.active and row.signal or nil
    if sig and math.abs(st.now - sig.at) <= M.SIGNAL_TICKS * st.tick_s then
      out.network = M.text(sig.rat_label)
      out.signal = bounded(sig.rsrp, M.RSRP_MIN, M.RSRP_MAX, 1)
      out.signal_level = out.signal and row.signal_level or nil
    end
  end
end

local function profile(out, st, row, key)
  local function set(field, value)
    out[key .. "_" .. field] = value
  end
  set("profile", M.text(row.name))
  if st.service_running or row.state ~= "active" then
    set("state", row.state)
  end
  set("limit", gb(row.total_limit_bytes))
  set("roaming_limit", gb(row.roaming_limit_bytes))
  set("next_reset", dates.parse(row.next_reset) and row.next_reset or nil)
  if st.has_state then
    local used, roaming_used = gb(row.total_bytes), gb(row.roaming_bytes)
    set("used", used)
    set("roaming_used", roaming_used)
    set("used_percent", used and bounded(row.used_percent, 0, 100, 10))
    set("roaming_percent", roaming_used and bounded(row.roaming_percent, 0, 100, 10))
  end
end

function M.devices(list)
  local out = {}
  for _, d in ipairs(list) do
    out[d.key .. "_data"], out[d.key .. "_device"] = gb(d.bytes), M.text(d.name)
  end
  return out
end

function M.build(st, keys, last_switch)
  local words, problem = problem_text(st)
  local out = { running = on_off(st.service_running), problem = on_off(problem), problem_text = M.text(words),
    last_switch = M.text(last_switch) }
  local newest = st.events[1]
  if newest then
    out.last_event, out.last_event_at = M.text(newest.text), iso(newest.at)
  end
  if st.service_running then
    live(out, st)
  end
  for _, row in ipairs(st.profiles) do
    if keys[row.iccid] then
      profile(out, st, row, keys[row.iccid])
    end
  end
  return out
end

return M
