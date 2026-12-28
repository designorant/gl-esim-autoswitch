-- mqtt_config: defaults, refusals, and errors that never quote a value.
local config = require("esim_autoswitch.mqtt_config")
local Q = require("mqtt_fixtures")

local function check(over)
  return config.validate(Q.options(over))
end

return {
  ["defaults: only the host is needed"] = function(t)
    local cfg, errors = config.validate({ host = "10.1.2.3" })
    t.eq(errors, {})
    t.eq(cfg, { enabled = false, host = "10.1.2.3", port = 1883, interval_s = 60, discovery_prefix = "homeassistant",
      device_id = "esim_autoswitch", device_usage = false })
    t.eq(check({ device_usage = "1" }).device_usage, true)
    t.eq(select(2, config.validate({})), { "host: is not set" })
  end,

  ["values that would reach a command line or a topic are refused"] = function(t)
    local bad = {
      host = { "-h", "a b", "x;reboot", "$(id)", ("a"):rep(254), "a\nb", "890000000000.lan" },
      port = { "0", "65536", "x", "1.5", "-1" }, enabled = { "yes" }, device_usage = { "yes" }, interval_s = { "soon", "-5" },
      discovery_prefix = { "a b", "a+", "#", "890000000000" },
      device_id = { "a/b", "a.b", ("a"):rep(65), Q.F.A, "van_890000000000" },
    }
    for key, values in pairs(bad) do
      for _, v in ipairs(values) do
        local _, errors = check({ [key] = v })
        t.eq(#errors, 1, key .. "=" .. v)
        t.eq(errors[1]:match("^[%w_]+"), key)
      end
    end
    t.eq(select(2, check({ host = "fd00::1", discovery_prefix = "ha/van-1", device_id = "van-1_a" })), {})
  end,

  ["the interval is held between 10 s and an hour, and stays usable next to an error"] = function(t)
    t.eq(check({ interval_s = "1" }).interval_s, 10)
    t.eq(check({ interval_s = "99999" }).interval_s, 3600)
    t.eq(check({ interval_s = "x" }).interval_s, 60)
  end,

  ["username and password: one line, at most 512 bytes, no password on its own"] = function(t)
    t.eq(select(2, check({ username = "ha", password = (" #$'\"\\"):rep(80) })), {})
    for _, over in ipairs({ { username = "u\n-h evil" }, { username = "u", password = "s3cret\r" },
      { username = ("u"):rep(513) }, { username = "u", password = ("s3cret"):rep(100) }, { password = "s3cret" } }) do
      t.eq(#select(2, check(over)), 1)
    end
  end,

  ["an error never holds the value"] = function(t)
    local secret = "s3cret\tvalue"
    for _, key in ipairs({ "username", "password", "host", "port", "device_id", "discovery_prefix", "enabled",
      "interval_s" }) do
      local text = table.concat(select(2, check({ [key] = secret })), "\n")
      t.ok(#text > 0 and not text:find("s3cret", 1, true), key .. ": " .. text)
    end
  end,

  ["load: a missing package, a parser error and a missing section are errors that quote nothing"] = function(t)
    local function load(get_all)
      return select(2, config.load(function() return { get_all = get_all } end))
    end
    t.eq(load(function() return nil end), { "cannot read /etc/config/esim_autoswitch_mqtt" })
    t.eq(load(function() error("near s3cret") end), { "cannot read /etc/config/esim_autoswitch_mqtt" })
    t.eq(load(function() return {} end), { "/etc/config/esim_autoswitch_mqtt has no mqtt section" })
    t.eq(load(function() return { mqtt = { [".type"] = "mqtt", host = "h" } } end), {})
  end,

  ["load: any section but the one the init script reads is an error"] = function(t)
    local function section(kind, index, host)
      return { [".type"] = kind, [".index"] = index, enabled = "1", host = host }
    end
    for name, package in pairs({
      ["a second mqtt section"] = { x = section("mqtt", 0, "s3cret"), mqtt = section("mqtt", 1, "h") },
      ["a section of another type"] = { mqtt = section("mqtt", 0, "h"), x = section("other", 1, "s3cret") },
      ["another name"] = { cfg01s3cret = section("mqtt", 0, "h") },
      ["another type"] = { mqtt = section("s3cret", 0, "h") },
    }) do
      local cfg, errors = config.load(function() return { get_all = function() return package end } end)
      t.eq({ cfg.host, #errors }, { nil, 1 }, name)
      t.ok(errors[1]:find("only one section: config mqtt 'mqtt'", 1, true) and not errors[1]:find("s3cret", 1, true), name)
    end
  end,
}
