# Control4 AV guidelines: the checklist for the VIZIO TV driver

Rule: the driver behaves in Control4 the way Control4's own TVs do, and
follows Control4's published guidance for function and UI (the project's
goal of 2026-12-05: a fully compliant, best-practice Control4 TV driver;
[`CONTRIBUTING.md`](../CONTRIBUTING.md) names this file). This is the
checklist that rule points to. Every row paraphrases one expectation, cites
where it comes from, says why an owner or a dealer would notice, applies it
to the VIZIO E65-E1 as the research of 2026-12-05 found it, and gives a
status.

It was ported on 2026-12-05, before any driver code, from the AWOL projector
project's display checklist
(`~/projects/c4-awolvision-driver/docs/c4-av-guidelines.md`, rows A1 to A92,
itself shaped after the Hue project's lighting checklist), and adapted to a
TV: the projector's rows become TV rows, the projector-only rows are dropped
(section 8), and rows the TV needs and the projector did not are added
(section 3.9). The evidence behind the TV-specific applications is
[`research/02-control4-tv-proxy.md`](research/02-control4-tv-proxy.md)
(the proxy contract) and [`research/01-smartcast-api.md`](research/01-smartcast-api.md)
(the TV's API).

**Where it stands (2026-12-05, #2).** Version 1 is designed and built:
[`v1-design.md`](v1-design.md), section 9, says row by row how v1 meets each
row that applies, and in which module;
[`smartcast-client-design.md`](smartcast-client-design.md) and
[`icons-design.md`](icons-design.md) answer for their own parts. Section 7
holds the departures, D1 to D6. The Status column below still reads
**Open** on every row: a status moves, as section 6 says, in the pull
request that brings its evidence (a spec, a `file:line` or a hardware
record), and the checks of section 5 have not run yet.

Everything here is in our own words. Only the names of commands,
notifications, capabilities, properties, functions and XML elements are
taken from the sources as they are spelled there. Example values are the
project's placeholders (TV 10.0.2.160, controller 10.0.2.10, devices 9020
and 9021, room 9100).

## Contents

- [1. Sources and short names](#1-sources-and-short-names)
- [2. What the TV can and cannot do](#2-what-the-tv-can-and-cannot-do)
- [3. The checklist](#3-the-checklist)
- [4. Where the documentation is silent or contradicts itself](#4-where-the-documentation-is-silent-or-contradicts-itself)
- [5. Checks the checklist waits on](#5-checks-the-checklist-waits-on)
- [6. How to use this checklist](#6-how-to-use-this-checklist)
- [7. Departures](#7-departures)
- [8. What was not carried over from the display checklist](#8-what-was-not-carried-over-from-the-display-checklist)

## 1. Sources and short names

The local copies under `~/c4-tools/reference/` are Snap One's DriverWorks
SDK reference. They are for reading only and never copied into this
repository; every path cited below was checked to exist on 2026-12-05.

| Short name | Path or URL |
|---|---|
| PP | `~/c4-tools/reference/docs-driverworks-proxyprotocol/source/includes/`. Sub-folders: **TVC** `28_tv_proxy_commands/`, **TVN** `29_tv_protocol_notifications/`, **TVCAP** `30_tv_capabilities/`, **TVEV** `30.5_tv_proxy_events/`, **BP** `116_proxy_and_protocol_best_practices/`, **DTC** `31.5_dynamic_transport_controls/`, **NEW** `3_whats_new/`, **UIB** `104_ui_button_proxy_capabilities/`, **RXC** `19_receiver_capabilities/`, **DVD** `16_dvd_player_proxy_commands/`, **RXP** `21_receiver_proxy_commands/` |
| FUND | `~/c4-tools/reference/docs-driverworks-fundamentals/source/includes/` |
| API | `~/c4-tools/reference/docs-driverworks-api/source/includes/` |
| XML | `~/c4-tools/reference/docs-driverworks-xml/source/includes/` |
| SDK | <https://github.com/snap-one/docs-driverworks>: `sddp/README.md`, `icon_templates/OS3/README.md`, `icon_templates/OS4/README.md`, `driver_certification/` |
| CERT | "Connects with Control4 Certified Overview" (Snap One, 2020), in SDK `driver_certification/`, as the AWOL checklist read it (its rows A88 to A90) |
| COMMON | `~/c4-tools/drivers-common-public/` (Snap One's helper library; read for patterns only, never vendored) |
| C4-ROOM | <https://docs.control4.com/help/c4/software/cpro/dealer-composer-help/content/composerpro_userguide/room_connection_types.htm> (room end points and their defaults; re-read 2026-12-05) |
| C4-POWER, C4-DRVGUIDE, C4-SEARCH, C4-NETTAB | Control4's dealer help on power management options, its guidelines for device drivers, the Search tab and the Network tab, as the AWOL checklist read them (its section 1) |
| AWOL | The AWOL projector checklist above, for the rows it measured on the owner's controller and the contradictions it recorded |
| HOUSE | Measured on the owner's controller (OS 3.4.3, Composer Pro 3.4.x) by a sibling project, with the document that records it: the Hue project (`~/projects/c4-hue-driver`), the AWOL project (`docs/status.md` there) |
| R01, R02, R03 | This project's research: [`research/01-smartcast-api.md`](research/01-smartcast-api.md), [`research/02-control4-tv-proxy.md`](research/02-control4-tv-proxy.md), [`research/03-commercial-drivers.md`](research/03-commercial-drivers.md) |
| EC4, ECT | This project's edge-case notes: [`edge-cases-control4.md`](edge-cases-control4.md) and [`edge-cases-tv.md`](edge-cases-tv.md), with their checks (K1 to K12, V1 to V19) and owner questions (Q1 to Q16; R02 continues with Q17 to Q23) |

Markers used in the rows:

- **REPORTED**: taken from a template, a third-party driver, a forum or a
  sibling project, not from Control4's documentation.
- **[assumed]**: an inference that a check (section 5) or a hardware test
  must settle.
- **LIVE**: read on the owner's E65-E1 (R01's mark).
- **OWNER**: a rule of the owner's, recorded beside Control4's guidance
  where the two meet.

## 2. What the TV can and cannot do

The facts every row's "This TV" column applies, from R01 (read live on the
owner's E65-E1, firmware `11.0.120.1-1`, API `2.3.0-2125.0003`) unless
another source is named.

| Need | What the E65-E1 offers | Source |
|---|---|---|
| Control channel | HTTPS JSON API on port 7345 (9000 on older firmware); `GET` reads, `PUT` writes and acts; a token in the `AUTH` header; HTTP status and `STATUS.RESULT` both carry meaning | R01 §1 |
| TLS | TLS 1.2; the certificate names the platform (`SX7.prod.vizio.com`), not the set, and its private VIZIO issuer is never sent: neither chain nor host name can be verified | R01 §1.2 |
| Pairing | `/pairing/start` shows a PIN on the TV (and can wake the panel), `/pairing/pair` returns the token; pairing again with the same client id revokes the earlier token | R01 §1.8, §2; R03 C14 |
| Power state | `GET /state/device/power_mode` without a token: 1 on, 0 standby | R01 §3 |
| Power on and off | discrete keys (11,1) and (11,0) over the API; in **Quick Start** the API answers in standby (LIVE); in **Eco**, the factory default, nothing on the network can turn the TV on; Wake-on-LAN as a fallback (both MACs in mDNS) | R01 §1.8 |
| Inputs | `hdmi1` to `hdmi4`, `comp` (shared component/composite); also `usb`, `cast` (apps), `airplay`, `watchfree`, which carry no external signal; set by `CNAME` with a fresh `HASHVAL`; read back by `current_input`; the owner's own labels in `name_input` | R01 §0, §5 |
| Volume and mute | level 0 to 100, written and read (flat `/audio/volume/level` or the menu leaf); steps by keys (5,1)/(5,0); mute by `/audio/volume/mute` or keys (5,3)/(5,2)/(5,4), which may toggle on some firmware | R01 §6 |
| Audio outputs | optical, analog RCA (fixed or variable), HDMI ARC (needs the TV's CEC); the TV speakers can be switched off | the E-series manual (R01 sources); R01 §6; ECT F20 |
| Navigation | d-pad, OK, back, menu, info, home, exit and more as key codes; no key hold that repeats; (4,17) starts store demo mode on 2017 firmware and must never be sent | R01 §4 |
| Tuner | none (`TUNER` false; the manual marks channel, number pad and Last unsupported) | R01 §0; R03 §1 |
| Apps | launch by `APP_ID`, `NAME_SPACE`, `MESSAGE`; the running app is readable | R01 §7 |
| Settings | picture mode and other menu items readable and writable with their `HASHVAL`, values from the TV's own option lists; an invalid write may harm the set | R01 §8; R03 C24 |
| Identity | unauthenticated `deviceinfo` (model, serial, device id, firmware); mDNS `_viziocast._tcp` with TXT `mdl`, `did`, `eth`, `wifi`; not SSDP; no SDDP | R01 §0, §9 |
| Push | none usable on the E65: state is polled | R01 §9.3 |
| Other paths | an IR remote; no RS-232, no IR input jack | the manual; R03 §2.3 |
| Self-acting | auto power-off after 10 minutes without signal (default); CEC can switch it with a source | R01 §1.8; ECT F20 |

## 3. The checklist

Columns: **Id** (never reused or renumbered); **Requirement** (our words);
**Source**; **Why it matters** (to an owner or a dealer); **This TV** (how it
applies, given section 2); **Status**. "AWOL A*n*" names the row it was
ported from.

### 3.1 Proxy contract: commands, notifications, power and input

| Id | Requirement | Source | Why it matters | This TV | Status |
|---|---|---|---|---|---|
| T1 | Declare exactly one display proxy, `tv`, on proxy binding 5001, and keep it for the life of the driver: Director creates a proxy device and its internal bindings only when a device is added, so changing proxies in an update corrupts projects. (AWOL A1) | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`; XML `15_common_xml/_31-proxies.md`, `_32-proxy.md` | A wrong choice can only be fixed by a new driver and a re-install, losing bindings and programming. | `tv` is the only display proxy with capability pages and auto-binding guidance (R02 §2). No second proxy for apps (R02 Q17). | Open |
| T2 | Take proxy commands in `ReceivedFromProxy` and programming commands and actions (`LUA_ACTION`) in `ExecuteCommand`, all into one queue. (A2) | API `25_proxy/_5-ReceivedFromProxy.md`; API `5_director_command/_1-ExecuteCommand.md` | Navigator, programming and Composer must not race each other. | One request in flight to the TV at a time (R01 §1.7). | Open |
| T3 | Handle `ON` and `OFF`; the pages say they exist so the power state shows in Composer and Navigator's device list, and everything else is the driver's job. (A3) | TVC `_27-ON_.md`, `_26-OFF_.md` | Room power-up and Room Off reach the TV only through these. | Keys (11,1)/(11,0) over the API; Wake-on-LAN as a fallback (R02 §9). | Open |
| T4 | Send the `ON` and `OFF` notifications for the state the TV has shown, never as an echo of the command. (A4) | TVN `_9-ON.md`, `_8-OFF.md` | A device shown on while the screen is dark is the classic driver failure. | `power_mode` confirms both ways in Quick Start; in Eco only silence, so `OFF` from silence is a departure candidate (section 7). | Open |
| T5 | The TV proxy has no warming-up notification: the driver decides when "on" is reached and shows boot progress on its own surfaces. (A5) | TVN (complete list) | Programming needs "the TV is ready"; the owner needs to see a press was taken. | The API answers within about 1.5 s of power-on on a 2021 set; the E65's timing is ECT V6. | Open |
| T6 | `SET_INPUT` names an input binding id (video 1000–1099, audio 3000–3099), may name an output, and from 3.4.2 carries `PREV_DEV_LIST`; keep a fixed table from binding id to TV input; the video and audio ids of one port are one input. (A6) | TVC `_55 SETINPUT.md`; NEW `_7-WHATSNEWIN342.md` | Every source pick ends in this command; a wrong table shows the wrong source. | 1000/3000 `hdmi1` … 1003/3003 `hdmi4`, 1004/3004 `comp`, by `CNAME` with a fresh `HASHVAL` (R02 §7.2). | Open |
| T7 | Send `INPUT_CHANGED` with `INPUT` = the binding id once the TV reports that input. (A7) | TVN `_5-INPUTCHANGED.md` | The room and programming learn the current input from it. | After a `current_input` read; the PUT can return before the switch (R01 §5). | Open |
| T8 | Do not lose a command the TV cannot take yet: keep the wanted state and apply it when it can, for a bounded time; a command sent to an unreachable device otherwise fails. (A8) | FUND `23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md` | Director sends `ON` and `SET_INPUT` together; an input dropped during boot leaves the room on the wrong input. | Desired state with deadlines; last command wins (EC4 short answer 4). | Open |
| T9 | No proxy command documents a reply, nor what to do with one the device cannot carry out: accept it, change nothing, claim nothing, leave a trace. (A9) | TVC (no return values) | A no-op that says why beats a faked state. | Channel, tuner, tone, PIP, PVR, `EMIT_*` have no counterpart on the E65. | Open |
| T10 | Accept any command name, including names the TV pages leave out (plain `UP`, `ENTER`, `MENU`, `PLAY`, `STOP_VOL_*` …), and log unknown ones at debug level. (A10) | TVC against DVD `_63-UP.md`, `_8-ENTER.md`, `_16-MENU.md` and RXP `_77-STOPVOLDOWN.md`; API `22_miscellaneous/_6-Exit_Navigation.md` | Navigators and remotes send names no page lists. | The union of R02 §3. | Open |
| T11 | Navigation comes as pulses and as held pairs (`START_UP` … `STOP_UP`); a held key repeats until its stop. (A11) | TVC `_69-STARTDOWN.md` to `_97-STOPUP.md`; API `22_miscellaneous/_6-Exit_Navigation.md` | Holding an arrow should scroll, not step once. | The API has no repeating hold: a paced repeat of presses, stopped by `STOP_*` or a cap (R01 §4; EC4 Q12). | Open |
| T12 | Volume and mute commands carry the audio output's binding id: ramps `START_VOL_*`/`STOP_VOL_*` and `SET_VOL_UP`, steps `PULSE_VOL_*`, a level `SET_VOLUME_LEVEL`, mute `MUTE_ON`/`OFF`/`TOGGLE`. Handle what the capabilities claim. (A12) | TVC `_13-MUTEOFF.md` to `_15-MUTETOGGLE.md`, `_44-PULSEVOLDOWN.md`, `_45-PULSEVOLUP.md`, `_60-SETVOLUMELEVEL_.md`, `_61-SETVOLUP_.md`, `_80-STARTVOLDOWN.md`, `_81-STARTVOLUP.md` | Volume is a room's most used control. | Level 0–100 and steps both exist (R01 §6); newest level wins, one write in flight (EC4). | Open |
| T13 | Send `VOLUME_LEVEL_CHANGED` and `MUTE_CHANGED` only from the TV's own answer; the pages and the template disagree on parameter names and case. (A13) | TVN `_11-VOLUMELEVELCHANGED.md`, `_7-MUTECHANGED.md` | The slider and the mute icon follow these. | Level and mute are readable (R01 §6). | Open |
| T14 | Prefer discrete input selection to cycling; `PULSE_INPUT` and `TV_VIDEO` may still arrive. (A14) | TVC `_41-PULSEINPUT.md`, `_100-TVVIDEO.md`; C4-DRVGUIDE | A cycle lands on an input nobody can predict. | Discrete by `CNAME`; the input key (7,1) only opens an overlay (R01 §4). | Open |
| T15 | `GET_DEFAULT_INPUT` arrives when the proxy starts and `SET_DEFAULT_INPUT` names a default; neither page says how to answer. (A15) | TVC `_7-GETDEFAULTINPUT.md`, `_54 SETDEFAULTINPUT.md` | An unanswered request must hold nothing up. | Composer sends `SET_DEFAULT_INPUT` with binding id 0 at each page load (HOUSE, AWOL A15): log it; never write the TV's own power-on input from it (OWNER: click-gated TV settings, ECT Q3). | Open |
| T16 | `DISCONNECT_OUTPUT` (and `CONNECT_OUTPUT`) say a path through an output ended or began. (A16) | TVC `_4-DISCONNECTOUTPUT.md`; NEW `_7-WHATSNEWIN342.md` | Acting wrongly could cut a receiver's audio. | Logged; no power change. | Open |
| T17 | Channel, preset, search, tuning, tone and loudness commands and their notifications. (A17) | TVC (channel, preset, search, tune, bass, treble, balance, loudness pages); TVN `_1-AUDIOPARAMETERCHANGED.md` to `_4-CHANNELCHANGED.md`, `_6-LOUDNESSCHANGED.md`, `_10-TREBLELEVELCHANGED.md` | Declared, they put dead controls on Navigator. | No tuner; channel keys may act inside apps (R01 §4); tone as commands only (R02 Q22). | Open |
| T18 | Changes made outside Control4 (the VIZIO remote, CEC, auto power-off, a power cut) do not move the room: Director ignores AV notifications it did not ask for and never reruns pathing; a driver that selects sources or rooms itself must make it dealer-selectable and never forced. (A18) | BP `_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md` | A driver that "fixes" the room by itself fights the dealer's programming. | The driver's own rows, variables and events only (R02 §9.3). | Open |
| T19 | Whether an unsolicited `ON` or `OFF` still moves the device's own power icon is undocumented: the `ON` page says those notifications drive it, the best practice says unsolicited ones are ignored. (A19) | TVC `_27-ON_.md`; BP `_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md` | Decides whether the device row tells the truth after the VIZIO remote was used. | AWOL's K5 asks the same. | Open |
| T20 | Send notifications with `C4:SendToProxy` on the proxy binding; on a binding of 1000 or more it is a notify; pass an empty table when there are no parameters. (A20) | API `25_proxy/_6-SendToProxy.md` | A malformed notification is dropped silently. | Generic. | Open |
| T21 | The TV proxy has no online notification: reachability goes on the driver's surfaces and the network binding status. (A21) | TVN (complete list) | The dealer must see at a glance that the TV does not answer. | In Eco, off and unreachable look alike (section 2). | Open |
| T22 | What Director sends, in which order and how far apart, for a pick, another pick, Room Off and a Director restart is undocumented; the queue must work in any order and with duplicates. (A22) | BP `_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`; HOUSE (EC4 F16: an AV switch got bursts within 12 ms, sometimes twice) | Commands may arrive before the TV is on. | EC4 K4 logs it for a `tv` device. | Open |
| T23 | For each proxy command received, send the documented notification for what happened, from the TV's own answer. (A91) | BP `_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md` (first paragraph) | Director expects an answer to what it asked. | Every notification after a read (R02 §4). | Open |
| T24 | A source command that reaches the TV alone (`SET_INPUT` with no `ON`) while it is off is carried out, powering the TV on if it must. This is the project's reading; no page says what a pick sends a display. (A92) | TVC `_55 SETINPUT.md`; BP `_1` (silent) | A lone input command must not be dropped. | Power key, then the input (R02 §9.3). | Open |
| T25 | `PASSTHROUGH` (with `PASSTHROUGH_COMMAND`) from a universal minidriver in passthrough mode is unwrapped and handled as the inner command. (new; AWOL A10 marked the name assumed) | FUND `21_universal_minidrivers/_1-OVERVIEW.md` (the mode); the command name REPORTED (Snap One's template) | With apps as sources, every app key arrives this way. | Only once apps are sources (R02 Q18). | Open |

### 3.2 Capabilities and what they change in Navigator and Composer

| Id | Requirement | Source | Why it matters | This TV | Status |
|---|---|---|---|---|---|
| T26 | Capabilities tell the proxy, Composer and Navigator what the device can do; declare only what the driver really does over its control channel. (A23) | FUND `12_capabilities/_1-CAPABILITIES.md`; XML `45_capabilities_xml/_1-INTRODUCTION.md` | Each claimed capability puts a control in front of the owner. | The frame of R02 §5.1. | Open |
| T27 | TV capabilities are static (no dynamic notification); on the house a changed `<capabilities>` loads only after a controller reboot from System Manager. Freeze them before the first device anywhere. (A24) | TVN (no such notification); HOUSE (the Hue `CLAUDE.md`) | Every correction costs the owner a reboot by hand. | EC4 §11. | Open |
| T28 | `has_discrete_input_select`: the device takes a named input directly. (A25) | TVCAP `_5-HASDISCRETEINPUTSELECT.md`; C4-DRVGUIDE | Without it input changes fall back to toggling [assumed]. | True. | Open |
| T29 | `has_audio`: the TV makes sound and can be a room's Video Audio End Point; a receiver overrides a TV, which overrides other devices. (A26) | TVCAP `_1-HASAUDIO.md`; C4-ROOM | Wrongly False: rooms without a receiver lose volume. Wrongly True: volume sent to silent speakers. | True (EC4 Q11). | Open |
| T30 | `has_discrete_volume_control`: a level can be set; pair it with a read-back. (A27) | TVCAP `_9-HASDISCRETEVOLUMECONTROL.md` | The slider depends on it; without a read-back it lies. | True: level written and read (R01 §6). | Open |
| T31 | `has_up_down_volume_control`, `has_discrete_mute_control`, `has_toggle_mute_control` (only discrete mute has a TV page; the others are in the XML TV example and the receiver pages). (A28) | XML `15_common_xml/_33-capabilities.md`; TVCAP `_7-HASDISCRETEMUTECONTROL.md`; RXC `_19-HASUPDOWNVOLUMECONTROL.md`, `_11-HASDISCRETEMUTECONTROL.md`, `_15-HASTOGGLEMUTECONTROL.md` | They decide whether volume buttons and mute appear. | All True; discrete mute pending R02 X4 (keys may toggle). | Open |
| T32 | `throttled_vol_ms_rate`: how often the OS 3 slider sends while dragged (750 ms by default; below 200 not recommended). (A29) | BP `_4-OS3NAVIGATORUIANDVOLUMECONTROL.md` | Too fast queues stale levels; too slow feels laggy. | From the measured level-write round trip (ECT V9, V13; EC4 Q15). | Open |
| T33 | Channel, tuner and tone capabilities False where the device has none; `requires_channel_after_input` is recommended True for tuner TVs, False in the XML TV example. (A30) | TVCAP `_2-HASDISCRETEBALANCECONTROL.md`, `_3-HASDISCRETEBASSCONTROL.md`, `_4-HASDISCRETECHANNELSELECT.md`, `_6-HASDISCRETELOUDNESSCONTROL.md`, `_8-HASDISCRETETREBLECONTROL.md`, `_10-REQUIRESCHANNELAFTERINPUT.md`; XML `15_common_xml/_33-capabilities.md` | Dead channel controls make the system look broken. | All False: no tuner (section 2). | Open |
| T34 | The connection counts (`video_consumer_count`, `audio_consumer_count`, `video_provider_count`, `audio_provider_count`) equal the declared connections. (A31) | RXC `_1-AUDIOCONSUMERCOUNT.md`, `_2-AUDIOPROVIDERCOUNT.md`, `_21-VIDEOCONSUMERCOUNT.md`, `_22-VIDEOPROVIDERCOUNT.md`; XML `15_common_xml/_33-capabilities.md` | A mismatch confuses pathing [assumed]. | 5, 5, 0, 3 for the layout of R02 §6.1. | Open |
| T35 | `has_toad_input_select` and `has_feedback` appear in Snap One's examples but are defined nowhere. (A32) | XML `15_common_xml/_33-capabilities.md`; FUND `12_capabilities/_1-CAPABILITIES.md`; TVN `_5-INPUTCHANGED.md` | An undefined flag can change behaviour unpredictably. | `has_toad_input_select` False; `has_feedback` not declared. | Open |
| T36 | Transport controls (OS 3.2.3): `<transports>` lists what Navigator offers (supported set, button bar, dashboard); `UPDATE_TRANSPORTS_*` changes them at run time. (A33) | DTC `_1-INTRO.md` to `_6-Proxyvariabvles.md` | The buttons an owner sees on the device's screen. | Whether the `tv` proxy honours them is R02 X2; AWOL's display had no d-pad without them (HOUSE). | Open |
| T37 | The Navigator icon set: `navigator_display_option` with `display_icons` in 70, 90, 300, 512 and 1024 px, declared in the first build. (from A57, A58) | UIB `_1`; SDK `icon_templates/OS3/README.md` | The TV's own picture in Watch lists, the app and Halo. | HOUSE: it worked for AWOL's display on a Navigator, the app and a Halo (check B3). | Open |

### 3.3 Connections

| Id | Requirement | Source | Why it matters | This TV | Status |
|---|---|---|---|---|---|
| T38 | The proxy connection: id 5001, type 2, class `TV`, not a consumer. (A34) | FUND `11_connections/_6-PROXYBINDINGSINGLE.md`; XML `15_common_xml/_34-connections.md` | Fixed with the proxy (T1). | As the XML TV example. | Open |
| T39 | Binding ids in their ranges (control 1–999, video in 1000–1099, video out 2000–2999, audio in 3000–3099, audio out 4000–4999, proxy 5000–5999, network 6000–6999, room 7000–7999); inputs above x099 fire no events for TV proxies (REPORTED). (A35) | FUND `11_connections/_1-OVERVIEW.md`; TVC `_55 SETINPUT.md` usage note | Director infers what a binding is from its range. | Inputs 1000–1004 and 3000–3004. | Open |
| T40 | One video input per physical input, named as the TV names it, with its signal class, consumer True, tied to the proxy; Control4 asks for every input to be selectable. (A36) | FUND `11_connections/_1-OVERVIEW.md`; XML `15_common_xml/_34-connections.md`; C4-DRVGUIDE | A missing input cannot be picked. | HDMI 1–4 (`HDMI`), Component (`COMPONENT`, `COMPOSITE`). | Open |
| T41 | An audio input for each input that carries sound, named like its video input, so a source's audio reaches the TV's speakers or outputs. (A37) | XML `15_common_xml/_34-connections.md` (composite 1005 with 3005); Snap One's template pairs by name (REPORTED) | Without it a room cannot route a source's sound through the TV. | HDMI carries its sound with the picture: Snap One's sample TV driver declares HDMI 1 to 4 as video inputs only and an audio input only for its composite input, and so does this driver (3004 `STEREO`, Component Audio; owner, 2026-12-06). That a source on HDMI reaches the TV's speakers is R02 X5. | Open |
| T42 | Audio outputs start at 4000, or the TV proxy's events misbehave. (A38) | TVEV `_0-HEADER.md` | Silent misbehaviour of the proxy's events. | 4000 Optical, 4001 HDMI ARC, 4002 Analog (R02 Q19). | Open |
| T43 | A room connection with id 7000 (type 7, provider) and the classes `VIDEO_SELECTION`, `AUDIO_SELECTION`, `AUDIO_VOLUME`; Composer's auto-binding for TV drivers works only with id 7000. (A39) | BP `_2-AUTOBINDINGSANDTVDRIVERS.md`; XML `15_common_xml/_34-connections.md` | A wrong id loses auto-binding; a missing class can never be added later. | All three classes from the first release. | Open |
| T44 | A network connection, if declared: type 4, consumer, class `TCP` with a ports block; Director's port options (auto connect, monitor, keep, keep-alive, delimiter, suppress events). (A40) | FUND `11_connections/_1-OVERVIEW.md`; API `32_serial_network_device/_29-SampleTCPConnection.md`; XML `15_common_xml/_34-connections.md`; C4-NETTAB | A static connection is frozen for ever. | Not in v1 if the property shape is chosen (R02 §11, Q16); the API needs no Director connection. | Open |
| T45 | Suppress connection events, so Director does not fire device online/offline events that make rooms clear their media cache; `NetConnect` suppresses them by default. (A41) | API `7_event/_8-SupressingSystemEvents.md`; API `32_serial_network_device/_23-NetConnect.md` | Spurious room behaviour. | The mDNS binding's connect keeps the default. | Open |
| T46 | An IR control binding (class `IR_OUT`, consumer) is optional and can come in any later release. (A42) | XML `15_common_xml/_34-connections.md` (TV example, id 2); API `11_ir/` | The only way to switch an Eco-mode TV on. | Deferred (R02 Q21). | Open |
| T47 | Universal minidriver inputs (`RF_MINI_APP`, consecutive, from 3101 by default) let Snap One's app drivers appear as sources and launch on the TV; each device type needs a launch key registered with Snap One. (A43) | FUND `21_universal_minidrivers/_1-OVERVIEW.md` | The route to Control4's own smart-TV app experience. | No VIZIO key is known; apps as sources are R02 Q18. | Open |
| T48 | Non-binding connections, the on-screen binding (7500) and favoured or blocked connection classes. (A44) | FUND `11_connections/_4-NONBINDINGCONNECTION.md`, `_8-FAVOREDBLOCKEDCLASSES.md` | Rarely needed by a TV. | Not declared. | Open |
| T49 | Audio, video and room bindings cannot be created at run time (`AddDynamicBinding` does not support them): every input and output is static XML. (new) | API `22_miscellaneous/_1-AddDynamicBinding.md` | Inputs cannot follow the TV's input list at run time. | The fixed table of T6. | Open |

### 3.4 Composer surface

| Id | Requirement | Source | Why it matters | This TV | Status |
|---|---|---|---|---|---|
| T50 | Fill the header: `<name>`, `<manufacturer>`, `<model>`, `<creator>`, `<copyright>`, `<created>`, `<modified>`, `<version>`. (A45) | XML `15_common_xml/_20-manufacturer.md`, `_20.1-name.md`, `_20.2-model.md`, `_15-creator.md`, `_10-copyright.md`, `_21.1-created.md`, `_24-modified.md`, `_25-version.md`; C4-SEARCH | Dealers find drivers by manufacturer and model. | "VIZIO E65-E1 (community)", manufacturer VIZIO (R02 §2.3). | Open |
| T51 | The proxy's `name` attribute is the device's default name in Composer and on Navigators. (A46) | FUND `19_driver_icon_management/_1-DRIVERICONMANAGEMENT.md`; XML `15_common_xml/_32-proxy.md` | What the owner sees on every screen. | Short, e.g. "VIZIO TV". | Open |
| T52 | `composer_categories` Audio/Video, `controlmethod`, `driver` DriverWorks, `control` `lua_gen` or `av_gen`. (A47) | XML `15_common_xml/_100-composercatagories.md`, `_29-controlmethod.md`, `_30-driver.md`, `_28-control.md` | Composer's search shows the control method. | `ip` in lower case lists the driver as IP (HOUSE, AWOL check B1). | Open |
| T53 | Information rows read-only; editable rows carry a tooltip. (A48) | XML `20_properties/_10-property.md`, `_25-readonly.md`, `_30-tooltip.md`; FUND `15_composerpro_interface_into_the_sdk/_1-PROPERTIES.md` | Dealers know what they may change. | R02 §13.1. | Open |
| T54 | Driver Version shows the build; on a controller older than the driver needs, say so there (Snap One's library pattern). (A49) | XML `20_properties/_10-property.md`; COMMON `global/msp.lua` | The first thing support asks. | Generic. | Open |
| T55 | A logging switch; Snap One's library uses Debug Mode that turns itself off after hours. (A50) | FUND `15_composerpro_interface_into_the_sdk/_1-PROPERTIES.md`; API `13_log/_1-Debuglog.md`; COMMON `global/msp.lua` | Logs on demand without filling the controller. | Generic. | Open |
| T56 | Status texts say what is wrong and what to do, short enough for Composer's field; network state also via `C4:SetBindingStatus` when a binding exists. (A51) | API `32_serial_network_device/_17-SetBindingStatus.md`; XML `20_properties/_25-readonly.md`; HOUSE (about 40 characters fit, AWOL beta 4) | A cut-off status helps nobody. | "Off (Eco mode: cannot be switched on)", "Pairing lost: Pair TV". | Open |
| T57 | A PASSWORD property shows asterisks but anyone who can print properties can read it; secrets belong in the encrypted store. (A52) | FUND `15_composerpro_interface_into_the_sdk/_1-PROPERTIES.md`; XML `20_properties/_20-type.md`; API `26.5_persistence/_4-PersistSetValue.md` | The token is a bearer secret. | Token in the encrypted store only (EC4 Q8; T96). | Open |
| T58 | Property mechanics: `UpdateProperty` does not call `OnPropertyChanged`; `SetPropertyAttribs` hides a row; a ranged float may arrive with a decimal comma. (A53) | API `24_properties/_3-OnPropertyChanged.md`, `_4-SetPropertyAttribs.md`, `_5-UpdateProperty.md`; FUND `15_composerpro_interface_into_the_sdk/_1-PROPERTIES.md` | Loops and hidden-row bugs. | The driver writes the TV Address row it found (R02 §11.4). | Open |
| T59 | Actions are for set-up, not daily use; `sort_order` on all actions or none, each unique. (A54) | FUND `15_composerpro_interface_into_the_sdk/_6-ACTIONS.md`; XML `30_actions/_45-sortorder.md` | A repeated number hides an action. | Find TV, Pair TV, Enter PIN, Use Quick Start Mode … (R02 §13.2). | Open |
| T60 | The Documentation tab ships under `www/`; Control4 prescribes no sections; its update guidance suggests a changelog. (A55) | FUND `26_markdown_driver_documentation/_0-Header.md`; XML `15_common_xml/_70-documentation.md`; FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`; CERT | Faster installs, fewer support calls. | Eco against Quick Start, CEC and ARC, external audio, no tuner (R03 must-beat 21). | Open |
| T61 | The Lua tab: `print` goes to a window that is lost when the dealer selects another device; use the Director log for a record. (A56) | API `9_helper/_14-print.md`; FUND `15_composerpro_interface_into_the_sdk/_7-LUA.md`; API `13_log/_1-Debuglog.md`, `_2-Errorlog.md` | Diagnosis after the fact. | Generic. | Open |
| T62 | Icons: 16 and 32 px in the `.c4z` under `www/`, `image_source="c4z"`, on the header and the proxy, in the first build ever installed. (A57) | FUND `19_driver_icon_management/_1-DRIVERICONMANAGEMENT.md`; XML `15_common_xml/_26-small.md`, `_27-large.md` | A proxy device's tree icon is fixed when it is created (HOUSE, Hue). | Generic. | Open |
| T63 | Icon artwork: simplified art of the device, not a photo, no added text or logo; OS 4 (X4) wants one 1024 px SVG on a solid background. (A58) | SDK `icon_templates/OS3/README.md`, `icon_templates/OS4/README.md` | Looks native, or looks out of place. | OWNER: crisp, symmetric low-poly style in the owner's projects (a likely departure from Control4's smooth vector style, as AWOL's D4). | Open |
| T64 | The address: where the dealer sees and enters it; without SDDP, Composer's Network page or a property; identify instructions in `<identify_text>`. (A59) | C4-NETTAB; API `32_serial_network_device/_2-GetBindingAddress.md`, `_28-OnNetworkBindingChanged.md`; FUND `6_Understanding .c4z Drivers/_2-IDENTIFYINGC4ZDRIVER.md` | The first step of every install. | Found by mDNS and followed (the owner's decision of 2026-12-05); the shape is R02 §11, Q16. | Open |

### 3.5 Programming surface

| Id | Requirement | Source | Why it matters | This TV | Status |
|---|---|---|---|---|---|
| T65 | The proxy brings its own programming events and conditionals, which neither TV guide lists; the driver's own must not duplicate them. (A60) | TVEV `_0-HEADER.md` | Two "TV turned on" events confuse dealers. | R02 X1 reads what Composer shows. | Open |
| T66 | Events: fixed ids from 0, a description with `NAME`, `sort_order` (3.3.0), fired with `C4:FireEvent`/`FireEventByID`, never in `OnDriverInit`. (A61) | XML `40_events_xml/_1-INTRODUCTION.md`, `_15-id.md`, `_25-description.md`, `_30-sortorder.md`; FUND `12.5_Events/_10-SORTINGEVENTSINCOMPOSERPRO.md`; FUND `15_composerpro_interface_into_the_sdk/_7-PROGRAMMING.md`; API `7_event/_3-FireEvent.md`, `_4-FireEventByID.md` | Programming refers to ids. | R02 §13.3. | Open |
| T67 | The display's events: power and progress, input, app, volume, reachability, and changes made outside Control4. (A62) | BP `_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md` (outside changes are the driver's to report); benchmark drivers (REPORTED, R03) | Dealers program "when the TV turns off with its own remote". | None of the competitors documents any (R03 must-beat 17). | Open |
| T68 | Variables added in `OnDriverInit`, always in the same order; BOOL "1"/"0"; `SetVariable` only after init. (A63) | API `36_variable/_1-AddVariable.md`, `_7-SetVariable.md`; FUND `28_api_specific_info/_2-DRIVERINIT.md` | Ids are handed out in order. | Power, input, app, volume, mute, online. | Open |
| T69 | Conditionals: ids from 0, `NAME`, `TestCondition` returning a boolean; dynamic conditionals need OS 4.1. (A64) | FUND `10_conditionals/_1-OVERVIEW.md`, `_2-SIMPLECONDITIONAL.md`, `_2.5-DYNAMICCONDITIONAL.md`, `_4-USINGTHETESTCONDITIONFUNCTION.md`, `_11-SORTINGCONDITIONALS.md`; FUND `3_what's_new/_5-WhatsNewin400.md` | "If the TV is on" is everyday programming. | Static lists (minimum OS 3.3.0). | Open |
| T70 | Device commands: stable names and parameters, `NAME`/`PARAM1` in descriptions, LIST and RANGED_INTEGER parameters, `sort_order` on all or none. (A65) | FUND `9_commands/_1-COMMANDS.md`; XML `35_commands_xml/_20-description.md`, `_40-type.md`; FUND `15_composerpro_interface_into_the_sdk/_7-PROGRAMMING.md` | Renamed commands break programming. | Launch App, Set Picture Mode, Blank Screen, Send Key … (R02 §13.4). | Open |
| T71 | Programming text reads as a sentence after "When" or "If" and uses Control4's words: On, Off, inputs named as on the back panel. (A67) | XML `40_events_xml/_25-description.md`; FUND `10_conditionals/_2-SIMPLECONDITIONAL.md` | Dealers read programming as sentences. | "HDMI 2", not `hdmi2`. | Open |

### 3.6 Behaviour

| Id | Requirement | Source | Why it matters | This TV | Status |
|---|---|---|---|---|---|
| T72 | Detect a dead link with a light heartbeat; after several misses treat the device as unreachable. (A68) | FUND `23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md` | The dealer must see an outage. | `power_mode` read as the heartbeat (R01 §9.4; cadence ECT Q1). | Open |
| T73 | Be polite: one command in flight, each waiting for its answer or a time-out; poll no more than needed; no fast repeating timers. (A69) | FUND `23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md`; API `34_timer/_1-SetTimer.md`; API `37_web_service/_11-urlSetOption.md` (`max_host_connections`) | Burst traffic wedges these TVs (R01 §1.7; R03 C8). | One request at a time, the official app's time-outs (R01 §1.7); OWNER: minimise polling. | Open |
| T74 | Never block Director: asynchronous network calls, waits through timers; no LuaSocket. (A70) | API `34_timer/_1-SetTimer.md`; API `35_url/_0-Header.md`; API `3_whats_new/_7-WhatsNewin400.md` | A blocked Director stalls the whole house. | `C4:url` callbacks and timers only. | Open |
| T75 | Initialise in two steps: `OnDriverInit` only for what the safe-usage table allows, the rest in `OnDriverLateInit`; use the init type. (A71) | FUND `28_api_specific_info/_2-DRIVERINIT.md`, `_3-DRIVERINIANDDESTRUCT.md`; API `22_miscellaneous/_25.2-SafeUsageTable.md` | Calls in the wrong phase fail or misbehave. | Discovery and requests from late init on. | Open |
| T76 | After a start-up or an update, learn the TV's state and do not act on it: starting never sends power or input. (A72) | BP `_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`; FUND `24_persisting_driver_data/_1-PERSISTINGDRIVERDATA.md` | A power cut at night must not switch the TV on. | Read only; EC4 Q10 asks about an `ON` replayed at start. | Open |
| T77 | Clean up in `OnDriverDestroyed`: cancel timers and transfers, close connections. (A73) | API `22_miscellaneous/_24-OnDriverDestroyed.md`; FUND `28_api_specific_info/_3-DRIVERINIANDDESTRUCT.md` | Leftover timers act after an update. | Plus one pairing cancel if a PIN is on screen (EC4 Q14). | Open |
| T78 | Persist settings, not runtime state; the last power state is Control4's own example of what not to keep. (A74) | FUND `24_persisting_driver_data/_1-PERSISTINGDRIVERDATA.md`; API `26.5_persistence/_4-PersistSetValue.md` | Stale state comes back wrong after a restore. | Token, identity, port persisted; power not. | Open |
| T79 | While the device is offline, kept commands expire with a reason, and status, a variable and an event say so. (A75) | FUND `23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md`; API `32_serial_network_device/_17-SetBindingStatus.md` | "Nothing happened" needs a why. | R02 §9.3. | Open |
| T80 | Wake-on-LAN: `C4:SendWOL` broadcasts a magic packet; it needs the MAC, does not work over Wi-Fi or beyond the LAN and confirms nothing; `C4:GetDeviceMAC` reads ARP through a binding, unlikely while the device sleeps. (A76) | API `32_serial_network_device/_22-SendWOL.md`, `_7-GetDeviceMAC.md` | The fallback power-on. | Both MACs from mDNS TXT; useless in Eco (R01 §1.8; ECT Q4). | Open |
| T81 | Follow an address change: `SetBindingAddress` moves a binding (static or dynamic; `NetConnect` recommended after it), `OnNetworkBindingChanged` reports a dealer's change. (A77) | API `32_serial_network_device/_16-SetBindingAddress.md`, `_28-OnNetworkBindingChanged.md` | No static IP should be needed. | Owner decision: discover and follow; a driver write to a static binding is unmeasured (AWOL K3), so v1 keeps the address in a property (R02 §11.4). | Open |

### 3.7 Updating a released driver

| Id | Requirement | Source | Why it matters | This TV | Status |
|---|---|---|---|---|---|
| T82 | Connections may only be added in an update, never removed, retyped or redefined. (A78) | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md` | A broken project. | The frame of R02 §6. | Open |
| T83 | Never remove, renumber, rename or retype events, commands or variables; adding is safe. (A79) | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`; API `36_variable/_1-AddVariable.md` | Dealers' programming breaks. | Generic. | Open |
| T84 | Properties may be added and removed; retype with care. (A80) | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md` | Settings survive updates. | Generic. | Open |
| T85 | Keep the Lua engine (`jit`) the same in every update. (A81) | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`; FUND `7_driverworks_and_luajit/_1-OS3LUAJIT.md`; XML `15_common_xml/_71-script.md` | A switch loses the driver's state for a while. | Generic. | Open |
| T86 | Raise `<version>` and the modified date with every build; keep a changelog. (A82) | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`; XML `15_common_xml/_24-modified.md`, `_25-version.md` | Dealers tell builds apart. | The project's changelog tooling. | Open |
| T87 | Declare `<minimum_os_version>` and check the OS at run time; know which features are newer than it. (A83) | FUND `14_updating_released_drivers/_1-UPDATINGRELEASEDDRIVERS.md`; DTC `_1-INTRO.md`; FUND `9_commands/_1-COMMANDS.md`; NEW `_7-WHATSNEWIN342.md` | A driver that loads but fails on an old controller. | 3.3.0 (R02 §12). | Open |
| T88 | New hardware or a new control protocol gets a new driver, not an update. (A84) | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md` | Existing installs keep working. | A future non-SmartCast VIZIO line would be a new driver. | Open |
| T89 | Update in place: bindings, properties and programming are kept; deleting and re-adding loses them (and the pairing). (A85) | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`; HOUSE | The pairing lives in the device's store. | EC4 short answer 2. | Open |
| T90 | `<replaces>` makes Director remove the named driver without warning and mark it obsolete. (A86) | XML `15_common_xml/_33.5-replaces.md` | Silent loss of another driver. | Never used. | Open |
| T91 | Automatic driver updates work only for drivers hosted in Control4's online database. (A87) | FUND `14_updating_released_drivers/_1-UPDATINGRELEASEDDRIVERS.md` | Owners must know how updates arrive. | Releases on GitHub. | Open |

### 3.8 What Control4 certifies and this driver cannot meet

| Id | Requirement | Source | Why it matters | This TV | Status |
|---|---|---|---|---|---|
| T92 | Certified IP drivers must implement SDDP, which the device itself speaks under Snap One's licensed SDK. (A88) | CERT; SDK `sddp/README.md` | Composer's automatic identification. | VIZIO has no SDDP and no certified driver (R03 §2.4); mDNS replaces it (T97). | Open |
| T93 | Certification also needs an agreement, hardware samples and an unencrypted driver submitted to Snap One. (A89) | CERT | Not a community path. | Not pursued. | Open |
| T94 | Never claim certification, the "Connects with Control4" mark or any affiliation with Control4, Snap One or VIZIO. (A90) | CERT; C4-SEARCH | Trademark and trust. | "(community)" in the name; NOTICE lines. | Open |

### 3.9 Rows added for a network TV

| Id | Requirement | Source | Why it matters | This TV | Status |
|---|---|---|---|---|---|
| T95 | HTTPS through `C4:url` objects with time-outs set per transfer; TLS verification options are `ssl_verify_peer` and `ssl_verify_host` (on by default) and `ssl_cacerts`. Turning verification off must be written down as a departure with its reason. | API `35_url/_0-Header.md`, `_12-SetOption.md` | Transport security, honestly stated. | The certificate cannot be verified (section 2): a departure candidate (section 7; ECT Q6). | Open |
| T96 | The pairing token is a bearer secret: kept in the encrypted store, never logged, never in a property, and never sent to an address before the unauthenticated identity read there matches the paired TV. | API `26.5_persistence/_4-PersistSetValue.md`; FUND `15_composerpro_interface_into_the_sdk/_1-PROPERTIES.md` (password note) | A token sent to an impostor controls the TV. | R02 §11.4; ECT §1. | Open |
| T97 | Discovery without SDDP: a DNS-SD query over the documented UDP calls (`CreateNetworkConnection`, `NetConnect` with "UDP", `SendToNetwork`, `ReceivedFromNetwork`), on one fixed dynamic binding, from late init on; on 3.x the sender's address is the A record's. | API `32_serial_network_device/_1-CreateNetworkConnection.md`, `_23-NetConnect.md`, `_20-SendToNetwork.md`, `_15-ReceivedFromNetwork.md`; HOUSE (the Hue and Apple TV drivers on 3.4.x) | No static IP, no typing. | `_viziocast._tcp` answered from an ephemeral port (LIVE); from the controller is EC4 K2. | Open |
| T98 | Pairing starts only on a dealer's click (an action), because starting it lights the screen and shows a PIN in the room; the PIN goes in through Composer. | FUND `15_composerpro_interface_into_the_sdk/_6-ACTIONS.md`; R01 §1.8 | An unasked PIN on the TV alarms the household. | Pair TV, Enter PIN, Cancel Pairing (R02 §13.2). | Open |
| T99 | Correct both as the room's audio end point and behind a receiver: full volume when it is the end point, nothing assumed otherwise; report when its speakers are off. | C4-ROOM; TVCAP `_1-HASAUDIO.md` | Rooms differ; the same driver serves both. | R02 §8. | Open |
| T100 | Universal-minidriver support is written from the documented interface; Snap One's switcher code is never merged into this repository. | FUND `21_universal_minidrivers/_1-OVERVIEW.md`; OWNER (no Snap One code) | Licensing. | Only once apps are sources (R02 Q18). | Open |
| T101 | An `ON` the TV cannot obey (Eco mode, no answer) is reported with its reason, never pretended. | TVC `_27-ON_.md`; FUND `23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md` | The top complaint about every VIZIO driver (R03 C1). | Status and an event "Power-On Failed"; Use Quick Start Mode offered (ECT Q2). | Open |
| T102 | Settings are written to the TV only with values from its own option lists, and changes to the TV's own configuration (power mode, power-on input) only on a click. | R01 §8; R03 C24; OWNER (Control4 is the source of truth; click-gated changes) | An invalid write may harm the set; unasked changes surprise the owner. | Programming commands and actions (R02 §13). | Open |
| T103 | TV-only functions (picture mode, wide, captions, blank screen, sleep timer) are offered as programming commands, since a Control4 remote reaches the TV's own keys only when the TV is the selected device; the remotes' key map is undocumented. | API `22_miscellaneous/_6-Exit_Navigation.md`; DTC `_3-BUTTONBAR.md` | Owners need the TV's menu functions without the VIZIO remote. | R02 §10. | Open |
| T104 | A read-only row names the source bound to each input, read with `C4:GetBoundProviderDevice` (not in `OnDriverInit`), beside the TV's own label. | API `32_serial_network_device/_4-GetBoundProviderDevice.md` | Dealers check wiring against the project. | "HDMI 2: Apple TV (TV says BLU-RAY)". | Open |

### 3.10 Totals

104 rows, T1 to T104, all **Open** on 2026-12-05.

## 4. Where the documentation is silent or contradicts itself

### 4.1 Silent

1. **What Director sends a TV** for a source pick, a second pick, Room Off and
   a restart, in which order and how far apart, and whether it waits for a
   notification (T22; EC4 K4).
2. **Whether an unsolicited `ON`/`OFF`** moves the device's own power icon
   (T19).
3. **The proxy's own events and conditionals** for a TV device (T65; R02 X1).
4. **Whether the `tv` proxy honours `<transports>`**, and whether a
   button-bar `PROXY` command with any name reaches the driver (T36; R02 X2).
5. **Which remote button sends which command** (SR260, Halo, Navigator): no
   SDK page maps them (T11, T103; R02 X3).
6. **The proxy's volume level range** (0 to 100 assumed; T13).
7. **mDNS**: no API and no guidance; the documented UDP calls carry it
   (T97).
8. **A driver's own `SetBindingAddress` on a static binding**: whether the
   Network page shows it and whether it survives a restart or an update
   (T81; AWOL K3).
9. **Whether `RF_MINI_APP` or IR connections count** in the capability
   counts, which decides whether adding them later costs a reboot (T34, T46,
   T47).
10. **How to answer `GET_DEFAULT_INPUT`** (T15).
11. **The power-management XML elements**: their pages stop mid-sentence
    (XML `15_common_xml/_54-powercommanddelay.md`, `_55-powerdelay.md`,
    `_56-powercommandneeded.md`).

### 4.2 Contradictions

1. **Parameter names and case**: `VOLUME_LEVEL_CHANGED` documents `Level`;
   Snap One's template sends `LEVEL`. `SET_INPUT`'s table says "Input
   Binding ID"; the template reads `INPUT` (T6, T13; REPORTED, AWOL §4.2).
2. **`requires_channel_after_input`**: the TV page recommends True; the XML
   TV example sets False (T33).
3. **Discrete mute without a TV page for its siblings**: the TV pages have
   `has_discrete_mute_control` only; up/down volume and toggle mute appear
   in the XML example and the receiver pages (T31).
4. **Unsolicited power notifications**: the `ON` page says they drive the
   device's power display; the best practice says unsolicited AV
   notifications are ignored (T19).
5. **`<control>`**: the XML guide says AV devices typically use `av_gen`;
   Snap One's own DriverWorks receiver example uses `lua_gen` (T52).

## 5. Checks the checklist waits on

The Control4-side checks are EC4's K1 to K12 (section 12 there) and R02's
X1 to X5 (its section 14); the TV-side checks are ECT's V1 to V19 (section
10 there). Each is a short sitting under the owner's standing approval,
with probe packages that are never the real driver's file.

| Check | Question | Rows |
|---|---|---|
| EC4 K1 | Can the controller speak the TV's TLS through `C4:url`? | T95 |
| EC4 K2 | Does the TV answer the controller's mDNS query? | T97 |
| EC4 K3 | Does a driver's own address write stick? | T81, T64 |
| EC4 K4 | What does a `tv` end point receive from a room? | T22, T24, T6 |
| EC4 K8, K9 | The slider's cadence; volume holds in pairs? | T32, T12 |
| EC4 K12 | The audio frame in a room with a receiver | T29, T99 |
| R02 X1 | The proxy's own programming items | T65 to T67 |
| R02 X2 | `<transports>` on the `tv` proxy | T36, T103 |
| R02 X3 | Remote and Navigator command names, holds | T10, T11 |
| R02 X4 | Discrete mute on the E65 | T31 |
| R02 X5 | `HDMI`-class audio inputs | T41 |
| ECT V6, V9, V13 | Power-on timing; volume reads and writes; latency | T5, T30, T32 |

## 6. How to use this checklist

- **Every feature contract** under `docs/` (the v1 contract first) has a
  section headed "Control4 guidelines" that lists the rows it touches and
  says for each how it meets it, that it leaves it unchanged, or that it
  departs from it.
- **A departure is allowed only where the TV, its API or Control4's
  documented API cannot do what Control4 expects**, and is written in
  section 7 with its reason (a fact from section 2 with its source),
  numbered D1, D2 and so on, never reused. A departure for any other reason
  is the owner's decision and says so.
- **Every brief** for work on the driver's Control4 surface names the rows
  that apply and tells its agent to read this file, R02 and the sources of
  section 1.
- **Status values.** Every row starts **Open**. Once the v1 contract exists:
  **Designed** (the contract says how), **Designed, pending** (a named check
  or owner question may change how), **Departure** (section 7) or **Not
  applicable, because …**. Once code exists: **Meets** (with evidence: a
  `file:line`, a spec or a hardware record), **Partial** or **Gap**. The pull
  request that changes a row's status changes the row. Hardware findings
  turn an [assumed] into a fact, with the date and where it is recorded.
- **Ids are never reused or renumbered.** A new row takes the next free
  number; a row that stops applying stays, marked Not applicable with the
  reason. When Snap One updates the proxy documents, re-read them and add
  rows for new guidance.

## 7. Departures

D1 to D6 were recorded on 2026-12-05 from the v1 contracts and code (#2):
D1 from [`v1-design.md`](v1-design.md) decision D11, D2 from
[`icons-design.md`](icons-design.md) section 8, and D3 to D6 from what
`vz/power.lua` and `vz/address.lua` build and their header comments call
departures. These numbers are this checklist's own, never reused, and are
not the v1 contract's decision numbers (D1 to D21 there, cited below as
"v1 decision"). [`v1-design.md`](v1-design.md) section 9 names them where
it goes through the rows.

**The rule and the table agree as follows.** `CLAUDE.md` allows a
departure only where the TV cannot do what Control4 expects. **D1 and D3
meet that**: the TV forces them. **D6** rests on Control4's side: whether a
driver's own write to a binding's address sticks is not documented and not
measured (section 4.1, item 8), so v1 keeps the address in a property.
**D2, D4 and D5 do not**: none is a limit of the TV. D2 stands as the
owner's choice of the look for his drivers, as section 6 requires of a
departure for any other reason, and goes if he withdraws it. D4 and D5
follow choices the owner made for his AWOL projector driver and were
decided here without asking him while he was away (v1 decisions D12 and
D15); they stand until he confirms or reverses them in issue #7.

| Id | Rows | What the driver does instead | Why | Decided by |
|---|---|---|---|---|
| D1 | T95 | **TLS verification off for the TV.** Every transfer to the TV is made with `ssl_verify_peer` and `ssl_verify_host` off (`vz/client.lua`), and the TV is the only host the driver talks to. Mitigation, T96: nothing that carries the token goes to an address until an unauthenticated identity read there has answered with the paired TV's serial number and device id (`vz/address.lua`), so the identity check, not the certificate, decides where the token may go. | The TV's certificate names the platform (`SX7.prod.vizio.com`), not the set, and its private VIZIO issuer is never sent: neither the chain nor the host name can be verified (section 2; R01 §1.2; ECT Q6). | The TV's limits; the v1 contract's decision D11 (2026-12-05), made while the owner was away and open to his reversal in issue #7 |
| D2 | T63 | **The icon's style is not Control4's.** Snap One asks for icons in Control4's look, smooth vector artwork, so that they appear native. This icon meets the template's rules in subject and function (the TV's own recognisable shape, a slim-bezel panel on two splayed feet, in dark device colours, simplified into facets, made from numbers and not a photo, centred, with a soft shadow, no text or logo) and departs in its style alone: a crisp, faceted low-poly figure rendered as a raster. | Not a limit of the TV: the owner's choice of the look for his drivers (AWOL's D4, narrowed; his brief for this driver). | The owner's choice, recorded by [`icons-design.md`](icons-design.md) (decision I8, section 8); the look itself is his to approve before a release ships it (section 7 there) |
| D3 | T4, T21 | **`OFF` from confirmed silence in Eco mode.** An Eco-mode TV is silent when off, so `vz/power.lua` takes silence (two reads in a row without an answer) as off after the driver's own power-off, when the TV was already off, or while the TV's Power Mode reads Eco; any other silence leaves the state Unknown, never Off, and shows on Status, the `ONLINE` variable and the Went Offline event. The manual says that in Eco mode Control4 cannot tell a TV that is off from one that is unplugged. | In Eco mode the TV leaves the network when off: nothing tells standby from unplugged, so silence is the only evidence (section 2; R02 §9.4; ET P3, P11; as AWOL's D1). | The TV's limits; `vz/power.lua` (its header) |
| D4 | T3, T76 | **The start-up guard and the resumed power-on.** An `ON` that arrives in the first 30 s after a Director start, while the TV is off, is ignored, logged with its reason (`STARTUP_GUARD_MS`); `OFF` and inputs are obeyed. A power-on that a driver update interrupted is finished after the update (a persisted intent, compared once at start). Everything else at start is reads only. | Not a limit of the TV. A power cut at night, or a Director restart, must never switch the TV on in an empty room, and whether Director replays a room's `ON` at start is undocumented (EC4 Q10, K10); a power-on cut short by an update should still land (EC4 Q9). The owner chose both for his AWOL driver (its D2 for the guard). | v1 decision D12 (2026-12-05), made without asking the owner, following his AWOL choices; open to his reversal in issue #7 |
| D5 | T4 | **`Power On Delay (s)` holds the proxy's `ON`.** A dealer setting, 0 to 30 s, default 0 (no delay, no departure): the proxy is told `ON` that long after the TV reads on, for a source whose HDMI handshake needs the TV settled. The driver's own rows, variable and events are never held. `vz/power.lua` lists it as a departure without naming a row; T4 asks that `ON` follow the state the TV has shown, which a delayed `ON` still does, late. | Not a limit of the TV: a dealer setting the owner asked for on his AWOL driver (R02 §9.4). | v1 decision D15 (2026-12-05), made without asking the owner; open to his reversal in issue #7 |
| D6 | T81 (and T64) | **No `SetBindingAddress`.** The address lives in the `TV Address` property, found and followed by `vz/address.lua`; no static network connection is declared, so there is no binding to move and no `OnNetworkBindingChanged` to answer. Composer's Network page does not show the TV's address. | Control4's documentation does not say whether a driver's own write to a static binding shows on the Network page or survives a restart or an update (section 4.1, item 8; AWOL K3, unmeasured), while the property shape works on this controller for the owner's Hue and Apple TV drivers (R02 §11.3, §11.4). A static connection can be added in a later release, never removed (T82). | v1 decision D2 (2026-12-05), made without asking the owner; open to his reversal in issue #7 |

**Holds** (T11, T12) were a candidate too: the API has no repeating key
hold (R01 §4), so a held arrow repeats a press every 400 ms and a held
volume key one step per answered request, until its `STOP_` or a cap
(10 s; 50 steps or 15 s; v1 decision D14). Built that way, the hold repeats
until its stop, which may meet T11 as written and need no departure.

## 8. What was not carried over from the display checklist

| AWOL rows | Topic | Why not here |
|---|---|---|
| A66 | Light-source hours, laser warnings, error status | A projector's; the TV reports no such counters (section 2). |
| A3, A72 (departure D2) | Ignoring an `ON` in the first 30 s after a Director start | Not carried as a rule at the port: whether to keep that guard was this project's open question EC4 Q10 (row T76 covers start-up). **Superseded 2026-12-05:** v1 decision D12 keeps it, as this checklist's departure D4 (section 7). |
| A11 (departure D5) | A d-pad hold as one press on the `projector` proxy | The `tv` proxy documents the `STOP_` forms (T11). |
| A23 (departure D6) | TV capability names under the `projector` proxy | This driver uses `tv` (T1). |
| A76 to A77's PJLink specifics, AF rules on ARP confirmation and UDP 4352 sharing | PJLink search and notifications | The TV announces itself by mDNS with its MACs and device id; its identity is read over HTTPS (T96, T97). |
