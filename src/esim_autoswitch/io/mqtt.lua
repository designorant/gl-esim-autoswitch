-- Sends one MQTT message with mosquitto_pub (packages mosquitto-client-ssl, mosquitto-client-nossl).
-- M.new({run (exec.run), write_private, lstat, read_strict, list (io/nixfile.lua)}) -> {send, sending}
--   send(cfg, topic, payload, {retain, qos}) -> true | false, err. payload nil: an empty message (with retain it
--     deletes the retained one). cfg: a valid mqtt_config result.
--   sending() -> true[, why] | false | nil, err   whether a sender of ours still runs, also one whose publisher was
--     stopped: a process with PAYLOAD in its command line (/proc/<pid>/cmdline). send's own shell and `timeout` count,
--     so none is missed between two of them. true, why: none was found, but a process that still runs did not let its
--     command line be read. One that exited meanwhile, and an empty command line (a kernel thread, a zombie), is no
--     sender. nil: /proc cannot be listed.
-- The login reaches mosquitto_pub only through its options file: $XDG_CONFIG_HOME/mosquitto_pub, one "-option value"
-- per line, the value being the rest of the line after one space (client_shared.c, 2.0.15; `-o <file>` needs 2.1).
-- The file is rewritten before every send, and emptied without a username, so an old login never reaches another
-- broker. It is never in an argument list, an error or a log line.
-- DIR must be a real directory, root's own and closed to group and others: the init script makes it so. Otherwise, or
-- when a file cannot be written, nothing is sent. Both files are created 0600 (write_private).

local shquote = require("esim_autoswitch.io.exec").shquote

local M = {}

M.DIR = "/tmp/esim_autoswitch_mqtt"
M.LOGIN = M.DIR .. "/mosquitto_pub"
M.PAYLOAD = M.DIR .. "/payload"
M.TIMEOUT_S = 10
local ENOENT = 2

function M.login_text(cfg)
  if cfg.username == nil then
    return ""
  end
  return "-u " .. cfg.username .. "\n" .. (cfg.password and ("-P " .. cfg.password .. "\n") or "")
end

function M.command(cfg, topic, empty, opts)
  return "XDG_CONFIG_HOME=" .. shquote(M.DIR) .. " mosquitto_pub -h " .. shquote(cfg.host)
    .. " -p " .. shquote(string.format("%.0f", cfg.port)) .. " -i " .. shquote(cfg.device_id)
    .. " -t " .. shquote(topic) .. (opts.retain and " -r" or "") .. " -q " .. (opts.qos == 1 and "1" or "0")
    .. (empty and " -n" or (" -f " .. shquote(M.PAYLOAD)))
end

local function failure(rc)
  if rc == 127 then
    return "mosquitto_pub is not installed (package mosquitto-client-ssl or mosquitto-client-nossl)"
  elseif rc == nil or rc == 137 then
    return "mosquitto_pub did not finish within " .. M.TIMEOUT_S .. " s"
  end
  return string.format("mosquitto_pub failed (exit %.0f): check the broker address and the login", rc)
end

-- What is wrong with DIR (st: its lstat, or nil), or nil.
local function dir_fault(st)
  if st == nil then
    return "is missing"
  elseif st.type ~= "dir" then
    return st.type == "lnk" and "is a symlink" or "is not a directory"
  elseif st.uid ~= 0 then
    return "is not owned by root"
  elseif type(st.modestr) ~= "string" or st.modestr:sub(4) ~= "------" then
    return "is open to group or others"
  end
  return nil
end

function M.new(deps)
  local obj = {}

  function obj.send(cfg, topic, payload, opts)
    local fault = dir_fault(deps.lstat(M.DIR))
    if fault then
      return false, M.DIR .. " " .. fault .. ": /etc/init.d/esim_autoswitch_mqtt makes it, private to root"
    end
    local ok, err = deps.write_private(M.LOGIN, M.login_text(cfg))
    if not ok then
      return false, "cannot write " .. M.LOGIN .. ": " .. tostring(err)
    end
    if payload ~= nil then
      ok, err = deps.write_private(M.PAYLOAD, payload)
      if not ok then
        return false, "cannot write " .. M.PAYLOAD .. ": " .. tostring(err)
      end
    end
    local r = deps.run(M.command(cfg, topic, payload == nil, opts or {}), M.TIMEOUT_S)
    if r.rc ~= 0 then
      return false, failure(r.rc)
    end
    return true
  end

  function obj.sending()
    local names, err = deps.list("/proc")
    if names == nil then
      return nil, err
    end
    local unread
    for _, name in ipairs(names) do
      if name:match("^%d+$") then
        local dir = "/proc/" .. name
        local cmdline = deps.read_strict(dir .. "/cmdline")
        if cmdline == nil then
          local st, code = deps.lstat(dir)
          if st or code ~= ENOENT then
            unread = dir .. "/cmdline"
          end
        elseif cmdline:find(M.PAYLOAD, 1, true) then
          return true
        end
      end
    end
    if unread then
      return true, "cannot read " .. unread
    end
    return false
  end

  return obj
end

return M
