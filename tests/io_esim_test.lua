-- io/esim: the local eSIM service. Replies follow the router's real shape (router-answers Q8) with fake ICCIDs.
local esim = require("esim_autoswitch.io.esim")
local util = require("esim_autoswitch.util")
local F = require("io_fixtures")

local function prow(iccid, class, state, sp, nk)
  return { iccid = iccid, sp_name = sp or "SP", nk_name = nk or "", class = class, state = state }
end

-- rc defaults to 0; false means the rc line was missing (rc nil).
-- The real shape: five profiles, classes 1 2 2 2 2, the second one active.
local function real_list()
  return {
    prow(F.SEED, 1, 0, "SEED-SP"), prow(F.A, 2, 1, "Alpha", ""), prow(F.B, 2, 0, "Bravo", "travel"),
    prow(F.C, 2, 0, "Charlie"), prow(F.D, 2, 0, "Delta"),
  }
end

local function body(list, code)
  return F.json.encode({ tx_id = "", code = code or 200, message = "ok",
    data = { eid = "00000000000000000000000000000000", env = {}, profile_list = list } })
end

local function with(out, rc)
  local run, calls = F.runner({ { "^curl ", { rc = (rc == nil) and 0 or (rc or nil), out = out } } })
  return esim.new({ run = run, json = F.json }), calls
end

return {
  ["status reads the real reply shape"] = function(t)
    local e, calls = with(body(real_list()))
    local s = e.status()
    t.eq(s, { active = F.A, profiles = {
      { iccid = F.SEED, class = 1, name = "SEED-SP", active = false },
      { iccid = F.A, class = 2, name = "Alpha", active = true },
      { iccid = F.B, class = 2, name = "travel", active = false },
      { iccid = F.C, class = 2, name = "Charlie", active = false },
      { iccid = F.D, class = 2, name = "Delta", active = false },
    } })
    t.eq(util.esim_active(s), F.A, "the engine accepts it")
    t.eq(calls[1].cmd, "curl -s -m 10 -H 'Content-Type: application/json' -d "
      .. [['{"txId":"1","method":"status","env":1}' http://127.0.0.1:3456/sdk/v1]])
    t.eq(calls[1].timeout, 15)
  end,

  ["txId counts up per call"] = function(t)
    local e, calls = with(body(real_list()))
    e.status()
    e.enable(F.B)
    e.status()
    t.ok(calls[1].cmd:find('"txId":"1"', 1, true), "first")
    t.ok(calls[2].cmd:find('"txId":"2"', 1, true), "second")
    t.ok(calls[3].cmd:find('"txId":"3"', 1, true), "third")
  end,

  ["status is nil for an empty reply"] = function(t)
    t.eq(with("").status(), nil)
    t.eq(with("\n  \n").status(), nil)
    t.eq(with("", false).status(), nil, "curl did not finish")
  end,

  ["status is nil for non-JSON, code 500 and a missing list"] = function(t)
    t.eq(with("<html>busy</html>").status(), nil, "non-JSON")
    t.eq(with(body(real_list(), 500)).status(), nil, "code 500")
    t.eq(with('{"code":"200","data":{"profile_list":[]}}').status(), nil, "code as text")
    t.eq(with('{"code":200,"data":{}}').status(), nil, "no list")
    t.eq(with('{"code":200,"data":{"profile_list":null}}').status(), nil, "null list")
    t.eq(with('{"code":200,"data":null}').status(), nil, "null data")
    t.eq(with('[1,2]').status(), nil, "array reply")
    t.eq(with('{"code":200,"data":{"profile_list":[1]}}').status(), nil, "row not an object")
  end,

  ["two active rows leave active unset but keep the flags"] = function(t)
    local list = real_list()
    list[3].state = 1
    local s = with(body(list)).status()
    t.eq(s.active, nil)
    t.eq(s.profiles[2].active, true)
    t.eq(s.profiles[3].active, true)
    t.eq(util.esim_active(s), nil, "the engine rejects it")
  end,

  ["no active row leaves active unset"] = function(t)
    local list = real_list()
    list[2].state = 0
    t.eq(with(body(list)).status().active, nil)
  end,

  ["a row whose state is missing or malformed makes the whole reading unknown"] = function(t)
    for _, bad in ipairs({ F.json.null or "none", "1x", "on", 2, -1, 0.5, true }) do
      local list = real_list()
      list[3].state = bad ~= "none" and bad or nil
      t.eq(with(body(list)).status(), nil, tostring(bad))
    end
    local list = real_list()
    list[3].state = nil
    t.eq(with(body(list)).status(), nil, "missing")
    list = real_list()
    list[3].state = "0"
    t.eq(with(body(list)).status().active, F.A, "a numeric string still reads")
  end,

  ["null names fall back cleanly"] = function(t)
    local s = with('{"code":200,"data":{"profile_list":[{"iccid":"' .. F.A
      .. '","sp_name":"Alpha","nk_name":null,"class":2,"state":1}]}}').status()
    t.eq(s, { active = F.A, profiles = { { iccid = F.A, class = 2, name = "Alpha", active = true } } })
  end,

  ["enable ok on code 200"] = function(t)
    local e, calls = with('{"tx_id":"","code":200,"message":"ok"}')
    t.eq(e.enable(F.B), "ok")
    t.eq(calls[1].cmd, "curl -s -m 90 -H 'Content-Type: application/json' -d "
      .. [['{"txId":"1","method":"enable","iccid":"89000000000000000022"}' http://127.0.0.1:3456/sdk/v1]])
    t.eq(calls[1].timeout, 100)
  end,

  ["enable fail on other codes, bad replies and timeouts"] = function(t)
    t.eq(with('{"code":500,"message":"busy"}').enable(F.B), "fail", "code 500")
    t.eq(with("").enable(F.B), "fail", "empty")
    t.eq(with("garbage").enable(F.B), "fail", "non-JSON")
    t.eq(with('{"code":200}', false).enable(F.B), "fail", "rc nil: killed by the timeout")
  end,

  ["a code 200 body counts only when curl exited 0"] = function(t)
    t.eq(with('{"code":200}', 28).enable(F.B), "fail", "curl timeout")
    t.eq(with('{"code":200}', 137).enable(F.B), "fail", "killed")
    t.eq(with(body(real_list()), 28).status(), nil, "status with curl timeout")
    t.eq(with(body(real_list()), false).status(), nil, "status with rc nil")
  end,

  ["enable rejects an invalid ICCID without running anything"] = function(t)
    local e, calls = with('{"code":200}')
    t.eq(e.enable("1234"), "fail")
    t.eq(e.enable(nil), "fail")
    t.eq(e.enable(F.HOSTILE), "fail")
    t.eq(e.enable(F.A .. "'; reboot; '"), "fail")
    t.eq(#calls, 0)
  end,

  ["there is no delete, disable or install"] = function(t)
    local e = with("")
    t.eq(e.delete, nil)
    t.eq(e.disable, nil)
    t.eq(e.install, nil)
  end,
}
