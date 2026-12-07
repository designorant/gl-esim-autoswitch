-- daemon: the card's profile list goes into the live state copy only (card.lua), never into flash or the engine.
local daemon = require("esim_autoswitch.daemon")
local EF = require("engine_fixtures")
local D = require("daemon_fixtures")
local A, B, T0 = EF.A, EF.B, EF.T0

local FLASH, LIVE = D.FLASH, D.LIVE

return {
  ["every live save carries the card list and its reading time; flash saves and the engine state never do"] =
  function(t)
    local h = D.harness({ state = D.full_state() }) -- this tick switches: flash save, live save, enable, live save
    local c = h.d.step(h.d.start())
    local live, flash = h.saved[LIVE], h.saved[FLASH]
    t.eq(live.card_at, T0)
    t.eq(#live.card, 4)
    t.eq(live.card[2], { iccid = A, class = 2, name = "p", active = true })
    t.eq(live.card[3], { iccid = B, class = 2, name = "p", active = false })
    t.eq({ flash.card, flash.card_at }, { nil, nil })
    t.eq({ c.state.card, c.state.card_at }, { nil, nil })
    t.eq(c.card_at, T0)
  end,

  ["a tick without an eSIM reading keeps the last good list and its time"] = function(t)
    local h = D.harness({ build = function(hh, n)
      hh.clock = T0 + (n - 1) * 30
      return EF.obs({ now = hh.clock, esim = n == 1 and EF.esim(A) or false })
    end })
    local c = h.d.step(h.d.start())
    c = h.d.step(c)
    t.eq(h.saved[LIVE].card_at, T0)
    t.eq(#h.saved[LIVE].card, 4)
    t.eq(c.card_at, T0)
  end,

  ["a restart drops a card list loaded from the live copy, so it cannot reach flash"] = function(t)
    local s = daemon.restarted({ version = 1, card = { { iccid = A } }, card_at = T0, profiles = {} })
    t.eq({ s.card, s.card_at }, { nil, nil })
    t.eq(s.version, 1)
  end,
}
