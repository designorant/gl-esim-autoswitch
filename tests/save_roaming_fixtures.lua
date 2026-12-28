-- Builders shared by the save_roaming engine suites: 50 GB plans with 30 GB of it for roaming, and a simulator whose
-- card follows the enables. Not a suite itself (the runner loads tests/*_test.lua only).
local F = require("engine_fixtures")
local A, B, C, D, S, GB = F.A, F.B, F.C, F.D, F.S, F.GB

local W = {}

W.OUT = { reg = "none", has_ip = false, has_ip4 = false }
W.HOUR = 3600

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

-- One tick. o as F.step's; w.at (iccid -> obs overrides) applies while that profile is active.
function W.step(w, o)
  o = o or {}
  local rows = { F.row(S, 1), F.row(A), F.row(B), F.row(C), F.row(D) }
  local obs = W.join({ esim = F.esim(w.card, rows) }, (w.at or {})[w.card] or {}, o.obs or {})
  local actions = F.step(w, W.join(o, { obs = obs }))
  w.card = F.enables(actions)[1] or w.card
  return actions
end

-- Ticks for `seconds`; returns the profiles enabled, in order.
function W.run(w, seconds, o)
  local out = {}
  for _ = 1, math.ceil(seconds / 30) do
    for _, iccid in ipairs(F.enables(W.step(w, o))) do
      out[#out + 1] = iccid
    end
  end
  return out
end

return W
