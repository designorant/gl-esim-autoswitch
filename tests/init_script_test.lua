-- files/esim_autoswitch.init: make_dirs runs here in sh against a scratch tree (the function text is cut out of
-- the init script; the paths and /var/lock are swapped for scratch ones).

local function sh(cmd)
  local f = io.popen(cmd .. " 2>&1")
  local out = f:read("*a")
  f:close()
  return out
end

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
  local out = sh("sh -c '" .. script:gsub("'", "'\\''") .. "'")
  return out:match("(d[rwxt%-]+) (d[rwxt%-]+)")
end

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
}
