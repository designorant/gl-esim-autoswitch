# Changelog

Versions follow [Semantic Versioning](https://semver.org). Before 1.0, a new feature raises the middle number and a fix the last one.

## 0.2.0 - 2026-12-28

### Added

- **Save roaming data** (`save_roaming`, off by default). At home, the daemon moves to the next profile before home use
  eats into a profile's roaming data. When no profile has home data left it stays online and shows a warning. The admin
  page has a switch for it, a "Kept for roaming" state and a line on the Total bar where home data ends.
- **Home Assistant sensors** over MQTT, off by default: usage per profile, network, signal and alerts. They run as their own service.

Upgrading keeps your settings and usage. Run `scripts/install.sh root@<router>` again.

## 0.1.0 - 2026-12-07

First release: usage counted per eSIM profile, limits, roaming caps and reset dates, automatic switching at a limit or
after an outage, Seed Profile recovery and the admin page.
