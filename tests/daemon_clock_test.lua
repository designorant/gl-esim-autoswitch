-- The daemon with save_roaming on after the router's clock went back: a profile that works is still reached, because
-- rejected profiles are ordered by number (save_hold_seq), not by time.
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, B, C, GB, T0 = EF.A, EF.B, EF.C, EF.GB, EF.T0
local HOUR = 3600

local function prof(iccid)
  return { iccid = iccid, total_gb = "50", roaming_gb = "30", home_mcc = "234" }
end

local RAW = { main = { save_roaming = "1", cooldown_minutes = "1", outage_minutes = "10", probe = "1" },
  profiles = { prof(A), prof(B), prof(C) } }

-- A harness on card, 30 s a tick from clock; read(card) gives what the modem reads. run(seconds) -> the enables.
local function router(state, card, clock, read)
  local h = D.harness({ raw = RAW, states = { [D.FLASH] = state }, build = function(h)
    h.clock = h.clock + 30
    return EF.obs(EF.merge({ now = h.clock, esim = EF.esim(card) }, read(card)))
  end })
  h.clock = clock
  local c = h.d.start()
  return h, function(seconds)
    local out = {}
    for _ = 1, seconds / 30 do
      local n = #h.calls
      c = h.d.step(c)
      for i = n + 1, #h.calls do
        local iccid = h.calls[i]:match("^enable:(%d+)$")
        out[#out + 1], card = iccid, iccid or card
      end
    end
    return out
  end
end

return {
  ["restarted from flash with the clock behind: the profile rejected first is tried before the dead ones repeat"] =
    function(t)
      for _, behind in ipairs({ HOUR, 24 * HOUR }) do
        -- Abroad on 235, A reaches its roaming cap. On 234 it is at home and works; B and C pass no data there.
        local state = EF.state({ roaming = true, profiles = { [A] = { total = 28.5 * GB, roaming = 28.5 * GB } } })
        local h, run = router(state, A, T0, function() return { mcc = "235", reg = "roaming" } end)
        t.eq(run(30), { B })
        h, run = router(h.saved[D.FLASH], B, T0 - behind, function(card)
          return { mcc = "234", reg = "home", data_ok = card == A }
        end)
        t.eq(run(24 * HOUR), { C, A }, behind / HOUR .. " h behind")
        t.eq(D.kinds(h, "error"), {})
      end
    end,
}
