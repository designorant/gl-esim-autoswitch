-- A switch whose prepared flash save fails sends nothing, so nothing of it stays: no outage or switch_start log,
-- the fuse slot given back, the outage timer and the source's cooldown as before; one cancel with reason "save".
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, T0 = EF.A, EF.T0

local function count(h, pattern)
  local n = 0
  for _, call in ipairs(h.calls) do
    n = n + (call:find(pattern) and 1 or 0)
  end
  return n
end

return {
  ["ordinary: the prepared save fails: no enable, no outage or switch_start, slot, timer and cooldown restored"] =
    function(t)
      local since, cooldown = T0 - 3600, T0 - 60
      local h = D.harness({ fail = { [D.FLASH] = true }, state = EF.state({ outage_since = since,
        last_tick_at = T0 - 30, profiles = { [A] = { total = 0, roaming = 0, cooldown_until = cooldown } } }),
        build = function(hh)
          hh.clock = hh.clock + 30
          return EF.obs({ now = hh.clock, reg = "none", has_ip = false, has_ip4 = false })
        end })
      local c = h.d.step(h.d.start())
      t.eq(count(h, "^enable"), 0)
      t.eq({ #D.kinds(h, "outage"), #D.kinds(h, "switch_start") }, { 0, 0 }, "nothing sent, nothing logged as sent")
      t.eq({ c.state.switch, c.state.switch_times }, { nil, {} }, "the fuse slot is given back")
      t.eq({ c.state.outage_since, c.state.profiles[A].cooldown_until }, { since, cooldown }, "as before the attempt")
      t.eq(#D.kinds(h, "switch_cancel"), 1, "one cancel")
      t.eq(D.kinds(h, "switch_cancel")[1].reason, "save")
      t.eq(h.saved[D.LIVE].switch_times, {}, "the live copy agrees")
    end,

  ["recovery: the prepared save fails: no enable, no switch_start, attempt and slot unused, one seed_cancel"] =
    function(t)
      local h = D.seed_harness({ fail = { [D.FLASH] = true } })
      local c = h.d.start()
      for _ = 1, 4 do
        c = h.d.step(c)
      end
      t.eq(count(h, "^enable"), 0)
      t.eq(#D.kinds(h, "switch_start"), 0)
      t.eq({ c.state.seed.recovery_used, c.state.switch_times }, { nil, {} })
      t.eq(#D.kinds(h, "seed_cancel"), 1)
      t.eq(D.kinds(h, "seed_cancel")[1].reason, "save")
    end,
}
