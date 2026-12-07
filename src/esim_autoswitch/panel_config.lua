-- set_config for the admin page: saves what the request sent and nothing else: a global option (enabled,
-- leave_seed) or a profile option the request left out is never written. Pure apart from the injected cursor.
-- set_config(p, params) -> {ok = true} | {ok = false, errors}. p.new_cursor() -> a uci cursor.
-- One cursor and one get_all snapshot serve the checks, the merge, config.validate and the write. Each profile
-- section is edited in place: only the options the request sent are set ("" deletes one), an ICCID new to the
-- config gets a new section, then the sections are reordered. An option the request left out keeps its stored
-- string byte for byte. Nothing is written on any refusal; a failed write is reverted, never committed.
-- A profile section is deleted only when the request names its ICCID in `remove` (each must be a stored profile);
-- those sections go in the same commit. A list that leaves out any other configured ICCID, or is empty while the
-- config has profiles not removed, is refused. The daemon keeps a removed profile's usage in its state, so adding
-- it again shows that usage.

local util = require("esim_autoswitch.util")
local config = require("esim_autoswitch.config")
local input = require("esim_autoswitch.panel_input")
local uciconf = require("esim_autoswitch.io.uciconf")

local M = {}

local PKG = uciconf.PACKAGE
local KEYS = { "name", "enabled", "total_gb", "roaming_gb", "home_mcc", "next_reset", "repeat" }

local function fail(errors)
  return { ok = false, errors = errors }
end

-- Refusals for a request that would drop a configured profile it does not remove. current: the stored option
-- tables in file order. remove: the ICCIDs the request removes (optional).
function M.dropped(current, new, remove)
  local sent, errors = {}, {}
  for _, rp in ipairs(new) do
    sent[rp.iccid] = true
  end
  for _, iccid in ipairs(remove or {}) do
    sent[iccid] = true
  end
  if #new == 0 and #current > #(remove or {}) then
    errors[1] = "the profile list is empty, but the config has " .. #current .. " profiles"
  end
  for _, rp in ipairs(current) do
    if util.valid_iccid(rp.iccid) and not sent[rp.iccid] then
      errors[#errors + 1] = "missing profile ..." .. rp.iccid:sub(-4)
    end
  end
  return errors
end

-- The write plan from a get_all snapshot and a checked request, or nil and the refusals.
-- plan: {main = <section name>, enabled, leave_seed (each "1" | "0", or nil: not sent, and not written),
-- raw = {main, profiles} (the result, for config.validate), first (the position of the first profile section),
-- rows = {{section | nil, stored = options, sent}}, removed = {section...}}.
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
  local removed = {}
  for _, iccid in ipairs(req.remove or {}) do
    if not by[iccid] then
      return nil, { "cannot remove profile ..." .. iccid:sub(-4) .. ": it is not in the config" }
    end
    removed[#removed + 1] = by[iccid].section
  end
  local gone = M.dropped(current, req.profiles, req.remove)
  if #gone > 0 then
    return nil, gone
  end
  local main = uciconf.options(mains[1].section)
  local enabled = req.enabled ~= nil and (req.enabled and "1" or "0") or nil
  main.enabled = enabled or main.enabled
  main.leave_seed = req.leave_seed or main.leave_seed
  local rows, merged = {}, {}
  for i, rp in ipairs(req.profiles) do
    local old = by[rp.iccid]
    local opts = util.deep_copy(old and old.options or { iccid = rp.iccid })
    for _, k in ipairs(KEYS) do
      if rp[k] == "" then
        opts[k] = nil
      elseif rp[k] ~= nil then
        opts[k] = rp[k]
      end
    end
    merged[i] = opts
    rows[i] = { section = old and old.section, stored = old and old.options or {}, sent = rp }
  end
  local count = 0
  for _ in pairs(all) do
    count = count + 1
  end
  return { main = mains[1].name, stored_enabled = mains[1].section.enabled, enabled = enabled,
    stored_leave_seed = mains[1].section.leave_seed, leave_seed = req.leave_seed,
    raw = { main = main, profiles = merged }, rows = rows, removed = removed,
    first = secs[1] and secs[1].index or count }
end

-- Applies a plan through the cursor and commits. -> true | false (the caller reverts).
local function write(cursor, plan)
  if plan.enabled and plan.enabled ~= plan.stored_enabled
    and not cursor:set(PKG, plan.main, "enabled", plan.enabled) then
    return false
  end
  if plan.leave_seed and plan.leave_seed ~= plan.stored_leave_seed
    and not cursor:set(PKG, plan.main, "leave_seed", plan.leave_seed) then
    return false
  end
  for _, sec in ipairs(plan.removed) do
    if not cursor:delete(PKG, sec) then
      return false
    end
  end
  local order = {}
  for i, row in ipairs(plan.rows) do
    local sec = row.section
    if not sec then
      sec = cursor:add(PKG, "profile")
      if not sec or not cursor:set(PKG, sec, "iccid", row.sent.iccid) then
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
    order[i] = sec
  end
  for i, sec in ipairs(order) do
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
