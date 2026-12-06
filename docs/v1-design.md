# v1: the contract (#2)

Status: contract, 2026-12-05, issue #2, branch `feature/v1-2`. This is the one text the second build wave works from. It rests on [`research/01-smartcast-api.md`](research/01-smartcast-api.md) (R01), [`research/02-control4-tv-proxy.md`](research/02-control4-tv-proxy.md) (R02), [`research/03-commercial-drivers.md`](research/03-commercial-drivers.md) (R03), [`edge-cases-tv.md`](edge-cases-tv.md) (ET), [`edge-cases-control4.md`](edge-cases-control4.md) (EC4), [`c4-av-guidelines.md`](c4-av-guidelines.md) (T1 to T104) and [`smartcast-client-design.md`](smartcast-client-design.md) (the first wave's modules). Where this file differs from them, this file wins.

**The goal** (owner, 2026-12-05): the best VIZIO SmartCast driver ever made, fully compliant with Control4's TV best practices, exposing every function and remote option the TV's local HTTPS API offers, free and open source.

## 1. Decisions

The owner was away while this was written ("don't ask me to do anything"). Each decision below was **made by the coordinator, without asking**. Each follows the owner's earlier decisions on his AWOL, Apple TV and Hue drivers, and the research's recommendation. Each is posted in issue #2 as a `question` the owner may reverse. "Q" numbers are ET's and EC4's.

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
| D10 | **Restart TV**: a programming command and an action, only if the walk finds `soft_power_cycle` on the E65 (Q5). | ET Q5 |
| D11 | **TLS**: certificate and hostname verification off for the TV's address only. This is a written departure (T95): the TV's certificate chains to a private VIZIO CA the TV never sends. Identity comes from the serial and DIID read instead (Q6). | R01 §1.2 |
| D12 | **Resume an `ON` that a driver update interrupted** (Q9: yes, as on AWOL). **Ignore an `ON` in the first 30 s after a controller start while the TV is off** (Q10: yes, as on AWOL). | AWOL decisions of 2026-12-03 |
| D13 | **Audio** (Q11): the TV declares volume and mute in its room frame, plus three audio outputs: optical 4000 (first, as the TV events need), HDMI ARC 4001, analog 4002 (Q19). No CEC is ever used by the driver (owner's no-CEC rule). ARC is documented as the TV's own setting. | R02 §6, §8 |
| D14 | **Holds** (Q12): volume holds repeat one step per answered request, capped at 50 steps or 15 s; navigation `START_*` repeats every 400 ms, capped at 10 s; a `STOP_*` or the cap ends it. | ET; EC4 |
| D15 | **Dealer delays** (Q13): `Input Switch Delay (s)` (0–10, default 2) ships. `Power On Delay (s)` (0–30, default 0) ships, delaying only the `ON` notification after the TV reports on, as AWOL's owner asked. | R02 §9.4; AWOL 2026-12-03 |
| D16 | **Volume slider** (Q15): Control4's default throttle; `throttled_vol_ms_rate` left out until a measurement says otherwise. Coalescing in `vz.queue` absorbs slider spam. | R02 §5 |
| D17 | **`<transports>`** (Q20): not declared in the first build. Probe X2 decides; if added later, a controller reboot is noted in the release. | R02 §5.3 |
| D18 | **No IR binding in v1** (Q21). Never IR as the primary method (owner's rule for AWOL). | R02 §6 |
| D19 | **Tone** (Q22): bass, treble and balance, only as programming commands, if the walk finds them. **Number keys** (Q23) are sent as ASCII digits. | R02 §3 |
| D20 | **Minimum OS 3.3.0** (R02 §12): everything needed is 2.10.5 or older, except `sort_order` (3.3.0). | R02 §12 |
| D21 | **Never send** key (4,17) (store demo mode) or the power toggle (11,2); never call `/pairing/*` without a click. | R01 §4; ET |

## 2. The frame (`driver.xml`, coordinator)

- `<proxies>`: `tv`, binding 5001, `proxybindingid` 5001, name "VIZIO SmartCast TV". `<capabilities>` per R02 §5.1: `can_switch` (discrete input), `has_discrete_input_select` True, `has_audio` True, `has_discrete_volume_control` True, `has_volume_control` True, `has_discrete_mute_control` True, `has_toggle_mute_control` True, `has_channels` False, `has_tuner` False, `requires_channel_after_input` False, the icon set (`navigator_display_option`).
- Connections (R02 §6.1): 5001 `TV`; video in 1000–1003 HDMI 1–4 (`HDMI`), 1004 Component (`COMPONENT`, `COMPOSITE`); audio in 3000–3003 HDMI 1–4 (`HDMI`), 3004 Component audio (`STEREO`); audio out 4000 Optical (`DIGITAL_OPTICAL`, first), 4001 HDMI ARC (`HDMI`), 4002 Analog (`STEREO`); 7000 room (`VIDEO_SELECTION`, `AUDIO_SELECTION`, `AUDIO_VOLUME`).
- Input map (fixed, in `vz/inputs.lua`): 1000/3000 → `hdmi1`, 1001/3001 → `hdmi2`, 1002/3002 → `hdmi3`, 1003/3003 → `hdmi4`, 1004/3004 → `comp`. A TV that reports other CNAMEs (a 3-HDMI model) has the missing ones refused with a trace.
- Minimum OS 3.3.0; `<driver>` creator "corytron (community)"; manufacturer VIZIO; model "SmartCast TV"; control `lua_gen`; no `<replaces>`.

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
| TV Address | string, writable | `vz.address` | empty = discover; typed = the dealer's address (wins) |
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
| W6 | icons: `tools/icons/` and `src/vizio_smartcast/www/icons/`, in the owner's crisp low-poly style |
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
