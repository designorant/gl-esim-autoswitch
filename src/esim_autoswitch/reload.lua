-- Config reload for the daemon loop.
-- M.apply(c, uciconf, note, now) changes c, the step's own copy of the context: cfg, mtime, loaded_tick,
--   load_failed, config_errors. note(event) records an event; now() -> epoch | nil.
-- When: on the first call, when the config file's mtime changed or is unknown, and every M.EVERY ticks (an edit
-- within the second of the last load keeps the same mtime).
-- A failed load (uciconf.load's second value: no package, a read error, no main section) keeps the loaded config,
-- or with none yet runs on config.unreadable() (defaults, switching off). It logs one {kind="error",
-- what="config"} event, again only once the mtime changes. Validation errors ({kind="config"}) are logged on a new
-- mtime or when they differ from the last ones logged.

local config = require("esim_autoswitch.config")
local util = require("esim_autoswitch.util")

local M = {}

M.EVERY = 10

function M.apply(c, uciconf, note, now)
  local m = uciconf.mtime()
  local new_mtime = m ~= nil and m ~= c.mtime
  local due = c.cfg == nil or m == nil or new_mtime or c.tick_no - (c.loaded_tick or 0) >= M.EVERY
  if not due then
    return
  end
  local raw, err = uciconf.load()
  c.mtime, c.loaded_tick = m, c.tick_no
  if err ~= nil then
    c.cfg = c.cfg or config.unreadable()
    if not c.load_failed or new_mtime then
      note({ at = now(), kind = "error", what = "config", message = util.mask(err) })
    end
    c.load_failed = true
    return
  end
  c.load_failed = false
  local cfg, errors = config.validate(raw)
  c.cfg = cfg
  local text = table.concat(errors, "\n")
  if new_mtime or text ~= c.config_errors then
    for _, e in ipairs(errors) do
      note({ at = now(), kind = "config", error = e })
    end
  end
  c.config_errors = text
end

return M
