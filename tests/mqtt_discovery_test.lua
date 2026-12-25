-- mqtt_discovery: the message Home Assistant builds the entities from.
local discovery = require("esim_autoswitch.mqtt_discovery")
local panel = require("esim_autoswitch.panel")
local payload = require("esim_autoswitch.mqtt_payload")
local Q = require("mqtt_fixtures")
local F = Q.F

local CFG = { device_id = "van", discovery_prefix = "ha", interval_s = 60 }
local KEYS = { [F.A] = "p_0011", [F.B] = "p_0022" }

local function build(cfg)
  return discovery.build(cfg or CFG, "1.2.3", panel.get_status((Q.router())).profiles, KEYS)
end

return {
  ["the topics, the device and one component in full"] = function(t)
    local m = build()
    t.eq(discovery.topic(CFG), "ha/device/van/config")
    t.eq(m.state_topic, "esim_autoswitch/van/state")
    t.eq(m.dev, { identifiers = { "van" }, name = "eSIM Auto Switch", sw_version = "1.2.3" })
    t.eq(m.o, { name = "gl-esim-autoswitch", sw_version = "1.2.3",
      support_url = "https://github.com/designorant/gl-esim-autoswitch" })
    t.eq(m.cmps.p_0011_used, { p = "sensor", unique_id = "van_p_0011_used",
      default_entity_id = "sensor.van_p_0011_used", name = "Alpha used", device_class = "data_size",
      unit_of_measurement = "GB", state_class = "measurement", expire_after = 180,
      value_template = "{{ value_json.p_0011_used | default(none) }}" })
    t.eq(m.cmps.signal.state_class, "measurement", "Home Assistant keeps the signal's long-term history")
    t.eq(m.cmps.roaming.default_entity_id, "binary_sensor.van_roaming")
    t.eq(m.cmps.p_0011_state.json_attributes_topic, m.state_topic)
    t.ok(m.cmps.p_0011_state.json_attributes_template:find("'profile': value_json.p_0011_profile", 1, true))
  end,

  ["every value in the state message has its component, and the other way round"] = function(t)
    local files = { [Q.C.LIVE] = Q.live(), [Q.C.EVENTS] = '{"at":1,"kind":"state","what":"fresh"}\n' }
    local state = payload.build(panel.get_status((Q.router(files))), KEYS, "a switch")
    local cmps = build().cmps
    for field in pairs(state) do
      t.ok(cmps[field] or field:find("_profile$"), field .. " has no component")
    end
    for id in pairs(cmps) do
      t.ok(state[id] ~= nil, id .. " is never sent")
    end
  end,

  ["limits, percents and the reset only for a profile that has them"] = function(t)
    local cmps = build().cmps
    for _, f in ipairs({ "limit", "roaming_limit", "used_percent", "roaming_percent", "next_reset" }) do
      t.ok(cmps["p_0011_" .. f], f)
      t.eq(cmps["p_0022_" .. f], nil, f)
    end
  end,

  ["entities expire after three missed messages, never under 180 s"] = function(t)
    t.eq(build({ device_id = "van", discovery_prefix = "ha", interval_s = 600 }).cmps.signal.expire_after, 1800)
  end,

  ["a component that is gone becomes a stub; the message itself is not changed"] = function(t)
    local m = build()
    local out = discovery.with_removed(m, { p_0099_used = "sensor", roaming = "binary_sensor" })
    t.eq(out.cmps.p_0099_used, { p = "sensor" })
    t.eq(out.cmps.roaming, m.cmps.roaming)
    t.eq(m.cmps.p_0099_used, nil)
    t.eq(discovery.platforms(m).roaming, "binary_sensor")
  end,
}
