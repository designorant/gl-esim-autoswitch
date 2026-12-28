-- Mobile data per device: a running count of our own that never goes back. Pure: reads only its arguments.
-- The router's totals cannot be sent as they are: they count every internet link, "Clear Traffic Statistics" sets
-- them to 0, and a power cut brings back an older, lower one.
-- A state is {<MAC> = {key, name, last, bytes}}. key: the device's name in the sensors, d_<8 hex digits>, random and
--   never made from the MAC; name: as the router gave it (published makes it safe to send); last: the router's total
--   at the last reading; bytes: the mobile data counted since the device was first seen.
-- account(state, rows, on_mobile) -> state', left_out   rows: {<MAC> = {name, total}} (io/clients.lua). on_mobile:
--   {<MAC> = true} for each device whose last reading, this one and every one between them found the router on mobile
--   data. A total that went up adds the difference, but only for those; one that went down adds nothing. A new device starts at 0, without a key. A device that is not in rows
--   stays as it is. left_out: how many new ones did not fit in MAX_DEVICES.
-- keyed(state, random_id) -> state', ok   a key for every device that has none. Without a random number (ok false) such
--   a device is dropped, and is new again at the next reading.
-- clean(v) -> state   a decoded file made safe: odd entries dropped, and every entry of a key that two devices hold.
--   What is dropped gets a new key, so no device inherits another's history.
-- published(state) -> {{key, name, bytes}...}   what may leave the router, in key order: no MAC, and no name that
--   holds one or an IP address.

local text = require("esim_autoswitch.mqtt_payload").text
local util = require("esim_autoswitch.util")

local M = {}

M.PATH = "/etc/esim_autoswitch/devices.json"
M.MAX_DEVICES = 24
local MAX_TOTAL = 2 ^ 53 -- bytes: a larger number is not exact any more
local KEY_TRIES = 10

-- A count of bytes: a whole number.
function M.is_total(n)
  return type(n) == "number" and n >= 0 and n < MAX_TOTAL and n == math.floor(n)
end

-- A MAC address in capitals, or nil.
function M.mac(s)
  return type(s) == "string" and s:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") and s:upper() or nil
end

function M.account(state, rows, on_mobile)
  local out, count, new = util.deep_copy(state), 0, {}
  for _ in pairs(out) do
    count = count + 1
  end
  for mac, row in pairs(rows) do
    local d = out[mac]
    if d == nil then
      new[#new + 1] = mac
    else
      if on_mobile[mac] and row.total > d.last then
        d.bytes = d.bytes + (row.total - d.last)
      end
      d.last, d.name = row.total, row.name
    end
  end
  table.sort(new)
  local room = math.max(0, M.MAX_DEVICES - count)
  for i = 1, math.min(#new, room) do
    local row = rows[new[i]]
    out[new[i]] = { name = row.name, last = row.total, bytes = 0 }
  end
  return out, math.max(0, #new - room)
end

local function new_key(taken, random_id)
  for _ = 1, KEY_TRIES do
    local id = random_id()
    local key = type(id) == "string" and #id >= 8 and "d_" .. id:sub(1, 8) or nil
    if key and not taken[key] then
      return key
    end
  end
  return nil
end

function M.keyed(state, random_id)
  local out, taken, missing, ok = util.deep_copy(state), {}, {}, true
  for mac, d in pairs(out) do
    if d.key then
      taken[d.key] = true
    else
      missing[#missing + 1] = mac
    end
  end
  table.sort(missing)
  for _, mac in ipairs(missing) do
    local key = new_key(taken, random_id)
    if key then
      out[mac].key, taken[key] = key, true
    else
      out[mac], ok = nil, false
    end
  end
  return out, ok
end

function M.clean(v)
  local out, holders = {}, {}
  for mac, d in pairs(type(v) == "table" and v or {}) do
    if M.mac(mac) == mac and type(d) == "table" and type(d.key) == "string" and #d.key == 10
      and d.key:match("^d_[0-9a-f]+$") and type(d.name) == "string" and M.is_total(d.last) and M.is_total(d.bytes) then
      out[mac] = { key = d.key, name = d.name, last = d.last, bytes = d.bytes }
      holders[d.key] = (holders[d.key] or 0) + 1
    end
  end
  for mac, d in pairs(out) do
    if holders[d.key] > 1 then
      out[mac] = nil
    end
  end
  return out
end

local GAP = "[^%w]+" -- whatever stands between the parts of an address: any run of other characters

local ADDRESSES = {
  "%x%x" .. ("[^%w]*%x%x"):rep(5),      -- a MAC in pairs, in fours, in halves or as 12 hex digits in a row
  "%x" .. (GAP .. "%x%x?"):rep(5),      -- a MAC without its leading zeros
  "%d" .. (GAP .. "%d%d?%d?"):rep(3),   -- IPv4
  "%x*:%x*:",                           -- IPv6
}

-- The name to show for a device. The only way a name leaves this module.
local function label(d)
  local name = text(d.name):match("^%s*(.-)%s*$")
  local safe = name ~= ""
  for _, pattern in ipairs(ADDRESSES) do
    safe = safe and not d.name:find(pattern)
  end
  return safe and name or "Device " .. d.key:sub(3)
end

function M.published(state)
  local out = {}
  for _, d in pairs(state) do
    out[#out + 1] = { key = d.key, name = label(d), bytes = d.bytes }
  end
  table.sort(out, function(a, b) return a.key < b.key end)
  return out
end

return M
