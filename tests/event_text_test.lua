-- event_text: every event kind the daemon logs reads as plain words, with names, and never shows a full ICCID.
local et = require("esim_autoswitch.event_text")
local F = require("io_fixtures")

local NAMES = { [F.A] = "Alpha", [F.B] = "Beta" }
local function name_of(iccid)
  return NAMES[iccid] or ("..." .. iccid:sub(-4))
end
local function text(e)
  return et.text(e, name_of)
end

return {
  ["switch events, with every reason and outage cause"] = function(t)
    local function start(reason, cause)
      return text({ kind = "switch_start", from = F.A, to = F.B, reason = reason, cause = cause })
    end
    t.eq(start("total"), "Switching from Alpha to Beta: its data limit is reached.")
    t.eq(start("roaming"), "Switching from Alpha to Beta: its roaming cap is reached.")
    t.eq(start("disabled"), "Switching from Alpha to Beta: it is disabled in the settings.")
    t.eq(start("absent"), "Switching from Alpha to Beta: it is no longer on the card.")
    t.eq(start("class"), "Switching from Alpha to Beta: the card reports no usable class for it.")
    t.eq(start("save_roaming"), "Switching from Alpha to Beta: the rest of its data is kept for roaming.")
    t.eq(start("outage", "no_registration"), "Switching from Alpha to Beta: no service: not connected to a mobile network.")
    t.eq(start("outage", "no_address"), "Switching from Alpha to Beta: no service: no IP address.")
    t.eq(start("outage", "no_data"), "Switching from Alpha to Beta: no service: no data gets through.")
    t.eq(text({ kind = "switch_done", from = F.A, to = F.B, seconds = 41 }), "Switched from Alpha to Beta in 41 s.")
    t.eq(text({ kind = "switch_failed", from = F.A, to = F.B, reason = "fail", seconds = 3 }),
      "Switch from Alpha to Beta failed: the eSIM service reported an error. Beta waits out a cooldown.")
    t.eq(text({ kind = "switch_failed", from = F.A, to = F.B, reason = "timeout", seconds = 180 }),
      "Switch from Alpha to Beta failed: it was not active after 180 s. Beta waits out a cooldown.")
    t.eq(text({ kind = "switch_abandoned", from = F.A, to = F.B }),
      "A switch from Alpha to Beta was dropped after a restart.")
    t.eq(text({ kind = "adopted", from = F.A, to = F.B }), "Beta was made active outside this service (it was Alpha).")
    t.eq(text({ kind = "dry_run", iccid = F.B }), "Dry run: would switch to Beta.")
  end,

  ["usage events: reset, both adjust forms, outage"] = function(t)
    t.eq(text({ kind = "reset", iccid = F.A, periods = 1, next_reset = "2027-03-01" }),
      "Alpha: usage reset to zero. Next reset 2027-03-01.")
    t.eq(text({ kind = "reset", iccid = F.A, periods = 1 }), "Alpha: usage reset to zero. No further reset.")
    t.eq(text({ kind = "adjust", id = "x", iccid = F.A, total = 1234567, roaming = 0 }),
      "Alpha: usage set to 0.001 GB, 0.000 GB of it while roaming.")
    t.eq(text({ kind = "adjust", error = "invalid" }), "A usage correction was not valid and was ignored.")
    t.eq(text({ kind = "outage", iccid = F.A, since = 1, cause = "no_data" }), "Alpha lost service: no data gets through.")
  end,

  ["every alert has its own sentence"] = function(t)
    for _, name in ipairs({ "exhausted", "fuse", "stock_cap", "unmanaged", "no_interface", "roaming_spent" }) do
      local s = text({ kind = "alert", alert = name })
      t.eq(s, et.ALERTS[name], name)
      t.ok(s:find("^%u") and s:find("%.$"), s)
    end
  end,

  ["errors from every source, config problems and a fresh start"] = function(t)
    local whats = { config = "reading the settings file", save = "saving usage to flash",
      live = "saving the live copy", action = "carrying out an action", tick = "during a check" }
    for what, words in pairs(whats) do
      t.eq(text({ kind = "error", what = what, message = "boom" }), "Problem " .. words .. ": boom")
    end
    t.eq(text({ kind = "config", error = "profile 4.next_reset: 'x' is not a valid YYYY-MM-DD date; resets disabled" }),
      "Settings problem: profile 4.next_reset: 'x' is not a valid YYYY-MM-DD date; resets disabled")
    t.eq(text({ kind = "state", what = "fresh" }), "Started counting with no saved usage.")
    t.eq(text({ kind = "mystery" }), "mystery event")
  end,

  ["no full ICCID: names fall back to the last 4 digits, messages are masked"] = function(t)
    t.eq(et.text({ kind = "switch_done", from = F.C, to = F.D, seconds = 1 }), "Switched from ...0033 to ...0044 in 1 s.")
    t.eq(text({ kind = "error", what = "save", message = "path " .. F.C }), "Problem saving usage to flash: path ...0033")
    t.eq(text({ kind = "switch_done", seconds = 1 }), "Switched from an unknown profile to an unknown profile in 1 s.")
  end,

  ["the setup-profile events read from their real cause and minutes"] = function(t)
    t.eq(text({ kind = "seed_active", iccid = F.SEED, label = "Data used up" }),
      "The card is on its Seed Profile (Data used up). No data plan is active.")
    t.eq(text({ kind = "seed_active", iccid = F.SEED }), "The card is on its Seed Profile (...0000). No data plan is active.")
    t.eq(text({ kind = "switch_start", from = F.SEED, to = F.A, reason = "seed", minutes = 15 }),
      "Seed Profile had no mobile connection for 15 minutes: switching to Alpha.")
    t.eq(text({ kind = "alert", alert = "seed_stuck" }), "The card went back to its Seed Profile after a recovery "
      .. "attempt. Automatic recovery is stopped until you rearm it.")
    t.eq(text({ kind = "rearm" }), "Seed Profile recovery rearmed.")
    t.eq(text({ kind = "rearm", refused = "switch" }),
      "Seed Profile recovery was not rearmed: a switch was in progress.")
    t.eq(text({ kind = "rearm", refused = "attempt" }),
      "Seed Profile recovery was not rearmed: it was for an earlier recovery attempt.")
    t.eq(text({ kind = "rearm", refused = "invalid" }),
      "Seed Profile recovery was not rearmed: the request file could not be read.")
    t.eq(text({ kind = "seed_cancel", iccid = F.A }),
      "Seed Profile recovery was turned off before the switch to Alpha: not switched.")
  end,

  ["a cancelled switch names why: target no longer eligible, settings unreadable"] = function(t)
    t.eq(text({ kind = "seed_cancel", iccid = F.A, reason = "off" }),
      "Seed Profile recovery was turned off before the switch to Alpha: not switched.")
    t.eq(text({ kind = "seed_cancel", iccid = F.A, reason = "target" }),
      "Seed Profile recovery did not switch to Alpha: it is no longer an eligible plan in the settings.")
    t.eq(text({ kind = "switch_cancel", iccid = F.A, reason = "target" }),
      "Did not switch to Alpha: it is no longer an eligible plan in the settings.")
    t.eq(text({ kind = "switch_cancel", iccid = F.A, reason = "unreadable" }),
      "Did not switch to Alpha: the settings could not be read.")
  end,

  ["the dispatch protocol's reasons and the undone switch read in plain words"] = function(t)
    t.eq(text({ kind = "switch_cancel", iccid = F.A, reason = "off" }),
      "Did not switch to Alpha: switching was turned off.")
    t.eq(text({ kind = "switch_cancel", iccid = F.A, reason = "source" }),
      "Did not switch to Alpha: the active profile's settings changed.")
    t.eq(text({ kind = "switch_cancel", iccid = F.A, reason = "saving" }),
      "Did not switch to Alpha: the settings no longer call for it to save roaming data.")
    t.eq(text({ kind = "seed_cancel", iccid = F.A, reason = "save" }),
      "Seed Profile recovery did not switch to Alpha: the attempt could not be saved.")
    t.eq(text({ kind = "switch_unsent", from = F.B, to = F.A }),
      "A switch from Beta to Alpha was prepared but not confirmed sent: it was undone after a restart.")
  end,
}
