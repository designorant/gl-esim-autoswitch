-- card.kind: what the active profile is, from a fresh eSIM reading (S1c, S8b).
local card = require("esim_autoswitch.card")
local F = require("engine_fixtures")
local A, B, D, S = F.A, F.B, F.D, F.S

local function kind(esim, cfg)
  return (card.kind(cfg or F.cfg(), esim))
end

return {
  ["a configured profile is managed, whatever its class 1 or 2"] = function(t)
    t.eq(kind(F.esim(A)), "managed")
    t.eq(kind(F.esim(A, { F.row(A, 1), F.row(B) })), "managed", "a configured setup profile")
  end,

  ["a class-2 profile not in the config is unmanaged"] = function(t)
    t.eq(kind(F.esim(D, { F.row(A), F.row(D) })), "unmanaged")
  end,

  ["a class-1 profile not in the config is the seed, and the row comes back"] = function(t)
    local k, row = card.kind(F.cfg(), F.esim(S))
    t.eq(k, "seed")
    t.eq(row.iccid, S)
  end,

  ["no active row on a valid reading is none"] = function(t)
    t.eq(kind({ profiles = { F.row(A), F.row(S, 1) } }), "none")
    t.eq(kind({ profiles = {} }), "none", "an empty card")
  end,

  ["a nil or odd class is unknown"] = function(t)
    t.eq(kind(F.esim(S, { F.row(A), { iccid = S, name = "x" } })), "unknown", "class nil")
    t.eq(kind(F.esim(S, { F.row(A), F.row(S, 3) })), "unknown", "class 3")
    t.eq(kind(F.esim(A, { { iccid = A, class = "x" } })), "unknown", "configured, class garbage")
  end,

  ["two active rows, a missing reading or a broken list is unknown"] = function(t)
    t.eq(kind({ active = S, profiles = { F.row(S, 1), { iccid = A, class = 2, active = true } } }), "unknown")
    t.eq(kind({ profiles = { { iccid = S, class = 1, active = true }, { iccid = A, class = 2, active = true } } }),
      "unknown", "two flagged rows")
    t.eq(kind(nil), "unknown", "no reading")
    t.eq(kind({ active = S, profiles = { F.row(A) } }), "unknown", "active not in the list")
    t.eq(kind({ profiles = { F.row(A), F.row(A) } }), "unknown", "a repeated ICCID")
    t.eq(kind({ profiles = { [1] = F.row(A), [3] = F.row(S, 1) } }), "unknown", "a gap in the list")
  end,

  ["the panel's card list (active flags, no esim.active) reads the same"] = function(t)
    local list = card.rows(F.esim(S))
    t.eq(kind({ profiles = list }), "seed")
  end,

  ["a stale live card list is unknown"] = function(t)
    local live = { card = card.rows(F.esim(S)), card_at = F.T0 }
    local list = card.known(live, F.T0 + 4 * 30, 30)
    t.eq(list, nil)
    t.eq(kind(list and { profiles = list } or nil), "unknown")
  end,
}
