-- io/mqtt: the login reaches mosquitto_pub through its options file only, and every failure sends nothing.
local mqtt = require("esim_autoswitch.io.mqtt")
local exec = require("esim_autoswitch.io.exec")
local Q = require("mqtt_fixtures")
local F = Q.F

local function cfg(over)
  local c = { host = "broker.lan", port = 1883, device_id = "van", interval_s = 60, discovery_prefix = "ha" }
  for k, v in pairs(over or {}) do
    c[k] = v
  end
  return c
end

local function adapter(o)
  o = o or {}
  local fs = F.fs({}, {})
  local run, calls = F.runner({ { "mosquitto_pub", { rc = o.rc or 0, out = "" } } })
  local function write(path, data)
    if o.fail == path then
      return false, "No space left on device"
    end
    return fs.write_private(path, data)
  end
  local function lstat(path)
    return path == mqtt.DIR and not o.no_dir and (o.dir or Q.DIR) or nil
  end
  return mqtt.new({ run = run, write_private = write, lstat = lstat, read_strict = fs.read_file, list = function()
    return o.pids, "cannot list /proc"
  end }), fs, calls
end

return {
  ["the command: every value quoted, retain, QoS, a 10 s limit"] = function(t)
    local a, fs, calls = adapter()
    t.eq({ a.send(cfg(), "x/state", "{}", { qos = 0 }) }, { true })
    t.eq(calls[1], { timeout = 10, cmd = "XDG_CONFIG_HOME='/tmp/esim_autoswitch_mqtt' mosquitto_pub -h 'broker.lan' "
      .. "-p '1883' -i 'van' -t 'x/state' -q 0 -f '/tmp/esim_autoswitch_mqtt/payload'" })
    t.eq(fs.files[mqtt.PAYLOAD], "{}")
    a.send(cfg(), "x/config", nil, { retain = true, qos = 1 })
    t.ok(calls[2].cmd:find(" -t 'x/config' -r -q 1 -n", 1, true), calls[2].cmd)
  end,

  ["awkward passwords arrive whole, and only in the options file"] = function(t)
    for _, pw in ipairs({ "s3cret", "  s3cret two  spaces ", "#s3cret#", "$HOME s3cret `id`", "s3cret'\"\\n\\",
      "-s3cret" }) do
      local a, fs, calls = adapter({ rc = 5 })
      local ok, err = a.send(cfg({ username = "home assistant", password = pw }), "x/state", "{}", {})
      t.eq(ok, false)
      t.eq(Q.parse_login(fs.files[mqtt.LOGIN]), { ["-u"] = "home assistant", ["-P"] = pw })
      local shown = calls[1].cmd .. exec.command_line(calls[1].cmd, 10) .. err .. fs.files[mqtt.PAYLOAD]
      t.ok(not shown:find("s3cret", 1, true), shown)
    end
  end,

  ["without a username the old login is gone before anything is sent"] = function(t)
    local a, fs = adapter()
    a.send(cfg({ username = "u", password = "s3cret" }), "x/state", "{}", {})
    a.send(cfg({ host = "other.lan" }), "x/state", "{}", {})
    t.eq(fs.files[mqtt.LOGIN], "")
  end,

  ["no directory, no login file or no payload file: nothing is sent"] = function(t)
    for _, o in ipairs({ { no_dir = true }, { fail = mqtt.LOGIN }, { fail = mqtt.PAYLOAD } }) do
      local a, fs, calls = adapter(o)
      local ok, err = a.send(cfg({ username = "u", password = "s3cret" }), "x/state", "{}", {})
      t.eq({ ok, #calls }, { false, 0 })
      t.ok(not err:find("s3cret", 1, true), err)
      if o.no_dir then
        t.eq(fs.log, {}, "nothing written outside the directory")
      end
    end
  end,

  ["a directory that is not root's own and private gets no file and no message"] = function(t)
    for fault, over in pairs({ ["is a symlink"] = { type = "lnk" }, ["is not a directory"] = { type = "reg" },
      ["is not owned by root"] = { uid = 1000 }, ["is open to group or others"] = { modestr = "rwx--x---" } }) do
      local dir = { type = over.type or "dir", uid = over.uid or 0, modestr = over.modestr or "rwx------" }
      local a, fs, calls = adapter({ dir = dir })
      local ok, err = a.send(cfg({ username = "u", password = "s3cret" }), "x/state", "{}", {})
      t.eq({ ok, #calls, fs.log }, { false, 0, {} }, fault)
      t.ok(err:find(fault, 1, true) and err:find("/etc/init.d/esim_autoswitch_mqtt", 1, true), err)
    end
    for _, modestr in ipairs({ "rwxr-xr-x", "rwx-----x", "rwx-----T" }) do
      t.eq(adapter({ dir = { type = "dir", uid = 0, modestr = modestr } }).send(cfg(), "x", "{}", {}), false, modestr)
    end
  end,

  ["sending: only a process with our payload path in its command line; nil when /proc cannot be read"] = function(t)
    local a, fs = adapter({ pids = { "1", "20", "300", "uptime" } })
    fs.files["/proc/1/cmdline"], fs.files["/proc/20/cmdline"] = "/sbin/procd\0", ""
    fs.files["/proc/300/cmdline"] = "mosquitto_pub\0-f\0/tmp/other/payload\0"
    t.eq(a.sending(), false)
    fs.files["/proc/300/cmdline"] = "mosquitto_pub\0-f\0" .. mqtt.PAYLOAD .. "\0"
    t.eq(a.sending(), true)
    t.eq({ adapter().sending() }, { nil, "cannot list /proc" })
  end,

  ["a missing mosquitto_pub names the package; a timeout says so"] = function(t)
    local _, err = adapter({ rc = 127 }).send(cfg(), "x", "{}", {})
    t.ok(err:find("mosquitto-client-ssl", 1, true), err)
    _, err = adapter({ rc = 137 }).send(cfg(), "x", "{}", {})
    t.ok(err:find("10 s", 1, true), err)
  end,
}
