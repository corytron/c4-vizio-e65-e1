# TV-side edge cases: the VIZIO SmartCast driver

> **Research for the v1 contract, 2026-12-05. Read-only desk research:** no
> packet was sent to the TV, the controller or the LAN for this note. It
> lists what a VIZIO SmartCast TV (first target: the owner's 2017 E65-E1)
> and the network around it do over the years a driver lives with them, and
> proposes per case what the driver does **on its own**, what it only
> **offers** (one click in Composer), and what is **forbidden without a
> click**. The Control4 side (Director, Composer, the project, rooms,
> volume, the token's storage) is the sibling note
> [`edge-cases-control4.md`](edge-cases-control4.md), written at the same
> time; where the two disagree on a Control4 fact, that note wins. The v1
> contract decides; until it does, every rule here is a proposal.

> **The owner's decision of 2026-12-05 is folded in (section 1):** the driver
> finds the TV's address by itself and follows it when it changes. It
> adopts an address automatically only when exactly one unclaimed VIZIO TV
> answers (or the stored serial answers), follows only to the address where
> the stored serial and DIID answer, and offers everything else. The
> coordinator's read-only look at the owner's set on 2026-12-05 (marked
> UNIT below) is the ground it stands on.

The TV differs from the owner's other devices in five ways, and most rows
below follow from them:

1. **It has no push.** Every state the driver knows comes from polling a
   local HTTPS JSON API; the SmartCast event socket belongs to the TV's
   Google Cast side and is not reachable as a general feature (F16). Polling
   cadence is therefore a design decision with a stated reason, not a
   default (the owner's "minimize polling" rule).
2. **It identifies itself without a key.** The unauthenticated
   `GET /state/device/deviceinfo` answers with the serial number, the DIID
   and the model, even in standby (UNIT). Identity is cheap and strong;
   addresses, ports, cast names and input names are not identity.
3. **Control needs a pairing that only a person can make.** The TV shows a
   four-digit PIN on its screen; the token that results never expires but is
   lost to a factory reset or to a re-pairing under the same client id (F6,
   F7). Nothing re-pairs by itself.
4. **Whether it can be switched on over the network is a menu setting.** In
   Eco mode (the factory default) it stops listening when off; in Quick
   Start it keeps the API up (F9). The driver can read that setting once
   paired and must say plainly what it means.
5. **Its firmware changes under it.** Updates install themselves while the
   set is off (F18), and past updates moved the API port, moved endpoint
   paths, changed the accepted input names and dropped SSDP (F4, F5, F10,
   F17). Every capability is measured, not assumed, and measured again after
   a version change.

## Labels, marks and sources

**A** = automatic (the driver does it by itself). **O** = offered (an
action, or a property the dealer sets; a person decides). **F** =
forbidden without a click (some rows: never). Automation that makes a later
manual fix harder is wrong, and Control4 is the source of truth: the driver
changes the TV only when Control4 asks, or as a step of a sequence such a
request started.

Every claim carries one mark:

- **KNOWN** with its kind: **UNIT** (seen on the owner's set by the
  coordinator's read-only look of 2026-12-05: unauthenticated GETs and mDNS
  queries from the VM; captures kept in the gitignored `local/`), **CODE**
  (read in a client's source), **APK** (vizaio's documented decompile of the
  official Android app; second-hand, the decompile itself was not repeated),
  **DOC** (VIZIO's manuals, or the community API notes), **SDK** (the
  DriverWorks reference), **PRECEDENT** (measured in the owner's Hue or AWOL
  projects), **REPORTED** (an issue tracker or forum says so: "this report
  says so", not "every set does this").
- **UNKNOWN** with the check (V1 to V19, section 10) that settles it.
- **ASSUMED** for an inference nobody has shown.

| Key | Source |
| --- | --- |
| PYV | pyvizio (MIT), github.com/raman325/pyvizio, shallow clone of commit `57b9921` (2026-05-06), read 2026-12-05: `pyvizio/const.py`, `api/_protocol.py`, `api/pair.py`, `api/input.py`, `api/item.py`, `discovery/zeroconf.py`, `discovery/ssdp.py`, `__init__.py`. In maintenance mode since 2026-05 (PYV#199) |
| PYV#n | pyvizio issue *n*, https://github.com/raman325/pyvizio/issues/n |
| VZA §n | vizaio (MIT), github.com/raman325/vizaio, the successor library, shallow clone of commit `5131743` (2026-11-20): `docs/protocol-notes.md` section *n*; `VZA-APK §n` is `docs/android-app-findings.md`; `VZA-WS` is `docs/websocket-protocol-notes.md` |
| EXV | exiva's community notes, https://github.com/exiva/Vizio_SmartCast_API (README at commit `6fa77e7`, 2023-03-29); `EXV#n` its issue *n* |
| VSC#n | heathbar/vizio-smart-cast (JavaScript client) issue *n*, https://github.com/heathbar/vizio-smart-cast/issues/n |
| HB#n | JohnWickham/homebridge-vizio issue *n*, https://github.com/JohnWickham/homebridge-vizio/issues/n |
| HA#n | home-assistant/core issue *n*, https://github.com/home-assistant/core/issues/n |
| HA-CODE | Home Assistant's `vizio` integration on the `dev` branch, read 2026-12-05 (`manifest.json`: zeroconf `_viziocast._tcp.local.`, requirement `vizaio==0.7.1`; `config_flow.py`) |
| HA-DOC | https://www.home-assistant.io/integrations/vizio/ (read 2026-12-05) |
| QSG | VIZIO's quick start guide for the 2017 E-series (E43-E2 to E60-E3), page 14 "Power Mode", https://manualslib.com/manual/1269957/Vizio-E43-E2-E50-E1-E50x-E1-E50-E3-E55-E1-E55-E2-E60-E3.html?page=14 |
| CEC-MAN | VIZIO's CEC pages, for example https://www.manualslib.com/manual/2699188/Vizio-D24h-E1.html?page=37 (search summary: device discovery puts CEC devices' names on the Input menu) |
| FW-GUIDE | SquareTrade's VIZIO support guide "Vizio firmware updates", https://sites.google.com/squaretrade.com/tvts/home/vizio/vizio-firmware-updates (a third party's support text) |
| API x/y | `~/c4-tools/reference/docs-driverworks-api/source/includes/x/y.md`; FUND, XML, PP likewise for the fundamentals, XML and proxy-protocol references. Paraphrased, never quoted |
| HUE | `~/projects/c4-hue-driver`: `src/common/mdns.lua` and `src/hue_bridge/bridge/discovery.lua` header comments (mDNS on this house's controller, verified on hardware 2026-11-05), `docs/design.md` "Networking", "Certificates", "Storage" |
| AF | `~/projects/c4-awolvision-driver/docs/address-follow-design.md`, the owner's contract for finding and following a device's address (decisions AF1 to AF28; cases DS, FW, CT, MD) |

Placeholders, as everywhere in this repository (`docs/scaffold-design.md`
section 2): TV **10.0.2.160**, a second set **10.0.2.161**, controller
**10.0.2.10**, the VM **192.0.2.7**, serial **VIZTEST0000000A**, DIID
**00000000-0000-4000-8000-0000000000B1**, MAC **00:00:5E:00:53:B1**, auth
token **Zx-TEST-TOKEN-NOT-REAL**, cast name "Room A TV", our device **9020**
and its `tv` proxy **9021**, rooms "Room A" (9100) and "Room B". Invented
for this note: **9030** a second device of this driver (for the second set).

## Short answers

1. **Identity is the serial plus the DIID, read without a key.** They answer
   in standby on the owner's set; a name, an address, a port or an mDNS
   instance name is only a hint that leads to that read.
2. **Discovery is a legacy unicast mDNS query for `_viziocast._tcp`**, the
   service the official app uses, answered by the owner's set (UNIT), sent
   the way the Hue driver already does it on this controller. SSDP is not
   used: the owner's set does not answer it. A sweep of the /24 is a click.
3. **The driver adopts and follows by itself, inside narrow gates**: one
   unclaimed candidate, or the stored serial; an empty binding the dealer
   never filled, or a bound address that stopped answering as the stored
   TV; caps on how often; the dealer's own edit always wins; clearing the
   address stops everything. Pairing is the natural second check: the PIN
   appears on the TV the driver adopted.
4. **Pairing is a click, every time**, and every pairing error is terminal
   for that attempt. A lost token is reported, never repaired by putting a
   PIN on the screen in the middle of a film.
5. **Network power-on works only in Quick Start.** The driver reads the
   Power Mode setting once paired, interprets silence by it (Eco: off;
   Quick Start: a fault), and offers, never makes, the change.
6. **A `SUCCESS` is a receipt, not a result.** The API answers success for
   commands it then ignores (PYV#175, EXV#17); power, input and volume are
   confirmed by reading them back.
7. **One request at a time, short timeouts, no bursts.** Several clients
   have seen the TV's API wedge until a power cycle; the cause is unproven,
   but load is the usual suspect, and the driver can only be gentle and
   report.

## Names used below (proposals; the v1 contract fixes them)

| Name | Kind | What it shows or does |
| --- | --- | --- |
| `Status` | property | One line: what the driver is doing, or what is wrong and the fix on the TV. |
| `Power State` | property | Off / Turning On / On / Turning Off / Not Answering, and how it was learned. |
| `TV` | property | Model, serial, cast name, firmware and API version, as read. |
| `Address` | property | Address and port, how they were found, and the previous one. |
| `Pairing` | property | Not paired / Waiting for PIN (n s left) / Paired (date, client name) / Rejected: pair again. Never any part of the token. |
| `TV Settings` | property | Power Mode (Quick Start or Eco) and Power-on input (SmartCast or last used), read once paired. |
| `Current Input`, `Volume` | property | As read back. |
| `Last Action`, `Attention` | property | The last action's result and how to undo it; items that need the owner, each clearing itself when its cause goes. |
| `Find And Follow Address` | property, editable | On (default) / Off: the switch that stops every search, adoption and follow. |
| Actions | Composer | `Pair TV`, `Enter PIN` (a STRING parameter, see the sibling), `Cancel Pairing`, `Forget Pairing`, `Find TV`, `Use This Address`, `Use This TV`, and the owner's Q2, Q3 and Q5 choices. |
| Events | programming | Turned On Outside Control4, Turned Off Outside Control4, Input Changed Outside Control4, Power On Failed, TV Not Answering, TV Answering, Pairing Lost. |

## 0. Facts the policy rests on

| # | Fact | Mark |
| --- | --- | --- |
| F1 | **The API**: HTTPS only, JSON bodies, every answer carries `STATUS.RESULT`; HTTP 200 even for failures, so the result is in the body. Keys and cnames come in mixed case across firmware. An authenticated request carries a literal `AUTH` header. | DOC EXV; CODE PYV `_protocol.py`; VZA §1, §26 |
| F2 | **The certificate** names `BG2.prod.vizio.com`, not the TV's address, so hostname verification fails; every client turns verification off. `C4:url` verifies host and peer by default and lets a driver turn either off, or replace the CA bundle with `ssl_cabundle` (relative to the package on this controller). No API exposes the peer certificate, so a driver cannot pin it trust-on-first-use. | DOC EXV; CODE PYV (`ssl=False`); SDK API 35_url/_12-SetOption; PRECEDENT HUE design.md "Certificates" and discovery.lua header |
| F3 | **TLS versions**: 2016 D-series firmware speaks only TLS 1.0 with unsafe legacy renegotiation, which current OpenSSL refuses. The owner's E65 answered the VM's requests (UNIT), so its TLS suits the VM's OpenSSL; the controller's own TLS stack is another matter. | REPORTED PYV#133; UNIT; controller UNKNOWN V4 |
| F4 | **The port**: 9000 on firmware before 4.0, 7345 from 4.0 (update 4.0.23.2, March 2018). After that update a client still on 9000 got a TLS handshake failure, not a refusal. pyvizio picks the first port that accepts a TCP connection, 7345 first; Home Assistant's 2026.9 regression (a client that used 443) shows that an open port is not the API. The owner's set answers on 7345 (UNIT). | DOC EXV; REPORTED PYV#7, VSC#9, VSC#23, EXV#15, HA#181309; CODE PYV `DEFAULT_PORTS`; UNIT; 9000's behaviour on the E65 UNKNOWN V2 |
| F5 | **Unauthenticated reads**: `GET /state/device/deviceinfo` returns `SERIAL_NUMBER`, `DIID`, `MODEL_NAME`, `VERSION`, `API_VERSION`, `CAST_NAME`, an `INPUTS` list and capability flags, also in standby. The serial and version leaves of the settings tree answer without a key on some firmware while the ESN needs pairing; 2020 firmware moved those leaves under `admin_and_privacy`. | UNIT (deviceinfo, in standby); REPORTED PYV#114; CODE PYV `_ALT_*`; VZA §3 |
| F6 | **Pairing**: `PUT /pairing/start` with the client's `DEVICE_ID` and `DEVICE_NAME` puts a four-digit PIN at the top of the screen and returns `PAIRING_REQ_TOKEN` and `CHALLENGE_TYPE`; `PUT /pairing/pair` with the PIN returns `AUTH_TOKEN`; `PUT /pairing/cancel` ends it. Results include `PAIRING_DENIED` (wrong PIN), `CHALLENGE_INCORRECT`, `VALUE_OUT_OF_RANGE`, `MAX_CHALLENGES_EXCEEDED`, `BLOCKED` (a pairing already in progress), `TOO_MANY_PAIRED_DEVICES`. The official app never retries a pairing error and always cancels before pairing again. A stale `BLOCKED` lasted until one user left the TV off for hours; Home Assistant's advice for a missing PIN screen is a power cycle. Cancel answered `INVALID_PARAMETER` on one 2021 set; start answered `FAILURE` while showing a PIN on another. A `pairing/unpair` route exists in the app. | DOC EXV; CODE PYV `api/pair.py`; APK VZA-APK §5, §6; REPORTED VSC#1, EXV#27, EXV#43; HA-DOC |
| F7 | **The token** is an opaque string with no expiry and no refresh, bound on the TV to the `DEVICE_ID` sent at pairing; pairing again under the same id replaces it; a factory reset removes it. A request without a key gets `REQUIRES_PAIRING`; what a wrong or revoked key gets is not reported anywhere read. | APK VZA §18, VZA-APK §2; REPORTED PYV#114 (no key); wrong key UNKNOWN V11 |
| F8 | **Power**: `GET /state/device/power_mode` answers 0 or 1; the official app polls it every second. The community notes mark it authenticated and the clients send the key, yet a 2016 P-series user read it before pairing, and the owner's set answered it (0, in standby) during a look that had no completed pairing (UNIT; that it was sent without a key is read from `local/`, which holds no token). Keys: power off codeset 11 code 0, power on 11/1, toggle 11/2. One user saw "power on" turn his set off (M658-G1, firmware 7.0.120.1-1); another's did not. The Blank Screen feature darkens the panel with `power_mode` still 1. | DOC EXV, EXV#3; CODE PYV `const.py`; REPORTED VSC#1, PYV#163; VZA §16, §29; UNIT; without a key UNKNOWN V11 |
| F9 | **Power Mode**: Eco (factory default, under 0.5 W off) or Quick Start (powers on faster, turns on when something casts to it), set in the menu under System, Power Mode. In Eco the TV does not listen while off, so a network power-on fails; one client hung on a request when the set dropped off Wi-Fi at power-off. The setting is a menu leaf the API can read and write (`menu_native/dynamic/tv_settings/system/power_mode`). The owner's set answered in standby (UNIT), so it is most likely in Quick Start. | DOC QSG, EXV; HA-DOC; REPORTED HB#1; APK VZA-APK §6 routes; owner's setting ASSUMED, V3 reads it |
| F10 | **Inputs**: `GET .../devices/current_input` gives the current input's `VALUE` and a `HASHVAL`; `GET .../devices/name_input` lists inputs with a fixed `NAME`, a `CNAME` (`hdmi1`), the custom name in `VALUE.NAME` and `ENABLED`; a change is `PUT current_input` with `REQUEST: MODIFY`, the input name and the current input's `HASHVAL`. Firmware changed the accepted names (`HDMI-1` to `hdmi1`) in 2022-2023. Hidden inputs stay in the list and cannot be selected. While an app or a cast runs, the current input reads `CAST` or `SMARTCAST`. A menu leaf `input_at_power_on` offers SmartCast or the last used input. | DOC EXV; REPORTED PYV#140, PYV#14, EXV#36, HA#83689 via EXV#36; CODE PYV `INPUT_APPS`; VZA §29 |
| F11 | **HASHVAL** is assigned by the TV per item and changes with the item's value; a write must echo the **current** state's hashval; a stale one gets `HASHVAL_ERROR` (pyvizio saw `INVALID_PARAMETER`/`FAILURE` for the same race). Only `menu_native` writes need one; keys, app launch and pairing do not. | APK VZA-APK §1 (verified there on hardware); VZA §13, §17 |
| F12 | **Keys**: the official app sends only `KEYPRESS`; `KEYDOWN`/`KEYUP` are accepted but no hold exists; a `KEYLIST` of several keys is played in order (a soundbar dropped every key after the fourth). | APK VZA §19, §29, §33 |
| F13 | **Volume**: 0 to 100 on a TV; read from the `audio/volume` leaf (the `audio` collection may omit it). Firmware whose `API_VERSION` is at least `2.0.0-2031.0014` also has flat `/audio/volume/level` (absolute, one request) and `/audio/volume/mute`, which a later app release stopped using. Volume moved in standby on a 2023 set; mute did nothing in standby by any method. The owner's set's `API_VERSION` (in `local/`) is above that threshold. | APK and hardware VZA §30, §31; HA#179254; UNIT; whether the flat endpoints work on the E65 UNKNOWN V9 |
| F14 | **Wedges and load**: a 2017 M-series answered commands for about a day after each reboot and then stopped until rebooted; three displays answered `OK` to commands they ignored until the phone app was opened; soundbars returned HTTP 503 or stopped answering until power-cycled. pyvizio added a one-request semaphore against "device overloading"; vizaio suspects bursts of GET-then-PUT. | REPORTED EXV#17, PYV#175, PYV#118, PYV#112; VZA §17, §20 (the cause is their inference) |
| F15 | **Timeouts**: the official app connects within 2 s, writes within 3 s, reads within 10 s. Home Assistant polls every 30 s. | APK VZA §25; HA-DOC |
| F16 | **No push**: the app opens its event socket only to Google-Cast-discovered sets, on an insecure port that a 2023 set refused; registering for events "succeeded" with no socket behind it. REST polling is the only state path. | APK and hardware VZA-WS |
| F17 | **Discovery**: the app browses mDNS `_viziocast._tcp` only; pyvizio also searches SSDP for DIAL; older notes searched SSDP for a Kinoma shell type; a 2021 firmware stopped answering SSDP. The owner's set answers mDNS for `_viziocast._tcp`, `_airplay._tcp` and `_hap._tcp` and does not answer an SSDP M-SEARCH; the house's 2021 set answers SSDP DIAL and `_googlecast._tcp`. The `_viziocast._tcp` TXT carries `name` and `id` (meaning unknown). Home Assistant keys a TV on its serial and moves the host when zeroconf finds the same serial elsewhere. | APK VZA §27; CODE PYV; DOC EXV; REPORTED EXV#31, EXV#9; UNIT; CODE HA-CODE (`async_step_zeroconf`, unique id from the serial); HA-DOC; HA#176369 |
| F18 | **Firmware updates** are pushed automatically to an internet-connected set and installed while it is off; powering it on during one stops it and queues it again. Past updates moved the port (2018), moved leaves (2020), dropped SSDP (2021) and changed input names (2022-2023); older firmware lacks newer routes and may answer a plain HTTP 404 instead of `URI_NOT_FOUND`. | REPORTED FW-GUIDE; F4, F5, F10, F17; HA#181206, HA#181128 |
| F19 | **HTTP quirks**: a PUT carrying `Expect: 100-continue` got HTTP 417; invalid JSON gets no status at all. | REPORTED EXV#28, EXV#26 |
| F20 | **CEC**: the CEC menu discovers devices and puts their names on the Input menu; a mode "ARC only" is reported; ARC commonly needs CEC on. The owner's rule: nothing relies on CEC. | DOC CEC-MAN; REPORTED (Sonos community, search summary); the owner's rule (Hue #531) |
| F21 | **Control4 tools**: `C4:url` (2.10.5) with `timeout`, `connect_timeout` and the TLS options, and `Cancel`; `C4:SendWOL` broadcasts on the local network only, not over Wi-Fi, without confirmation; `C4:GetDeviceMAC` reads the controller's ARP table and is nil for a sleeping host; UDP connections for a multicast query (`CreateNetworkConnection`, `NetConnect`); `ReceivedFromNetwork` names the sender only from 4.0. On this house's controller a legacy unicast mDNS query from Director's ephemeral port was answered by the Hue bridge (OS 3.4.2), and port 5353 belongs to Director. | SDK API 35_url/_0-Header, _12-SetOption, _2-Cancel; 32_serial_network_device/_22-SendWOL, _7-GetDeviceMAC, _1-CreateNetworkConnection, _23-NetConnect, _15-ReceivedFromNetwork; PRECEDENT HUE `common/mdns.lua`, `discovery.lua` |

### What each state looks like from the controller

| TV state | TCP 7345 | deviceinfo (no key) | `power_mode` | mDNS `_viziocast._tcp` |
| --- | --- | --- | --- | --- |
| On, picture | accepts | answers (UNIT) | 1 | answers (UNIT) |
| On, Blank Screen | accepts | answers | 1 (VZA §29) | answers (ASSUMED) |
| Off, Quick Start | accepts (UNIT) | answers (UNIT) | 0 (UNIT) | UNKNOWN (V1) |
| Off, Eco | silent; a request may hang (HB#1) | none | none | none (ASSUMED) |
| Booting after mains returned, or after a firmware install | refused, then accepts (ASSUMED) | none, then answers | none, then 0 or 1 | none, then answers |
| API wedged | accepts | slow, 503 or none (REPORTED for soundbars, PYV#112) | `SUCCESS` to commands that do nothing (PYV#175) | may still answer (ASSUMED) |
| Unplugged, cable out, moved | silent | none | none | none, or answers from the new address |

The driver cannot tell "off in Eco" from "unplugged" or "moved while off":
all three are silence. It can tell them apart **only with what it read
before the silence**: the Power Mode setting (V3), and whether the silence
began within seconds of a `power_mode` 0 it saw itself.

## 1. Address and identity (the owner's decision of 2026-12-05)

The design this section makes concrete, adapted from the AWOL contract (AF)
and the Hue driver's discovery (HUE), which runs on this controller today:

- **Identity** is the pair (`SERIAL_NUMBER`, `DIID`) from an
  unauthenticated `GET /state/device/deviceinfo`, both compared exactly.
  The model, cast name, firmware and `INPUTS` list are shown, never keyed
  on. The token goes only to an address that has just passed this check.
- **A search** is one legacy unicast mDNS query for
  `_viziocast._tcp.local` from Director's ephemeral port (the Hue pattern:
  one datagram, a repeat after 1 s, answers taken for 3 s), then an identity
  check at each address that answered, at the SRV port first, then 7345,
  then 9000 (V2 decides whether 9000 is ever needed for this family).
  A candidate counts only if its address is private or link-local, never
  the internet (HUE `mdns.usable_address`).
- **Adoption** (the binding is empty and has never held an address, AF4):
  automatic when exactly one VIZIO TV answers that no other device of this
  driver holds, and no candidate is still unresolved; or when the stored
  serial answers (a device that lost its address but kept its identity).
  With two or more unclaimed candidates, nothing is adopted: they are
  listed for a click.
- **Following** (the binding holds an address): automatic only to an
  address where the stored serial and DIID answer, after the bound address
  stopped answering as that TV; capped at 3 an hour and 6 a day (AF's
  caps); logged with the old address; the dealer's next typed address wins.
- **The stops**: the dealer clearing the address is permanent (nothing
  searches or writes again until a click); `Find And Follow Address` Off
  stops everything; a typed address is pending until the stored TV answers
  there.
- **The sweep** of the controller's /24 (TCP 7345 connects, then the
  identity check) is a click, at most once an hour, as in the Hue driver.

| # | Case | What the TV does | What the driver sees | Rule (A/O/F) and what Composer shows | Check |
| --- | --- | --- | --- | --- | --- |
| A1 | **First add, empty address**, one VIZIO TV on the LAN | Answers mDNS (UNIT) and deviceinfo (UNIT) | One candidate, unclaimed | **A**: adopt (fill the binding, store serial, DIID, port); `Last Action` "Found Room A TV (E65-E1, serial …000A) at 10.0.2.160:7345; pair it to control it". Nothing else is sent. The PIN of the pairing appears on that TV, which is the person's confirmation. **F**: any keyed request before pairing | V1 |
| A2 | **First add, several VIZIO TVs**, or one that another device of this driver holds | Each answers | Two or more unclaimed candidates, or only claimed ones | **O**: listed in `Find TV` with model, cast name, serial tail and "used by device 9030" where claimed; `Use This TV`. **F**: picking the first, the lowest or the loudest; adopting a claimed one | — |
| A3 | **First add, the TV off in Eco** (or off with mDNS silent in standby) | Silent | Nothing | **A**: keep looking on AF's ladder (5 s, 60 s, 2, 5, 10 min, then every 15 min, each one query); `Status` "No VIZIO TV answers yet: switch the TV on once (or set its Power Mode to Quick Start)". **O**: `Use This Address`; the sweep. **F**: a sweep or a scan without a click; Wake-on-LAN (no MAC is known) | V1 |
| A4 | **The TV gets a new DHCP address while on** (no reservation; a new router) | Answers at the new address; the old one goes silent | Polls time out; after the confirm window, one search | **A**: follow when the stored serial and DIID answer at a new address; `Last Action` "Same TV (serial …000A) now at 10.0.2.161; was 10.0.2.160". The power machine keeps its state and intent (AF27): a follow is not an off and an on, and fires no power event. **F**: following on a name, a model or an unconfirmed answer | — |
| A5 | **Moved while off** | Quick Start: whether mDNS answers in standby is unknown; deviceinfo does (UNIT). Eco: silent until switched on | A Control4 `ON` meets silence at the old address | **A**: inside the `ON`, one search at once and again 30 s in; follow if the stored serial answers; the `ON` keeps its deadline (AF FW2). If the TV is only seen when someone switches it on with its remote, it is found then. **F**: a sweep without a click | V1 |
| A6 | **Ethernet to Wi-Fi, or back** (a switch port powered down, a cable pulled, as in HA#176369) | Another interface, another MAC, most likely another lease | Silence, then the same serial at another address | **A**: an ordinary follow (A4): identity is the serial, not a MAC (unlike the projector's case). The stored Wake-on-LAN MAC no longer matches; it is learned again from ARP after the next answer (section 3, P6). When the MAC changes with the follow, `Status` adds "on another network interface (Wi-Fi?): Wake-on-LAN may not reach it" (Wake-on-LAN does not work over Wi-Fi, SDK; that a MAC change means Wi-Fi is ASSUMED) | — |
| A7 | **Another device takes the old address** | A host without the API (refused or silent), another brand, or another VIZIO | deviceinfo fails or reports another serial | **A**: every state-changing command and every keyed request is held (the token never goes there); one search for the stored serial per held episode; follow if found (AF FW3). `Status` "10.0.2.160 now answers as another device: nothing is sent there". `Attention` | — |
| A8 | **Two VIZIO TVs swap addresses** (both leases changed) | Each answers at the other's address | Each device sees a foreign serial at its address | **A**: both hold, both search, both follow, each to its own serial; a device whose own check says it is at a wrong address does not hold that address against the other (AF MD8) | — |
| A9 | **The TV is replaced** (a new unit, same or another model) | A new serial and DIID; factory settings (Eco, no pairing) | The stored serial is gone; an unclaimed VIZIO answers | **O**: `Use This TV` (stores the new identity, keeps the old one for `Use Previous TV`, and the pairing must be redone: the token belonged to the old set). **F**: adopting it by itself, even as the only candidate: an address that once held a TV is not empty (AF4), and in a two-TV house the "only candidate" may be the other room's set | — |
| A10 | **A second VIZIO TV in the project** (device 9030 added for 10.0.2.161) | Both answer mDNS | 9030's search sees 9020's TV claimed and one unclaimed | **A** (the owner's rule): adopt the one unclaimed TV. **Residual, stated**: if the second set is off in Eco and invisible, and 9020 has not yet adopted, a new device may adopt the wrong TV; `Last Action` names cast name and serial tail, and the pairing PIN appears on the wrong screen, so the mistake shows at once and `Use This TV` or one typed address fixes it. **F**: adopting while any candidate is unresolved | — |
| A11 | **The port changes 9000 → 7345** (a pre-2018 firmware updated) | The old port refuses or fails the TLS handshake (F4) | Connection errors at the stored port while the address answers ping or other ports | **A**: probe the same address on the other port with the identity check; switch when the stored serial answers; `Last Action` "API port is now 7345 (after a firmware update?)". **F**: deciding on a TCP connect alone (F4); trying ports beyond 7345 and 9000 | V2 |
| A12 | **The cast name is changed** (in the app or the TV menu) | `CAST_NAME` and the mDNS instance name change | A new name in deviceinfo | **A**: show it. **F**: keying on it; renaming the Control4 device after it | — |
| A13 | **The dealer types an address** | — | `OnNetworkBindingChanged` (sibling N1) | **A**: pending until the stored TV answers there (persisted); no follow while pending; if a different serial answers, hold and offer `Use This TV`. The dealer's address always wins over a follow | — |
| A14 | **The dealer clears the address** | — | Binding empty | **A**: stop all traffic; never search or adopt again by itself (AF4's permanent stop). **O**: `Find TV`, then `Use This Address` | — |
| A15 | **A hostname is typed** | — | `GetBindingAddress` returns a name | **A**: used as typed, resolved per request; **F**: following or adopting (name resolution tracks a move by itself) | — |
| A16 | **The TV is on another subnet or VLAN** | mDNS and Wake-on-LAN do not cross a router (link-local multicast; SDK for Wake-on-LAN); HTTPS does | No answer to the search; a typed address works | **A**: run on the typed address; following is impossible and `Status` says so once. **O**: the manual's advice (same segment, or a DHCP reservation). **F**: sweeping other networks | — |
| A17 | **Multicast filtered** (IGMP snooping, a mesh, a managed switch) | Answers are dropped on the way | Silence to every search | **A**: as A16; the sweep is offered. `Status` "No mDNS answer on this network; type the address or run Find TV ▸ search the network" | — |
| A18 | **Short leases: the address changes again and again** | — | More than 3 follows an hour or 6 a day | **F**: following until the cap clears; `Attention` "The TV's address keeps changing: reserve it in the router". **O**: a click follows at once | — |
| A19 | **A host imitates the TV** (answers mDNS and echoes the serial and DIID) | — | Indistinguishable: TLS is unverified (F2) | **Residual, accepted for a home LAN**: the token would reach it. Limited by: candidates only on private or link-local addresses, follows only after the bound address stops answering as the TV, the caps, and the switch Off. The manual says so (AF DS21) | — |
| A20 | **The answer comes from a sleep-proxy-like responder or a stale cache** (an mDNS answer naming an old address) | — | An address in mDNS that fails the identity check | **A**: nothing; mDNS is a hint, the identity read decides | — |

## 2. The TV's life: firmware, reset, pairing loss, replacement

| # | Case | What the TV does | What the driver sees | Rule (A/O/F) and what Composer shows | Check |
| --- | --- | --- | --- | --- | --- |
| L1 | **A firmware update installs while the set is off** | Downloads and installs in standby, rebooting; an update interrupted by a power-on stops and is queued again (FW-GUIDE) | Silence for minutes while Control4 believes it off, then a new `VERSION` and possibly a new `API_VERSION` | **A**: on a version change, re-measure read-only: the port (A11), the leaf paths (F5), the input names (F10), the volume route (F13), `/state_extended` if advertised; `TV` row "firmware (old) → (new), seen 03:12". **F**: re-applying anything; sending keys to "check" | — |
| L2 | **Firmware changes API behaviour** (a moved route, a renamed input value, an HTTP 404 where `URI_NOT_FOUND` was) | Varies | A feature that answered now fails twice | **A**: fall back only where the meaning is the same (the other leaf path; the input name re-read from `name_input`; the menu volume leaf instead of the flat one); treat 404 and `URI_NOT_FOUND` alike (HA#181128); report what was lost. **F**: guessing a new route or a new value format | — |
| L3 | **Control4 turns the TV on during an install** | The install stops and is queued (FW-GUIDE) | Normal power-on | **A**: nothing special; the next standby resumes it. **F**: delaying power-ons to "let it finish" | — |
| L4 | **Factory reset** (menu, or a support call) | Pairings gone (F7), Power Mode back to Eco (F9's default), cast name and input names reset, Wi-Fi credentials gone (a wired set keeps its lease, ASSUMED) | A keyed request answers as unpaired (V11); deviceinfo still gives the same serial and DIID (ASSUMED: they are hardware identity) | **A**: stop keyed traffic; keep the token (it may be a transient state, PR11); `Attention` checklist "The TV seems reset: pair again (Pair TV), set Power Mode to Quick Start, set Power-on input". **O**: `Pair TV`. **F**: starting a pairing by itself (a PIN on the screen, and a loop if nobody answers it) | V11 |
| L5 | **Someone removes our pairing on the TV**, or a client re-pairs with our `DEVICE_ID` | The token stops working | As L4, without the version or settings change | **A**: as PR11. Whether the TV menu can list and remove paired clients is unknown (the settings tree has a `mobile_devices` branch, EXV) | V17 |
| L6 | **Mains cut, then restored** | Silence; then a boot. Whether a VIZIO comes back off or on after a power cut is not documented (ASSUMED: standby) | Not Answering, then `power_mode` 0 or 1 | **A**: report; adopt whatever the read shows; event TV Answering. **F**: switching it on or off to match Control4's belief after power returns | V15 |
| L7 | **The TV is unplugged for good** (moved to another room, sold) | Silent forever | Not Answering | **A**: after a long silence, poll once every 60 s (section 8), `Status` "No answer since 2 Dec". **F**: deleting or disabling anything | — |
| L8 | **Replaced by a newer model** (2021+, API 3.x) | Another serial (A9); newer routes (`state_extended`, a new input route) | As A9 | **O**: as A9; capabilities measured after `Use This TV`, newer routes used only where measured (VZA §22 "capability-gated"). **F**: assuming the old model's quirks or the new model's routes without a read | — |
| L9 | **The TV's clock is wrong** (after a power cut, no internet) | `TIME` in answers is the TV's (EXV) | — | **A**: never used. The driver's timers are Control4's; with peer verification off (Q6), the certificate's dates do not matter. If the contract chooses a pinned bundle instead, a TV certificate outside its validity window against the controller's clock would fail: a reason to measure the certificate first (V4) | V4 |
| L10 | **The set reports a value the driver does not know** (`power_mode` 2, a new input cname, a new result string) | — | Unparsed value | **A**: logged, shown in `Attention`, last good state kept. **F**: acting on it | — |

## 3. Power

| # | Case | What the TV does | What the driver sees | Rule (A/O/F) and what Composer shows | Check |
| --- | --- | --- | --- | --- | --- |
| P1 | **On** | Answers everything | `power_mode` 1 | **A**: poll (section 8); nothing else. `Power State` On | — |
| P2 | **Off in Quick Start** | API up, `power_mode` 0 (UNIT) | 0 | **A**: slow poll; `Power State` Off | V14 |
| P3 | **Off in Eco** | Drops off the network at power-off (HB#1); silent until switched on by hand | Silence beginning within seconds of a 0 the driver saw | **A**: with Power Mode read as Eco (P4), silence after an off is **Off**, not a fault; requests are not repeated into the silence (a request may hang, HB#1: every request has its own deadline). `Power State` "Off (Eco mode: the TV can't be switched on over the network)" | V16 |
| P4 | **The Power Mode setting** | A menu leaf (F9) | Read once paired, after each firmware change, and once a day while on | **A**: read and show in `TV Settings`; `Attention` when Eco: "Power Mode is Eco: Control4 cannot switch the TV on. Set Power Mode to Quick Start (TV menu ▸ System ▸ Power Mode)". **O** (owner Q2): `Use Quick Start Mode`, one GET and one hashval PUT, read back. **F**: writing it by itself (it raises standby power, a choice for the owner) | V3 |
| P5 | **Control4 `ON` with the TV off in Quick Start** | Takes the power-on key | A fresh `power_mode` 0 | **A**: send key 11/1 once, only right after that fresh 0; confirm by reading 1 within the window (proposal: 10 s, every 1 s); if still 0 at the window's end, one more key after one more fresh 0, then Power On Failed. **F**: resending without a fresh read (PYV#163: "power on" toggled on one firmware); ever using the toggle 11/2 | V6, V7 |
| P6 | **Control4 `ON` with the TV silent** (Eco, a power cut, a moved set, a wedge) | Silent | No answer | **A**: inside the `ON` only: one search (A5); if a MAC is known (learned by ARP after an earlier answer, F21), a bounded Wake-on-LAN burst (owner Q4: harmless if ignored, may help sets whose API sleeps, EXV's note), each followed by reads; at the deadline, Power On Failed with the likely cause (Eco if read so, else power, network or address). **F**: Wake-on-LAN or searches on a timer outside a Control4 `ON`; marking the TV on | — |
| P7 | **The first seconds after power-on** | Picture comes up; SmartCast may take the screen when `input_at_power_on` is SmartCast (F10); whether keys and input writes are ignored for a while is unknown | `power_mode` 1, then the current input may change to `SMARTCAST` or `CAST` by itself | **A**: the input step of a Control4 power-on starts with a fresh read, sets the input, reads back, and sets again while the read disagrees, at least 2 s apart, at most 5 sets within 30 s of power-on (proposals until V6); Power On Failed `input_failed` after. **O** (owner Q3): set `input_at_power_on` to the last used input (a click, or the manual's menu step). **F**: correcting the input outside a sequence Control4 started | V6, V8 |
| P8 | **Control4 `OFF`** | Takes key 11/0 | A fresh 1 | **A**: key 11/0 once after the fresh 1; confirm 0 (Quick Start) or silence (Eco, P3). **F**: resending without a fresh read | V6 |
| P9 | **Turned on outside Control4** (its remote, a cast, a voice assistant, a CEC device, the app) | `power_mode` 1 | The poll | **A**: `Power State` On; `ON` to the proxy (truthful); event Turned On Outside Control4. **F**: selecting an input, turning a room on, or turning the TV back off | — |
| P10 | **A cast wakes the TV and takes the screen** (Quick Start turns on for a cast, QSG) | On, input `CAST` | P9 plus an input change | **A**: as P9 and I6. **F**: switching back | — |
| P11 | **Turned off outside Control4** (remote, sleep timer, auto-off without signal, CEC) | 0, or silence in Eco | The poll | **A**: `Power State` Off; `OFF` to the proxy; event Turned Off Outside Control4. **F**: waking it again | — |
| P12 | **Blank Screen** (mute held 5 s on the remote) | Panel dark, sound on, `power_mode` 1 (VZA §29) | On | **A**: shows On (nothing tells the blank apart); the manual says so. **F**: exposing Blank Screen as an action in v1 (no read-back exists) | — |
| P13 | **`ON` and `OFF` seconds apart** | — | Desired state flips | **A**: the last command wins; a key already written is never recalled; the opposite key goes once a fresh read shows the TV reached the first state or its window ends | — |
| P14 | **Silence while the TV was on** (Quick Start or unknown mode) | Unplugged, network, wedge, moved | Two failed polls 5 s apart | **A**: `Power State` Not Answering, never Off without evidence; event TV Not Answering; one search (A4). **F**: telling Control4 `OFF` | — |
| P15 | **A key while the API is busy or slow** | — | A late answer | **A**: section 4, T4 and T6 | — |

## 4. The API's traps

| # | Case | What the TV does | What the driver sees | Rule (A/O/F) and what Composer shows | Check |
| --- | --- | --- | --- | --- | --- |
| T1 | **The API wedges** (F14) | Answers slowly, with 503, or with `SUCCESS` to commands it ignores | Timeouts while TCP accepts; read-backs that never follow commands | **A**: back off to one read a minute; `Status` "The TV's network control stopped responding (a known VIZIO fault): switch the TV off at the wall for a minute". **O** (owner Q5): `Restart TV` (the `soft_power_cycle` menu action, if V12 finds it on the E65). **F**: restarting the TV by itself; connection storms | V12, V13 |
| T2 | **Load from other clients** (the phone app polls power every second, EXV#3; Home Assistant every 30 s; Homebridge) | Slower answers | Latency | **A**: one request in flight per TV from this driver, always; log the latency; `Status` names slowness only when it costs a command its deadline | V13 |
| T3 | **HASHVAL stale on a write** (the input, a setting) | `HASHVAL_ERROR` (or `INVALID_PARAMETER`) | That result | **A**: one fresh GET and PUT; then report. **F**: a second retry; ever computing a hashval | — |
| T4 | **`SUCCESS` for a command that did not land** | F14 | The read-back disagrees | **A**: the command ends "accepted, not confirmed"; one retry only for absolute commands (input, level, discrete power after a fresh read); never for steps or toggles | — |
| T5 | **A late answer after the driver gave up** | The TV may still act | Answer after the timeout | **A**: `C4:url` transfers are cancelled at their deadline (SDK `Cancel`); since a timed-out PUT may have run, the same rule as T4 holds: absolute commands only after a read, steps and toggles never | — |
| T6 | **Timeouts** | — | — | **A**: connect 3 s, whole request 10 s (the app's 2 s and 10 s plus a margin for the controller); a deadline on every sequence | — |
| T7 | **`Expect: 100-continue`** | HTTP 417 (EXV#28) | 417 | **A**: never send `Expect`; bodies stay small (curl adds it only for larger bodies, ASSUMED); a 417 is logged as a bug | — |
| T8 | **Invalid JSON** | No status (EXV#26) | A body without `STATUS` | **A**: every body comes from one encoder with specs; a missing status is an error, never a success | — |
| T9 | **TLS** (F2, F3) | Self-signed, CN not the address | — | **A**: peer and host verification off for the TV only (a departure, owner Q6), never for any other host; a TLS failure is reported as "the controller cannot speak this TV's TLS" (a 2016 set). **F**: falling back to HTTP (the API has none, EXV) | V4 |
| T10 | **Mixed-case keys, two leaf paths, 404 against `URI_NOT_FOUND`** | F1, F5, F18 | — | **A**: keys normalised once at parse; leaf paths tried in a fixed order, the winner remembered until the next version change | — |
| T11 | **No key hold** (F12) | — | — | **A**: a Control4 hold is a bounded run of single presses (sibling R6). **F**: `KEYDOWN` without a matching `KEYUP` | — |
| T12 | **Several keys in one `KEYLIST`** | Played in order (F12) | — | **A**: allowed for a volume run of up to 8 steps, provisional (V9). **F**: long lists | V9 |

## 5. Pairing

The flow (sibling section 5 has the Composer side): the dealer clicks
`Pair TV`; the driver checks the identity and `power_mode` 1 (the PIN is
shown on a lit screen; whether a start in standby wakes the set or fails is
unknown, V5); sends one start with this device's `DEVICE_ID` and the name
"Control4"; `Pairing` reads "Waiting for PIN (90 s left)"; the dealer
clicks `Enter PIN` with the four digits; the driver sends one pair, stores
the token encrypted and reads one keyed value to prove it.

| # | Case | What the TV does | What the driver sees | Rule (A/O/F) and what Composer shows | Check |
| --- | --- | --- | --- | --- | --- |
| PR1 | **The PIN is never entered** | The PIN stays on screen for an unknown time | No `Enter PIN` within the window | **A**: at 90 s (proposal; V5 measures the TV's own timeout), one cancel; `Pairing` "PIN not entered in time: Pair TV to try again". **F**: a new start by itself | V5 |
| PR2 | **Wrong PIN** | `PAIRING_DENIED` | That result | **A**: say so and allow one more `Enter PIN` on the same session only if V5 shows the session survives a wrong PIN; otherwise cancel and say "Pair TV again". **F**: any PIN the person did not type; any search of PINs | V5 |
| PR3 | **`MAX_CHALLENGES_EXCEEDED`** | The TV refuses for a while it alone decides (VZA-APK §5) | That result | **A**: cancel once; `Pairing` "Too many wrong PINs: wait a few minutes, then Pair TV". **F**: a timer that tries again | — |
| PR4 | **`BLOCKED`** (another pairing open: ours left stale, the phone app, Home Assistant, the VM prototype) | Refuses to start | That result | **A**: one cancel with our own `DEVICE_ID`, then one start; if still blocked: `Pairing` "The TV is already pairing with another app: close it, or switch the TV off for a while, then Pair TV" (VSC#1, HA-DOC). **F**: cancelling with any id but ours; a loop | — |
| PR5 | **Two clicks, or two devices of this driver pairing one TV** | A second start meets `BLOCKED` or replaces the first | — | **A**: one open pairing per device; a second `Pair TV` while one is open says "already waiting for the PIN"; a sibling that holds the same serial is named (sibling L10). **F**: two devices fighting over one TV's PIN | — |
| PR6 | **Cancel refused** (`INVALID_PARAMETER` on a 2021 set, EXV#27) | The PIN may stay until it times out | That result | **A**: report once; nothing more | V5 |
| PR7 | **Start answers `FAILURE` while a PIN shows** (EXV#43) | — | No request token | **A**: report "the TV showed a PIN but did not accept the pairing: cancel on the TV, Pair TV again". **F**: guessing a token | — |
| PR8 | **`TOO_MANY_PAIRED_DEVICES`** | Refuses | That result | **A**: `Pairing` "The TV holds too many paired apps: remove one on the TV (if its menu allows) and Pair TV". **F**: advising a factory reset (it costs every setting and the owner's other pairings) | V17 |
| PR9 | **`VALUE_OUT_OF_RANGE`** | — | — | **A**: the PIN is checked as four digits before sending; never reached in practice | — |
| PR10 | **The client identity** | The token is bound to `DEVICE_ID` (F7) | — | **A**: `DEVICE_ID` drawn once per device, persisted and mirrored in a read-only row (sibling L15) so a re-pair after a lost store replaces the TV's old entry; the name is the plain "Control4". **F**: sharing a `DEVICE_ID` with another device, another project or the VM prototype; rotating it to get round an error | — |
| PR11 | **The token stops working** (L4, L5) | `REQUIRES_PAIRING` or another refusal (V11) | Two refusals 30 s apart on keyed reads, the identity unchanged | **A**: stop keyed traffic; keep the token; `Pairing` "Rejected by the TV: pair again"; event Pairing Lost; one keyed read an hour (cheap, and it ends the state if the refusal was a firmware hiccup). **O**: `Pair TV`; `Forget Pairing`. **F**: pairing by itself | V11 |
| PR12 | **Pairing while the TV is off in Eco** | Unreachable | — | **A**: `Pairing` "Switch the TV on, then Pair TV" | — |
| PR13 | **The driver is updated, restarted or deleted while a PIN is waiting** | The PIN stays | — | **A**: the open session is not persisted; at late init after an update or restart the driver sends one cancel if a session was open (a flag persisted at start); on delete, one cancel too (it only clears the PIN overlay; owner Q14 in the sibling) | — |

## 6. Inputs, apps and CEC

| # | Case | What the TV does | What the driver sees | Rule (A/O/F) and what Composer shows | Check |
| --- | --- | --- | --- | --- | --- |
| I1 | **An input renamed on the TV** | `VALUE.NAME` changes; `NAME` and `CNAME` stay (F10) | A new custom name | **A**: the map from Control4's input bindings to TV inputs uses `CNAME` (`hdmi1`); custom names are shown beside it. **F**: matching on a custom name | V18 |
| I2 | **CEC names an input** after a device is discovered (CEC-MAN) | As I1 | As I1 | **A**: as I1 | — |
| I3 | **The value a write needs changed with firmware** (`HDMI-1` against `hdmi1`, F10) | — | — | **A**: the write uses the value `name_input` reports at that moment for the mapped `CNAME`, never a constant; re-measured after a version change | V18 |
| I4 | **A hidden or disabled input** | Stays in the list; a write fails (PYV#14) | `ENABLED` false, or `FAILURE` | **A**: refuse with a reason ("HDMI 3 is hidden in the TV's input list"). **F**: mapping to another input | — |
| I5 | **An app, the SmartCast home or a cast is on screen** | Current input `SMARTCAST` or `CAST`; `/app/current` names the app | Those values | **A**: `Current Input` "SmartCast (Netflix)" or "Cast"; treated as an outside change (I6), never as an error. **F**: launching or closing apps by itself | — |
| I6 | **The input changed by the TV's remote, a cast or CEC** | — | The poll | **A**: `INPUT_CHANGED` to the proxy for a mapped input (truthful); event Input Changed Outside Control4. **F**: switching back | — |
| I7 | **Inputs that are not video inputs** (`usb`, `cast`, `airplay`, `watchfree` in deviceinfo's `INPUTS`, UNIT) | — | — | **A**: only `hdmi1` to `hdmi4` and `comp` map to Control4 video inputs (sibling R10); the rest show as SmartCast. **F**: inventing bindings for them | — |
| I8 | **CEC acts on the room** (the TV's standby switches off a receiver; a source wakes the TV) | F20 | Outside changes | **A**: reported as outside changes. **O**: the manual's setup step, CEC off, with the ARC caveat the sibling's R8 raises. **F**: relying on CEC for anything | — |

## 7. The network

| # | Case | What happens | Rule (A/O/F) |
| --- | --- | --- | --- |
| N1 | Cable or Wi-Fi drop while on | Silence, then answers again, perhaps at a new address | **A**: P14, then A4; after any silence the identity is checked before anything keyed |
| N2 | The controller reboots or Director restarts while the TV is on | The TV notices nothing (no session exists to lose) | **A**: the sibling's L12: read, report, never re-send a desired state |
| N3 | Wake-on-LAN across segments, or over Wi-Fi | Does not arrive (SDK). Hardware, 2026-12-06: the E65-E1 on Wi-Fi in Eco mode woke in 6 s from the controller's packets (wired controller, the access point passed the broadcast), so over Wi-Fi it can arrive | **A**: a failed power-on names it (P6). **F**: unicast-only Wake-on-LAN |
| N4 | Broadcast and multicast cost | Every query reaches every host | **A**: searches capped (section 8); the sweep is a click |
| N5 | The controller's own address changes, or a replacement controller | Nothing on the TV refers to the controller (no notification target exists, F16) | **A**: nothing; the token is the controller-independent part, the sibling's L16 covers its storage |

## 8. Idempotency, safety and the self-imposed limits

| Command | Kind | Retry after its bytes were written | Used by the driver on its own |
| --- | --- | --- | --- |
| Every GET (deviceinfo, power, input, inputs list, volume, settings leaves, app) | read | once, after a timeout | yes: polls, identity checks, read-backs |
| Power on 11/1, power off 11/0 | discrete by name; reported to toggle on one firmware (F8) | **only after a fresh read** shows the target not reached | only inside a Control4 `ON` or `OFF` |
| Power toggle 11/2 | toggle | never | **never** |
| `PUT current_input` (with hashval) | absolute | once, after a fresh GET (T3) | only inside a sequence Control4 started |
| Volume level (flat `level`, or the menu leaf with hashval) | absolute | once after a read; latest wins | only on a Control4 command |
| Volume keys 5/1, 5/0 | step | never | only on a Control4 command, in bounded runs |
| Mute on 5/3, mute off 5/2; flat `mute` | discrete | once after a read | only on a Control4 command |
| Mute toggle 5/4 | toggle | never | only on Control4's `MUTE_TOGGLE` |
| Navigation and other keys | key press | never | **never**; only as a pass-through, one in flight |
| `PUT /app/launch` | absolute | never by itself | only on a Control4 command (if v1 exposes apps at all) |
| Pairing start, pair, cancel | session | — | start and pair only on a click; cancel as PR1, PR4, PR13 |
| Settings writes (Power Mode, power-on input, picture, audio, CEC) | absolute, hashval | — | **never by itself**; Power Mode and power-on input only as the owner's Q2 and Q3 clicks |
| `soft_power_cycle` (Reboot TV), Blank Screen, factory reset, network settings, PIN and parental settings, `pairing/unpair` | destructive or hard to undo | — | **never**; Reboot TV only as Q5's click if the owner wants it; the rest never exposed |
| Wake-on-LAN | broadcast | bounded bursts | only inside a Control4 `ON` that met silence (Q4) |
| mDNS query | multicast, cheap | — | as section 1's ladder and caps |
| /24 sweep | up to 254 connects | — | on a click only, at most hourly |

**Polling, with the reason for each cadence** (proposals; owner Q1):

- **On**: one read every 10 s, alternating `power_mode` and
  `current_input` (or one `/state_extended` where the set advertises it,
  VZA §22; V10), so an outside power or input change shows within about
  20 s. Volume is read after a volume command and once a minute, since
  Navigators show it.
- **Off in Quick Start**: `power_mode` every 30 s, so a remote or cast
  power-on shows within half a minute; nothing else.
- **Silent** (Eco off, unplugged): one deviceinfo attempt every 60 s, so a
  TV switched on by hand is found within a minute; never a request that can
  hang beyond its deadline.
- **Inside a sequence** (power-on, input step, power-off): one read a
  second, for at most the sequence's window.
- **Never** two requests in flight to one TV, never a burst of GET-PUT
  pairs, never polling faster than this because a Navigator is open.

## 9. Case → class

| Case | Automatic | Offered (one click) | Forbidden without a click |
| --- | --- | --- | --- |
| A1 one TV, empty binding | adopt; report | — | keyed requests before pairing |
| A2 several or claimed | — | `Find TV`, `Use This TV` | picking among several; adopting a claimed one |
| A3 nothing answers | ladder of searches | `Use This Address`; sweep | sweep or scan without a click; Wake-on-LAN without a MAC |
| A4, A5, A6, A8, A11 moved, port | follow to the stored serial, within caps | — | following on names or unconfirmed answers |
| A7 old address taken | hold; one search per episode | — | any command or the token to an unverified host |
| A9 replaced | — | `Use This TV`, `Use Previous TV`, pair again | adopting it by itself |
| A10 second TV | adopt the one unclaimed | — | adopting while unresolved |
| A13, A14, A15 typed, cleared, hostname | pending; stop; use as typed | `Find TV`, `Use This Address` | following while pending, cleared or named |
| A16 to A20 segments, filtering, flapping, impostor | report; caps | sweep; a click follows | following past the caps |
| L1 to L3 firmware | re-measure read-only | — | re-applying settings |
| L4, L5, PR11 pairing lost | stop keyed traffic; keep the token; hourly check | `Pair TV`, `Forget Pairing` | pairing by itself |
| L6 power cut | report what the read shows | — | switching it to match Control4 |
| P1 to P15 power | discrete keys after fresh reads; truthful notifications; events | `Use Quick Start Mode` (Q2); power-on input (Q3) | toggles; writing settings; waking or switching off to match Control4; Wake-on-LAN on a timer |
| T1 to T12 API | one in flight; read-backs; one retry for absolute commands | `Restart TV` (Q5) | restarting by itself; retrying steps or toggles |
| PR1 to PR13 pairing | one cancel where safe; clear messages | `Pair TV`, `Enter PIN`, `Cancel Pairing` | starting a pairing by itself; any PIN not typed by a person |
| I1 to I8 inputs | map by `CNAME`; report outside changes | the manual's CEC-off step | matching custom names; switching back |

## 10. Hardware checks that remain

Each is one short step (under a minute), one ask at a time, only when the
owner says the room is free, and restores what it found. "Read-only" sends
GETs or mDNS queries from the VM and changes nothing on the TV.

| # | Check | Settles | Changes the TV? |
| --- | --- | --- | --- |
| V1 | With the TV off (Quick Start), one legacy unicast mDNS query for `_viziocast._tcp` from the VM: answered? With which SRV port and TXT keys? | A1, A3, A5 | No |
| V2 | From the VM, one TLS connection to 10.0.2.160:9000: refused, TLS failure, or an API answer? | A11, the probe order | No |
| V3 | After pairing (the VM's own pairing, never the driver's id), read `.../system/power_mode` and `input_at_power_on` | F9, P3, P4, P7 | No |
| V4 | The certificate as the VM sees it (issuer, validity, key) with `openssl s_client`; then, through the Windows session, one `C4:url` GET of deviceinfo from a probe driver with peer and host verification off, and once with them on (expect a failure) | F2, F3, T9, L9, Q6 | No |
| V5 | `Pair TV` from the VM with the owner reading the PIN: time until the PIN disappears untouched (cancel at 60 s if it is still there); one wrong PIN, then the right one on the same session; one cancel; and once a start with the TV off | PR1, PR2, PR6, the flow's standby question | The PIN overlay only |
| V6 | With the TV off: key 11/1; read `power_mode` and `current_input` every second for 30 s; the owner marks "picture"; one input set at +2 s and reads after it | P5, P7, P8, the windows | Yes |
| V7 | With the TV on: key 11/1 once; does anything change? | F8, P5 | Maybe (if it toggles, the owner switches it back) |
| V8 | Immediately after V6's power-on, one volume step at +1 s: does it land? | P7 | Yes (one step, undone) |
| V9 | `GET /audio/volume/level` and the menu leaf, read-only; later, one flat level write equal to the current level | F13, T12 | No (the write sets the same value) |
| V10 | `GET /state_extended`, read-only | section 8's on-cadence | No |
| V11 | `power_mode` and one settings leaf: once with a wrong token, once with none | F7, F8, L4, PR11; whether an unpaired device can follow power | No |
| V12 | Read the settings tree for a `soft_power_cycle` action leaf (read-only; never fired in this check) | T1, Q5 | No |
| V13 | Ten keyed GETs, one at a time, 200 ms apart: latencies, any `BUSY` or 503 | T1, T2, section 8 | No |
| V14 | deviceinfo in standby and on: identical serial, DIID, model? | section 1's identity | No |
| V15 | *Optional, needs hands:* mains off 30 s, on; seconds until deviceinfo answers, and `power_mode` after | L6, P6 | Yes |
| V16 | *Optional:* the owner sets Eco, switches off: silence or refusal at 7345, and does a Wake-on-LAN burst wake it? Quick Start restored | F9, P3, P6, Q4 | A setting (restored) |
| V17 | The owner looks (changes nothing) for a list of paired apps in the TV menu (System ▸ Mobile Devices or similar) | L5, PR8 | No |
| V18 | `GET .../devices/name_input` and `current_input`, read-only: the value format of names on this firmware | I1, I3 | No |
| V19 | The pairing start of 2026-12-05's look (a request token is in `local/`): was it completed or cancelled? If not, one cancel with that look's `DEVICE_ID` before any other pairing | PR4 | The PIN overlay only |

Parked (no one-minute test exists): a firmware update (record version,
port, leaves and input names before and after when one happens), a factory
reset (never on the house set), a second set's adoption (A10, when the
owner offers the 2021 set), DHCP changes, a replaced set.

## 11. Design rules that follow

1. **Identity before anything keyed.** After any silence, start-up
   included, the first contact reads deviceinfo and compares serial and
   DIID; a mismatch holds every keyed request until the stored TV is found
   or a click decides.
2. **The address changes only by adoption into an empty binding, by a
   follow to the stored serial, or by a click**; the dealer's own edit wins
   and clearing it is the permanent stop.
3. **Desired and observed state are kept apart.** Control4's commands set
   the desired state; reads set the observed state; the driver works to
   bring them together only inside a sequence a Control4 command started,
   each with a deadline.
4. **Receipts are not results.** Power, input, volume and mute are
   "landed" only when a read shows them.
5. **Bytes written means maybe executed.** Reads retry once; absolute
   writes once after a read; steps, toggles and keys never.
6. **No toggle, ever, for power.** Discrete keys only, each right after a
   fresh read.
7. **Start-up is silent.** A driver start reads and reports; it sends
   nothing that changes the TV.
8. **Outside changes are adopted, never corrected**, and each fires its
   event.
9. **Pairing is always a person's act.** Errors stop the attempt and say
   what to do; nothing puts a PIN on the screen by itself.
10. **Settings on the TV are the owner's.** The driver reads Power Mode and
    the power-on input and explains them; it writes them only on a click.
11. **One request in flight, short deadlines, polling at stated cadences**,
    and every capability measured per firmware.
12. **Every degradation has one `Status` line and one event**, naming the
    cause and the fix in the TV's own menu; none advises a factory reset.

## 12. Decisions for the owner

Each becomes an issue labelled `question` (the sibling's continue the
numbering).

- **Q1 (section 8).** Polling cadence: on every 10 s (alternating power and
  input), off in Quick Start every 30 s, silent every 60 s, one a second
  inside a sequence. Recommended as written; slower means outside changes
  show later.
- **Q2 (P4).** Offer a `Use Quick Start Mode` action that writes the TV's
  Power Mode (one write, read back), or only tell the owner to change it in
  the TV's menu? Recommended: offer it; never automatic, since it raises
  standby power.
- **Q3 (P7).** Offer setting the TV's power-on input to the last used input,
  so SmartCast does not take the screen after Control4 switches the TV on?
  Recommended: the manual's menu step plus the same kind of one-click offer
  as Q2.
- **Q4 (P6).** Send a bounded Wake-on-LAN burst inside a Control4 `ON` that
  meets silence, when a MAC is known? Recommended: yes (harmless if ignored;
  never on a timer). V16 shows whether it ever wakes this set.
- **Q5 (T1).** Offer a `Restart TV` action for a wedged API, if V12 finds the
  soft power cycle on the E65? Recommended: yes, as a click, never
  automatic.
- **Q6 (T9).** Turn certificate verification off for the TV only (a written
  departure: the certificate cannot match an address), or pin the TV's
  issuer if V4 shows a stable VIZIO CA? Recommended: off, unless V4 finds a
  stable issuer whose validity covers the years ahead.
- **Q7 (A10), a confirmation, not a new choice.** The owner's rule adopts
  the one unclaimed TV even in a two-TV project; the residual (a second set
  invisible in Eco) is caught by the PIN appearing on the wrong screen.
  Keep it, or offer instead whenever the project holds two devices of this
  driver (AWOL's AF5)? Recommended: keep the owner's rule.

## Sources

- pyvizio: https://github.com/raman325/pyvizio (code read at `57b9921`);
  issues #7, #14, #112, #114, #118, #133, #140, #151, #163, #175, #199.
- vizaio: https://github.com/raman325/vizaio (`docs/protocol-notes.md`,
  `docs/android-app-findings.md`, `docs/websocket-protocol-notes.md` at
  `5131743`).
- exiva's notes: https://github.com/exiva/Vizio_SmartCast_API (README at
  `6fa77e7`); issues #3, #9, #15, #17, #26, #27, #28, #31, #36, #43.
- heathbar/vizio-smart-cast issues #1, #9, #23:
  https://github.com/heathbar/vizio-smart-cast/issues
- JohnWickham/homebridge-vizio issue #1:
  https://github.com/JohnWickham/homebridge-vizio/issues/1
- Home Assistant: integration page https://www.home-assistant.io/integrations/vizio/;
  code https://github.com/home-assistant/core/tree/dev/homeassistant/components/vizio;
  issues #176369, #179254, #181128, #181206, #181309.
- VIZIO 2017 E-series quick start guide, Power Mode:
  https://manualslib.com/manual/1269957/Vizio-E43-E2-E50-E1-E50x-E1-E50-E3-E55-E1-E55-E2-E60-E3.html?page=14
- VIZIO CEC settings (D-series manual):
  https://www.manualslib.com/manual/2699188/Vizio-D24h-E1.html?page=37
- Firmware delivery (third-party support guide):
  https://sites.google.com/squaretrade.com/tvts/home/vizio/vizio-firmware-updates
- DriverWorks (local): API `35_url/`, `32_serial_network_device/_1`, `_7`,
  `_15`, `_22`, `_23`; the owner's Hue driver `src/common/mdns.lua`,
  `src/hue_bridge/bridge/discovery.lua`, `docs/design.md`; the AWOL
  project's `docs/address-follow-design.md`, `docs/edge-cases-projector.md`.
