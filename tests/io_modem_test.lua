-- io/modem: registration, serving MCC and signal over gl_modem AT. Replies are the router's real shapes.
local modem = require("esim_autoswitch.io.modem")
local F = require("io_fixtures")

local BUS = "0001:01:00.0"

local function reply(line)
  return { rc = 0, out = "\n" .. line .. "\n\nOK\n" }
end

-- replies: {cereg=..., c5greg=..., qnwinfo=..., qcsq=...}, each a reply table.
local function with(replies)
  local run, calls = F.runner({
    { "AT%+CEREG%?", replies.cereg },
    { "AT%+C5GREG%?", replies.c5greg },
    { "AT%+QNWINFO", replies.qnwinfo },
    { "AT%+QCSQ", replies.qcsq },
  })
  return modem.new({ run = run }), calls
end

local function reg(cereg, c5greg)
  local m = with({ cereg = cereg and reply(cereg), c5greg = c5greg and reply(c5greg) })
  return m.registration(BUS)
end

return {
  ["registration from the real home reply"] = function(t)
    local m, calls = with({ cereg = reply("+CEREG: 0,1"), c5greg = reply("+C5GREG: 0,0") })
    t.eq(m.registration(BUS), "home")
    t.eq(calls[1].cmd, "gl_modem -B '0001:01:00.0' AT 'AT+CEREG?'")
    t.eq(calls[1].timeout, 6)
    t.eq(calls[2].cmd, "gl_modem -B '0001:01:00.0' AT 'AT+C5GREG?'")
  end,

  ["registration: roaming on either wins"] = function(t)
    t.eq(reg("+CEREG: 0,5", "+C5GREG: 0,0"), "roaming")
    t.eq(reg("+CEREG: 0,1", "+C5GREG: 0,5"), "roaming")
    t.eq(reg(nil, "+C5GREG: 0,5"), "roaming")
  end,

  ["registration: home on either, else none when both answered"] = function(t)
    t.eq(reg("+CEREG: 0,2", "+C5GREG: 0,1"), "home")
    t.eq(reg("+CEREG: 0,1", nil), "home", "home, 5G silent")
    t.eq(reg("+CEREG: 0,2", "+C5GREG: 0,0"), "none", "searching")
  end,

  ["registration: one 'not registered' with the other unanswered is unknown, not none"] = function(t)
    t.eq(reg("+CEREG: 0,3", nil), nil, "denied, 5G silent")
    t.eq(reg(nil, "+C5GREG: 0,0"), nil, "LTE silent, 5G not registered")
    t.eq(reg("ERROR", "+C5GREG: 0,0"), nil, "LTE error reply")
  end,

  -- Ruling H3 flips F9's "limited" for 4 and for codes the manual does not list to nil (unknown), and the
  -- "unknown LTE and not-registered 5G" pair from limited to nil: only C5GREG's documented 8 is limited.
  ["registration: an unknown or undocumented stat is unknown (nil), never none or limited"] = function(t)
    t.eq(modem.parse_reg("0,4"), nil, "4 unknown")
    t.eq(modem.parse_reg("0,8", "C5GREG"), "limited", "5G emergency only")
    t.eq(modem.parse_reg("0,99"), nil, "a value the list does not know")
    t.eq(modem.parse_reg("0,"), nil, "malformed")
    t.eq(modem.parse_reg("0,0"), "none")
    t.eq(modem.parse_reg("0,3"), "none", "denied")
    t.eq(reg("+CEREG: 0,4", "+C5GREG: 0,0"), nil, "unknown LTE and not-registered 5G: unknown")
  end,

  -- Quectel RG520N/RM5x0N AT manual V1.1, 5.4 (+CEREG <stat>) and 5.5 (+C5GREG <stat>).
  ["registration: each query maps only the codes its manual table lists"] = function(t)
    local want = { [0] = "none", [1] = "home", [2] = "none", [3] = "none", [5] = "roaming" }
    for stat = 0, 12 do
      t.eq(modem.parse_reg("0," .. stat, "CEREG"), want[stat], "CEREG " .. stat)
      t.eq(modem.parse_reg("0," .. stat, "C5GREG"), stat == 8 and "limited" or want[stat], "C5GREG " .. stat)
    end
    t.eq(modem.parse_reg("0,8"), nil, "CEREG lists no 8: unknown")
    t.eq(reg("+CEREG: 0,8", "+C5GREG: 0,0"), nil, "an LTE 8 is undocumented: unknown")
    t.eq(reg("+CEREG: 0,0", "+C5GREG: 0,4"), nil, "a 5G 4 is unknown")
  end,

  ["registration: an undocumented code beside not registered never starts a managed outage"] = function(t)
    local policy = require("esim_autoswitch.policy")
    for _, pair in ipairs({ { "+CEREG: 2,999", "+C5GREG: 2,0" }, { "+CEREG: 2,4", "+C5GREG: 2,0" } }) do
      local r = reg(pair[1], pair[2])
      t.eq(r, nil, pair[1])
      t.eq(policy.service({ probe = false }, { reg = r, has_ip = true }), nil, "IPv4 kept, probing off")
      t.eq((policy.outage({}, { outage_minutes = 1 }, { now = 100, reg = r, has_ip = true })), nil)
    end
  end,

  ["registration: extended n=2 replies still read the stat"] = function(t)
    t.eq(reg('+CEREG: 2,5,"1A2B","01234567",7', nil), "roaming")
  end,

  ["registration: only a complete stat token, ended by a comma or the line's end, counts"] = function(t)
    t.eq(modem.parse_reg("2,3garbage"), nil)
    t.eq(modem.parse_reg("2,0garbage"), nil)
    t.eq(modem.parse_reg("2,0.5"), nil)
    t.eq(modem.parse_reg("2,1x,\"1A2B\""), nil)
    t.eq(modem.parse_reg("2x,0"), nil)
    t.eq(modem.parse_reg("2,0 "), "none", "trailing space")
    t.eq(modem.parse_reg("2,1,\"1A2B\""), "home")
    t.eq(modem.parse_reg("2 , 5"), "roaming")
    t.eq(reg("+CEREG: 2,0garbage", "+C5GREG: 2,0"), nil, "a malformed reply beside a valid one is unknown")
  end,

  ["registration: a command killed by its timeout is discarded, whatever it printed"] = function(t)
    local m = with({ cereg = { rc = 137, out = "\n+CEREG: 2,0\n" }, c5greg = reply("+C5GREG: 2,0") })
    t.eq(m.registration(BUS), nil)
    m = with({ cereg = { rc = nil, out = "\n+CEREG: 2,0\n" }, c5greg = reply("+C5GREG: 2,0") })
    t.eq(m.registration(BUS), nil, "no exit code: the shell did not finish")
    -- Ruling H2 flips these two from "none" to nil: only exit 0 with the final OK line is a completed reply.
    m = with({ cereg = { rc = 1, out = "\n+CEREG: 2,0\n" }, c5greg = reply("+C5GREG: 2,0") })
    t.eq(m.registration(BUS), nil, "exit 1 is not a completed command")
    m = with({ cereg = { rc = 255, out = "\n+CEREG: 2,0\n" }, c5greg = reply("+C5GREG: 2,0") })
    t.eq(m.registration(BUS), nil, "exit 255 is not a completed command")
  end,

  -- gl_modem prints the modem's final "OK" after a complete reply and exits 0 (router-answers.txt Q1, Q5, Q10).
  ["registration counts only a completed command: exit 0 and the modem's final OK line"] = function(t)
    local function cereg(r)
      return with({ cereg = r, c5greg = reply("+C5GREG: 2,0") }).registration(BUS)
    end
    t.eq(cereg({ rc = 0, out = "\n+CEREG: 2,0\n\nOK\n" }), "none", "complete")
    t.eq(cereg({ rc = 0, out = "\r\n+CEREG: 2,0\r\n\r\nOK\r\n" }), "none", "complete, CRLF")
    t.eq(cereg({ rc = 0, out = "\n+CEREG: 2,0\n" }), nil, "exit 0 without OK: cut short")
    t.eq(cereg({ rc = 0, out = "\n+CEREG: 2,0,\n\nOK\n" }), nil, "a dangling comma")
    t.eq(cereg({ rc = 1, out = "\n+CEREG: 2,0,\n" }), nil, "a dangling comma, exit 1")
    t.eq(cereg({ rc = 1, out = "\n+CEREG: 2,0\n\nOK\n" }), nil, "OK but exit 1")
    t.eq(cereg({ rc = 143, out = "\n+CEREG: 2,0\n\nOK\n" }), nil, "terminated (143)")
    t.eq(cereg({ rc = 0, out = "\n+CEREG: 2,0\n\nERROR\n" }), nil, "final ERROR")
    t.eq(cereg({ rc = 0, out = "\nOK\n+CEREG: 2,0\n" }), nil, "OK before the payload is not its final line")
    t.eq(modem.parse_reg("2,0,"), nil, "a dangling comma alone")
    t.eq(modem.parse_reg('2,1,"1A2B",,11'), "home", "an empty field inside the line is kept")
  end,

  ["mcc and signal also need a completed command"] = function(t)
    t.eq(with({ qnwinfo = { rc = 0, out = '\n+QNWINFO: "FDD LTE","23415","LTE BAND 1",223\n' } }).mcc(BUS), nil)
    t.eq(with({ qnwinfo = { rc = 1, out = '\n+QNWINFO: "FDD LTE","23415","LTE BAND 1",223\n\nOK\n' } }).mcc(BUS), nil)
    t.eq(with({ qcsq = { rc = 143, out = '\n+QCSQ: "LTE",-80,-109,2,-10\n\nOK\n' } }).signal(BUS), nil)
  end,

  ["registration: limited on either, with neither registered, is limited; one unanswered is unknown"] = function(t)
    t.eq(reg("+CEREG: 0,0", "+C5GREG: 0,8"), "limited", "LTE not registered, 5G emergency only")
    -- Ruling H3 flips this pair from limited to nil: 4 is unknown on both queries.
    t.eq(reg("+CEREG: 0,4", "+C5GREG: 0,4"), nil)
    t.eq(reg("+CEREG: 0,1", "+C5GREG: 0,8"), "home")
    t.eq(reg(nil, "+C5GREG: 0,8"), nil)
    t.eq(reg("+CEREG: 0,0", "+C5GREG: 0,2"), "none")
  end,

  ["registration is nil when neither answers"] = function(t)
    t.eq(reg(nil, nil), nil, "empty replies")
    t.eq(reg("ERROR", "+CME ERROR: 10"), nil, "error replies")
    t.eq(reg("+CEREG: x,y", "+C5GREG:"), nil, "garbage payloads")
    t.eq(reg("+CEREG: 1", nil), nil, "no stat field")
  end,

  ["mcc from the real QNWINFO reply"] = function(t)
    local m, calls = with({ qnwinfo = reply('+QNWINFO: "FDD LTE","23415","LTE BAND 1",223') })
    t.eq(m.mcc(BUS), "234")
    t.eq(calls[1].cmd, "gl_modem -B '0001:01:00.0' AT 'AT+QNWINFO'")
    t.eq(with({ qnwinfo = reply('+QNWINFO: "TDD NR5G","310260","NR5G BAND 41",520110') }).mcc(BUS), "310")
  end,

  ["mcc is nil for no service, empty and garbage replies"] = function(t)
    t.eq(with({ qnwinfo = reply("+QNWINFO: No Service") }).mcc(BUS), nil)
    t.eq(with({ qnwinfo = { rc = 0, out = "" } }).mcc(BUS), nil)
    t.eq(with({ qnwinfo = reply('+QNWINFO: "FDD LTE","23","LTE BAND 1",223') }).mcc(BUS), nil)
    t.eq(with({ qnwinfo = reply("garbage") }).mcc(BUS), nil)
    t.eq(with({}).mcc(BUS), nil, "no reply at all")
  end,

  ["signal from the real LTE replies"] = function(t)
    local m, calls = with({ qcsq = reply('+QCSQ: "LTE",-80,-109,2,-10') })
    t.eq(m.signal(BUS), { rat = "LTE", rsrp = -109, raw = { -80, -109, 2, -10 } })
    t.eq(calls[1].cmd, "gl_modem -B '0001:01:00.0' AT 'AT+QCSQ'")
    local s = with({ qcsq = { rc = 0, out = '\r\n+QCSQ: "LTE",-82,-110,3,-9\r\n\r\nOK\r\n' } }).signal(BUS)
    t.eq(s, { rat = "LTE", rsrp = -110, raw = { -82, -110, 3, -9 } }, "CRLF reply")
  end,

  ["signal on other RATs leaves rsrp unset"] = function(t)
    local s = with({ qcsq = reply('+QCSQ: "NR5G-SA",-90,-12,15') }).signal(BUS)
    t.eq(s, { rat = "NR5G-SA", raw = { -90, -12, 15 } })
    t.eq(with({ qcsq = reply('+QCSQ: "NOSERVICE"') }).signal(BUS), { rat = "NOSERVICE", raw = {} })
  end,

  ["signal is nil for empty and garbage replies"] = function(t)
    t.eq(with({ qcsq = { rc = 0, out = "" } }).signal(BUS), nil)
    t.eq(with({ qcsq = reply("+QCSQ: LTE,-80") }).signal(BUS), nil, "unquoted RAT")
    t.eq(with({ qcsq = reply('+QCSQ: "LTE",-80,abc') }).signal(BUS), nil, "non-numeric field")
    t.eq(with({ qcsq = reply('+QCSQ: "LTE"x,-80') }).signal(BUS), nil, "junk after RAT")
    t.eq(with({ qcsq = reply('+QCSQ: "LTE",-80,') }).signal(BUS), nil, "empty field")
  end,

  ["a hostile or missing bus never reaches run"] = function(t)
    local m, calls = with({ cereg = reply("+CEREG: 0,1"), qnwinfo = reply('+QNWINFO: "x","23415","y",1') })
    t.eq(m.registration(F.HOSTILE), nil)
    t.eq(m.mcc(F.HOSTILE), nil)
    t.eq(m.signal(nil), nil)
    t.eq(m.registration("0001:01:00.0 ; reboot"), nil)
    t.eq(#calls, 0)
  end,
}
