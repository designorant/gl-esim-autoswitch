local util = require("esim_autoswitch.util")

local A = "89000000000000000011"
local B = "89000000000000000022"

local function row(iccid, extra)
  local r = { iccid = iccid, class = 2, name = "p" }
  for k, v in pairs(extra or {}) do
    r[k] = v
  end
  return r
end

return {
  ["deep_copy copies nested tables"] = function(t)
    local src = { a = { b = { 1, 2 } }, c = "x" }
    local out = util.deep_copy(src)
    t.eq(out, src)
    out.a.b[1] = 9
    t.eq(src.a.b[1], 1, "source untouched")
    t.eq(util.deep_copy(5), 5)
  end,

  ["valid_iccid takes 18-22 digit strings only"] = function(t)
    t.ok(util.valid_iccid(string.rep("1", 18)))
    t.ok(util.valid_iccid(string.rep("1", 22)))
    t.ok(not util.valid_iccid(string.rep("1", 17)))
    t.ok(not util.valid_iccid(string.rep("1", 23)))
    t.ok(not util.valid_iccid("8900000000000000001F"))
    t.ok(not util.valid_iccid(89000000000000000011))
  end,

  ["find_profile and find_row look up by ICCID"] = function(t)
    t.eq(util.find_profile({ profiles = { { iccid = A }, { iccid = B } } }, B), { iccid = B })
    t.eq(util.find_profile({ profiles = {} }, A), nil)
    t.eq(util.find_row({ profiles = { row(A) } }, A), row(A))
    t.eq(util.find_row(nil, A), nil)
  end,

  ["esim_active accepts one well-formed active profile"] = function(t)
    t.eq(util.esim_active({ active = A, profiles = { row(A), row(B) } }), A)
    t.eq(util.esim_active({ active = A, profiles = { row(A, { active = true }), row(B, { active = false }) } }), A)
  end,

  ["esim_active rejects odd readings"] = function(t)
    t.eq(util.esim_active(nil), nil, "nil")
    t.eq(util.esim_active({ profiles = { row(A) } }), nil, "none active")
    t.eq(util.esim_active({ active = A, profiles = { row(A), row(B, { active = true }) } }), nil, "two active")
    t.eq(util.esim_active({ active = A, profiles = { row(A), row("123") } }), nil, "malformed ICCID")
    t.eq(util.esim_active({ active = A, profiles = { row(B) } }), nil, "active not listed")
    t.eq(util.esim_active({ active = A, profiles = { row(A), row(A) } }), nil, "duplicate rows")
    t.eq(util.esim_active({ active = A, profiles = { row(A), "x" } }), nil, "non-table row")
  end,
}
