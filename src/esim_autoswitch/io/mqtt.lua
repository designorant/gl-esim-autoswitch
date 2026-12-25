-- Sends one MQTT message with mosquitto_pub (packages mosquitto-client-ssl, mosquitto-client-nossl).
-- M.new({run (exec.run), write_file, mtime}) -> {send}
--   send(cfg, topic, payload, {retain, qos}) -> true | false, err. payload nil: an empty message (with retain it
--     deletes the retained one). cfg: a valid mqtt_config result.
-- The login reaches mosquitto_pub only through its options file: $XDG_CONFIG_HOME/mosquitto_pub, one "-option value"
-- per line, the value being the rest of the line after one space (client_shared.c, 2.0.15; `-o <file>` needs 2.1).
-- The file is rewritten before every send, and emptied without a username, so an old login never reaches another
-- broker. It is never in an argument list, an error or a log line.
-- DIR must exist: the init script makes it, root's own and 0700. Without it, or when a file cannot be written,
-- nothing is sent.

local shquote = require("esim_autoswitch.io.exec").shquote

local M = {}

M.DIR = "/tmp/esim_autoswitch_mqtt"
M.LOGIN = M.DIR .. "/mosquitto_pub"
M.PAYLOAD = M.DIR .. "/payload"
M.TIMEOUT_S = 10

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

function M.new(deps)
  local obj = {}

  function obj.send(cfg, topic, payload, opts)
    if deps.mtime == nil or deps.mtime(M.DIR) == nil then
      return false, M.DIR .. " is missing: /etc/init.d/esim_autoswitch_mqtt makes it"
    end
    local ok, err = deps.write_file(M.LOGIN, M.login_text(cfg))
    if not ok then
      return false, "cannot write " .. M.LOGIN .. ": " .. tostring(err)
    end
    if payload ~= nil then
      ok, err = deps.write_file(M.PAYLOAD, payload)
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

  return obj
end

return M
