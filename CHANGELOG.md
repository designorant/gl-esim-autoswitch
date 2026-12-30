# Changelog

Versions follow [Semantic Versioning](https://semver.org). Before 1.0, a new feature raises the middle number and a fix the last one.

## 0.4.0 - unreleased

- **A plan that ran out is left after 3 minutes instead of 10** (`no_data_minutes`, on by default). This time counts while
  the profile is connected and has an address but passes no data. `outage_minutes` still covers lost coverage. On a link
  that fails half its checks it can cause several switches a day; raise it then. `0` brings the old behavior back.
- **The alert says why no profile can be used.** It said "Every profile has reached its limit." also when all of them were
  only waiting out a cooldown after no service, with data left. The log, the admin page, `status` and Home Assistant now
  name the cause. The alert is still called `exhausted` and comes at the same moments.
- **A nearly dead link no longer keeps the daemon on it.** One answered check used to start `outage_minutes` again. A
  check with service now takes back four times its own length, so the daemon also leaves a link on which about nine checks
  in ten fail. A complete outage takes as long as before, and a patchy link seldom reaches `outage_minutes`.

Upgrading keeps your settings and usage. Run `scripts/install.sh root@<router>` again. The new timer is then on; to turn
it off, add `option no_data_minutes '0'` to the `main` section of `/etc/config/esim_autoswitch`.

## 0.3.0 - 2026-12-28

- **Mobile data per device** in Home Assistant (`device_usage`, off by default): one sensor for each device on your
  network, at most 24. It counts only what a device uses while the router is on mobile data, from the moment you turn it
  on, in steps of 10 minutes. The device names then go to your broker; MAC and IP addresses never do.

Upgrading keeps your settings and usage. Run `scripts/install.sh root@<router>` again. To turn the new sensors on, add
`option device_usage '1'` to `/etc/config/esim_autoswitch_mqtt`.

## 0.2.0 - 2026-12-28

- **Save roaming data** (`save_roaming`, off by default). At home, the daemon moves to the next profile before home use
  eats into a profile's roaming data. When no profile has home data left it stays online and shows a warning. The admin
  page has a switch for it, a "Kept for roaming" state and a line on the Total bar where home data ends.
- **Home Assistant sensors** over MQTT, off by default: usage per profile, network, signal and alerts. They run as their own service.

Upgrading keeps your settings and usage. Run `scripts/install.sh root@<router>` again.

## 0.1.0 - 2026-12-07

First release, for the SIMPoYo eSIM Physical Card in a GL.iNet cellular router. Tested on a GL-X3000 with firmware 4.8.5.

- **Usage per eSIM profile**, in total and while roaming. You can correct either figure by hand.
- **Limits and resets**: a total limit, a roaming cap inside it and a reset date for each profile. Resets repeat monthly
  or every 30 days.
- **Automatic switching** to the next profile in your order when a limit or roaming cap is near, or after a set time without
  service. It also notices a connection that passes no data. A cooldown and an hourly limit stop it switching back and forth.
- **Roaming detection** from the network and each profile's home country, with a manual override.
- **Admin page** in the router's own panel, Applications > eSIM Auto Switch: usage bars, signal, order, limits and recent
  events. Changes save as you make them.
- **Seed Profile recovery**, off by default: leaves the card's Seed Profile once when it has no mobile connection.
- **Command line**: `esim-autoswitchd` shows the status and log, and finds the profiles on the card.
- **Installer** over SSH that puts the old version back if an upgrade fails.
