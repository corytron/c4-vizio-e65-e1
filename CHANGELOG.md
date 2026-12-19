# Changelog

Every release of the VIZIO E65-E1 driver for Control4
(`vizio_e65_e1.c4z`), newest first, with what changed since the release
before it, written for the people who install and use it. A version X.Y is
the GitHub release tagged `vX.Y` and has its own name, which every build of
it keeps; the release notes say what the name means. A version can be
published as several builds: the build number is the commit count of the
released commit and the Driver Version that Composer shows for the device,
and a newer build of a version replaces the files of its release. Unreleased
collects what the next release changes. Prereleases for testers
(X.Y-beta.N), development builds and builds installed only for tests are not
listed; what a prerelease brought is in the release that follows it.

## Unreleased

## 1.2 "Teen Groot", build 80 (2026-12-19)

### Added
- **Debug Mode `On for 30 days`**: debug logging that turns itself Off after
  30 days instead of 4 hours, to catch a problem that happens rarely. A
  Director restart keeps the time that was left.

### Changed
- The README and the security policy name 1.2 "Teen Groot" as the current
  release; they still said 1.1.

## 1.2 "Teen Groot", build 74 (2026-12-08)

### Changed
- **The TV's Eco power mode is not supported**: use Quick Start. The
  driver still tries Wake-on-LAN for a TV in Eco, but power-on in Eco is a
  best effort, not tested or fixed when it misbehaves (#54).

### Fixed
- **Power-On Failed no longer fires for an Eco-mode TV that is still
  waking**: a power-on that meets the TV's shutdown waits for its network to
  go quiet before waking it, and allows the wake its time (#42, #46).
- **A TV turned on by its own remote is seen sooner**, so a room OFF right
  after it turns the TV off instead of finding it "already off" (#40, #43).
- **Updating the driver while the TV turns off** finishes the power-off
  instead of reporting the TV on and muted (#41).
- **Control4's input and mute for the TV** are right after an update made
  while the TV was off, or after a power-on that was cancelled (#45, #54).
- **One power key per command**: an OFF, input change and OFF in quick
  succession no longer press POWER_OFF twice (#44).
- **A failed power-off no longer tells Control4 the TV is on** while it is
  going quiet in Eco mode (#54).
- **Volume and mute right after a slow power-on** are kept for the TV
  instead of refused, when the power-on waits for an Eco-mode wake and Power
  On Delay holds it too (#56).
- **No extra power key** when quick power commands overlap a key the TV
  answers late (#56).
- **A power-off that fails because the TV stays on** tells Control4 the TV
  is still on, also right after a driver update (#56).
- **Control4's input for the TV** follows a change made at the TV right
  after Control4 switched inputs, and after a power-on that Control4 asked
  for during the first 30 s after a Director restart (#54).

## 1.1 "Baby Groot", build 43 (2026-12-06)

### Changed
- **Navigator's TV remote**: Guide opens SmartCast Home and Input opens
  the TV's own input picker; Menu, Cancel (back) and Info work as before.
  The custom button bar of 1.0 is gone: on the Control4 phone app it left
  the remote's top row empty (#24).

### Fixed
- **The room's volume slider** reads the TV's level when the room selects
  the TV, instead of 0 (#29).
- **Control4's input and volume for the TV** are right again a few seconds
  after the driver is updated, instead of reading no input and 0 (#23).

## 1.0 "Groot", build 37 (2026-12-06)

### Added
- **A Control4 TV for the VIZIO E65-E1**: the driver
  `vizio_e65_e1.c4z`, listed in Composer as **VIZIO E65-E1**, takes
  Control4's `tv` proxy, so the TV goes into rooms, Navigators and
  programming like Control4's own TV drivers. It talks only to the TV, over
  the TV's own HTTPS interface on the local network: no internet, no cloud
  or VIZIO account, no IR and no HDMI-CEC. Control4 OS 3.3.0 or newer. Made and tested for the E65-E1 only (#2, #9).
- **Inputs** HDMI 1 to HDMI 4 and Component, each its own discrete input
  chosen by Control4's routing and read back from the TV;
  `Input Switch Delay (s)` sets how long after a power-on the input is set.
  An HDMI input carries its sound with the picture, so Composer lists HDMI 1
  to 4 once, as video inputs, and only Component has a separate audio input,
  as in Snap One's sample TV driver (#2, #19).
- **Volume and mute** when the TV is the room's audio end point: the level
  from 0 to 100 for sliders, single steps, held buttons that ramp, and
  discrete mute, all read back from the TV (#2).
- **Power on and off** with discrete commands only, each confirmed by
  reading the TV back: Control4 is told the TV is on only once the TV says
  so: on in about 3 seconds and off in about 2.5 on the E65-E1 in Quick
  Start, which the `Use Quick Start Mode` action sets on a click; when the
  TV does not answer, the driver sends Wake-on-LAN to its wired and Wi-Fi
  MAC addresses. Mute and input changes the TV shows while switching on or
  off are not reported as changes. A power-on that has not landed after 20 seconds is reported
  with its reason and fires `Power-On Failed`. `Power On Delay (s)` holds
  Control4's "on" for a source that needs the TV settled first (#2).
- **Navigator buttons** made for this TV: a button bar with Home
  (SmartCast Home), Settings (the TV's settings menu), Back, Info and one
  button per HDMI input, which switches the TV straight to it. Guide opens
  SmartCast Home and Input opens the TV's input picker (#24).
- **The full remote key set**: the arrows, OK, Back, Menu, Info, Home,
  Exit, captions, play, pause, fast forward and rewind, channel, picture
  mode and wide keys, the digits and typed text, from Control4 remotes when
  the room sends them to the TV and from programming (#2).
- **Finds the TV by itself and follows it**: with `TV Address` empty, the
  driver finds the TV on the local network (mDNS) and checks it by its
  serial number and device id; when the TV moves to a new address, the
  driver follows it there after the same check. A typed address always
  wins; `Find And Follow Address` Off, or clearing an address the device
  had, stops the searching and following; `Find TV` and `Use This Address`
  pick among several TVs (#2).
- **Pairing from Composer**: `Pair TV` shows a PIN on the TV, `Enter PIN`
  finishes it, `Cancel Pairing` and `Forget Pairing` undo it. The TV's key
  is kept in the controller's encrypted storage, never in a property, the
  log or the project, and is sent only to an address that has just answered
  as the paired TV. The driver never pairs by itself (#2).
- **Status in Composer**: `Status` and `Last Action` say what the driver is
  doing and what to do; `Power State`, `Power Mode`, `Current Input`,
  `Current App`, `Volume`, `TV`, `Pairing`, `Found By`, `TV Identity`,
  `MAC Addresses` and `Inputs` (each input with the source connected to
  it) show the TV's real state; the actions `Refresh`, `Test Connection` and
  `Diagnostics` (a report without private data) help with a problem (#2).
- **Programming**: 14 events (among them the TV turned on or off, or its
  input changed, outside Control4; went offline; pairing lost; power-on
  failed; address changed), 8 variables, 5 conditionals, and commands to
  launch any of fifty built-in apps or any other app by its ids, send a
  key, type text, set the volume, set the picture mode from the TV's own
  list (each input keeps its own), blank the screen and light it again,
  set the sleep timer, restart the TV where its menu offers it (found by
  its exact name, "Reboot TV" on the E65-E1, never a reset), and select an
  input directly (#2).
- **Icons**: the TV's own picture, a crisp low-poly drawing of a slim flat
  panel on two feet, in Composer and on Navigators, drawn for each size
  Control4 asks for (#2).
- **Documentation tab**: the manual for owners and dealers in Composer:
  setting up the TV (Quick Start rather than Eco, sound, CEC), adding,
  finding and pairing it, connections and rooms, every property, action and
  programming item, privacy, troubleshooting and limits (#2).

### Known limits
- **Not yet tested on a real TV or in Composer**: so far the driver is
  tested against an imitation of the TV and of Control4. The checks on the
  author's 2017 E65-E1 and his controller come before the first release;
  what waits for them is marked "Not yet verified" in the Documentation tab
  (#2).
- A TV in Eco power mode (the factory setting) leaves the network when off:
  the driver wakes it by Wake-on-LAN (the E65-E1 woke in about 6 seconds,
  even over Wi-Fi), learns that it is off only from its silence, and cannot
  tell it from a TV that is unplugged; Quick Start is the better setting
  (#2).
- Apps are launched by programming commands; apps as Control4 sources come
  in a later release (#2).
