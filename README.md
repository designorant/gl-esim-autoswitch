# gl-esim-autoswitch

Usage-based eSIM profile switching for GL.iNet cellular routers.

GL.iNet's stock firmware switches between SIM slots when a data cap is hit. It
does not switch between eSIM profiles on one physical eSIM card. This project
adds that: a total limit per profile, a roaming cap inside it, a reset date per
profile, and a page in the admin UI.

**Status: the daemon and the admin page are built and installed on a GL-X3000 with firmware 4.8.5.**
The unit tests pass on that router's Lua 5.1.5, and a limit-triggered switch completed on it. This is a community project and is not affiliated with GL.iNet.

## Requirements

- **A SIMPoYo eSIM Physical Card.** This is the removable card that stores eSIM profiles:
  [product page](https://www.gl-inet.com/en-gb/products/simpoyo-esim-physical-card).
  Do not confuse it with the standard SIMPoYo SIM Card, which is an ordinary data SIM and cannot hold eSIM
  profiles. The names are close and the wrong one is easy to buy.
- **A GL.iNet cellular router that supports the card.** GL.iNet lists the supported models on its
  [eSIM Management](https://docs.gl-inet.com/router/en/4/interface_guide/esim_management/) page. In December 2026
  that list was GL-X3000 (Spitz AX), GL-XE3000 (Puli AX), GL-X2000 (Spitz Plus) and GL-E750V2 (Mudi V2), plus some
  older models depending on their modem. [Compatibility](#compatibility) says which of them this project was run
  on. The GL-E5800 (Mudi 7) has a built-in eSIM and treats the card as a regular
  SIM.
- **The card set up and its profiles installed**, following GL.iNet's tutorial:
  [Use eSIM Physical Card with GL.iNet routers](https://docs.gl-inet.com/router/en/4/tutorials/how_to_use_esim_physical_card_with_glinet_routers/).
  This project switches between profiles that are already on the card. It does not buy or install them.
- **SSH access to the router**, with key access as root, to install. Your computer needs `sh`, `tar` and `ssh`.
- **Stock firmware.** The daemon uses the firmware's own Lua 5.1 with `cjson`, `uci` and `nixio`, BusyBox `timeout`,
  and `curl`. Firmware 4.8.5 has all of them.

Only the GL-X3000 on firmware 4.8.5 has been tested. Other supported models may differ in modem and interface
names.

## Screenshots

![The eSIM Auto Switch page in the GL.iNet admin panel](docs/admin-page.png)

<p>
  <img src="docs/admin-edit.png" alt="The Edit dialog for one profile" width="560">
</p>

## Features

- Usage counted per eSIM profile (by ICCID), in total and while roaming.
- A total limit, a roaming cap inside it, and a reset date for each profile.
  Resets repeat monthly or every 30 days.
- Automatic switch to the next profile in order when a limit is reached, or
  after a set time without service.
- Roaming detected from the modem's registration state and serving network,
  with a manual override.
- A native admin page, Applications > eSIM Auto Switch, next to eSIM Management.
  Every change applies at once (firmware 4.8.5 only; see [Admin page](#admin-page)).
- The last signal seen on each profile, read when the profile becomes active.
- The card's Seed Profile is recognised and left alone unless you add it to the list
  (see [The Seed Profile](#the-seed-profile)).

## Compatibility

| Model | Firmware | Status | Notes |
|---|---|---|---|
| GL-X3000 (Spitz AX) | 4.8.5 | Tested | Installed and run on the router; see [Switch test](#switch-test) |
| GL-X3000 (Spitz AX) | other 4.8.x | Should work | Same release line, not tested |
| GL-XE3000 (Puli AX) | 4.8.x | Should work | Same firmware line and base system as the GL-X3000, not tested |
| GL-X2000, GL-X300B, GL-XE300, GL-X750, GL-E750V2 | 4.3 to 4.7 | Unknown | Different modem and base system |
| GL-E5800 (Mudi 7) | any | Not supported | Built-in eSIM; it treats the card as a regular SIM |
| Any model | 4.10 or later | Unknown | GL.iNet moved eSIM management in 4.10; not tested |

Legend: "Tested" means it was run on the device. "Should work" means the same firmware line, not confirmed. "Unknown" means nobody has tried it.

If you run it on another model or firmware, please open an issue with the result.

## Install

```sh
scripts/install.sh root@<router>
```

The script copies the files over one SSH session, enables and starts the
service, and prints `esim-autoswitchd status`. On an upgrade it unpacks the new
modules beside the old ones (`/usr/lib/lua/esim_autoswitch.new`) and checks
them before it stops the service and swaps them in. If anything fails before
the swap, the old installation keeps running untouched. The swap moves the
modules, the launcher, the init script and the admin page files aside together and keeps those old copies until
the new service has started, `/etc/init.d/esim_autoswitch running` holds for 3 checks in a row (within 10 s)
and `esim-autoswitchd status` answers. Only then
is the service enabled and are the old copies removed. If any step fails, every old item is put back, the old
service restarts if it ran, and the script exits non-zero. The router side is `scripts/install-remote.sh`.
`scripts/install.sh --dry-run root@<router>` prints what it would install and connects to nothing. `--no-ui`
installs the daemon without the admin page; admin page files already on the router stay as they are.

It installs:

| Path | What |
| --- | --- |
| `/usr/lib/lua/esim_autoswitch/` | The Lua modules |
| `/usr/sbin/esim-autoswitchd` | The daemon and its commands |
| `/etc/init.d/esim_autoswitch` | The procd service |
| `/etc/config/esim_autoswitch` | The config, only when it does not exist |
| `/lib/upgrade/keep.d/esim_autoswitch` | The firmware upgrade keep list: every path below, the state directory and the enable link |
| `/usr/lib/oui-httpd/rpc/esim_autoswitch` | The admin page's backend (skipped with `--no-ui`) |
| `/www/views/gl-sdk4-ui-esim_autoswitch.common.js.gz` | The admin page (skipped with `--no-ui`) |
| `/usr/share/oui/menu.d/esim_autoswitch.json` | Its menu entry (skipped with `--no-ui`) |
| `/www/i18n/gl-sdk4-ui-esim_autoswitch.en.json` | Its English text (skipped with `--no-ui`) |

The keep list has not been tested across a real firmware upgrade.

The default config has `option enabled '0'`: the daemon counts usage but never
switches. To set it up:

1. On the router, run `esim-autoswitchd discover`. It prints a `config profile`
   section for each profile on the card. The output holds full ICCIDs: keep it
   private.
2. Paste the sections into `/etc/config/esim_autoswitch` in priority order and
   fill in the limits and reset dates.
3. Set `option enabled '1'` in the `main` section.

The daemon rereads the config within one tick of a change, and every 10 ticks
in any case. No restart is needed. If the config cannot be read (a syntax
error, no `main` section), the daemon keeps the config it has and logs one
`error` event; with no config at all it runs on the defaults with switching off.

## Configuration

`/etc/config/esim_autoswitch` has one `main` section and one `profile` section
per eSIM profile. A bad value falls back to its default, and the daemon logs
the error when the file changes (see `esim-autoswitchd log`). UCI does not
store an empty option, so an option set to `''` reads as its default.

`main` options:

| Option | Default | Meaning |
| --- | --- | --- |
| `enabled` | `1` (`0` in the shipped file) | `1` switches profiles. `0` counts usage only. |
| `tick_s` | `30` | Seconds between ticks, 10-300. |
| `margin_pct` | `5` | Switch this many percent before a limit or cap, 0-50. |
| `outage_minutes` | `10` | Minutes without service before failing over. `0` turns failover off. |
| `leave_seed` | `0` | `1` lets the daemon leave the card's Seed Profile, when it is not in the config, after `outage_minutes` (10 when `0`) with no mobile connection: once, until you rearm it. Off by default: the daemon cannot know whether you are installing a profile over Wi-Fi while the Seed Profile has no mobile connection. Turn it on if the router must recover unattended. See [The Seed Profile](#the-seed-profile). |
| `probe` | `1` | `1` pings out of the cellular interface each tick to check that data passes. `0` turns the probe off. |
| `probe_hosts` | `8.8.8.8 9.9.9.9` | The hosts the probe pings in turn: 1 to 3 IPv4 addresses, separated by spaces. A bad list falls back to the default. |
| `cooldown_minutes` | `60` | Minutes a profile is skipped after an outage or a failed switch to it, 1-1440. |
| `switch_timeout_s` | `180` | Seconds a switch may take before it counts as failed, 30-900. |
| `max_switches_per_hour` | `6` | Most switches in any hour, 1-60. |
| `flush_minutes` | `10` | Save usage to flash at least this often, 1-1440 minutes. |
| `flush_mb` | `50` | Also save after this many MB of new traffic. `0` turns this off. |
| `location` | `auto` | `auto` detects roaming. `home` or `roaming` forces it. |
| `ifname` | `rmnet_mhi0` | The cellular interface whose byte counters are read. |
| `slot` | `1` | The SIM slot that holds the eSIM, for the stock cap check. |
| `bus` | `0001:01:00.0` | The modem bus, as `gl_modem -B` takes it. |
| `stock_section` | `modem_0001_traffic_limit` | The `glmodem` section of the stock data cap. |
| `clock_flag` | `/tmp/modem-ntp-valid` | A file that exists once the clock is set. Resets wait for it. `none` turns the check off. |
| `state_dir` | `/etc/esim_autoswitch` | Saved state, event log, `adjust.json` and `rearm.json`, on flash. |
| `run_dir` | `/tmp/esim_autoswitch` | Live state and the stop file, in RAM. |

If you change `state_dir` or `run_dir`, change the same paths in
`/etc/init.d/esim_autoswitch`.

`profile` options:

| Option | Default | Meaning |
| --- | --- | --- |
| `iccid` | required | The profile's ICCID, 18-22 digits. A profile with a bad or repeated ICCID is dropped. |
| `name` | the ICCID | A label for `status`. |
| `enabled` | `1` | `0` keeps the profile out of switching. Its usage is still counted. |
| `total_gb` | empty | Total limit in GB (10^9 bytes). Empty means no limit. A bad value disables the profile. |
| `roaming_gb` | empty | Roaming cap in GB, inside the total limit. Empty means no separate cap. Above `total_gb` it is cut to `total_gb`. |
| `home_mcc` | empty | The profile's home country code (3 digits), for roaming detection. Optional: the daemon learns it the first time the profile is active. Set it only to override the learned value. |
| `next_reset` | empty | The next reset date, `YYYY-MM-DD`, at local midnight. Empty means no reset. |
| `repeat` | `none` | `monthly`, `30d` or `none`. |

## How it decides

The daemon runs one tick every `tick_s` seconds.

- **The card is the truth.** Each tick reads the active profile from the eSIM
  service. A profile you switch to by hand, in the stock UI or anywhere else,
  is the active profile from then on.
- **Counting.** The daemon reads the cellular interface's byte counters and
  books each tick's bytes to the profile that was active at the previous tick.
  Bytes count as roaming when the profile was roaming at the start of the tick.
- **When it leaves.** The daemon leaves the active profile for four reasons
  only: it has run out (below), it is disabled in the config, it is gone from
  the card, or it is out of service now (below) and another profile can take
  over. Nothing else moves it, a cooldown included. The card's Seed Profile,
  when it is not in the config, follows its own rule (see
  [The Seed Profile](#the-seed-profile)).
- **Priority.** Then it picks the first eligible profile from the top of the
  config. It never switches back to an earlier profile on its own, so a profile
  chosen by hand is kept until it runs out.
- **Limits.** A profile runs out when its total use reaches `total_gb` less the
  margin (`margin_pct`, default 5%). While roaming it also runs out when its
  roaming use reaches `roaming_gb` less the margin. A profile that has used its
  roaming cap is still usable at home.
- **Home country.** Each profile's home country code (MCC) is the first three
  digits of its IMSI. The eSIM service reports the IMSI of the active profile
  only, so the daemon learns a profile's home MCC the first time it is active
  and keeps it in its state. It keeps only those three digits, never the IMSI.
  A `home_mcc` in the config overrides the learned value. A profile that has
  never been active has no known home country yet.
- **Roaming.** One rule judges the active profile and every candidate.
  `location home` or `roaming` forces the answer. Otherwise, when the profile's
  home MCC (set or learned) and the serving network's MCC are both known, the
  profile roams when they differ, whatever the registration says. Otherwise the
  registration decides (status 5 is roaming); for a candidate that is the best
  prediction.
  After a switch, or a profile you chose by hand, the old profile's roaming
  state is dropped: until the new profile is on a mobile network, its bytes count as
  not roaming and no roaming cap applies.
- **Eligible** means: in the config, enabled, on the card with class 1 (the
  Seed Profile) or 2, not run out, and not in cooldown. A profile whose class
  the card does not report is never a target.
- **Fresh settings.** The daemon reads the config again before it records a
  switch and once more just before the enable. Switching must still be on, the
  active profile must still be the kind the rule left (a Seed Profile removed
  from the config is not left by the ordinary rules), and the target must still
  be an eligible profile; when any of these fails (removed, disabled, over its
  limit), or the file does not read, nothing is enabled. Vetoed before the
  record, nothing is recorded; vetoed after it, the daemon puts back what the
  switch changed (fuse slot, outage timer, cooldown), logs `switch_cancel` (or
  `seed_cancel`) with the reason, and saves that to flash on every check until
  a save succeeds. The next check decides again.
- **Cooldown.** A profile goes into cooldown for `cooldown_minutes` after an
  outage on it or a failed switch to it. A cooldown only keeps a profile from
  being picked as a target. It ends early when the profile is active and has
  service, or when you switch to it by hand.
- **No service.** The active profile is out when it has no registration, no
  IPv4 address, or no reply to the data probe. Out for `outage_minutes`, and
  still out on that tick, makes the daemon switch to the first eligible
  profile and puts the profile it leaves in cooldown. With none eligible it
  stays, raises `exhausted`, and switches as soon as a profile becomes eligible
  while the active one is still out. The `switch_start` event names
  the cause: `no_registration`, `no_address` or `no_data`. `no_registration`
  ("not connected to a mobile network") means both the LTE and the 5G query
  answered and neither is on a network: status 0, 2 or 3, or 5G status 8,
  emergency-only service ("limited"). Only the codes in the modem manual's tables count (Quectel
  RG520N/RM5x0N AT manual V1.1, sections 5.4 and 5.5). Status 4 "unknown", a
  code the manual does not list, a reply cut short or malformed (a query
  counts only when it exits 0 with the modem's final `OK`), one query
  unanswered or a probe that could not run is a reading it cannot make sense
  of: it neither starts nor stops the outage timer.
- **Missing interface.** When `ifname` has no byte counters (the interface
  does not exist), the daemon raises the `no_interface` alert and treats the
  address as unknown, not as an outage. While `no_interface` or `stock_cap` is
  on, an outage does not fail over: the timer runs, and the daemon fails over
  once the alert clears if the profile is still out.
- **Data probe.** A profile whose allowance the carrier has cut still looks
  connected: it stays on the mobile network and keeps its address, but no reply comes
  back. So each tick, while the interface has an address, the daemon sends one
  ping (`ping -c 1 -W 3`) out of the cellular interface to the first of
  `probe_hosts`, and tries the next host only when the first gives no reply.
  That is under 200 bytes a tick, about 0.5 MB a day at the default `tick_s`.
  No reply from any host counts as no data. `probe 0` turns the probe off; the
  outage rule then uses registration and address alone.
- **Switching.** The daemon saves the switch to flash, with what it needs to
  undo it, then reads the settings one last time and asks the eSIM service to
  enable the target with nothing in between. The `outage` and `switch_start`
  events are written after that call. If the target is not active within
  `switch_timeout_s`, the switch has failed and the target goes into cooldown.
  If the state cannot be saved, the daemon does not switch.
- **Restarts.** The first tick after a start only reads the byte counters; it
  books nothing, so the time the daemon was down is never charged to a
  profile. A switch the restart interrupted is settled on the first good eSIM
  reading: the target active completes it; any other profile drops it (logged
  as `switch_abandoned`, no cooldown) and the daemon decides again at once. A
  switch found still prepared on flash may have been sent, so it waits for
  that reading too: the target active completes it, the old profile still
  active undoes it (logged as `switch_unsent`).
- **Fuse.** At most `max_switches_per_hour` switches (default 6) in any hour.
  Past that the daemon raises the `fuse` alert and stays where it is.
- **All profiles used up.** The daemon stays on the active profile, keeps
  counting and raises the `exhausted` alert. It switches again when a profile
  becomes eligible: after a reset, a config change or the end of a cooldown.
- **Resets.** On a profile's `next_reset` date the daemon sets its usage to zero,
  ends its cooldown and moves the date on: by 30 days, or to the same day next
  month (cut to the month's last day). `none` resets once. Resets wait until the
  clock is set (`clock_flag`). The moved date is kept in the state; a new
  `next_reset` in the config replaces it.
- **Profiles not in the config.** An active profile that is not in the config is
  counted under its ICCID, never switched away from, and raises the `unmanaged`
  alert. The one exception is the card's Seed Profile with `leave_seed 1`
  (below).
- **Removing a profile.** Deleting a profile's section (or removing it on the
  admin page) takes it off the managed list. The daemon keeps its usage, so
  adding it again shows what it used; its cooldown goes, and so does a running
  outage timer if it is active. An active profile removed becomes unmanaged on
  the next check (a class-1 profile becomes the Seed Profile).
- **Odd readings.** On a tick whose eSIM reading is missing or inconsistent the
  daemon only counts bytes. It switches on a later tick.

### The Seed Profile

Every card carries a built-in profile, class 1, that the stock eSIM Management
page calls the Seed Profile (its card name may read "Data used up"); the other
profiles are Normal Profiles. It is not managed unless you add it to the config.

- **Added to the config**, it is a profile like any other: a switch target,
  with limits, order, resets and cooldown. Add it if you use its free data or
  its top-up offer as a plan. `discover` lists it commented out, and the admin
  page offers it with a "Seed Profile" tag.
- **Not in the config**, it is counted under its ICCID, and the daemon logs "The
  card is on its Seed Profile" once each time the card lands on it. What
  happens next is up to `leave_seed`:
  - `leave_seed 0` (the default): the daemon leaves it alone and raises
    `unmanaged`, as for any profile not in the config.
  - `leave_seed 1`: the daemon times a dead connection on it: neither an IPv4
    nor a global IPv6 address, with a known network status: home, roaming or
    no network (status 0, 2 or 3; "limited" is unknown here). Any address
    keeps the profile, even when the modem reports no network. A failed
    ping does not count: a Seed Profile connection may block pings while a download
    runs. Only consecutive ticks count, and the daemon measures their span on
    the time since boot, so a wall clock change never shortens the wait. Two
    readings more than 1.5 ticks apart mean a check was missed: the wait
    restarts at the later one. An unreadable reading, a skipped tick, a reboot, a restart, a pending switch, the `stock_cap` or `no_interface`
    alert or a blown fuse starts the timer again from zero. After
    `outage_minutes` (10 when `0`; never at once) the daemon switches to the
    first eligible profile, through the normal switch: state saved first, fuse
    applied, no cooldown on the Seed Profile. Like every switch it checks the
    fresh settings (above); here switching and `leave_seed` must also still be
    on. Vetoed before the record, the timer starts again from zero, so turning
    recovery back on waits a full new interval. Vetoed just before the enable,
    the attempt stays unused. No other rule ever
    moves the daemon off it.
- **One attempt.** The daemon records the attempt in the same flash save as the
  switch, before it asks for the enable. That save counts only when the file
  and its directory are both synced to flash; otherwise no enable is sent. The
  attempt is saved as prepared; after a settings check a second flash save
  marks it as being sent, the daemon reads the settings once more, and only
  then goes the enable. A prepared attempt
  found at start-up was never sent: the daemon undoes it and logs
  `seed_unsent`. An interrupted recovery counts as used: an attempt saved as
  being sent never runs again without a rearm, even if a power cut hit before
  the enable. If the card comes back to the Seed
  Profile, the daemon raises `seed_stuck` and stays. Only you can allow another
  attempt: `esim-autoswitchd rearm` or the admin page's Rearm button. Nothing
  rearms it on its own.

## Admin page

Applications > eSIM Auto Switch, in the router's admin panel (firmware 4.8.5). After an install, reload the
browser tab once to see the menu entry. The page shows:

- An **Automatic switching** switch (`main.enabled`) and, level with it on the right (under it on a narrow
  screen), what the router uses now ("Using EE · roaming in Spain", naming the serving network's country when the
  status has it, or "· at home") and, level with the switch's help line, how fresh the router's state is
  ("Updated 12 s ago", from `state_age_s` and counted on each second; "Switching profile…" while a switch is
  pending; a warning once the state is older than three ticks). Screen readers find this block as the "Current
  profile" group.
- While the card is on its Seed Profile, the header says so ("The card is on its Seed Profile (…). No data
  plan is active.") and shows a **Leave the Seed Profile automatically** switch (`main.leave_seed`): after
  `outage_minutes` (10 by default; the page shows the service's value) with no mobile connection on the Seed
  Profile, switch to the first profile in the list, once. It applies at once, like every control on the page.
  The switch appears only while the card is on its Seed Profile; otherwise set `leave_seed` in the config
  file. The header also adds one line for the recovery state: "Automatic recovery is off."; a countdown to the
  switch ("Switching to EE in about 4 min", counted down on the page, "shortly" under a minute); a wait before
  the countdown starts; or, after the one attempt, a warning that recovery is stopped with a **Rearm** button.
  Rearm asks the service for one more attempt (`rearm_seed`, with the attempt id from the status) and shows its
  answer; without an id it stays disabled and says "Reload to try again." A quiet line says how to
  switch now: enable a profile in eSIM Management. A profile the config does not list reads "Using …, which is
  not in the list below. It is counted but never switched away from."; a card the daemon could not read reads
  "Could not read the card.". Screen readers hear each change of these states once.
- Warnings while an alert is on (stock data cap, all profiles used up, switch limit reached, interface not
  found) and any config error.
- A table of the profiles in switching order, under the name the card has now (rename it in the stock eSIM
  Management page; the page has no name field and never sends a name): its state ("Skipped until 07:58" when the
  profile lost service or a switch to it failed: the daemon will not try it again until then), usage bars for the
  total and for roaming, the next reset, the last signal as bars, a word and the network type (the dBm figure in
  a tooltip), a **Use**
  switch, and a "⋯" menu with **Edit** (limits, reset date, repeat), **Set usage** and **Remove from list**. Use
  off means the profile stays in the list and keeps counting, but the daemon never switches to it. Edit shows the
  profile's home network read-only: the country the daemon learned from the card, or the config's `home_mcc`
  override ("Set in the config file"), or "not known yet" before the profile was first active. The page never
  sends `home_mcc`, so an override stays in the config file and a learned code is never written there.
  The daemon reads the signal every 10th tick, and on any tick where the active profile just became active or has
  no reading that shows service yet, so a profile shows its signal soon after it comes up. A `NOSERVICE` reading
  (the modem answers it right after a switch) never replaces one that shows service, on any radio type (LTE,
  NR5G-SA and the rest).
  **Change order** puts "Move up" and "Move down" buttons at the front of each row; they move rows on the page
  only. **Done** sends the new order once and leaves the mode; if the router refuses it, the mode stays with the
  order you made. **Cancel** (or Escape) leaves the mode and sends nothing. If a profile is added or removed on
  the router meanwhile, the mode ends with the router's words: "The list changed on the router. Reload and try
  again."
- The profiles on the card that the config does not list yet, each with **Add**: the profile joins the end of
  the list at once, on for switching, and focus moves to its row. The card's Seed Profile carries a "Seed
  Profile" tag here and in the table once added.
- **Remove from list** asks first; the dialog's **Remove** applies at once (`remove`) and the dialog closes
  when the router took it. The daemon stops managing the profile and deletes its limits and reset date. Its usage count is kept and comes
  back if you add the profile again. Removing the profile in use is allowed: the daemon then never switches
  away from it, unless it is the card's Seed Profile. As an unmanaged Seed Profile, the daemon leaves it only if
  Seed Profile recovery is on and it has had no mobile connection for `outage_minutes`; the dialog says so. The
  page never deletes the profile from the card.
- Column headers in the stock table style, with an (i) button beside State, Usage, Resets, Last signal and Use.
  Its explanation shows on hover and on keyboard focus, Escape hides it, and screen readers get it as the
  button's description. Usage explains that "Of which Roaming" is the part used outside the home network's
  country.
- On a phone, or wherever the profiles card is narrower than 760 px, each table row becomes a stacked block. The
  header row is hidden there, so a "What the columns mean" list above the rows opens the same explanations.
- The last 20 events in plain words, newest first.
- A footer line under every state of the page (loading, error, normal): the project name and version
  ("gl-esim-autoswitch 0.1.0", when `get_status` gives one), its licence (MIT), and links to report a problem,
  the source code and sponsoring. They open in a new tab and carry no router data.

There is no Save button for the page: each control applies as soon as you use it. A switch shows its new
position at once; Add, the Remove dialog's **Remove**, the Edit dialog's **Save** and Change order's **Done** show a loading
state until the router answers. Each action sends one small `set_config` request (`partial`) with only what it
changes: a switch sends its one setting, Edit sends only the fields you changed in the dialog, and every other
option keeps its stored text exactly. While a request is on its way the other controls wait; when the router
accepts it, the page reads the status again at once and shows the router's values. If the router refuses a
change, the control goes back to the router's value and the router's reason shows once. A dialog stays open
with the reason inside it; in Edit, an error about that field of the profile being edited shows under the field
(errors about another profile stay in the dialog's list). The router saves nothing if the result
would have any config error, including an error already in a `main` option. A reset date of today or earlier
asks first ("Reset usage now?"), because the daemon then resets that counter at once; **Cancel** returns to the
Edit dialog. **Set usage** starts empty, shows the exact counts, and sends only the fields typed; it writes
`adjust.json`, which the daemon applies on its next tick (one correction waits at a time). When the status
cannot be read, the page shows the error and no controls.

The page refreshes every 10 seconds while it is visible. Any name that holds
a run of 12 or more digits shows only "…" and the last four. Every page action
reads files or leaves a request file for the daemon, except Rearm, which runs the daemon's own `rearm` command.
The page never calls the eSIM service, so a slow eSIM service never holds up the admin panel: each tick the
daemon writes the card's profile list into its live state copy (`/tmp/esim_autoswitch/state.json`, never flash), and the page shows the
service as running while that copy is at most three ticks old. The page never enables, disables or deletes a
profile.

How it plugs in: the panel loads `/www/views/gl-sdk4-ui-<view>.common.js` and evaluates it to a Vue 2
component; `ui/esim_autoswitch.js` is that file, written by hand with render functions (no build step). The
page calls the RPC object `esim_autoswitch` (`get_status`, `set_config`, `set_usage`, `rearm_seed`). The page's backend
follows the firmware's own access rule: a logged-in admin session, or a process on the router itself, as for
every stock page. Its logic is in `src/esim_autoswitch/panel.lua`. Run the page's tests with
`scripts/test-ui.sh` (needs `node`).

## Accuracy and limits

- The router's count differs from the carrier's. The router counts the bytes
  on its cellular interface; the carrier bills by its own rules. Keep a margin.
- A power cut can lose up to `flush_minutes` (10 minutes) or `flush_mb` (50 MB)
  of counting, whichever comes first. A clean stop or reboot loses no saved count: on
  stop the service runs `esim-autoswitchd flush`, which copies the live state to
  flash when it is newer or further along. If the daemon has not exited after 30 s, the copy is
  skipped and logged to the system log (`logread -e esim_autoswitch`). Flash
  writes are synced before they replace the old file.
- A switch made outside the daemon can book up to one tick of traffic (30 s by
  default) to the wrong profile.
- Turn the stock per-SIM data cap off in the router's cellular settings. The
  stock counter adds every eSIM profile on the slot into one total, so its cap
  acts on the combined use of all profiles, not on the active one. The daemon
  raises the `stock_cap` alert while it is on.
- The daemon counts only while it runs. After a restart it counts from its
  first tick: traffic while it was stopped, and in the last tick before the
  stop, is not counted.
- After a backward clock correction, a clean stop can keep the older flash copy; the loss is at most one flush interval.
- `state_dir` and `run_dir` are also set in the init script; change both together.
- Two admins changing the admin page at once: each change applies on its own. A new order built from an outdated
  list is refused.
- An ordinary switch costs one flash save, before its enable. After a restart
  the card decides: the target active means the switch was sent; the old
  profile active means it was not, and the daemon undoes it.
- A power cut between a Seed Profile recovery's second flash save and the undo
  of a last-moment veto spends the attempt; Rearm gives it back.
- Seed Profile recovery (`leave_seed 1`) makes one attempt per rearm. It cannot
  check that the card is idle at the moment of the switch: the eSIM service's
  enable names only the target, so a profile download that starts between the
  daemon's reading and the enable is not seen. Leave `leave_seed 0` while you
  install profiles.

## Commands

| Command | What it does |
| --- | --- |
| `esim-autoswitchd status` | The serving network's country while the daemon runs; per profile its home country (`-` until known), use, limit, roaming use, cap and next reset (`-` when none is scheduled); alerts; a pending switch; config errors; one line while the card is on a Seed Profile that is not in the config. Every run of 12 or more digits, such as an ICCID, shows as its last 4 digits. When the config cannot be read, it prints `config: unreadable (the running service keeps its last good config)` and no on/off line. |
| `esim-autoswitchd log [n]` | The last `n` events (default 20), oldest first, one per line in plain words, with each profile under the name the card has now. Runs of 12 or more digits show as their last 4 digits; byte counts show as GB with three decimals. |
| `esim-autoswitchd discover` | A config section for each class-2 profile on the card, with full ICCIDs. The card's Seed Profile is listed commented out: uncomment it to use it as a plan. |
| `esim-autoswitchd rearm` | Allows one more Seed Profile recovery attempt after `seed_stuck`. It leaves a request (`rearm.json`: a random id, the attempt it rearms and the time) that the running service applies on its next tick and logs as `rearm`. The file is written whole, then published by a hard link, so it never replaces a waiting request. A temp file that a killed command left (`rearm.json.<id>.tmp`) is removed once it is over 60 s old, at the next rearm or service start. Refused (exit 1) while the service is stopping or stopped, while a switch is pending, when no attempt has been used, or while a request waits. The service applies a request once, and only for the attempt it names. |
| `esim-autoswitchd rearm --attempt <id>` | The same, only when `<id>` is the current attempt (`get_status`'s `seed.attempt_id`); prints one JSON line, `{"ok":true}` or `{"ok":false,"errors":[...]}`. The admin page's Rearm button runs this. |
| `esim-autoswitchd version` | The installed version (`esim-autoswitchd 0.1.0`), from `src/esim_autoswitch/version.lua`. The admin page shows the same in its footer (`get_status`'s `version`). |
| `esim-autoswitchd once --dry-run` | One tick, printed as JSON lines: the actions it would take and the events it would log. Writes nothing: no switch, no state, no event log line, `adjust.json` left in place. Safe beside the running service. Runs of 12 or more digits, such as an ICCID, show as their last 4 digits, as in `status`. |
| `esim-autoswitchd flush` | Copies the live state (RAM) to flash if it is newer, or saved in the same second and further along (a switch sent where flash holds it prepared). The init script runs it on stop. |

`esim-autoswitchd run` (the default with no command), `once` without
`--dry-run` and `flush` take the lock `/var/lock/esim_autoswitch.lock`, so
only one of them runs at a time. Without `nixio` they refuse to start
(`esim-autoswitchd: nixio is required`, exit 1); `status`, `log`, `discover`,
`version` and `once --dry-run` still work, and `rearm` refuses (it publishes its request
with `nixio`). `once` runs a real tick: stop the service
first (`/etc/init.d/esim_autoswitch stop`).

Exit codes: `0` done; `1` an error (`discover` got no answer, `flush` could not
write, the lock file would not open, `nixio` is missing); `2` a bad command or argument; `3`
another copy holds the lock (the message is `esim-autoswitchd: already
running`).

## Uninstall

```sh
scripts/uninstall.sh root@<router>
```

This stops and disables the service and removes its files. It keeps
`/etc/config/esim_autoswitch` and `/etc/esim_autoswitch` (usage state and event
log). Add `--purge` to remove those too.

## What the firmware provides

Verified on a GL-X3000 (Spitz AX), firmware 4.8.5, Quectel RM520N-GL modem.

| Need | What exists |
| --- | --- |
| List and switch profiles | A local eSIM service on `127.0.0.1:3456`, proxied by nginx at `/sdk/v1`. It takes a JSON POST: `{"txId":"1","method":"status","env":1}` or `{"txId":"2","method":"enable","iccid":"<iccid>"}`. Other methods: `disable`, `nick`, `delete`, `install`, `progress`, `log`. |
| Byte counters | The cellular interface's counters, on the GL-X3000 `/sys/class/net/rmnet_mhi0/statistics/{rx,tx}_bytes`; the daemon reads these. The modem also has `gl_modem -B <bus> AT AT+QGDCNT?` (LTE) and `AT+QGDNRCNT?` (5G). The stock script `/usr/bin/traffic_statistics` polls those every 10 seconds and keeps one total per SIM slot. |
| Roaming state | `AT+CEREG?` and `AT+C5GREG?` report status `1` (home) or `5` (roaming). `AT+QNWINFO` reports the serving network's MCC and MNC. |
| Native UI pages | A Vue 2 bundle at `/www/views/gl-sdk4-ui-<name>.common.js.gz` plus a menu entry at `/usr/share/oui/menu.d/<name>.json`. Pages use GL.iNet's `gl-*` components and Element UI. |

## Switch test

One `enable` call switches the profile. The modem re-registers and the data
link returns without a reboot or a manual Connect.

| Step | Service reply | Online again |
| --- | --- | --- |
| Profile 1 to profile 2 | 16 s | 57 s |
| Profile 2 back to profile 1 | 16 s | 32 s |

A later run switched between four profiles of one carrier 20 times. The card reported the new profile active within
5 s on most switches and after 15 to 50 s on three. On one switch the data link had no address until 80 s after
it.

Findings that shape the design:

- The modem's byte counters do not reset on a switch, and the stock counter adds
  every profile to the slot total. The daemon attributes bytes to the profile
  that was active when they were counted.
- The eSIM service returns empty replies for a few seconds during a switch. The
  daemon waits and reads again on the next tick.
- An address is not a working link. For the first seconds after a switch the modem holds an address and passes no
  traffic, and it reports no service. The daemon stores no signal reading until the modem reports service.
- The eSIM service sometimes ignores an `enable` sent soon after another switch. Of those 20, one did not happen
  and one needed up to 150 s. The daemon reads the card on every tick, so a switch that did not happen is seen
  and tried again.
- Each switch gets a new address and gateway, and the modem can land on a different cell and band. Speed after a
  switch varied by a factor of three between profiles of the same carrier.

## Known limits

- GL.iNet has no official SDK for admin panel pages. The page pattern is
  unofficial and a firmware update can break it.
- Most eSIM profiles install only once. This project never deletes a profile.
- A power cut in the moment between recording a switch and sending it leaves that switch unresolved. If the
  eSIM card is also unreadable on the first check after the restart, the daemon can switch sooner than the
  configured wait, or count data from before a reset against the new allowance.
- A list of more than 32 profiles cannot be reordered from the page.
- A setting changed in the same second the daemon last read the config takes up to ten checks to apply.

## Licence

MIT
