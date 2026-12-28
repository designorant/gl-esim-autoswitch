-- files/esim_autoswitch.init: make_dirs runs here in sh against a scratch tree (the function text is cut out of
-- the init script; the paths and /var/lock are swapped for scratch ones).
-- files/esim_autoswitch_mqtt.init: start_service and service_triggers run the same way, with procd's functions, uci
-- and chown replaced by stubs that print or answer.
local sh = require("shell_fixtures").sh

-- Runs make_dirs with RUN_DIR (made first with mode run_mode, or left absent when nil), STATE_DIR absent.
-- Returns the mode strings of the run dir and the state dir.
local function run_make_dirs(run_mode)
  local script = [[
root=$(mktemp -d)
STATE_DIR=$root/state
RUN_DIR=$root/run
LOCK_DIR=$root/lock
]] .. (run_mode and ("mkdir $RUN_DIR && chmod " .. run_mode .. " $RUN_DIR\n") or "") .. [[
eval "$(sed -n '/^make_dirs() {/,/^}/p' files/esim_autoswitch.init | sed 's|/var/lock|"$LOCK_DIR"|')"
make_dirs
printf '%s %s\n' "$(ls -ld "$RUN_DIR" | cut -c1-10)" "$(ls -ld "$STATE_DIR" | cut -c1-10)"
rm -rf "$root"
]]
  return sh(script):match("(d[rwxt%-]+) (d[rwxt%-]+)")
end

-- Runs the publisher's start_service with `uci get ...enabled` answering enabled, after the shell lines in before.
-- Returns what the stubs printed, then "modes <run dir> <state dir>", then what the shell lines in after print.
local function start_publisher(enabled, before, after)
  return sh([[
root=$(mktemp -d)
LOCK_DIR=$root/lock
eval "$(sed 's|/var/lock|"$LOCK_DIR"|' files/esim_autoswitch_mqtt.init)"
STATE_DIR=$root/state
RUN_DIR=$root/run
uci() { [ "$*" = "-q get esim_autoswitch_mqtt.mqtt.enabled" ] && echo "]] .. enabled .. [["; }
chown() { [ "$*" = "root $RUN_DIR" ] && echo chown; }
logger() { echo "logger $1 $2 ${3%% of *}"; }
procd_open_instance() { echo open; }
procd_set_param() { echo "$*"; }
procd_close_instance() { echo close; }
]] .. (before or "") .. [[

start_service
echo "modes $(ls -ld "$RUN_DIR" | cut -c1-10) $(ls -ld "$STATE_DIR" | cut -c1-10)"
]] .. (after or "") .. [[

rm -rf "$root"
]])
end

local PRIVATE = "modes drwx------ drwx------\n"

return {
  ["make_dirs creates new directories with mode 700"] = function(t)
    local run, state = run_make_dirs(nil)
    t.eq(run, "drwx------")
    t.eq(state, "drwx------")
  end,

  ["make_dirs leaves the mode of an existing directory alone"] = function(t)
    local run, state = run_make_dirs("1777")
    t.eq(run, "drwxrwxrwt", "an existing run dir keeps its mode")
    t.eq(state, "drwx------", "the missing state dir is still created private")
  end,

  ["publisher: enabled 1 makes private directories, then opens one instance"] = function(t)
    t.eq(start_publisher("1"), "chown\nopen\ncommand /usr/sbin/esim-autoswitchd mqtt\nrespawn 3600 5 5\n"
      .. "stdout 1\nstderr 1\nclose\n" .. PRIVATE)
  end,

  ["publisher: any other enabled makes the directories and opens no instance"] = function(t)
    for _, enabled in ipairs({ "0", "", "yes" }) do
      t.eq(start_publisher(enabled), "chown\n" .. PRIVATE, enabled)
    end
  end,

  ["publisher: an open run dir is made private; the state dir keeps its mode"] = function(t)
    t.eq(start_publisher("0", 'mkdir -m 777 "$RUN_DIR"; mkdir -m 755 "$STATE_DIR"'),
      "chown\nmodes drwx------ drwxr-xr-x\n")
  end,

  ["publisher: a symlink in the run dir's place is removed and its target left alone"] = function(t)
    t.eq(start_publisher("0", 'mkdir -m 755 "$root/target"; ln -s "$root/target" "$RUN_DIR"',
      'ls -ld "$root/target" | cut -c1-10'), "chown\n" .. PRIVATE .. "drwxr-xr-x\n")
  end,

  ["publisher: a run dir that cannot be made private is logged and opens no instance"] = function(t)
    for step, fail in pairs({ mkdir = 'mkdir() { [ "$1" != "$RUN_DIR" ] && command mkdir "$@"; }',
      chown = "chown() { return 1; }", chmod = 'chmod() { [ "$2" != "$RUN_DIR" ] && command chmod "$@"; }' }) do
      local out = start_publisher("1", fail)
      t.ok(out:find("logger -t esim_autoswitch_mqtt " .. step .. "\n", 1, true), step .. ": " .. out)
      t.ok(not out:find("open\n", 1, true), step .. ": " .. out)
    end
  end,

  ["publisher: only its own package reloads it"] = function(t)
    t.eq(start_publisher("0", nil, 'procd_add_reload_trigger() { echo "reload on $*"; }; service_triggers'),
      "chown\n" .. PRIVATE .. "reload on esim_autoswitch_mqtt\n")
  end,
}
