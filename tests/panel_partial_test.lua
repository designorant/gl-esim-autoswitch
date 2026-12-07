-- set_config with partial: true (the page's auto-save: one small request per action) and the order array.
-- Profiles not listed, and the stored order, are untouched; a listed new ICCID goes at the end; order must name
-- exactly the stored ICCIDs after this request's adds and removes.
local panel = require("esim_autoswitch.panel")
local P = require("panel_fixtures")
local F, C = P.F, P.C

local D = "89000000000000000044"
local STALE = "The list changed on the router. Reload and try again."

-- Four stored profiles A, B, C, D in that order, each with a few options.
local function four()
  local function sec(i, iccid, name)
    return { [".type"] = "profile", [".index"] = i, iccid = iccid, name = name, total_gb = "10", ["repeat"] = "none" }
  end
  return { main = { [".type"] = "main", [".index"] = 0, enabled = "1" }, a = sec(1, F.A, "Alpha"),
    b = sec(2, F.B, "Beta"), c = sec(3, F.C, "Gamma"), d = sec(4, D, "Delta") }
end

local function order(sections)
  local list = {}
  for _, s in pairs(sections) do
    if s[".type"] == "profile" then
      list[#list + 1] = s
    end
  end
  table.sort(list, function(x, y) return x[".index"] < y[".index"] end)
  local out = {}
  for i, s in ipairs(list) do
    out[i] = s.iccid
  end
  return out
end

local function router()
  return P.router({}, nil, { sections = four() })
end

return {
  ["partial: one option of one profile changes; the other three sections are byte-identical"] = function(t)
    local p, cur = router()
    t.eq(panel.set_config(p, { partial = true, profiles = { { iccid = F.B, total_gb = 20 } } }), { ok = true })
    local before = four()
    t.eq(cur.committed.b.total_gb, "20")
    t.eq({ cur.committed.a, cur.committed.c, cur.committed.d }, { before.a, before.c, before.d })
    t.eq(cur.committed.b.name, "Beta", "options not sent are kept")
  end,

  ["partial: a global alone, with no profiles key"] = function(t)
    local p, cur = router()
    t.eq(panel.set_config(p, { partial = true, enabled = false }), { ok = true })
    t.eq(cur.committed.main.enabled, "0")
    t.eq(order(cur.committed), { F.A, F.B, F.C, D })
  end,

  ["partial: a new ICCID is added at the end"] = function(t)
    local p, cur = router()
    local E = "89000000000000000055"
    t.eq(panel.set_config(p, { partial = true, profiles = { { iccid = E, name = "Echo" } } }), { ok = true })
    t.eq(order(cur.committed), { F.A, F.B, F.C, D, E })
  end,

  ["partial: remove one; the rest keep their order"] = function(t)
    local p, cur = router()
    t.eq(panel.set_config(p, { partial = true, remove = { F.B } }), { ok = true })
    t.eq(order(cur.committed), { F.A, F.C, D })
  end,

  ["order alone reorders; nothing else changes"] = function(t)
    local p, cur = router()
    t.eq(panel.set_config(p, { partial = true, order = { D, F.A, F.C, F.B } }), { ok = true })
    t.eq(order(cur.committed), { D, F.A, F.C, F.B })
    t.eq(cur.committed.a.name, "Alpha")
  end,

  ["a stale order (missing an ICCID added elsewhere) is refused and nothing is written"] = function(t)
    local p, cur = router()
    local r = panel.set_config(p, { partial = true, order = { F.B, F.A, F.C } })
    t.eq(r, { ok = false, errors = { STALE } })
    t.eq(cur.committed, nil, "no commit")
    local r2 = panel.set_config(p, { partial = true, profiles = { { iccid = "89000000000000000055" } },
      order = { D, F.C, F.B, F.A } })
    t.eq(r2, { ok = false, errors = { STALE } }, "the order must name the profile this request adds")
  end,

  ["partial with an unknown option is refused; a request that changes nothing is a successful no-op"] = function(t)
    local p, cur = router()
    local r = panel.set_config(p, { partial = true, profiles = { { iccid = F.A, colour = "red" } } })
    t.eq(r.ok, false)
    t.eq(cur.committed, nil)
    t.eq(panel.set_config(p, { partial = true }), { ok = true })
    t.eq(cur.committed, four(), "nothing changed")
  end,

  ["without partial, a list that drops a stored ICCID is still refused; order applies there too"] = function(t)
    local p, cur = router()
    local r = panel.set_config(p, { profiles = { { iccid = F.A }, { iccid = F.B }, { iccid = F.C } } })
    t.eq(r.ok, false)
    t.eq(cur.committed, nil)
    local all = { { iccid = F.A }, { iccid = F.B }, { iccid = F.C }, { iccid = D } }
    t.eq(panel.set_config(p, { profiles = all, order = { F.C, F.A, D, F.B } }), { ok = true })
    t.eq(order(cur.committed), { F.C, F.A, D, F.B })
    t.eq(panel.set_config(p, { profiles = all, order = { F.A } }), { ok = false, errors = { STALE } })
  end,

  ["partial and order must be the right types"] = function(t)
    local p = router()
    local all = { { iccid = F.A }, { iccid = F.B }, { iccid = F.C }, { iccid = D } }
    t.eq(panel.set_config(p, { partial = "yes", profiles = all }),
      { ok = false, errors = { "partial must be true or false" } })
    t.eq(panel.set_config(p, { partial = true, order = { "12" } }),
      { ok = false, errors = { "order 1: not a valid ICCID, or repeated" } })
    t.eq(panel.set_config(p, { partial = true, order = { F.A, F.A, F.B, F.C, D } }),
      { ok = false, errors = { "order 2: not a valid ICCID, or repeated" } })
  end,

  ["partial: an add past 32 profiles in all is refused"] = function(t)
    local secs = { main = { [".type"] = "main", [".index"] = 0 } }
    for i = 1, 32 do
      secs["p" .. i] = { [".type"] = "profile", [".index"] = i, iccid = string.format("8900000000000001%04d", i) }
    end
    local p, cur = P.router({}, nil, { sections = secs })
    local r = panel.set_config(p, { partial = true, profiles = { { iccid = "89000000000000020001" } } })
    t.eq(r, { ok = false, errors = { "at most 32 profiles" } })
    t.eq(cur.committed, nil)
  end,

  ["an explicit order that omits a retained ICCID or names an unknown one is STALE, full or partial; no write"] =
    function(t)
      local E, X = "89000000000000000055", "89000000000000000066"
      local secs = four()
      secs.e = { [".type"] = "profile", [".index"] = 5, iccid = E } -- added by another client
      local stale_list = { { iccid = F.A }, { iccid = F.B }, { iccid = F.C }, { iccid = D } }
      for _, req in ipairs({
        { profiles = stale_list, order = { F.A, F.B, F.C, D } },
        { profiles = stale_list, order = { F.A, F.B, F.C, D, X } },
        { partial = true, order = { F.A, F.B, F.C, D } },
        { partial = true, order = { F.A, F.B, F.C, D, E, X } },
        { partial = true, remove = { F.B }, order = { F.A, F.B, F.C, D, E } },
      }) do
        local p, cur = P.router({}, nil, { sections = secs })
        t.eq(panel.set_config(p, req), { ok = false, errors = { STALE } })
        t.eq(cur.committed, nil, "nothing written")
      end
    end,

  ["partial without order reorders nothing, even with another section type between profile sections"] = function(t)
    local secs = four()
    secs.c[".index"], secs.d[".index"] = 4, 5
    secs.extra = { [".type"] = "probe", [".index"] = 3, host = "8.8.8.8" }
    local E = "89000000000000000055"
    for _, req in ipairs({ { partial = true, profiles = { { iccid = F.A, name = "Alef" } } },
      { partial = true, profiles = { { iccid = E } } }, { partial = true, remove = { F.B } },
      { partial = true, enabled = false } }) do
      local p, cur = P.router({}, nil, { sections = secs })
      t.eq(panel.set_config(p, req), { ok = true })
      for _, op in ipairs(cur.ops) do
        t.ok(op[1] ~= "reorder", "no reorder call")
      end
      t.eq({ cur.committed.extra[".index"], cur.committed.c[".index"] }, { 3, 4 }, "untouched sections stay put")
    end
  end,

  ["33 stored profiles: a global edit, a patch and a removal succeed; an add that stays above 32 is refused"] =
    function(t)
      local function secs33()
        local secs = { main = { [".type"] = "main", [".index"] = 0, enabled = "1" } }
        for i = 1, 33 do
          secs["p" .. i] = { [".type"] = "profile", [".index"] = i, iccid = string.format("8900000000000001%04d", i) }
        end
        return secs
      end
      local first, new = string.format("8900000000000001%04d", 1), "89000000000000020001"
      local p, cur = P.router({}, nil, { sections = secs33() })
      t.eq(panel.set_config(p, { partial = true, enabled = false }), { ok = true }, "switching off")
      t.eq(cur.committed.main.enabled, "0")
      p, cur = P.router({}, nil, { sections = secs33() })
      t.eq(panel.set_config(p, { partial = true, profiles = { { iccid = first, name = "One" } } }), { ok = true })
      t.eq(cur.committed.p1.name, "One")
      p, cur = P.router({}, nil, { sections = secs33() })
      t.eq(panel.set_config(p, { partial = true, remove = { first } }), { ok = true }, "a removal")
      t.eq(cur.committed.p1, nil)
      p, cur = P.router({}, nil, { sections = secs33() })
      t.eq(panel.set_config(p, { partial = true, remove = { first }, profiles = { { iccid = new } } }),
        { ok = false, errors = { "at most 32 profiles" } }, "one out, one in: still 33 with an add")
      t.eq(cur.committed, nil)
      t.eq(panel.set_config(p, { partial = true, remove = { first, string.format("8900000000000001%04d", 2) },
        profiles = { { iccid = new } } }), { ok = true }, "two out, one in: 32")
    end,
}
