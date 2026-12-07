# gl-esim-autoswitch

Usage-based eSIM profile switching for GL.iNet cellular routers.

GL.iNet's stock firmware switches between SIM slots when a data cap is hit. It
does not switch between eSIM profiles on one physical eSIM card. This project
adds that: a total limit per profile, a roaming cap inside it, a reset date per
profile, and a page in the admin UI.

**Status: not built yet.** The repository holds the verified groundwork below.
This is a community project and is not affiliated with GL.iNet.

## Requirements

- **A SIMPoYo eSIM Physical Card.** This is the removable card that stores eSIM profiles:
  [product page](https://www.gl-inet.com/en-gb/products/simpoyo-esim-physical-card).
  Do not confuse it with the standard SIMPoYo SIM Card, which is an ordinary data SIM and cannot hold eSIM
  profiles. The names are close and the wrong one is easy to buy.
- **A GL.iNet cellular router that supports the card.** GL.iNet lists the supported models on its
  [eSIM Management](https://docs.gl-inet.com/router/en/4/interface_guide/esim_management/) page. In December 2026
  that list was GL-X3000 (Spitz AX), GL-XE3000 (Puli AX), GL-X2000 (Spitz Plus) and GL-E750V2 (Mudi V2), plus some
  older models depending on their modem. The GL-E5800 (Mudi 7) has a built-in eSIM and treats the card as a regular
  SIM.
- **The card set up and its profiles installed**, following GL.iNet's tutorial:
  [Use eSIM Physical Card with GL.iNet routers](https://docs.gl-inet.com/router/en/4/tutorials/how_to_use_esim_physical_card_with_glinet_routers/).
  This project switches between profiles that are already on the card. It does not buy or install them.
- **SSH access to the router**, to install.

Only the GL-X3000 on firmware 4.8.5 has been tested. Other supported models may differ in modem and interface
names.

## Design mockup

![Design mockup of the eSIM Auto Switch page](docs/mockup.png)

This is a design mockup, not a screenshot of working software. The carriers,
plans, usage figures and dates are sample data.

## Planned features

- Usage counted per eSIM profile (by ICCID), in total and while roaming.
- A total limit, a roaming cap inside it, and a reset date for each profile.
  Resets repeat monthly or every 30 days.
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
