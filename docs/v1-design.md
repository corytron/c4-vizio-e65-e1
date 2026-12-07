# v1: the contract (#2)

Status: contract, 2026-12-05, issue #2, branch `feature/v1-2`. This is the one text the second build wave works from. It rests on [`research/01-smartcast-api.md`](research/01-smartcast-api.md) (R01), [`research/02-control4-tv-proxy.md`](research/02-control4-tv-proxy.md) (R02), [`research/03-commercial-drivers.md`](research/03-commercial-drivers.md) (R03), [`edge-cases-tv.md`](edge-cases-tv.md) (ET), [`edge-cases-control4.md`](edge-cases-control4.md) (EC4), [`c4-av-guidelines.md`](c4-av-guidelines.md) (T1 to T104) and [`smartcast-client-design.md`](smartcast-client-design.md) (the first wave's modules). Where this file differs from them, this file wins.

**The goal** (owner, 2026-12-05): the best VIZIO E65-E1 driver ever made, fully compliant with Control4's TV best practices, exposing every function and remote option the TV's local HTTPS API offers, free and open source.

## 1. Decisions

The owner was away while this was written ("don't ask me to do anything"). Each decision below was **made by the coordinator, without asking**. Each follows the owner's earlier decisions on his AWOL, Apple TV and Hue drivers, and the research's recommendation. All 21 were posted together in issue #7, and **the owner signed off every one on 2026-12-06** (D10 and D17 as amended by the hardware rounds). "Q" numbers are ET's and EC4's.

| # | Decision | Basis |
| --- | --- | --- |
| D1 | **Proxy `tv`, the only proxy, for ever** (Q17), on binding 5001. Apps are launched by command in v1; apps as Control4 sources come in a later release (Q18). | R02 §2; T-rows 3.1 |
| D2 | **The address lives in a driver property `TV Address`**, filled by discovery, followed by identity, and always writable by the dealer (Q16). No static network connection. | R02 §11.3–11.4: the Hue and Apple TV shape works on this controller; AWOL's K3 (whether a driver's write to a Network-page binding sticks) is unmeasured; a static connection can be added later but never removed |
| D3 | **Discover and follow** (owner, 2026-12-05). The automatic, offered and forbidden cases are ET §1's, as implemented by `vz.identity.decide`. The adopt-the-one-unclaimed-TV rule holds even with two devices of this driver in the project, because pairing would reveal a wrong adoption: the PIN would appear on the wrong screen (Q7). | ET §1 |
| D4 | **The token lives in the encrypted persisted store only** (`C4:PersistSetValue(key, value, true)`), never in a property and never logged (Q8, T96). It is sent only to an address whose unauthenticated identity read matches the paired serial and DIID. | EC4 §2.1; T96 |
| D5 | **Pairing only on a click.** Actions: `Pair TV` (starts it; the PIN appears on the TV), `Enter PIN` (an action parameter, never a property, because property values land in project backups), `Cancel Pairing`, `Forget Pairing`. One `/pairing/cancel` is sent on driver destroy only when this driver left an attempt open (Q14). | T98; EC4 §5 |
| D6 | **Polling cadences** (Q1): on 10 s; standby 30 s; unreachable 60 s; 1 s for 15 s after any command. Reason: the TV has no push channel (R01 §9.3); these are the slowest rates that keep Navigator truthful within one poll of an outside change. | ET; owner's "minimize polling" rule |
| D7 | **Power-on**: the power key (11,1) after a fresh `power_mode` read; if the API is silent and a MAC is known, a bounded Wake-on-LAN burst (`C4:SendWOL` to the wired and Wi-Fi MACs: 3 packets 1 s apart, once per `ON`, never on a timer), then the key once the API answers (Q4). If the TV is still off at the deadline (20 s), no `ON` notification is sent; Status says why and the event `Power-On Failed` fires (T101). | R02 §9.3; ET §3 |
| D8 | **Use Quick Start Mode**: offered as a one-click action that writes the TV's power-mode setting and reads it back; never automatic, because it raises standby power (Q2). Power Mode is shown as a property, with a warning while in Eco. | ET Q2; T102 |
| D9 | **Power-on input "last used"**: an action `Use Last Input At Power On`, offered only if the hardware walk finds the setting (Q3); never automatic. | ET Q3 |
| D10 | **Restart TV**: a programming command and an action, only where the TV offers it: a fixed path (`system/soft_power_cycle`, `admin_and_privacy/soft_power_cycle`, `support/restart_tv`), else the one action in the System, Admin & Privacy or Support menu named exactly "Reboot TV", "Restart TV", "Reboot", "Restart" or "Soft Power Cycle" and free of reset/factory/clear/update/delete/erase (the E65-E1 lists "Reboot TV" first in System, hardware 2026-12-06) (Q5). | ET Q5 |
| D11 | **TLS**: certificate and hostname verification off for the TV's address only. This is a written departure (T95): the TV's certificate chains to a private VIZIO CA the TV never sends. Identity comes from the serial and DIID read instead (Q6). | R01 §1.2 |
| D12 | **Resume an `ON` that a driver update interrupted** (Q9: yes, as on AWOL). **Ignore an `ON` in the first 30 s after a controller start while the TV is off** (Q10: yes, as on AWOL). | AWOL decisions of 2026-12-03 |
| D13 | **Audio** (Q11): the TV declares volume and mute in its room frame, plus three audio outputs: optical 4000 (first, as the TV events need), HDMI ARC 4001, analog 4002 (Q19). No CEC is ever used by the driver (owner's no-CEC rule). ARC is documented as the TV's own setting. | R02 §6, §8 |
| D14 | **Holds** (Q12): volume holds repeat one step per answered request, capped at 50 steps or 15 s; navigation `START_*` repeats every 400 ms, capped at 10 s; a `STOP_*` or the cap ends it. | ET; EC4 |
| D15 | **Dealer delays** (Q13): `Input Switch Delay (s)` (0–10, default 2) ships. `Power On Delay (s)` (0–30, default 0) ships, delaying only the `ON` notification after the TV reports on, as AWOL's owner asked. | R02 §9.4; AWOL 2026-12-03 |
| D16 | **Volume slider** (Q15): Control4's default throttle; `throttled_vol_ms_rate` left out until a measurement says otherwise. Coalescing in `vz.queue` absorbs slider spam. | R02 §5 |
| D17 | **`<transports>`** (Q20): not declared. Tried on 2026-12-06 (#24): on the owner's phone the Control4 app draws no driver button bar and drops its own top row whenever `<transports>` is declared (with or without a button bar, after Refresh Navigators too), so it stays out. Instead the standard remote's buttons are mapped: Guide opens SmartCast Home, Input (TV_VIDEO, PULSE_INPUT) the input picker. | R02 §5.3 |
| D18 | **No IR binding in v1** (Q21). Never IR as the primary method (owner's rule for AWOL). | R02 §6 |
| D19 | **Tone** (Q22): bass, treble and balance, only as programming commands, if the walk finds them. **Number keys** (Q23) are sent as ASCII digits. | R02 §3 |
| D20 | **Minimum OS 3.3.0** (R02 §12): everything needed is 2.10.5 or older, except `sort_order` (3.3.0). | R02 §12 |
| D21 | **Never send** key (4,17) (store demo mode) or the power toggle (11,2); never call `/pairing/*` without a click. | R01 §4; ET |

**Reconciled 2026-12-05 (§3, `TV Address`):** §3's row first said only "empty = discover". As built (`vz/address.lua`, and the Documentation tab written by W5), an empty address means discover only on a device that never had one; clearing the address after the device had one stops every search, adoption and follow (ET A14; as on AWOL, clearing is the stop switch), and Find TV then Use This Address, or a typed address, starts it again. The row now says so.

## 2. The frame (`driver.xml`, coordinator)

- `<proxies>`: `tv`, binding 5001, `proxybindingid` 5001, name "VIZIO E65-E1". `<capabilities>` per R02 §5.1: `can_switch` (discrete input), `has_discrete_input_select` True, `has_audio` True, `has_discrete_volume_control` True, `has_volume_control` True, `has_discrete_mute_control` True, `has_toggle_mute_control` True, `has_channels` False, `has_tuner` False, `requires_channel_after_input` False, the icon set (`navigator_display_option`).
- Connections (R02 §6.1): 5001 `TV`; video in 1000–1003 HDMI 1–4 (`HDMI`), 1004 Component (`COMPONENT`, `COMPOSITE`); audio in 3004 Component audio (`STEREO`) only: an HDMI input carries its sound with the picture, as in Snap One's sample TV driver, so there are no HDMI audio inputs (owner, 2026-12-06); audio out 4000 Optical (`DIGITAL_OPTICAL`, first), 4001 HDMI ARC (`HDMI`), 4002 Analog (`STEREO`); 7000 room (`VIDEO_SELECTION`, `AUDIO_SELECTION`, `AUDIO_VOLUME`).
- Input map (fixed, in `vz/inputs.lua`): 1000 → `hdmi1`, 1001 → `hdmi2`, 1002 → `hdmi3`, 1003 → `hdmi4`, 1004/3004 → `comp`. A TV that reports other CNAMEs (a 3-HDMI model) has the missing ones refused with a trace.
- Minimum OS 3.3.0; `<driver>` creator "corytron (community)"; manufacturer VIZIO; model "E65-E1"; control `lua_gen`; no `<replaces>`.

## 3. Properties (exact names; rows in this order)

| Property | Type | Owner module | Notes |
| --- | --- | --- | --- |
| Driver Version | read-only | scaffold | `<build>` / `<build>-dev` |
| Status | read-only | `vz.rows` | ≤ 40 chars, says what to do ("Paired, on", "Not paired: run Pair TV", "No answer: Eco mode? See Documentation") |
| Last Action | read-only | `vz.rows` | ≤ 40 chars |
| Power State | read-only | `vz.rows` | On / Standby / Unknown |
| Power Mode | read-only | `vz.rows` | Quick Start / Eco (power-on over the network impossible) / Unknown |
| Current Input | read-only | `vz.rows` | "HDMI 2 (Apple TV)" |
| Current App | read-only | `vz.rows` | friendly name or "Unknown app (namespace/id)" |
| Volume | read-only | `vz.rows` | "35, muted" |
| TV | read-only | `vz.rows` | "E65-E1, firmware 11.0, API 2.3" |
| Pairing | read-only | `vz.rows` | Paired / Not paired / PIN on screen, run Enter PIN / Pairing lost |
| TV Address | string, writable | `vz.address` | empty on a device that never had an address = discover; cleared after it had one = stopped (ET A14; as on AWOL, clearing is the stop switch), until Find TV then Use This Address, or a typed address, starts it again; typed = the dealer's address (wins) |
| Found By | read-only | `vz.address` | "mDNS", "typed", "search of 10.0.2.x", "followed from 10.0.2.161" |
| Find And Follow Address | list On/Off, default On | `vz.address` | Off stops discovery and following |
| TV Identity | read-only | `vz.address` | model and serial's last 4 only, e.g. "E65-E1 …000A" |
| MAC Addresses | read-only | `vz.address` | wired, Wi-Fi |
| Inputs | read-only | `vz.rows` | "HDMI 1: Apple TV (TV: BLU-RAY); HDMI 2: …" with the bound source (`C4:GetBoundProviderDevice`, not in init) |
| Input Switch Delay (s) | ranged 0–10, default 2 | `vz.power` | |
| Power On Delay (s) | ranged 0–30, default 0 | `vz.power` | |
| Debug Mode | list Off/On | scaffold | turns itself off after 4 hours |

## 4. Actions (all with `sort_order`)

Find TV · Pair TV · Enter PIN (parameter `PIN`, 4 digits) · Cancel Pairing · Forget Pairing · Use This Address (parameter: the candidate address from Find TV's list) · Use Quick Start Mode · Use Last Input At Power On (if found) · Restart TV (if found) · Refresh · Test Connection · Diagnostics (a report in the log with no private data: serial last 4 only, no token, no MACs).

## 5. Programming

- **Events** (ids fixed from 0, never renumbered): 0 Powered On · 1 Powered Off · 2 Turned On Outside Control4 · 3 Turned Off Outside Control4 · 4 Input Changed · 5 Input Changed Outside Control4 · 6 App Changed · 7 Volume Changed · 8 Mute Changed · 9 Went Offline · 10 Came Online · 11 Pairing Lost · 12 Power-On Failed · 13 Address Changed.
- **Variables** (added in `OnDriverInit` in this order): POWER (BOOL), INPUT (STRING, CNAME), INPUT_NAME (STRING), APP (STRING), VOLUME (NUMBER), MUTE (BOOL), ONLINE (BOOL), POWER_MODE (STRING).
- **Conditionals** (ids from 0): 0 Is On · 1 Current Input (LIST of the five inputs) · 2 Current App (STRING) · 3 Is Muted · 4 Is Online.
- **Commands**: Launch App (LIST: the `vz.apps` catalogue) · Launch Custom App (NAME_SPACE, APP_ID, MESSAGE) · Send Key (LIST: every `vz.keys` name except the forbidden ones) · Type Text (STRING, sent as ASCII keys) · Set Volume (RANGED_INTEGER 0–100) · Set Picture Mode (LIST: the TV's own modes, refreshed from deviceinfo `SYSTEM_PICTURE_MODES`; written only with a value from that list) · Blank Screen On · Blank Screen Off · Sleep Timer (LIST from the TV's own options) · Select Input (LIST; noted as bypassing Control4's pathing) · Restart TV (if found) · Bass / Treble / Balance (if found).

## 6. Proxy behaviour (`vz.tvproxy`)

- **The union of R02 §3**, each mapped to the `vz.keys` name or client call there. Anything the TV cannot do is refused with a trace (debug log plus Last Action). Unknown names are logged at debug level. `PASSTHROUGH` is unwrapped.
- **Truth only** (R02 §4): `ON`, `OFF`, `INPUT_CHANGED` (`INPUT` = binding id), `VOLUME_LEVEL_CHANGED` (`LEVEL` and `OUTPUT`), `MUTE_CHANGED` (`MUTE` "True"/"False" and `OUTPUT`) are sent only from `vz.poller` changes and read-backs, never as an echo of a command. Outside changes also fire the "Outside Control4" events.
- `SET_INPUT` during power-on is held and applied after `power_mode` 1 plus `Input Switch Delay (s)`, last one wins. `SET_DEFAULT_INPUT` and `GET_DEFAULT_INPUT` are logged only. `SET_VOLUME_LEVEL` coalesces. `MUTE_*` uses `PUT /audio/volume/mute` where it exists, else the discrete keys, verified by read-back.
- `OFF` while booting is held and sent as soon as the TV takes it (last command wins).

## 7. Second build wave: owners (one writer per file)

| Agent | Files |
| --- | --- |
| W1 | `vz/tvproxy.lua`, `vz/inputs.lua`, `vz/holds.lua` + specs: proxy command handling, notifications, the input map, holds (D14) |
| W2 | `vz/power.lua` + spec: the power sequence (D7, D12, D15), held `SET_INPUT`/`OFF`, the 30 s start guard, resume after update, the Power-On Failed path |
| W3 | `vz/pairing.lua`, `vz/store.lua`, `vz/address.lua` + specs: the pairing flow (D5), the encrypted token store (D4), the address property and follow glue over P4's `vz.identity`/`vz.discovery` (D2, D3), identity before the token |
| W4 | `vz/rows.lua`, `vz/programming.lua`, `vz/actions.lua` + specs: properties §3 (except those owned elsewhere), events, variables, conditionals and commands §5, the actions §4 dispatching to the owners' APIs |
| W5 | `docs/documentation.md` (the Documentation tab's source; check how `tools/build.sh` finds it), `docs/composer-checklist.md`, `README.md`'s feature section: owner and dealer facing, with the Eco/Quick Start, ARC and pairing set-up explained |
| W6 | icons: `tools/icons/` and `src/vizio_e65_e1/www/icons/`, in the owner's crisp low-poly style |
| W7 | `tools/e2e_tv.sh`, `tests/e2e/` and the harness that runs the built driver's Lua against `tools/fakevizio.py` |
| coordinator | `driver.xml`, `driver.lua` (the wiring: `ReceivedFromProxy`, `ExecuteCommand`, `OnPropertyChanged`, `TestCondition`, `ReceivedFromNetwork`, init and destroy), `tools/build.sh`, `CLAUDE.md`, `CHANGELOG.md`, `docs/README.md`, `docs/status.md` |

Each module exposes `new(ctx)` with injected collaborators, and the coordinator wires them in `driver.lua`. Cross-module calls go only through the APIs that the first-wave modules report (their headers) and these:
- `power`: `on(reason)`, `off(reason)`, `held_input(binding)`, `state()`, `on_settled(fn)`;
- `tvproxy`: `received(cmd, params)`, `notify_from_poll(field, new, old, outside)`;
- `pairing`: `start()`, `enter_pin(pin)`, `cancel()`, `forget()`, `state()`;
- `address`: `current()` → `host, port` or nil, `find()`, `use(ip)`, `property_changed(name, value)`, `received(binding, port, data, from)`;
- `rows`: `set(name, text)`, `status(kind, detail)`, `last_action(text)`;
- `programming`: `fire(event_name)`, `set_var(name, value)`, `command(name, params)`, `test(condition_id, params)`.

## 8. Checks for the hardware session (when the owner is back)

R01 §13 is the ordered list. It covers pairing; `power_mode` against a lit panel; whether `/pairing/start` wakes the panel; power-on by key from standby; Wake-on-LAN; the key table conflicts; the menu walk for power mode, power-on input, sleep timer, blank screen, tone and restart; mDNS in standby; and slider rate. It adds R02 §14 (X1 to X5) in Composer through the Windows session. Their results are posted in issue #2 and fold back into this file.

## 9. Control4 guidelines

Added 2026-12-05, after the build: how v1 meets each row of [`c4-av-guidelines.md`](c4-av-guidelines.md) (T1 to T104), as the code stands, with the module or file that does it and the check (ET's V, EC4's K, R02's X, R01 §13, or a step of [`composer-checklist.md`](composer-checklist.md)) that still has to confirm it on hardware. "Departure D*n*" is the checklist's section 7 (D1 to D6, its own numbers); "v1 D*n*" is a decision of section 1 above. **Meets** = built as the row asks; **Designed, pending** = built, and a check may change it; **Partial** and **Gap** say what is missing; nothing here is verified on hardware yet. Module paths are under `src/vizio_e65_e1/` unless they start with `src/`, `tools/` or `docs/`. The checklist's own Status column moves to these values with its evidence, as its section 6 says.

| Row | How v1 meets it | Where | Waits on |
| --- | --- | --- | --- |
| T1 | **Meets**: `tv` on proxy binding 5001, the only proxy, for ever (v1 D1). | `driver.xml` | — |
| T2 | **Meets**: proxy commands through `ReceivedFromProxy`, programming commands and actions through `ExecuteCommand`, both through `src/common/dispatch.lua`; every request to the TV goes through the one queue of `vz.client`. | `driver.lua`, `vz/client.lua`, `vz/queue.lua` | — |
| T3 | **Meets**, with departure D4: `ON` and `OFF` by the discrete keys (11,1) and (11,0) after a fresh power read, Wake-on-LAN when the TV is silent (v1 D7). | `vz/power.lua`, `vz/tvproxy.lua` | K4, V6 |
| T4 | **Meets**, with departures D3 (silence as off in Eco mode) and D5 (`Power On Delay (s)`): `ON` and `OFF` go to the proxy from the TV's power state read back, never as an echo of the command. | `vz/power.lua`, `vz/tvproxy.lua` | V6 |
| T5 | **Meets**: boot progress on Status ("Turning the TV on") and in the power phase; Powered On fires when the TV reports on. | `vz/power.lua`, `vz/rows.lua` | V6 |
| T6 | **Meets**: a fixed table from 1000–1004 and 3004 to `hdmi1`–`hdmi4` and `comp`, Component's video and audio ids being one input; a CNAME the TV lacks is refused with a trace (§2). | `vz/inputs.lua`, `vz/tvproxy.lua` | — |
| T7 | **Meets**: `INPUT_CHANGED` with `INPUT` = the binding id once the read-back or the poll shows that input. | `vz/tvproxy.lua` | — |
| T8 | **Meets**: an input or an `OFF` that arrives while the TV starts is held and applied as soon as the TV takes it, the last one winning, within the 20 s power-on window (§6). | `vz/power.lua` | — |
| T9 | **Meets**: a command the TV cannot carry out changes nothing and claims nothing; it leaves a debug line and Last Action ("Not sent: …"). | `vz/tvproxy.lua` | — |
| T10 | **Meets**: every command name is accepted; unknown names are logged at debug level. | `vz/tvproxy.lua` | X3 |
| T11 | **Designed, pending**: a held arrow repeats a press every 400 ms until its `STOP_` or 10 s (v1 D14), which is how the checklist's section 7 reads T11 (no departure). | `vz/holds.lua`, `vz/tvproxy.lua` | X3 |
| T12 | **Meets**: ramps, steps, the level and discrete and toggle mute, each with the output's binding id; a volume ramp sends one step per answered request, at most 50 steps or 15 s (v1 D14). | `vz/tvproxy.lua`, `vz/holds.lua` | K9 |
| T13 | **Meets**: `VOLUME_LEVEL_CHANGED` (`LEVEL`, `OUTPUT`) and `MUTE_CHANGED` (`MUTE` "True"/"False", `OUTPUT`) only from the TV's answer, with the template's parameter names (§6). | `vz/tvproxy.lua` | — |
| T14 | **Meets**: discrete selection only; `PULSE_INPUT`, `TV_VIDEO` and `INPUT_TOGGLE` are refused with the reason in Last Action. | `vz/tvproxy.lua` | — |
| T15 | **Meets** as far as documented: `GET_DEFAULT_INPUT` and `SET_DEFAULT_INPUT` are logged only (§6). | `vz/tvproxy.lua` | — |
| T16 | **Meets**: `CONNECT_OUTPUT` and `DISCONNECT_OUTPUT` are logged; nothing is sent to the TV. | `vz/tvproxy.lua` | K4 |
| T17 | **Meets**: the TV has no tuner, so channel numbers, presets and tuning are refused with a reason; channel up, down and recall reach the TV as its own keys; tone and loudness are refused through the proxy and offered as programming commands only if the TV has them (v1 D19); their capabilities are False. | `vz/tvproxy.lua`, `vz/programming.lua`, `driver.xml` | R01 §13 (menu walk) |
| T18 | **Meets**: a change made outside Control4 moves only the driver's rows, variables and the "Outside Control4" events; the driver never picks a source or turns a room on or off. | `vz/power.lua`, `vz/tvproxy.lua`, `vz/programming.lua` | — |
| T19 | **Designed, pending**: an outside `ON` or `OFF` is sent to the proxy as the truth, for display; what Director and Navigator then show is the open question. | `vz/power.lua` | composer-checklist steps 37, 38 |
| T20 | **Meets**: `C4:SendToProxy` on 5001, with a table even when it is empty. | `vz/tvproxy.lua` | — |
| T21 | **Meets**: reachability on Status, the `ONLINE` variable, the `IS_ONLINE` conditional and the events Went Offline and Came Online; there is no network binding whose status could show it (departure D6). | `vz/rows.lua`, `vz/programming.lua` | — |
| T22 | **Meets**: commands work in any order; duplicates fold in the power sequence, a hold ignores a second start, and the queue coalesces levels and inputs. | `vz/power.lua`, `vz/holds.lua`, `vz/queue.lua` | K4 |
| T23 | **Meets**: one notification per landed command, from the TV's own answer. | `vz/power.lua`, `vz/tvproxy.lua` | — |
| T24 | **Meets**: a `SET_INPUT` alone while the TV is off powers it on, then sets and reads back the input. | `vz/power.lua`, `vz/tvproxy.lua` | K4 |
| T25 | **Meets**: `PASSTHROUGH` is unwrapped once and handled as its `PASSTHROUGH_COMMAND`. | `vz/tvproxy.lua` | — |
| T26 | **Meets**: the capabilities claim what the driver does over the API (discrete inputs, audio, discrete and up/down volume, discrete and toggle mute); everything else is False. | `driver.xml` | X4 |
| T27 | **Meets**: the capabilities, the icons and the Navigator set are in the first build (icons I2); the capabilities a check must decide (`throttled_vol_ms_rate`, `<transports>`) are left out until then (v1 D16, D17). | `driver.xml` | K8, X2 |
| T28 | **Meets**: `has_discrete_input_select` True. | `driver.xml`, `vz/inputs.lua` | — |
| T29 | **Meets**: `has_audio` True, with an audio input per input and three outputs (v1 D13). | `driver.xml` | K12 |
| T30 | **Meets**: `has_discrete_volume_control` True; every level is read back. | `driver.xml`, `vz/client.lua` | V9 |
| T31 | **Designed, pending**: `has_up_down_volume_control`, `has_discrete_mute_control` and `has_toggle_mute_control` True; discrete mute uses the mute route where the TV has one, else the discrete keys, checked by read-back (§6). | `driver.xml`, `vz/tvproxy.lua` | X4, V9 |
| T32 | **Designed, pending**: `throttled_vol_ms_rate` not declared (Control4's default); the queue keeps only the newest level (v1 D16). | `driver.xml`, `vz/queue.lua` | K8 |
| T33 | **Meets**: channel, tuner, tone and loudness capabilities False; `requires_channel_after_input` False (no tuner). | `driver.xml` | — |
| T34 | **Meets**: `video_consumer_count` 5, `audio_consumer_count` 1, `audio_provider_count` 3, `video_provider_count` 0, as declared. | `driver.xml` | — |
| T35 | `has_toad_input_select` declared False, as in Snap One's examples; `has_feedback` not declared. | `driver.xml` | — |
| T36 | **Departs, on hardware evidence**: `<transports>` is not declared: on the Control4 phone app any declaration empties the remote's top row (#24, v1 D17). | `driver.xml` | X2 |
| T37 | **Meets**: the Navigator set, 70 to 1024 px, declared in the first build. | `driver.xml`, `www/icons/`, [`icons-design.md`](icons-design.md) | — |
| T38 | **Meets**: 5001, type 2, class `TV`, not a consumer. | `driver.xml` | — |
| T39 | **Meets**: 1000–1004, 3004, 4000–4002, 5001 and 7000, each in its range. | `driver.xml` | — |
| T40 | **Meets**: one video input per physical input (HDMI 1 to HDMI 4; Component with `COMPONENT` and `COMPOSITE`), consumers, named as on the back panel. | `driver.xml`, `vz/inputs.lua` | — |
| T41 | **Meets, as Snap One's sample TV driver does**: an audio input only where the sound travels apart from the picture (3004 `STEREO`, Component Audio); an HDMI input carries its sound, so HDMI 1 to 4 have no audio inputs (owner, 2026-12-06). | `driver.xml` | X5 |
| T42 | **Meets**: Optical Out 4000 first, HDMI ARC Out 4001, Analog Audio Out 4002. | `driver.xml` | — |
| T43 | **Gap**: 7000, type 7, with `VIDEO_SELECTION`, `AUDIO_SELECTION` and `AUDIO_VOLUME`, as the row asks; but `driver.xml` on 2026-12-06 declares it with `consumer` True and the name "Room Selection", where the row, R02 §6.1, Snap One's auto-binding example for TV drivers and the manual have a provider (`consumer` False) named "Room Selection - Output". To be put right before the first install, since a connection cannot be redefined afterwards (T82). | `driver.xml` | — |
| T44 | Not applicable: no network connection is declared (departure D6); the mDNS query uses one dynamic UDP binding, 6008 (T97). | `vz/discovery.lua` | — |
| T45 | Not applicable: no Director connection exists whose events could clear a room's media cache. | — | — |
| T46 | No IR binding in v1 (v1 D18); one may be added in a later release. | `driver.xml` | — |
| T47 | Not in v1: apps are launched by command; apps as sources come later (v1 D1; R02 Q18). | — | — |
| T48 | None declared. | `driver.xml` | — |
| T49 | **Meets**: every input and output is static XML. | `driver.xml` | — |
| T50 | **Meets**: name, manufacturer, model, creator, copyright, created, modified and version; `<version>` stamped with the commit count by `tools/build.sh`, `<modified>` by the packager. | `driver.xml`, `tools/build.sh` | — |
| T51 | **Meets**: the proxy's name "VIZIO E65-E1". | `driver.xml` | — |
| T52 | **Partial**: `controlmethod` `ip`, `driver` DriverWorks, `control` `lua_gen` (the checklist's section 4.2, item 5); `composer_categories` (Audio/Video, R02 §2) is not declared in `driver.xml` on 2026-12-06. | `driver.xml` | — |
| T53 | **Meets**: every row read-only except TV Address, Find And Follow Address, Input Switch Delay (s), Power On Delay (s) and Debug Mode, each of which has a tooltip. | `driver.xml`, `vz/rows.lua` | — |
| T54 | **Partial**: Driver Version shows the build (`<build>-dev` on a development build) and the OS version goes into Diagnostics, but no row warns on a controller older than 3.3.0; what `<minimum_os_version>` does on a manual install is undocumented. | `driver.lua`, `vz/actions.lua` | — |
| T55 | **Meets**: Debug Mode Off/On, turning itself Off after 4 hours. | `driver.lua`, `vz/rows.lua` | — |
| T56 | **Meets**: Status and Last Action within 40 characters, saying what is wrong and what to do; no network binding for `SetBindingStatus` (departure D6). | `vz/rows.lua`, `vz/actions.lua` | — |
| T57 | **Meets**: no PASSWORD property; the token only in the encrypted store, the PIN only as an action parameter. | `vz/store.lua`, `vz/actions.lua` | — |
| T58 | **Meets**: the driver's own `UpdateProperty` writes are told apart from the dealer's (the address record's `written` value); `SetPropertyAttribs` hides Power Mode on a TV without the setting. | `vz/address.lua`, `vz/rows.lua` | — |
| T59 | **Meets**: the 12 actions are for set-up and fixing, each with a unique `sort_order`. | `driver.xml`, `vz/actions.lua` | — |
| T60 | **Meets**: `www/documentation.html`, ending with the changelog that `tools/build.sh` renders from `CHANGELOG.md`. | `www/documentation.html`, `tools/build.sh` | — |
| T61 | **Partial**: the driver's lines go through `print` to the Lua tab (`src/common/log.lua`); nothing is written to the Director log, so a record needs the dealer to copy the Lua output (Diagnostics writes one report there). | `src/common/log.lua`, `vz/actions.lua` | — |
| T62 | **Meets**: 16 and 32 px under `www/icons/`, `image_source="c4z"`, on the header and the proxy, in the first build. | `driver.xml`, [`icons-design.md`](icons-design.md) | — |
| T63 | **Departure D2** for the style; the subject and function meet the template (no text or logo, not a photo). | [`icons-design.md`](icons-design.md) | the owner's look |
| T64 | **Departure D6**: the address is the `TV Address` property, filled by mDNS and followed by the TV's identity (v1 D2, D3), with Found By and TV Identity beside it; no `<identify_text>` is declared. | `vz/address.lua`, `driver.xml` | K2 |
| T65 | **Designed, pending**: the driver's 14 events are about the TV, its changes outside Control4 and the driver; whether one of them duplicates an event of the proxy's own is X1. | `vz/programming.lua` | X1 |
| T66 | **Meets**: 14 events, ids 0 to 13 never renumbered, `NAME` in each description, `sort_order`, fired with `C4:FireEventByID`, never in `OnDriverInit`. | `vz/programming.lua`, `driver.xml` | — |
| T67 | **Meets**: power (Powered On, Powered Off, Power-On Failed), input, app, volume and mute, reachability (Went Offline, Came Online), the "Outside Control4" events, Pairing Lost and Address Changed. | `vz/programming.lua` | — |
| T68 | **Meets**: 8 variables added in `OnDriverInit` in a fixed order, BOOL as "1"/"0", set only after init. | `vz/programming.lua`, `driver.lua` | — |
| T69 | **Meets**: 5 conditionals, ids 0 to 4, `TestCondition` returning a boolean; none dynamic. | `vz/programming.lua`, `driver.lua` | — |
| T70 | **Meets**: 14 commands with stable names and parameters, `NAME` and `PARAM1` in descriptions, LIST, RANGED_INTEGER and dynamic lists (`GetCommandParamList`), `sort_order` on every one. | `vz/programming.lua`, `driver.xml` | — |
| T71 | **Meets**: each description reads as a sentence after "When" or "If" ("When NAME is turned on"); inputs are named as on the back panel ("HDMI 2"). | `vz/programming.lua`, `vz/inputs.lua` | — |
| T72 | **Meets**: the poll is the heartbeat (10 s on, 30 s in standby, 60 s silent, v1 D6); two failed reads in a row make the TV unreachable. | `vz/poller.lua`, `vz/client.lua`, `vz/power.lua` | — |
| T73 | **Meets**: one request in flight, each waiting for its answer or a 5 s time-out; the slowest polls that keep Navigators truthful, each with its reason (v1 D6); a 400 ms repeat only while a button is held. | `vz/queue.lua`, `vz/client.lua`, `vz/poller.lua`, `vz/holds.lua` | — |
| T74 | **Meets**: `C4:url` transfers with callbacks and `C4:SetTimer` waits; no LuaSocket and no busy wait. | `vz/client.lua` | — |
| T75 | **Meets**: `OnDriverInit` reads the store and adds the variables; everything else starts in `OnDriverLateInit`. | `driver.lua` | — |
| T76 | **Meets**, with departure D4: a start or an update reads the TV and sends it nothing that changes it, except to finish a power-on an update cut short; an `ON` in the first 30 s after a Director start, while the TV is off, is ignored. | `vz/power.lua`, `vz/programming.lua` | K10 |
| T77 | **Meets**: `OnDriverDestroyed` stops every module (timers, transfers, searches, holds) and cancels a pairing this driver left open (v1 D5). | `driver.lua`, `vz/pairing.lua`, `vz/address.lua` | — |
| T78 | **Meets** in substance: settings live in properties; what is persisted is the token and the TV's identity, the address record, a pending power-on (for departure D4's resume) and the last power state announced, which is compared once at start and never re-applied. | `vz/store.lua`, `vz/power.lua` | — |
| T79 | **Meets**: a held command ends with the 20 s power-on window, with Status, Last Action and Power-On Failed; keys sent while the TV is off or silent are not kept, and Last Action says why; `ONLINE` and Went Offline say the TV is unreachable. | `vz/power.lua`, `vz/tvproxy.lua`, `vz/programming.lua` | — |
| T80 | **Meets**: `C4:SendWOL` to the wired and Wi-Fi MACs the TV announces by mDNS, three packets one second apart, once per `ON` that met silence, confirming nothing by itself. | `vz/power.lua`, `vz/discovery.lua` | R01 §13 (Wake-on-LAN) |
| T81 | **Departure D6**: no binding to move; `vz/address.lua` follows the TV in the `TV Address` property. | `vz/address.lua` | — |
| T82 | Binds from the first install: the connections of §2 freeze then ([`release-checklist.md`](release-checklist.md) section 0, "The frame"). | `driver.xml` | — |
| T83 | Binds from the first install: event ids and names, the variables' order and the command names of §5 are fixed now; the specs compare the Lua tables with [`driver-xml-surface.md`](driver-xml-surface.md) and `driver.xml`. | `vz/programming.lua`, `tests/spec/vz_programming_spec.lua` | — |
| T84 | Binds later: properties may be added or removed in an update. | — | — |
| T85 | **Meets**: `<script jit="1">`, the same in every build. | `driver.xml` | — |
| T86 | **Meets**: a new `<version>` and `<modified>` in every build (T50); `CHANGELOG.md` and the Documentation tab's changelog. | `tools/build.sh`, `CHANGELOG.md` | — |
| T87 | **Partial**: `<minimum_os_version>` 3.3.0 (v1 D20; `sort_order` is the newest feature used); the OS is not checked at run time (T54). | `driver.xml` | — |
| T88 | Binds: VIZIO soundbars and Crave speakers, which speak a variant of the API, are not supported and would be another driver (the manual says so). | — | — |
| T89 | **Meets**: an update in place keeps the pairing (the store), the address, the connections and the programming; the manual says never to delete and re-add. | `vz/store.lua`, `www/documentation.html` | composer-checklist steps 15, 51 |
| T90 | **Meets**: no `<replaces>`. | `driver.xml` | — |
| T91 | Not applicable: the driver is not in Control4's online database; updates are installed by hand from GitHub releases. | — | — |
| T92 | Not met, and not pursued: the TV speaks no SDDP; mDNS stands in (T97). | — | — |
| T93 | Not pursued. | — | — |
| T94 | **Meets**: creator "corytron (community)", the trademark and non-affiliation lines of `NOTICE` and the manual; no claim of certification or affiliation. | `driver.xml`, `NOTICE`, `www/documentation.html` | — |
| T95 | **Departure D1**: TLS verification off for the TV (v1 D11), with a 5 s time-out on every transfer. | `vz/client.lua` | K1 |
| T96 | **Meets**: the token in the encrypted store only, never logged and never in a property, and sent only to an address whose unauthenticated identity read has just matched the paired serial number and DIID (v1 D4). | `vz/store.lua`, `vz/address.lua`, `vz/pairing.lua` | — |
| T97 | **Designed, pending**: one DNS-SD query for `_viziocast._tcp` over the documented UDP calls, on the dynamic binding 6008, from late init. | `vz/mdns.lua`, `vz/discovery.lua`, `src/common/mdns.lua` | K2 |
| T98 | **Meets**: Pair TV, Enter PIN (an action parameter), Cancel Pairing and Forget Pairing; nothing pairs without a click (v1 D5). | `vz/pairing.lua`, `vz/actions.lua` | — |
| T99 | **Partial**: volume works whenever the room sends it, and nothing is assumed about which device is the room's audio end point; the TV's speaker setting is not read, so a TV whose speakers are off is not reported (the manual explains the case). | `vz/tvproxy.lua` | K12 |
| T100 | Not in v1: apps as sources come later. | — | — |
| T101 | **Meets**: an `ON` the TV has not obeyed after 20 s sends no `ON`; Status, Last Action and Power-On Failed say why, and Use Quick Start Mode is offered (v1 D7, D8). | `vz/power.lua`, `vz/rows.lua` | V16 |
| T102 | **Meets**: settings are written only with values from the TV's own lists (picture mode, sleep timer), and the TV's own configuration (power mode, power-on input) only by an action. | `vz/actions.lua`, `vz/programming.lua` | — |
| T103 | **Meets**: picture mode, blank screen, sleep timer and every key as programming commands (Send Key, Type Text). | `vz/programming.lua` | X3 |
| T104 | **Meets**: the Inputs row, read with `C4:GetBoundProviderDevice` after init, beside the TV's own name for each input. | `vz/rows.lua` | — |

**What this section leaves open.** Before the first install of v1 (its first beta included): **T43** and **T52** in `driver.xml` (the room connection and `composer_categories`); T54, T61, T87 and T99 are partial and may stay so, written down here. The departures D4, D5 and D6 rest on decisions the owner signed off on 2026-12-06 (issue #7).
