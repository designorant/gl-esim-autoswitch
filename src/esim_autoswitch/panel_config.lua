-- set_config for the admin page: saves what the request sent and nothing else: a global option (enabled,
-- leave_seed, save_roaming) or a profile option the request left out is never written. Pure apart from the injected
-- cursor.
-- set_config(p, params) -> {ok = true} | {ok = false, errors}. p.new_cursor() -> a uci cursor.
-- One cursor and one get_all snapshot serve the checks, the merge, config.validate and the write. Each profile
-- section is edited in place: only the options the request sent are set ("" deletes one), an ICCID new to the
-- config gets a new section, then the sections are reordered (a partial request without order reorders nothing:
-- uci appends a new section at the end). An option the request left out keeps its stored
-- string byte for byte. Nothing is written on any refusal; a failed write is reverted, never committed.
-- A profile section is deleted only when the request names its ICCID in `remove` (each must be a stored profile);
-- those sections go in the same commit. A list that leaves out any other configured ICCID, or is empty while the
-- config has profiles not removed, is refused. The daemon keeps a removed profile's usage in its state, so adding
-- it again shows that usage.
-- partial (panel_input): profiles lists only the profiles to change or add. A listed stored ICCID gets the sent
-- options; a new one goes at the end; the others and the stored order are left as they are, and the "drops a
-- stored ICCID" refusal does not apply. order (with or without partial): the complete wanted order; it must name
-- exactly the stored ICCIDs after this request's adds and removes, else the request is refused as STALE, before
-- any other list check (panel_order.lua). The
-- 32-profile cap refuses only a request that adds a profile and ends above 32 after its removals.

local util = require("esim_autoswitch.util")
local config = require("esim_autoswitch.config")
local input = require("esim_autoswitch.panel_input")
local order = require("esim_autoswitch.panel_order")
local uciconf = require("esim_autoswitch.io.uciconf")

local M = {}

local PKG = uciconf.PACKAGE
local KEYS = { "name", "enabled", "total_gb", "roaming_gb", "home_mcc", "next_reset", "repeat" }

-- The main options a request can set, in write order.
local GLOBALS = { "enabled" }
for _, k in ipairs(input.SWITCHES) do
  GLOBALS[#GLOBALS + 1] = k
end

M.STALE = order.STALE

local function fail(errors)
  return { ok = false, errors = errors }
end

-- The write plan from a get_all snapshot and a checked request, or nil and the refusals.
-- plan: {main = <section name>, globals (GLOBALS -> "1" | "0"; one not sent is absent, and not written), stored (the
-- main section as read),
-- raw = {main, profiles} (the result, for config.validate), first (the position of the first profile section),
-- reorder (false for a partial request without order), rows = {{section | nil, stored = options, sent}},
-- removed = {section...}}.
function M.plan(all, req)
  local mains = uciconf.of_type(all, "main")
  if not mains[1] then
    return nil, { "the config has no main section, so it was not changed" }
  end
  local secs = uciconf.of_type(all, "profile")
  local by, current = {}, {}
  for i, s in ipairs(secs) do
    local o = uciconf.options(s.section)
    if not util.valid_iccid(o.iccid) or by[o.iccid] then
      return nil, { "profile " .. i .. " in the config file has no valid ICCID or repeats one; fix the file first" }
    end
    by[o.iccid] = { section = s.name, options = o }
    current[i] = o
  end
  local removed, removing = {}, {}
  for _, iccid in ipairs(req.remove or {}) do
    if not by[iccid] then
      return nil, { "cannot remove profile ..." .. iccid:sub(-4) .. ": it is not in the config" }
    end
    removed[#removed + 1], removing[iccid] = by[iccid].section, true
  end
  if order.stale(req, current, removing) then
    return nil, { M.STALE }
  end
  local gone = req.partial and {} or order.dropped(current, req.profiles, req.remove)
  if #gone > 0 then
    return nil, gone
  end
  local seq, stale = order.sequence(req, current, removing)
  if not seq then
    return nil, stale
  end
  local adds = 0
  for _, e in ipairs(seq) do
    adds = adds + (by[e.iccid] and 0 or 1)
  end
  if adds > 0 and #seq > input.MAX_PROFILES then -- a list already above the cap may still be edited or shrunk
    return nil, { "at most " .. input.MAX_PROFILES .. " profiles" }
  end
  local main = uciconf.options(mains[1].section)
  local globals = {}
  for _, k in ipairs(input.SWITCHES) do
    globals[k] = req[k]
  end
  if req.enabled ~= nil then
    globals.enabled = req.enabled and "1" or "0"
  end
  for k, v in pairs(globals) do
    main[k] = v
  end
  local rows, merged = {}, {}
  for i, e in ipairs(seq) do
    local rp, old = e.sent, by[e.iccid]
    local opts = util.deep_copy(old and old.options or { iccid = e.iccid })
    for _, k in ipairs(KEYS) do
      if rp[k] == "" then
        opts[k] = nil
      elseif rp[k] ~= nil then
        opts[k] = rp[k]
      end
    end
    merged[i] = opts
    rows[i] = { section = old and old.section, stored = old and old.options or {}, sent = rp, iccid = e.iccid }
  end
  local count = 0
  for _ in pairs(all) do
    count = count + 1
  end
  return { main = mains[1].name, globals = globals, stored = mains[1].section,
    raw = { main = main, profiles = merged }, rows = rows, removed = removed,
    reorder = not (req.partial and req.order == nil),
    first = secs[1] and secs[1].index or count }
end

-- Applies a plan through the cursor and commits. -> true | false (the caller reverts).
local function write(cursor, plan)
  for _, k in ipairs(GLOBALS) do
    local v = plan.globals[k]
    if v and v ~= plan.stored[k] and not cursor:set(PKG, plan.main, k, v) then
      return false
    end
  end
  for _, sec in ipairs(plan.removed) do
    if not cursor:delete(PKG, sec) then
      return false
    end
  end
  local sections = {}
  for i, row in ipairs(plan.rows) do
    local sec = row.section
    if not sec then
      sec = cursor:add(PKG, "profile")
      if not sec or not cursor:set(PKG, sec, "iccid", row.iccid) then
        return false
      end
    end
    for _, k in ipairs(KEYS) do
      local v = row.sent[k]
      if v == "" then
        if row.stored[k] ~= nil and not cursor:delete(PKG, sec, k) then
          return false
        end
      elseif v ~= nil and v ~= row.stored[k] and not cursor:set(PKG, sec, k, v) then
        return false
      end
    end
    sections[i] = sec
  end
  for i, sec in ipairs(plan.reorder and sections or {}) do
    if not cursor:reorder(PKG, sec, plan.first + i - 1) then
      return false
    end
  end
  return cursor:commit(PKG) and true or false
end

function M.set_config(p, params)
  local req, errors = input.config(params)
  if not req then
    return fail(errors)
  end
  local ok, cursor = pcall(p.new_cursor)
  local got, all = false, nil
  if ok then
    got, all = pcall(cursor.get_all, cursor, PKG)
  end
  if not got or type(all) ~= "table" then
    local why = not ok and cursor or (not got and all) or "no such package"
    return fail({ "the config cannot be read, so it was not changed: " .. util.mask(tostring(why)) })
  end
  local plan, refused = M.plan(all, req)
  if not plan then
    return fail(refused)
  end
  local _, check = config.validate(plan.raw)
  if #check > 0 then
    return fail(check)
  end
  local wrote, werr = pcall(write, cursor, plan)
  if not wrote or not werr then
    pcall(cursor.revert, cursor, PKG)
    return fail({ "the config could not be saved" .. (wrote and "" or ": " .. util.mask(tostring(werr))) })
  end
  return { ok = true }
end

return M
