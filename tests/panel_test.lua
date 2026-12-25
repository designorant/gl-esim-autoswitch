-- panel: get_status assembly, set_config's validation and exact UCI writes, set_usage's correction file.
local panel = require("esim_autoswitch.panel")
local P = require("panel_fixtures")
local F, C = P.F, P.C

local function by_iccid(list, iccid)
  for _, r in ipairs(list) do
    if r.iccid == iccid then
      return r
    end
  end
end

local function count_ops(cur, name)
  local n = 0
  for _, op in ipairs(cur.ops) do
    if op[1] == name then
      n = n + 1
    end
  end
  return n
end

local function profiles_of(sections)
  local list = {}
  for _, s in pairs(sections) do
    if s[".type"] == "profile" then
      list[#list + 1] = s
    end
  end
  table.sort(list, function(a, b) return a[".index"] < b[".index"] end)
  return list
end

local EV = '{"at":1799990000,"kind":"switch_done","from":"' .. F.A .. '","to":"' .. F.B .. '","seconds":41}\n'

return {
  ["get_status: profiles in config order with usage, limits, flags and the card"] = function(t)
    local s = C.state({ profiles = { [F.A] = { total = 1234567890, roaming = 500000000,
      signal = { rat = "LTE", rsrp = -100, at = C.T0 - 5, raw = { 1 } } },
      [F.B] = { total = 0, roaming = 0, cooldown_until = C.T0 + 600 } }, card = P.CARD, card_at = C.T0 - 30 })
    local p = P.router({ [C.LIVE] = s, [C.EVENTS] = EV })
    local st = panel.get_status(p)
    t.eq(st.enabled, true)
    t.eq(st.service_running, true)
    t.eq(st.card_known, true)
    t.eq(st.active_iccid, F.A)
    t.eq(#st.profiles, 2)
    local a, b = st.profiles[1], st.profiles[2]
    t.eq(a.iccid, F.A)
    t.eq(a.name, "Alpha")
    t.eq({ a.active, a.on_card, a.enabled }, { true, true, true })
    t.eq({ a.total_bytes, a.total_limit_bytes, a.roaming_bytes, a.roaming_limit_bytes },
      { 1234567890, 10e9, 500000000, 4e9 })
    t.eq({ a.next_reset, a.config_next_reset, a["repeat"] }, { "2027-02-01", "2027-02-01", "monthly" })
    t.eq(a.signal, { rat = "LTE", rat_label = "LTE", rsrp = -100, at = C.T0 - 5 })
    t.eq(b.cooldown_until, C.T0 + 600)
    t.eq(b.total_limit_bytes, nil)
    t.eq({ b.name, b.config_name }, { "Beta's; x", nil }, "the card's name; the config has none")
    t.eq(st.alerts.fuse, true)
    t.eq(st.alerts.exhausted, false)
    t.eq(st.today, "2027-01-15")
    t.eq(st.margin_pct, 5)
    t.eq(st.now, C.T0)
    t.eq(#st.events, 1)
    t.eq(st.events[1].kind, "switch_done")
  end,

  ["get_status: roaming_known tells a decision that the profile does not roam from none at all"] = function(t)
    for _, c in ipairs({ { true, true, true }, { false, false, true }, { F.NULL, false, false },
      { nil, false, false } }) do
      local st = panel.get_status((P.router({ [C.LIVE] = C.state({ roaming = c[1] }) })))
      t.eq({ st.roaming, st.roaming_known }, { c[2], c[3] })
    end
  end,

  ["get_status: the card's current name wins over the config name; the config name is the fallback"] = function(t)
    local list = { { iccid = F.A, class = 2, name = "Renamed", active = true }, { iccid = F.B, class = 2, name = "" } }
    local st = panel.get_status(P.router({ [C.LIVE] = C.state({ card = list, card_at = C.T0 }) }))
    t.eq({ st.profiles[1].name, st.profiles[1].config_name }, { "Renamed", "Alpha" })
    t.eq(st.profiles[2].name, "..." .. F.B:sub(-4), "no card name, no config name")
    st = panel.get_status(P.router({ [C.LIVE] = C.state({ card = list, card_at = C.T0 - 600 }) }))
    t.eq(st.profiles[1].name, "Alpha", "a stale list is unknown: the config name")
    st = panel.get_status(P.router({ [C.LIVE] = C.state() }))
    t.eq(st.profiles[1].name, "Alpha", "no list: the config name")
  end,

  ["get_status: the effective reset date comes from the state once the daemon took the config date over"] = function(t)
    local s = C.state({ profiles = { [F.A] = { total = 0, roaming = 0, cfg_next_reset = "2027-02-01",
      next_reset = "2027-03-01" } } })
    local st = panel.get_status(P.router({ [C.LIVE] = s }))
    t.eq(st.profiles[1].next_reset, "2027-03-01")
    t.eq(st.profiles[1].config_next_reset, "2027-02-01")
  end,

  ["get_status: card profiles not in the config are listed from the live copy; the setup profile is marked"] =
  function(t)
    local list = { P.CARD[1], P.CARD[2], { iccid = F.C, class = 2, name = "Gamma", active = false } }
    local st = panel.get_status(P.router({ [C.LIVE] = C.state({ card = list, card_at = C.T0 - 10 }) }))
    t.eq(st.card_known, true)
    t.eq(st.unconfigured, { { iccid = F.SEED, name = "Seed", is_seed = true }, { iccid = F.C, name = "Gamma" } })
    t.eq(by_iccid(st.profiles, F.A).is_seed, false)
    t.eq(by_iccid(st.profiles, F.B).on_card, false)
    t.eq(by_iccid(st.profiles, F.A).on_card, true)
  end,

  ["get_status: active_kind and active_label from the fresh card list"] = function(t)
    local st = panel.get_status(P.router({ [C.LIVE] = C.state({ card = P.CARD, card_at = C.T0 - 10 }) }))
    t.eq({ st.active_kind, st.active_label }, { "managed", "Alpha" })
    local seed = { { iccid = F.SEED, class = 1, name = "Data used up", active = true },
      { iccid = F.A, class = 2, name = "Alpha", active = false } }
    st = panel.get_status(P.router({ [C.LIVE] = C.state({ card = seed, card_at = C.T0 - 10 }) }))
    t.eq({ st.active_kind, st.active_label }, { "seed", "Data used up" })
    local none = { { iccid = F.A, class = 2, name = "Alpha", active = false } }
    st = panel.get_status(P.router({ [C.LIVE] = C.state({ card = none, card_at = C.T0 - 10 }) }))
    t.eq({ st.active_kind, st.active_label }, { "none", nil })
    st = panel.get_status(P.router({ [C.LIVE] = C.state({ card = seed, card_at = C.T0 - 91 }) }))
    t.eq({ st.active_kind, st.active_label }, { "unknown", nil }, "a stale list")
  end,

  ["get_status: reads files only: no eSIM service call, no shell command"] = function(t)
    local p, _, _, calls = P.router({ [C.LIVE] = C.state({ card = P.CARD, card_at = C.T0 }) })
    p.run = function(cmd) calls[#calls + 1] = { cmd = cmd }; error("ran " .. tostring(cmd)) end
    local st = panel.get_status(p)
    t.eq(#calls, 0)
    t.eq(st.card_known, true)
  end,

  ["get_status: no card list, or one older than 3 ticks, leaves on_card unknown, not false"] = function(t)
    for i, over in ipairs({ {}, { card = P.CARD, card_at = C.T0 - 91 }, { card = P.CARD } }) do
      local st = panel.get_status(P.router({ [C.LIVE] = C.state(over) }))
      t.eq(st.card_known, false, "case " .. i)
      t.eq(st.profiles[1].on_card, nil, "case " .. i)
      t.eq(st.unconfigured, {}, "case " .. i)
    end
  end,

  ["get_status: the service runs while the live copy is at most 3 ticks old; flash alone means stopped"] =
  function(t)
    local function running(files)
      return panel.get_status(P.router(files)).service_running
    end
    t.eq(running({ [C.LIVE] = C.state({ saved_at = C.T0 - 90 }) }), true)
    t.eq(running({ [C.LIVE] = C.state({ saved_at = C.T0 - 91 }) }), false)
    t.eq(running({ [C.FLASH] = C.state({ saved_at = C.T0 - 1 }) }), false)
    t.eq(running({}), false)
  end,

  ["get_status: falls back to the flash copy; no state at all still answers"] = function(t)
    local st = panel.get_status(P.router({ [C.FLASH] = C.state({ active_iccid = F.B }) }))
    t.eq(st.active_iccid, F.B)
    t.eq(st.has_state, true)
    st = panel.get_status(P.router({}))
    t.eq(st.has_state, false)
    t.eq(st.profiles[1].total_bytes, 0)
    t.eq(st.alerts.exhausted, false)
  end,

  ["get_status: a fresh state copy gives state_saved_at and a small state_age_s"] = function(t)
    local st = panel.get_status(P.router({ [C.LIVE] = C.state({ saved_at = C.T0 - 7 }) }))
    t.eq({ st.state_saved_at, st.state_age_s }, { C.T0 - 7, 7 })
    st = panel.get_status(P.router({ [C.LIVE] = C.state({ saved_at = C.T0 + 5 }) }))
    t.eq({ st.state_saved_at, st.state_age_s }, { C.T0 + 5, 0 }, "a copy dated after the clock is never negative")
  end,

  ["get_status: an old state copy reports its age; the newest of the live and flash copies counts"] = function(t)
    local st = panel.get_status(P.router({ [C.LIVE] = C.state({ saved_at = C.T0 - 86400 }) }))
    t.eq({ st.state_saved_at, st.state_age_s }, { C.T0 - 86400, 86400 })
    st = panel.get_status(P.router({ [C.FLASH] = C.state({ saved_at = C.T0 - 40 }) }))
    t.eq({ st.state_saved_at, st.state_age_s }, { C.T0 - 40, 40 }, "the flash copy alone")
    st = panel.get_status(P.router({ [C.LIVE] = C.state({ saved_at = C.T0 - 90 }),
      [C.FLASH] = C.state({ saved_at = C.T0 - 20 }) }))
    t.eq({ st.state_saved_at, st.state_age_s }, { C.T0 - 20, 20 })
  end,

  ["get_status: no readable state leaves state_saved_at and state_age_s out"] = function(t)
    for i, files in ipairs({ {}, { [C.LIVE] = "not json" } }) do
      local st = panel.get_status(P.router(files))
      t.eq({ st.state_saved_at, st.state_age_s, st.has_state }, { nil, nil, false }, "case " .. i)
    end
  end,

  ["get_status: an unreadable config leaves enabled unknown and reports why"] = function(t)
    local st = panel.get_status(P.router({}, nil, { uci = false }))
    t.eq(st.enabled, nil)
    t.eq(st.config_unreadable, true)
    t.ok(st.config_errors[1]:find("cannot read"), st.config_errors[1])
  end,

  ["get_status: switching off reads false, config errors are masked, pending switch and correction shown"] = function(t)
    local sections = { main = { [".type"] = "main", [".index"] = 0, enabled = "0" },
      a = { [".type"] = "profile", [".index"] = 1, iccid = F.A, total_gb = "lots" } }
    local files = { [C.LIVE] = C.state({ switch = { from = F.A, to = F.B, started_at = C.T0 - 9 },
      saved_at = C.T0 - 600 }), [C.ADJUST] = "{}" }
    local st = panel.get_status(P.router(files, nil, { sections = sections }))
    t.eq(st.enabled, false)
    t.eq(st.service_running, false)
    t.eq(st.switch, { from = F.A, to = F.B, started_at = C.T0 - 9 })
    t.eq(st.adjust_pending, true)
    t.eq(#st.config_errors, 1)
    t.eq(st.config_errors[1]:find("%d%d%d%d%d%d%d%d%d%d%d%d"), nil)
  end,

  ["get_status: keeps only the last 20 events, newest first, each with its plain-words text"] = function(t)
    local lines = {}
    for i = 1, 30 do
      lines[i] = '{"at":' .. (1799990000 + i) .. ',"kind":"alert","alert":"fuse"}'
    end
    local st = panel.get_status(P.router({ [C.EVENTS] = table.concat(lines, "\n") .. "\n" }))
    t.eq(#st.events, 20)
    t.eq({ st.events[1].at, st.events[20].at }, { 1799990030, 1799990011 }, "newest first")
    t.eq(st.events[1].text, "Too many switches in the last hour: switching waits.")
  end,

  ["set_config: rewrites the profile sections in the new order and main.enabled, keeps other main options"] = function(t)
    local sections = { main = { [".type"] = "main", [".index"] = 0, enabled = "1", tick_s = "45" },
      a = { [".type"] = "profile", [".index"] = 1, iccid = F.A }, b = { [".type"] = "profile", [".index"] = 2,
      iccid = F.B } }
    local p, cur = P.router({}, nil, { sections = sections })
    local beta = P.profile(F.B, { name = "Beta", total_gb = 30.5 })
    beta.roaming_gb, beta.home_mcc = nil, nil
    local alpha = P.profile(F.A, { name = "Alpha one", enabled = false, ["repeat"] = "30d", next_reset = "" })
    local r = panel.set_config(p, { enabled = false, profiles = { beta, alpha } })
    t.eq(r, { ok = true })
    t.eq(count_ops(cur, "commit"), 1)
    t.eq(cur.committed.main, { [".type"] = "main", [".index"] = 0, enabled = "0", tick_s = "45" })
    local list = profiles_of(cur.committed)
    t.eq(#list, 2)
    t.eq(list[1].iccid, F.B)
    t.eq({ list[1].name, list[1].total_gb, list[1].roaming_gb, list[1].home_mcc, list[1].next_reset,
      list[1]["repeat"], list[1].enabled }, { "Beta", "30.5", nil, nil, "2027-02-06", "monthly", "1" })
    t.eq({ list[2].iccid, list[2].name, list[2].enabled, list[2].total_gb, list[2].roaming_gb, list[2].home_mcc,
      list[2].next_reset, list[2]["repeat"] }, { F.A, "Alpha one", "0", "50", "30", "234", nil, "30d" })
  end,

  ["set_config: a row with only its ICCID keeps every stored option byte for byte; the order still changes"] =
  function(t)
    local sections = { main = { [".type"] = "main", [".index"] = 0, enabled = "1" },
      a = { [".type"] = "profile", [".index"] = 1, iccid = F.A, name = "Bob's plan", total_gb = "0.0004",
        roaming_gb = "0.00040", note = "kept" },
      x = { [".type"] = "other", [".index"] = 2, foo = "bar" },
      b = { [".type"] = "profile", [".index"] = 3, iccid = F.B, total_gb = "007.50", enabled = "1" } }
    local p, cur = P.router({}, nil, { sections = sections })
    t.eq(panel.set_config(p, { enabled = true, profiles = { { iccid = F.B }, { iccid = F.A } } }), { ok = true })
    t.eq(count_ops(cur, "set") + count_ops(cur, "delete") + count_ops(cur, "add"), 0)
    local list = profiles_of(cur.committed)
    t.eq({ list[1].iccid, list[1].total_gb, list[1].enabled }, { F.B, "007.50", "1" })
    t.eq({ list[2].iccid, list[2].name, list[2].total_gb, list[2].roaming_gb, list[2].note },
      { F.A, "Bob's plan", "0.0004", "0.00040", "kept" })
    t.eq(cur.committed.x.foo, "bar")
    t.eq(cur.committed.main.enabled, "1")
  end,

  ["set_config: sent options change, \"\" deletes one, a new ICCID gets a section; the rest stays"] = function(t)
    local p, cur = P.router({})
    local r = panel.set_config(p, { enabled = true, profiles = { { iccid = F.C, name = "Gamma", total_gb = 2 },
      { iccid = F.A, roaming_gb = "", next_reset = "2027-03-01" }, { iccid = F.B, enabled = false } } })
    t.eq(r, { ok = true })
    local list = profiles_of(cur.committed)
    t.eq({ list[1].iccid, list[1].name, list[1].total_gb, list[1].enabled }, { F.C, "Gamma", "2", nil })
    t.eq({ list[2].iccid, list[2].name, list[2].total_gb, list[2].roaming_gb, list[2].next_reset,
      list[2]["repeat"] }, { F.A, "Alpha", "10", nil, "2027-03-01", "monthly" })
    t.eq({ list[3].iccid, list[3].enabled, list[3].name }, { F.B, "0", nil })
    t.eq(count_ops(cur, "add"), 1)
  end,

  ["set_config: the card's setup profile can be added; get_status then marks it is_seed"] = function(t)
    local p, cur = P.router({})
    local r = panel.set_config(p, { enabled = true, profiles = { { iccid = F.A }, { iccid = F.B },
      { iccid = F.SEED, name = "Setup" } } })
    t.eq(r, { ok = true })
    t.eq(profiles_of(cur.committed)[3].iccid, F.SEED)
    local cfg = { main = C.UCI.main, a = C.UCI.a, s = { [".type"] = "profile", [".index"] = 2, iccid = F.SEED } }
    local p2 = P.router({ [C.LIVE] = C.state({ card = P.CARD, card_at = C.T0 - 10 }) }, nil, { uci = cfg })
    local st = panel.get_status(p2)
    t.eq({ st.profiles[1].is_seed, st.profiles[2].is_seed }, { false, true })
  end,

  ["set_config: a new ICCID sent without repeat gets none: nothing is written, config.validate's default applies"] =
  function(t)
    local p, cur = P.router({})
    local r = panel.set_config(p, { enabled = true, profiles = { { iccid = F.A }, { iccid = F.B },
      { iccid = F.C, name = "Gamma", total_gb = 2 } } })
    t.eq(r, { ok = true })
    local new = profiles_of(cur.committed)[3]
    t.eq(new.iccid, F.C)
    t.eq(new["repeat"], nil, "no repeat option written")
    local st = panel.get_status(P.router({}, nil, { sections = cur.committed }))
    t.eq(by_iccid(st.profiles, F.C)["repeat"], "none")
    t.eq(st.config_errors, {})
  end,

  ["set_config: a config file with a repeated or invalid ICCID is not touched"] = function(t)
    local sections = { main = { [".type"] = "main", [".index"] = 0 },
      a = { [".type"] = "profile", [".index"] = 1, iccid = F.A }, b = { [".type"] = "profile", [".index"] = 2,
      iccid = F.A } }
    local p, cur = P.router({}, nil, { sections = sections })
    local r = panel.set_config(p, { enabled = true, profiles = { { iccid = F.A } } })
    t.eq(r.ok, false)
    t.ok(r.errors[1]:find("profile 2"), r.errors[1])
    t.eq(cur.committed, nil)
  end,

  ["set_config: an empty list is refused while the config has profiles; with none it saves"] = function(t)
    local p, cur = P.router({})
    local r = panel.set_config(p, { enabled = true, profiles = {} })
    t.eq(r.ok, false)
    t.ok(r.errors[1]:find("empty"), r.errors[1])
    t.eq(count_ops(cur, "set") + count_ops(cur, "delete") + count_ops(cur, "add") + count_ops(cur, "commit"), 0)
    local sections = { main = { [".type"] = "main", [".index"] = 0 } }
    local p2, cur2 = P.router({}, nil, { sections = sections })
    t.eq(panel.set_config(p2, { enabled = true, profiles = {} }), { ok = true })
    t.eq(cur2.committed.main.enabled, "1")
  end,

  ["set_config: a list that leaves out a configured profile is refused and writes nothing"] = function(t)
    local p, cur = P.router({})
    local r = panel.set_config(p, { enabled = true, profiles = { P.profile(F.A) } })
    t.eq(r, { ok = false, errors = { "missing profile ..." .. F.B:sub(-4) } })
    t.eq(count_ops(cur, "set") + count_ops(cur, "delete") + count_ops(cur, "add") + count_ops(cur, "commit"), 0)
  end,

  ["set_config: profiles as a keyed object or a non-table is refused before anything is read"] = function(t)
    for i, list in ipairs({ { x = P.profile(F.A) }, { P.profile(F.A), x = P.profile(F.B) }, "list", 3, true }) do
      local p, cur = P.router({})
      local r = panel.set_config(p, { enabled = true, profiles = list })
      t.eq(r, { ok = false, errors = { "profiles must be a list" } }, "case " .. i)
      t.eq(#cur.ops, 0, "case " .. i)
    end
  end,

  ["set_config: a config validation error writes nothing"] = function(t)
    local sections = { main = { [".type"] = "main", [".index"] = 0, tick_s = "fast" } }
    local p, cur = P.router({}, nil, { sections = sections })
    local r = panel.set_config(p, { enabled = true, profiles = { P.profile(F.A) } })
    t.eq(r.ok, false)
    t.ok(r.errors[1]:find("tick_s"), r.errors[1])
    t.eq(count_ops(cur, "set") + count_ops(cur, "delete") + count_ops(cur, "commit"), 0)
  end,

  ["set_config: roaming above the total is refused by the config validation"] = function(t)
    local p, cur = P.router({})
    local r = panel.set_config(p, { enabled = true,
      profiles = { P.profile(F.A, { total_gb = 10, roaming_gb = 20 }), P.profile(F.B) } })
    t.eq(r.ok, false)
    t.ok(r.errors[1]:find("roaming_gb"), r.errors[1])
    t.eq(cur.committed, nil)
  end,

  ["set_config: an unreadable config or one without main is not touched"] = function(t)
    local p = P.router({}, nil, { uci = false })
    t.eq(panel.set_config(p, { enabled = true, profiles = {} }).ok, false)
    local p2, cur = P.router({}, nil, { sections = { a = { [".type"] = "profile", [".index"] = 0, iccid = F.A } } })
    t.eq(panel.set_config(p2, { enabled = true, profiles = {} }).ok, false)
    t.eq(cur.committed, nil)
  end,

  ["set_config: a failed UCI write is reverted and reported, never committed"] = function(t)
    for _, what in ipairs({ "delete", "set", "add", "reorder", "commit" }) do
      local p, cur = P.router({}, nil, { fail_uci = { [what] = true } })
      local list = { P.profile(F.A, { total_gb = "" }), P.profile(F.B), P.profile(F.C) }
      local r = panel.set_config(p, { enabled = true, profiles = list })
      t.eq(r.ok, false, what)
      t.eq(cur.committed, nil, what)
      t.eq(count_ops(cur, "revert"), 1, what)
    end
  end,

  ["set_config: hostile input is refused before anything is read or written"] = function(t)
    local bad = {
      "not a table",
      { enabled = "1", profiles = {} },
      { enabled = true },
      { enabled = true, profiles = { P.profile(F.HOSTILE) } },
      { enabled = true, profiles = { P.profile(F.A, { name = F.HOSTILE }) } },
      { enabled = true, profiles = { P.profile(F.A, { name = "two\nlines" }) } },
      { enabled = true, profiles = { P.profile(F.A, { total_gb = -1 }) } },
      { enabled = true, profiles = { P.profile(F.A, { total_gb = 1 / 0 }) } },
      { enabled = true, profiles = { P.profile(F.A, { total_gb = "5" }) } },
      { enabled = true, profiles = { P.profile(F.A, { next_reset = "2027-02-30" }) } },
      { enabled = true, profiles = { P.profile(F.A, { ["repeat"] = "weekly" }) } },
      { enabled = true, profiles = { P.profile(F.A, { home_mcc = "23" }) } },
      { enabled = true, profiles = { P.profile(F.A, { extra = "x" }) } },
      { enabled = true, profiles = { P.profile(F.A), P.profile(F.A) } },
    }
    for i, params in ipairs(bad) do
      local p, cur = P.router({})
      local r = panel.set_config(p, params)
      t.eq(r.ok, false, "case " .. i)
      t.ok(#r.errors > 0, "case " .. i)
      t.eq(#cur.ops, 0, "case " .. i)
      for _, e in ipairs(r.errors) do
        t.eq(e:find("%d%d%d%d%d%d%d%d%d%d%d%d"), nil, e)
      end
    end
  end,

  ["set_usage: writes adjust.json atomically with the daemon's shape"] = function(t)
    local p, _, fs = P.router({})
    t.eq(panel.set_usage(p, { iccid = F.A, total_gb = 12.5, roaming_gb = 2 }), { ok = true })
    local a = F.json.decode(fs.files[C.ADJUST])
    t.eq({ a.iccid, a.total_bytes, a.roaming_bytes }, { F.A, 12.5e9, 2e9 })
    t.eq(type(a.id), "string")
    t.eq(fs.files[C.ADJUST .. ".tmp"], nil)
  end,

  ["set_usage: roaming may be left out; the daemon then keeps its roaming count"] = function(t)
    local p, _, fs = P.router({})
    t.eq(panel.set_usage(p, { iccid = F.A, total_gb = 0 }), { ok = true })
    local a = F.json.decode(fs.files[C.ADJUST])
    t.eq({ a.total_bytes, a.roaming_bytes }, { 0, nil })
  end,

  ["set_usage: only roaming sent leaves total out of the file; more roaming than the exact total is refused"] =
  function(t)
    local live = C.state({ profiles = { [F.A] = { total = 1234567891, roaming = 5 } } })
    local p, _, fs = P.router({ [C.LIVE] = live })
    t.eq(panel.set_usage(p, { iccid = F.A, roaming_gb = 1.2345 }), { ok = true })
    local a = F.json.decode(fs.files[C.ADJUST])
    t.eq({ a.total_bytes, a.roaming_bytes }, { nil, 1234500000 })
    local p2, _, fs2 = P.router({ [C.LIVE] = live })
    t.eq(panel.set_usage(p2, { iccid = F.A, roaming_gb = 1.3 }),
      { ok = false, errors = { "used while roaming cannot be more than used total (1.235 GB)" } })
    t.eq(fs2.files[C.ADJUST], nil)
  end,

  ["set_usage: a correction still waiting is never overwritten"] = function(t)
    local p, _, fs = P.router({ [C.ADJUST] = '{"id":"x"}' })
    local r = panel.set_usage(p, { iccid = F.A, total_gb = 1 })
    t.eq(r.ok, false)
    t.eq(fs.files[C.ADJUST], '{"id":"x"}')
  end,

  ["set_usage: a failed write leaves no file and reports"] = function(t)
    local p, _, fs = P.router({}, nil, { fail = { write = true } })
    t.eq(panel.set_usage(p, { iccid = F.A, total_gb = 1 }).ok, false)
    t.eq(fs.files[C.ADJUST], nil)
  end,

  ["set_usage: hostile or out-of-range input writes nothing"] = function(t)
    local bad = { "x", { iccid = F.HOSTILE, total_gb = 1 }, { iccid = F.A }, { iccid = F.A, total_gb = -2 },
      { iccid = F.A, roaming_gb = -1 }, { iccid = F.A, roaming_gb = "1" },
      { iccid = F.A, total_gb = 2e6 }, { iccid = F.A, total_gb = 1, roaming_gb = 2 },
      { iccid = F.A, total_gb = "1" }, { iccid = F.A, total_gb = 0 / 0 } }
    for i, params in ipairs(bad) do
      local p, _, fs = P.router({})
      t.eq(panel.set_usage(p, params).ok, false, "case " .. i)
      t.eq(fs.files[C.ADJUST], nil, "case " .. i)
    end
  end,
}
