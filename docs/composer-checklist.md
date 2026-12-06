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

**A skeleton (2026-12-05), to be completed by the v1 contract.** Ported with
the scaffold (#1) ([`scaffold-design.md`](scaffold-design.md)). The driver
is the scaffold's skeleton (section 4 there): no proxy yet, the properties
`Driver Version` and `Debug Mode`, the dev loop in `--dev` builds, and a
Documentation tab with the changelog at its bottom. Section A holds the
steps that apply to it, and every driver needs them; the section after it
says what the v1 steps will check, and the v1 contract writes them as
numbered steps, with the property names, action names and exact texts to
expect. No build of this driver has been installed yet, so every step is
**Open**.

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
- A quoted property or result text is the exact text to expect; `<…>`
  stands for a value that varies, or for a text the v1 contract has not
  written yet. Where a step does not quote, paste what you see.

The house on 2026-12-05 ([`status.md`](status.md)): nothing of this driver
installed.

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

## To come with the v1 contract

The v1 contract numbers these steps from 6 on, under the sections below, and
adds the rows of the `tv` proxy it gives the driver. The model is the
Composer checklist of the owner's earlier `tv`-proxy driver, whose sections
cover adding the device, its properties, actions and programming, power,
inputs and keys, changes made elsewhere, and offline, address and firmware.

- **B. Adding the device:** the device added to the room the dealer
  chooses (shown in this file as placeholder device ids 9020 for the driver
  and 9021 for its `tv` proxy, room 9100, rooms "Room A" and "Room B"); the
  TV found or its address typed, as the v1 contract decides; the driver
  found in Items ▸ Search as "VIZIO SmartCast TV" (manufacturer "VIZIO",
  creator "corytron (community)"); what becomes of whatever the room used
  for the TV before.
- **C. Pairing:** the pairing started from Composer, the PIN read on the TV
  by the owner and entered as the v1 contract says, the result shown in the
  device's rows; a wrong PIN, or a pairing cancelled on the TV, reported
  plainly; the pairing kept through an update in place and a Director
  restart; the auth token never shown in a property or a log line.
- **D. Properties, actions and programming:** `Driver Version` and `Debug
  Mode`, the status rows the v1 contract adds (the TV's power and input,
  the connection, what needs the dealer's attention), each with its text;
  the actions; the events, variables and conditionals in the Programming
  view.
- **E. Power:** on and off from a Navigator, a Control4 remote and
  programming, by the room's source selection and Room Off; a start or an
  update that switches nothing.
- **F. Inputs and volume:** the input the room picks set on the TV; volume
  and mute where the v1 contract sends them (the TV or the room's
  receiver).
- **G. Changes made elsewhere:** power, input and volume changed with the
  TV's own remote, followed in the device's rows and on the Navigator
  within the time the v1 contract states.
- **H. Offline, address and firmware:** the TV unplugged and back, a new
  address, a firmware update, the pairing refused or removed: what the
  device reads for each, and that it never acts on another TV.

## What to paste back

For each step: the property texts as shown, what the Navigator, the remote,
the TV and the room did, the times where asked, and the Lua output of the
device a step names (its Lua tab in Composer). When something differs from
the expectation, the exact wording matters: it tells us which code path
ran. Replace addresses, MAC addresses, the TV's identifiers (its serial
number, DIID and other UUIDs), Control4 device ids and room and cast names
with the placeholders of [`scaffold-design.md`](scaffold-design.md),
section 2; never paste a PIN or an auth token.
