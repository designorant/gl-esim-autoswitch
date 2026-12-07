-- Modem readings over AT: registration (spec rule 5, 8), serving MCC (rule 8) and signal (Decisions: signal).
-- Every command goes through `gl_modem -B <bus> AT '<command>'`. The reply is lines; the payload line starts with
-- the command's "+XXX:" prefix. A reply without that line yields nil. The payload line is the evidence (gl_modem's
-- own exit codes are unverified), except that a run with no exit code (the shell did not finish) or one killed by a
-- signal (128 and up: the timeout's SIGKILL) is discarded: its output may be cut short.
-- M.new({run}) -> {registration, mcc, signal}; each takes the modem bus (cfg.bus), which must match ^[%x:.]+$.
--   registration(bus) -> "home" | "roaming" | "none" | "limited" | nil   none and limited need both CEREG and
--                        C5GREG answered
--   mcc(bus)          -> "234" | nil
--   signal(bus)       -> {rat = <string>, rsrp = <number|nil>, raw = {<number>...}} | nil

local exec = require("esim_autoswitch.io.exec")

local M = {}

local AT_TIMEOUT_S = 6

local function valid_bus(bus)
  return type(bus) == "string" and bus:match("^[%x:.]+$") ~= nil
end

-- The text after "<prefix>" on the first line that starts with it, or nil.
function M.payload(out, prefix)
  if type(out) ~= "string" then
    return nil
  end
  for raw in (out .. "\n"):gmatch("([^\n]*)\n") do
    local line = raw:gsub("\r$", "")
    if line:sub(1, #prefix) == prefix then
      return (line:sub(#prefix + 1):gsub("^%s+", ""))
    end
  end
  return nil
end

-- "+CEREG: <n>,<stat>[,...]": stat 1 home, 5 roaming; 0 (not searching), 2 (searching) and 3 (denied) none. Any
-- other numeric stat (4 unknown, SMS-only, emergency-only or a value this list does not know) is "limited": never
-- none, so the setup-profile rule (seed.dead) reads it as unknown, while the outage rule (policy.service) counts it
-- as out, as it did before the two were told apart. A reply without a numeric stat is nil. Both fields must be
-- whole numeric tokens, the stat ended by a comma or the line's end ("2,3garbage" is nil).
local NOT_REGISTERED = { [0] = true, [2] = true, [3] = true }

local function stat_of(payload)
  if type(payload) ~= "string" then
    return nil
  end
  local stat, rest = payload:match("^%d+%s*,%s*(%d+)(.*)$")
  if stat == nil or not (rest:match("^%s*$") or rest:match("^%s*,")) then
    return nil
  end
  return tonumber(stat)
end

function M.parse_reg(payload)
  local stat = stat_of(payload)
  if stat == 1 then
    return "home"
  elseif stat == 5 then
    return "roaming"
  elseif NOT_REGISTERED[stat] then
    return "none"
  elseif stat ~= nil then
    return "limited"
  end
  return nil
end

-- Roaming if either says roaming, else home if either says home; else, only when both answered, none when both say
-- none and limited when either says limited. One unanswered query is nil (unknown): a silent radio must not read
-- as an outage.
function M.combine_reg(a, b)
  if a == "roaming" or b == "roaming" then
    return "roaming"
  elseif a == "home" or b == "home" then
    return "home"
  elseif a ~= nil and b ~= nil then
    return (a == "none" and b == "none") and "none" or "limited"
  end
  return nil
end

-- '+QNWINFO: "FDD LTE","23415","LTE BAND 1",223' -> "234". "No Service" and other shapes -> nil.
function M.parse_mcc(payload)
  return payload and payload:match('^"[^"]*"%s*,%s*"(%d%d%d)%d%d%d?"') or nil
end

-- '+QCSQ: "LTE",-80,-109,2,-10'. The manual we were pointed at (Quectel RG520N/RM520N/RM530N AT Commands Manual
-- V1.0.0, 2022-08-12) has no AT+QCSQ section. Its AT+QENG="servingcell" LTE layout (section 5.20, p. 95-96) is
-- ...,<TAC>,<RSRP>,<RSRQ>,<RSSI>,<SINR>,...; on the router, QENG read RSRP -109, RSRQ -10, RSSI -80 while QCSQ read
-- "LTE",-80,-109,2,-10. So for LTE the second number is RSRP. Other RATs: rsrp stays nil (layout unverified), and the
-- third LTE number gets no label (its unit is unverified).
function M.parse_signal(payload)
  if not payload then
    return nil
  end
  local rat, rest = payload:match('^"([^"]+)"(.*)$')
  if not rat then
    return nil
  end
  local raw = {}
  for field in rest:gmatch(",([^,]*)") do
    local n = field:match("^%s*(%-?%d+)%s*$")
    if not n then
      return nil
    end
    raw[#raw + 1] = tonumber(n)
  end
  if rest:gsub(",[^,]*", "") ~= "" then
    return nil
  end
  local rsrp = nil
  if rat == "LTE" then
    rsrp = raw[2]
  end
  return { rat = rat, rsrp = rsrp, raw = raw }
end

function M.new(deps)
  local run = deps.run
  local obj = {}

  -- The payload of one AT command, or nil.
  local function at(bus, command, prefix)
    if not valid_bus(bus) then
      return nil
    end
    local r = run("gl_modem -B " .. exec.shquote(bus) .. " AT " .. exec.shquote(command), AT_TIMEOUT_S)
    if type(r) ~= "table" or type(r.rc) ~= "number" or r.rc >= 128 then
      return nil
    end
    return M.payload(r.out, prefix)
  end

  function obj.registration(bus)
    local lte = M.parse_reg(at(bus, "AT+CEREG?", "+CEREG:"))
    local nr = M.parse_reg(at(bus, "AT+C5GREG?", "+C5GREG:"))
    return M.combine_reg(lte, nr)
  end

  function obj.mcc(bus)
    return M.parse_mcc(at(bus, "AT+QNWINFO", "+QNWINFO:"))
  end

  function obj.signal(bus)
    return M.parse_signal(at(bus, "AT+QCSQ", "+QCSQ:"))
  end

  return obj
end

return M
