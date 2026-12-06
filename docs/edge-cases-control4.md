# Control4-side edge cases: the VIZIO SmartCast driver

> **Research for the v1 contract, 2026-12-05. Read-only desk research:** no
> packet was sent to any device and nothing in the owner's project was
> touched. This note covers what Director, Composer Pro, the project, the
> rooms and the Navigators do around the driver over the life of the system:
> adding, updating, deleting and re-adding the device, where the pairing
> token lives, restores and replacement controllers, restarts, room
> commands arriving while the TV is busy, volume spam and held buttons,
> rooms that share the TV, the TV as audio end point or behind a receiver,
> and what Composer should show. The TV and network side (identity,
> discovery and following, firmware, pairing errors, power modes, the API's
> traps) is the sibling note [`edge-cases-tv.md`](edge-cases-tv.md); where
> a rule here depends on it, the row names the sibling's case (A1, P5, PR11
> and so on). Every rule is a proposal; the v1 contract decides.

The owner's rule: before anything acts on its own, every lifecycle corner
case gets a decision. **A** = automatic (the driver does it by itself).
**O** = offered (one click: an action, a property the dealer sets, or a step
the Windows session does under the owner's standing approval). **F** =
forbidden without a click (some rows: never). Automation that makes a later
manual fix harder is wrong, and Control4 is the source of truth.

## Sources and markers

- **KNOWN** claims carry their source:
  - `[API x/_y]`, `[FUND x/_y]`, `[XML x/_y]`, `[PP x/_y]`: Snap One's
    DriverWorks references under `~/c4-tools/reference/`, in this order
    `docs-driverworks-api/source/includes/`,
    `docs-driverworks-fundamentals/source/includes/`,
    `docs-driverworks-xml/source/includes/`,
    `docs-driverworks-proxyprotocol/source/includes/`. Paraphrased, never
    quoted; only interface names appear as written.
  - `[HUE <file> "<section>"]`: measured in the owner's Hue project on this
    house's controller (OS 3.4.2, later 3.4.3; Composer Pro 3.4.2), in
    `~/projects/c4-hue-driver/docs/`; `[HUE #557 P9]` is the record of the
    Hue project's room probes P9 to P12 (2026-11-17) in issue #557 of
    `corytron/c4-hue-driver`.
  - `[AWOL <file> <row>]`: the owner's AWOL projector project,
    `~/projects/c4-awolvision-driver/docs/` (a `tv`-proxy driver; its
    `edge-cases-control4.md` is this note's template, and its rows are cited
    where the same fact applies).
  - `[ATV <file> <row>]`: the owner's Apple TV companion project,
    `~/projects/c4-appletv-companion/docs/`.
  - `[C4DOC]`: Control4's Composer Pro dealer help, as cited by AWOL.
  - `[TV <case>]`: the sibling note.
- **UNKNOWN (Kn)**: nothing settles it; check Kn of section 12 does.
- **ASSUMED**: our reading, not confirmed anywhere.

Placeholders, as everywhere in this repository (`docs/scaffold-design.md`
section 2): TV 10.0.2.160, a second set 10.0.2.161, controller 10.0.2.10,
the VM 192.0.2.7, serial VIZTEST0000000A, token Zx-TEST-TOKEN-NOT-REAL; our
device **9020**, its `tv` proxy **9021**, "Room A" **9100**, "Room B".
Invented for this note: **9030** a second device of this driver (for the
second set), **9101** Room B's id, **9050** a receiver.

## Short answers

1. **The token lives in the encrypted persisted store, nowhere else.** It
   survives an update in place and a reboot (measured in the Hue project),
   not a delete and re-add; whether it survives a project restore is not
   documented, and on a replacement controller it may not decrypt. Losing
   it costs one `Pair TV` and one PIN, which is cheaper than a bearer token
   in project backups. Everything that is not secret (serial, DIID, port,
   our client id) is mirrored in read-only rows so a lost store loses only
   the token.
2. **Never delete to fix.** A re-added device has a new id, an empty store
   and none of the old programming or bindings; it finds the TV again by
   itself [TV A1] but must be paired again, and the TV keeps the old
   pairing entry.
3. **Nothing changes the TV at add, start-up, restore, update or delete**,
   except one pairing cancel that clears a PIN left on the screen.
4. **Room commands set a desired state; the last command wins.** A Room Off
   during an input change cancels the input step; an `ON` while the TV
   boots waits under a deadline; an `ON` the TV cannot obey (Eco) is
   reported, never pretended.
5. **Volume is coalesced, never queued.** Slider levels: the newest wins,
   one write in flight. Pulses: folded into short runs. Holds: a bounded run
   of single presses, since the TV has no key hold [TV F12].
6. **The driver tells Director only the truth** (`ON`, `OFF`,
   `INPUT_CHANGED`, `VOLUME_LEVEL_CHANGED` after a read), and never drives a
   room.
7. **The capability frame is frozen before the first device exists**
   anywhere: whether the TV is an audio end point, its discrete controls,
   the slider throttle, the connections. A later change costs the owner a
   controller reboot or corrupts the project.

## 1. The facts everything below rests on

| # | Fact | Source |
| --- | --- | --- |
| F1 | Adding a driver runs `OnDriverInit` then `OnDriverLateInit`; a project load runs every driver's init, then every late init, so bindings are complete at late init; an update runs `OnDriverDestroyed`, then init and late init. The DIT argument (3.2.0+) says `DIT_ADDING`, `DIT_STARTUP` or `DIT_UPDATING`. | [FUND 28_api_specific_info/_3-DRIVERINIANDDESTRUCT.md; API 22_miscellaneous/_25.1-OnDriverLateInit.md] |
| F2 | `OnDriverDestroyed` runs on delete, update and Director shutdown, and kills the driver's timers; `OnDriverRemovedFromProject` runs on delete. | [API 22_miscellaneous/_24-OnDriverDestroyed.md, _26-OnDriverRemovedFromProject.md] |
| F3 | Not before late init: `NetConnect`, `SetTimer`, `SendToProxy`, `FireEvent`, `SetVariable` and the like; `AddVariable` belongs in init. | [FUND 28_api_specific_info/_2-DRIVERINIT.md] |
| F4 | An update may not add, remove or retype a proxy; connections may be added, never removed or redefined; events, commands and variables are never removed or renumbered; properties may be added or removed but not retyped. | [FUND 14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md] |
| F5 | Lua and connection changes take effect at once on update; a `<capabilities>` change makes Composer ask "Restart Director?", Yes does not load it, and only the owner's reboot from System Manager does. | [HUE `composer-remote.md`; AWOL `edge-cases-control4.md` F5] |
| F6 | `PersistSetValue(name, value, encrypted)` (2.10.0) writes on its own thread, which starts just before late init; values survive an update in place and a controller reboot; the store is per device id, so delete and re-add loses it. The `PersistData` table is saved with the project and its backups; whether the `PersistSetValue` store is in a backup is not documented. Encrypted values may be keyed to the controller. | [API 26.5_persistence/_4-PersistSetValue.md; FUND 24_persisting_driver_data/_1-PERSISTINGDRIVERDATA.md; HUE `design.md` "Storage" (verified: update in place and reboot keep the encrypted key, delete and re-add loses it); HUE `edge-cases-control4.md` 3.6, 3.7 (restore silent; migration assumed)] |
| F7 | A property of type String Password is persisted; an action parameter of type String Password is not; actions take STRING, LIST and RANGED parameters shown in a box when the action is chosen, and a parameter list opened as a modal dialog on Composer Pro 3.4.2. | [XML 20_properties/_20-type.md; XML 30_actions/_25-params.md, _40-paramtype.md; FUND 15_composerpro_interface_into_the_sdk/_6-ACTIONS.md; HUE `design.md` "Composer Pro 3.4.2 UI" (CUSTOM_SELECT parameters, verified)] |
| F8 | `OnPropertyChanged` fires only for the dealer's edits, never for the driver's own `UpdateProperty`. | [API 24_properties/_3-OnPropertyChanged.md] |
| F9 | `OnNetworkBindingChanged` reports a network binding addressed or cleared; `GetBindingAddress` reads it; `SetBindingAddress` moves it; `SetBindingStatus` sets the state Network Tools show for a connection not held open. | [API 32_serial_network_device/_28-OnNetworkBindingChanged.md, _2-GetBindingAddress.md, _16-SetBindingAddress.md, _17-SetBindingStatus.md] |
| F10 | A static connection's port flags (`auto_connect`, `keep_connection`, `monitor_connection`) make Director open and hold a socket; with all False and the driver's own transport, Director has nothing to hold (AWOL's route C, still to be measured there as its K1). The port number in a connection's XML is part of its definition and cannot change after release. | [XML 50_connections_xml/_100-monitorconnection.md, _105-keepconnection.md; FUND 14/_2; AWOL `edge-cases-control4.md` 3.1] |
| F11 | `C4:url` (2.10.5) is an object per transfer with callbacks, per-transfer timeouts, TLS options and `Cancel`; it uses no binding. | [API 35_url/_0-Header.md, _12-SetOption.md, _2-Cancel.md] |
| F12 | The TV proxy's `ON` and `OFF` only set the power state Composer and Navigator's Devices list show; everything else is the driver's. `SET_INPUT` names an input binding id (video 1000-1099, audio 3000-3099) and the upstream device; `INPUT_CHANGED` reports one. Volume arrives as `PULSE_VOL_UP`/`DOWN`, `START_VOL_UP`/`DOWN` and `STOP_VOL_UP`/`DOWN`, `SET_VOLUME_LEVEL` with a level and an output; `VOLUME_LEVEL_CHANGED` and `MUTE_CHANGED` report. Capabilities include `has_audio`, `has_discrete_volume_control`, `has_discrete_mute_control`, `has_discrete_input_select`, `requires_channel_after_input`. | [PP 28_tv_proxy_commands/_26-OFF_.md, _27-ON_.md, "_55 SETINPUT.md", _45-PULSEVOLUP.md, _81-STARTVOLUP.md, _60-SETVOLUMELEVEL_.md; PP 29_tv_protocol_notifications/_5-INPUTCHANGED.md, _11-VOLUMELEVELCHANGED.md, _7-MUTECHANGED.md; PP 30_tv_capabilities/] |
| F13 | Control4 owns source and end-point selection: rooms ignore unsolicited AV notifications and never run pathing backwards; drivers should not select sources or rooms themselves, and a driver that does lets the dealer choose it in properties. | [PP 116_proxy_and_protocol_best_practices/_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI.md] |
| F14 | Composer's autobinding for TV drivers needs room connection id 7000; audio outputs must start at 4000. | [PP 116/_2-AUTOBINDINGSANDTVDRIVERS.md; PP 30.5_tv_proxy_events/_0-HEADER.md] |
| F15 | Since OS 3 the Navigator's volume slider sends a volume command every 750 ms by default; a driver can change the interval with the capability `throttled_vol_ms_rate`, and values under 200 ms are not recommended. | [PP 116/_4-OS3NAVIGATORUIANDVOLUMECONTROL.md] |
| F16 | Measured for an AV switch on a room path (OS 3.4.3): a selection brought `ON`, `CONNECT_OUTPUT` and `SET_INPUT` within about 12 ms, in one run every burst twice; Room Off brought `DISCONNECT_OUTPUT` and then `OFF`. Never measured for a `tv` end point. | [HUE #557 P9, P10, P12; AWOL `edge-cases-control4.md` F16] |
| F17 | A room's Video End Point defaults to the TV; its Video Audio End Point to the first applicable device, overridden by a TV, then by a receiver. | [C4DOC `room_connection_types.htm`, via AWOL F18] |
| F18 | `OnBindingChanged` comes only for control bindings, never for AV or room bindings. `GetBoundProviderDevice` on an unbound input returns 0 on the house. | [API 9_helper/_12-OnBindingChanged.md; HUE `design.md` "Project APIs: verified on hardware"] |
| F19 | Programming refers to variables by `AddVariable` order; commands arrive by name; conditionals are answered by name; no API writes or disables programming. | [API 36_variable/_1-AddVariable.md; FUND 9_commands; FUND 10_conditionals; AWOL F26] |
| F20 | A fresh device's property table is empty at its first init; a proxy device's tree icon is fixed when the device is created. | [AWOL `edge-cases-control4.md` F28, from HUE measurements] |
| F21 | `GetBootID()` (3.3.0) changes at every boot; `GetControllerNetworkAddress()` gives the master controller's address. | [API 9_helper/_5.7-GETBOOTID.md; API 32_serial_network_device/_5-GetControllerNetworkAddress.md] |
| F22 | `C4:SendWOL` works on the local network only, not over Wi-Fi, without confirmation; `C4:GetDeviceMAC` reads the ARP table and is nil for a sleeping host. | [API 32_serial_network_device/_22-SendWOL.md, _7-GetDeviceMAC.md] |
| F23 | The `<config>` example for a TV driver carries `<power_delay>` and `<power_command_delay>`; what Director does with them is not documented. | [XML 15_common_xml/_52-config.md; AWOL `power-timing-design.md` (its PTK2)] |
| F24 | OS 4.0 adds the sender's address to `ReceivedFromNetwork`; 4.1 adds `GetRoomID` and dynamic conditionals; LuaSocket is being removed. Nothing documented changes `C4:url`, persistence or the TV proxy. | [API 32_serial_network_device/_15-ReceivedFromNetwork.md; API 3_whats_new/; AWOL `edge-cases-control4.md` L17] |

Two facts matter most: **nothing about a `tv`-proxy end point has been
measured on this controller** (F16 is an AV switch; AWOL's K4 and K5 would
measure it, and this driver reuses their results when they exist), and
**whether the encrypted store survives a project restore is undocumented**
(F6).

## 2. Driver lifecycle

### 2.1 Where the token lives

| Store | Update in place | Director restart, reboot | Delete and re-add | Restore, same controller | Restore or migration, new controller | Exposure |
| --- | --- | --- | --- | --- | --- | --- |
| `PersistSetValue(..., true)` (encrypted) | kept (HUE verified) | kept (HUE verified) | lost (HUE verified) | UNKNOWN (F6) | may not decrypt (ASSUMED, HUE 3.7) | none outside the controller |
| `PersistData` table | kept | kept | lost | kept (FUND 24/_1) | kept (ASSUMED) | in the project file and every backup (ASSUMED: unencrypted) |
| String Password property | kept | kept | lost | kept (properties travel with the project) | kept (ASSUMED) | masked in Composer, but in the project file and backups (ASSUMED) |

The token is a bearer credential with no expiry [TV F7]: whoever holds it
on the LAN controls the TV. A restore that loses it costs one click and one
PIN; a token in every backup lasts until a factory reset. **Proposal (owner
Q8): the encrypted store only**, as the Hue driver keeps its key, with
everything not secret mirrored in read-only rows (serial, DIID, model,
address and port, our `DEVICE_ID`, "paired on 2026-12-05 as Control4"),
because rows travel with the project (ASSUMED) and let a device whose store
came back empty recover all but the token, and re-pair under the same
`DEVICE_ID`, which replaces the TV's old entry [TV F7, PR10].

### 2.2 Cases

| # | Case | Director and Composer | Callbacks, in order | What survives | Driver: A / O / F | Dealer sees |
| --- | --- | --- | --- | --- | --- | --- |
| L1 | First add | Proxy device made once [F4]; properties empty at first init [F20]; room 7000 autobound [F14] | Init(`DIT_ADDING`) → LateInit(`DIT_ADDING`) | — | A: variables in init; rows at late init; draw and persist a `DEVICE_ID`; with an empty binding, discovery and adoption [TV A1, A2]. F: any keyed request, any pairing, Wake-on-LAN | Status "Found Room A TV at 10.0.2.160: Pair TV to control it", or "Looking for the TV" |
| L2 | Update in place (Lua; release over release) | Destroyed(`DIT_UPDATING`), Init, LateInit [F1]; timers killed [F2]; properties, store, bindings and programming kept [F4, F6] | as written | token, identity, properties, bindings, programming, variable ids | A: in `OnDriverDestroyed` cancel every `C4:url` transfer, bump a generation number so stray callbacks return, persist an open-pairing flag; at late init read deviceinfo and the state once, report it, send one pairing cancel if the flag was set [TV PR13], resume a pending `ON` until its deadline (owner Q9). F: re-sending the last command; events for an unchanged state | `Driver Version` new; Last Action "Updated to build N; TV on, HDMI 1" |
| L3 | Update adding a property, event, command, variable or connection | Allowed, add only [F4] | as L2 | as L2 | A | new rows |
| L4 | Update changing `<capabilities>` | Old capabilities until the owner's reboot [F5] | as L2 | as L2 | O: only with the reboot named in the deploy brief; avoided by freezing the frame (section 11) | Composer's prompt |
| L5 | Update changing the proxy, removing or redefining a connection, renumbering an event, variable or command | Project corruption or broken programming [F4] | — | — | F, forever | — |
| L6 | Device deleted | `OnDriverRemovedFromProject`, then `OnDriverDestroyed` [F2]; bindings go | as written | nothing of ours | A: cancel transfers, stop; one pairing cancel if a PIN is waiting (owner Q14). **F: any power, input or volume command on delete** (deleting a device must never switch the picture) | — |
| L7 | Deleted, then added again | New device id, empty store [F6]; programming and bindings naming the old device are gone | as L1 | nothing | A: the new device finds the TV by itself [TV A1]. O: `Pair TV` (a new `DEVICE_ID`, so the TV now lists two pairings, one orphaned [TV PR8]). The manual: never delete to fix; update in place | as L1 |
| L8 | A second device for a **second TV** (9030 for 10.0.2.161) | Allowed (no `SINGLETON_ID`) | as L1 | per device | A: each keys on its own serial; adoption of the one unclaimed set [TV A10]. F: `SINGLETON_ID` | — |
| L9 | A second device for the **same TV** (a re-add, a typo) | Both would poll and command one TV, and pairing one replaces nothing for the other (two `DEVICE_ID`s) | — | — | A: detect (a sibling holding the same serial, through `GetDevicesByC4iName` and a message between devices, AWOL's MD pattern; UNKNOWN K6) and say so on both; the second never adopts a claimed TV [TV A2]. F: disabling either. O: the dealer deletes one | Status "Also controlled by device 9030" |
| L10 | Added while the TV is off in Eco or unplugged | Nothing answers | as L1 | — | A: the search ladder [TV A3]. O: `Use This Address` | Status "No VIZIO TV answers yet: switch it on once" |
| L11 | Director restart, TV on or off | `DIT_STARTUP`; properties, store, bindings back; timers and Lua memory gone [F1, F6]. UNKNOWN (K10): whether Director re-sends `ON` or `SET_INPUT` to restore rooms | Init(`DIT_STARTUP`) → LateInit(`DIT_STARTUP`) | as L2 | A: variables from persisted last values; at late init identity, then one read; `ON`/`OFF` and `INPUT_CHANGED` to the proxy for what was seen (display only, F12); events only for a difference from the persisted state. F: any command to the TV at start ("restore the last state"). An `ON` replayed by Director while the TV is off: owner Q10 | Last Action "Director started; TV off" |
| L12 | Controller reboot | as L11, plus an empty ARP table [F22], a new boot id [F21], minutes without Director | as L11 | as L11 | A: as L11; the persisted MAC keeps a Wake-on-LAN possible [TV P6] | as L11 |
| L13 | Controller power loss while the TV is on | The TV may have lost power too [TV L6], or not | as L12 | as L12 | A: read and report; a TV found on while the persisted state was off fires Turned On Outside Control4 with the cause in Last Action (AWOL's Q4 answer). F: switching it off, or on to "restore" | Last Action "Controller started; TV found on (HDMI 1)" |
| L14 | Project restored on the same controller | Properties and `PersistData` come back [F6]; the encrypted store perhaps (UNKNOWN, K7); device ids ASSUMED unchanged | `DIT_STARTUP` | properties, rows, bindings, programming; the token perhaps | A: if the token is gone, identity and address come back from the rows, `Pairing` reads "Not paired (the token did not survive the restore): Pair TV". F: pairing by itself | as written |
| L15 | Restored onto a replacement controller, or migrated | The encrypted token may not decrypt (ASSUMED) | `DIT_STARTUP` | as L14 | A: a token that fails to decrypt or is refused is treated as lost [TV PR11]; the `DEVICE_ID` row makes the re-pair replace the old entry; searches anchor on the new controller's /24 (AWOL CT7) | Pairing "Pair TV again (new controller)" |
| L16 | OS upgrade 3.x to 4.x | `ReceivedFromNetwork` gains the sender [F24]; nothing documented changes `C4:url`, persistence or the proxy | `DIT_STARTUP` after the upgrade's reboot (ASSUMED) | as L12 | A: log `GetVersionInfo`; on 4.x the mDNS sender's address becomes a second candidate, checked like the first (HUE discovery.lua). O: the Composer checklist again | — |
| L17 | A `--dev` build replaced by a release build | An update in place (L2) | as L2 | as L2 | A: dev-only rows leave. F: a dev build of the real file declaring capabilities the release does not | `Driver Version` `N-dev` → `N` |
| L18 | Two Control4 projects (or a test controller) on one LAN with this driver for the same TV | Each pairs with its own `DEVICE_ID`; the TV serves both (tokens are not exclusive, VZA §18) | — | — | A: nothing detectable beyond slower answers [TV T2]. The manual warns: one project per TV | — |

## 3. The address binding

Where the dealer sees and types the address. Two shapes fit; the contract
chooses (owner Q16):

- **The Network page** (AWOL's route C, recommended): a static network
  connection declared only to hold the address (flags False, events
  suppressed), so the dealer types it where Composer users expect, Network
  Tools can show it [F9], `GetDeviceMAC` has a binding [F22], and a follow
  moves it with `SetBindingAddress` [F9]. **The port is not part of it**: a
  port in the connection's XML is frozen at release [F10], while the TV's
  port changed once in its history [TV F4]; the port lives in the store and
  a read-only row. Every request is a `C4:url` transfer [F11]; Director
  holds nothing.
- **A property** (the Hue driver's `Bridge IP Address`): simpler, no
  binding semantics to measure, but no `GetDeviceMAC` binding and a second
  pattern beside the AWOL driver's.

| # | Case | Director and Composer | Driver: A / O / F | Dealer sees |
| --- | --- | --- | --- | --- |
| N1 | Address typed | `OnNetworkBindingChanged(true)` [F9] | A: pending until the stored TV answers there (or, with no identity yet, the identity read learns it) [TV A13]; then `SetBindingStatus` online. F: keyed requests before the identity read | Status "Online: E65-E1 at 10.0.2.160:7345, off" |
| N2 | An address property as well as the Network page | Two addresses drift apart | F: a second editable address; A: a read-only `Address` row mirrors the binding, with port and how it was found | one place to type |
| N3 | Address changed in Composer, idle | UNKNOWN (AWOL K3): one callback, or false then true | A: wait 2 s after any callback and read the binding (never the callback's argument, AWOL CT11); treat it as a dealer edit, pending [TV A13] | Last Action "Address changed to 10.0.2.161; checking" |
| N4 | Address changed while a command or a sequence runs | as N3 | A: cancel the transfer in flight; keep the desired state and deadline; send nothing keyed until the identity read at the new address passes. F: a queued command to an unverified address | Status "10.0.2.161 is not the TV paired (serial …000A); nothing sent" |
| N5 | Address cleared | `OnNetworkBindingChanged(false)` | A: stop all traffic, cancel sequences with their reason, keep identity and token; the permanent stop [TV A14]. F: re-adoption; Wake-on-LAN | Status "No address" |
| N6 | A hostname typed | `GetBindingAddress` may return one | A: accepted, resolved per request. F: following [TV A15] | as N1 |
| N7 | The driver moves the address (a follow) | Allowed on a static connection [F9]; UNKNOWN (AWOL K3): whether the write is saved, shown on the Network page and survives a restart | A: under the sibling's gates and caps, only on controller software where K3 has been measured (AWOL AF24); Last Action names old and new; the dealer's next edit wins. F: moving it on an mDNS answer alone | Last Action "Followed the TV from 10.0.2.160 to 10.0.2.161" |
| N8 | Network Tools colour | A connection not held open shows offline unless the driver sets it [F9] | A: `SetBindingStatus` online after an answered read, offline after the not-answering threshold | green or yellow row |
| N9 | Director connects the static connection by itself despite the flags | UNKNOWN (AWOL K1) | if K1 shows it: no static connection, the property shape instead | — |

## 4. The room and the proxy

| # | Case | Director | Driver: A / O / F | Family and dealer see |
| --- | --- | --- | --- | --- |
| R1 | A source picked in Room A, the TV off | Expected from F16: `ON`, perhaps `CONNECT_OUTPUT`, `SET_INPUT {INPUT=1000…}` within milliseconds, possibly each twice. UNKNOWN (K4) for a `tv` end point | A: desired power on and desired input; duplicates fold; the power-on [TV P5], then the input step with read-back [TV P7]; `ON` to the proxy at the confirming read (or held by `Power On Delay (s)`, owner Q13); `INPUT_CHANGED` after the input's read-back | picture on the right input; proxy on |
| R2 | **Room Off while the TV is changing input** | `OFF` (perhaps after `DISCONNECT_OUTPUT`) mid-sequence | A: the input step is cancelled after the request in flight answers or times out (never two in flight); then key off after a fresh read [TV P8]; `OFF` to the proxy at the confirming read. F: finishing the input change first; ignoring the `OFF` | Status "Switching off" |
| R3 | **`ON` from a room selection while the TV is booting** (mains just returned, a firmware install finishing) | `ON`, `SET_INPUT` | A: queued under its deadline (proposal: 60 s); the first answer passes the identity check; then key on if `power_mode` reads 0, and the input step; a deadline passed is Power On Failed. F: replaying it after a Director restart | Status "Waiting for the TV to start (12 s)" |
| R4 | A source picked while the TV is off in Eco | as R1 | A: [TV P6]: a search, a bounded Wake-on-LAN if a MAC is known (owner Q4 of the sibling), then Power On Failed naming Eco; `ON` never sent to the proxy. F: telling Director it is on | Status "The TV is in Eco mode: Control4 cannot switch it on (set Power Mode to Quick Start)" |
| R5 | Another source in the same room, the TV on | `SET_INPUT` again, probably with `ON` (F16) | A: fresh read of the input; set only if different; `INPUT_CHANGED` after read-back | — |
| R6 | **Held volume button** (`START_VOL_UP` … `STOP_VOL_UP`) | Start and stop commands [F12] | A: the TV has no key hold [TV F12]: a run of single steps, the next sent when the previous answered, ended by the stop, or by a cap (proposal: 50 steps or 15 s, provisional until K9 shows the stop always arrives). F: an unbounded repeat; steps retried | volume moves while held |
| R7 | **Slider spam** (`SET_VOLUME_LEVEL` every 750 ms while dragging, F15) | Levels | A: latest wins: one write in flight, the newest level replaces any waiting one; the write is the flat level if the TV has it [TV F13, V9] (one request), else the menu leaf with its hashval (two); `VOLUME_LEVEL_CHANGED` after the read-back. F: queueing every level | the level follows the slider |
| R8 | **Pulse spam** (a Navigator's volume buttons tapped fast) | `PULSE_VOL_UP`/`DOWN` | A: steps waiting while one is in flight are folded into one `KEYLIST` of at most 8 [TV T12]; opposite directions cancel each other; more than 8 waiting are dropped with a log line. F: a growing backlog that keeps moving the volume after the tapping stops | — |
| R9 | Mute | `MUTE_ON`, `MUTE_OFF`, `MUTE_TOGGLE` | A: discrete keys (or the flat mute) for on and off, read back; the toggle key only for `MUTE_TOGGLE`; mute is inert in standby [TV F13], so it is refused with a reason while off | — |
| R10 | **Rooms sharing the TV** (Room A and Room B both use it as Video End Point) | Each room sends its own commands; reportedly a display shared by two rooms stays on while the other still uses it [community, via AWOL R12]. UNKNOWN (K11) | A: obey each command as it comes. F: pathing logic in the driver ("Room B still uses it", F13) | — |
| R11 | **The TV as audio end point, or behind a receiver (ARC)** | With `has_audio` and volume capabilities the TV can be a room's audio end point; a receiver in the room overrides it [F17] | A: with a receiver as the room's audio end point, Control4 sends volume to the receiver and the TV's volume is never touched; with the TV as end point, R6 to R9 apply. The ARC return (the TV's audio output 4000 bound to the receiver's ARC input) is a static Composer binding; the driver routes nothing. **A conflict to decide** (owner Q11): ARC on VIZIO sets is reported to need CEC on [TV F20], and the owner's rule is that nothing relies on CEC. F: the driver changing CEC or ARC settings | — |
| R12 | Connections changed in Composer | No callback for AV or room bindings [F18] | A: `GetBoundProviderDevice` per input at late init and on a slow timer, for read-only rows (0 read as nothing) | row "HDMI 1: AV Receiver" |
| R13 | **Input binding changes** (the dealer moves a source to HDMI 3 and rebinds) | `SET_INPUT {INPUT=1002}` from then on | A: the map is fixed: 1000 hdmi1, 1001 hdmi2, 1002 hdmi3, 1003 hdmi4, 1004 comp (proposal); inputs the TV lacks (deviceinfo `INPUTS`, TV I7) are refused with a reason. F: mapping an unknown id to a default | Last Action "Not switched: this TV has no HDMI 4" |
| R14 | `SET_INPUT` for an unmapped id (programming, a mini-app id) | — | A: refused with Last Action. F: a default | — |
| R15 | `GET_DEFAULT_INPUT` at proxy start | Sent; the answer is not documented [AWOL R15] | A: logged | — |
| R16 | **The TV changed by its own remote, a cast or CEC** | Rooms ignore unsolicited notifications [F13] | A: truthful `ON`, `OFF`, `INPUT_CHANGED`, `VOLUME_LEVEL_CHANGED` to the proxy (display only); events Turned On/Off Outside Control4, Input Changed Outside Control4. F: driving the room (`ROOM_OFF` is not in the API reference). O, later and off by default: "Room follows TV power", the dealer-selectable route of F13 | the device shows the truth; the room may show a source while the screen is dark |
| R17 | Duplicate `ON` or `SET_INPUT` | Bursts twice (F16) | A: folded into the desired state; never a second key | — |
| R18 | Room Off with the TV already off | `OFF` | A: a fresh read; nothing sent if 0 or silent in Eco; `OFF` to the proxy | — |
| R19 | **Navigation keys** (arrows, select, back, info, menu) and their holds | `START_UP` … `STOP_UP` and the like [PP 28] | A: one press per command, one in flight, extras dropped while one is in flight; a hold gives one press (no repeat in v1: menus overshoot). F: replaying keys later | — |
| R20 | Channel commands | The owner's set reports no tuner (`TUNER` false in deviceinfo, UNIT) | A: refused with a reason on a set without a tuner; `requires_channel_after_input` and discrete channel select declared False (proposal) | — |
| R21 | The device moved to another room or renamed | `RoomGetId` follows [API 22_miscellaneous/_33-RoomGetID.md] | A: nothing depends on the room. F: renaming the device (it refreshes the project, AWOL R19) | — |
| R22 | A command while the TV is not answering | — | A: queued under its deadline (a power or input command), refused with a reason when the deadline passes; volume and keys refused at once | Status "The TV is not answering" |

**What is safe to tell Director, and when** (as AWOL's): `ON`, `OFF`,
`INPUT_CHANGED` and the volume notifications change only what Composer and
the Navigators show [F12] and are ignored by rooms when nothing asked for
them [F13]. So the driver may always send the truth at the moment a read
shows it (after a confirming read, once at start-up, after an outside
change), and never a state it hopes for.

## 5. Pairing, the Composer side

| # | Case | Rule (A / O / F) |
| --- | --- | --- |
| C1 | How the PIN gets in | O: an action `Enter PIN` with one STRING parameter, password-masked if Composer allows it (F7: an action's password parameter is not persisted); the value goes straight to the TV and is never stored or logged. Rejected: a writable `Pairing PIN` property, because a property value is saved with the project [F7] and would keep a used PIN in backups. UNKNOWN (K5): that a STRING parameter renders and arrives on Composer Pro 3.4.2 (CUSTOM_SELECT did, F7) |
| C2 | Order of the clicks | O: `Pair TV` (starts, the PIN appears) then `Enter PIN` within 90 s; `Enter PIN` with no session open says "Click Pair TV first"; `Cancel Pairing` ends a session [TV PR1 to PR7] |
| C3 | Two Composer users, or two devices, pairing at once | A: one open session per device; a sibling holding the same serial is named [L9, TV PR5] |
| C4 | `Forget Pairing` | O: deletes the token from the store (the TV keeps its entry, said in the message); the device stops keyed traffic and shows "Not paired". F: forgetting by itself |
| C5 | Pairing state across an update, restart or delete | A: [L2, L6, TV PR13]: the session is not persisted, a flag is; one cancel at late init or on delete |
| C6 | The token never appears anywhere | F: logs (Debug Mode included), properties, Last Action, events, Discussions posts; only "paired on 2026-12-05 as Control4" (the date of the pairing) is shown |
| C7 | The `DEVICE_ID` | A: drawn at first init, persisted, mirrored read-only (section 2.1); never shared with the VM prototype or another device |
| C8 | Pairing lost | A: [TV PR11]; event Pairing Lost so programming can notify someone. O: `Pair TV` |

## 6. Dealer settings

| # | Case | Decision |
| --- | --- | --- |
| D1 | `Power On Delay (s)` (AWOL's PT design): hold the proxy `ON` for a Control4 power-on by N seconds after the confirming read | Owner Q13. A Quick Start power-on is fast, so the need is smaller than a projector's; if shipped, the same rule as AWOL: never earlier than the evidence, cancelled (never sent late) by an `OFF` or lost evidence, and only after a Composer check shows a held `ON` is safe (AWOL PTK1) |
| D2 | `Input Switch Delay (s)`: extra wait before the first input set of a power-on | Recommended (it answers [TV P7] without code changes if SmartCast steals the screen later than V6 shows); 0 to 30, default 0 |
| D3 | `<power_delay>`, `<power_command_delay>` | Not relied on: undocumented [F23] |
| D4 | A delay property empty at first init, or holding a non-number | A: read as 0; out of range clamps; logged (AWOL PE1) |
| D5 | A delay changed during a power-on | A: read once when the `ON` arrives and kept with it (AWOL PE2) |
| D6 | A poll-interval property | F: not offered; the cadences are the contract's, with their reasons [TV section 8], so a dealer cannot make the TV wedge by polling it every second |

## 7. What Composer shows, and the programming surface

Read-only rows (free to change later): `Driver Version`, `Status`, `Power
State`, `Current Input`, `Volume` (level, mute), `TV` (model, serial, cast
name, firmware, API version), `Address` (address:port, how found, the
previous one), `Pairing`, `TV Settings` (Power Mode; power-on input),
`Inputs` (one line per Control4 input: the TV's input and custom name, the
bound device), `Last Action`, `Attention`, `Client Id` (the `DEVICE_ID`,
not secret).

Writable rows (frozen in name and type from the first release):
`Find And Follow Address` (On/Off), `Debug Mode` (house convention), and
the owner's choices among `Input Switch Delay (s)` and `Power On Delay
(s)`.

Actions (free to change): `Pair TV`, `Enter PIN`, `Cancel Pairing`,
`Forget Pairing`, `Find TV`, `Use This Address`, `Use This TV`, `Use
Previous TV`, `Refresh`, and the sibling's Q2, Q3 and Q5 offers if the
owner wants them.

| # | Item | What a later change breaks | Decision |
| --- | --- | --- | --- |
| P1 | Events (fixed ids, `FireEvent`) | removing one or changing its id breaks programming [F4] | v1: Turned On Outside Control4, Turned Off Outside Control4, Input Changed Outside Control4, Power On Failed, TV Not Answering, TV Answering, Pairing Lost; ids and names frozen |
| P2 | Variables (id by `AddVariable` order) | removing, renaming, retyping or reordering [F4, F19] | few, added in init in a fixed order, from persisted values (T6) |
| P3 | Conditionals | a renamed conditional or LIST item no longer matches [F19] | static (dynamic ones are 4.1 only [F24]); for example "TV is answering", "TV is paired" |
| P4 | Commands and their parameters | removing or renaming breaks lines [F4] | v1 declares only what a dealer elsewhere would use; the proxy's own commands cover power, input and volume |
| P5 | The proxy's own commands, events and variables | fixed by the proxy type [F4] | `tv` |
| P6 | A device deleted while lines name it | not documented | the manual: never delete to fix |

## 8. Timers and persistence

| # | Case | Decision |
| --- | --- | --- |
| T1 | What survives a restart | properties, store, `PersistData`, bindings, programming, variable ids [F1, F6]; not timers, transfers or Lua tables. Persist only: identity, port, token (encrypted), `DEVICE_ID`, the last observed state (to compare at start), an open-pairing flag, the address record (pending, ever, caps), the Debug Mode deadline; never a desired state to re-apply at start |
| T2 | Callbacks after `OnDriverDestroyed` | a generation number on every timer and `C4:url` callback; stale ones return |
| T3 | A power-on interrupted by an update | A: resumed until its deadline after `DIT_UPDATING` (owner Q9, AWOL's owner said yes); dropped with Last Action after `DIT_STARTUP` |
| T4 | Values of an older shape | one schema version key; known shapes migrated forward; a failed read never deletes the token or the identity |
| T5 | A newer store read by an older release | unknown fields and versions ignored, never rewritten or deleted |
| T6 | Variables after a restart | ids kept; values passed to `AddVariable` from the persisted last state, so no change and no event at start |
| T7 | A read right after a write | may miss it [F6]: values kept in memory, the store read at start only |
| T8 | Polling timers after a restart | rebuilt at late init with the sibling's cadences; `SetTimer` skips missed repeats [API 34_timer/_1-SetTimer.md] |

## 9. Several controllers, remote access, OS versions

| # | Case | Decision |
| --- | --- | --- |
| X1 | Where the driver runs | the primary controller (ASSUMED, AWOL X1); its transfers, queries and Wake-on-LAN leave from there |
| X2 | The TV and the primary controller in different segments | mDNS and Wake-on-LAN do not cross [TV A16]; the typed address works |
| X3 | Remote access (the app away from home) | commands reach Director as local ones do (ASSUMED); the driver itself never uses the internet (the owner's rule) |
| X4 | OS 3.x and 4.x | nothing used changes (F24); minimum OS proposed 3.3.0 (`C4:url` 2.10.5, persistence 2.10.0, `GetBootID` and action `sort_order` 3.3.0); 4.x extras only behind a version test |
| X5 | Several devices on one controller listening for mDNS answers | each search uses its own ephemeral-port connection (the Hue pattern binds one fixed id per driver, HUE discovery.lua); two devices of this driver search independently, at most the caps each |

## 10. Case → automatic, offered, forbidden

| Case | A | O | F |
| --- | --- | --- | --- |
| L1 first add | rows; `DEVICE_ID`; discovery and adoption | `Pair TV` | keyed requests, pairing, Wake-on-LAN |
| L2 update | cancel transfers; one read; report; one pairing cancel if one was open; resume a pending `ON` | — | re-sending the last command |
| L4 capability change | — | with the owner's reboot | — |
| L5 proxy, connection, id changes | — | — | always |
| L6 delete | stop; one pairing cancel | — | power, input or volume commands |
| L7 delete and re-add | finds the TV | `Pair TV` | — |
| L8 second TV | adopts the one unclaimed | — | `SINGLETON_ID` |
| L9 duplicate device | detect, report on both | the dealer deletes one | disabling either; adopting a claimed TV |
| L11 to L13 restart, reboot, power loss | one read; truthful notifications; events for differences | — | commands at start |
| L14, L15 restore, new controller | identity from rows; "pair again" | `Pair TV` | pairing by itself |
| N1 to N9 address | pending; identity first; follow under gates | `Find TV`, `Use This Address` | a second editable address; keyed requests to unverified hosts |
| R1 to R5 room power and input | desired state; last command wins; read-backs; truthful notifications | `Power On Delay (s)`, `Input Switch Delay (s)` | pretending `ON`; finishing an input change after an `OFF` |
| R6 to R9 volume | bounded runs; latest-wins levels; folded pulses | — | unbounded repeats; queues; retried steps |
| R10 shared TV | obey each command | — | pathing logic |
| R11 audio end point | nothing routed by the driver | the frame (Q11) | touching CEC or ARC |
| R16 outside changes | truthful notifications; events | room follows TV power (later) | driving rooms |
| C1 to C8 pairing UI | one session; cancels; never storing the PIN or showing the token | `Pair TV`, `Enter PIN`, `Cancel Pairing`, `Forget Pairing` | pairing by itself |
| D1 to D6 dealer settings | clamp; read at receipt | the delays | a poll interval |

## 11. What can never change after the first release

Fixed by the first device of the real driver anywhere (a dev-loop scratch
device included, AWOL's V55 rule: measure the frame with probe drivers
first):

1. The file name `vizio_smartcast.c4z` and the proxy `tv` with its binding
   [F4].
2. Every connection's id and definition: the room connection 7000 [F14];
   the video inputs (proposal: 1000 to 1003 HDMI 1 to 4, 1004 component);
   the audio output 4000 first [F14], if the TV's audio out (ARC or
   optical) is declared at all (Q11); the network connection, if the
   Network page shape is chosen (Q16), with a port number the driver then
   ignores [F10].
3. The map from input binding id to TV input `CNAME` (programming and
   pathing name the binding id).
4. `<capabilities>`: `has_audio`, `has_discrete_volume_control`,
   `has_discrete_mute_control`, `has_discrete_input_select`, the channel
   capabilities, and `throttled_vol_ms_rate` (Q15); each later change needs
   the owner's reboot [F5].
5. The tree icon declaration [F20].
6. The script's `jit` attribute [F4].
7. Event ids and names; variable order, names and types; conditional and
   command names, parameters and LIST items; writable property names,
   types and ranges [F4, F19].
8. The persisted keys and the schema version key (T4, T5).

Free to change: actions, read-only rows, descriptions, the documentation.

## 12. Composer checks that remain

Each is one short sitting with a probe package (its own file and driver
name, never the real file's), added to a scratch room by the Windows
session after a backup and deleted afterwards; nothing waits more than a
minute. Standing approval covers every step, and the briefs say so. Checks
the AWOL project runs with the same questions (K1, K3, K4, K5, K10, K11)
are reused when their results exist, not repeated.

| # | Question | Steps | Changes the project? |
| --- | --- | --- | --- |
| K1 | Can the controller speak the TV's TLS? (with TV V4) | Probe action: one `C4:url` GET of deviceinfo at 10.0.2.160:7345 with peer and host verification off; then on; print result codes and the body's serial | adds and deletes one device |
| K2 | Does the TV answer the controller's legacy unicast mDNS query? | Probe action: the Hue driver's query for `_viziocast._tcp.local`; print answers (PTR, SRV port, TXT, A) and the sender on 4.x | as K1 |
| K3 | Does a driver's own address write stick? | AWOL's K3 result; if absent, the same steps on a probe with a static connection | as K1 |
| K4 | What does a `tv` end point receive from a room? | AWOL's K4 result; else the probe as a scratch room's Video End Point: pick source A, B, Room Off, A then Room Off within 3 s; log every `ReceivedFromProxy` with ms | adds and deletes devices and a scratch room |
| K5 | Does an action's STRING parameter render, mask and arrive? | Probe action `Enter PIN` with a STRING parameter (and the password flag): WS types 1234; the probe logs only its length | as K1 |
| K6 | Can two devices of the driver see each other? | Two probe devices: `GetDevicesByC4iName` and a message between them (AWOL AFK1 if run) | as K1 |
| K7 | Does the encrypted store survive a project backup and restore? | Parked: needs a restore; the Hue project's 3.6 test asks the same | yes (a restore) |
| K8 | The slider's real cadence | Probe as a room's audio end point with `has_audio`: drag a Navigator slider; log `SET_VOLUME_LEVEL` times | as K4 |
| K9 | Do `START_VOL_UP` and `STOP_VOL_UP` arrive in pairs from a Navigator and a remote? | as K8: hold, release, hold and walk away; log | as K4 |
| K10 | What happens at a Director start? | Rides with the owner's next reboot (AWOL K10) | no |
| K11 | Two rooms sharing the TV | AWOL K4b, or two scratch rooms with the probe as both end points | as K4 |
| K12 | The audio frame in a room with a receiver | With K8's probe and a generic receiver: which device gets volume with the TV as Video Audio End Point, and with the receiver | as K4 |

## 13. Design rules that follow

1. **The token is encrypted in the store and nowhere else**; everything
   else that identifies the TV or our client is mirrored in read-only rows.
2. **The device is the identity; never delete to fix.** A re-add finds the
   TV but must pair again.
3. **Nothing commands the TV by itself**: not at add, start-up, restore,
   update, address change or delete (one pairing cancel aside).
4. **Control4 decides power, input and volume; the driver makes them land**:
   a desired state, the last command wins, duplicates fold, an `OFF` cancels
   an input step, failures past their deadline are reported.
5. **Notify the truth only**, after a confirming read.
6. **Volume never queues**: levels latest-wins, pulses folded and capped,
   holds bounded.
7. **Rooms are never driven by the driver**; programming on its events does
   that.
8. **Freeze the frame first** (section 11), with probe drivers, before the
   first device of the real file exists.
9. **Survive every restart quietly**: variables from persisted values,
   events only for real differences, a generation number on every callback,
   a schema-versioned store that tolerates older and newer shapes.
10. **Every UNKNOWN is settled by a check before the contract relies on
    it**; K1, K2 and K5 come first, because transport, discovery and
    pairing rest on them.

## 14. Decisions for the owner

Numbering continues after the sibling's Q1 to Q7; each becomes an issue
labelled `question`.

- **Q8 (2.1).** Keep the token only in the encrypted store (a restore that
  loses it, or a new controller, costs one `Pair TV` and a PIN), or also in
  a password property that travels with backups? Recommended: encrypted
  store only, with the non-secret identity mirrored in rows.
- **Q9 (L2, T3).** Finish a Control4 power-on that a driver update
  interrupted, up to its deadline? Recommended: yes (as the AWOL owner
  chose); never after a Director restart.
- **Q10 (L11).** If Director replays an `ON` at start-up while the TV is off,
  ignore an `ON` in the first 30 s after a controller start (the AWOL
  guard), or obey it? Recommended: the guard, so a power cut at night does
  not switch the TV on; K10 may retire it.
- **Q11 (R11).** The audio frame: is the TV ever a room's audio end point
  (its own speakers, `has_audio` with discrete volume and mute), and is its
  audio output declared for an ARC return to a receiver? ARC on VIZIO sets
  is reported to need CEC, which conflicts with "nothing relies on CEC".
  Recommended: declare `has_audio` with discrete volume and mute (a TV
  without its own speakers costs nothing: the room's end point is the
  dealer's choice), and declare output 4000 only if the owner wants ARC with
  CEC on for that purpose; decided before the first device (section 11).
- **Q12 (R6, R19).** Hold limits: a volume hold as one step per answered
  request, capped at 50 steps or 15 s; navigation holds give one press.
  Recommended as written, provisional until K9 and the sibling's V13.
- **Q13 (D1, D2).** Ship `Input Switch Delay (s)` (recommended) and `Power On
  Delay (s)` (only if a K4-style check shows a held `ON` is safe)?
- **Q14 (L6, C5).** On delete, update or restart with a PIN on the screen,
  send one pairing cancel, the only request a delete may send?
  Recommended: yes; it changes nothing but the overlay.
- **Q15 (F15).** `throttled_vol_ms_rate`: keep Control4's default 750 ms
  (omit the capability) unless the sibling's V13 shows a level write takes
  longer than about 400 ms, then raise it. Frozen with the frame.
- **Q16 (section 3).** The address on Composer's Network page (AWOL's shape;
  recommended) or in a property (the Hue shape)?

## Sources

Local (read 2026-12-05): the API, Fundamentals, XML and proxy-protocol files
named in each row; `~/projects/c4-hue-driver/docs/` (`design.md`,
`edge-cases-control4.md`, `composer-remote.md`),
`src/hue_bridge/bridge/discovery.lua`, `src/common/mdns.lua`;
`~/projects/c4-awolvision-driver/docs/` (`edge-cases-control4.md`,
`edge-cases-projector.md`, `address-follow-design.md`,
`power-timing-design.md`, `research/10-projector-migration-edge-cases.md`);
`~/projects/c4-appletv-companion/docs/` (`edge-cases-appletv.md`,
`edge-cases-control4.md`); this repository's `docs/scaffold-design.md`.

Web: the TV-side sources are listed in [`edge-cases-tv.md`](edge-cases-tv.md)
("Sources"); this note cites them only through that note's case ids, except
vizaio's token notes (`VZA §18`,
https://github.com/raman325/vizaio/blob/main/docs/protocol-notes.md).
