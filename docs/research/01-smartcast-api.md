# VIZIO SmartCast local API: the complete map (research 01)

> Research document, written 2026-12-05 for the first driver design. It maps
> the local HTTPS API of VIZIO SmartCast TVs as far as every public source
> and a few harmless live reads allow, with the first target in mind: a 2017
> **VIZIO E65-E1** (firmware of the 11.0 line, exact version in section 0,
> `API_VERSION` `2.3.0-2125.0003`, port 7345). It describes protocols and facts; it copies no code and no long
> text from any source, and every claim carries its source and whether it was
> **seen live on the E65** or comes **from sources only**. Section 13 is the
> ordered checklist to run on the TV once the driver's pairing exists.

All addresses, names and identifiers here are the project's placeholders:
the TV is `10.0.2.160`, its serial number `VIZTEST0000000A`, its UUIDs
(DIID, IFA) `00000000-0000-4000-8000-0000000000B1`, its token
`Zx-TEST-TOKEN-NOT-REAL`, its MAC `00:00:5E:00:53:B1` (Ethernet) and
`00:00:5E:00:53:B2` (Wi-Fi), its cast name "Example TV". Real values live
only in the gitignored `local/`.

## Contents

- [How to read the labels](#how-to-read-the-labels)
- [Sources](#sources)
- [0. The E65 at a glance](#0-the-e65-at-a-glance)
- [1. Transport](#1-transport)
- [2. Pairing](#2-pairing)
- [3. Power](#3-power)
- [4. Key commands](#4-key-commands)
- [5. Inputs](#5-inputs)
- [6. Volume and audio](#6-volume-and-audio)
- [7. Apps](#7-apps)
- [8. Settings: the menu tree](#8-settings-the-menu-tree)
- [9. Device information, discovery, events and polling](#9-device-information-discovery-events-and-polling)
- [10. Differences across eras](#10-differences-across-eras)
- [11. Gotchas from the issue trackers](#11-gotchas-from-the-issue-trackers)
- [12. Feature table for a Control4 TV driver](#12-feature-table-for-a-control4-tv-driver)
- [13. What to verify on hardware once paired](#13-what-to-verify-on-hardware-once-paired)
- [14. Open questions](#14-open-questions)
- [Appendix A. The live reads behind this document](#appendix-a-the-live-reads-behind-this-document)

## How to read the labels

| Label | Meaning |
| --- | --- |
| **LIVE** | Seen on the E65 itself on 2026-12-05 (unauthenticated reads, a TLS handshake, one mDNS query, TCP connects; appendix A lists them all). |
| **LIVE (coordinator)** | Seen on the E65 by the project coordinator the same day (the pairing calls and the first reads). |
| **LIVE-V655** | Seen on the house's second set, a 2021 V655-J09 (one unauthenticated read). |
| **SRC** | From the sources listed below only: code, documentation, issue threads or other people's hardware. Not yet seen on the E65. |
| **SRC-HW** | From a source that states it verified the behaviour on its own hardware (named), not on the E65. |

No authenticated request was made: the pairing token did not exist while
this was written, so everything behind `AUTH` is **SRC** or **SRC-HW** until
section 13 runs.

## Sources

Each source was downloaded into the gitignored
`local/research-private/src/<name>/` and read as data (nothing of it was
run). "None" under licence means the repository carries no licence, so all
rights stay with its author: only facts are taken from it.

| Key | Source | Ecosystem | Licence | What it gave |
| --- | --- | --- | --- | --- |
| EXV | [exiva/Vizio_SmartCast_API](https://github.com/exiva/Vizio_SmartCast_API) `README.md` and its issues | community API document (2016 onward) | none | the original map: ports, envelope, pairing, keys, codesets, status values, types |
| PYV | [raman325/pyvizio](https://github.com/raman325/pyvizio) (`pyvizio/const.py`, `pyvizio/api/*.py`, `pyvizio/__init__.py`, `pyvizio/util/`) and its issues | Python (Home Assistant until 2026.8) | MIT | endpoint tables per device class, key table, app list and app URLs, port probing |
| VZA | [raman325/vizaio](https://github.com/raman325/vizaio) (`docs/protocol-notes.md`, `docs/android-app-findings.md`, `docs/websocket-protocol-notes.md`, `src/vizaio/*.py`, `tests/captured/*.json`) | Python, successor of pyvizio (Home Assistant from 2026.9) | MIT | the most complete modern account: hardware-verified notes on several 2020-2025 sets, a decompile of the official Android app (5.0.0 and 5.3.0), captured payloads |
| HA | [home-assistant/core `homeassistant/components/vizio`](https://github.com/home-assistant/core/tree/dev/homeassistant/components/vizio), its issues and its [documentation page](https://www.home-assistant.io/integrations/vizio/) | Home Assistant | Apache-2.0 | polling design (30 s), pairing flow, field reports from many models |
| OH | [openhab-addons `bundles/org.openhab.binding.vizio`](https://github.com/openhab/openhab-addons/tree/main/bundles/org.openhab.binding.vizio) (`VizioCommunicator.java`, `VizioHandler.java`, `KeyCommand.java`, `VizioDiscoveryParticipant.java`, `README.md`) | openHAB (Java) | EPL-2.0 | poll cadence (10 s power, others only when on), input by CNAME, mDNS TXT keys |
| HSC | [heathbar/vizio-smart-cast](https://github.com/heathbar/vizio-smart-cast) (`index.js`, `README.md`) and its issues | Node.js | MIT | 2017-2018 era payload samples, timers paths, input by name |
| HBV | [JohnWickham/homebridge-vizio](https://github.com/JohnWickham/homebridge-vizio) and npm `homebridge-vizio-smartcast` 0.9.4 | Homebridge | MIT; ISC | Eco-mode hang, hostname `viziocasttv.local` |
| HUB | [DixieChckn/Hubitat `drivers/VizioSmartCastDisplay`](https://github.com/DixieChckn/Hubitat/tree/master/drivers/VizioSmartCastDisplay) | Hubitat (Groovy) | Apache-2.0 (file header) | Quick Start requirement, unique pairing ID per controller |
| ST | [hmin03/vizio-smartthings](https://github.com/hmin03/vizio-smartthings) | SmartThings | GPL-3.0 | nothing new (an early port of EXV's table) |
| RST | [ConnorTroy/smartcast](https://github.com/ConnorTroy/smartcast) (`src/device/mod.rs`, `src/device/remote.rs`) | Rust | MIT | KEYDOWN/KEYUP hold, alternate D-pad codes |
| GO | [0187773933/VizioController](https://github.com/0187773933/VizioController), [Vegasq/vizio-tv-smartcast-api-go](https://github.com/Vegasq/vizio-tv-smartcast-api-go) | Go | Unlicense; none | nothing beyond EXV/PYV |
| NR | [olivervbk/node-red-contrib-vizio-remote](https://github.com/olivervbk/node-red-contrib-vizio-remote), [RichFesler/node-red-vizio-tv-lan-control](https://github.com/RichFesler/node-red-vizio-tv-lan-control) | Node-RED | MIT; MIT | "Quick Start+" naming, status when off |
| CMP | [bitfocus/companion-module-vizio-smartcast](https://github.com/bitfocus/companion-module-vizio-smartcast) | Bitfocus Companion | MIT | nothing beyond PYV |
| C4X | [13mralex/c4-smartcast-tv](https://github.com/13mralex/c4-smartcast-tv) (`smartcast-tv/script.lua`, `commands.lua`, `driver.xml`) | **Control4** (Lua, 2022) | none | proof that a DriverWorks driver reached port 7345 with the legacy `C4:urlPut`/`C4:urlGet`; switched inputs by display name |
| DC | [DriverCentral "Vizio TV" listing](https://drivercentral.io/platforms/control4-drivers/audio-video/vizio-tv/) | commercial Control4 driver | commercial | its power-on strategy (Quick Start, else Wake-on-LAN), OS 3.3.0 minimum |
| HS | [HomeSeer "VizioTV Plugin for HS4" guide](https://plugins.homeseer.com/guides/484_VizioTV%20Plugin%20for%20HS4.pdf) | HomeSeer | commercial | pairing start powers the TV on; 10-minute back-off when unreachable |
| OSC | [evman182/OnScreen](https://github.com/evman182/OnScreen) `DisplaySwitcher/VizioController.cs` | C# | MIT | power and input with retries |
| PS | [chadbaldwin/VizioTVPowershell](https://github.com/chadbaldwin/VizioTVPowershell) | PowerShell | none | nothing beyond EXV |
| LVR | [brewst001/legacy-vizio-remote](https://github.com/brewst001/legacy-vizio-remote) | Android/Linux, 2016 sets | MIT | port 9000 sets need TLS 1.0 |
| KTL | [wolfgangmeyers/vizio-remote](https://github.com/wolfgangmeyers/vizio-remote) `docs/RESEARCH.md` | Kotlin | Unlicense | a key-table disagreement list |
| SWF | [noktirnal42/VizioRemote](https://github.com/noktirnal42/VizioRemote) (`vizio-tv-research.md`, `README.md`) | Swift | MIT | Wake-on-LAN verified on a 2025 set |
| FMV | [andyboulle/free-my-vizio](https://github.com/andyboulle/free-my-vizio) `docs/engineering/TECHNICAL_FEASIBILITY.md`, `docs/TROUBLESHOOTING.md` | Node.js | MIT | power-cycle timing, input CNAME vs name, a 415-item settings crawl |
| SBD | [vindeckyy/smartcast-backdoor](https://github.com/vindeckyy/smartcast-backdoor) `findings.md` | security research, 2025 set | MIT | the other ports, the internal twin of the API, the risk of URL launches |
| CAL | [Calebh101/vizio-smartcast-api](https://github.com/Calebh101/vizio-smartcast-api) `KeyCodes.md` | key survey on one TV | none | per-code observations, codesets 2, 4 and 13 |
| KBA | [kbrown01/VizioApps](https://github.com/kbrown01/VizioApps) | app JSON | none | points at VIZIO's own app files |
| MAN | VIZIO user manual for E50-E3, E60-E3, E70-E3, E50x-E1, E55-E1, **E65-E1**, E55-E2, E43-E2 and E65-E0 (`cdn.vizio.com/manuals/kb/exxexmanual1.pdf`) | vendor manual | VIZIO | sleep and auto-off timers, CEC, Reset & Admin, Mobile Devices |
| ALX | [Amazon developer blog, 2018-11, Wake-on-LAN controller](https://developer.amazon.com/en-US/blogs/alexa/device-makers/2018/11/now-alexa-can-power-on-devices-in-low-power-mode-with-the-wake-on-lan-controller) | vendor announcement | Amazon | VIZIO adopted the Alexa Wake-on-LAN controller |
| CVE | NVD [CVE-2021-27943](https://nvd.nist.gov/vuln/detail/CVE-2021-27943), [CVE-2021-27944](https://nvd.nist.gov/vuln/detail/CVE-2021-27944) | advisories | public | PIN brute force and unauthenticated privileged APIs on 2017-2018 sets |
| DW | `~/c4-tools/reference/docs-driverworks-api/source/includes/35_url/_12-SetOption.md`, `.../37_web_service/_11-urlSetOption.md`, `.../32_serial_network_device/_22-SendWOL.md` | DriverWorks API docs (read only, not quoted) | Snap One | the HTTPS options a driver has, Wake-on-LAN |

Looked for and not found: public Crestron, RTI, URC, Savant or Josh.ai
notes on the SmartCast API (their VIZIO modules are closed or IR-based); the
two commercial Control4 drivers (annex4, Automated Now) publish only feature
lists, and Automated Now's page refused automated reads.

## 0. The E65 at a glance

Everything in this table is **LIVE** from the unauthenticated
`/state/device/deviceinfo` (captured by the coordinator) and from the reads
in appendix A.

| Fact | Value on the E65 |
| --- | --- |
| Model, series, size | `E65-E1`, `SERIES` E, 65 |
| Firmware (`SYSTEM_INFO.VERSION`) | `11.0.120.1-1` |
| `API_VERSION` | `2.3.0-2125.0003` |
| `SETTINGS_ROOT` | `tv_settings` |
| `DEVICE_TYPE` | 0 (a TV; the official app's enum puts `VIZIO_TV` at 0, VZA `android-app-findings.md` §7) |
| `SOC` / `CHIPSET` | 0 / 1; mDNS says `soc=SG`; certificate CN `SX7.prod.vizio.com`; every binary is tagged `SX7A` (Sigma Designs SX7 family) |
| `INPUTS` | `hdmi1`, `hdmi2`, `hdmi3`, `hdmi4`, `comp`, `usb`, `cast`, `airplay`, `watchfree` |
| `SYSTEM_PICTURE_MODES` | Standard, Calibrated, Calibrated Dark, Vivid, Game, Computer |
| `CAPABILITIES` (selected) | `TUNER` false, `RJ45` true, `BT_*` false, `HDR` [1, 2], `VOICE_CAPABLE` false, `MOBILE_VOICE_CAPABLE` true, `YT_DEEPLINK_SUPPORT` true, `AppleTVSupported` true, `AUDIO_2.0_API` true, `BootToSC` true, `CONJURE_SYSTEM_UI` true, `CASTCORE_CAPABLE` false, `GeoLocation` `/system/dynamic/iptolocation` |
| `SCPL_CAPABILITIES` | **absent** (so no `/state_extended`, confirmed by a 404, section 9.4) |
| Binaries | `CONJURE` (the on-screen SmartCast UI), `COBALT` (YouTube), `APPLETV`, `AIRPLAY`, `DAI`, `CIRRENT`, `VIZIONDK`; `ACR`, `SCPL`, `SCTV`, `BLUETOOTH` all `0.0.0` |
| HTTP server | `lighttpd/1.4.35-devel-5250f89`, `x-powered-by: V2SCP`, HTTP/1.1 |
| TLS | TLS 1.2, `ECDHE-RSA-AES256-GCM-SHA384`, RSA 2048 leaf, CN `SX7.prod.vizio.com`, issuer CN `dev.vizio.com` (VIZIO Inc, Irvine), valid 2015-12-04 to 2035-11-29, no subjectAltName, issuer not sent |
| mDNS | `_viziocast._tcp`, instance = cast name, SRV port 7345, host `viziocasttv.local`, TTL 10 s; TXT keys in section 9.2 |
| Open TCP ports | 7345 (API), 8005, 8008, 8009, 8443, 9000, 7000; closed: 7346, 8006, 80, 443 |
| Unauthenticated answers | `/state/device/deviceinfo` and `/state/device/power_mode` answer; `/pairing/start` and `/pairing/cancel` answer, even in standby; `current_input`, `audio/volume`, `name_input`, `/app/current` and `/audio/volume/level` say `REQUIRES_PAIRING` (HTTP 403) |

## 1. Transport

### 1.1 Ports per firmware era

| Port | What | Status |
| --- | --- | --- |
| **7345** | The SmartCast REST API over HTTPS, on firmware 4.0 and later (VIZIO moved it in the March 2018 update, firmware 4.0.x; EXV `README.md` and issue #15; PYV issue #7). HTTPS only, nothing on plain HTTP. | **LIVE**: the E65's API is here. |
| 9000 | The same API on firmware older than 4.0 (2016 sets, the first SmartCast generation; EXV, HSC issue #23, HUB README). Those sets may also need TLS 1.0 (LVR README: an E32-D1 on firmware 2.0.17). | **LIVE**: on the E65, port 9000 is **not** the API: it presents a Google "Cast TV (Vizio)" certificate and ends the handshake with a `handshake_failure` alert (it wants a client certificate), the Cast stack's port. A client that probes 9000 before 7345 would misread it. |
| 7346 | Plain-HTTP twin of the API advertised in mDNS (`hp=7346`). SBD reached it only from inside the TV (loopback, no TLS, no token). | **LIVE**: closed from the LAN. |
| 8005 / 8006 | WebSocket "SCPL bus" advertised in mDNS (`wp`, `wsp`; section 9.3). | **LIVE**: 8005 accepts TCP and closes a plain HTTP GET with no reply; 8006 closed. |
| 8008, 8009, 8443 | Google Cast (Chromecast built-in): 8008 HTTP, 8009 castv2 over TLS, 8443 TLS with the Cast device certificate. | **LIVE**: open; the 8443 certificate is a Cast TV certificate. The E65 did **not** answer an `_googlecast._tcp` mDNS query at that moment (section 9.2). |
| 7000 | AirPlay. | **LIVE**: open. |

A driver should use 7345, offer 9000 only as a manual override for pre-2018
firmware, and identify the API by a successful `GET /state/device/deviceinfo`
(an envelope with `STATUS.RESULT` SUCCESS), never by an open port alone.

### 1.2 TLS

- **LIVE**: TLS 1.2 with ECDHE-RSA-AES256-GCM-SHA384; the leaf certificate's
  CN is `SX7.prod.vizio.com` (the platform name, the same on every set of the
  family), signed by a private VIZIO CA (`dev.vizio.com`) that is in no trust
  store and that the TV does not send. Earlier platforms used CN
  `BG2.prod.vizio.com` (EXV `README.md`, the 2016 Marvell BG2 sets).
- So neither the chain nor the host name can be verified: the client must
  skip both checks. In DriverWorks, `C4LuaUrl:SetOption` documents
  `ssl_verify_peer` and `ssl_verify_host`, both on by default (DW
  `_12-SetOption.md`); both must be turned off for this TV. Its
  `ssl_cacerts` cannot help, since the issuer certificate is never served and
  the CN never matches an address. (Design input, not verified on a
  controller here.)
- Every client surveyed disables verification: PYV (`ssl=False`), OH
  (`SslContextFactory.Client(true)`), HSC (`rejectUnauthorized: false`), HUB
  (`ignoreSSLIssues`), HA (through VZA). C4X used the legacy
  `C4:urlPut`/`C4:urlGet` against 7345 and reported success (**SRC**; what
  the legacy calls verify by default was not checked here).
- A pinned-certificate approach would have to compare the leaf's
  fingerprint, and the leaf is the same for every TV of the platform, so it
  identifies the platform, not the set.

### 1.3 HTTP layer

- Verbs: `GET` to read, `PUT` to write or act; `Allow: GET, PUT, HEAD,
  OPTIONS` (**LIVE**). No POST or DELETE in any source.
- Requests carry `Content-Type: application/json` (EXV); a PUT carries a
  JSON body; a GET needs no body.
- Authentication: a literal header **`AUTH`** with the token as its whole
  value; not `Authorization`, no `Bearer` (EXV; VZA `android-app-findings.md`
  §2 from the app's `SmartCastHeaders`). Pairing calls carry no `AUTH`.
- The official app also sends `VIZIO-SmartCast-Source: SMARTCAST_ANDROID`
  and `User-Agent`; not required (VZA §26).
- Response headers seen (**LIVE**): `Server: lighttpd/1.4.35-devel-5250f89`,
  `x-powered-by: V2SCP`, `CORRELATION_REQUEST_ID: <uuid>`,
  `Access-Control-Allow-Origin: *`, `Vary: Accept`, chunked transfer, and a
  `Date` header (the TV's clock, usable to spot a TV that has lost its
  time). The 2021 V655 answers over HTTP/2 with `lighttpd/1.4.67`
  (**LIVE-V655**); the E65 answers HTTP/1.1.

HTTP status codes do carry meaning, despite EXV's "always 200" note:

| Situation | E65 | Newer sets |
| --- | --- | --- |
| Success | 200, JSON envelope, `RESULT` SUCCESS (**LIVE**) | the same |
| No or bad token | **403** with a JSON envelope, `RESULT` REQUIRES_PAIRING, `DETAIL` "Pairing is required" (**LIVE** on `/audio/volume/level`) | 401 or 403; a token replaced by re-pairing gives a bare 403 (VZA protocol-notes "V1", **SRC-HW**) |
| Route that does not exist | **404** with an HTML body ("Not Found") (**LIVE** on `/state_extended`) | 200 with `RESULT` URI_NOT_FOUND on 2020+ firmware (VZA §V3, **SRC-HW**); an E80-E3 on the same firmware as the E65 answers 404 like it (HA issue #181128) |
| Parser crash or unregistered namespace | 500 with an HTML page (VZA §V4: a JSON `true` where `"TRUE"` was expected; SBD: any unregistered route on a 2025 set) | the same |
| Failure of a valid request | 200 with `RESULT` other than SUCCESS (EXV) | the same |

A driver must therefore read the HTTP status first (403 means "pair again",
404 or 500 with HTML means "this firmware has no such route"), then the JSON
`STATUS.RESULT`.

### 1.4 The JSON envelope

Every answer is one JSON object (EXV; **LIVE** for the shapes below):

| Key | Meaning |
| --- | --- |
| `STATUS` | `{"RESULT": <code>, "DETAIL": <text>}`, always present on a JSON answer. |
| `URI` | the path that was asked (echoed). |
| `ITEMS` | array of items (menu reads, state reads). |
| `ITEM` | a single item, used by pairing answers, `/app/current` and the flat `/audio/volume/*` reads (**LIVE** for pairing; VZA captures for the rest). |
| `PARAMETERS` | echo of the request options: `FLAT`, `HELPTEXT`, `HASHONLY` (strings "TRUE"/"FALSE"); on a failed PUT it echoes the body instead (EXV issue #42). How to set these options is undocumented (section 14). |
| `HASHLIST` | array of integers, hashes of the node and its ancestors (EXV samples; VZA captures). |
| `NAME`, `CNAME`, `TYPE`, `GROUP` | describe the node that was read when it is a menu (for example `GROUP` "G_DEVICES", HSC samples). |
| `TIME` | execution time, listed by EXV for early firmware; not seen in later captures. |

Keys and CNAMEs come in mixed case across firmware (`POWER_MODE` and
`power_mode`); compare case-insensitively (VZA §1, **SRC-HW**).

An item carries some of: `CNAME` (stable machine name), `NAME` (display
name), `TYPE`, `VALUE`, `HASHVAL` (integer), `ENABLED`, `HIDDEN`,
`READONLY` (strings "TRUE"/"FALSE"), `ELEMENTS` (choices), and in the static
tree `MINIMUM`, `MAXIMUM`, `CENTER` (EXV; HSC; VZA captures).

Item types known (EXV appendix; VZA captures; EXV issues):

| Type | Use |
| --- | --- |
| `T_MENU_V1`, `T_MENU_X_V1` | a submenu: read its path to get its children |
| `T_LIST_V1` | one of a fixed list; the choices are in the static tree's `ELEMENTS` |
| `T_LIST_X_V1` | a list whose choices are in the dynamic item's own `ELEMENTS` (for example `tv_speakers`) |
| `T_VALUE_V1` | an integer within `MINIMUM`..`MAXIMUM` (volume, bass, lip sync) |
| `T_VALUE_ABS_V1` | an integer slider centred on `CENTER` (balance -50..50) |
| `T_STRING_V1` | a string (current input, headers) |
| `T_ACTION_V1` | an action (blank screen, reboot): fired, not set (section 8.3) |
| `T_DEVICE_V1` | an input in `name_input`: `VALUE` is `{"NAME": <user label>, "METADATA": ""}` |
| `T_INPUT_V2`, `T_LIST_CURRENT_INPUTS_V1` | newer input lists with `CUSTOM_NAME`, `INPUT_TYPE`, `SELECTED`, `VISIBLE`, CEC fields (section 5) |
| `T_VALUE_V1` (state) | `power_mode` |
| `T_VIZIO_DEVICE_INFO_V1` | deviceinfo |
| `T_APP_V1` | `/app/current` |
| `T_JSON_OBJECT_V1`, `T_BOOLEAN_V1` | flat volume reads |
| others listed by EXV | `T_PIN_V1`, `T_IP_ADDRESS_V1`, `T_MAC_ADDRESS_V1`, `T_MATRIX_V1`, `T_HEADER_V1`, `T_ROW_V1`, `T_APS_V1`, `T_AP_V1`, `T_PASSWORD_V1`, `T_SOFTAP_CONFIG_V1`, `T_LIST_PAIRED_DEVICES_V1`, `T_TEST_CONNECTION_V1`, `T_IETF_2822_STRING_V1`, `T_DATE_V1`, `T_LIST_CEC_DEVICE_V1`, `T_CEC_DEVICE_V1`, `T_MANUAL_IP_CONFIG_V1`, `T_UPDATE_INFO_V1`, `T_ARRAY_V1`, `T_EMAIL_V1`, `T_LIST_VALUES_V1`, `T_HIDDEN_NETWORK_V1`, `T_DST_LIST_V1`, `T_UNKNOWN_V1`, `T_NO_TYPE_V1` |

### 1.5 `STATUS.RESULT` values

The official app's enum (VZA `android-app-findings.md` §5) is the most
complete list; EXV lists the same names in lower case for early firmware.

| `RESULT` | Meaning | Source |
| --- | --- | --- |
| `SUCCESS` | done | all; **LIVE** |
| `FAILURE` | refused without detail; typical for an input given in the wrong form on newer firmware, or a key the set lacks | EXV issue #36; VZA §V2 |
| `URI_NOT_FOUND` | route not exposed on this firmware (newer firmware; the E65 uses HTTP 404 instead) | VZA §V3 |
| `REQUIRES_PAIRING` | no or unknown token (HTTP 403 on the E65) | **LIVE** |
| `INVALID_PARAMETER` | malformed body, a missing `HASHVAL`, a `VALUE` the item does not take | EXV; VZA §13, §29 |
| `HASHVAL_ERROR` | the `HASHVAL` is not the item's current one | EXV issues #4, #12, #22; VZA §17 |
| `VALUE_OUT_OF_RANGE` | outside the item's range (also: PIN out of range) | EXV; VZA §33 |
| `READ_ONLY_ERROR` | the item cannot be written | VZA §5 |
| `PROXY_ERROR` | a `MODIFY` sent to an action item on newer firmware | EXV issue #42; VZA §29 |
| `TYPE_ERROR` | wrong JSON type in a flat volume body | VZA §31 |
| `BLOCKED` | a pairing is already in progress | EXV; HSC `index.js`; VZA §5 |
| `PAIRING_DENIED` | wrong PIN (the SCPL layer also has a numeric code 13 for it) | EXV; VZA §5 |
| `CHALLENGE_INCORRECT` | the challenge does not match (also seen when the PIN is sent as a number instead of a string) | EXV; EXV issue #15 |
| `MAX_CHALLENGES_EXCEEDED` | too many wrong PINs; the TV imposes a wait | EXV; VZA §5 |
| `TOO_MANY_PAIRED_DEVICES` | the TV's pairing list is full (the limit is unknown) | VZA §5 |
| `REQUIRES_SYSTEM_PIN`, `REQUIRES_NEW_SYSTEM_PIN` | the TV's parental/system PIN gates the action | EXV; VZA §32 |
| `ABORTED`, `BUSY` | the TV is busy or the action was cut short | EXV; VZA §5 |
| `NET_WIFI_*`, `NET_IP_*`, `NET_UNKNOWN_ERROR` | network setup results (soundbar Wi-Fi provisioning; never needed by a TV driver) | EXV; VZA §32 |

### 1.6 `HASHVAL`: optimistic concurrency on writes

- Every write of a menu item is a PUT to the item's own path with
  `{"REQUEST": "MODIFY", "VALUE": <value>, "HASHVAL": <current HASHVAL>}`
  (EXV; PYV `api/item.py`; OH constants).
- The `HASHVAL` to send is the one of the **current** state of that same
  item, read just before; not the target's, not the list's (EXV issues #4,
  #12; VZA `android-app-findings.md` §1, **SRC-HW**: sending the target
  value's hash gives `HASHVAL_ERROR`, omitting it `INVALID_PARAMETER`).
- It is an opaque, deterministic tag the TV computes from the item's content
  and identity; it changes when the value changes and returns when the value
  returns; it cannot be computed by a client (VZA §1, §17, **SRC-HW**). So
  every write costs a GET and a PUT.
- Older sets did not check it (EXV issue #22, "older Vizio sets didn't verify
  this"); whether the E65 checks it is on the checklist.
- A successful PUT answers with the item's new `HASHVAL` (VZA §32, §34), so a
  driver can chain writes without a second GET.
- On `HASHVAL_ERROR` or `INVALID_PARAMETER` (the value changed in between,
  for example from the remote), read again and retry once (VZA §13; the
  official app never retries, VZA `android-app-findings.md` §8).
- Pairing, `/key_command/`, `/app/launch`, `/state/*` and the flat
  `/audio/volume/*` take no `HASHVAL` (VZA §1).

### 1.7 Rate, connection and timing limits

- No documented limit. The official app sends requests freely, one
  coroutine each, with timeouts of 2 s (connect), 3 s (write) and 10 s (read),
  and no retries (VZA §25, `android-app-findings.md` §4, §8).
- Several reports of a TV that stops acting on commands (while still
  answering SUCCESS) after bursts of GET+PUT, cured by opening the official
  app or unplugging the TV (PYV issues #175, #118 for a soundbar). VZA reads
  them as device saturation and keeps one request in flight per device
  (pyvizio's semaphore, VZA §17, §20). DriverWorks offers
  `C4:urlSetOption("max_host_connections", 1)` (DW `_11-urlSetOption.md`),
  which fits.
- The official app polled `power_mode` every second in 2017 (EXV issue #3,
  from the author's traffic capture); OH polls every 10 s; HA every 30 s; HS
  waits 10 minutes between attempts while a TV does not answer.
- After a power-on the API may be unavailable for a moment (FMV
  `TROUBLESHOOTING.md`); FMV saw the home screen 0.4 to 1.5 s after power-on
  on a 2021+ set (**SRC-HW**).
- `KEYLIST` length: the app sends long lists unchunked (VZA §19); 15 keys in
  one PUT worked on a 2020+ TV (VZA §V2); a soundbar dropped every key past
  the fourth (VZA §33). D-pad keys sent in one list are dropped while a menu
  animates (EXV issue #8, 2017 firmware).

### 1.8 When the TV is off: standby, power modes, waking it

**What answers in standby on the E65.** The coordinator saw, with the TV in
an empty room and off: `power_mode` answering 0, and `/pairing/start` and
`/pairing/cancel` answering SUCCESS (**LIVE (coordinator)**). The TV also
answered mDNS while `power_mode` read 0 (**LIVE**, 03:35 UTC). So the E65's
network stack and API stay up in standby, which is what VIZIO's "Quick Start"
power mode does. The 2016-era note that "the API server turns off when the
set sleeps" (EXV "Turning Set on From Sleep") describes Eco mode and early
firmware, not this TV as configured.

**Strong observation, not yet proven: `/pairing/start` can wake the E65 from
standby** (observed once, 2026-12-05). With nobody in the room and the TV
off, `power_mode` read 0 before and around the coordinator's
`/pairing/start`, read 1 a few minutes later right after `/pairing/cancel`,
and read 0 again at 03:31 and 03:42 UTC: the TV woke to show the PIN, then
went back to standby by itself after the cancel. HS states the same as a
general behaviour ("they will also power on when the pairing process is
started"). Two consequences: the driver must **never** call
`/pairing/start` except on an explicit dealer click (it lights the screen
and shows a PIN in the room), and it hints at a way to power the TV on
without a token (a PIN on screen is not an acceptable power-on, but it shows
the TV listens and can wake). Section 13 checks both under control.

**Power modes** (System > Power Mode on the TV):

| Mode | Behaviour | Source |
| --- | --- | --- |
| Eco Mode | the factory default; standby under 0.5 W; the TV drops off the network when off, so nothing on the network can turn it on (no API, no Wake-on-LAN) | VIZIO E-series manuals (sibling model E40-D0, same wording family; MAN lists the setting); HA docs; HUB README; HS guide; HBV issue #1 (the display "disconnects from WiFi when powering off") |
| Quick Start | higher standby power; the TV keeps the network up, "powers on faster" and "automatically powers on when casting content"; network power-on works | same manuals; HA docs ("Set the power mode to Quick Start to be able to turn the device on"); NR READMEs (newer menus call it "Quick Start+") |
| no Power Mode menu | some newer models have no such setting; DC says it then uses Wake-on-LAN after pairing, "when the device is in deep sleep" | DC listing |

The setting is itself readable and writable through the API at
`/menu_native/dynamic/tv_settings/system/power_mode` (the official app's
route `GET_SET_TV_POWER_MODE`, VZA `android-app-findings.md` §6); its value
reads "Quick Start" on a 2021+ set (VZA `tests/captured/state_extended.json`,
`POWER_MODE.VALUE`). DC's driver offers an action that switches the TV to
Quick Start. Soundbars use `audio_settings/system/eco_power`. Whether the
E65's path and values match is on the checklist (**SRC**).

**Ways to turn the TV on from standby**, best first:

1. **The power-on key over the API**, `PUT /key_command/` with
   `{"KEYLIST":[{"CODESET":11,"CODE":1,"ACTION":"KEYPRESS"}]}` and the token,
   while the TV is in Quick Start standby. Every integration surveyed relies
   on it (PYV, VZA, HA, OH, HUB, HSC, OSC); FMV powered a 2021+ set back on
   after 125 s of standby at the first attempt (**SRC-HW**). On the E65 the
   API is up in standby (**LIVE**), so this should work; the checklist
   confirms it and measures the time to `power_mode` 1.
2. **Wake-on-LAN magic packet** to the TV's MAC, the fallback for a TV whose
   API sleeps deeper (long standby, newer models without a Power Mode
   menu). EXV documents it ("send a WoL magic packet ... not supported in Eco
   mode"); CAL recommends it before the power keys; SWF powered a 2025 set
   on with it "from sleep (not in Eco mode)" (**SRC-HW**); DC uses it; VIZIO
   adopted Amazon's Wake-on-LAN controller in 2018 (ALX). The E65 advertises
   both of its MACs in mDNS (`eth=` and `wifi=`, **LIVE**), so the driver can
   learn them without auth. Wake-on-LAN over Wi-Fi is unreliable in general
   (802.11 interfaces rarely keep the link in low power); the E65 is wired
   (`RJ45` true). Not verified on the E65 (checklist). DriverWorks documents
   `C4:SendWOL` (DW `32_serial_network_device/_22-SendWOL.md`).
3. **`/pairing/start`**: wakes the panel (observation above) but shows a PIN;
   not a power-on method, listed so nobody uses it as one.
4. **Casting**: in Quick Start the TV powers on when content is cast (the
   manuals); a castv2 `LAUNCH` on port 8009 is unauthenticated (SBD). The
   E65 has the Cast ports open but did not advertise `_googlecast._tcp` when
   asked (section 9.2). Heavy to implement in Lua; noted, not proposed.
5. **HDMI-CEC** from a connected source (One Touch Play), outside this API.
6. **IR**: works from Eco mode too; outside this API, and a project decision.

In Eco mode only 5 and 6 can turn the TV on.

**Auto power-off.** The TV turns itself off after 10 minutes without a video
or audio signal by default (MAN, "Auto Power Off"; HSC exposes
`timers/auto_power_off_timer` with "10 minutes" and "Off"). A driver that
sees the TV go off by itself should not take it for an error.

## 2. Pairing

**Flow** (no `AUTH` header on any pairing call):

1. `PUT /pairing/start` with `{"DEVICE_ID": "<id>", "DEVICE_NAME": "<name>"}`.
   Answer (**LIVE (coordinator)**): `ITEM` with `CHALLENGE_TYPE` 1 and
   `PAIRING_REQ_TOKEN` (an integer). A four-digit PIN appears on the TV
   ("at the top of your TV", HA docs).
2. `PUT /pairing/pair` with `{"DEVICE_ID": "<same id>", "CHALLENGE_TYPE": 1,
   "RESPONSE_VALUE": "<PIN as a string>", "PAIRING_REQ_TOKEN": <integer>}`.
   Answer: `ITEM` with `AUTH_TOKEN` (a short alphanumeric string, about ten
   characters in the issue samples) (EXV; PYV `api/pair.py`; OH; **SRC**).
3. `PUT /pairing/cancel` to abandon. Two body shapes circulate: EXV sends
   `DEVICE_ID`, `CHALLENGE_TYPE`, `RESPONSE_VALUE` "1111" and
   `PAIRING_REQ_TOKEN`; PYV sends `DEVICE_ID` and `DEVICE_NAME`. The
   coordinator's cancel answered SUCCESS (**LIVE (coordinator)**). The
   official app always cancels before pairing again (VZA
   `android-app-findings.md` §9).

**Details:**

- `CHALLENGE_TYPE` 1 means "a PIN shown on screen" (**LIVE**); no other value
  is documented for TVs. Soundbars pair without a token in practice and
  answer a fixed PIN "0000" (PYV `pair()`).
- `RESPONSE_VALUE` must be a JSON string; a number gives
  `CHALLENGE_INCORRECT` (EXV issue #15). Leading zeros must be kept.
- `DEVICE_ID` is any string in practice: PYV and HA use "pyvizio", OH and HUB
  a number sent as a string, the official app a stable per-install id (VZA
  §18; `android-app-findings.md` §2). The token is bound to it: pairing again
  with the same `DEVICE_ID` replaces the old token at once (the old one then
  gets HTTP 403), with no cooldown (VZA protocol-notes "V1", **SRC-HW**).
  Different ids coexist; HUB tells users to give each controller its own id.
  So the driver must use a stable id of its own per TV and controller (HA's
  shared "pyvizio" makes two HA installs revoke each other).
- `DEVICE_NAME` is what the TV lists under System > Mobile Devices (OH
  README; MAN, "Paired Mobile Devices").
- PIN lifetime: undocumented. HUB: "only appear for a short time"; a second
  `/pairing/start` while a PIN shows answers `BLOCKED` until the PIN clears
  (HSC `index.js`); VZA says an abandoned pairing can stay open until a
  reboot (VZA §12). Measure on the E65 (checklist).
- Errors to surface (none should be retried automatically, VZA
  `android-app-findings.md` §5): `PAIRING_DENIED` (wrong PIN),
  `CHALLENGE_INCORRECT`, `MAX_CHALLENGES_EXCEEDED` (wait), `BLOCKED`
  (pairing already open), `TOO_MANY_PAIRED_DEVICES`, `INVALID_PARAMETER`.
- Other routes in the official app: `PUT /pairing/unpair` and
  `PUT /pairing/challenge_complete` (VZA §6); bodies unknown. An unpair would
  let the driver remove its own pairing when deleted; untested.
- Side effect: `/pairing/start` lit the E65's screen from standby (section
  1.8).

**Token lifetime and revocation:**

- No expiry, no refresh, a plain bearer token; persist it as is (VZA §18,
  `android-app-findings.md` §2; no client surveyed has refresh logic). EXV
  issue #40 ("AUTH_KEY Expiration") has no report of one expiring.
- It ends when: the same `DEVICE_ID` pairs again; the user deletes the entry
  under Mobile Devices (MAN); a factory reset (Reset & Admin > Reset to
  Factory Settings, MAN; VZA §18). After a revocation the API answers 403;
  HA then starts a "reauth" pairing (HA `config_flow.py`); HS marks the TV
  "unpaired" rather than offline.
- Firmware updates: no report of a token lost to an update; the 2018 port
  change did force clients to reconnect (and HS to re-pair) (PYV issue #7; HS
  guide).
- How many devices can pair: unknown; the TV can refuse with
  `TOO_MANY_PAIRED_DEVICES`.
- Security: the PIN has 10,000 values and 2017-2018 sets were found
  brute-forceable (CVE-2021-27943, P65-F1 and E50x-E1); the token is a
  bearer secret: store it out of logs and the project's files.

## 3. Power

| Function | Request | Status |
| --- | --- | --- |
| Read state | `GET /state/device/power_mode` → `ITEMS[0]` `CNAME` power_mode, `TYPE` T_VALUE_V1, `VALUE` 1 (on) or 0 (standby) | **LIVE**: answers without a token (EXV marked it authenticated in 2017; the E65 does not require it); both values seen by the coordinator |
| On | key `(11, 1)` | **SRC** (section 1.8) |
| Off | key `(11, 0)` | **SRC** |
| Toggle | key `(11, 2)` | **SRC** |
| Power mode setting | `system/power_mode` (section 1.8) | **SRC** |
| Picture off, sound on | `blank_screen` action (section 8.3) | **SRC** |
| Reboot | `admin_and_privacy/soft_power_cycle` action ("Reboot TV", EXV issue #42, newer menus); `support/restart_tv` on newer firmware (other open-source clients; file not yet cited); on the E65 an action "Reboot TV", the first item of the on-screen System menu, under a CNAME not yet read (see below) | paths **SRC**; the E65's menu item **LIVE (owner, 2026-12-06)** |

- Reboot on the E65-E1 (firmware 11.0, API 2.3): the owner saw "Reboot TV"
  as the first item of the TV's System menu (2026-12-06), while the driver's
  probe found neither `system/soft_power_cycle` nor
  `admin_and_privacy/soft_power_cycle` (both absent). Its CNAME cannot be
  read without the controller's token, so the driver tries the fixed paths
  (those two and `support/restart_tv`), then reads the listings of
  `system`, `admin_and_privacy` and `support` (static tree, then dynamic) and
  adopts the one `T_ACTION_V1` whose `NAME`, trimmed and case-folded, is
  exactly "reboot tv", "restart tv", "reboot", "restart" or "soft power
  cycle", never one whose `NAME` or `CNAME` holds reset, factory, clear,
  update, delete or erase, and none when two match (`vz.actions`,
  `actions.restart_rule`). The CNAME it adopts shows in Diagnostics
  ("menu restart: system/<cname>, T_ACTION_V1"); record it here once seen.
- `power_mode` reflects the panel: 0 in standby, 1 when on, matching the
  observation of section 1.8 (coordinator). Whether it is 1 during the
  pairing wake, during blank screen (VZA §29: it stays 1) and during the
  first seconds of boot is on the checklist.
- Discrete on and off exist; a user report of "power on turning the TV off"
  (PYV issue #163, an M658-G1) traced to the CLI's toggle; check that `(11,1)`
  never turns the E65 off.
- mDNS carries `pwr=3` (**LIVE**, TV in standby); its meaning is unknown
  (perhaps the power mode or state); compare on and off (checklist).
- Timing: see section 1.7.

## 4. Key commands

`PUT /key_command/` with `{"KEYLIST": [{"CODESET": c, "CODE": k, "ACTION":
"KEYPRESS"}, ...]}` and the token (EXV). The trailing slash is part of the
path in every source. Several keys may go in one list and run in order
(section 1.7).

**`ACTION`:** `KEYPRESS` (press and release), `KEYDOWN`, `KEYUP` (EXV). The
official app only ever sends `KEYPRESS` (VZA §19). RST implements a hold as
`KEYDOWN`, a wait, then `KEYUP` (for example volume up held 5 s); VZA found
that `KEYDOWN`/`KEYUP` are accepted but that the long-press behaviours of the
physical remote (for example holding mute for blank screen) are not
triggered through this API (VZA §29). Whether a held volume key repeats on
the E65 is unknown: if it does, it gives Control4 ramping; if not, the driver
repeats `KEYPRESS` itself. A `MODIFIER` field exists for codeset 1 ("key
modifier") and is named for two audio keys (EXV "Additional Remote Codes").

**Codesets** (EXV): 0 ASCII, 1 key modifier, 2 transport, 3 D-pad, 4 nav,
5 audio, 6 video, 7 input, 8 channel, 9 color, 10 launch, 11 power, 12 3D,
13 CC, 14 factor.

**The code table.** "Agree" lists the sources that give the same code;
conflicts are spelled out. Nothing here is verified on the E65 yet; section
13 walks the table on the TV.

| Codeset, code | Meaning | Sources and notes |
| --- | --- | --- |
| 0, n | the ASCII character with code n (text entry: `A` = 65, `5` = 53, space = 32; backspace 8, tab 9, return 13, escape 27) | EXV; CAL; VZA `send_text`; EXV issue #38 (search typing works). Digits for channels or PINs are 48-57. VZA's `NUM_0`..`NUM_9` as `(0, 0)`..`(0, 9)` are control characters, rejected by tuner-less sets; VZA's own notes say to use 48-57. EXV's table writes space as 52, which contradicts ASCII (32): use 32 |
| 2, 0 | seek forward / fast forward | EXV issue #8; PYV; OH; HSC; RST; VZA; CAL (2,5 and 2,8 also go forward) |
| 2, 1 | seek back / rewind | same (the app's enum names it `TRANSPORT_FAST_REVERSE`, VZA `android-app-findings.md` §3); CAL: 2,6 and 2,7 also rewind |
| 2, 2 | pause (some sets: play/pause toggle) | PYV; OH; EXV issue #8 ("toggle play/pause") |
| 2, 3 | play | PYV; OH; HSC |
| 2, 9 | closes the stream (stop?) | EXV issue #8; CAL "unknown, pause-like" |
| 2, 10 / 2, 11 | next / previous | CAL |
| 3, 0 / 3, 1 / 3, 2 / 3, 7 / 3, 8 | down / left / OK / right / up | all sources agree |
| 3, 3 / 3, 4 / 3, 5 | alternate up / left / right | RST (`UpAlt`, `LeftAlt`, `RightAlt`); PYV and OH have `LEFT2` = (3, 4) |
| 4, 0 | back | all; CAL: 4,1 also back |
| 4, 3 | **conflict**: SMARTCAST (PYV, OH, HSC, RST), home (KBA issue table in HSC issue #11), EXIT (VZA); EXV issue #8: "exit (probably)" | test |
| 4, 4 | **conflict**: closed-captions toggle (PYV `CC_TOGGLE`, OH, HSC `cc()`, EXV issue #8) vs GUIDE (VZA); CAL: unknown | test |
| 4, 5 | home or exit | CAL |
| 4, 6 | info (status bar overlay) | PYV; OH; EXV issue #8; CAL |
| 4, 8 | menu (settings panel) | PYV; OH; HSC; EXV issue #8; CAL |
| 4, 15 / 4, 16 | home: SmartCast home, switches to the CAST input and closes streams | PYV `HOME` (4,15); OH; EXV issue #8 (2017 firmware); CAL |
| 4, 17 | **danger on 2017 firmware: starts store demo mode** (about 10 s to cancel) per EXV issue #8; "options" on a newer set (CAL) | never send to the E65; leave it out of the driver |
| 5, 0 / 5, 1 | volume down / up | all agree |
| 5, 2 / 5, 3 / 5, 4 | mute off / mute on / mute toggle | EXV; PYV; OH; HSC; RST; the app's enum order (VZA `_keys.py`). On 2020+ TVs all three toggle (VZA §V6, CAL); OH warns "may only work as a toggle". Discrete behaviour on the E65 unknown |
| 5, 5 / 5, 6 | audio MTS / MTS cycle (with a `MODIFIER`) | EXV; `FAILURE` on a 2020+ TV (VZA §V6) |
| 6, 0 | picture mode (cycle) | EXV; PYV `PIC_MODE`; OH |
| 6, 1 | wide mode | EXV; OH |
| 6, 2 | wide cycle / picture size | EXV; PYV `PIC_SIZE`; OH |
| 7, 1 | input: opens the input list or cycles inputs; PYV sends it twice ("the first press only opens the overlay"); a no-op on a 2020+ budget TV (VZA §V7); "doesn't work" in EXV issue #18 | test; inputs are better set directly (section 5) |
| 8, 0 / 8, 1 / 8, 2 | channel down / up / previous | EXV; PYV; OH; HSC; the E65 has no tuner (`TUNER` false), so these may act only inside apps or WatchFree+ |
| 9, 0 | EXIT | PYV; OH; HSC; RST; KBA table; but EXV names codeset 9 "Color"; test |
| 10, n | launch codeset: nothing found for n = 0..50 | EXV issue #8 |
| 11, 0 / 11, 1 / 11, 2 | power off / on / toggle | all agree |
| 13, 0 / 13, 1 | closed captions toggle | CAL |
| 14..16 | factor: `FAILURE` for every code tried on a 2020+ TV | VZA §V7 |

The official Android app's enum holds 156 keys (12 transport, 5 D-pad, 7
audio, 17 navigation, 105 ASCII, 4 channel, 3 power/picture, 3 input), all
`KEYPRESS` (VZA `android-app-findings.md` §3); only some are named in public
sources.

C4X's Control4 driver mapped BACK to (8, 2) and INFO to (0, 0); both
disagree with every other source.

## 5. Inputs

| Function | Request | Status |
| --- | --- | --- |
| List inputs | `GET /menu_native/dynamic/tv_settings/devices/name_input` | **SRC**; answered `REQUIRES_PAIRING` without a token (**LIVE (coordinator)**) |
| Current input | `GET /menu_native/dynamic/tv_settings/devices/current_input` | same |
| Set input | `PUT` the same `current_input` path with `{"REQUEST": "MODIFY", "VALUE": "<input>", "HASHVAL": <current_input's HASHVAL>}` | **SRC** |
| Input menu (newer) | `GET .../devices` (children per input, plus `current_input` and, on 2020+, `current_inputs`) | **SRC** |
| Rename and hide (newer) | `system/manage_input_list/rename/<cname>`, `.../hide` | **SRC** (VZA, FMV crawl); 2017 path unknown |

**`name_input`** returns one `T_DEVICE_V1` item per input: `CNAME`
(`hdmi1`, `comp`, `cast`), `NAME` (the fixed label "HDMI-1", "COMP",
"CAST"), `VALUE.NAME` (the user's label, empty when not renamed, for example
"BLU-RAY"), `VALUE.METADATA`, and `READONLY` "TRUE" on `cast` (EXV issue #4
and HSC samples from 2017-era sets). It includes inputs the user hid (PYV
issue #14). The E65's deviceinfo lists `hdmi1`..`hdmi4`, `comp`, `usb`,
`cast`, `airplay`, `watchfree` (**LIVE**): so AirPlay and WatchFree+ count as
inputs. On some 2020+ firmware `name_input` comes back with no items at all
(HA issue #133922, a P65Q9-H1), and the inputs must be read from `devices`.

**`current_input`** returns one `T_STRING_V1` item, `VALUE` the input's
fixed `NAME` ("HDMI-1"), even when the user renamed it (VZA §V2, PYV issue
#14); for the app input it reads "CAST" on older sets and "SMARTCAST" on
newer ones (HSC; VZA captures). Its `ENABLED` is "FALSE", `HIDDEN` "TRUE".

**`devices`** on 2018+ firmware lists the visible inputs as `T_INPUT_V2`
items with `CUSTOM_NAME`, `INPUT_TYPE`, `SELECTED` (true for the current
one), `METADATA` (PYV issue #14), and on 2020+ firmware a
`T_LIST_CURRENT_INPUTS_V1` item `current_inputs` whose entries carry
`CNAME`, `NAME`, `CUSTOM_NAME`, `INPUT_TYPE` (0 physical, 1 app-like such as
WatchFree+ and AirPlay, 2 HDMI-CEC devices such as "Recorder 1", "Tuner 1",
"Audio System"), `ENABLED`, `VISIBLE`, `HIDEABLE`, `READONLY`, `SELECTED`, and
for CEC devices `PHYSICAL_ADDRESS` and `VENDOR_ID` (EXV issue #36). The V655
lists those CEC names among its `INPUTS` (**LIVE-V655**); the E65 lists none
(**LIVE**). Whether the E65 has `devices` with `T_INPUT_V2` items is on the
checklist: it would give the list, the labels and the current input in one
read.

**Which value to send when setting:**

| Firmware | `NAME` ("HDMI-1") | `CNAME` ("hdmi1") | user label |
| --- | --- | --- | --- |
| 2016-2018 lines, including an M65-D0 on exactly the E65's firmware (section 0) | works | works | no |
| 2019+ with the new UI (V505-J09, M50Q7-J01, a 2021+ VHD24M, FMV's set) | `FAILURE` | works | `HASHVAL_ERROR` |

(EXV issue #36 and its comments; HA issue #83689; PYV issue #140; VZA §V2,
**SRC-HW**; FMV.) So the driver sends the **CNAME**, which every firmware
accepts. The `HASHVAL` is `current_input`'s, read just before (EXV issues
#4, #12). The PUT can return before the switch completes: a read right after
may still show the old input (HSC README).

**The app input.** Launching an app switches to the `cast` input by itself;
switching away from it closes the app, and switching back does not reopen it
(HS guide). Soundbars set inputs by `NAME`, the opposite of TVs (VZA §34).

## 6. Volume and audio

| Function | Request | Status |
| --- | --- | --- |
| Read volume | `GET /menu_native/dynamic/tv_settings/audio/volume` → `T_VALUE_V1`, 0..100 | **SRC**; `REQUIRES_PAIRING` without token (**LIVE (coordinator)**) |
| Set volume (menu) | `PUT` the same path, `{"REQUEST":"MODIFY","VALUE":<int>,"HASHVAL":<h>}` | **SRC** (HSC; OH; PYV) |
| Read mute | `GET .../audio/mute` → `T_LIST_V1`, "Off"/"On" | **SRC** |
| Step | keys `(5, 1)` / `(5, 0)`, n times in one `KEYLIST` | **SRC** |
| Mute | keys `(5, 3)` on, `(5, 2)` off, `(5, 4)` toggle (section 4) | **SRC** |
| Flat read | `GET /audio/volume/level` → `ITEM` `T_JSON_OBJECT_V1` `{"LEVEL": n, "MUTE": bool}`; `GET /audio/volume/mute` → `T_BOOLEAN_V1` | **LIVE**: the route exists on the E65 (403 `REQUIRES_PAIRING`, not 404); shape **SRC-HW** (VZA §31, a VHD24M) |
| Flat set | `PUT /audio/volume/level` `{"LEVEL": n}`; `PUT /audio/volume/mute` `{"MUTE": true}` (idempotent); `PUT /audio/volume/increase` or `/decrease` `{"STEP": n}` (in the body: the `?STEP=` query form moves by 1 whatever n) | **SRC-HW** (VZA §31) |

- **Range**: 0..100 for TVs (static tree `MINIMUM` 0, `MAXIMUM` 100 in VZA's
  capture; the app clamps to 100). Soundbars read 0..31 but declare a
  different range (VZA §10, §33).
- **Which surface the E65 offers.** The official app chooses the flat
  "volume API V2" when `API_VERSION` is at least `2.0.0-2031.0014`, comparing
  the digits character by character (VZA §31, a port of the app's
  `DeviceInfoAnalyzer`). The E65's `2.3.0-2125.0003` passes that test, and its
  `/audio/volume/level` route exists (**LIVE**), so both surfaces should
  work; the checklist confirms. The flat level read returns level and mute in
  one request, the cheapest volume poll. The app's newest release (5.3.0)
  dropped the flat family and uses keys only (VZA `android-app-findings.md`
  §11): the menu leaf remains the long-term-safe read.
- Read the **leaf** (`audio/volume`), not the `audio` collection: some
  firmware omits `volume` from the collection (HA issue #179254 and three
  earlier reports; VZA §30).
- Mute state cannot be changed in standby on a 2021+ set (keys and flat PUT
  both inert), while volume can (VZA §31, **SRC-HW**).
- With an ARC soundbar or the TV speakers off, the TV's volume commands may
  do nothing or behave erratically (HUB "Known Issues"; HS guide).
- **Other audio items** seen in the 2017-era and modern trees (VZA captures
  of a 2021+ TV; EXV; HSC; values as listed there): `tv_speakers`
  (`T_LIST_X_V1`: "TV speakers" / "Optical/Analog Audio Out" on that set;
  other sets may offer other choices, read from the item), `surround_sound` (Virtual:X, On, Off),
  `volume_leveling` (Off, On), `balance` (-50..50), `bass` and `treble`
  (-12..12), `lip_sync` (0..20), `digital_audio_out` (Auto, PCM, Digital; a
  2017 set listed Auto, PCM, Dolby D, Bitstream, EXV issue #8),
  `analog_audio_out` (Fixed, Variable), `dialogue_enhancer` (Off, Low, Medium,
  High), `eq` (the equaliser modes HA offers as sound modes), and `soundbar_*`
  items on sets with a VIZIO soundbar attached. The E65's own list is unknown
  until the walk (section 13). eARC and ARC are set in the CEC menu, not here
  (section 8).

## 7. Apps

| Function | Request | Status |
| --- | --- | --- |
| Launch | `PUT /app/launch` with `{"VALUE": {"NAME_SPACE": n, "APP_ID": "<id>", "MESSAGE": <string or null>}}` | **SRC** (EXV; PYV `api/apps.py`; OH) |
| Current app | `GET /app/current` → `ITEM` `T_APP_V1`, `VALUE` `{"NAME_SPACE", "APP_ID", "MESSAGE"}` or null | **SRC**; `REQUIRES_PAIRING` without token (**LIVE (coordinator)**) |
| List installed apps | none: no route lists what the TV can run (HS guide; no source has one) | |

**`NAME_SPACE` values** (PYV `const.py` and `apps.py`; VZA §4, §5; PYV issue
#113; SBD; FMV):

| `NAME_SPACE` | What | `APP_ID` |
| --- | --- | --- |
| 0 | Google Cast receiver apps launched by the TV (Pluto TV, XUMO); `MESSAGE` carries a Cast namespace and message | the Cast app id (hex, for example `E6F74C01`) |
| 2 | SmartCast (Conjure, HTML5) apps, most of the catalogue | a small number, for example Hulu 3, Prime Video 4, Plex 9, Paramount+ 37, Disney+ 75, Peacock 88, Tubi 61, HBO Max 128 |
| 3 | native apps: Netflix 1, Prime Video on some MediaTek sets 3, Apple TV+ 4 | |
| 4 | equivalent to 2 on some firmware; also SmartCast Home (`APP_ID` "1") and URL apps | |
| 5 | YouTube (Cobalt): YouTube 1, YouTube TV 3 | |
| 8 | not launched: `/app/current` reports a physical input this way on some firmware (`APP_ID` "hdmi1") | |

Treat 2 and 4 as the same app when matching (PYV `EQUIVALENT_NAME_SPACES`,
from an observed change, PYV PR #97).

**SmartCast Home** is `NAME_SPACE` 4, `APP_ID` "1"; its `MESSAGE` differs by
platform: a local URL `http://127.0.0.1:12345/scfs/sctv/main.html` on the
2018-2019 SCTV platform (PYV `APP_HOME`), a JSON string
`{"app":"home","bundle":"bundles/home"}` on 2021+ Conjure (VZA
`tests/captured/current_app.json`). Which one the E65 reports is on the
checklist; the driver should launch Home with whatever `/app/current` showed
on Home.

**What `/app/current` says when no app runs**: `VALUE` null or absent, or on
an HDMI input an `APP_ID` such as "hdmi1" with `NAME_SPACE` 8 (PYV issue
#113), which naive clients show as "unknown app" (PYV issues #113, #152, an
original P65-E1; HA issues #63859, #176368). A driver should decide the
current app only when `current_input` is the app input.

**Catalogues.** VIZIO publishes two JSON files over plain HTTP, the app names
and the per-chipset launch payloads:
`http://scfs.vizio.com/appservice/vizio_apps_prod.json` and
`http://scfs.vizio.com/appservice/app_availability_prod.json` (PYV
`util/const.py`, from the Android app; OH README; KBA). They are **on the
internet**: PYV fetched them on start-up, which broke Home Assistant when the
host was blocked or changed (HA issues #110232, #50140), and the older
`hometest.buddytv.netdna-cdn.com` URLs in EXV are dead (EXV issue #37). The
availability file keys payloads by chipset (`*` for all, or MediaTek names
such as `MT5586`) with optional firmware minimums (VZA
`src/vizaio/data/app_availability.json`, 349 entries; 347 have a `*` payload).
The E65's Sigma chipset matches only `*` entries. Per the project's
local-only rule, the driver should ship its own list (PYV's bundled
`data/apps.json` has 150 apps, VZA's 351) and let the dealer add an entry
from what `/app/current` shows, as OH does with its editable `appListJson`.

**2017 SmartCast versus later.** The E65 runs the on-screen Conjure UI
(`CONJURE_SYSTEM_UI` true, a Conjure 4.6 build), YouTube through Cobalt, the
Apple TV app and AirPlay (**LIVE** deviceinfo). Which catalogue apps it can
actually run is unknown; Netflix (3, "1"), YouTube (5, "1") and Prime Video
(2, "4") are the first to test. `VIZIOAPPS_IN_CONJURE` is false on the E65
and the V655 alike.

**Risks.** `NAME_SPACE` 4 with `APP_ID` "3001" or "17" loads an arbitrary URL
from `MESSAGE` in the TV's browser engine, which then reaches the TV's
internal APIs (SBD; FMV used it on purpose; EXV issue #45 found `APP_ID` 17
showing a test page). The driver must never pass a user-supplied URL in
`MESSAGE`, and should launch only catalogue entries.

## 8. Settings: the menu tree

### 8.1 Shape

- The dynamic tree, `GET /menu_native/dynamic/tv_settings[/<path>]`, gives
  current values and `HASHVAL`s; the static tree,
  `GET /menu_native/static/tv_settings/<path>`, gives the choices
  (`ELEMENTS`) and ranges (`MINIMUM`, `MAXIMUM`, `CENTER`) (EXV issue #8;
  PYV `api/settings.py`). Soundbars use `audio_settings` instead.
- Reading a menu node returns its children as items; a `T_MENU_V1` child is
  read by appending its `CNAME`. A full walk is a recursive GET; FMV's crawl
  of a 2021+ set found 415 items.
- `PARAMETERS` `FLAT` "TRUE" suggests a flattened answer by default;
  `HASHONLY` would return only hashes (a cheap change check). How to request
  them is not known (section 14).

### 8.2 The trees by era

**2016-2018 menus**, which the E65's firmware line should follow (EXV
settings table; HSC `index.js`; MAN; **SRC**, to be confirmed by the walk):

| Top level | Children seen in sources |
| --- | --- |
| `picture` | `picture_mode`, `backlight`, `brightness`, `contrast`, `color`, `tint`, `sharpness`, `game_low_latency`, `picture_size`, `picture_position`, `picture_mode_edit`, `color_calibration` (`color_tuner`, `calibration_tests`); newer sets add `motion_control`, `clarity`, `advanced_picture` |
| `audio` | section 6 |
| `timers` | `sleep_timer` (Off, 30, 60, 90, 120, 180 minutes; MAN and HSC agree), `auto_power_off_timer` ("10 minutes", "Off"), `blank_screen` (action) |
| `network` | connection, Wi-Fi, IP (writes can cut the TV off the network: never) |
| `channels` | tuner scan (the E65 has no tuner) |
| `closed_captions` | `closed_captions_enabled`, `digital_style` |
| `devices` | `name_input`, `current_input`, per-input menus (section 5) |
| `system` | `system_information` (`tv_information` with `serial_number`, `version`; `tuner_information`; `network_information` with `rj45_mac_address`, `wlan_mac_address`, `wifi_signal_strength`; `uli_information` with `esn`), `menu_language`, `local_time_settings` (or `time`), a CEC menu (CNAME not seen in any source), `power_mode`, `power_indicator`, `reset_and_admin` (system PIN, factory reset, Smart Interactivity, store demo) |
| `mobile_devices` | the paired devices (`T_LIST_PAIRED_DEVICES_V1`) |
| `cast` | Cast settings (`device_name`, `tos_accepted`, `state`) |

**2020+ menus** move things (VZA §3, the app's `VZRestEndPoint2020` mapping,
VZA captures of a 2021+ set): root items `picture`, `audio`, `network`,
`channels`, `accessibility`, `devices` (hidden), `system`,
`admin_and_privacy`, `cast`, plus actions such as `bluetooth_headphones`;
`system_information` moves under `admin_and_privacy` (with an aggregate
`tv_information` node and per-field leaves that return `URI_NOT_FOUND`);
timers move to `system/timers`; captions to `accessibility`; later sets add
`hdmi_and_gaming`, `bluetooth_and_remote`, `privacy_and_legal`, `support`,
`system/power` (`input_at_power_on` with "SmartCast" or "Last Used TV
Input", `power_indicator`, `auto_power_off`). PYV and VZA try the new path
first and fall back to the old one (PYV `_ALT_*` endpoints).

**CEC** (MAN): System > CEC, values Enable, ARC Only, Disable; the CNAME and
any device-discovery item on the E65 are unknown.

### 8.3 Writing a value

- A value: `PUT` the item's path with `{"REQUEST": "MODIFY", "VALUE": v,
  "HASHVAL": h}`, `v` typed by the item: a string from the static `ELEMENTS`
  for `T_LIST_V1`, from the dynamic `ELEMENTS` for `T_LIST_X_V1`, an integer
  within range for `T_VALUE_V1`/`T_VALUE_ABS_V1` (EXV "Write Settings";
  section 1.6). EXV warns that writing an invalid value may brick a set: the
  driver should write only leaves it knows, with values taken from the
  static tree.
- An action (`T_ACTION_V1`): on 2021+ firmware `{"REQUEST": "ACTION",
  "HASHVAL": h}`; `MODIFY` answers `PROXY_ERROR` (EXV issue #42; VZA §29,
  **SRC-HW** on two hardware families). 2017-2018 clients fired
  `timers/blank_screen` with `MODIFY` and `VALUE` "T_ACTION_V1" (HSC
  `index.js`). Which verb the E65 takes is on the checklist.
- Blank screen turns the panel off while sound and the platform run; any
  navigation key (BACK) lights it again, volume keys do not; `power_mode`
  stays 1 and nothing readable shows the blank state (VZA §29).
- Settings that matter to a Control4 TV driver: `picture_mode` (the E65's
  modes are in deviceinfo, **LIVE**), `sleep_timer`, `auto_power_off_timer`,
  `blank_screen`, `tv_speakers`, `power_mode`, the CEC mode, `input_at_power_on`
  where it exists. Everything under `network`, `reset_and_admin`,
  `admin_and_privacy` resets, `channels` scans and `mobile_devices` deletes
  stays out of the driver.

## 9. Device information, discovery, events and polling

### 9.1 Device information

| Read | Gives | Auth |
| --- | --- | --- |
| `GET /state/device/deviceinfo` | model, firmware, `API_VERSION`, serial number, DIID, IFA, cast name, inputs, picture modes, capabilities, binaries; on newer sets `SCPL_CAPABILITIES` and `OEM_BRAND` (V655) | none (**LIVE**) |
| `GET /state/device/power_mode` | power state | none (**LIVE**) |
| `.../system/system_information/tv_information/{serial_number,version}` (2020+: under `admin_and_privacy`) | serial number, firmware | PYV calls these without a token; unverified on the E65 |
| `.../system_information/uli_information/esn` | ESN (VIZIO's electronic serial number) | token (PYV) |
| `.../system_information/network_information` | IP, MACs (`rj45_mac_address`, `wlan_mac_address`), Wi-Fi strength | token (the app's `NETWORK_INFO` routes, VZA §6) |
| `GET /system/versions`, `/system/country`, `/system/consent/adp`, `/pin/is_pin_default`, `/scpl/log` | component versions, country, privacy consent, whether the system PIN is the default, a debug log | token (VZA `android-app-findings.md` §6, §9); `/system/versions` **SRC-HW** on a 2025 set (SWF) |
| `GET /state/device/battery_level`, `/charging_status` | Crave speakers only | (VZA §23) |

The serial number, DIID and IFA identify the set for good: the driver may
use the serial number to recognise its TV across address changes (as HA does
for its unique id), and must keep all three out of logs and the project's
files.

### 9.2 Discovery

- **mDNS** `_viziocast._tcp.local.`, the only discovery the official app uses
  (VZA §27, `android-app-findings.md` §7); OH and HA discover this way.
  **LIVE** on the E65: instance name = the cast name, SRV port 7345, target
  `viziocasttv.local` (the default hostname HBV recommends), A record = the
  TV's address, TTL 10 s, and TXT keys:

  | TXT key | E65 value (placeholders where private) | Meaning |
  | --- | --- | --- |
  | `name` | the cast name ("Example TV") | |
  | `mdl` | `E65-E1` | model (OH reads it) |
  | `fver` | the firmware version | |
  | `did` | the DIID (`00000000-0000-4000-8000-0000000000B1`) | |
  | `eth` | `00005e0053b1` (twelve hex digits) | wired MAC (OH uses it as the unique id) |
  | `wifi` | `00005e0053b2` | Wi-Fi MAC (OH falls back to it) |
  | `dt` | 0 | device type (TV) |
  | `soc` | `SG` | SoC family |
  | `pwr` | 3 (in standby) | unknown; compare on and off |
  | `oobe`, `uli`, `tos` | 0, 0, 1 | setup done, update state, terms accepted (assumed from names) |
  | `cid`, `ccd` | 32 hex digits each | unknown identifiers (keep private) |
  | `hp`, `hsp` | 7346, 7345 | HTTP and HTTPS ports (7346 closed from the LAN) |
  | `wp`, `wsp` | 8005, 8006 | WebSocket ports (VZA §V5) |
  | `ver` | 4 | record version |

- **SSDP/DIAL**: PYV searches `urn:dial-multiscreen-org:device:dial:1` and
  keeps descriptions whose manufacturer is VIZIO; EXV (2016) used
  `urn:schemas-kinoma-com:device:shell:1`. Optional fallback for old sets
  (VZA §27). Not probed on the E65.
- **Google Cast** `_googlecast._tcp`: the V655 answered, the E65 did not at
  that moment (**LIVE**), although its Cast ports are open.
- **Two interfaces, two addresses.** A set with Ethernet and Wi-Fi configured
  falls back to Wi-Fi with a new address when the Ethernet link drops (HA
  issue #176369, an E55-E2); HS and HA lose the TV then. Following the TV by
  its serial number or DIID through mDNS is the remedy.

### 9.3 Events: is there any push?

- **No usable push on the E65 is known.** The REST API has no subscription.
  The official app's WebSocket ("SCPL bus") is opened only for devices found
  through Google Cast, at `ws://<tv>:8005`; when up it pushes
  `state/device/power_mode`, `audio/volume/level`, `audio/volume/mute`,
  `system/context_change` and `app/current` (VZA
  `websocket-protocol-notes.md`). Registration is `PUT /event/register` with
  `{"REQUEST":"MODIFY","VALUE":"TRUE"}` on a 2021+ set (VZA §V4); SBD names
  the URL pattern `/?TOKEN=<token>`. On VZA's 2021+ test TV, 8005 and 8006
  refused connections even powered on.
- On the E65, 8005 accepts TCP and closes a plain GET without a reply
  (**LIVE**); a real WebSocket upgrade with a token is untested. It is on the
  checklist (optional), since a push channel would let the driver poll less.
- Other push-capable stacks on the E65: Google Cast (castv2 receiver status
  on 8009 reports the running app and the Cast volume) and AirPlay/HomeKit;
  both are separate protocols, out of scope for v1.

### 9.4 The cheapest poll

- `/state_extended` (power, input, app, power mode, screen mode, media state
  in one read) is advertised in `SCPL_CAPABILITIES` (VZA §22) and **absent on
  the E65** (HTTP 404, **LIVE**, like an E80-E3 on the same firmware, HA
  issue #181128). The V655 has it (**LIVE-V655**).
- So on the E65 a poll is: `GET /state/device/power_mode` (no token, about
  180 bytes) always; and only while it reads 1: `current_input`, then
  `/app/current` when the input is the app input, and the volume (the flat
  `/audio/volume/level` gives level and mute in one read). OH follows exactly
  this pattern (power every 10 s, the rest only when on; input list every
  10 minutes). Cadences belong in the driver's contract (the owner's
  minimise-polling rule); the facts above are what each read costs.

## 10. Differences across eras

| Era | Typical sets | What changes | What the driver detects |
| --- | --- | --- | --- |
| 2016, first SmartCast, firmware before 4.0 | P/M/E "C"/"D" series sold with a tablet, no on-screen apps, Cast only | API on **9000**; TLS 1.0 on some (LVR); certificate CN `BG2.prod.vizio.com`; `HASHVAL` not checked; inputs by `NAME` | port 7345 refuses and 9000 answers deviceinfo |
| 2016-2018 after the March 2018 update (firmware 4.0.x and the 11.0, 10.0 and 6.0 lines) | the same sets plus 2017-2018 E/M/P (E1, E2, E3, F); **the E65** | API on **7345**; on-screen SmartCast Home arrives with later updates (SCTV, then Conjure); `HASHVAL` checked; inputs by `NAME` or `CNAME`; no `SCPL_CAPABILITIES`, no `/state_extended` (404); unknown routes give HTML 404; HTTP/1.1, lighttpd 1.4.35 | `API_VERSION` 2.x; no `SCPL_CAPABILITIES` |
| 2019-2020, "SmartCast 4.0" new UI | Q/P/M/V/D series on 1.520-era firmware and later | menus move (`admin_and_privacy`, `system/timers`, `accessibility`); inputs by **CNAME only**; `devices/current_inputs` with CEC devices; `name_input` may be empty; flat volume API; actions need `REQUEST: ACTION` | path fallbacks on 404/`URI_NOT_FOUND`; `API_VERSION` |
| 2021+, API 3.x | V/M/P/D series, VIZIO OS, MediaTek | `SCPL_CAPABILITIES` with `state_extended`; HTTP/2, lighttpd 1.4.67; unknown routes give 200 `URI_NOT_FOUND` or 500; discrete mute keys toggle; `INPUT_NEXT` may do nothing; some models lack a Power Mode menu (Wake-on-LAN for power) | `API_VERSION` 3.x; `SCPL_CAPABILITIES` present |

The detection rule a driver can use, all from the unauthenticated deviceinfo:
`API_VERSION` (compared the app's way, VZA §31), the presence of
`SCPL_CAPABILITIES` and its keys, `CAPABILITIES` (for example `TUNER`), and
the model; then fall back path by path on a 404 or `URI_NOT_FOUND`, and send
inputs by `CNAME` everywhere. The E65 sits in the second row; the V655 in
the last (**LIVE-V655**: `API_VERSION` 3.9.1, `SCPL_CAPABILITIES` with
`state_extended`, HTTP/2).

## 11. Gotchas from the issue trackers

1. **Port moved** from 9000 to 7345 with the March 2018 update; clients that
   hard-coded 9000 failed with a TLS handshake error; HS needs a re-pair
   after such a move (PYV issue #7; EXV issues #15, #16; HSC issue #23; HS).
2. **Input switching broke** on 2019+ firmware for clients sending "HDMI-1";
   CNAME works everywhere (EXV issue #36; HA issue #83689; PYV issue #140).
3. **The `HASHVAL` for an input switch** is `current_input`'s, not the
   target input's (EXV issues #4, #12, #22).
4. **Hidden inputs** appear in `name_input`, and selecting one fails (PYV
   issue #14); **`name_input` empty** on some 2020+ firmware (HA issue
   #133922).
5. **"Unknown app" on HDMI** (PYV issues #113, #152; HA issues #63859,
   #176368).
6. **Internet dependency of the app list** broke Home Assistant's start-up
   twice (HA issues #110232, #50140); the old URLs are dead (EXV issue #37).
7. **No power-on in Eco mode** (HBV issue #1; HA docs; HUB; HS).
8. **The TV stops obeying** after bursts of requests while still answering
   SUCCESS (PYV issues #175, #118).
9. **`/state_extended` missing** on the E65's firmware line, as an HTTP 404
   that a client must treat as "unsupported", not "offline" (HA issues
   #181128, #181206; **LIVE**).
10. **`volume` missing from the `audio` collection** on some newer firmware
    (HA issues #179254, #143807, #146391, #163886).
11. **New address after an Ethernet drop** (HA issue #176369, an E-series);
    also a default port guess of 443 in one library release (HA issue
    #178499).
12. **Power key toggles** in a user's report (PYV issue #163).
13. **Mute keys all toggle** on 2020+ TVs (VZA §V6; CAL).
14. **Input key** opens an overlay first (PYV sends it twice) or does nothing
    (VZA §V7; EXV issue #18).
15. **Store demo mode** from nav code 17 on 2017 firmware (EXV issue #8).
16. **D-pad keys dropped** in one `KEYLIST` during animations (EXV issue #8).
17. **PIN as a number** gives `CHALLENGE_INCORRECT` (EXV issue #15).
18. **Shared pairing ids revoke each other** (VZA protocol-notes "V1"; HUB);
    a pairing left open blocks the next (HSC; VZA §12).
19. **Auto power-off after 10 minutes without signal** by default (MAN).
20. **HTTP status codes vary by era** (403 JSON, 404 HTML, 500 HTML, 200
    `URI_NOT_FOUND`) (section 1.3).
21. **Volume through an ARC soundbar** is erratic or ineffective (HUB; HS).
22. **Actions need `REQUEST: ACTION`** on newer firmware (EXV issue #42).
23. **Writes can brick** a set if the value is invalid (EXV warning).
24. **Security**: PIN brute force (CVE-2021-27943) and unauthenticated
    privileged APIs (CVE-2021-27944) on 2017-2018 sets; URL launches run
    arbitrary web content in the TV (SBD; section 7). The driver keeps its
    traffic on the LAN and never forwards user URLs.
25. **Duplicate-serial confusion** during HA setup that cleared on retry (HA
    issue #43983); the Mobile Devices list keeps old entries until deleted.

## 12. Feature table for a Control4 TV driver

E65 status: **LIVE** = seen working or answering on the E65; **expected** =
sources agree and nothing on the E65 contradicts; **test** = sources
disagree or the E65's firmware is untested; **no** = not available.

| Function | Request | E65 status |
| --- | --- | --- |
| Discover, learn model, firmware, serial, MACs | mDNS `_viziocast._tcp` + `GET /state/device/deviceinfo` | **LIVE** |
| Pair (dealer click only) | `/pairing/start`, `/pairing/pair`, `/pairing/cancel` | start and cancel **LIVE**; pair expected |
| Power state | `GET /state/device/power_mode` (no token) | **LIVE** (0 and 1 seen) |
| Power on from Quick Start standby | key `(11,1)` | expected (API up in standby, **LIVE**); test |
| Power on from deep standby | Wake-on-LAN to the `eth` MAC | test |
| Power off / toggle | keys `(11,0)` / `(11,2)` | expected |
| Read and set power mode (Quick Start) | `system/power_mode` | test (path and values) |
| Volume level feedback | `GET .../audio/volume` or `GET /audio/volume/level` | expected (flat route exists, **LIVE**) |
| Set volume | menu `MODIFY` or `PUT /audio/volume/level` | expected |
| Volume up/down, ramp | keys `(5,1)`/`(5,0)`; `KEYDOWN`/`KEYUP` for a ramp | steps expected; ramp test |
| Mute feedback | `GET .../audio/mute` or the flat read | expected |
| Mute on/off/toggle | keys `(5,3)`/`(5,2)`/`(5,4)`, or `PUT /audio/volume/mute` | toggle expected; discrete test |
| Input list with user labels | `name_input` (or `devices`) | expected |
| Current input | `current_input` | expected |
| Select input | `MODIFY` `current_input` with the CNAME | expected (same firmware accepts it on an M65-D0) |
| Launch app | `PUT /app/launch` | expected for Netflix, YouTube, Prime; others test |
| Current app | `GET /app/current` | expected; HDMI shape test |
| Home / SmartCast | keys `(4,15)`; `(4,3)` | test |
| D-pad, OK, back | keys `(3,x)`, `(4,0)` | expected |
| Menu, info | keys `(4,8)`, `(4,6)` | expected |
| Exit | `(9,0)` or `(4,3)` | test |
| Play, pause, FF, rewind | `(2,3)`, `(2,2)`, `(2,0)`, `(2,1)` | expected inside apps |
| Stop, next, previous | `(2,9)`, `(2,10)`, `(2,11)` | test |
| Channel up/down/previous | `(8,1)`, `(8,0)`, `(8,2)` | test (no tuner) |
| Number and text entry | codeset 0 ASCII | expected |
| Closed captions | `(4,4)` or `(13,0)`; `closed_captions` menu | test |
| Picture mode set and feedback | `picture/picture_mode`; key `(6,0)` cycles | modes **LIVE** (deviceinfo); write test |
| Aspect / wide | `(6,1)`, `(6,2)`; `picture_size` | test |
| Sleep timer | `timers/sleep_timer` | test |
| Auto power-off | `timers/auto_power_off_timer` | test |
| Blank screen (picture off) | `blank_screen` action | test (verb) |
| TV speakers on/off | `audio/tv_speakers` | test |
| Audio out format, lip sync, balance, EQ | `audio/*` | test |
| CEC / ARC mode | the System > CEC menu (path to find in the walk) | test |
| Input at power-on | `system/power/input_at_power_on` (newer) | test (may not exist) |
| Cast name | deviceinfo `CAST_NAME`; `cast/device_name` | read **LIVE**; write out of scope |
| Reboot | "Reboot TV" action, first in System (seen on screen 2026-12-06); `soft_power_cycle` absent at both fixed paths; found by name (section 3) | test (CNAME, verb) |
| Push events | WebSocket 8005 | test (optional) |
| Bulk state | `/state_extended` | **no** (404, **LIVE**) |
| Installed app list | none | **no** |

## 13. What to verify on hardware once paired

One session, in this order, with the owner present (some steps need eyes on
the screen). Every step lists what to send and what to record; raw answers go
to `local/research-private/captures/`, findings (with placeholders) into the
feature's issue. Requests go one at a time with a short pause; nothing in
`network`, `reset_and_admin`, `channels` scans or `mobile_devices` is
written; **key `(4,17)` is never sent**. Steps marked P2 can be skipped if
time runs out.

**A. Before pairing (TV off, Quick Start assumed; about 5 minutes)**

1. Unauthenticated `GET /state/device/power_mode` with the panel visibly
   dark: record `VALUE` (expect 0). Query mDNS `_viziocast._tcp` once:
   record `pwr` and the TTL.
2. **Controlled pairing-wake test.** With the TV off and someone watching
   the screen: `PUT /pairing/start` with the driver's own `DEVICE_ID` and
   `DEVICE_NAME`. Record whether and how fast the panel lights, what it shows
   (PIN overlay only, or SmartCast Home behind it), and `power_mode` every
   2 s for 20 s. Start a stopwatch for the PIN.
3. Do **not** enter the PIN; watch until the PIN disappears by itself:
   record its lifetime. Then `PUT /pairing/pair` with the now-expired PIN and
   token: record the result (expected: an error naming expiry or
   `CHALLENGE_INCORRECT`). Then `PUT /pairing/cancel`; record whether the
   panel goes dark again and after how long, and `power_mode` until it reads
   0. This settles both "does `/pairing/start` wake the panel" and "does the
   TV fall back to standby by itself".
4. With the TV still off, send `PUT /pairing/start` again immediately after a
   cancel: record whether it answers `BLOCKED` or a new token (cooldown).
   Cancel it.

**B. Pair (TV on; about 2 minutes)**

5. Turn the TV on with its remote. `PUT /pairing/start`, read the PIN,
   `PUT /pairing/pair` with the PIN as a string: store `AUTH_TOKEN` in
   `local/auth.json`. Confirm the driver's `DEVICE_NAME` appears under System
   > Mobile Devices.
6. `GET /menu_native/dynamic/tv_settings` with the token: expect SUCCESS. The
   same with `Zx-TEST-TOKEN-NOT-REAL`: record the HTTP status and body
   (expect 403 `REQUIRES_PAIRING`).

**C. Read everything (TV on; about 5 minutes, read-only)**

7. Walk the whole dynamic tree from `/menu_native/dynamic/tv_settings`,
   recursing into every `T_MENU_V1`/`T_MENU_X_V1` child, one request at a
   time with about 100 ms between; for each leaf also `GET` its static
   counterpart under `/menu_native/static/tv_settings/...`. Record every
   node's `CNAME`, `NAME`, `TYPE`, `VALUE`, `HASHVAL`, `ELEMENTS`, ranges,
   `HIDDEN`/`READONLY`. Note in particular: the path of `power_mode` and its
   value ("Quick Start"?), `timers` versus `system/timers`, the CEC menu,
   `tv_speakers`, `picture_mode`, `input_at_power_on` if any, the
   `system_information` leaves, and whether `devices` has `T_INPUT_V2` items.
8. State reads: `/app/current` (on SmartCast Home: record `MESSAGE`),
   `/audio/volume/level`, `/audio/volume/mute`, the `audio/volume` and
   `audio/mute` leaves (compare), `name_input`, `current_input`, `devices`,
   `/system/versions`, `/system/country`, `/pin/is_pin_default` (record
   which answer and which 404).
9. Repeat one leaf read twice and compare `HASHVAL`s (expect identical).
   P2: try `?HASHONLY=TRUE` and `?FLAT=FALSE` query strings on one menu read
   and record whether the answer changes.

**D. Inputs and apps (TV on; about 5 minutes)**

10. Switch inputs with `MODIFY` on `current_input`, `HASHVAL` from a fresh
    read: to `hdmi1` by CNAME, back to the previous input, then to "HDMI-1"
    by NAME; then to `cast`. Record each result, the time until
    `current_input` shows it, and the `current_input` string per input
    (including a renamed one). Send one switch with a stale `HASHVAL` (expect
    `HASHVAL_ERROR`) and one without (expect `INVALID_PARAMETER`).
11. On an HDMI input, read `/app/current`: record the shape (null, absent, or
    `APP_ID` "hdmi1" with `NAME_SPACE` 8).
12. Launch Netflix `(3, "1")`, YouTube `(5, "1")`, Prime Video `(2, "4")`,
    then SmartCast Home with the `MESSAGE` from step 8: record result,
    whether the input switched to `cast`, and `/app/current` for each.

**E. Volume and mute (TV on; about 4 minutes)**

13. Read the volume; `MODIFY` it to (current + 2) with the leaf's
    `HASHVAL`; read back. `PUT /audio/volume/level` `{"LEVEL": current}`;
    read back. `PUT /audio/volume/increase` `{"STEP": 2}`; read back.
14. One `KEYLIST` of five `(5,0)`: record the steps applied.
15. Hold test: `KEYDOWN (5,1)`, wait 1.5 s, `KEYUP (5,1)`: record the change
    (one step, or a ramp). Restore the volume.
16. Mute: `(5,3)` then read; `(5,3)` again then read (stays on, or toggles?);
    `(5,2)` then read; `(5,4)` twice; `PUT /audio/volume/mute`
    `{"MUTE": true}` twice, then `false`. Record each state.

**F. Keys and settings (TV on; about 6 minutes, eyes on screen)**

17. Send each key once and record what the screen does: `(3,0)`, `(3,1)`,
    `(3,2)`, `(3,7)`, `(3,8)`, alternates `(3,3)`, `(3,4)`, `(3,5)`; `(4,0)`,
    `(4,1)`, `(4,3)`, `(4,4)`, `(4,5)`, `(4,6)`, `(4,8)`, `(4,15)`, `(4,16)`;
    `(9,0)`; `(6,0)`, `(6,1)`, `(6,2)`; `(7,1)` once and twice; `(13,0)`;
    `(8,0)`, `(8,1)`, `(8,2)`. Inside YouTube: `(2,0)`, `(2,1)`, `(2,2)`,
    `(2,3)`, `(2,9)`, `(2,10)`, `(2,11)`. In a search box: "abc 123" as ASCII
    codes in one `KEYLIST`. Never `(4,17)`.
18. `picture_mode`: `MODIFY` to "Game", read back, restore. `sleep_timer`:
    "30 minutes", read back, "Off".
19. `blank_screen`: try `{"REQUEST": "ACTION", "HASHVAL": h}`; if refused,
    `{"REQUEST": "MODIFY", "VALUE": "T_ACTION_V1", "HASHVAL": h}`. Record the
    verb that works, `power_mode` while blank, and that `(4,0)` lights the
    panel again.

**G. Power (about 6 minutes)**

20. `(11,0)`: record the time until `power_mode` reads 0 and whether the
    panel is dark. Read `current_input`, the volume leaf, `/app/current` and
    `/audio/volume/level` in standby: record which answer. Query mDNS: record
    `pwr`.
21. `(11,1)` from standby: record the time until `power_mode` reads 1, until
    the panel lights, and until the first successful `current_input`; which
    input it comes back on. Then `(11,1)` again while on (expect no change),
    and `(11,2)` twice.
22. Wake-on-LAN: `(11,0)`, wait until `power_mode` is 0, send a magic packet
    to the `eth` MAC from the VM (the controller later): record whether it
    lights the panel and how fast. P2: the same to the `wifi` MAC.
23. P2: the unauthenticated power-on question: from standby, is there any
    request without a token, other than `/pairing/start`, that wakes the TV?
    Only reads are safe to try (deviceinfo, power_mode); record that they do
    not wake it.

**H. Optional (P2, only if time remains)**

24. Push: `PUT /event/register` `{"REQUEST": "MODIFY", "VALUE": "TRUE"}`, then
    a WebSocket upgrade to `ws://10.0.2.160:8005/?TOKEN=<token>` (the real
    address in the session): record whether it connects and what arrives when
    the volume changes on the remote.
25. Concurrency: two GETs at once; ten GETs at five per second: record any
    failure or slowdown.
26. Token behaviour: pair a second, different `DEVICE_ID`; confirm the first
    token still works; delete the second from Mobile Devices; confirm its
    token now gets 403.

Long-horizon questions (a token after weeks, Wake-on-LAN after a night in
standby, behaviour after a firmware update) are parked for later releases
under the owner's no-long-waits rule.

## 14. Open questions

1. **Power-on from off on the E65**: does `(11,1)` work from Quick Start
   standby at any standby length, and does Wake-on-LAN work when it does
   not? Is the TV in Quick Start at all (the readable setting, step 7)? If it
   is in Eco mode, only CEC or IR can turn it on.
2. **`/pairing/start` waking the panel**: observed once; steps 2 and 3
   confirm. If confirmed, the driver documents it as a reason pairing is a
   dealer action only.
3. **`pwr` in mDNS**: does it change with the power state, giving a
   no-request power signal?
4. **Discrete mute and power keys** on this firmware.
5. **Hold-to-repeat** with `KEYDOWN`/`KEYUP`.
6. **`blank_screen` verb** on 2017 firmware.
7. **Menu paths** of the E65 (2017 layout expected): the walk answers.
8. **PIN lifetime**, cooldown after cancel, the TV's limit on paired devices.
9. **WebSocket 8005** on the E65: a push channel or not.
10. **The `PARAMETERS` options** (`HASHONLY`, `FLAT`, `HELPTEXT`): how to set
    them, and whether `HASHONLY` makes a cheap change check.
11. **Exit, home and CC codes** where sources disagree ((4,3), (4,4), (9,0)).
12. **The unpair route** (`/pairing/unpair`): its body, for a clean removal
    of the driver.

## Appendix A. The live reads behind this document

Made from the development VM on 2026-12-05 (US evening; the TV's clock said
2026-12-06 UTC), unauthenticated, nothing that could show on screen. Raw
answers are in `local/research-private/captures/` (they hold identifiers).
The coordinator separately captured deviceinfo and power_mode and ran one
`/pairing/start` and one `/pairing/cancel` earlier the same evening.

| What | Answer |
| --- | --- |
| TLS handshake to 7345 (`openssl s_client`) | TLS 1.2, ECDHE-RSA-AES256-GCM-SHA384, certificate as in section 0 |
| `GET /state/device/power_mode` | 200, `VALUE` 0 |
| `GET /state_extended` | 404, HTML "Not Found" |
| `GET /audio/volume/level` | 403, JSON `REQUIRES_PAIRING` |
| mDNS query `_viziocast._tcp.local` | one answer from the E65 (section 9.2) |
| mDNS query `_googlecast._tcp.local` | the V655 answered; the E65 did not |
| TCP connects to 7345, 7346, 8005, 8006, 9000, 8008, 8009, 8443, 7000, 80, 443, 1900 | open: 7345, 8005, 9000, 8008, 8009, 8443, 7000 |
| TLS handshakes to 9000 and 8443 | Google Cast certificate; 9000 then ends with `handshake_failure` |
| `GET http://<tv>:8005/` | connection closed, no reply |
| `GET https://<tv>:9000/state/device/power_mode` | TLS failure (port 9000 is Cast) |
| V655: `GET /state/device/deviceinfo` | 200 over HTTP/2, section 10 |
