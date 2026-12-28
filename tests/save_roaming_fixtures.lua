-- Builders shared by the save_roaming engine suites: 50 GB plans with 30 GB of it for roaming, and a simulator whose
-- card follows the enables. Not a suite itself (the runner loads tests/*_test.lua only).
local F = require("engine_fixtures")
local daemon = require("esim_autoswitch.daemon")
local A, B, C, D, S, GB = F.A, F.B, F.C, F.D, F.S, F.GB

local W = {}

W.OUT = { reg = "none", has_ip = false, has_ip4 = false }
W.HOUR = 3600
W.E = "89000000000000000055" -- a fifth profile

-- The tables joined, later ones winning; unlike F.merge it keeps F.NONE for the fixture it is passed to.
function W.join(...)
  local out = {}
  for _, t in ipairs({ ... }) do
    for k, v in pairs(t) do
      out[k] = v
    end
  end
  return out
end

function W.plan(iccid, over)
  return F.prof(iccid, W.join({ total_bytes = 50 * GB, roaming_bytes = 30 * GB }, over or {}))
end

function W.used(total, roaming, over)
  return F.merge({ total = total * GB, roaming = (roaming or 0) * GB }, over)
end

-- A simulator whose card follows the enables. usage: iccid -> state entry; o: {profiles, cfg, state}.
function W.world(usage, o)
  o = o or {}
  local profiles = o.profiles or { W.plan(A), W.plan(B), W.plan(C), W.plan(D) }
  local cfg = F.cfg(W.join({ save_roaming = true, profiles = profiles }, o.cfg or {}))
  local w = F.sim(cfg, F.state(W.join({ profiles = usage }, o.state or {})))
  w.card = o.card or A
  return w
end

-- One tick of w.dt seconds (default 30). o as F.step's; w.at (iccid -> obs overrides) applies while that profile is
-- active. w.fails (iccid -> list): how the first enables of a profile fail, one entry each: "fail" (the enable says
-- so), "timeout" (no answer) or "restart" (the daemon restarts and finds the card where it was).
function W.step(w, o)
  o = o or {}
  local rows = { F.row(S, 1), F.row(A), F.row(B), F.row(C), F.row(D), F.row(W.E) }
  local obs = W.join({ esim = F.esim(w.card, rows), enable_result = w.result }, (w.at or {})[w.card] or {}, o.obs or {})
  w.result = nil
  local actions = F.step(w, W.join({ dt = w.dt }, o, { obs = obs }))
  local to = F.enables(actions)[1]
  local fails = to and (w.fails or {})[to]
  local how = fails and table.remove(fails, 1)
  if how == "restart" then
    w.state = daemon.restarted(w.state)
  elseif how == "fail" then
    w.result = "fail"
  elseif how == nil then
    w.card = to or w.card
  end
  return actions
end

-- Ticks for `seconds`; returns the profiles enabled, in order.
function W.run(w, seconds, o)
  local out = {}
  for _ = 1, math.ceil(seconds / (w.dt or 30)) do
    for _, iccid in ipairs(F.enables(W.step(w, o))) do
      out[#out + 1] = iccid
    end
  end
  return out
end

return W
