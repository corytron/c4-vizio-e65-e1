# c4-av-guidelines: history moved out of `c4-av-guidelines.md`

Moved from [`c4-av-guidelines.md`](../c4-av-guidelines.md) on 2026-12-08 to keep that contract under 40 KB; current decisions stay there. Nothing here is a current rule.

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

## 8. What was not carried over from the display checklist

| AWOL rows | Topic | Why not here |
|---|---|---|
| A66 | Light-source hours, laser warnings, error status | A projector's; the TV reports no such counters (section 2). |
| A3, A72 (departure D2) | Ignoring an `ON` in the first 30 s after a Director start | Not carried as a rule at the port: whether to keep that guard was this project's open question EC4 Q10 (row T76 covers start-up). **Superseded 2026-12-05:** v1 decision D12 keeps it, as this checklist's departure D4 (section 7). |
| A11 (departure D5) | A d-pad hold as one press on the `projector` proxy | The `tv` proxy documents the `STOP_` forms (T11). |
| A23 (departure D6) | TV capability names under the `projector` proxy | This driver uses `tv` (T1). |
| A76 to A77's PJLink specifics, AF rules on ARP confirmation and UDP 4352 sharing | PJLink search and notifications | The TV announces itself by mDNS with its MACs and device id; its identity is read over HTTPS (T96, T97). |
