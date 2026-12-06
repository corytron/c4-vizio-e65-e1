<!-- Ported from corytron/c4-appletv-companion@8d4845c docs/release-checklist.md -->

# Release checklist: what a build must pass before it is called good

Written 2026-12-05 with the scaffold (#1)
([`scaffold-design.md`](scaffold-design.md)), from the Hue project's release
checklist ([corytron/c4-hue-driver](https://github.com/corytron/c4-hue-driver),
`docs/release-checklist.md`), adapted to one TV driver. The owner's rule:
after any code change that is more than a text, test for functional
regressions on the dev loop **and** on the real system before the code is
called good. Three passes, in this order (then section 4 once after each
firmware update of the TV, and section 5 once after each controller OS
upgrade); every line is a check with its expected result. Results go into
the build's issue (hardware findings as comments), and
[`status.md`](status.md) sums them up.

**Filled in for v1 on 2026-12-05 (#2).** Section 0, "Naming", "How a
release is cut", "Deploy to the house" and "Prerelease" came complete with
the scaffold: they are its tooling. Sections 1 to 5 were written then as an
outline, and now carry the v1 contract's names and texts (the properties,
actions, events and Status texts of [`v1-design.md`](v1-design.md)
sections 3 to 5, as [`driver-xml-surface.md`](driver-xml-surface.md) and
`vz/rows.lua` spell them); each line names the steps of
[`composer-checklist.md`](composer-checklist.md) that check the same thing
in detail. No pass has run yet: no build of v1 runs on the house, and a dev
build reaches the house only when the coordinator runs probes through the
dev loop, in a scratch room, never as the house's device.

Three rules hold for every pass on the house (`CLAUDE.md`): nothing that
needs more than about a minute of waiting blocks a build (questions only
time answers are left to the real driver's log, or parked for the next major
release); no dev build stays in touch with the TV overnight for a test; and
anything that changes what the TV or the room does (power, input, volume, a
pairing that shows a PIN on the TV, a room turned on or off) runs only after
the owner has said the room is free, one step at a time, and puts the TV and
the room back as it found them.

## 0. On this VM

- `tools/check.sh --strict --only lua-lint lua-test lua-limits e2e shell
  python-lint python-test xml workflows secrets house changelog links
  doc-tabs` passes (every check but `powershell`, which needs `pwsh`; CI
  runs that one, and CI leaves out `e2e`, which needs listening sockets):
  `luacheck src tests tools` clean, `busted tests` green, no Lua function
  over 180 locals or 50 upvalues, the driver's Lua against the fake TV
  (`tools/e2e_tv.sh`) passing, the shell and Python tooling
  clean, every `driver.xml` well-formed, the workflows clean under
  actionlint and zizmor, gitleaks clean over the tree and the history of
  every local ref (branches, tags, stashes, remote-tracking refs: on the VM
  the check reads `git log --all`, so a stale ref holding old history fails
  it until it is removed) and nothing tracked under `local/`,
  `deploy/house.yaml` valid, `CHANGELOG.md` and the codename files valid,
  every link in the Markdown files and the Documentation tab working, and
  nothing in the Documentation tab that runs or fetches from outside the
  package. `tools/setup-checks.sh` first if a tool is missing.
- `tools/build.sh` (release) and `tools/build.sh --dev`: no release package
  holds `common/devloop.lua` or `common/devkey.lua` or a development-only
  module, and no release `driver.xml` a `DEV-ONLY` block (`tools/build.sh`
  refuses to package a release stage that still has one). Each dev package
  has the dev loop, carries the dev key as `common/devkey.lua` and is
  written 0600. Both builds show the 12 actions of v1 (`unzip -p
  build/vizio_smartcast.c4z driver.xml | grep -c '<action>'` is 12); a dev
  build adds only the `Dev Server` property.
  `build/manifest.json` names the build, the commit, `"dev": false` or
  `true`, and each package's checksum and size. Afterwards run
  `tools/build.sh` once more, so that no dev package stays in `build/`.
- `unzip -l build/vizio_smartcast.c4z` lists `LICENSE` and `NOTICE`
  (the Apache License 2.0, section 4), and `unzip -p build/vizio_smartcast.c4z
  www/documentation.html | grep -c '<!-- CHANGELOG -->'` is 0: the
  Documentation tab ends with the changelog rendered in place of its marker
  line.
- No LAN address, MAC address, identifier of the TV (serial number, DIID,
  IFA or any other UUID it reports), SmartCast auth token, pairing PIN,
  Control4 device id, room, cast or project name in `src/`, `docs/`,
  `tools/`, `tests/`: the `secrets` check (gitleaks with `.gitleaks.toml`,
  its `vizio-identity` and `house-subnet` rules among them) covers the
  tree and the history; the placeholders of
  [`scaffold-design.md`](scaffold-design.md), section 2 (TV 10.0.2.160 and
  10.0.2.161, controller 10.0.2.10, VM 192.0.2.7, Windows VM 192.0.2.8,
  serial number `VIZTEST0000000A`, DIID, IFA and other UUIDs
  `00000000-0000-4000-8000-0000000000B1`, auth token
  `Zx-TEST-TOKEN-NOT-REAL`, MAC `00:00:5E:00:53:B1`, Control4 device ids
  9020, 9021 and 9100, rooms "Room A" and "Room B", cast name "Room A TV"),
  RFC 7042's documentation range of MACs, and e-mail addresses at the
  documentation domains are the only ones allowed (`.gitleaks.toml` names
  every exception and why). The owner's own notes and captures of the TV
  stay in `local/`.
- **The frame, before the first install of a version.** What the first
  device on a controller freezes can never be changed afterwards: the proxy
  (v1's `tv` proxy on binding 5001), the connections, the capabilities,
  event ids and names, the order of the variables, conditional and command
  names (Control4's rules for updating released drivers, in the DriverWorks
  Fundamentals' `14_updating_released_drivers/`, which
  [`c4-av-guidelines.md`](c4-av-guidelines.md) carries as rows). Before the
  first install of v1 (its first beta included), and of any later version
  that adds to the frame, every row the v1 contract marks pending is
  settled by its check or left out where adding it later is allowed, in one
  pull request, and a spec compares the frame with
  `driver.xml`, failing on a change or a removal. A build that changes
  `<capabilities>` is deployed with `tools/deploy.py start --note` naming
  the reboot, and the changelog says so for dealers.

## 1. Dev loop on the house (a dev build)

Build the `--dev` package with `tools/build.sh --dev` from the commit under
test and install it through the Windows session the way `CLAUDE.md`
(Deploy) describes for a dev build: served by `python3 -I
tools/serve_install.py build/vizio_smartcast.c4z` (only that file, under a
random path, on port 8098 until it was downloaded; never `http.server` over
`build/` or `build/release/`), briefed with the URL and sha256 it prints,
recorded afterwards with `python3 tools/deploy.py record ... --no-manifest`
(or `--build <N>-dev`) as a development build ("Deploy to the house"
below). The device's `Driver Version` reads `<N>-dev`. `tools/devserver.py`
running (port 8084), the device's `Dev Server` set to the `host:port` it
prints, and `tools/devctl.py status` showing the driver polling
([`dev-loop.md`](dev-loop.md)). Then, through `tools/devctl.py run`, with
the shipped log as the evidence (`Debug Mode` On; the `vizio power:`,
`vizio tvproxy:` and `vizio poller:` lines say what was sent and read). A
dev-loop regression script, `tools/regress.sh`, is not written yet; on the
VM, `tools/e2e_tv.sh` runs the same flows against the fake TV.

1. **Startup.** The driver reaches the TV over its local HTTPS API (port
   7345) with TLS verification off for the TV (departure D1 of
   [`c4-av-guidelines.md`](c4-av-guidelines.md); EC4 K1), and sends
   nothing keyed until the identity read at `TV Address` answers with the
   paired serial number and DIID (v1 D4). `TV` reads the model, firmware
   and interface version (for example `E65-E1, firmware 11.0, API 2.3`),
   `TV Identity` the model and the serial number's last four characters;
   `Power State`, `Current Input`, `Current App`, `Volume` and `Power Mode`
   are filled from the first reads, and those reads switch nothing.
2. **Pairing** (the owner's eyes on the TV; composer-checklist steps 10 to
   14): `Pair TV` shows a four-digit PIN on the TV; `Pairing` reads `PIN on
   screen, run Enter PIN` and `Status` `PIN on the TV: run Enter PIN`.
   `Enter PIN` with the four digits: `Pairing` `Paired`, `Status` `Paired,
   on`. A wrong PIN is said in `Last Action`, and `Enter PIN` can be run
   again while the PIN shows; `Cancel Pairing` takes the PIN off the screen.
   The token appears in no property, no log line and no shipped bundle.
3. **Power from Control4** (steps 22 to 25): an `ON` gives `Status`
   `Turning the TV on`, then `Paired, on`, `Power State` `On` and the event
   Powered On once; an `OFF` gives `Turning the TV off`, then `Paired, in
   standby`, `Power State` `Standby` and Powered Off once. The log shows
   one power key per command, each after a fresh power read, never the
   toggle, and the proxy told `ON` or `OFF` only after the TV's read; the
   driver's state agrees with the screen.
4. **Input** (step 29): a source pick sends `SET_INPUT` for 1000 to 1004;
   the TV shows that input, `Current Input` names it with the bound source
   (for example `HDMI 2 (Apple TV)`), and `INPUT_CHANGED` goes to the proxy
   once, after the read-back. After a power-on the input is set
   `Input Switch Delay (s)` (2 s by default) after the TV reports on.
5. **Volume and mute** (steps 30 to 32), where the TV is the room's audio
   end point: one step per press, a slider ending at its last level, mute
   on and off discrete; `Volume` reads the TV's level and mute (for example
   `35, muted`), and `VOLUME_LEVEL_CHANGED` and `MUTE_CHANGED` come only
   from the read-back. Behind a receiver, the TV receives no volume.
6. **Changes made with the TV's own remote** (steps 37 to 41): power,
   input, volume and mute reach the rows within about 10 s while the TV is
   on (30 s from standby, the poll's cadences, v1 D6); the events Turned On
   Outside Control4, Turned Off Outside Control4, Input Changed Outside
   Control4, Volume Changed, Mute Changed and App Changed fire; no room
   turns on or off and no input is switched back.
7. **The connection** (steps 42 to 47). The network cable out while the TV
   is on: `Power State` `Unknown` after two failed reads, the event Went
   Offline, `Status` `No answer: Eco mode? See Documentation`; back in:
   Came Online, the state read again, nothing replayed to the TV. A new
   address is followed only where the same serial number and DIID answer:
   `Found By` `followed from <old address>`, the event Address Changed, at
   most 3 follows an hour and 6 a day. The TV is read every 10 s while on,
   30 s in standby, 60 s while silent and every second for 15 s after a
   command, and nothing more; the subnet search runs only on `Find TV`, at
   most once an hour.
8. **No error line** in the log through the whole session, and no auth
   token or identifier in any shipped line (the dev loop's redactor,
   [`dev-loop.md`](dev-loop.md#development-commands)).
9. **Ending.** The session ends the same day with no dev build in touch
   with the TV (a release install, or the scratch device deleted as the
   brief says), and `deploy.py record` says what was installed.

## 2. Release build on the house (Windows session, Composer)

Install the release files from the GitHub release through `tools/deploy.py
start` and the brief it writes ("Deploy to the house" below); no "Restart
Director?" unless a capability changed (then the owner reboots the
controller from System Manager). The first install of the driver is not an
update: it adds the driver's device to the TV's room and pairs it once with
the PIN the TV shows (the owner's eyes), in the order of the Documentation
tab's section 4 (composer-checklist steps 6 to 10): the device added, the TV
found by itself (`TV Address` filled, `Found By` `mDNS`), `Pair TV` and
`Enter PIN` with the TV on, `Power Mode` checked for `Quick Start`, the
connections drawn, `Test Connection`. The v1 contract does not settle what
becomes of a device the room already uses for the TV (an IR driver, say):
the owner decides that before the first install. Read:

1. `Driver Version` on every device of this driver = the build (a value
   ending in `-dev` is a development build, not the release); `Debug Mode`
   reads Off (a dev-loop session often leaves it On, and Director keeps the
   value through the release install).
2. The Properties page (step 16): no development-only rows (`Dev Server`,
   between the `DEV-ONLY` markers of `driver.xml`); the rows of v1 section
   3 in their order: `Driver Version`, `Status`, `Last Action`, `Power
   State`, `Power Mode`, `Current Input`, `Current App`, `Volume`, `TV`,
   `Pairing`, `TV Address`, `Found By`, `Find And Follow Address`, `TV
   Identity`, `MAC Addresses`, `Inputs`, `Input Switch Delay (s)`, `Power On
   Delay (s)`, `Debug Mode`. After an update, `Pairing` still reads
   `Paired` (no new PIN asked), and `TV Address`, `Find And Follow
   Address`, `Input Switch Delay (s)` and `Power On Delay (s)` are
   unchanged.
3. The Actions tab (step 17): the 12 actions section 0 counts, in this
   order: Find TV, Pair TV, Enter PIN, Cancel Pairing, Forget Pairing, Use
   This Address, Use Quick Start Mode, Use Last Input At Power On, Restart
   TV, Refresh, Test Connection, Diagnostics.
4. The Documentation tab (step 19) opens, shows the manual and ends with
   the changelog.
5. The Lua tab of the device during the install: no `[ERROR]` line.
6. Connections and programming: every binding and every programming line
   that names the device are still there after the update in place; the
   Programming view lists the 14 events, 8 variables, 5 conditionals and
   14 commands of v1 section 5 (step 18).
7. The update itself switched nothing (step 26): the TV neither turned on
   nor off, no input or volume changed, no room turned on or off. The one
   exception is a power-on the update cut short, which the driver finishes
   (departure D4).

## 3. The owner, at the TV, on a Navigator and a Control4 remote

With the room free, one step at a time:

1. Pick the room's TV source on a Navigator while the TV is off: the TV
   comes on, on the input the room uses, within the 20 s power-on window
   (v1 D7; otherwise `Status` `TV did not turn on: see Last Action` and
   the event Power-On Failed, with no `ON` told to Control4); the screen
   and the Navigator agree.
2. Room Off from a Navigator: the TV turns off, `Power State` reads
   `Standby`, and the Navigator says so.
3. Steps 1 and 2 once more: the main feature works a second time, not only
   once.
4. Another source of the room that goes through the TV: the TV changes
   input, and only that.
5. Volume up and down and mute from the Control4 remote and a Navigator:
   one step each where the TV is the room's audio end point, the slider
   showing the TV's level; behind a receiver, the receiver's.
6. The TV's own remote, power and input: within about 10 s (30 s from
   standby) the Navigator and the device's rows follow, and the "Outside
   Control4" events fire; nothing else in the room turns on or off, since
   the driver never acts on the room.

## 4. After a TV firmware update

The TV may update its firmware by itself while it is off, and an update can
change what the driver relies on: the API's port (7345 on current firmware,
9000 on sets older than the March 2018 update), its paths and answers, the
certificate it presents, the pairing. That any of them changes is assumed
until seen; [`research/01-smartcast-api.md`](research/01-smartcast-api.md)
section 10 lists the differences across firmware eras. Once per new
firmware version, before a build is called good on it (composer-checklist
step 50):

1. Before anyone touches the TV, the device's rows: the `TV` row shows the
   new firmware at the next read, and the driver measures again what the TV
   offers (its port, its input names, its volume interface) and re-applies
   nothing. If the token is refused, `Pairing` reads `Pairing lost` and
   `Status` `Pairing lost: run Pair TV` (the event Pairing Lost), after the
   TV's identity was read again; if another device answers at the address,
   `Status` reads `Not the paired TV there: run Find TV`; if nothing
   answers, `No answer: Eco mode? See Documentation`. None of these is
   reported as the TV being off.
2. The TV's own settings that v1 and its manual name, read by the owner one
   screen at a time: Power Mode (Quick Start; the `Power Mode` row agrees),
   the input at power-on where the set has it (v1 D9), CEC (Disable, or
   ARC Only where the room uses ARC; v1 D13), Auto Power Off, and TV
   Speakers.
3. Sections 1 and 3 on the new firmware, a power-on from off first.
4. The firmware version and the result go into the build's issue and
   [`status.md`](status.md).

## 5. After a controller OS upgrade

Once per new controller OS version, before a build is called good on it:

1. `Driver Version` shows the build (v1 shows no "needs controller OS"
   text: it declares `<minimum_os_version>` 3.3.0 and does not check the
   OS at run time).
2. The controller-side probes again, through the dev loop in a scratch room
   (a throwaway dev device, deleted afterwards): `C4:url` reaching the TV's
   local HTTPS API with verification off (EC4 K1), the TV answering the
   controller's mDNS query (K2), and Wake-on-LAN's broadcast reaching the
   TV in standby. A probe whose result changed is noted with what changed.
3. Sections 1 to 3 on the new OS.
4. The OS version and the result go into the build's issue and
   [`status.md`](status.md).

A build passes when every line reads as expected; anything else becomes an
issue naming the build number ([`status.md`](status.md) "Open" points at
it), and the release waits.

## Naming

- **Versions and tags.** A release is a version `X.Y`, tagged `vX.Y`,
  published as a GitHub release titled `X.Y "<codename>"` with the Release
  workflow's assets: every package of the manifest (today
  `vizio_smartcast.c4z`), `SHA256SUMS.txt`, `manifest.json` and the
  provenance in two forms ("How a release is cut" below). A later build of
  the same version is cut by running the workflow with that version again:
  it moves the tag and replaces the attached files. When a new version
  number starts is the owner's decision. A prerelease is `X.Y-beta.N`,
  whose tag never moves ("Prerelease" below).
- **Codenames.** Each X.Y has a codename, kept by every build and beta of
  that X.Y, in [`.github/codenames.json`](../.github/codenames.json), and a
  public blurb, one line that opens the notes of every build of the X.Y and
  says what the name means, in
  [`.github/codename-notes.json`](../.github/codename-notes.json). Both are
  added in one pull request before the first build of the X.Y, its first
  prerelease included. Both files start as `{}`: the Release workflow
  refuses every version whose X.Y they do not name, so nothing is released
  before 1.0 has its name and blurb. How a name is chosen is the owner's
  rule and never written in the repository.
- **Build numbers.** The driver file carries the build number, the commit
  count, as `Driver Version` (Control4 needs an integer there; a dev build
  shows `<N>-dev`); it is named in the release's `manifest.json`, in the
  release notes (step 4 below) and in `deploy/house.yaml` (`build:`). The
  README names no build and links to the Releases and Environments pages,
  and [`status.md`](status.md) names the build it describes.

**How a release is cut** ([`.github/workflows/release.yml`](../.github/workflows/release.yml); contract
[`cicd-gitops-design.md`](cicd-gitops-design.md), section 5):

1. Merge the code into `main`. Nothing is edited for the release itself.
2. Start the Release workflow: on the repository's Actions page, **Release ▸
   Run workflow**, enter the version (`1.0`, `1.1`, ...). The workflow
   builds `main`'s head and, once the packages are built and attested, tags
   it `v<version>` itself, force-moving an existing tag, in the same run (a
   run that fails earlier leaves the tag where it was). Pushing the tag by
   hand (`git tag -f -a vX.Y -m "X.Y" <commit on main>`, `git push --force
   origin vX.Y`) starts the same build; a tag that is not on `main` is
   refused.
3. The workflow's tag job checks the tag; its test job lints and tests with
   the pinned luarocks tools; its build job, on a fresh runner where no rock
   was installed, builds with read-only access and the pinned packager; its
   publish job, which runs no third-party code, checks what the build job
   handed over, compares every packaged file with the commit, signs the
   provenance and attaches to the release of the tag, creating it when
   missing, with the title and notes written from `CHANGELOG.md` (step 4):
   every package of `manifest.json`, `SHA256SUMS.txt`, `manifest.json` (tag,
   version, build, commit, build time, each package's sha256 and size),
   `attestations.sigstore.json`, the signed build provenance, and
   `vizio-drivers.intoto.jsonl`, the same provenance as in-toto JSON
   lines. A run for a moved tag replaces every file.
4. The release's title and notes come from [`CHANGELOG.md`](../CHANGELOG.md)
   on every run ([`changelog-design.md`](changelog-design.md)): before
   dispatching, make sure its `## Unreleased` entry lists what this build
   changes (a run with an empty entry fails in the build job, before
   anything is published), and for the first build of a new X.Y that its
   codename and blurb are in the two codename files (the workflow's first
   job refuses a run without them, before anything is built). Before the
   first release, read the "What you get" and "Requirements" of
   [`.github/release-notes.md`](../.github/release-notes.md) against the driver and the v1 contract (the
   scaffold wrote them before either existed: what the TV needs, the
   pairing, the minimum OS) and add the OS and Composer
   versions section 2 passed on. Check the release page: five assets with
   one package, the title `<version> "<codename>"`, the notes' first heading
   with this build and the blurb as their first paragraph. After the
   release, the desired-state pull request also runs `python3
   tools/changelog.py stamp --version X.Y --build N --date YYYY-MM-DD`, so
   `CHANGELOG.md` names the build that was published, and the Documentation
   tab ends with the same list.
5. Nothing is built on the VM for an install: the house gets these same
   files, downloaded from the release by `tools/deploy.py start` (next
   section).

## Deploy to the house

The house installation is run from the repository (contract
[`cicd-gitops-design.md`](cicd-gitops-design.md), sections 6 and 7):
[`deploy/house.yaml`](../deploy/house.yaml) is the desired state, a GitHub
Deployment on the environment `house` is the observed state, and the
Composer click stays with the Windows session and is never automatic, since
the controller has no install API. Until the first install the file says
`release: none` and `build: none` (no build of this driver runs on the
house), and with no Deployment recorded that is no drift: the drift
workflow opens no issue. After a release exists:

1. **Say what the house should run.** A pull request edits
   `deploy/house.yaml`: `release:` to the tag, `build:` to the release's
   build number (from its `manifest.json`), `drivers:` to exactly the
   packages of that manifest, `debug_mode: Off`. CI's `house` check
   validates the file offline (`python3 tools/deploy.py validate`;
   `validate --online` also compares `build:` and `drivers:` with the
   release's `manifest.json`); merge the pull request.
2. **The drift issue appears.** On the merge the drift workflow
   (`.github/workflows/drift.yml`) compares the file with the newest
   successful deployment and opens one issue labelled `deploy`, `Deploy
   vX.Y (build N) to the house`, or updates the one already open; it never
   opens a second. Add it to the project board by hand (`gh project
   item-add 6 --owner corytron --url <issue url>`); the workflow's token
   cannot.
3. **Prepare and record the intent.** On the VM, `python3 tools/deploy.py
   start`, with `--note "changes <capabilities>: the owner reboots the
   controller from System Manager after the install"` when the build changes
   a `driver.xml` `<capabilities>` block, and `--supersede` when an earlier
   deployment is still in progress. It downloads `manifest.json`,
   `SHA256SUMS.txt` and every package the manifest names from the release
   into `build/release/<tag>/`, verifies every sha256 against both files;
   that the manifest names this tag, says `dev: false`, and carries the
   file's build and the tag's commit; that the tag's commit is on `main`
   (GitHub's compare of the commit with `main`); and that each package's
   provenance attestation verifies with `gh attestation verify <file>
   --repo corytron/c4-vizio-smartcast --signer-workflow
   corytron/c4-vizio-smartcast/.github/workflows/release.yml
   --source-digest <commit> --deny-self-hosted-runners --format json`, its
   certificate naming `refs/heads/main` or `refs/tags/<tag>` and the tag's
   commit, so the Release workflow and nothing else signed it, from that
   commit and nothing older. It then creates the Deployment with status
   `in_progress` and writes `build/release/<tag>/BRIEF.md` (which names the
   signer and the gh that checked it) and `deployment.json`. A build the
   release does not carry, a manifest whose `tag` is not this tag or whose
   `dev` is not `false`, a commit off `main`, a package without an
   attestation or whose attestation fails, and a deployment of `house`
   still in progress (without `--supersede`) are refused. The check needs
   gh 2.102.0 or newer (2.51.0 to 2.101.0 match only the start of the
   workflow path, GHSA-wjmr-j3rp-mh2g; Ubuntu's own gh has no `gh
   attestation`), and `start` refuses an older one. `--tag` names another
   release than `deploy/house.yaml`'s.
4. **Send the brief.** `BRIEF.md` goes to the Windows Composer session as it
   is ([`composer-remote.md`](composer-remote.md)): the GitHub download URL
   and sha256 of every file, the PowerShell that fetches them into
   `C:\c4-vizio\drivers\<tag>\` and checks them with `Get-FileHash`, the
   Composer steps (Driver ▸ "Add or Update Driver or Agent…", every package
   at once, in place, never delete and re-add a device; "Overwrite Driver or
   Agent?" with "Current version is newer", once per package, answered Yes
   when the house runs a newer dev or feature-branch build), what to read
   back, the note, and the standing-approval sentence. It carries no LAN
   address, MAC address, identifier of the TV or pairing token.
5. **What the Windows session reads back.** Every device's `Driver Version`
   equals the build (a value ending in `-dev` is a development build, not
   the release), and no `Dev Server` row; `Debug Mode` and the other
   properties `deploy/house.yaml` names match it; no `[ERROR]` line in a
   device's Lua tab during the install; and whether Composer asked "Restart
   Director?". If it did, the build changed capabilities: answering Yes
   loads nothing, the owner **reboots the controller from System Manager**
   (it runs elevated; the Windows session cannot operate it), and the
   session reads `Driver Version` again afterwards.
6. **Record the result.** `python3 tools/deploy.py done --devices <count>`
   (with `--note` for anything worth keeping) re-reads the release's
   manifest, refuses when its assets changed since `start`, sets the
   deployment to `success` and closes the deploy issue with a comment
   naming the deployment; `python3 tools/deploy.py failed --note "<what the
   session saw; which build the house still runs>"` sets it to `failure`
   and adds the note to the deploy issue, which stays open. Both read
   `build/release/<tag>/deployment.json`; `--deployment ID` names the
   deployment instead.
7. **Check.** `python3 tools/deploy.py status` exits 0 when desired and
   observed agree (3 on drift, 1 on an error), and the `house` environment
   on the
   [Environments page](https://github.com/corytron/c4-vizio-smartcast/deployments/house)
   lists every install, newest first. [`status.md`](status.md) and the
   README point there rather than naming the build.

An install made any other way is recorded after the fact with `python3
tools/deploy.py record --tag vX.Y --build N --at <ISO 8601 time with
offset, such as 2026-12-20T21:04:00-05:00> --note "..."`, so that the
observed state stays true. Without `--no-manifest` that is the release's
own packages installed by hand: its manifest must carry build N. A build
the release does not carry (a `--dev` build for the dev loop, a
feature-branch build for a hardware test; served by
`tools/serve_install.py`) takes `--no-manifest`, or `--build N-dev` as its
device shows it, and `--commit <sha>` names its commit (before the first
release, `--commit` without `--tag`): it is recorded as a development build
with no package hash, whatever its build number, and `status` and the drift
run show the house off its desired state until a release is installed
again (`CLAUDE.md`, Deploy).

## Prerelease

A prerelease puts a build in a tester's hands, or on the house, before the
release that carries it (contract [`prerelease-design.md`](prerelease-design.md)).
It is built, checked, attested and published as a release is ("How a
release is cut" above), from `main` only. What differs:

1. **Version and tag.** `X.Y-beta.N`: `X.Y` is the version still to come,
   later than every version in `CHANGELOG.md`, and `N` counts from 1, a new
   number for every build a tester gets. Start the Release workflow with
   that version (Release ▸ Run workflow ▸ `1.0-beta.1`): it tags `main`'s
   head `v1.0-beta.1`. The tag never moves, so a version whose tag exists
   fails before anything is built; take the next `N`. A prerelease carries
   its X.Y's codename and blurb; a new X.Y needs both in the codename files
   first, or the workflow refuses it. A prerelease may come before the first
   release, as `1.0-beta.N`: its notes then follow no release, and they
   send a tester back to what the room used for the TV before rather than
   to release files
   ([`prerelease-design.md`](prerelease-design.md#7-a-prerelease-before-the-first-release)).
2. **Changelog.** Nothing changes in `CHANGELOG.md`: the notes come from the
   same `## Unreleased` entry, which holds everything since the last
   release, and a prerelease is never stamped (`changelog.py stamp` refuses
   one); the release lists it all later. An empty `Unreleased` fails the
   run, as for a release.
3. **What GitHub shows.** The release is marked Pre-release and never
   Latest, so `releases/latest` and the README's download links keep serving
   the release (before 1.0 they have none to serve). Check the title,
   `1.0 beta 1 "<codename>" (build N)`, the Pre-release mark, and the
   assets: every package, `SHA256SUMS.txt`, `manifest.json` and the two
   provenance files. The notes come from
   [`.github/prerelease-notes.md`](../.github/prerelease-notes.md): the
   blurb of its X.Y, what it is, the release it follows (or that there is
   none yet), the changes, how to install, how to go back, where to report,
   how to verify, the license.
4. **Feedback.** The tester gets the release page's link. Reports come
   through the "Beta feedback" issue form
   ([`.github/ISSUE_TEMPLATE/beta-feedback.yml`](../.github/ISSUE_TEMPLATE/beta-feedback.yml),
   label `beta-feedback`);
   feedback that arrives another way is filed with the same form, with
   "Reported another way" filled in. A fix is an ordinary pull request, then
   the next beta number.
5. **The house**, when it runs the prerelease too: a desired-state pull
   request sets `deploy/house.yaml` to it (`release: v1.0-beta.1`, its
   build, and `drivers:` exactly the packages of its `manifest.json`), then
   "Deploy to the house" above runs as for a release: the drift issue reads
   `Deploy v1.0-beta.1 (build N) to the house`, and the brief says it is a
   prerelease. Going back to the release is another desired-state pull
   request; before 1.0 the way back is the driver's device removed and
   what the room used for the TV before put back
   ([`prerelease-design.md`](prerelease-design.md#7-a-prerelease-before-the-first-release)),
   which the Windows session does.
6. **The release.** When testing is done, cut `X.Y` itself ("How a release
   is cut"): its notes carry the same `Unreleased` entry, and its
   desired-state pull request stamps `CHANGELOG.md`.
