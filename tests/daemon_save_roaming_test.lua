-- The daemon's save_roaming switch: the settings are read again before the enable, and a switch they no longer call
-- for is not sent and leaves nothing behind; a restart resolves a prepared one from the card.
local D = require("daemon_fixtures")
local EF = require("engine_fixtures")
local A, B, GB, T0 = EF.A, EF.B, EF.GB, EF.T0

local OUT = { reg = "none", has_ip = false, has_ip4 = false }

-- save_roaming on, A and B with 50 GB of which 30 GB for roaming. main, a: options on top.
local function raw(main, a)
  return { main = EF.merge({ save_roaming = "1" }, main), profiles = {
    EF.merge({ iccid = A, total_gb = "50", roaming_gb = "30" }, a), { iccid = B, total_gb = "50", roaming_gb = "30" } } }
end

-- A at home with its 19 GB used, held since before; B unused.
local function spent(over)
  return EF.state(EF.merge({ profiles = { [A] = { total = 19 * GB, roaming = 0, save_hold_until = T0 + 500 },
    [B] = { total = 0, roaming = 0 } } }, over))
end

local function enables(h)
  local out = {}
  for _, call in ipairs(h.calls) do
    out[#out + 1] = call:match("^enable:(%d+)$")
  end
  return out
end

local function edit(h, r)
  h.raw, h.mtime = r, h.mtime + 1
end

-- A harness whose settings become r during the flash save of the prepared switch.
local function edited(r, o)
  local done = false
  return D.harness(EF.merge({ raw = raw(), state = spent(), on_save = function(h, path, st)
    if not done and path == D.FLASH and st.switch ~= nil then
      done = true
      edit(h, r)
    end
  end }, o))
end

local EDITS = {
  ["saving turned off"] = raw({ save_roaming = "0" }),
  ["the active profile's total raised"] = raw(nil, { total_gb = "60" }),
  ["location forced to roaming"] = raw({ location = "roaming" }),
}

return {
  ["at 19 GB it switches to B and logs why"] = function(t)
    local h = D.harness({ raw = raw(), state = spent() })
    h.d.step(h.d.start())
    t.eq(enables(h), { B })
    t.eq(D.kinds(h, "switch_start")[1].reason, "save_roaming")
  end,

  ["settings changed before the switch is recorded: nothing sent, nothing recorded"] = function(t)
    for name, r in pairs(EDITS) do
      local h = D.harness({ raw = raw(), state = spent() })
      local c = h.d.start()
      h.raw = r -- the file's time is not seen yet: only the check before the enable reads it
      c = h.d.step(c)
      t.eq({ enables(h), c.state.switch, c.state.switch_times }, { {}, nil, {} }, name)
      t.eq({ #D.kinds(h, "switch_start"), #D.kinds(h, "switch_cancel") }, { 0, 0 }, name)
      h.mtime = h.mtime + 1
      h.d.step(h.d.step(c))
      t.eq(enables(h), {}, name .. ": nor later")
    end
  end,

  ["settings changed while the prepared switch is saved: not sent, and undone on flash"] = function(t)
    for name, r in pairs(EDITS) do
      local h = edited(r)
      local c = h.d.step(h.d.start())
      t.eq(enables(h), {}, name)
      t.eq(D.kinds(h, "switch_cancel")[1], { at = T0, kind = "switch_cancel", iccid = B, reason = "saving" }, name)
      local s = h.saved[D.FLASH]
      t.eq({ s.switch, s.switch_times, s.outage_since }, { nil, {}, nil }, name)
      t.eq(s.profiles, spent().profiles, name .. ": usage, hold and cooldown as before")
      h.d.step(h.d.step(c))
      t.eq(enables(h), {}, name .. ": nor later")
    end
  end,

  ["a vetoed outage failover takes back the save hold it put on the profile it was leaving"] = function(t)
    for _, before in ipairs({ { T0 + 500, 7 }, { T0 + 500 }, {} }) do
      local st = spent({ outage_since = T0 - 3600 })
      st.profiles[A].save_hold_until, st.profiles[A].save_hold_seq = before[1], before[2]
      local r = raw()
      r.profiles[2].enabled = "0"
      local h = edited(r, { state = st, build = function(h) return EF.obs(EF.merge({ now = h.clock }, OUT)) end })
      local a = h.d.step(h.d.start()).state.profiles[A]
      t.eq({ enables(h), D.kinds(h, "switch_cancel")[1].reason }, { {}, "target" })
      t.eq({ a.save_hold_until, a.save_hold_seq, a.cooldown_until }, before)
      a = h.saved[D.FLASH].profiles[A]
      t.eq({ a.save_hold_until, a.save_hold_seq, a.cooldown_until }, before)
    end
  end,

  ["the hourly limit lowered during the save: sent only when a switch is left for a failover"] = function(t)
    for limit, sent in pairs({ ["2"] = {}, ["3"] = { B } }) do
      local st = spent({ switch_times = { T0 - 600 } })
      local h = edited(raw({ max_switches_per_hour = limit }), { state = st,
        raw = raw({ max_switches_per_hour = limit == "2" and "3" or "6" }) })
      local c = h.d.step(h.d.start())
      t.eq(enables(h), sent, "limit " .. limit)
      if limit == "2" then
        local s = h.saved[D.FLASH]
        t.eq(D.kinds(h, "switch_cancel")[1].reason, "saving")
        t.eq({ s.switch, s.switch_times }, { nil, { T0 - 600 } })
        t.eq(s.profiles, st.profiles)
        h.d.step(h.d.step(c))
        t.eq(enables(h), {}, "nor later")
      end
    end
  end,

  ["a power cut that loses the live copy changes no later choice"] = function(t)
    local C = EF.C
    -- C, A, B in the list; C and A have used their home data, B is near its roaming cap. at(h) reads the network.
    local r = raw()
    table.insert(r.profiles, 1, { iccid = C, total_gb = "50", roaming_gb = "30" })
    local card, rx, reg = A, 0, "home"
    local function harness(states)
      return D.harness({ raw = r, states = states, build = function(h)
        h.clock = h.clock + 30
        return EF.obs({ now = h.clock, esim = EF.esim(card), bytes = { rx = rx, tx = 0 }, reg = reg })
      end })
    end
    local function steps(h, c, n)
      for _ = 1, n do
        c = h.d.step(c)
        card = enables(h)[#enables(h)] or card
      end
      return c
    end
    local start = spent()
    start.profiles[B], start.profiles[C] = { total = 28 * GB, roaming = 28 * GB }, { total = 19 * GB, roaming = 0 }
    local h = harness({ [D.FLASH] = start })
    local c = steps(h, h.d.start(), 10)
    t.eq({ enables(h), c.state.active_iccid }, { { B }, B }, "B works at home")
    reg = "roaming"
    steps(h, c, 3)
    local flash, live = h.saved[D.FLASH], h.saved[D.LIVE]
    for name, states in pairs({ ["power cut"] = { [D.FLASH] = flash },
      ["restart"] = { [D.FLASH] = flash, [D.LIVE] = EF.merge(live, { saved_at = T0 }) } }) do
      card = B
      h = harness(states)
      h.clock = T0 + 3600
      c = steps(h, h.d.start(), 2)
      rx = rx + 1 * GB
      steps(h, c, 1)
      t.eq(enables(h), { C }, name .. ": the first in the list, not where it came from")
    end
  end,

  ["a rejection is on flash with the switch that follows it: a power cut does not forget it"] = function(t)
    local h = D.harness({ raw = raw(), state = spent({ active_iccid = B, outage_since = T0 - 3600 }), build = function(h)
      return EF.obs(EF.merge({ now = h.clock, esim = EF.esim(B) }, OUT))
    end })
    h.d.step(h.d.start())
    t.eq({ enables(h), h.saved[D.FLASH].profiles[B].save_hold_until }, { { A }, T0 + 6 * 3600 })
  end,

  ["a restart with a prepared saving switch: done when B is active, decided again when A still is"] = function(t)
    local flash
    local first = D.harness({ raw = raw(), state = spent(), on_save = function(_, path, st)
      if path == D.FLASH and st.switch ~= nil and st.switch.state == "prepared" then
        flash = EF.merge(st, { saved_at = T0 })
      end
    end })
    first.d.step(first.d.start())
    local function restarted(card)
      local h = D.harness({ raw = raw(), state = flash, build = function(h)
        h.clock = h.clock + 30
        return EF.obs({ now = h.clock, esim = EF.esim(card) })
      end })
      return h, h.d.step(h.d.start())
    end
    local h, c = restarted(B)
    t.eq({ enables(h), #D.kinds(h, "switch_done"), c.state.switch, c.state.active_iccid }, { {}, 1, nil, B })
    h, c = restarted(A)
    t.eq({ enables(h), #D.kinds(h, "switch_unsent"), c.state.switch_times }, { { B }, 1, { T0 + 30 } })
  end,
}
