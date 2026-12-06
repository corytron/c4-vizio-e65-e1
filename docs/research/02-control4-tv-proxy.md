# 02 · The Control4 side: the `tv` proxy contract for a VIZIO SmartCast TV

> **Changed 2026-12-06 (owner):** the driver declares no HDMI audio inputs (3000 to 3003). Snap One's sample TV driver (XML `15_common_xml/_34-connections.md`) has HDMI 1 to 4 as video inputs only and an audio input only for its composite input; HDMI carries its sound with the picture. Only 3004 (Component audio) stays, and `audio_consumer_count` is 1. The rows below that name 3000 to 3003 record the research as written.


Research note 02, written 2026-12-05, before any driver code. Read-only desk
research: nothing was sent to the TV or the controller for it. It says what a
fully compliant, best-practice Control4 TV driver must do, which proxy,
capabilities and connections this driver should declare, how Navigators and
remotes reach the TV, how rooms route video and audio to it, how its power
and volume should behave, and how it finds and follows the TV's address. The
v1 contract decides; this note proposes and gives the evidence.

It sits beside four sibling notes written the same day, and does not repeat
them:

- [`01-smartcast-api.md`](01-smartcast-api.md) (**R01**): the TV's local API,
  read live on the owner's E65-E1. Every TV-side fact here comes from it.
- [`03-commercial-drivers.md`](03-commercial-drivers.md) (**R03**): what the
  paid drivers do and what owners complain about.
- [`../edge-cases-control4.md`](../edge-cases-control4.md) (**EC4**) and
  [`../edge-cases-tv.md`](../edge-cases-tv.md) (**ECT**): the lifecycle
  corner cases, with their automatic, offered and forbidden classes, the
  checks K1 to K12 and V1 to V19, and the owner questions Q1 to Q16.

The checklist that every feature contract answers is
[`../c4-av-guidelines.md`](../c4-av-guidelines.md); its row ids (T1, T2 …)
are given here where a section feeds a row.

Everything here is in our own words. Only the names of commands,
notifications, capabilities, properties, functions and XML elements are taken
from the sources as they are spelled there. Example addresses and ids are the
project's placeholders: TV 10.0.2.160, controller 10.0.2.10, the driver's
device 9020 and its `tv` proxy device 9021, room 9100.

## Summary

1. **Proxy: `tv`, on binding 5001, class `TV`, once and for ever.** It is the
   only display proxy with documented capabilities, Composer's room
   auto-binding is written for it, and a released driver can never add,
   remove or change a proxy (§2). No second proxy: the TV's apps reach the
   room through `RF_MINI_APP` inputs on the same proxy (§7.5).
2. **The proxy contract is small and incomplete.** Director sends `ON`,
   `OFF`, `SET_INPUT`, volume, mute, navigation, number and channel commands
   to `ReceivedFromProxy`; the driver answers with `ON`, `OFF`,
   `INPUT_CHANGED`, `VOLUME_LEVEL_CHANGED` and `MUTE_CHANGED` through
   `C4:SendToProxy`, each only after the TV has shown the new state. The TV
   pages leave out plain `UP`, `ENTER`, `MENU`, `PLAY` and more, which the
   room and other proxies use, so the driver accepts the union and logs any
   unknown name (§3, §4).
3. **Proposed frame for the E65-E1** (frozen at the first device anywhere; a
   later change costs a controller reboot): discrete input select; audio
   with discrete volume, up/down volume, discrete and toggle mute; no
   channel, tuner or tone; `throttled_vol_ms_rate` from a measurement;
   inputs 1000 to 1003 HDMI 1 to 4 and 1004 Component, matching audio inputs
   3000 to 3004, audio outputs from 4000, room connection 7000 with all three
   classes; the Navigator icon set. Transports only if a probe shows the `tv`
   proxy honours them (§5, §6).
4. **Rooms decide the path; the TV obeys and reports.** Director picks the
   path and sends the commands; it ignores AV notifications it did not ask
   for and never reruns pathing backwards. A change made with the VIZIO
   remote, by CEC or by the TV's auto power-off updates only the driver's own
   rows, variables and events (§7, §9).
5. **Volume belongs to the room's Video Audio End Point.** A receiver in the
   room overrides a TV, which overrides anything else (Control4's dealer
   help, verified 2026-12-05). So the driver needs full volume for a room
   that uses the TV's speakers and nothing for a room behind a receiver
   (§8).
6. **Power:** `ON` and `OFF` exist so Composer and Navigator show the power
   state; everything else is the driver's job. On the E65 in Quick Start the
   API answers in standby, so power can be confirmed both ways; in Eco mode
   nothing on the network can turn it on (§9).
7. **Address (owner decision of 2026-12-05: discover and follow).** There is
   no SDDP and no mDNS API, but the documented UDP calls carry a DNS-SD
   query, which the Hue and Apple TV drivers already run on this controller.
   The E65 answers `_viziocast._tcp` with its MACs and device id in TXT.
   **Recommended:** keep the address in a driver property (the Hue and Apple
   TV shape, measured on this controller), not a static Network-page
   connection, for v1; a static connection can be added in any later update,
   but never removed once shipped (§11).
8. **Minimum OS 3.3.0**, the floor of the owner's other drivers: every call
   needed is 2.10.5 or older except `sort_order` (3.3.0). OS 4.x adds
   nothing the driver needs and removes nothing it uses (§12).

## 1. Sources and marks

| Short name | Path or URL |
|---|---|
| PP | `~/c4-tools/reference/docs-driverworks-proxyprotocol/source/includes/`. Sub-folders: **TVC** `28_tv_proxy_commands/`, **TVN** `29_tv_protocol_notifications/`, **TVCAP** `30_tv_capabilities/`, **TVEV** `30.5_tv_proxy_events/`, **BP** `116_proxy_and_protocol_best_practices/`, **DTC** `31.5_dynamic_transport_controls/`, **NEW** `3_whats_new/`, **UIB** `104_ui_button_proxy_capabilities/`, **RXC** `19_receiver_capabilities/`, **DVD** `16_dvd_player_proxy_commands/`, **RXP** `21_receiver_proxy_commands/` |
| FUND | `~/c4-tools/reference/docs-driverworks-fundamentals/source/includes/` |
| API | `~/c4-tools/reference/docs-driverworks-api/source/includes/` |
| XML | `~/c4-tools/reference/docs-driverworks-xml/source/includes/` |
| COMMON | `~/c4-tools/drivers-common-public/` (Snap One's helper library; read for patterns only, never vendored) |
| SDK | <https://github.com/snap-one/docs-driverworks>: `sddp/README.md`, `icon_templates/OS3/README.md`, `icon_templates/OS4/README.md`, `driver_certification/` (as the AWOL project read them on 2026-12-02) |
| C4-ROOM | <https://docs.control4.com/help/c4/software/cpro/dealer-composer-help/content/composerpro_userguide/room_connection_types.htm>, **re-read for this note on 2026-12-05** |
| C4-POWER, C4-NETTAB, C4-SEARCH | Control4's dealer help on power management, the Network tab and the Search tab, as the AWOL checklist records them (its section 1) |
| AW-GL, AW-R05, AW-R09, AW-R11, AW-R12, AW-AF, AW-ST | The AWOL projector project, `~/projects/c4-awolvision-driver/docs/`: `c4-av-guidelines.md`, `research/05-control4-side.md`, `research/09-projector-proxy.md`, `research/11-composer-ip-tag.md`, `research/12-navigator-halo-icons.md`, `address-follow-design.md`, `status.md` |
| AW-XML | `~/projects/c4-awolvision-driver/src/awol_ltv3500/driver.xml` (a display driver installed on the owner's controller since 2026-12-04) |
| HUE | `~/projects/c4-hue-driver/src/`: `common/mdns.lua`, `hue_bridge/bridge/discovery.lua`, `hue_bridge/bridge/netstream.lua`, `hue_bridge/driver.xml` |
| ATV | `~/projects/c4-appletv-companion/src/appletv_companion/`: `driver.xml` (its `Address` property), `atv/transport.lua` |

Marks:

- **VERIFIED**: read in the SDK file named, on 2026-12-05.
- **HOUSE**: measured on the owner's controller (OS 3.4.3, Composer Pro
  3.4.x) by a sibling project, with the document that records it.
- **LIVE**: read on the owner's E65-E1 (R01's mark).
- **REPORTED**: a template, a third-party driver, a forum or a web page, not
  Control4's documentation.
- **ASSUMED**: an inference that a check (§14) must settle.

## 2. The proxy

### 2.1 Which proxy

Control4's display proxies are `tv` and `projector`; each has its own
documentation repository and neither is deprecated (AW-R05 §1.1, AW-R09
§1.1). For a TV the choice is plain:

| | `tv` | `projector` | other (`media_player`, `avswitch`) |
|---|---|---|---|
| Capability pages | Yes: TVCAP `_1` to `_10` (VERIFIED) | None (AW-R09 §1.4) | Not a display; no `has_audio` end-point role |
| Room auto-binding on 7000 | Written for receiver and TV drivers (BP `_2-AUTOBINDINGSANDTVDRIVERS.md`, VERIFIED) | Not mentioned (AW-R09 §1.6) | — |
| Snap One template support | TV template with retries, ramps, mini-app inputs (REPORTED, AW-R05 §1.2) | None current | — |
| On the house | AWOL 1.0 ran on `tv` (2026-12-03 to 12-04, AW-ST) | AWOL 2.0 runs on it; its d-pad is not reachable from a Navigator or a Halo (HOUSE, AW-ST, check B4) | — |
| What dealers expect for a TV | yes (ASSUMED, the obvious type) | no | no |

**Recommendation: `tv`.** Declare it once, as the only proxy, on binding
5001 with `primary="True"` (XML `15_common_xml/_31-proxies.md`,
`_32-proxy.md`), and the proxy connection 5001 of type 2, class `TV`, not a
consumer (XML `15_common_xml/_34-connections.md`, whose TV example does
exactly this; FUND `11_connections/_6-PROXYBINDINGSINGLE.md`).

### 2.2 Why it is permanent

Director loads a proxy driver, and makes its internal bindings, only when a
device is added to the project; a driver update that adds, removes or
changes a `<proxy>` corrupts the projects that hold it, so new proxies need
a new driver (FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`,
VERIFIED). The universal-minidriver page repeats the warning for the extra
`avswitch` proxy it describes (FUND `21_universal_minidrivers/_1-OVERVIEW.md`,
VERIFIED). So the proxy set, like the connections and capabilities, belongs
to the release-1 frame (EC4 §11).

**No second proxy.** The minidriver page says a driver whose proxy already
handles `SET_INPUT` (TV, receiver, AV switch) needs no extra `avswitch`
proxy: its `RF_MINI_APP` connections point at the existing proxy (FUND
`21_universal_minidrivers/_1-OVERVIEW.md`, VERIFIED). A `media_player`
proxy for "the TV's apps" would give a richer Navigator screen but makes the
device two things in Composer and must ship in the first release or never.
Not proposed (Q17 in §15).

### 2.3 The header

What the header should carry, from the XML guide and what the owner's other
drivers measured:

| Element | Value | Source |
|---|---|---|
| `<name>` | "VIZIO SmartCast TV (community)": names the maker and says it is not VIZIO's own | XML `15_common_xml/_20.1-name.md`; AW-XML's practice |
| `<manufacturer>`, `<model>` | `VIZIO`; "SmartCast TV (community driver, local network)" | XML `_20-manufacturer.md`, `_20.2-model.md` |
| `<creator>` | the repository name | XML `_15-creator.md` |
| `<control>` | `lua_gen` (the guide says AV devices typically use `av_gen`; Snap One's own DriverWorks receiver example and the owner's drivers use `lua_gen`) | XML `_28-control.md`; FUND `19_driver_icon_management/_1-DRIVERICONMANAGEMENT.md`; AW-GL A47 |
| `<controlmethod>` | `ip`, lower case: with it, Composer's Search tab lists the AWOL package as IP (HOUSE, AW-ST, check B1); every IP driver in Control4's online database stores lower case (REPORTED, AW-R11) | XML `_29-controlmethod.md` |
| `<composer_categories>` | `Audio/Video` | XML `_100-composercatagories.md` |
| `<minimum_os_version>` | `3.3.0` (§12) | FUND `14_updating_released_drivers/_1-UPDATINGRELEASEDDRIVERS.md` |
| `<small>`, `<large>`, the proxy's `small_image`, `large_image` | 16 and 32 px icons in the `.c4z`, `image_source="c4z"`, in the first build ever installed (a proxy device's tree icon is fixed when it is created: HOUSE, Hue light_v2, as AW-XML's comment records) | FUND `19_driver_icon_management/_1-DRIVERICONMANAGEMENT.md`; XML `_26-small.md`, `_27-large.md` |
| `<script jit="1">` | kept the same in every update: switching between PUC Lua and LuaJIT reloads the driver and loses its state for a while | FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`; XML `_71-script.md` |
| `<documentation file=…>` | the Documentation tab, HTML under `www/` | XML `_70-documentation.md` |
| `<search_types>` | not needed: B1 passed without one (HOUSE, AW-ST; AW-XML has none) | XML `_21_searchtypes.md` |

## 3. Commands the driver receives

Proxy commands arrive in `ReceivedFromProxy(idBinding, strCommand,
tParams)` on binding 5001 (API `25_proxy/_5-ReceivedFromProxy.md`).
Programming commands and Composer actions arrive in `ExecuteCommand`,
actions as `LUA_ACTION` (API `5_director_command/_1-ExecuteCommand.md`). No
proxy page documents a return value or a reply, and none says what to do
with a command the device cannot carry out (AW-GL A9).

**Rule:** handle the union below, refuse with a trace (debug log and Last
Action) anything the TV cannot do, and log any other name at debug level
without failing. The TV pages are visibly incomplete (VERIFIED by listing
TVC on 2026-12-05: no plain `UP`, `DOWN`, `LEFT`, `RIGHT`, `ENTER`, `MENU`,
`GUIDE`, `PLAY`, `PAUSE`, `STOP` or `STOP_VOL_*` page), while the room
forwards plain navigation names (API `22_miscellaneous/_6-Exit_Navigation.md`,
VERIFIED) and other AV proxies document them (DVD `_63-UP.md`, `_8-ENTER.md`,
`_16-MENU.md`; RXP `_77-STOPVOLDOWN.md`, as AW-GL A10 lists them).

"Doc" = a TVC page exists; "Other" = documented for the room or another AV
proxy; "TPL" = Snap One's TV template handles it (REPORTED, AW-R05 §1.3).
The VIZIO column names the key `(codeset, code)` or request from R01 §4 to
§7; "test" marks a code R01 lists as conflicting or unverified on the E65.

| Group | Commands | Parameters | Source | VIZIO E65 |
|---|---|---|---|---|
| Power | `ON`, `OFF` | none | Doc: TVC `_27-ON_.md`, `_26-OFF_.md` (usage note: the commands exist so the power state shows in Composer and Navigator's Devices list; anything else is the driver's) | key (11,1) / (11,0); confirmed by `GET /state/device/power_mode` (R01 §3); Wake-on-LAN as a fallback (§9) |
| Input | `SET_INPUT` | the input binding id (the page's table calls it "Input Binding ID"; the template reads `INPUT`), optional output binding id, and from 3.4.2 `PREV_DEV_LIST` (ordered upstream devices) | Doc: TVC `_55 SETINPUT.md`; NEW `_7-WHATSNEWIN342.md` | `PUT .../devices/current_input` with the input's `CNAME` and a fresh `HASHVAL` (R01 §5) |
| Input | `PULSE_INPUT`, `TV_VIDEO`; `INPUT_TOGGLE` (TPL) | none | Doc: TVC `_41-PULSEINPUT.md`, `_100-TVVIDEO.md` | key (7,1) opens the input overlay or cycles (R01 §4, test); prefer refusing with a trace (T14) |
| Input | `SET_DEFAULT_INPUT`, `GET_DEFAULT_INPUT` (sent at proxy start-up) | input binding id, optional output | Doc: TVC `_54 SETDEFAULTINPUT.md`, `_7-GETDEFAULTINPUT.md`; neither says how to answer | never write the TV's own power-on input from this command; Composer sends `SET_DEFAULT_INPUT` with binding id 0 at each page load (HOUSE, AW-GL A15): log it at debug only |
| Output | `DISCONNECT_OUTPUT`; `CONNECT_OUTPUT` (seen on an AV switch, documented for receivers) | output binding id, `PREV_DEV_LIST` | Doc: TVC `_4-DISCONNECTOUTPUT.md`; NEW `_7-WHATSNEWIN342.md`; HOUSE (EC4 F16 for `avswitch`) | logged; no power change |
| Volume | `PULSE_VOL_UP`, `PULSE_VOL_DOWN`, `START_VOL_UP`, `START_VOL_DOWN`, `STOP_VOL_UP`, `STOP_VOL_DOWN`, `SET_VOL_UP` (a ramp), `SET_VOLUME_LEVEL` | output binding id; `SET_VOLUME_LEVEL` a level and an output | Doc: TVC `_44`, `_45`, `_60-SETVOLUMELEVEL_.md`, `_61-SETVOLUP_.md`, `_80`, `_81`; `STOP_VOL_*`: Other (RXP) and TPL | steps: keys (5,1) / (5,0); level: `PUT /audio/volume/level` or the `audio/volume` menu leaf, 0 to 100 (R01 §6) |
| Mute | `MUTE_ON`, `MUTE_OFF`, `MUTE_TOGGLE` | output binding id | Doc: TVC `_13` to `_15` | `PUT /audio/volume/mute` (idempotent where it exists) or keys (5,3) / (5,2) / (5,4); whether the discrete keys toggle on the E65 is test (R01 §6) |
| Tone | `SET_BASS_LEVEL`, `SET_TREBLE_LEVEL`, `SET_BALANCE`, `LOUDNESS_*` and their pulse, start and stop forms | output binding id | Doc: TVC (the remainder) | the TV has `bass`, `treble`, `balance` leaves on some trees (R01 §6, E65 list unknown); v1: refused with a trace, offered instead as programming commands if the walk finds them (Q22) |
| D-pad | `UP`, `DOWN`, `LEFT`, `RIGHT`, `ENTER`; `START_` and `STOP_` of each direction | none | `START_`/`STOP_`: Doc TVC `_69-STARTDOWN.md` to `_97-STOPUP.md`; plain pulses: Other (DVD; API `22_miscellaneous/_6-Exit_Navigation.md`) and TPL | (3,8) up, (3,0) down, (3,1) left, (3,7) right, (3,2) OK; the API has no key hold that repeats (R01 §4), so a hold is a paced repeat of presses until `STOP_` or a cap |
| Menu keys | `MENU`, `BACK`, `CANCEL`, `INFO`, `GUIDE`, `EXIT`, `HOME`, `SETTINGS`, `RECALL`, `PAGE_UP`, `PAGE_DOWN` and their `START_`/`STOP_` forms | none | Doc: `BACK`, `CANCEL`, `INFO`, `RECALL`, `PAGE_*`; Other: `MENU`, `GUIDE`; TPL only: `EXIT`, `HOME`, `SETTINGS` | (4,8) menu, (4,0) back, (4,6) info, (4,15) home, (9,0) exit (test), (4,3) and (4,4) conflicting (test); **(4,17) must never be sent: it starts store demo mode on 2017 firmware** (R01 §4) |
| Number pad | `NUMBER_0` to `NUMBER_9`, `STAR`, `POUND`, `DASH`, `HYPHEN` | none | Doc: TVC `_16` to `_25`, `_62-STAR.md`, `_31-POUND.md`, `_3-DASH.md`, `_8-HYPHEN.md` | the E65 has no tuner and its manual marks the number pad unsupported; ASCII digits (0, 48 to 57) still type into app search and PIN fields (R01 §4): map digits to ASCII [ASSUMED useful] |
| Transport | `PLAY`, `PAUSE`, `STOP`, `SKIP_FWD`, `SKIP_REV`, `SCAN_FWD`, `SCAN_REV`, `RECORD`, `START_SCAN_*`, `STOP_SCAN_*` | none | Other (DVD, the satellite and generic media proxies) and TPL | (2,3) play, (2,2) pause, (2,0) fast forward, (2,1) rewind, (2,10)/(2,11) next/previous (test), (2,9) stop-like (test); no record |
| Colour keys | `PROGRAM_A` to `PROGRAM_D` | none | TPL only | no colour keys known on the E65 (codeset 9 is disputed, R01 §4); free for dealer-chosen functions (picture mode, wide) [proposal] |
| Channel | `PULSE_CH_UP`, `PULSE_CH_DOWN`, `START_CH_*`, `STOP_CH_*`, `SET_CHANNEL`, `TUNE_UP`, `TUNE_DOWN`, `PRESET_*`, `SEARCH_*` | `SET_CHANNEL`: channel, band | Doc: TVC | no tuner (`TUNER` false, LIVE); (8,1)/(8,0) may act inside WatchFree+ or apps (R01 §4): forwarded if received, but no channel capability is declared (§5) |
| Picture | `PULSE_ASPECT_RATIO`, `CLOSED_CAPTION` (TPL spells `CLOSED_CAPTIONED`), `PIP`, `PVR` | none | Doc: TVC `_34-PULSEASPECTRATIO.md`, `_2.5-CLOSEDCAPTION.md`, `_30-PIP.md`, `_46-PVR.md` | wide (6,1) or (6,2), captions (13,0) or (4,4) (test); no PIP or PVR |
| Leftovers | `EMIT_CODE`, `EMIT_MACRO`, `SET_UP_DOWN_SWAP` | | Doc: TVC `_5`, `_6`, `_59` | logged |
| Pass-through | `PASSTHROUGH` with `PASSTHROUGH_COMMAND` | | TPL; used by universal minidrivers in passthrough mode (FUND `21_universal_minidrivers/_1-OVERVIEW.md` describes the mode; the command's name is REPORTED, AW-GL A10) | unwrap and handle as the inner command |

Commands may arrive in any order and twice: an AV switch on a room path got
`ON`, `CONNECT_OUTPUT` and `SET_INPUT` within about 12 ms, and in one run
every burst twice (HOUSE, EC4 F16). What a `tv` device gets for a source pick,
a second pick and Room Off is undocumented (AW-GL A22) and is check K4
(EC4 §12).

## 4. Notifications the driver sends

`C4:SendToProxy(5001, name, params)` sends a notification because the
binding is 1000 or above; a notification without parameters still passes an
empty table (API `25_proxy/_6-SendToProxy.md`). The complete TV list (TVN,
VERIFIED):

| Notification | Parameters | When | Source |
|---|---|---|---|
| `ON` | none | the TV shows it is on (`power_mode` 1), never at the command's receipt | TVN `_9-ON.md` |
| `OFF` | none | the TV shows standby (`power_mode` 0); in Eco mode only silence is evidence (§9.4) | TVN `_8-OFF.md` |
| `INPUT_CHANGED` | `INPUT` = the input's binding id | after `current_input` reads the input back | TVN `_5-INPUTCHANGED.md` |
| `VOLUME_LEVEL_CHANGED` | the page's table: `Level` and an output binding id; Snap One's template sends `LEVEL` only (REPORTED, AW-R05 §1.4) | after a read of the level | TVN `_11-VOLUMELEVELCHANGED.md` |
| `MUTE_CHANGED` | the page's table: `output` and `MUTE` (true/false) | after a read of the mute | TVN `_7-MUTECHANGED.md` |
| `AUDIO_PARAMETER_CHANGED`, `BASS_LEVEL_CHANGED`, `TREBLE_LEVEL_CHANGED`, `BALANCE_LEVEL_CHANGED`, `LOUDNESS_CHANGED`, `CHANNEL_CHANGED` | | not used (no tone or channel capability) | TVN `_1` to `_4`, `_6`, `_10` |
| `UPDATE_TRANSPORTS_SUPPORTED`, `_BUTTONS`, `_DASHBOARD_SMALL`, `_DASHBOARD_LARGE` | `replace`, or `add` with `position`, or `remove` | only if `<transports>` is declared (§5.3) | DTC `_5-Proxyinterface.md` |

Rules:

- **Truth only.** Control4 expects each command it sends to be answered with
  the documented notification (BP `_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`,
  first paragraph). Send it once the TV's own read shows the result, never
  as an echo of the command (AW-GL A4, A7, A13, A91).
- **Unsolicited changes are ignored by the room.** Director ignores AV
  notifications for which it sent no command and never reruns pathing
  backwards (same page, second paragraph). Whether an unsolicited `ON` or
  `OFF` still moves the device's own power icon is undocumented (AW-GL A19;
  check K5 of AWOL). The driver still tells the proxy the truth, and puts
  outside changes on its own surfaces (§13.3).
- **Case of parameter names.** The pages and the template disagree (`Level`
  against `LEVEL`); AWOL follows the template and logs the key names it
  receives (AW-GL §4.2). Do the same.
- **No online notification.** The TV proxy has none (unlike light_v2's
  `ONLINE_CHANGED`); reachability goes on the driver's rows and the network
  binding status (AW-GL A21).
- **Audio outputs and events.** The TV proxy's events misbehave unless the
  first audio output binding is 4000 (TVEV `_0-HEADER.md`, VERIFIED). Neither
  TV guide lists the proxy's own programming events (AW-GL A60), so the
  driver's own events must not duplicate power or input events the proxy may
  already offer: check what Composer shows on the probe (X1, §14).

## 5. Capabilities

Capabilities tell the proxy, and through it Composer and Navigator, what the
device can do (FUND `12_capabilities/_1-CAPABILITIES.md`; XML
`45_capabilities_xml/_1-INTRODUCTION.md`). The TV's are static: no dynamic
capability notification exists for `tv` (TVN, VERIFIED), and on the owner's
controller a changed `<capabilities>` loads only after a controller reboot
from System Manager, which "Restart Director?" does not replace (HOUSE, the
Hue `CLAUDE.md`). So the set is frozen before the first device of the real
driver exists anywhere (EC4 §11).

### 5.1 Proposed set for the E65-E1

| Capability | Proposed | Why | Source |
|---|---|---|---|
| `has_discrete_input_select` | True | inputs are set directly by `CNAME` (R01 §5) | TVCAP `_5-HASDISCRETEINPUTSELECT.md` |
| `has_toad_input_select` | False | appears in Snap One's TV example, defined nowhere | XML `15_common_xml/_33-capabilities.md`; AW-GL A32 |
| `has_audio` | True | the TV has speakers; without it a room with no receiver has no volume | TVCAP `_1-HASAUDIO.md`; C4-ROOM |
| `has_discrete_volume_control` | True | a level 0 to 100 is written and read back (R01 §6) | TVCAP `_9-HASDISCRETEVOLUMECONTROL.md` |
| `has_up_down_volume_control` | True | keys (5,1)/(5,0) | no TV page; XML TV example; RXC `_19-HASUPDOWNVOLUMECONTROL.md` |
| `has_discrete_mute_control` | True, pending V9/X4 | flat `PUT /audio/volume/mute` is idempotent where it exists; the keys may toggle (R01 §6) | TVCAP `_7-HASDISCRETEMUTECONTROL.md` |
| `has_toggle_mute_control` | True | key (5,4) | no TV page; RXC `_15-HASTOGGLEMUTECONTROL.md` |
| `has_discrete_channel_select`, `has_channel_up_down` | False | no tuner (`TUNER` false, LIVE; the manual) | TVCAP `_4-HASDISCRETECHANNELSELECT.md` |
| `requires_channel_after_input` | False | the page recommends True for tuner TVs; the XML TV example sets False; no tuner here | TVCAP `_10-REQUIRESCHANNELAFTERINPUT.md`; XML `_33-capabilities.md` |
| bass, treble, balance, loudness (discrete, up/down, toggle) | False | v1 offers no tone through the proxy (Q22) | TVCAP `_2`, `_3`, `_6`, `_8` |
| `throttled_vol_ms_rate` | from a measurement: the level write's round trip on the E65 (ECT V9, V13), never below 200; omitted if unmeasured (the 750 ms default stands) | the OS 3 slider samples every 750 ms by default; slower devices raise it, faster ones may lower it to about 250 | BP `_4-OS3NAVIGATORUIANDVOLUMECONTROL.md`; EC4 Q15 |
| `video_consumer_count`, `audio_consumer_count`, `audio_provider_count`, `video_provider_count` | 5, 5, 3, 0 (§6) | equal to the declared connections | XML `_33-capabilities.md` (TV example); RXC `_1`, `_2`, `_21`, `_22` |
| `has_feedback` | not declared | named only in tuner text copied into the TV pages | TVN `_5-INPUTCHANGED.md` usage note; AW-GL A32 |
| `navigator_display_option` with `display_icons` (70, 90, 300, 512, 1024 px) | declared in the first build | documented for the UI Button proxy; Snap One's icon guide applies it to device icons; on the house it put AWOL's own picture in the Watch list on a Navigator, the app and a Halo (HOUSE, AW-ST, check B3, `projector` proxy) | UIB `_1`; SDK `icon_templates/OS3/README.md`; AW-R12 §3.3 |
| `<transports>` | only if probe X2 shows the `tv` proxy honours them; then `DPAD` and the transports the TV's apps take | Navigator's button bar and dashboard come from it (OS 3.2.3); AWOL declared none and its display had no d-pad on Navigator or Halo (HOUSE) | DTC `_1-INTRO.md` to `_6-Proxyvariabvles.md` |

### 5.2 What a wrong declaration costs

Every correction is a controller reboot (HOUSE); a wrong proxy cannot be
corrected at all (§2.2).

| Declaration | Wrongly True | Wrongly False |
|---|---|---|
| `has_audio` | a room without a receiver sends volume to a TV whose speakers are off | a room that uses the TV's speakers has no volume |
| discrete volume | a slider that does nothing | no slider; steps only |
| discrete mute | a mute button that toggles instead | toggle only |
| channel flags | dead channel buttons (the commercial drivers declare tuner inputs, R03 matrix) | none lost on the E65 |
| counts | pathing confusion [ASSUMED] | the same |
| `<transports>` | dead Navigator buttons (they can be hidden at run time with `UPDATE_TRANSPORTS_SUPPORTED`, DTC `_5`) | no d-pad or transport bar for the TV's apps |

### 5.3 Transports and the TV's own apps

`<transports>` lists the Navigator controls for an AV device: `supported`
from a fixed set (`PLAY`, `PAUSE`, `STOP`, `SCAN_FWD`, `SCAN_REV`,
`SKIP_FWD`, `SKIP_REV`, `RECORD`, `PG_UP`, `PG_DOWN`, `PRG_BTNS`, `KEYPAD`,
`CH_UP_DN`, `DPAD`), a `button_bar` whose buttons each name a command and
whether it goes to the room or the proxy, with up to eight defaults, and a
media dashboard; the driver can change the lists at run time (DTC `_1` to
`_6`, VERIFIED, from OS 3.2.3). That display proxies honour it is ASSUMED: no
TV page mentions it, and the AWOL display had no d-pad on Navigator or Halo
without it (HOUSE). A button whose command the proxy forwards unchanged
would be the only documented route to a TV-specific button on Navigator
(picture mode, wide) [ASSUMED]. Probe X2 settles both before the frame
freezes.

## 6. Connections

Binding id ranges: control 1 to 999, video in 1000 to 1099, video out 2000
to 2999, audio in 3000 to 3099, audio out 4000 to 4999, proxy 5000 to 5999,
network 6000 to 6999, room 7000 to 7999, power manager 8000 to 8999 (TVC
`_55 SETINPUT.md` usage note; FUND `11_connections/_1-OVERVIEW.md`; API
`32_serial_network_device/_1-CreateNetworkConnection.md`, VERIFIED). Inputs
above x099 fire no events, variables or conditionals for TV and receiver
proxies (REPORTED, a comment in Snap One's minidriver sample, AW-R05 §2.2).
Audio, video and room bindings cannot be created at run time
(`C4:AddDynamicBinding` does not work for them: API
`22_miscellaneous/_1-AddDynamicBinding.md`, VERIFIED), so every input and
output is static XML, and an update may only add connections, never remove,
retype or redefine one (FUND `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`).
On the owner's controller a connection-only change takes effect at once,
without a reboot (HOUSE, Hue `CLAUDE.md`); a change of the counts in
`<capabilities>` does not.

### 6.1 Proposed layout for the E65-E1

The E65 lists `hdmi1` to `hdmi4` and `comp` among its inputs, plus `usb`,
`cast`, `airplay` and `watchfree`, which carry no external signal (LIVE, R01
§0). Its manual shows an optical out, an RCA (analog) audio out, an Ethernet
port and a shared component/composite input, and names an HDMI ARC output in
its audio menu (the E-series manual in the project's notes; which HDMI port
carries ARC is ASSUMED until the walk of R01 §13). It has no RS-232 and no IR input jack
(REPORTED, R03 §2.3).

| Id | Type | Name | Classes | Consumer | Notes |
|---|---|---|---|---|---|
| 5001 | 2 | VIZIO TV | `TV` | False | the proxy (§2) |
| 1000 | 5 | HDMI 1 | `HDMI` | True | `proxybindingid="5001"`; maps to `hdmi1` |
| 1001 | 5 | HDMI 2 | `HDMI` | True | `hdmi2` |
| 1002 | 5 | HDMI 3 | `HDMI` | True | `hdmi3` |
| 1003 | 5 | HDMI 4 | `HDMI` | True | `hdmi4` |
| 1004 | 5 | Component | `COMPONENT`, `COMPOSITE` | True | `comp`, the shared input; `COMPONENT` is a class name the SDK uses in passing (API `22_miscellaneous/_23-OnBindingChanged.md`), `COMPOSITE` is in the XML TV example |
| 3000 to 3003 | 6 | HDMI 1 to HDMI 4 | `HDMI` | True | the same names as the video inputs: Snap One's template pairs audio and video inputs by name (REPORTED, AW-R05 §2.2); needed for a source's audio to reach the TV's speakers or its outputs; that an `HDMI`-class audio input binds as expected is AWOL's open K13 [ASSUMED] |
| 3004 | 6 | Component | `STEREO` | True | as the XML TV example pairs its composite video 1005 with audio 3005 |
| 4000 | 6 | Optical Out | `DIGITAL_OPTICAL` | False | the first output must be 4000 (TVEV `_0-HEADER.md`); works without CEC |
| 4001 | 6 | HDMI ARC Out | `HDMI` | False | ARC on VIZIO sets is reported to need CEC on (ECT F20), which the owner's rule never relies on; declared so a dealer who chooses CEC can draw the path (Q19) |
| 4002 | 6 | Analog Audio Out | `STEREO` | False | variable or fixed per the TV's `analog_audio_out` setting (R01 §6) |
| 7000 | 7 | Room Selection - Output | `VIDEO_SELECTION`, `AUDIO_SELECTION`, `AUDIO_VOLUME` | False | id 7000 is required for Composer's auto-binding of TV drivers (BP `_2-AUTOBINDINGSANDTVDRIVERS.md`); all three classes from the first release, since a connection cannot be redefined later |

Counts: `video_consumer_count` 5, `audio_consumer_count` 5,
`audio_provider_count` 3, `video_provider_count` 0.

Deferred, because adding a connection later is allowed and costs no reboot
when no count changes (whether an IR or mini-app connection changes a count
is ASSUMED not):

| Id | Type | Name | Classes | When |
|---|---|---|---|---|
| 3101 to 31nn | (the sample's) | App 1 … | `RF_MINI_APP` | apps as Control4 sources (§7.5, Q18). The sample numbers them from 3101 and requires them to be consecutive (FUND `21_universal_minidrivers/_1-OVERVIEW.md`); 3101 lies outside every documented binding range |
| 1 to 999 | 1 | IR | `IR_OUT` | an IR fallback for Eco mode (§9.4, Q21); the XML TV example puts IR on id 2 |
| 6001 | 4 | TV Network | `TCP` | only if the Network-page address shape is chosen (§11, Q16) |

Not declared: the RF antenna and cable inputs of the XML TV example (no
tuner), an on-screen binding 7500 (`ONSCREEN_SELECTION`, for the legacy
on-screen Navigator; AW-R05 §2.2), video outputs.

## 7. The input-selection model

### 7.1 Who decides

A user picks a source in a room; Director's pathing finds the best path from
the source to the room's end points through the connections the dealer
drew, and sends power, input and output commands to every driver on it
(BP `_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md`, VERIFIED). Control4
asks drivers not to select sources or rooms themselves; a driver that does
must let the dealer configure it and never force it (same page). The TV's
role is to obey `SET_INPUT` and report `INPUT_CHANGED`.

### 7.2 The map

`SET_INPUT` names the binding id on the chosen path, not a VIZIO input name
(TVC `_55 SETINPUT.md`). The driver keeps one fixed table, keyed by binding
id, because programming and pathing refer to the ids:

| Binding ids | TV input sent | Read back as |
|---|---|---|
| 1000, 3000 | `hdmi1` | `current_input` value `HDMI-1` (the fixed name, even when the owner renamed it) |
| 1001, 3001 | `hdmi2` | `HDMI-2` |
| 1002, 3002 | `hdmi3` | `HDMI-3` |
| 1003, 3003 | `hdmi4` | `HDMI-4` |
| 1004, 3004 | `comp` | `COMP` |
| 3101 … (later) | an app launch, which switches to `cast` | `CAST` or `SMARTCAST` |

- The video and audio ids of one port are one input: switch once, confirm,
  and answer with the id that was asked for (AW-GL A6). Whether Director
  sends one `SET_INPUT` or two for one path is check K4.
- The TV wants the `CNAME` with the `HASHVAL` read just before; the PUT may
  return before the switch completes, so the confirmation is a read
  (R01 §5). Only then `INPUT_CHANGED` (T7).
- **Names:** connection names are frozen XML. The TV's own labels
  (`name_input`, `VALUE.NAME`) and the device bound to each input
  (`C4:GetBoundProviderDevice(9021, 1000 + n)`, API
  `32_serial_network_device/_4-GetBoundProviderDevice.md`, not in
  `OnDriverInit`) go into one read-only row, for example "HDMI 2: Apple TV
  (TV says BLU-RAY)". The driver never renames anything on the TV or in the
  project.
- **Unmapped id** (a typo in programming, an app id before apps exist):
  refused with Last Action, never mapped to a default (AW edge case R16).
- **`PREV_DEV_LIST`** (3.4.2 and later) is ignored: nothing needs it, and the
  minimum OS is lower (§12).

### 7.3 Common room layouts

| Layout | What the dealer binds | What the TV gets |
|---|---|---|
| Sources straight into the TV, TV speakers | source HDMI out → TV 1000–1003 (video) and 3000–3003 (audio); TV 7000 → room | `ON`, `SET_INPUT` per pick; volume and mute (the TV is the Video Audio End Point, §8) |
| Sources into a receiver, receiver HDMI out into the TV | sources → receiver; receiver HDMI out → TV HDMI n | `ON` and the same `SET_INPUT` for every pick (the receiver switches); no volume (the receiver is the end point) |
| Sources into the TV, TV audio out to a soundbar or receiver | as the first row, plus TV 4000 (optical) or 4002 (analog) → the audio device's input; or 4001 (ARC) → its HDMI ARC input | `SET_INPUT`; volume goes to the audio device if it is the end point; with a fixed digital out the TV's volume does nothing (R01 §6, R03 C6) |
| The TV's own apps | (later) an app minidriver bound to 3101+ | `SET_INPUT 31xx` → launch (§7.5) |

**ARC and the return path.** Control4 models audio one way, provider to
consumer (FUND `11_connections/_1-OVERVIEW.md`): the TV's ARC output 4001
bound to the receiver's ARC input is a separate audio path from the
receiver's HDMI output to the TV's video input [ASSUMED from the sibling
sync-box research, AW-R05 §5.2]. On VIZIO, ARC needs the TV's CEC on, and
the TV may then switch the receiver by itself; the driver reports such
changes, never relies on them (ECT F20, I8).

### 7.4 What Director sends and when

Undocumented for a `tv` device (AW-GL A22). Measured for an AV switch: `ON
{CONNECT=1}`, `CONNECT_OUTPUT` and `SET_INPUT` within about 12 ms, sometimes
twice; a source that bypassed the device brought only `DISCONNECT_OUTPUT`
(HOUSE, EC4 F16). Snap One's template expects `SET_INPUT` while the TV is
still off and retries the input after power is confirmed (REPORTED, AW-R05
§4.1). So: one desired state (power, input) with a deadline, `SET_INPUT`
held until the TV is on, the last command wins (EC4 short answer 4; T8).

### 7.5 Apps as sources

Snap One's **universal minidrivers** are small `media_player` drivers, one
per service (Netflix and the like), that bind to a device driver's
`RF_MINI_APP` inputs; selecting one sends that driver `SET_INPUT` with the
mini-app binding id, and the device driver reads the minidriver's
`SERVICE_IDS` entry for its own device-type key (`MINIAPP_TYPE`) to know
what to launch. A "Passthrough Mode" property on the device driver decides
whether the minidriver stays the room's selected device and forwards every
command to the TV driver, or the TV driver takes over as the selected device
(FUND `21_universal_minidrivers/_1-OVERVIEW.md`, VERIFIED). Two obstacles:

1. **A device-type key.** Each device family needs its own key in every
   minidriver's `SERVICE_IDS`, registered with Snap One's minidriver team
   before release (same page). Whether a VIZIO key exists is unknown; Snap
   One's database has no VIZIO IP driver at all (R03 §2.4). Without one, the
   minidrivers carry no VIZIO `APP_ID` (the TV launches by `APP_ID`,
   `NAME_SPACE` and `MESSAGE`, R01 §7).
2. **The switcher code.** The page asks device drivers to merge Snap One's
   switcher code; this project never vendors Snap One code, so the
   behaviour would be written from the documented interface (the variables
   the minidriver exposes) [ASSUMED feasible; the variable names are in the
   sample, not in the guide].

The commercial drivers ship their own route: Chowmain a bundled "VIZIO
Custom App" driver that makes individual apps separate sources (up to 25 per
TV), Solidified six mini apps with a passthrough mode (R03 §2.1, §2.2). For
v1 the proposal is app launch as programming commands and an action, with
apps as sources a later release (connections can be added; Q18).

## 8. Volume ownership

### 8.1 Who gets the room's volume

Control4's dealer help (C4-ROOM, re-read 2026-12-05): the Video End Point
defaults to the television; the Audio End Points and the Video Audio End
Point default to the first applicable device added, a television overrides
that, and a receiver overrides the television. The Video Volume and Audio
Volume slots let the dealer send volume to a device that is not an end point
(the page's examples are an AV switch and an audio switch).

| Room | Video Audio End Point | Does the TV get volume? |
|---|---|---|
| TV only, its speakers | the TV (it overrides anything added earlier) | yes: pulses, holds, levels, mute |
| TV and a receiver | the receiver (it overrides the TV) | no, unless the dealer puts the TV in a Video Volume slot |
| TV and a soundbar driver | depends on the soundbar's proxy: a receiver-type soundbar overrides the TV; otherwise the dealer sets it | as set |
| TV with its analog out set to Variable feeding an amplifier | the TV, or the amplifier with the TV in a Video Volume slot | as set; the TV's level then drives the amplifier |

So the driver needs full volume whenever `has_audio` is declared, and must
behave sensibly when the TV's speakers are off: the TV's `tv_speakers`
setting and its output modes are read and shown ("TV speakers off: volume
here changes nothing"), never changed by the driver (R01 §6; R03 C6, C20).

### 8.2 The commands

| Received | Proposed handling | Notification |
|---|---|---|
| `SET_VOLUME_LEVEL` | newest level wins, one write in flight (EC4 short answer 5); flat `PUT /audio/volume/level` or the menu leaf with its `HASHVAL` | `VOLUME_LEVEL_CHANGED` after the read |
| `PULSE_VOL_UP/DOWN` | key (5,1)/(5,0), folded into short runs | after a read |
| `START_VOL_*` … `STOP_VOL_*`, `SET_VOL_UP` | a paced run of presses (or level writes) until the stop or a cap; `KEYDOWN` does not repeat on these sets (R01 §4) | after the run's read |
| `MUTE_ON`, `MUTE_OFF` | discrete write, then a read; if the TV toggled instead, correct once | `MUTE_CHANGED` after the read |
| `MUTE_TOGGLE` | read, then the discrete opposite (or the toggle key) | after the read |

The slider: the OS 3 Navigator sends volume every 750 ms by default while it
is dragged, and `throttled_vol_ms_rate` changes that (BP
`_4-OS3NAVIGATORUIANDVOLUMECONTROL.md`, VERIFIED). The rate should follow
what the TV absorbs (ECT V9, V13; EC4 K8, Q15).

The level scale: the TV's range is 0 to 100 (R01 §6); that the proxy's level
is the same 0 to 100 is ASSUMED (no page states the range) and K8 logs what a
Navigator sends.

## 9. Power semantics

### 9.1 What Control4 says

- `ON` and `OFF` exist so the device's power state shows in Composer and in
  Navigator's Devices list; anything that depends on power is the driver's
  (TVC `_27-ON_.md`, `_26-OFF_.md`, VERIFIED).
- Room selection brings power and input commands down the path (BP `_1`);
  Room Off brings `OFF` to the path's devices [ASSUMED, K4].
- A command sent while the device cannot take it fails unless the driver
  keeps it and resends (FUND
  `23_command_handling_and_dropped_connections/_1-COMMANDHANDLINGANDDROPPEDCONNECTIONS.md`).
- Runtime state such as the last power state is Control4's own example of
  what not to persist (FUND `24_persisting_driver_data/_1-PERSISTINGDRIVERDATA.md`),
  and a driver start never sends power or input (AW-GL A72).

### 9.2 The E65's facts (R01 §1.8, §3)

- `power_mode` reads 1 on and 0 in standby, without a token.
- In **Quick Start**, the API, mDNS and pairing all answer in standby (LIVE),
  so `ON` can be the power key (11,1) over the API, and both `ON` and `OFF`
  can be confirmed by a read.
- In **Eco** (the factory default) the TV drops off the network when off:
  no API, no Wake-on-LAN, nothing on the network can turn it on. Only IR or
  HDMI-CEC from a source can.
- Wake-on-LAN (`C4:SendWOL(mac, port)`, from 2.10.0; it needs the MAC, does
  not work over Wi-Fi or beyond the LAN and confirms nothing, API
  `32_serial_network_device/_22-SendWOL.md`, VERIFIED) is the fallback for a
  deeper standby. The E65 is wired and advertises both MACs in mDNS (LIVE).
- The API may be unavailable for a moment after power-on; a 2021 set showed
  its home screen 0.4 to 1.5 s after the power key (R01 §1.7).
- The TV switches itself off after 10 minutes without signal by default, and
  a CEC source can switch it on or off (R01 §1.8; ECT F20).
- `/pairing/start` can wake the panel and shows a PIN: never a power method,
  never sent without a dealer's click (R01 §1.8).

### 9.3 Proposed behaviour

| Event | Behaviour | Notification |
|---|---|---|
| `ON`, TV in standby, API answers | power key (11,1); read `power_mode` until 1 or a deadline; then any held `SET_INPUT` | `ON` at the read of 1 |
| `ON`, API silent, MAC known | a bounded Wake-on-LAN burst to both MACs, then the power key once the API answers (ECT Q4) | `ON` at the read; on the deadline, none, and Status says why ("no answer: Eco mode?") |
| `ON` while on | read, `ON` | `ON` |
| `OFF` | key (11,0); read until 0 | `OFF` at the read of 0 |
| `OFF` while booting | kept; sent as soon as the TV takes it (last command wins) | `OFF` at the read |
| `SET_INPUT` during boot | held until `power_mode` 1 plus the dealer's input delay, then applied and read | `INPUT_CHANGED` at the read |
| Outside change (VIZIO remote, CEC, auto power-off) | the driver's rows, variables and events change; the room is never driven | `ON`/`OFF` to the proxy, which the room ignores (§4) |
| Director start or driver update | read the state, send nothing to the TV | as read |

### 9.4 Delays dealers expect

Composer's own power-management options (toggle or discrete, delays, power
feedback, video sense) are written for IR-type devices (C4-POWER, as AW-GL
records it). The XML elements `<power_management_method>`,
`<power_command_delay>`, `<power_delay>` and `<power_command_needed>` exist
but their descriptions stop mid-sentence, and the sample in them, from a TV
driver, sets `DiscreteCodes` and zero delays (XML
`15_common_xml/_53-powermanagementmethod.md` to `_56-powercommandneeded.md`,
VERIFIED); nothing documents Director delaying a DriverWorks driver's
commands with them. Dealers therefore expect
the driver's own settings: a **Power On Delay (s)** (how long before `ON` is
reported after the TV wakes, for slow HDMI handshakes) and an **Input Switch
Delay (s)** (between power-on and the input write). EC4 Q13 proposes both;
the Power On Delay ships only if a check shows a held `ON` is safe (AWOL's
PTK1 question). In Eco mode `OFF` can only follow confirmed silence, as AWOL's
departure D1 does (T4, T21).

## 10. Navigators, remotes and the TV's own menus

### 10.1 What is documented

- The proxy's `name` attribute is the device's default name in Composer and
  on Navigators (FUND `19_driver_icon_management/_1-DRIVERICONMANAGEMENT.md`;
  XML `15_common_xml/_32-proxy.md`).
- A room in "In Navigation" mode forwards a fixed set of navigation commands
  (`UP`, `DOWN`, `LEFT`, `RIGHT`, `PAGE_UP`, `PAGE_DOWN`, `CANCEL`, `GUIDE`,
  `ENTER`, `BACK` and the `START_`/`STOP_` forms) to its on-screen device;
  otherwise the room sends commands to the selected audio or video device
  (API `22_miscellaneous/_6-Exit_Navigation.md`, VERIFIED).
- Transports and the button bar (§5.3) and the Navigator icon set (§5.1).
- **Not documented:** which button of an SR260, a Halo or a Navigator
  sends which proxy command. The SDK has no remote map (searched for
  "SR260", "Halo" and "custom button" on 2026-12-05: no hit outside the
  intercom pages). The SR260's screen is text only; the Halo shows declared
  icons (REPORTED and VERIFIED in parts, AW-R12 §2).

### 10.2 Who receives a key

| Situation | Remote's d-pad, menu and transport keys go to | The TV receives |
|---|---|---|
| An external source on HDMI selected (Apple TV, a receiver's source) | that source's driver | only volume and mute, if it is the room's audio end point |
| A TV app selected through a minidriver, passthrough On | the minidriver, which forwards to the TV driver | `PASSTHROUGH` with the inner command (§3) |
| A TV app selected, passthrough Off | the TV device, now the room's selected device | the TV proxy's command names |
| Programming, a room's custom buttons, a Halo programmable button | whatever the dealer programmed | the driver's programming commands (§13.4) |
| The TV device's own page on a Navigator | unknown (AWOL's display had no d-pad there without transports, HOUSE) | check X2 |

So the TV's own menus (picture settings, its input list) are reachable from
a Control4 remote only when the TV is the selected device or through
programming. The driver should offer the TV-only functions (picture mode,
wide, captions, sleep timer, blank screen, input list) as programming
commands so a dealer can put them on Halo or keypad buttons, and decide with
X2 whether a button bar is worth freezing into the frame.

### 10.3 Key map

The TV side is R01 §4's table; the Control4 side is §3's. Unverified VIZIO
codes (`EXIT`, `GUIDE`, captions, next/previous, stop) are walked on the TV
before they ship (R01 §13); (4,17) is never sent. The commercial drivers let
the dealer remap a few buttons (Solidified: Home, Menu, Guide and Info to
Home, Back, Menu, Guide, Info or nothing; R03 §2.1): a small remap table in
properties is cheap and frame-free (properties may change in updates).

## 11. The TV's address: discovery, where it lives, following

The owner decided on 2026-12-05 that the driver discovers the TV's IP by
itself and follows it when it changes. The E65 answers mDNS for
`_viziocast._tcp` and not SSDP (LIVE, R01 §9.2; ECT F17).

### 11.1 What DriverWorks offers

| Need | Documented call | Since | Source (VERIFIED) |
|---|---|---|---|
| A device that announces itself to Composer | SDDP: implemented by the device under Snap One's licensed SDK; required for certification of IP drivers. VIZIO has none (R03 §2.4) | — | SDK `sddp/README.md`, `driver_certification/` (as AW-GL A88 read them) |
| Discovery info Director holds | `C4:GetDiscoveryInfo(binding)`: fields for SDDP, DDDP and UPnP only, no mDNS | 2.10.0 | API `32_serial_network_device/_8-GetDiscoveryInfo.md` |
| Instructions in Composer's identify dialog | `<identify_text>`, `<identify_image>` in `<config>` | — | FUND `6_Understanding .c4z Drivers/_2-IDENTIFYINGC4ZDRIVER.md` |
| A UDP socket for a query | `C4:CreateNetworkConnection(id, address)` (dynamic, ids 6000 to 6999), `C4:NetConnect(id, port, "UDP")` (the type may be TCP, UDP or MULTICAST), `C4:SendToNetwork`, `ReceivedFromNetwork(binding, port, data, from)` (`from` only from 4.0.0), `C4:NetDisconnect`; none in `OnDriverInit` | 1.6.0 | API `32_serial_network_device/_1-CreateNetworkConnection.md`, `_23-NetConnect.md`, `_20-SendToNetwork.md`, `_15-ReceivedFromNetwork.md`, `_24-NetDisconnect.md` |
| An mDNS or DNS-SD client | **none**: the query and the parser are the driver's own code | — | (no page) |
| HTTPS to the TV | `C4:url()` objects: `Get`, `Put`, `SetOption(s)`, `OnDone`; they take a URL, not a binding | 2.10.5 | API `35_url/_0-Header.md`, `_12-SetOption.md` |
| TLS options | `ssl_verify_peer`, `ssl_verify_host` (both on by default), `ssl_cacerts`, `ssl_cabundle`, client certificates; one request at a time per host by default (`C4:urlSetOption("max_host_connections", n)`, 1 to 5) | 2.10.5; 2.8.1 | API `35_url/_12-SetOption.md`; API `37_web_service/_11-urlSetOption.md` |
| Move a binding to a new address | `C4:SetBindingAddress(id, ip)`: for static (XML) and dynamic connections; the page recommends `NetConnect` after it; not in `OnDriverInit` | 2.8.0 | API `32_serial_network_device/_16-SetBindingAddress.md` |
| Learn the dealer addressed or cleared it | `OnNetworkBindingChanged(id, bIsBound)` | 1.6.0 | API `32_serial_network_device/_28-OnNetworkBindingChanged.md` |
| Read it | `C4:GetBindingAddress(id)`: an address or hostname; not in `OnDriverInit` | 1.6.0 | API `32_serial_network_device/_2-GetBindingAddress.md` |
| Show it green in Network Tools | `C4:SetBindingStatus(id, "online"/"offline")`; a connection not held open otherwise shows offline | 2.10.0 | API `32_serial_network_device/_17-SetBindingStatus.md` |
| The device's MAC | `C4:GetDeviceMAC(id)`: an ARP lookup through a binding; nil when the device sleeps | 2.10.0 | API `32_serial_network_device/_7-GetDeviceMAC.md` |
| A property the driver writes | `C4:UpdateProperty` (does not call `OnPropertyChanged`), `C4:SetPropertyAttribs(name, 1)` hides a row | 1.6.0 | API `24_properties/_5-UpdateProperty.md`, `_4-SetPropertyAttribs.md`, `_3-OnPropertyChanged.md` |
| Secrets | `C4:PersistSetValue(name, value, encrypted)` | 2.10.0 | API `26.5_persistence/_4-PersistSetValue.md` |

### 11.2 mDNS on this controller

No document covers it, but the owner's drivers run it on OS 3.4.x:

- **Hue** (HOUSE, `hue_bridge/bridge/discovery.lua` and `common/mdns.lua`,
  dev build 447, OS 3.4.2 with Director 3.4.3, 2026-11-05): a legacy unicast
  DNS-SD query (RFC 6762 §6.7) from the driver's own port, on a dynamic UDP
  connection to 224.0.0.251:5353 (`CreateNetworkConnection(6008,
  "224.0.0.251")`, `NetConnect(6008, 5353, "UDP")`), was online 4 ms after
  the connect and answered 1 ms after the query, with PTR, SRV, TXT and A
  records. `MULTICAST` gave the same answer. On 3.x `ReceivedFromNetwork`
  does not name the sender, so the address is the A record's. Port 5353 is
  Director's own (`C4:PortInUse(5353)` true), so a query cannot be sent from
  it. The binding id is one fixed id, connected per search window and never
  cleared with `SetBindingAddress(id, "")`, because a cleared and re-created
  dynamic id misbehaved on this controller.
- **Apple TV companion** (`atv/transport.lua`): the same pattern on binding
  6353, with its own parser, and an `Address` property left empty when the
  driver finds the box by itself.
- **Snap One's SSDP module** uses the same create-and-connect-UDP pattern for
  239.255.255.250:1900 (COMMON `module/ssdp.lua`, read for the pattern).
- **The E65** answered such a one-shot query sent from an ephemeral port on
  the VM (LIVE, R01 §9.2, the coordinator's query of 2026-12-05): instance =
  the cast name, SRV port 7345, A record, TTL 10 s, and TXT keys `mdl`,
  `fver`, `did` (the device id), `eth` and `wifi` (the two MACs), `pwr`. That
  the TV answers the same query from the controller is EC4 K2 (ASSUMED until
  then, likely).

### 11.3 Where the address lives: the three shapes in the owner's projects

| Shape | Who uses it | For | Against |
|---|---|---|---|
| **A static network connection** (6001, type 4, class `TCP`, every port flag False), addressed on Connections ▸ Network | AWOL (AW-XML, AW-AF AF1) | the place dealers look (C4-NETTAB); `GetDeviceMAC` and Network Tools have a binding; `SetBindingAddress` can move it | frozen for ever once shipped (FUND 14/_2); a driver's own write to a static binding has **not been measured** on this controller: whether it shows on the Network page, survives a restart or an update, and whether `OnNetworkBindingChanged` fires for it are AWOL's open K3, and AWOL's follow ships switched off until K3 runs (AW-AF F1, F3, AF24; AW-ST); the page recommends `NetConnect` after the write, which would open a Director connection the driver does not use (AWOL departure AF-D1) |
| **A driver property** ("Bridge IP Address", "Address") the driver writes when it finds or follows the device | Hue bridge, Apple TV companion (HUE `driver.xml`, ATV `driver.xml`) | measured on this controller: the driver owns the value, writes it with `UpdateProperty`, and the dealer types over it; nothing to freeze, since properties may be added and removed in updates (FUND 14/_2); the TV needs no binding: `C4:url` takes a URL, mDNS gives the MACs | not where a dealer looks first for an address; no Network Tools row |
| **Both** | — | — | two addresses drift apart; forbidden (EC4 N2) |

For the Hue bridge, the property is the address the dealer sees, and a
**dynamic** connection (6001) that the stream re-creates at every start is
moved with `SetBindingAddress` within a run (HUE `netstream.lua`): the
measured use of that call on this controller is on a dynamic binding the
driver re-creates, not on a static one.

### 11.4 What AWOL concluded, and what changes for this TV

AWOL's address contract (AW-AF, 2026-12-03) keeps the Network page as the one
place (AF1); the dealer's typed address always wins and is found by
comparing the binding with the last value the driver saw or wrote, never by
trusting the callback (AF2); a follow needs the stored MAC and is confirmed
after the write by ARP through the binding (AF6, AF7); every write goes
through one function with a read-back (AF8); writes are reconciled at every
late init because no document says they survive (AF9); automatic adoption
and following act only on controller software where K3 was measured (AF24);
and it forbids taking an address from mDNS (AF22), because the projector has
none and its identity is a PJLink search plus ARP.

For the VIZIO TV the identity is better and cheaper:

1. **The announcement carries the identity.** mDNS TXT gives the MACs and
   the device id; the unauthenticated `deviceinfo` read at the candidate
   gives the serial, model and device id (R01 §0, §9.1). Neither needs ARP
   or a binding.
2. **The token proves the pairing.** A keyed read answers only on the TV
   that issued the token (`REQUIRES_PAIRING`, HTTP 403, elsewhere; R01
   §1.3). But the `AUTH` header is a bearer secret, and TLS cannot
   authenticate the TV (its certificate names the platform, not the set, and
   its issuer is never sent; R01 §1.2). So **the token is never sent to an
   address until the unauthenticated identity read there matches the paired
   TV** (ECT §1; T96).
3. **Nothing needs a Director connection.** Every request is a `C4:url`
   transfer; the MACs come from mDNS; so a static binding would exist only
   to show the address on the Network page.

**Recommendation (Q16, now with the owner's decision):** the property shape
for v1. One writable `TV Address` property, empty by default ("found
automatically"); the driver writes the address it adopts or follows, with a
read-only row saying how it was found and when it last moved; a typed
address is the dealer's and stays "pending" until the paired TV answers
there (EC4 N1, N3; ECT A13). A static network connection can still be added
in any later update if a measured K3 shows driver writes to it are safe and
the owner wants the Network page; added later it costs nothing, shipped now
it can never be removed. If the owner prefers the Network page anyway, the
design must wait for K3 on 3.4.3 (EC4 §12), as AWOL's follow does.

### 11.5 Following

The follow logic belongs to ECT §1 and the v1 contract. The Control4-side
rules from this note: searches from `OnDriverLateInit` on (none of the calls
may run in `OnDriverInit`, API `22_miscellaneous/_25.2-SafeUsageTable.md`);
one fixed dynamic binding for mDNS, never cleared (HOUSE, Hue); a slow ladder
of searches while the TV is missing, and none on a fast timer (Director
skips timers when busy, API `34_timer/_1-SetTimer.md`); addresses limited to
private ranges, as the Hue driver's security review settled (HUE
`common/mdns.lua`); Last Action names the old and new address; the dealer's
next edit wins.

## 12. OS 3.x against 4.x, and the minimum OS

### 12.1 What the driver needs, with the version that introduced it

| Calls or features | Since | Source |
|---|---|---|
| `ReceivedFromProxy`, `SendToProxy`, `ExecuteCommand`, `CreateNetworkConnection`, `NetConnect` (UDP), `SendToNetwork`, `ReceivedFromNetwork`, `GetBindingAddress`, `OnNetworkBindingChanged`, `UpdateProperty`, `SetPropertyAttribs`, `AddVariable` | 1.6.0 | API `25_proxy/_5`, `_6`; `5_director_command/_1`; `32_serial_network_device/_1`, `_23`, `_20`, `_15`, `_2`, `_28`; `24_properties/_5`, `_4`; `36_variable/_1-AddVariable.md` |
| `OnDriverLateInit` (its init-type argument 3.2.0) | 2.5.0 | API `22_miscellaneous/_25.1-OnDriverLateInit.md` |
| `SetBindingAddress` | 2.8.0 | API `32_serial_network_device/_16` |
| `urlSetOption` | 2.8.1 | API `37_web_service/_11-urlSetOption.md` |
| `SendWOL`, `GetDeviceMAC`, `SetBindingStatus`, `GetDiscoveryInfo`, `PersistSetValue` | 2.10.0 | API `32_serial_network_device/_22`, `_7`, `_17`, `_8`; `26.5_persistence/_4` |
| `C4:url()` objects with SSL options | 2.10.5 | API `35_url/_0-Header.md` |
| Dynamic transports | 3.2.3 | DTC `_1-INTRO.md` |
| `sort_order` for events and actions, DYNAMIC_LIST parameters | 3.3.0 | AW-GL A83 (FUND `9_commands/_1-COMMANDS.md`; XML `30_actions/_45-sortorder.md`) |
| `PREV_DEV_LIST` (not used) | 3.4.2 | NEW `_7-WHATSNEWIN342.md` |
| `from` in `ReceivedFromNetwork` (optional: a second candidate address) | 4.0.0 | API `32_serial_network_device/_15` |
| Dynamic commands and conditionals, `GetRoomID` (not used: input and app lists stay static) | 4.1.0 | FUND `3_what's_new/_5-WhatsNewin400.md`; API `3_whats_new/_6-WhatsNewin410.md` |

**Recommendation: `<minimum_os_version>3.3.0</minimum_os_version>`**, the
floor of the owner's Hue and AWOL drivers (AW-XML), and the same as the paid
Solidified driver's (R03 matrix). The element is documented as the gate for
automatic updates from Control4's database (FUND
`14_updating_released_drivers/_1-UPDATINGRELEASEDDRIVERS.md`); what it does
for a manually installed driver is undocumented, so the driver also checks
the version at run time (AW-GL A83).

### 12.2 What OS 4.x changes for this driver

From API `3_whats_new/_7-WhatsNewin400.md`, `_6-WhatsNewin410.md`,
`_5-WhatsNewin420.md` (VERIFIED):

- OpenSSL 3.0: low-level ciphers removed from `C4:Encrypt` (not used). Its
  effect on `C4:url` against the TV's TLS 1.2 with an RSA 2048 leaf and
  verification off is ASSUMED none; EC4 K1 covers 3.4.3 only, and an OS 4
  controller is not available (open).
- UDP: `ReceivedFromNetwork` gains `from`, `SendBroadcast` a source port,
  `ServerSend` an address, as part of retiring LuaSocket. The driver uses no
  LuaSocket.
- `GetText` deprecated; MQTT client added; `GetTime` gains units (none
  needed).
- 4.1: dynamic commands and conditionals, `GetRoomID`; 4.2:
  `GetDriverConfigInfoById`.
- Icons: Snap One asks OS 4 (X4) device icons for one 1024 px SVG on a solid
  background (SDK `icon_templates/OS4/README.md`, as AW-GL A58 records it);
  no XML names it.
- The proxy guide's what's-new pages end at 3.4.2 and say nothing about
  display routing on 4.x, so routing is ASSUMED unchanged (AW-R05 §6).

## 13. Composer properties, actions and programming: best practice

### 13.1 Properties

- Information rows read-only; editable rows carry a tooltip (XML
  `20_properties/_25-readonly.md`, `_30-tooltip.md`; FUND
  `15_composerpro_interface_into_the_sdk/_1-PROPERTIES.md`).
- The driver's own `UpdateProperty` does not call `OnPropertyChanged`;
  `SetPropertyAttribs` hides a row (API `24_properties/_3`, `_4`, `_5`).
- Composer cuts values at about 40 characters in a 1280 px window (HOUSE,
  AWOL beta 4, H4): status texts short, details in the log and the
  Documentation tab.
- The set proposed, after the owner's other drivers and R03 must-beat 18:
  Driver Version · Debug Mode (Off/On, turning itself off after hours, as
  Snap One's library does, COMMON `global/msp.lua`, pattern only) · Status ·
  Online · Last Action · Power State · Power Mode (Quick Start or Eco, with a
  warning) · Current Input · Volume · TV (model, firmware, API version) · TV
  Address · Found By · MAC Addresses · Port · Pairing · Inputs (with the TV's
  names and the bound sources) · writable: TV Address, Pairing PIN (or an
  action parameter, EC4 K5), Power On Delay (s), Input Switch Delay (s),
  button remaps.
- A PASSWORD property shows asterisks but is readable by anyone who can
  print the properties (FUND `15_composerpro_interface_into_the_sdk/_1-PROPERTIES.md`);
  the token lives in the encrypted store only (EC4 Q8; API
  `26.5_persistence/_4-PersistSetValue.md`).

### 13.2 Actions

Actions are for set-up, not daily use; if any action has a `sort_order`, all
need one, each unique (FUND `15_composerpro_interface_into_the_sdk/_6-ACTIONS.md`;
XML `30_actions/_45-sortorder.md`). Proposed: Find TV · Pair TV (start, shows
the PIN on the TV) · Enter PIN · Cancel Pairing · Forget Pairing · Use Quick
Start Mode (one write, read back; ECT Q2) · Refresh · Test Connection ·
Diagnostics (a report without private data, R03 must-beat 19).

### 13.3 Events, variables, conditionals

- Events declared in XML with fixed ids from 0, a description with `NAME`,
  `sort_order` (3.3.0), fired with `C4:FireEvent` or `FireEventByID`, never in
  `OnDriverInit` (XML `40_events_xml/_15-id.md`, `_25-description.md`,
  `_30-sortorder.md`; API `7_event/_3-FireEvent.md`, `_4-FireEventByID.md`).
- Variables added in `OnDriverInit` in a fixed order (ids are handed out in
  order); BOOL values "1" and "0" (API `36_variable/_1-AddVariable.md`,
  `_7-SetVariable.md`).
- Conditionals: ids from 0, `TestCondition` returning a boolean; static lists
  (dynamic ones need 4.1) (FUND `10_conditionals/_1-OVERVIEW.md`,
  `_4-USINGTHETESTCONDITIONFUNCTION.md`).
- Proposed events: Powered On · Powered Off · Turned On Outside Control4 ·
  Turned Off Outside Control4 · Input Changed · Input Changed Outside Control4
  · App Changed · Volume Changed · Mute Changed · Went Offline · Came Online ·
  Pairing Lost · Power-On Failed. Variables for power, input, app, volume,
  mute, online. Conditionals: Is On, Current Input (LIST), Current App
  (STRING), Is Muted, Online. None of the competitors documents any (R03
  must-beat 17).
- Never removed, renumbered, renamed or retyped after release (FUND
  `14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md`).

### 13.4 Programming commands

Stable names and parameters; descriptions with `NAME` and `PARAM1`; LIST and
RANGED_INTEGER parameters; `sort_order` on all or none (FUND
`9_commands/_1-COMMANDS.md`; XML `35_commands_xml/_20-description.md`,
`_40-type.md`). Proposed: Launch App (LIST, static catalogue plus custom ids)
· Set Picture Mode (LIST from the TV's own option list, R01 §8) · Blank
Screen On/Off (picture off, sound on) · Set Volume (RANGED_INTEGER 0–100) ·
Send Key (LIST) · Select Input (LIST; noted as bypassing Control4's pathing,
as BP `_1` warns) · Sleep Timer. Values written to the TV only from its own
option lists, since an invalid write may harm the set (R03 C24).

### 13.5 Lifecycle

Two-step initialisation (variables in `OnDriverInit`; timers, network,
`SendToProxy`, `UpdateProperty` and events from `OnDriverLateInit`), the init
type, clean-up in `OnDriverDestroyed`, settings persisted and runtime state
not (FUND `28_api_specific_info/_2-DRIVERINIT.md`,
`_3-DRIVERINIANDDESTRUCT.md`; API `22_miscellaneous/_25.2-SafeUsageTable.md`,
`_24-OnDriverDestroyed.md`; FUND `24_persisting_driver_data/_1-PERSISTINGDRIVERDATA.md`).
Update in place only; deleting and re-adding loses the bindings, the
programming and the pairing (FUND 14/_2; EC4 short answer 2). Never
`<replaces>`, which silently removes the named driver from the project (XML
`15_common_xml/_33.5-replaces.md`).

## 14. Checks before the frame freezes

The siblings' checks cover most of this: EC4 K1 (TLS from the controller),
K2 (mDNS from the controller), K3 (a driver's address write), K4 (what a `tv`
end point receives), K5, K8 (slider cadence), K9 (volume holds), K12 (the
audio frame with a receiver); ECT V1 to V19 on the TV. This note adds:

| # | Question | How | Rows |
|---|---|---|---|
| X1 | What programming events, conditionals and commands does the `tv` proxy itself show for a device with this frame? | probe package (its own file and name) in a scratch room; the Windows session reads Composer's programming view | T65, T66, T67 |
| X2 | Does the `tv` proxy honour `<transports>`: does a Navigator and a Halo show a d-pad and a button bar for the TV, and does a button bar `PROXY` command with a non-standard name reach `ReceivedFromProxy`? | two probe variants (with and without `<transports>`), log every command with ms while the Windows session presses each button | T36 |
| X3 | Which commands does an SR260, a Halo and a Navigator send to a `tv` device that is the selected device (through a probe mini-app input with passthrough Off), including holds | log `ReceivedFromProxy` names and parameters | T10, T11 |
| X4 | Mute on the E65: do `MUTE_ON`/`MUTE_OFF` land discretely through `/audio/volume/mute` and through keys (5,3)/(5,2)? | with ECT V9, on the VM's pairing | T31 |
| X5 | Do `HDMI`-class audio inputs 3000–3003 bind to a source's HDMI output and carry its audio to the TV's speakers in a room (AWOL K13) | the probe as a scratch room's end point with a generic source | T41 |

## 15. Decisions for the owner

Numbering continues after the siblings' Q1 to Q16; each becomes an issue
labelled `question`. Three earlier questions are sharpened here: **Q11** (the
audio frame: §5, §6; recommended as EC4 says, `has_audio` with discrete
volume and mute), **Q15** (the slider rate: measure, §8) and **Q16** (the
address shape: now the property, §11.4).

- **Q17 (§2.2).** One proxy, `tv`, for ever, with no `media_player` proxy for
  the TV's apps. Recommended: yes.
- **Q18 (§7.5).** Apps as Control4 sources: in v1 (mini-app inputs and a
  VIZIO device-type key, or the project's own app source driver), or a later
  release with app launch only by programming and actions in v1?
  Recommended: later; v1 launches apps by command.
- **Q19 (§6.1).** Audio outputs: declare Optical (4000), HDMI ARC (4001,
  usable only with the TV's CEC on) and Analog (4002) now, since the count
  is frozen? Recommended: all three, with the ARC caveat in the manual.
- **Q20 (§5.3).** Freeze `<transports>` (d-pad and the app transports) into
  the frame if X2 shows the `tv` proxy honours them? Recommended: yes if X2
  passes; otherwise none, and the TV-only functions as programming commands.
- **Q21 (§9.4).** Eco mode: no IR in v1 (the driver detects Eco, says so and
  offers Use Quick Start Mode), with an IR binding addable later at no frame
  cost? Recommended: yes.
- **Q22 (§3).** Tone (bass, treble, balance) through the proxy capabilities,
  or only as programming commands from the TV's own option lists?
  Recommended: commands only; no tone capability in the frame.
- **Q23 (§3).** Map `NUMBER_0` to `NUMBER_9` to ASCII digits (useful in app
  search and PIN fields on a tuner-less TV)? Recommended: yes.

## Sources

Local SDK pages are cited inline by path under the short names of §1, all
read on 2026-12-05. Web: Control4's dealer help on room connection types
(C4-ROOM), fetched 2026-12-05. Sibling projects' documents and code are cited
by path; their HOUSE facts are theirs, with the dates they record.
