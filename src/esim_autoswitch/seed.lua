-- The setup-profile (seed) recovery rule. Pure: reads its arguments, changes only the tick context.
-- dead(obs) -> true | false | nil: whether the active profile has no bearer at all. true: registration is a known
--   "not registered" value (modem.parse_reg "none"), or it is registered and the interface has neither an IPv4 nor
--   a global IPv6 address. false: registered with an address. nil: unknown. A failed data probe (data_ok) never
--   counts: a provisioning APN may drop pings while a download runs.

local M = {}

function M.dead(obs)
  if type(obs) ~= "table" then
    return nil
  end
  if obs.reg == "none" then
    return true
  end
  if obs.reg ~= "home" and obs.reg ~= "roaming" then
    return nil
  end
  if obs.has_ip4 == true or obs.has_ip6 == true then
    return false
  end
  if obs.has_ip4 == false and obs.has_ip6 == false then
    return true
  end
  return nil
end

return M
