<!-- Ported from corytron/c4-appletv-companion@8d4845c docs/composer-checklist.md -->

# Composer checklist

What only Composer, a Navigator, a Control4 remote, the TV's own remote or
the TV itself can show, as steps for the owner and the Windows session
([`composer-remote.md`](composer-remote.md)); each step is also a brief for
that session. A **Done** line under a step says when it was checked on the
house and what it showed, in the words of that day; **Open** means it has
not been checked yet. Step numbers never change once written, because
issues and Discussions cite them. What runs on the house and what is open
overall is [`status.md`](status.md); the engineering record behind each
result is the feature's contract under `docs/` and its issue.

**The v1 steps (2026-12-05, #2).** Section A came with the scaffold (#1)
([`scaffold-design.md`](scaffold-design.md)) and every driver needs it.
Sections B to I are the v1 contract's ([`v1-design.md`](v1-design.md)):
adding the device and finding the TV, pairing, the Properties page, actions
and programming, power, inputs, volume, keys and apps, changes made with
the TV's own remote, the TV offline, at another address or after a
firmware update, and update in place and removal. They use the contract's
property, action, event and command names, and fold in the checks the
research left for Composer: the Control4 side's K1 to K12
([`edge-cases-control4.md`](edge-cases-control4.md), section 12), the TV
side's V1 to V19 ([`edge-cases-tv.md`](edge-cases-tv.md), section 10) and
the proxy note's X1 to X5
([`research/02-control4-tv-proxy.md`](research/02-control4-tv-proxy.md),
section 14), each named in the step that settles it. The owner's manual
says the same from the dealer's side (the driver's Documentation tab,
[`src/vizio_smartcast/www/documentation.html`](../src/vizio_smartcast/www/documentation.html)).
No build of this driver has been installed yet, so every step is **Open**.

## Before you start

- **Release builds.** A release reaches the house from GitHub
  ([`release-checklist.md`](release-checklist.md#deploy-to-the-house)):
  `tools/deploy.py start` writes the brief, and the Windows session
  downloads the package of the release from its GitHub URL (checksum
  checked) and installs it (step 1). A development build goes on the house
  only when the developer asks for a test (its `Driver Version` ends in
  `-dev`, step 5), and a release replaces it afterwards.
- **Capability changes need a reboot.** If an install makes Composer ask
  "Restart Director?", answer Yes, but it does not restart Director: the
  device keeps its old capabilities until you reboot the controller from
  System Manager (Tools > System Manager; it runs elevated, so only you can
  operate it). Then choose File » Refresh Navigators. Builds that change
  only Lua or connections take effect at once. Composer has no "Restart
  Director" command of its own.
- **Logs.** A device's Lua output is in its **Lua** tab in Composer. When a
  step asks for it, set that device's `Debug Mode` to On first and back to
  Off afterwards. A release build ships nothing to the VM; a development
  build ships its log to the dev server ([`dev-loop.md`](dev-loop.md)).
- **The TV and the room are the house's.** A step that turns the TV on or
  off, changes its input or volume, turns the room on or off, or pairs (the
  PIN shows on the TV) runs only when you have said the room is free, one
  step at a time, and ends with the TV and the room as they were found. No
  development build stays in touch with the TV overnight for a test.
- **The PIN.** A pairing step needs the owner's eyes on the TV: the owner
  reads the PIN on the screen and gives it for the `Enter PIN` action. The
  PIN appears in no report, issue, Discussion or log; the Windows session
  never reports one, and the driver never shows the auth token.
- **The Programming view** is read from screenshots and a Script's Copy
  All, never by a cross-process list read
  ([`composer-remote.md`](composer-remote.md), rule 19).
- **Steps on a fake TV.** Steps marked *(fake)* run on a scratch device in
  a scratch room against the VM's fake TV (`tools/fakevizio.py`, bound to
  the VM's LAN address 192.0.2.7 on port 7345), never on the house's device
  and never against the house's TV. The scratch device is deleted at the
  end of the sitting (step 52).
- A quoted property or result text is the exact text to expect; `<…>`
  stands for a value that varies, or for a text the v1 contract has not
  written yet. Where a step does not quote, paste what you see.

The house on 2026-12-05 ([`status.md`](status.md)): nothing of this driver
installed. In the steps below the house's device is 9020, its `tv` proxy
9021, its room "Room A" (9100), the TV 10.0.2.160 (serial `VIZTEST0000000A`,
so `…000A`), as everywhere in this repository.

## A. Install and update

1. Driver » "Add or Update Driver or Agent…", select
   `vizio_smartcast.c4z` of the release, Open. For an update, expect
   "Update Succeeded: Drivers or agents were successfully updated:
   vizio_smartcast.c4z" (the text Composer Pro 3.4.2 shows for the owner's
   other drivers), and within a minute every device of this driver showing
   the new `Driver Version`; what Composer shows for the first install is
   recorded at the first install. A right-click "Update Driver" is only for
   reloading the same version ("Versions are equal. Do you want to
   overwrite…?").
   - **Open.**
2. The update is **in place**. Never delete and re-add the device: a
   re-added device has a new device id and an empty store (for this driver,
   once it pairs, that means a new pairing, with the PIN on the TV), and its
   connections and every programming line that names it are gone. Expect
   the device's properties to read as before the update, `Debug Mode`
   unchanged, and the update to switch nothing: the TV neither turned on
   nor off, no input or volume changed, no room turned on or off.
   - **If Composer asked "Restart Director?"**: reboot the controller as
     described under "Before you start", wait until Composer has Director
     again, choose File » Refresh Navigators, then check this step again.
   - **Open.**
3. **The Properties page of a release build.** `Driver Version` reads the
   build number, as on the Releases page, with no `-dev`; `Debug Mode`
   reads `Off`, with the choices `Off` and `On`; there is no `Dev Server`
   row. Set `Debug Mode` to `On` and click the row's Set button, then the
   same back to `Off`: each value stays after the page is reopened.
   - **Open.**
4. **The Documentation tab** opens and shows the driver's manual, and its
   last section before the footer is the changelog, under the heading
   "Changelog", in the form [`changelog-design.md`](changelog-design.md),
   section 3, gives each kind of build: the releases of `CHANGELOG.md`,
   newest first, and above them what this build adds, if anything (for a
   prerelease, `<X.Y> beta <N> "<codename>" (prerelease), build <N>
   (<date>)`). Nothing on the tab loads anything from outside the package.
   - **Open.**
5. **A development build** (only when the developer asks for a test; served
   by `tools/serve_install.py` and installed as `CLAUDE.md`, Deploy, says,
   on a throwaway device in a scratch room until the v1 contract says where
   the device goes): `Driver Version` reads `<build>-dev`, and the
   Properties page has a `Dev Server` row, empty until a brief sets it to
   the dev server's `host:port`; the Documentation tab ends with the
   changelog's `Unreleased` entry as `Unreleased (development build
   <build>)` when that entry lists anything. A release installed over it
   afterwards (step 1) takes the `Dev Server` row away, and `Driver
   Version` loses its `-dev` (step 3).
   - **Open.**

## B. Adding the device and finding the TV

6. **Find and add the device.** In System Design, select Room A; Items ▸
   Search, `VIZIO`. Expect **VIZIO SmartCast TV**, manufacturer "VIZIO",
   creator "corytron (community)", listed as a TV (record how Composer's
   search lists and tags it). Double-click it into Room A. Expect the
   device named "VIZIO SmartCast TV" with the driver's own icon in the
   tree (record what it shows); no `[ERROR]` in its Lua tab; its Room
   Selection connection (7000) bound to the room by Composer, and the
   room's end points: record whether Composer made the new device the
   room's Video End Point and its audio end points, and set the room's end
   points back if it changed them on the house. Record what becomes of
   whatever the room used for the TV before. Nothing that changes the TV
   is sent (with `Debug Mode` On the Lua output shows at most an mDNS
   search and identity reads).
   - **Open.**
7. **The TV found by itself** (TV on; K2, V1). With `TV Address` empty and
   `Find And Follow Address` `On`, expect `Status` `Searching for the TV`,
   then `Connecting to the TV`, and within about 10 s: `TV Address`
   `10.0.2.160`, `Found By` `mDNS`, `TV Identity` `E65-E1 …000A`, `TV`
   `E65-E1, firmware 11.0, API 2.3` (or the firmware the TV reports),
   `MAC Addresses` the wired and the Wi-Fi MAC, `Pairing` `Not paired`,
   `Status` `Not paired: run Pair TV`, `Last Action` `<…>` naming the TV
   found. Record the seconds from the add to `TV Address`. If nothing is
   found, record `Status` and repeat the observation once with the TV in
   standby (V1: whether the TV answers mDNS in standby) before typing the
   address (step 8).
   - **Open.**
8. **The controller speaks the TV's HTTPS** (K1, V4). The identity read of
   step 7 (or of a typed `10.0.2.160`, if step 7 found nothing) succeeded:
   with `Debug Mode` On the Lua output shows the deviceinfo read answered,
   with certificate checks off for the TV's address only, and no TLS
   error. Record the time of one read. If it fails, paste the error line:
   the frame waits on it.
   - **Open.**
9. **Find TV.** Actions ▸ Find TV: `Last Action` `<…>` lists the one TV
   (model, cast name, `…000A`, `10.0.2.160`, held by this device); the
   log lists the same; `TV Address` unchanged; the TV unchanged. The
   action goes on to the subnet scan by itself only when mDNS found no TV,
   or not this device's TV (it then connects to every address of the /24
   on port 7345, at most once an hour): on the house, where step 7 found
   the TV by mDNS, expect no scan in the Lua output. Then Use This Address
   with `Address` empty: it takes the only TV found, `TV Address` stays
   `10.0.2.160`, `Last Action` `<…>`.
   - **Open.**

## C. Pairing

Every step here shows a PIN on the TV: the owner at the TV, the room free.

10. **A wrong PIN first, then the right one** (V5, K5; TV on). Actions ▸
    Pair TV. Expect within about 2 s the PIN at the top of the TV's screen
    (the owner says when), `Pairing` `PIN on screen, run Enter PIN`,
    `Status` `PIN on the TV: run Enter PIN`.
    Record how Composer shows the `Enter PIN` action's `PIN` parameter (a
    text field, masked or not, K5). Run `Enter PIN` with a wrong four
    digits: `Last Action` `<…>` naming a wrong PIN; record whether the PIN
    stays on the TV. Then `Enter PIN` with the PIN the owner reads (Pair
    TV again first if the TV dropped the session; record which): `Pairing`
    `Paired`, `Status` `Paired, on`, and within about 10 s `Power Mode`
    (`Quick Start` expected), `Current Input`, `Current App`, `Volume` and
    `Inputs` filled. The Lua output, `Debug Mode` On, holds neither the PIN
    nor any part of the auth token.
    - **Open.**
11. **The TV's own list** (V17, the owner's look; changes nothing). On the
    TV, Menu ▸ System ▸ Mobile Devices (or wherever 2017 firmware lists
    paired apps): record whether the driver's pairing is listed and under
    which name. Nothing is removed.
    - **Open.**
12. **Cancel Pairing.** Pair TV, then Cancel Pairing: the PIN leaves the
    screen (the owner); `Pairing` back to `Paired`; a keyed read still
    works (`Refresh`: `Current Input` and `Volume` read again), so a
    started and cancelled pairing left the existing token alone.
    - **Open.**
13. **A PIN left alone** (V5; at most about 90 s). Pair TV and enter
    nothing. Record the seconds until the PIN leaves the screen by itself
    or the driver cancels it, and what `Pairing` and `Last Action` say
    then. Cancel Pairing at 90 s if the PIN is still there.
    - **Open.**
14. **Pair TV in standby** (R01 section 1.8, V5; TV off by the VIZIO
    remote first). Pair TV: record whether the screen lights to show the
    PIN and how fast. Cancel Pairing; record whether the TV goes back to
    standby by itself and after how long; if not, the owner switches it
    off with its remote. `Pairing` stays `Paired`.
    - **Open.**
15. **The pairing survives** an update in place (step 1 with the same
    package: "Versions are equal…", overwrite) and the next controller
    reboot (it rides with the owner's next reboot, K10; nobody reboots for
    this step): after each, `Pairing` `Paired` and no PIN on the TV. Then
    Actions ▸ Diagnostics: the report in the Lua output shows the serial as
    `…000A` only, no MAC address, no token.
    - **Open.**

## D. Properties, actions and programming

16. **The Properties page**, in this order: `Driver Version`, `Status`,
    `Last Action`, `Power State`, `Power Mode`, `Current Input`, `Current
    App`, `Volume`, `TV`, `Pairing`, `TV Address`, `Found By`, `Find And
    Follow Address`, `TV Identity`, `MAC Addresses`, `Inputs`, `Input
    Switch Delay (s)` (`2`, 0 to 10), `Power On Delay (s)` (`0`, 0 to 30),
    `Debug Mode`. Only `TV Address`, `Find And Follow Address`, `Input
    Switch Delay (s)`, `Power On Delay (s)` and `Debug Mode` are editable.
    With the Composer window at 1280 px, record any value cut short.
    `Power Mode` reads `Quick Start` or `Eco: network power-on impossible`
    (hidden on a TV that has no such setting).
    `Inputs` reads `HDMI <n>: <bound device> (TV: <the TV's label>)` for
    each input, read after late init (record what an input with nothing
    bound shows).
    - **Open.**
17. **The Actions tab**, in this order: Find TV, Pair TV, Enter PIN (`PIN`),
    Cancel Pairing, Forget Pairing (`Confirm`: `No` or `Yes, forget`,
    default `No`), Use This Address (`Address`), Use Quick Start Mode, Use
    Last Input At Power On, Restart TV, Refresh, Test Connection,
    Diagnostics. Test Connection: `Last Action` `<…>`, the TV unchanged.
    Refresh: the rows read again, the TV unchanged. Use Last Input At Power
    On and Restart TV only where the TV lacks the setting (record which, R01
    step 7): `Last Action` `<…>` saying the TV does not offer it, nothing
    sent; where the TV has them they change the TV and wait for a room-free
    sitting (Restart TV is not run on the house without the owner).
    - **Open.**
18. **The Programming view** under the device (screenshots). Events, in
    this order: Powered On, Powered Off, Turned On Outside Control4, Turned
    Off Outside Control4, Input Changed, Input Changed Outside Control4,
    App Changed, Volume Changed, Mute Changed, Went Offline, Came Online,
    Pairing Lost, Power-On Failed, Address Changed. Variables, in this
    order: `POWER`, `INPUT`, `INPUT_NAME`, `APP`, `VOLUME`, `MUTE`,
    `ONLINE`, `POWER_MODE`. Conditionals: TV is on, Current input (HDMI 1
    to HDMI 4, Component, SmartCast), Current app, TV is muted, TV answers
    on the network. Commands: Launch App (`App`: SmartCast Home, then the
    catalogue), Launch Custom App (`NAME_SPACE` 0 to 255, `APP_ID`,
    `MESSAGE`), Send Key (`Key`: the remote's keys by name, Power On and
    Power Off among them, no demo-mode and no power-toggle entry), Type
    Text, Set Volume (`Level` 0 to 100), Set Picture Mode (`Mode`, the TV's
    own list: `(not read yet: turn the TV on, then run Refresh)` until it
    is read), Blank Screen On, Blank Screen Off, Sleep Timer (`Time`, the
    TV's own list), Select Input (HDMI 1 to HDMI 4, Component), Restart TV,
    Bass and Treble (-12 to 12), Balance (-50 to 50). **X1:** record what
    the `tv` proxy adds of its own (events, conditionals, commands) and
    paste it.
    - **Open.**
19. **The Documentation tab** shows the manual with its 12 sections and
    ends with the changelog (step 4 for the changelog's form).
    - **Open.**
20. **Debug Mode.** Set `On`: the Lua tab shows each request with its
    result and time, serials as `…000A`, no token, no PIN. Set `Off`
    again. (Turning itself off after 4 hours is covered by the specs and
    not waited for.)
    - **Open.**
21. **Use Quick Start Mode** (V3). Read `Power Mode` first and record it.
    Run the action: `Last Action` `<…>`, `Power Mode` `Quick Start`. On a
    TV already in Quick Start the write sets the same value; if the TV was
    in Eco, the owner decides whether it stays in Quick Start (it raises
    standby power; ask before running the action then).
    - **Open.**

## E. Power

Every step here switches the TV: only with the room free.

22. **On from standby, from a Navigator** (K4). `Debug Mode` On. Pick a
    source of Room A. Expect: `Power State` `Standby`, then `On`; `Status`
    `Turning the TV on`, then `Paired, on`; `Last Action` `<…>`; the source's picture on the TV on
    the input the room chose (after `Input Switch Delay (s)`, 2 s); the
    event Powered On once (a test programming line that sets a variable,
    removed afterwards). Record the seconds from the press to the picture,
    and from the Lua output every proxy command Director sent (`ON`,
    `SET_INPUT`, `CONNECT_OUTPUT`, with their times and whether any came
    twice), K4.
    - **Open.**
23. **Off, from the Navigator.** Room Off. Expect `Power State`
    `Standby`; `Status` `Turning the TV off`, then `Paired, in standby`;
    `Last Action` `<…>`; the event Powered Off once. Record the
    seconds and the commands Director sent.
    - **Open.**
24. **From a Control4 remote and from programming:** steps 22 and 23
    again from an SR260 or a Halo and from a programming line, then three
    cycles of a source pick and Room Off with random pauses. Every command
    lands on the first press, and `Last Action` shows each.
    - **Open.**
25. **Commands during a power change.** Room Off while the TV is starting:
    the TV ends in standby, and no Turned On Outside Control4 fires. A
    source pick just after Room Off: the TV ends on, on the room's input.
    - **Open.**
26. **Start-up is silent.** An update in place (step 1) with the TV on,
    and again with it off: the TV does not change; `Last Action` `<…>`
    names the update and the state found. At the owner's next controller
    reboot (K10; nobody reboots for this step): the TV does not change,
    and a power-on Director replays in the first 30 s while the TV is off
    is ignored (contract D12); record any `ON` the Lua output shows then.
    - **Open.**
27. **Power On Delay (s)** set to `5`. A source pick: Control4 is told the
    TV is on 5 s after the TV reports on (the Navigator's power state, the
    Lua output's times); the TV itself is not delayed. Set it back to `0`.
    - **Open.**
28. **A power-on that fails** (optional, only if the owner offers it;
    V16). The owner sets the TV's Power Mode to Eco on the TV and switches
    it off. Pick a source: within 20 s `Status` `TV did not turn on: see
    Last Action` (afterwards `No answer (Eco): use Quick Start Mode` if the
    driver read the Eco setting before the TV went off, else `No answer:
    Eco mode? See Documentation`), `Last Action` `<…>` naming the likely
    cause, the event Power-On Failed, no `ON` to the proxy (the
    Navigator keeps the TV off); the Lua output shows the Wake-on-LAN burst
    (three packets, one second apart, both MACs) and whether it woke the
    TV. Put Quick Start back with Use Quick Start Mode once the TV is on
    (the owner's remote).
    - **Open.**

## F. Inputs, volume, keys and apps

29. **Inputs.** For each source bound to the TV (HDMI 1 to HDMI 4,
    Component, as the house has them), pick it in Room A: `Current Input`
    `HDMI <n> (<label>)` within seconds, the event Input Changed, the
    picture from that source. Rename one input on the TV (the owner, then
    restore): after Refresh the label changes in `Current Input` and
    `Inputs`; the switching does not. A programming line with Select Input
    switches the TV and the room does not follow (expected). An input the
    TV lacks (none on the E65; only if another model is tested) is refused
    with `Last Action` `<…>`.
    - **Open.**
30. **The volume slider** (K8, V9). With the TV as Room A's audio end
    point (record which device is), drag a Navigator's slider up and back:
    `Volume` follows within a second or two of the release and ends at the
    slider's value; the TV's own volume bar agrees (the owner). Record from
    the Lua output the times of the `SET_VOLUME_LEVEL` commands (the
    slider's cadence) and which volume interface the driver used.
    - **Open.**
31. **Volume buttons and holds** (K9). Tap volume up five times quickly:
    five steps, no more after the tapping stops. Hold volume up for 3 s
    and release: one step per answered request while held, none after the
    release. Record whether `START_VOL_UP` and `STOP_VOL_UP` came in pairs.
    Restore the volume.
    - **Open.**
32. **Mute** (X4, V9). `MUTE_ON` twice (it stays on), `MUTE_OFF`,
    `MUTE_TOGGLE` twice: `Volume` `<level>, muted` and back each time, and
    the TV agrees (the owner). Record from the Lua output whether the
    driver used the TV's mute interface or the discrete keys, and whether
    any discrete key toggled.
    - **Open.**
33. **Keys** (X3, R01 step 17; eyes on the screen). From a programming
    line with Send Key, one key at a time on the SmartCast home screen,
    then inside YouTube for the transport keys: record what the screen does
    for each, the keys marked "test" first (SMARTCAST, CC, EXIT, STOP,
    NEXT, PREV, WIDE, INPUT_NEXT). Type Text `abc 123` into YouTube's
    search box. Record which commands a Navigator and an SR260 send to the
    TV device itself, and to which device the room sends the arrows when an
    HDMI source is selected.
    - **Open.**
34. **Apps** (R01 step 12). Launch App Netflix, YouTube and Prime Video,
    one after the other: each opens; `Current App` names it;
    `Current Input` reads the SmartCast input; the event App Changed. Send
    Key HOME: back to the SmartCast home screen. Open an app that is not
    in the catalogue from the TV's home screen (the owner): `Current App`
    `Unknown app (<namespace>/<id>)`; Launch Custom App with those two
    numbers and an empty MESSAGE opens it. A source pick afterwards puts
    the TV back on its HDMI input.
    - **Open.**
35. **Picture mode, sleep timer, blank screen** (R01 steps 18, 19).
    Set Picture Mode `Game`, then back to the mode the TV had (record it
    first). Sleep Timer `30 minutes`, then `Off`. Blank Screen On: the
    picture goes dark, the sound stays, `Power State` stays `On`; Blank
    Screen Off: the picture comes back. Record any refusal in `Last
    Action`.
    - **Open.**
36. **Audio paths** (K12, X5; only where the house has the layout). With
    a receiver in the room: which device gets the room's volume with the
    TV as Video Audio End Point and with the receiver. With a source on an
    HDMI input and the TV's speakers: the source's sound reaches the TV's
    speakers through the HDMI audio input (3000 to 3003). Record the end
    points Composer shows.
    - **Open.**

## G. Changes made elsewhere

The owner uses the TV's own remote; the room free.

37. **The VIZIO remote, power off** while on: within about 10 s `Power
    State` `Standby`, the events Powered Off and Turned Off Outside
    Control4; the room is not turned off (it may still show its source).
    - **Open.**
38. **The VIZIO remote, power on:** within about 30 s (the standby
    cadence) `Power State` `On`, the events Powered On and Turned On
    Outside Control4; nothing switched by the driver.
    - **Open.**
39. **An input change with the VIZIO remote:** within about 10 s `Current
    Input` follows, the events Input Changed and Input Changed Outside
    Control4; the driver does not switch back.
    - **Open.**
40. **Volume and mute with the VIZIO remote:** within about 10 s `Volume`
    follows, the events Volume Changed and Mute Changed; a Navigator's
    slider shows the new level.
    - **Open.**
41. **An app started on the TV** (its home screen, or a cast from a
    phone): within about 30 s `Current App` and the event App Changed.
    - **Open.**

## H. Offline, address and firmware

42. **The network cable out** while the TV is on (room free), then back
    after a minute: `Power State` `Unknown` after two failed reads, the
    event Went Offline, `Status` `No answer: Eco mode? See Documentation`
    (the TV in Quick Start); back in: the event Came Online, the
    state read again, nothing replayed to the TV, no power event.
    - **Open.**
43. **A typed address** *(fake)*. On the scratch device, type `192.0.2.7`
    in `TV Address` with the fake TV running there (its own placeholder
    serial): `Found By` `typed`, the identity learned, `Pair TV` and
    `Enter PIN` with the fake's PIN (read over its control port). Then
    stop the fake and type an address where nothing answers: `Status`
    `<…>`, nothing keyed sent (the fake's log, once it is back), no follow
    while the typed address is pending. Type `192.0.2.7` back: it
    confirms.
    - **Open.**
44. **Another device at the address** *(fake)*. Restart the fake with
    another serial at the same address: `Status` `<…>` naming another
    device, nothing keyed sent there (the fake's log shows no `AUTH`
    header); Use This Address takes it as a replaced TV, after which
    `Pairing` reads `Not paired`. Restart the fake with the first serial
    and Use This Address back.
    - **Open.**
45. **A follow** *(fake)*, only if the fake can answer the controller's
    mDNS query from the VM (else the follow is left to the end-to-end
    harness and this step records why). Move the fake to a second address
    of the VM: within the follow window `TV Address` moves, `Found By`
    `followed from 192.0.2.7`, the event Address Changed, `Last Action`
    naming both addresses, no power event. Move it four times within an
    hour: the fourth move is offered, not followed.
    - **Open.**
46. **Find And Follow Address `Off`** *(fake)*: no search and no follow
    (move the fake again: `TV Address` stays, the identity check still
    holds every keyed request away from a wrong TV). Set it `On` again.
    - **Open.**
47. **Clearing the address** *(fake)*: clear `TV Address`: `Status` `No TV
    found: run Find TV`; no search, no adoption, nothing sent, also after
    the ladder's first steps (a minute); Find TV then Use This Address sets
    it again.
    - **Open.**
48. **Pairing lost** *(fake)*: revoke the fake's token over its control
    port: within one poll `Pairing` `Pairing lost`, `Status` `Pairing
    lost: run Pair TV`, the event Pairing Lost, keyed requests stop (the fake's log); no PIN shown by the
    driver. Pair TV again with the fake's PIN: `Paired`. On the house this
    case is not provoked (it would need the pairing removed on the TV).
    - **Open.**
49. **Forget Pairing** *(fake)*: first with `Confirm` `No`: nothing
    changes. Then with `Confirm` `Yes, forget`: `Pairing` `Not paired`,
    `Status` `Not paired: run Pair TV`, keyed requests stop; the fake still
    lists the pairing (its control port).
    - **Open.**
50. **After a TV firmware update** (when one happens; not waited for, the
    owner's no-long-waits rule): the `TV` row shows the new firmware; steps
    22, 23, 29 and 30 again; record the firmware before and after, and any
    change in the Lua output's port, input names or volume interface.
    - **Open.**

## I. Update in place and removal

51. **An update in place over a paired, working device** (a newer build,
    step 1): the pairing, the properties, the connections and the
    programming lines unchanged; the TV not switched; `Last Action`
    `<…>` names the update. If the release's changelog names a capability
    change: the owner's reboot first (step 2).
    - **Open.**
52. **A second device, then removal** (a scratch device only; never the
    house's device; K6). Add a device of this driver in the scratch room,
    `TV Address` empty, with the house's TV on (the scratch device of steps
    43 to 49 shows the same when it is first added): it does not take the
    TV that device 9020 holds (`Status` and `Last Action` `<…>`, naming
    9020 where the driver can tell; `TV Address` stays empty), and nothing
    in 9020's rows or Lua output changes. Delete the scratch device: the TV
    does not change, and nothing in 9020's rows changes.
    - **Open.**

## What to paste back

For each step: the property texts as shown, what the Navigator, the remote,
the TV and the room did, the times where asked, and the Lua output of the
device a step names (its Lua tab in Composer). When something differs from
the expectation, the exact wording matters: it tells us which code path
ran. Replace addresses, MAC addresses, the TV's identifiers (its serial
number, DIID and other UUIDs), Control4 device ids and room and cast names
with the placeholders of [`scaffold-design.md`](scaffold-design.md),
section 2; never paste a PIN or an auth token.
