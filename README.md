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
  on.
- **The card set up and its profiles installed**, following GL.iNet's tutorial:
  [Use eSIM Physical Card with GL.iNet routers](https://docs.gl-inet.com/router/en/4/tutorials/how_to_use_esim_physical_card_with_glinet_routers/).
  This project switches between profiles that are already on the card. It does not buy or install them.
- **SSH access to the router**, as root, to install. Your computer needs `sh`, `tar` and `ssh`.
- **Stock firmware.** The daemon uses the firmware's own Lua 5.1 with `cjson`, `uci` and `nixio`, BusyBox `timeout`,
  and `curl`. Firmware 4.8.5 has all of them.

Other supported models may differ in modem and interface names.

## Screenshots

![The eSIM Auto Switch page in the GL.iNet admin panel](docs/admin-page.png)

<p>
  <img src="docs/admin-edit.png" alt="The Edit dialog for one profile" width="560">
</p>

## Features

- Usage counted per eSIM profile (by ICCID), in total and while roaming.
- A total limit, a roaming cap inside it, and a reset date for each profile.
  Resets repeat monthly or every 30 days.
- Automatic switch to another profile, in list order, when a limit is reached or
  after a set time without service.
- Optional: roaming data saved for a trip. At home, the daemon moves on before
  home use eats into it.
- Roaming detected from the modem's registration state and serving network,
  with a manual override.
- A native admin page, Applications > eSIM Auto Switch, next to eSIM Management
  (firmware 4.8.5 only; see [Admin page](#admin-page)).
- The last signal seen on each profile.
- Optional: the status in Home Assistant, over MQTT. View only and off by default
  (see [Home Assistant](#home-assistant)).
- The card's Seed Profile is recognised. The daemon leaves it only if you turn that on, or manages it like any
  profile once you add it to the list (see [The Seed Profile](#the-seed-profile)).

## Compatibility

| Model | Firmware | Status | Notes |
|---|---|---|---|
| GL-X3000 (Spitz AX) | 4.8.5 | Tested | Installed and run on the router; see [Switch test](#switch-test) |
| GL-X3000 (Spitz AX) | other 4.8.x | Should work | Same release line, not tested |
| GL-XE3000 (Puli AX) | 4.8.x | Should work | Same firmware line and base system as the GL-X3000, not tested |
| GL-X2000, GL-X300B, GL-XE300, GL-X750, GL-E750V2 | 4.3 to 4.7 | Unknown | Different modem and base system |
| GL-E5800 (Mudi 7) | any | Not supported | Built-in eSIM; it treats the card as a regular SIM |
| Any supported model | 4.10 or later | Unknown | GL.iNet moved eSIM management in 4.10; not tested |

Legend: "Tested" means it was run on the device. "Should work" means the same firmware line, not confirmed. "Unknown" means nobody has tried it.

If you run it on another model or firmware, please open an issue with the result.

## Install

```sh
scripts/install.sh root@<router>
```

The script copies the files over one SSH session, enables and starts the
service, and prints `esim-autoswitchd status`. On an upgrade it checks the new
files before it stops the service and swaps them in, and keeps the old copies
until the new service runs and answers `status`. If a step up to then fails,
the script puts the old files and services back and exits non-zero. The Home
Assistant publisher starts last. If it fails, the script prints a warning and
leaves the rest installed. The router side is `scripts/install-remote.sh`. `scripts/install.sh --dry-run root@<router>`
prints what it would install and connects to nothing. `--no-ui` installs the
daemon without the admin page; admin page files already on the router stay as
they are.

It installs:

| Path | What |
| --- | --- |
| `/usr/lib/lua/esim_autoswitch/` | The Lua modules |
| `/usr/sbin/esim-autoswitchd` | The daemon and its commands |
| `/etc/init.d/esim_autoswitch` | The procd service |
| `/etc/config/esim_autoswitch` | The config, only when it does not exist |
| `/etc/init.d/esim_autoswitch_mqtt` | The Home Assistant publisher's procd service |
| `/etc/config/esim_autoswitch_mqtt` | The publisher's config, readable by root only. Installed only when it does not exist, with the publisher off |
| `/lib/upgrade/keep.d/esim_autoswitch` | The firmware upgrade keep list: every path in this table, the state directory and the enable links |
| `/usr/lib/oui-httpd/rpc/esim_autoswitch` | The admin page's backend (skipped with `--no-ui`) |
| `/www/views/gl-sdk4-ui-esim_autoswitch.common.js.gz` | The admin page (skipped with `--no-ui`) |
| `/usr/share/oui/menu.d/esim_autoswitch.json` | Its menu entry (skipped with `--no-ui`) |
| `/www/i18n/gl-sdk4-ui-esim_autoswitch.en.json` | Its English text (skipped with `--no-ui`) |

The keep list has not been tested across a real firmware upgrade.

The default config has `option enabled '0'`: the daemon counts usage but never
switches. To set it up:

1. On the router, run `esim-autoswitchd discover`. It prints a `config profile`
   section for each usable profile on the card. The output holds full ICCIDs:
   keep it private.
2. Paste the sections into `/etc/config/esim_autoswitch` in priority order and
   fill in the limits and reset dates.
3. Set `option enabled '1'` in the `main` section.

The daemon picks up a config change within 10 ticks, without a restart. If the
config cannot be read, the daemon keeps the config it has and logs an error;
with no config at all it runs on the defaults with switching off.

## Configuration

`/etc/config/esim_autoswitch` has one `main` section and one `profile` section
per eSIM profile. An invalid value falls back to a safe setting, and the daemon
logs the error (see `esim-autoswitchd log`). UCI does not store an empty
option, so an option set to `''` reads as its default.

`main` options:

| Option | Default | Meaning |
| --- | --- | --- |
| `enabled` | `1` (`0` in the shipped file) | `1` switches profiles. `0` counts usage only. |
| `tick_s` | `30` | Seconds between ticks, 10-300. |
| `margin_pct` | `5` | Switch this many percent before a limit or cap, 0-50. |
| `outage_minutes` | `10` | Minutes without service before failing over. `0` turns failover off. |
| `no_data_minutes` | `3` | Minutes before failing over when the profile is connected and has an address but passes no data. At least `2`. `0`: `outage_minutes` counts for this too. |
| `leave_seed` | `0` | `1` lets the daemon leave the card's Seed Profile, when it is not in the config, after a time with no mobile connection: once, until you rearm it. Off by default, because the daemon cannot tell whether you are installing a profile. See [The Seed Profile](#the-seed-profile). |
| `save_roaming` | `0` | `1` saves roaming data: at home, the daemon moves to the next profile before home use eats into it. Needs `outage_minutes` above `0` and `max_switches_per_hour` of `2` or more; otherwise it stays off and the daemon logs why. See [How it decides](#how-it-decides). |
| `probe` | `1` | `1` pings out of the cellular interface to check that data passes. `0` turns the probe off. |
| `probe_hosts` | `8.8.8.8 9.9.9.9` | The hosts the probe pings in turn: 1 to 3 IPv4 addresses, separated by spaces. |
| `cooldown_minutes` | `60` | Minutes a profile is skipped after an outage or a failed switch to it, 1-1440. |
| `switch_timeout_s` | `180` | Seconds a switch may take before it counts as failed, 30-900. |
| `max_switches_per_hour` | `6` | Most switches in any hour, 1-60. |
| `flush_minutes` | `10` | Minutes between saves of usage to flash, 1-1440. |
| `flush_mb` | `50` | Also save after this many MB of new traffic. `0` turns this off. |
| `location` | `auto` | `auto` detects roaming. `home` or `roaming` forces it. |
| `ifname` | `rmnet_mhi0` | The cellular interface whose byte counters are read. |
| `slot` | `1` | The SIM slot that holds the eSIM, for the stock cap check. |
| `bus` | `0001:01:00.0` | The modem bus, as `gl_modem -B` takes it. |
| `stock_section` | `modem_0001_traffic_limit` | The `glmodem` section of the stock data cap. |
| `clock_flag` | `/tmp/modem-ntp-valid` | A file that exists once the clock is set. Resets wait for it. `none` turns the check off. |
| `state_dir` | `/etc/esim_autoswitch` | Saved state and the event log, on flash. |
| `run_dir` | `/tmp/esim_autoswitch` | Live state, in RAM. |

If you change `state_dir` or `run_dir`, change the same paths in
`/etc/init.d/esim_autoswitch`.

`profile` options:

| Option | Default | Meaning |
| --- | --- | --- |
| `iccid` | required | The profile's ICCID, 18-22 digits. A profile with a bad or repeated ICCID is dropped. |
| `name` | the ICCID | A label for `status`. |
| `enabled` | `1` | `0` keeps the profile out of switching. Its usage is still counted. |
| `total_gb` | empty | Total limit in GB (10^9 bytes). Empty means no limit. |
| `roaming_gb` | empty | Roaming cap in GB, inside the total limit. Empty means no separate cap. |
| `home_mcc` | empty | The profile's home country code (3 digits), for roaming detection. Optional: the daemon learns it the first time the profile is active. Set it only to override the learned value. |
| `next_reset` | empty | The next reset date, `YYYY-MM-DD`, at local midnight. Empty means no reset. |
| `repeat` | `none` | `monthly`, `30d` or `none`. |

## How it decides

The daemon runs one tick every `tick_s` seconds.

- **The card is the truth.** Each tick reads the active profile from the eSIM
  service. A profile you switch to by hand, in the stock UI or anywhere else,
  is the active profile from then on.
- **Counting.** Each tick the daemon reads the cellular interface's byte
  counters and books the new bytes to a profile, with roaming counted
  separately.
- **When it leaves.** The daemon leaves the active profile only when it has run
  out, is disabled in the config, or has been out of service for
  `outage_minutes`, or connected without data for `no_data_minutes`. It then
  picks the first eligible profile from the top of the
  list. `save_roaming` adds one more reason and tries profiles that just failed
  last (below). Nothing else moves it, a cooldown included. The card's Seed
  Profile, when it is not in the config, follows its own rule (see
  [The Seed Profile](#the-seed-profile)).
- **Limits.** A profile runs out when its total use reaches `total_gb` less the
  margin (`margin_pct`, default 5%). While roaming it also runs out when its
  roaming use reaches `roaming_gb` less the margin. A profile that has used its
  roaming cap is still usable at home.
- **Saving roaming data.** At home, with `save_roaming 1`, the daemon leaves a
  profile once its home use reaches `total_gb` less `roaming_gb`, less the margin.
  With 50 GB in total and 30 GB of it for roaming, that is 20 GB, or 19 GB with
  the 5% margin. It moves to the first eligible profile that still has home data.
  This is a preference: when no profile has home data left, the daemon stays
  where it is, keeps the router online and raises `roaming_spent`. It also stays
  while the `stock_cap` or `no_interface` alert is on. It never leaves a profile
  for this reason while you roam, while the daemon cannot tell, or when the
  profile lacks one of the two limits. When a profile loses service or reaches
  its roaming cap, or a switch to it fails, the daemon does not move to it to
  save data for six hours (longer with a long `outage_minutes`), unless you
  switch to it by hand first. In that time every switch but a Seed Profile
  recovery, also abroad, takes it after the others, the one rejected longest ago
  first. Set it at home before a trip: it cannot bring back roaming data you
  have already used.
- **Roaming.** `location home` or `roaming` forces the answer. Otherwise a
  profile roams when its home country code (MCC) differs from the serving
  network's; when either is unknown, the modem's registration decides. The
  daemon learns a profile's home MCC the first time it is active, from the
  first three digits of its IMSI, and keeps only those digits. `home_mcc`
  overrides it.
- **Eligible** means: in the config, enabled, usable on the card, not run out,
  and not in cooldown.
- **Fresh settings.** The daemon reads the config again just before it
  switches, so a change you just made is respected.
- **Cooldown.** A profile goes into cooldown for `cooldown_minutes` after an
  outage on it or a failed switch to it. A cooldown only keeps a profile from
  being picked as a target. It ends early when the profile is active and has
  service, when you switch to it by hand, or at its reset.
- **No service.** The active profile is out of service when it has no mobile
  network, no IPv4 address, or no reply to the data probe. After
  `outage_minutes` out of service the daemon switches to another profile and
  puts the one it leaves in cooldown. With none eligible it stays
  and raises `exhausted`. While the `stock_cap` or `no_interface` alert is on,
  it does not fail over.
- **Connected, but no data.** When only the data probe fails, the plan may have
  run out, and waiting does not help. The daemon then fails over after
  `no_data_minutes` instead. Losing the mobile network or the address, as in a
  tunnel, starts that time again and counts for `outage_minutes` only. A network
  too busy to pass data looks the same as an empty plan. If that moves the daemon
  too often, raise `no_data_minutes`. It needs `probe` on.
- **A link that barely works.** A nearly dead link still answers a check now and
  then. So a check with service does not end the outage: it takes back four times
  its own length. The daemon therefore also leaves a link on which about nine
  checks in ten fail. On a merely patchy one, where a switch costs more than it
  gives, it seldom switches. Steady service ends any outage within a
  quarter of `outage_minutes`. `no_data_minutes` works the same way,
  but is reached sooner: at 3 minutes, a link that fails three checks in ten for
  days can cause a switch every few days, and one that fails half of them several
  a day.
- **Data probe.** A profile whose allowance the carrier has cut still looks
  connected, but no data passes. So each tick, while the interface has an IPv4
  address, the daemon pings the first of `probe_hosts` out of the cellular
  interface, and tries the next host only when it gets no reply. When the first
  host answers, that is about 0.5 MB a day at the default `tick_s`.
- **Switching.** The daemon saves the switch to flash before it asks the eSIM
  service to enable the target; if the state cannot be saved, it does not
  switch. If the target is not active within `switch_timeout_s`, the switch has
  failed and the target goes into cooldown.
- **Restarts.** The time the daemon was down is never charged to a profile. A
  switch the restart interrupted is settled on the first good reading of the
  card.
- **Fuse.** At most `max_switches_per_hour` switches (default 6) in any hour.
  Past that the daemon raises the `fuse` alert and stays where it is. A switch
  that saves roaming data always leaves one of them free for a failover.
- **No profile can be used.** The daemon stays on the active profile, keeps
  counting and raises the `exhausted` alert. The alert says why: what
  holds back the active profile, and how many others are held back by what. "No
  limit set here is reached" speaks of the limits in the settings, not of the
  carrier's. When the card cannot be read and the reason may have changed, the
  alert gives none. It switches again when a profile
  becomes eligible: after a reset, a config change or the end of a cooldown.
- **Resets.** On a profile's `next_reset` date the daemon sets its usage to zero,
  ends its cooldown and moves the date on: by 30 days, or to the same day next
  month (cut to the month's last day). `none` resets once. Resets wait until the
  clock is set (`clock_flag`). A new `next_reset` in the config replaces the
  moved date.
- **Profiles not in the config.** An active profile that is not in the config is
  counted under its ICCID, never switched away from, and raises the `unmanaged`
  alert. The one exception is the card's Seed Profile with `leave_seed 1`
  (below).
- **Removing a profile.** Deleting a profile's section (or removing it on the
  admin page) takes it off the managed list. The daemon keeps its usage, so
  adding it again shows what it used.
- **Odd readings.** The daemon does not switch on a tick whose eSIM reading is
  missing or inconsistent.

### The Seed Profile

Every card carries a built-in profile, class 1, that the stock eSIM Management
page calls the Seed Profile (its card name may read "Data used up"); the other
profiles are Normal Profiles. It is not managed unless you add it to the config.

- **Added to the config**, it is a profile like any other. Add it if you use its
  free data or its top-up offer as a plan. `discover` lists it commented out,
  and the admin page offers it with a "Seed Profile" tag.
- **Not in the config**, it is counted under its ICCID. With `leave_seed 0` (the
  default) the daemon never leaves it and raises `unmanaged`. With `leave_seed 1`
  and switching on, the daemon switches to the first eligible profile once the
  Seed Profile has had no mobile connection for `outage_minutes`. Any address
  on the profile counts as a connection; a failed ping does not count against
  it.
- **One attempt.** The daemon tries this once. If the card is on the Seed
  Profile after that attempt, the daemon raises `seed_stuck` and stays. Only you
  can allow another attempt: `esim-autoswitchd rearm` or the admin page's Rearm
  button.

## Admin page

Applications > eSIM Auto Switch, in the router's admin panel (firmware 4.8.5). After an install, reload the
browser tab once to see the menu entry. The page shows:

- An **Automatic switching** switch (`main.enabled`) and, beside it, what the router uses now ("Using EE ·
  roaming in Spain" or "· at home") and how fresh the router's state is ("Updated 12 s ago", with a warning
  once the state is older than three ticks).
- Under it, a **Save roaming data** switch (`main.save_roaming`). It takes no input while Automatic switching is
  off.
- While the card is on its Seed Profile and the list does not hold it, the header says so and shows a
  **Leave the Seed Profile automatically** switch (`main.leave_seed`), which applies at once.
  The switch appears only while the card is on its Seed Profile; otherwise set `leave_seed` in the config
  file. The header also shows the recovery state: off, a countdown to the switch, or, after the one attempt, a
  warning with a **Rearm** button.
- Warnings while an alert is on, and any config error. One says that the profile in use has used its home data and
  no other can take over, so use at home now comes out of its roaming data.
- A table of the profiles in switching order, under the name the card has now (rename it in eSIM Management):
  its state ("Skipped until 07:58" when the profile lost service or a switch to it failed, "Kept for roaming" when
  its home data is used and the rest is saved for a trip), usage bars for the
  total and for roaming (while `save_roaming` is on, a line on the Total bar marks where home data ends),
  the next reset, the last signal, a **Use** switch, and a "⋯" menu with **Edit**
  (limits, reset date, repeat), **Set usage** and **Remove from list**.
  Use off means the profile stays in the list and keeps counting, but the daemon never switches to it.
  **Change order** puts "Move up" and "Move down" buttons on each row; they move rows on the page only.
  **Done** sends the new order once and leaves the mode.
  **Cancel** (or Escape) leaves the mode and sends nothing.
- The profiles on the card that the config does not list yet, each with **Add**: the profile joins the end of
  the list at once, on for switching. The card's Seed Profile carries a "Seed Profile" tag.
- **Remove from list** asks first, then applies at once. The daemon stops managing the profile and deletes its
  limits and reset date; its usage count is kept and comes back if you add the profile again. Removing the
  profile in use is allowed: the daemon then never switches away from it, unless it is the card's Seed Profile.
  As an unmanaged Seed Profile, the daemon leaves it only if Seed Profile recovery is on and it has had no
  mobile connection for `outage_minutes`. The page never deletes the profile from the card.
- An (i) button beside the column headers that explains the column.
- On a narrow screen each row becomes a stacked block, with the column explanations above the rows.
- The last 20 events in plain words, newest first.
- A footer with the project name and version, its licence (MIT), and links to report a problem, the source code
  and sponsoring. They open in a new tab and carry no router data.

There is no Save button for the page: each control applies as soon as you use it.
Switches, Add and Remove apply at once; the Edit dialog applies on its **Save**, and a new order on **Done**.
Each request carries only what it changes, and every other option keeps its stored text. When the router accepts
a change, the page shows the router's values. If the router refuses a change,
the control goes back to the router's value and the router's reason shows once.
The router refuses a change that would leave any config error. A reset date of today or earlier asks first
("Reset usage now?"). **Set usage** corrects a profile's counts. If the status never loads, the page shows only
the error; a later failed refresh shows a warning.

The page refreshes every 10 seconds while it is visible. Any name that holds a run of 12 or more digits shows
only "…" and the last four. The page never calls the eSIM service, so a slow eSIM service never holds up the
admin panel: it reads the daemon's live state instead. The page never enables, disables or deletes a profile.

How it plugs in: the panel loads `/www/views/gl-sdk4-ui-<view>.common.js` and evaluates it to a Vue 2
component; `ui/esim_autoswitch.js` is that file, written by hand with render functions (no build step). The
page calls the RPC object `esim_autoswitch` (`get_status`, `set_config`, `set_usage`, `rearm_seed`). The page's backend
follows the firmware's own access rule: a logged-in admin session, or a process on the router itself, as for
every stock page. Its logic is in `src/esim_autoswitch/panel.lua`. Run the page's tests with
`scripts/test-ui.sh` (needs `node`).

## Home Assistant

The router can send its status to an MQTT broker every minute. Home Assistant then creates the device "eSIM Auto
Switch" and its sensors by itself. This is view only: nothing in Home Assistant can switch a profile or change a
setting.

**Tested once:** on a GL-X3000 with firmware 4.8.5, with the Mosquitto broker and Home Assistant 2026.12. The data per
device has run there only since 28 December 2026, and not yet across a power cut or on another WiFi.

It runs as its own service, `esim_autoswitch_mqtt`. It only reads what the daemon saves and, with `device_usage` on,
the router's client list. So a broker that is down never holds up a switch.

### Set it up

1. In Home Assistant, set up the MQTT integration with your broker.
2. On the broker, make a login used only for this. Allow it to write these two topics and nothing else:
   `homeassistant/device/esim_autoswitch/config` and `esim_autoswitch/esim_autoswitch/state`. If the broker
   refuses a topic, `mosquitto_pub` may still report success. So when nothing appears, check these rights first.
3. On the router, install `mosquitto_pub`: `opkg update && opkg install mosquitto-client-nossl`. The package
   `mosquitto-client-ssl` works the same here; that is the one tested.
4. Open `/etc/config/esim_autoswitch_mqtt` with `vi`. Set `host`, `username` and `password`, and `enabled` to `1`.
   Do not use `uci set` for this: it leaves the password in the shell history.
5. Run `esim-autoswitchd mqtt --print`. It shows exactly what would be sent and sends nothing.
6. Run `/etc/init.d/esim_autoswitch_mqtt restart`. Errors go to the system log: `logread -e esim-autoswitchd`.

The connection is **not encrypted**. The login and the status cross the network as plain text, so use a broker on
the same LAN or reach it through a VPN. Never send this over the open internet.

| Option | Default | Meaning |
| --- | --- | --- |
| `enabled` | `0` | `1` publishes. `0` sends nothing. |
| `host` | empty | The broker's host name or address. Required. |
| `port` | `1883` | The broker's port. |
| `username`, `password` | empty | The broker login, at most 512 bytes each. Empty means no login. |
| `interval_s` | `60` | Seconds between messages, 10-3600. |
| `discovery_prefix` | `homeassistant` | Home Assistant's MQTT discovery prefix. |
| `device_id` | `esim_autoswitch` | This router's name in the topics and entity ids: letters, digits, `_` and `-`, at most 64. |
| `device_usage` | `0` | `1` also sends the mobile data each device used, with its name. See [Data per device](#data-per-device). |

With any invalid option the publisher sends nothing and logs which option is wrong, never its value. The file holds
one section, `config mqtt 'mqtt'`. With a second section, or another name or type, nothing is sent either.

### What appears

- **For the router**: the active eSIM, network, signal in dBm and as a level from 0 to 4, country, roaming, whether
  the service runs, whether there is a problem and what it is, whether a switch is in progress, the last event and
  its time, and the last switch.
- **For each profile in the config**: its state, data used and roaming data used. The limits, percentages and next
  reset appear only for a profile that has them.

Entity ids look like `sensor.esim_autoswitch_signal` and `sensor.esim_autoswitch_p_1234_used`, where `1234` is the
end of the profile's ICCID.

### Data per device

Set `device_usage` to `1` and each device on your network gets a sensor, "<device> data": the mobile data it used,
download and upload together, in GB. If your config file is older than this option, add the line
`option device_usage '1'`.

- **Only mobile data counts.** Data used while the router is online through WiFi or a cable is left out. So is what was
  used between two messages when the connection changed in between, or while the publisher was off.
- **It starts at 0 when you turn it on.** The router's earlier totals are not taken over. Clearing the router's
  traffic statistics changes nothing here.
- **It moves in steps of 10 minutes.** The count is saved that often, to spare the flash, and only a saved value is
  sent. A power cut or a restart can lose the use since the last save: at most 10 minutes plus `interval_s`. The value
  never goes back.
- **At most 24 devices.** The first ones seen keep their place, also when they are away. The log says once when one is
  left out. A phone that changes its MAC address counts as a new device.

The name is the one you gave the device on the router, else the one it reports. A name that is empty or holds an IP or
MAC address shows as "Device" and a random code.

The count is in `/etc/esim_autoswitch/devices.json`, readable by root only. To start again, with new sensors, stop the
publisher, delete that file and start the publisher. Set `device_usage` back to `0` and the sensors leave Home
Assistant; the file stays.

### What is sent

The values above, the profile names, the last 4 digits of each ICCID, your `device_id` and the version of this
project. Event and problem texts are the ones on the admin page and can name a profile or a setting. Home Assistant
and anyone else who can read the broker sees them. The country and the roaming state say roughly where the
router is.

With `device_usage` on, **the names of the devices on your network go to the broker too**, with the mobile data each
used. Their MAC and IP addresses are never sent.

A full ICCID is never sent: any run of 12 or more digits, in a profile name too, is cut to its last 4. The broker
login goes to the broker only when connecting. It is never in a message, a log line or a command line.

### When a value reads unknown

The publisher leaves out a value it does not know. It never sends 0 in its place.

- **The service is stopped**: the active eSIM, network, signal, country, roaming, switching and the state of the
  profile last in use are unknown. Usage stays.
- **Nothing is counted yet**: usage and percentages are unknown.
- **The last signal reading is too old** (13 ticks, 6.5 minutes by default): network and signal are unknown.
- **The serving network is not known, or the service cannot tell yet whether the profile roams**: roaming is unknown.
- **A saved number makes no sense**, such as a signal outside -200 to 0 dBm: that value is unknown.

When messages stop, every entity becomes unavailable after 3 minutes, or after three intervals if that is longer.

### Change the broker or remove the device

Before you change `host`, `port`, `discovery_prefix` or `device_id`, and before you turn this off for good, remove
the device. The broker keeps its description otherwise, and the old device stays in Home Assistant.

```sh
/etc/init.d/esim_autoswitch_mqtt stop
esim-autoswitchd mqtt --remove
```

`--remove` first waits up to 12 seconds for a message that is still being sent. If it tells you to try again, run it
again. Then edit the config and run `/etc/init.d/esim_autoswitch_mqtt restart`.

## Accuracy and limits

- The router's count differs from the carrier's. The router counts the bytes
  on its cellular interface; the carrier bills by its own rules. Keep a margin.
- A power cut loses the count since the last save to flash; `flush_minutes` and
  `flush_mb` set how often the daemon saves. On a clean stop or reboot the
  service saves the count first.
- A switch made outside the daemon can book a tick or more of traffic to the
  wrong profile.
- Turn the stock per-SIM data cap off in the router's cellular settings. The
  stock counter adds every eSIM profile on the slot into one total, so its cap
  acts on the combined use of all profiles, not on the active one. The daemon
  raises the `stock_cap` alert while it is on.
- The daemon counts only while it runs: traffic while it is stopped is not
  counted.
- Two admins using the admin page at once can overwrite each other's changes.
- Seed Profile recovery (`leave_seed 1`) cannot check that the card is idle at
  the moment of the switch, so a profile download that starts just before it is
  not seen. Leave `leave_seed 0` while you install profiles.

## Commands

| Command | What it does |
| --- | --- |
| `esim-autoswitchd status` | Per profile its home country, use, limit, roaming use, cap and next reset; the serving network's country; alerts, and why no profile can be used while `exhausted` is on; a pending switch; config errors. ICCIDs show as their last 4 digits. |
| `esim-autoswitchd log [n]` | The last `n` events (default 20), oldest first, in plain words. ICCIDs show as their last 4 digits. |
| `esim-autoswitchd discover` | A config section for each usable profile on the card, with full ICCIDs. The card's Seed Profile is listed commented out: uncomment it to use it as a plan. |
| `esim-autoswitchd rearm` | Allows one more Seed Profile recovery attempt after `seed_stuck`. The running service applies it on its next tick. Refused (exit 1) when the service is not running, a switch is pending, no attempt has been used, or a request already waits. |
| `esim-autoswitchd rearm --attempt <id>` | The same, only when `<id>` is the current attempt; prints one JSON line. The admin page's Rearm button runs this. |
| `esim-autoswitchd version` | The installed version (`esim-autoswitchd 0.4.0`). |
| `esim-autoswitchd once --dry-run` | One tick, printed as JSON lines: the actions it would take and the events it would log. Writes nothing. Safe beside the running service. |
| `esim-autoswitchd flush` | Copies the live state (RAM) to flash when it is newer. The init script runs it on stop. |
| `esim-autoswitchd mqtt` | Publishes the status for [Home Assistant](#home-assistant) until it is stopped. Its own service runs this. |
| `esim-autoswitchd mqtt --print` | Prints each message as its topic and JSON. Sends nothing. Works while `enabled` is `0`. Shows only the devices already saved. |
| `esim-autoswitchd mqtt --remove` | Deletes the device from Home Assistant. Works while `enabled` is `0`. Stop the publisher first. |

`esim-autoswitchd run` (the default with no command), `once` without
`--dry-run` and `flush` take a lock, so only one of them runs at a time. They
and `rearm` need `nixio`. `once` runs a real tick: stop the service first
(`/etc/init.d/esim_autoswitch stop`).

`mqtt` and `mqtt --remove` need `nixio` too and share a lock of their own, so
the publisher and the daemon never wait for each other.

Exit codes: `0` done; `1` an error, invalid `mqtt` settings included; `2` a bad
command or argument; `3` another copy holds the lock (for `mqtt --remove`: the
publisher still runs).

## Uninstall

```sh
scripts/uninstall.sh root@<router>
```

This stops and disables the services and removes their files. If the Home
Assistant publisher has a broker, the script first removes the device from Home
Assistant. If that fails, for example because the broker is down, it says so and
goes on.

It keeps `/etc/config/esim_autoswitch`, `/etc/config/esim_autoswitch_mqtt` (it
can hold the broker password) and `/etc/esim_autoswitch` (usage state, the count
per device and event log). Add `--purge` to remove those too.

## What the firmware provides

Verified on a GL-X3000 (Spitz AX), firmware 4.8.5, Quectel RM520N-GL modem.

| Need | What exists |
| --- | --- |
| List and switch profiles | A local eSIM service on `127.0.0.1:3456`, proxied by nginx at `/sdk/v1`. It takes a JSON POST: `{"txId":"1","method":"status","env":1}` or `{"txId":"2","method":"enable","iccid":"<iccid>"}`. Other methods: `disable`, `nick`, `delete`, `install`, `progress`, `log`. |
| Byte counters | The cellular interface's counters, on the GL-X3000 `/sys/class/net/rmnet_mhi0/statistics/{rx,tx}_bytes`; the daemon reads these. The modem also has `gl_modem -B <bus> AT AT+QGDCNT?` (LTE) and `AT+QGDNRCNT?` (5G). The stock script `/usr/bin/traffic_statistics` polls those every 10 seconds and keeps one total per SIM slot. |
| Roaming state | `AT+CEREG?` and `AT+C5GREG?` report status `1` (home) or `5` (roaming). `AT+QNWINFO` reports the serving network's MCC and MNC. |
| Native UI pages | A Vue 2 bundle at `/www/views/gl-sdk4-ui-<name>.common.js.gz` plus a menu entry at `/usr/share/oui/menu.d/<name>.json`. Pages use GL.iNet's `gl-*` components and Element UI. |

## Switch test

One `enable` call switches the profile. The data link returns without a reboot or a manual Connect.

Measured over 22 switches between four profiles on a GL-X3000:

| Step | Typical | Slowest |
| --- | --- | --- |
| The card reports the new profile active | 5 s | 50 s |
| Data flows again | 30 to 60 s | 80 s |

If a switch does not complete within `switch_timeout_s` (3 minutes by default), the daemon logs it as failed, skips
that profile for `cooldown_minutes` (1 hour) and switches to the next profile in the list. The failure shows in the Switch log and the profile reads
"Skipped until" on the admin page.

- The daemon keeps its own usage count per profile, because the modem's counters do not reset on a switch.
- It never replaces a real signal reading with the "no service" the modem reports just after a switch.

## Known limits

- GL.iNet has no official SDK for admin panel pages. The page pattern is
  unofficial and a firmware update can break it.
- Most eSIM profiles install only once. This project never deletes a profile.
- A power cut at the moment of a switch, followed by an unreadable card after the restart, can make the daemon
  switch sooner than the configured wait, or count data from before a reset against the new allowance.
- A list of more than 32 profiles cannot be reordered from the page.

## Licence

[MIT](LICENSE)
