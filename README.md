# gl-esim-autoswitch

Usage-based eSIM profile switching for GL.iNet cellular routers.

GL.iNet's stock firmware switches between SIM slots when a data cap is hit. It
does not switch between eSIM profiles on one physical eSIM card. This project
adds that: a limit per profile, separate limits for home and roaming, a reset
day per profile, and a panel in the admin UI.

**Status: not built yet.** The repository holds the verified groundwork below.
This is a community project and is not affiliated with GL.iNet.

## Planned features

- Usage counted per eSIM profile (by ICCID), split into home and roaming.
- A home limit, a roaming limit and a monthly reset day for each profile.
- Automatic switch to the next profile in order when a limit is reached.
- Roaming detected from the modem's registration state, with a manual override.
- A native admin panel page under Applications, next to eSIM Management.

## What the firmware provides

Verified on a GL-X3000 (Spitz AX), firmware 4.8.5, Quectel RM520N-GL modem.

| Need | What exists |
| --- | --- |
| List and switch profiles | A local eSIM service on `127.0.0.1:3456`, proxied by nginx at `/sdk/v1`. It takes a JSON POST: `{"txId":"1","method":"status","env":1}` or `{"txId":"2","method":"enable","iccid":"<iccid>"}`. Other methods: `disable`, `nick`, `delete`, `install`, `progress`, `log`. |
| Byte counters | `gl_modem -B <bus> AT AT+QGDCNT?` (LTE) and `AT+QGDNRCNT?` (5G). The stock script `/usr/bin/traffic_statistics` polls them every 10 seconds and keeps one total per SIM slot. |
| Roaming state | `AT+CEREG?` and `AT+C5GREG?` report status `1` (home) or `5` (roaming). `AT+QNWINFO` reports the serving network's MCC and MNC. |
| Native UI pages | A Vue 2 bundle at `/www/views/gl-sdk4-ui-<name>.common.js.gz` plus a menu entry at `/usr/share/oui/menu.d/<name>.json`. Pages use GL.iNet's `gl-*` components and Element UI. |

## Switch test

One `enable` call switches the profile. The modem re-registers and the data
link returns without a reboot or a manual Connect.

| Step | Service reply | Online again |
| --- | --- | --- |
| Profile 1 to profile 2 | 16 s | 57 s |
| Profile 2 back to profile 1 | 16 s | 32 s |

Two findings shape the design:

- The modem's byte counters do not reset on a switch, and the stock counter adds
  every profile to the slot total. The daemon must attribute bytes to the
  profile that was active when they were counted.
- The eSIM service returns empty replies for a few seconds during a switch. The
  daemon must retry.

## Known limits

- The router's count will differ from the carrier's. Each limit needs a margin.
- GL.iNet has no official SDK for admin panel pages. The page pattern is
  unofficial and a firmware update can break it.
- Firmware 4.10 redesigns the cellular pages. It is untested.
- Most eSIM profiles install only once. This project never deletes a profile.

## Licence

MIT
