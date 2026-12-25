-- Reads /etc/config/esim_autoswitch (spec rule 11) and the stock traffic cap flag (rule 12). Never writes UCI.
-- M.new({new_cursor, run}) -> {load, mtime, stock_cap}
--   new_cursor() returns a fresh OpenWrt uci cursor (uci.cursor). Each call takes a new one, so an edited file is
--   read again; whether a long-lived cursor would cache the old package is unverified.
--   load() -> raw[, err]                raw: the shape config.validate takes: the first `main` section and the
--                                       `profile` sections in file order, without their dot-keys. err (a string)
--                                       when the load failed: a cursor error, a missing package or no `main`
--                                       section; raw is then {main = {}, profiles = {}} or what was found.
--   mtime() -> <epoch> | nil            the config file's modification time, for reload on change.
--   stock_cap(slot, section) -> true | false | nil   glmodem.<section>.sim<slot>_enable == "1"; an unset option is
--                                       false; an invalid argument or a cursor error is nil.

local M = {}

M.PACKAGE = "esim_autoswitch"
M.PATH = "/etc/config/esim_autoswitch"
local DATE_TIMEOUT_S = 5

-- The section's options without UCI's ".type", ".name", ".index" and ".anonymous". Shared with panel_config.
function M.options(section)
  local out = {}
  for k, v in pairs(section) do
    if type(k) == "string" and k:sub(1, 1) ~= "." then
      out[k] = v
    end
  end
  return out
end

-- Sections of one type in file order (.index; .name breaks ties for a cursor without .index):
-- {{index, name, section}...}. Shared with panel_config.
function M.of_type(all, kind)
  local list = {}
  for name, s in pairs(all) do
    if type(s) == "table" and s[".type"] == kind then
      list[#list + 1] = { index = tonumber(s[".index"]) or math.huge, name = tostring(name), section = s }
    end
  end
  table.sort(list, function(a, b)
    if a.index ~= b.index then
      return a.index < b.index
    end
    return a.name < b.name
  end)
  return list
end

-- The raw config from get_all's result, and whether it had a main section.
function M.shape(all)
  local raw = { main = {}, profiles = {} }
  if type(all) ~= "table" then
    return raw, false
  end
  local mains = M.of_type(all, "main")
  if mains[1] then
    raw.main = M.options(mains[1].section)
  end
  for _, p in ipairs(M.of_type(all, "profile")) do
    raw.profiles[#raw.profiles + 1] = M.options(p.section)
  end
  return raw, mains[1] ~= nil
end

-- Every section of a package (name -> section), or nil and the reason. Shared with mqtt_config.
function M.package(new_cursor, name)
  local ok, all = pcall(function()
    return new_cursor():get_all(name)
  end)
  if not ok then
    return nil, tostring(all)
  elseif type(all) ~= "table" then
    return nil, "no such package"
  end
  return all
end

function M.new(deps)
  local new_cursor, run = deps.new_cursor, deps.run
  local obj = {}

  function obj.load()
    local all, why = M.package(new_cursor, M.PACKAGE)
    if all == nil then
      return M.shape(nil), "cannot read " .. M.PATH .. ": " .. why
    end
    local raw, has_main = M.shape(all)
    if not has_main then
      return raw, M.PATH .. " has no main section"
    end
    return raw
  end

  function obj.mtime()
    local r = run("date -r " .. M.PATH .. " +%s", DATE_TIMEOUT_S)
    if type(r) ~= "table" or r.rc ~= 0 or type(r.out) ~= "string" then
      return nil
    end
    return tonumber(r.out:match("^%s*(%d+)%s*$"))
  end

  function obj.stock_cap(slot, section)
    if type(slot) ~= "number" or slot < 1 or slot ~= math.floor(slot) or slot > 99 then
      return nil
    end
    if type(section) ~= "string" or not section:match("^[%w_]+$") then
      return nil
    end
    local option = string.format("sim%d_enable", slot)
    local ok, v = pcall(function()
      return new_cursor():get("glmodem", section, option)
    end)
    if not ok then
      return nil
    end
    return v == "1"
  end

  return obj
end

return M
