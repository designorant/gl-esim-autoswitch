-- panel_input: the admin page's input checks and the strings they hand to UCI.
local input = require("esim_autoswitch.panel_input")
local P = require("panel_fixtures")
local F = P.F

return {
  ["gb_text: whole numbers plain, fractions to at most 3 decimals, never an exponent"] = function(t)
    t.eq(input.gb_text(50), "50")
    t.eq(input.gb_text(0), "0")
    t.eq(input.gb_text(0.25), "0.25")
    t.eq(input.gb_text(30.5), "30.5")
    t.eq(input.gb_text(1e-5), "0")
    t.eq(input.gb_text(1e6), "1000000")
    t.eq(input.gb_text(2.0004), "2")
  end,

  ["config: absent options stay absent; present ones become UCI strings"] = function(t)
    local out = input.config({ enabled = true, profiles = { { iccid = F.A, name = "A", enabled = false } } })
    t.eq(out, { enabled = true, profiles = { { iccid = F.A, name = "A", enabled = "0" } } })
  end,

  ["config: names allow letters, digits, spaces, dots, dashes and underscores only"] = function(t)
    t.ok(input.config({ enabled = true, profiles = { P.profile(F.A, { name = "EE 100GB_v1.2-x" }) } }))
    t.eq(input.config({ enabled = true, profiles = { { iccid = F.A, name = "" } } }).profiles[1].name, "")
    for _, name in ipairs({ "   ", "a'b", "a;b", "a$b", "tab\there", string.rep("x", 33), 5 }) do
      t.eq(input.config({ enabled = true, profiles = { P.profile(F.A, { name = name }) } }), nil, tostring(name))
    end
  end,

  ["config: more than 32 profiles is refused"] = function(t)
    local list = {}
    for i = 1, 33 do
      list[i] = P.profile(string.format("8900000000000000%04.0f", i))
    end
    local out, errors = input.config({ enabled = true, profiles = list })
    t.eq(out, nil)
    t.ok(errors[1]:find("32"), errors[1])
  end,

  ["config: a duplicate ICCID is named by position, never by number"] = function(t)
    local _, errors = input.config({ enabled = true, profiles = { P.profile(F.A), P.profile(F.A) } })
    t.eq(errors, { "profile 2: the same ICCID as profile 1" })
  end,

  ["usage: GB become whole bytes"] = function(t)
    t.eq(input.usage({ iccid = F.A, total_gb = 1.5, roaming_gb = 0.001 }),
      { iccid = F.A, total_bytes = 1.5e9, roaming_bytes = 1e6 })
  end,

  ["usage: roaming above the total is refused"] = function(t)
    local out, errors = input.usage({ iccid = F.A, total_gb = 1, roaming_gb = 1.5 })
    t.eq(out, nil)
    t.eq(errors, { "used while roaming cannot be more than used total" })
  end,
}
