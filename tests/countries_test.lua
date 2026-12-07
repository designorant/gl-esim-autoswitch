-- countries: ITU-T E.212 mobile country codes to ISO 3166-1 alpha-2 and English short names.
local countries = require("esim_autoswitch.countries")

local function iso(mcc)
  local c = countries.by_mcc(mcc)
  return c and c.iso
end

return {
  ["well-known codes map to their country"] = function(t)
    t.eq(countries.by_mcc("234"), { iso = "GB", name = "United Kingdom" })
    local want = { ["262"] = "DE", ["208"] = "FR", ["214"] = "ES", ["222"] = "IT", ["260"] = "PL", ["204"] = "NL",
      ["505"] = "AU", ["460"] = "CN", ["302"] = "CA", ["724"] = "BR", ["655"] = "ZA", ["424"] = "AE" }
    for mcc, code in pairs(want) do
      t.eq(iso(mcc), code, mcc)
    end
    t.eq(countries.by_mcc("262").name, "Germany")
    t.eq(countries.by_mcc("505").name, "Australia", "not Norfolk Island, which shares 505")
  end,

  ["every code of a country with several is present"] = function(t)
    t.eq(iso("235"), "GB")
    for mcc = 310, 316 do
      t.eq(iso(tostring(mcc)), "US", tostring(mcc))
    end
    t.eq({ iso("440"), iso("441") }, { "JP", "JP" })
    t.eq({ iso("404"), iso("405"), iso("406") }, { "IN", "IN", "IN" })
    t.eq({ iso("460"), iso("461") }, { "CN", "CN" })
    t.eq({ iso("424"), iso("430"), iso("431") }, { "AE", "AE", "AE" })
  end,

  ["an unknown or malformed code is nil"] = function(t)
    t.eq(countries.by_mcc("999"), nil)
    t.eq(countries.by_mcc("901"), nil, "international, not a country")
    t.eq(countries.by_mcc("000"), nil)
    t.eq(countries.by_mcc(234), nil, "a number, not a string")
    t.eq(countries.by_mcc(nil), nil)
    t.eq(countries.by_mcc("2345"), nil)
  end,

  ["every entry has a 3-digit code, a 2-letter ISO code and a name"] = function(t)
    local codes = countries.codes()
    t.ok(#codes >= 230, "the whole ITU list, " .. #codes .. " codes")
    for _, mcc in ipairs(codes) do
      local c = countries.by_mcc(mcc)
      t.ok(mcc:match("^%d%d%d$"), mcc)
      t.ok(c.iso:match("^%u%u$"), mcc .. " iso " .. c.iso)
      t.ok(type(c.name) == "string" and c.name:find("%S") and not c.name:find("[%[%]{}|]"), mcc .. " name")
    end
  end,

  ["by_mcc returns a copy: changing it changes nothing"] = function(t)
    countries.by_mcc("234").name = "x"
    t.eq(countries.by_mcc("234").name, "United Kingdom")
  end,
}
