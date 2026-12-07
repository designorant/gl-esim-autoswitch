-- Config: the data probe options.
local F = require("config_fixtures")
local main_with = F.main_with

return {
  ["probe is on by default; 0 turns it off; garbage keeps it on with an error"] = function(t)
    t.eq((main_with("probe", "1")).probe, true)
    t.eq((main_with("probe", "0")).probe, false)
    local cfg, errors, joined = main_with("probe", "yes")
    t.eq(cfg.probe, true)
    t.eq(#errors, 1)
    t.ok(joined:find("main.probe", 1, true), joined)
  end,

  ["probe_hosts takes 1 to 3 IPv4 addresses separated by spaces"] = function(t)
    t.eq((main_with("probe_hosts", "1.1.1.1")).probe_hosts, { "1.1.1.1" })
    t.eq((main_with("probe_hosts", " 1.1.1.1   8.8.4.4 9.9.9.9 ")).probe_hosts, { "1.1.1.1", "8.8.4.4", "9.9.9.9" })
  end,

  ["an invalid probe_hosts falls back to the default with an error naming the option"] = function(t)
    for _, bad in ipairs({ "1.1.1.1 2.2.2.2 3.3.3.3 4.4.4.4", "dns.google", "1.1.1.1;reboot", "300.1.1.1",
      "010.0.0.1", "   " }) do
      local cfg, errors, joined = main_with("probe_hosts", bad)
      t.eq(cfg.probe_hosts, { "8.8.8.8", "9.9.9.9" }, bad)
      t.eq(#errors, 1, bad)
      t.ok(joined:find("main.probe_hosts", 1, true), joined)
    end
  end,
}
