<!-- Ported from corytron/c4-appletv-companion@8d4845c README.md -->

# Control4 VIZIO SmartCast TV driver

[![CI](https://github.com/corytron/c4-vizio-smartcast/actions/workflows/ci.yml/badge.svg)](https://github.com/corytron/c4-vizio-smartcast/actions/workflows/ci.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/corytron/c4-vizio-smartcast/badge)](https://scorecard.dev/viewer/?uri=github.com/corytron/c4-vizio-smartcast)
[![Changelog](https://img.shields.io/badge/changelog-CHANGELOG.md-blue)](CHANGELOG.md)
[![License](https://img.shields.io/github/license/corytron/c4-vizio-smartcast)](LICENSE)

**Documents:** [Changelog](CHANGELOG.md) · [Current state](docs/status.md) ·
[Design notes](docs/README.md) ·
[Contributing](CONTRIBUTING.md) · [Security policy](SECURITY.md) ·
[Code of conduct](CODE_OF_CONDUCT.md) · [License](LICENSE) and [notice](NOTICE)

> **Work in progress towards a first beta, not yet tested on a TV.** There
> is no release, not even a beta for testers, so do not install anything
> from this repository yet. Version 1 was researched and built on
> 2026-12-05 ([#2](https://github.com/corytron/c4-vizio-smartcast/issues/2),
> pull request [#6](https://github.com/corytron/c4-vizio-smartcast/pull/6))
> and is tested only against an imitation of the TV and of Control4; the
> checks on the author's TV and controller come next, then a first beta.
> [`docs/status.md`](docs/status.md) says where it stands.

A Control4 DriverWorks driver for **VIZIO SmartCast TVs**, meant to be the
best VIZIO SmartCast driver ever made, free and open source, replacing paid
drivers. It talks to the TV over the TV's own API on the local network
(HTTPS), so that Control4 can turn the TV on and off, switch its inputs and
set its volume, and can show what the TV is really doing. The first target
is a 2017 VIZIO E65-E1. One `.c4z` package, `vizio_smartcast.c4z`.
Everything stays on the local network: no cloud account and no internet
access are involved.

An independent personal project for one Control4 home, offered as is. It is
not affiliated with, endorsed by or supported by VIZIO or Snap One
(Control4); see
[License, trademarks and provenance](#license-trademarks-and-provenance).

## What it does

What version 1 does, as its contract
([`docs/v1-design.md`](docs/v1-design.md)) settles it; the driver's
Documentation tab in Composer
([`src/vizio_smartcast/www/documentation.html`](src/vizio_smartcast/www/documentation.html))
is the full manual for owners and dealers. **Not yet verified on
hardware:** the driver is tested against an imitation of the TV and of
Control4, and the checks on the author's TV and controller are still to
come
([what waits for them](src/vizio_smartcast/www/documentation.html#notyet)).

**In Control4** the device is a TV (Control4's `tv` proxy), in rooms,
Navigators and programming like Control4's own TV drivers:

- **Power on and off** with discrete commands only, each confirmed by
  reading the TV's power state back; Control4 is told the TV is on only
  once the TV says so. A power-on that has not landed after 20 seconds is
  not reported as on: `Status` says why and an event fires. Wake-on-LAN,
  to both of the TV's MAC addresses, when the TV does not answer.
- **Inputs** HDMI 1 to HDMI 4 and Component, chosen by Control4's routing,
  each switch read back.
- **Volume and mute** when the TV is the room's audio end point: the level
  0 to 100 for sliders, steps, held buttons that ramp, discrete mute, all
  read back.
- **The TV's real state** (power, input, the app on screen, volume and
  mute, its power mode) in Composer, on Navigators and in programming; a
  change made with the VIZIO remote, a cast or a CEC device shows within
  about 10 seconds while the TV is on.
- **The remote and the TV's menus**: the arrows, OK, Back, Menu, Info,
  Home, Exit, captions, transport, channel, picture-mode and wide keys,
  digits and typed text; picture mode, blank screen and the sleep timer by
  command.
- **Apps**: launch any of the fifty apps of the built-in list (Netflix,
  YouTube, Prime Video, Disney+, Hulu and more) or any other app by its
  ids; the app on screen is shown. Apps as Control4 sources come in a
  later release.
- **Programming**: 14 events (among them the TV turned on or off, or its
  input changed, outside Control4; went offline; pairing lost; power-on
  failed), 8 variables, 5 conditionals, and commands for all of the above.

**Set-up:**

- Add the device to the TV's room. The driver **finds the TV by itself**
  (mDNS, the way VIZIO's own app does), checks it by its serial number and
  device id, and **follows it** to a new address; a typed address always
  wins, and `Find And Follow Address` switches the automation off.
- **Pair it once:** click `Pair TV`, read the PIN on the TV, run `Enter PIN`
  with it. The auth token the TV hands out is kept in the controller's
  encrypted storage, never in a property, a log or the project, and is
  sent only to an address that has just answered as the paired TV.
- **Quick Start, not Eco:** in Eco (the factory setting) the TV leaves the
  network when off, so nothing can switch it on over the network; in Quick
  Start it stays reachable. The driver shows the TV's `Power Mode`, says
  so when Eco blocks a power-on, and offers a one-click `Use Quick Start
  Mode`; it never changes the setting by itself, because Quick Start
  raises the TV's standby power.
- **Sound:** optical works without CEC; HDMI ARC is the TV's own setting
  and needs its CEC to allow ARC. The driver declares both outputs and
  relies on neither.

**What it never does:** no HDMI-CEC, no IR, no internet, cloud or VIZIO
account; it never pairs by itself (a PIN appears only on a click); it never
sends the remote code that starts the store demo mode on 2017 sets, nor the
power toggle; it never changes the TV's settings, picks a source, or turns
a room on or off by itself; a start-up or an update sends the TV nothing
that changes it.

**Which TVs:** VIZIO SmartCast TVs with the SmartCast interface on port
7345, from 2016 sets on firmware from the March 2018 update onwards to
current models. Written for the author's 2017 E65-E1, where it is first
checked; other models are expected to work, since the driver measures what
each TV offers. Control4 OS 3.3.0 or newer.

## Status and compatibility

Version 1 is built and tested against an imitation of the TV and of
Control4, but does not run on any TV or controller yet: the first checks on
the author's TV and controller come before a first beta.
[`docs/status.md`](docs/status.md) is the one-page current state: what the
house runs, what this repository has built, and what is open. Every open
item is an [issue](https://github.com/corytron/c4-vizio-smartcast/issues);
what each release changed will be in the [changelog](CHANGELOG.md).

### What you need

As the v1 contract ([`docs/v1-design.md`](docs/v1-design.md)) settles it;
testing on hardware may still change it:

- A Control4 controller on **OS 3.3.0 or newer** (3.x or 4.x), and Composer
  Pro. The driver declares 3.3.0 as its minimum: everything it uses is
  older except the order of its actions (`sort_order`), which came with
  3.3.0. The author's controller runs OS 3.4.3; OS 4.x is not yet tested.
- A VIZIO SmartCast TV with the SmartCast interface on port 7345 (2016 sets
  on firmware from the March 2018 update onwards, and later sets), on the
  controller's network segment (across a router only with a typed address,
  without following or Wake-on-LAN), on Ethernet (best) or Wi-Fi, set to the
  **Quick Start** power mode so that it can be switched on over the
  network. The driver is first checked on the author's 2017 E65-E1; other
  models are expected to work.
- No internet access and no VIZIO account.

### Limits

A personal project, offered as is: there is no support obligation, and your
Control4 dealer may not support third-party drivers. Try it on a test
system first and keep a Composer backup.

## Download

There is nothing to download yet. Once there is, the releases will be on the
[Releases page](https://github.com/corytron/c4-vizio-smartcast/releases),
and the newest one, marked **Latest**, will be the one to install.

### What a release contains

Releases will be numbered `X.Y`, tagged `vX.Y` and named; each release's
notes open with what its name means. Every release is built and attached by
the repository's Release workflow
([`release.yml`](.github/workflows/release.yml)) from `main`, never by hand,
and carries the driver and four more files:

- `vizio_smartcast.c4z`: the driver.
- `SHA256SUMS.txt`: the package's checksum.
- `manifest.json`: what was built: `tag` and `version`, `build`, `commit`,
  `built_at`, `dev` (`false` in a release), and the package's `sha256` and
  size.
- `attestations.sigstore.json`: the Sigstore bundle of the build provenance
  the Release workflow signed for the package.
- `vizio-drivers.intoto.jsonl`: the same provenance as in-toto JSON lines.

The **build number** is the integer the driver shows as **Driver Version**
in Composer once installed (Control4 needs an integer there); the release
notes and `manifest.json` name it. A version can be published again as a
newer build: the Release workflow then moves the tag `vX.Y` and replaces the
files, and Driver Version tells the builds apart.

### Verify a download

In the folder that holds the downloaded files, with GitHub CLI 2.102.0 or
newer:

```sh
sha256sum -c SHA256SUMS.txt
gh attestation verify vizio_smartcast.c4z --repo corytron/c4-vizio-smartcast \
  --signer-workflow corytron/c4-vizio-smartcast/.github/workflows/release.yml
```

The first command checks the file against its checksum; the second confirms
that the package was built and signed by this repository's Release workflow,
and fails otherwise. Add `--source-digest` with the `commit` from
`manifest.json` to confirm the commit as well, or
`--bundle attestations.sigstore.json` to check against the attached bundle
instead of the copy on GitHub. Older GitHub CLI versions match
`--signer-workflow` only as a prefix (advisory GHSA-wjmr-j3rp-mh2g). A
package that fails either check was not built by the Release workflow: do
not install it, and report it ([SECURITY.md](SECURITY.md)).

### Prereleases

Prereleases for testers (`X.Y-beta.N`) will be on the same Releases page,
marked **Pre-release**, and may come before 1.0. They are never **Latest**
and their tags never move. Their notes will say how to install one, how to
go back, and how to report with the
[Beta feedback form](https://github.com/corytron/c4-vizio-smartcast/issues/new?template=beta-feedback.yml).

## Install in Composer Pro

Not yet: there is no release to install ([Download](#download)). The
driver's **Documentation** tab in Composer
([`src/vizio_smartcast/www/documentation.html`](src/vizio_smartcast/www/documentation.html))
is the owner's manual: setting up the TV (Quick Start, sound, CEC), adding
the device and pairing it, its connections, properties, actions and
programming, and what still waits for a check on hardware. Install and
update through **Driver > Add or Update Driver or Agent...**.

### Updating

An update goes **in place** onto the existing device through the same
**Add or Update Driver or Agent...** menu. **Never delete and re-add the
device:** its pairing with the TV, its state, its connections and every
programming line that names it go with it.

If Composer asks **Restart Director?**, the new build changes the driver's
capabilities. Answer Yes, then **reboot the controller from System Manager**
(Tools > System Manager): the new code loads only with the reboot, and until
then the device keeps the old Driver Version. The release notes will say
when a release needs this. Builds that change only Lua or connections take
effect at once.

## Documentation

- **In Composer.** The device's Documentation tab is the full manual for
  owners and dealers
  ([`src/vizio_smartcast/www/documentation.html`](src/vizio_smartcast/www/documentation.html)):
  setting up the TV, adding and pairing it, connections and rooms, every
  property, action and programming item, privacy, troubleshooting and
  limits; it ends with the full list of releases.
- **[`CHANGELOG.md`](CHANGELOG.md)**: every release and what it changed.
- **[`docs/status.md`](docs/status.md)**: what runs and what is open.
- **[`docs/`](docs/README.md)**: the design notes behind the driver: the
  contracts, the corner cases on the TV and the Control4 side, and the
  research on the TV's API.

## Help and security

### Reporting a problem

Questions go to
[Discussions](https://github.com/corytron/c4-vizio-smartcast/discussions).
Open an issue with the
[bug report form](https://github.com/corytron/c4-vizio-smartcast/issues/new?template=bug_report.yml),
or the [Beta feedback form](https://github.com/corytron/c4-vizio-smartcast/issues/new?template=beta-feedback.yml)
for a prerelease. They ask for the **Driver Version**, the Control4 OS
version, the TV's model and firmware version, how it is set up, the texts
of the driver's status properties, and the relevant lines of the Lua output
(the device's Lua tab in Composer; **Debug Mode** On if asked, and Off
again afterwards). Replace your LAN addresses and the TV's identifiers (its
serial number and the UUIDs it reports) with placeholders
([CONTRIBUTING.md](CONTRIBUTING.md) lists them), and never paste the TV's
auth token or a VIZIO account.

### Security

Report anything security-sensitive privately, never in a public issue:
[`SECURITY.md`](SECURITY.md) says how, what counts and what is checked
automatically.

## Contributing

Bug reports and pull requests are welcome;
[CONTRIBUTING.md](CONTRIBUTING.md) says what a contribution has to respect,
lists the checks, and has the pull request checklist. Everyone taking part
follows the [code of conduct](CODE_OF_CONDUCT.md).

### Build from source

[`tools/build.sh`](tools/build.sh) packages the driver with Snap One's
public driver packager, which you clone yourself (nothing of Snap One's is
vendored here):

```sh
git clone https://github.com/snap-one/drivers-driverpackager ~/c4-tools/drivers-driverpackager
tools/build.sh          # -> build/vizio_smartcast.c4z and build/manifest.json
tools/build.sh --dev    # development build: dev loop, Lua command window, the dev key; never install or share it as production
```

It needs bash, a full clone of this repository (the build number is the
commit count, so a shallow clone stamps the wrong one; only files git tracks
are packaged), Python 3 and `lxml`, which the packager imports
(`python3-lxml` on Debian and Ubuntu); set
`DP3=/path/to/dp3/driverpackager.py` if the packager lives elsewhere. CI and
the Release workflow fetch the packager at a pinned commit. The package
carries the `LICENSE` and `NOTICE` files. A release build leaves out the
development modules and the `DEV-ONLY` parts of `driver.xml`, and
`tools/build.sh` refuses to package one that still has them.

Lint and tests run on Lua 5.1 with `luacheck`, `busted` and `dkjson` from
luarocks (the versions CI pins are in
[`.github/workflows/ci.yml`](.github/workflows/ci.yml)); the specs run the
driver against a fake DriverWorks runtime (`tests/helpers/fake_c4.lua`).
[`tools/check.sh`](tools/check.sh) runs every check CI runs, on every core;
[CONTRIBUTING.md](CONTRIBUTING.md#checks) lists them and how to install
their tools.

### Repository layout

```
src/common/             the author's shared Lua modules (log, num, dispatch, mdns; devloop for
                        development builds only), staged into the package as common/; build.sh
                        adds build_version.lua, and the dev key to a development build
src/vizio_smartcast/    the driver: driver.lua (the wiring), driver.xml (the tv proxy, connections,
                        capabilities, properties, actions, programming), www/ (the Documentation
                        tab and the icons) and vz/, its modules: the SmartCast client (proto,
                        keys, apps, client, queue, poller), finding the TV (mdns, discovery,
                        identity, address), pairing and the token (pairing, store), the Control4
                        side (tvproxy, inputs, holds, power), Composer and programming (rows,
                        programming, actions)
tests/                  busted specs (spec/), the fake DriverWorks runtime and the loopback network
                        helper (helpers/), the end-to-end scripts (e2e/)
tools/                  fakevizio.py and fakevizio/ (a fake VIZIO TV for the specs and end-to-end
                        runs); e2e_tv.sh (the driver's Lua against the fake TV, on the VM only);
                        icons/ (the icons' renderer and checker); build.sh; check.sh (every
                        check, as CI runs it, plus e2e on the VM) and setup-checks.sh (its
                        tools, the Python ones hash-pinned in requirements-checks.txt); parallel.py
                        (luacheck, busted and the Python tests on every core); lua_limits.py;
                        deploy.py (the house: release download and verification, the deployment
                        record, the brief) and serve_install.py; changelog.py; check_links.py and
                        check_doc_tabs.py; the dev loop (devserver.py, devctl.py); collect.py (the
                        Windows session's screenshots); the GitHub tooling (labels_sync.py,
                        code_scanning_issue.py, gh-discussion.py); the unit tests of the Python
                        tools in tests/; the Windows session's Composer automation (composer/)
deploy/                 house.yaml: the desired state of the author's house
docs/                   status, contracts, edge cases, research, process notes (see docs/README.md)
.github/                the workflows (CI, Release, drift, labels, Scorecard, code scanning triage,
                        Dependabot auto-merge), the labels, the release-note templates, the release
                        names and their meanings, Dependabot's settings, the issue and pull request
                        templates, CODEOWNERS
```

At the top level: [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE),
[`CHANGELOG.md`](CHANGELOG.md), [`CONTRIBUTING.md`](CONTRIBUTING.md),
[`SECURITY.md`](SECURITY.md), [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md),
[`CLAUDE.md`](CLAUDE.md) (the working rules of the AI sessions that
build and test the driver) and the settings of luacheck (`.luacheckrc`),
busted (`.busted`), ruff (`ruff.toml`) and gitleaks (`.gitleaks.toml`).

### How a change reaches the house

The author's house is the one installation, and it is run from the
repository ([`docs/cicd-gitops-design.md`](docs/cicd-gitops-design.md)):

1. A change is a pull request that closes an issue. Four checks must pass
   before it can merge: *Lint and test (Lua 5.1)*, *Build the .c4z
   packages*, *Tooling checks (shell, Python, XML, workflows)* and *Secrets
   and private data*; the branch must be up to date with `main` and every
   review conversation resolved. `main` takes nothing else, and the rule
   binds the maintainer too.
2. A release is cut from `main` by the Release workflow (Actions ▸ Release ▸
   Run workflow ▸ version, or a pushed `vX.Y` tag on a commit of `main`): it
   lints, tests, builds, writes the notes from `CHANGELOG.md`, and attaches
   the package, the checksum, the manifest and the attestations described
   above.
3. [`deploy/house.yaml`](deploy/house.yaml) says which release and build the
   house should run; today it says `release: none`, since no build of this
   driver is meant for the house yet. Changing it is a pull request of its
   own.
4. The `house` environment on the repository's
   [Environments page](https://github.com/corytron/c4-vizio-smartcast/deployments/house)
   records what was actually installed. A workflow compares the two and keeps
   one issue labelled `deploy` open while they differ.
5. `python3 tools/deploy.py start` downloads the release, verifies the
   checksum, the manifest and the attestations, records the deployment and
   writes a brief; the author's Windows Composer session installs the
   package from the GitHub release URL through *Add or Update Driver or
   Agent...* (the controller has no install API, so this click is never
   automatic); `python3 tools/deploy.py done` records the result, which
   closes the issue.

What the house runs is therefore read off the Environments page, not off
this file.

## License, trademarks and provenance

Licensed under the **Apache License, Version 2.0**; see [`LICENSE`](LICENSE)
and [`NOTICE`](NOTICE). The software is provided "AS IS", without warranties
or conditions of any kind. It is meant to turn a TV on and off and change
its inputs and volume through a Control4 controller; try it on a test
system first, keep a Composer backup, and understand that your dealer may
not support third-party drivers.

VIZIO and SmartCast are trademarks of VIZIO, Inc. Control4, Composer and
DriverWorks are trademarks of Snap One, LLC. This project is not affiliated
with, endorsed by or supported by VIZIO or Snap One; "for VIZIO SmartCast
TVs" describes compatibility and nothing more, and no logo of VIZIO or Snap
One is used.

How the driver speaks to the TV is learned from the author's own TV and
from public notes and open-source projects, each cited where it is used; no
code or text of theirs, and nothing of VIZIO's, is copied here. Composer Pro
and DriverWorks are licensed by Snap One to Control4 dealers; the driver is
written against Snap One's DriverWorks documentation as published on
GitHub, and nothing from Snap One's SDK repositories (code, libraries or
documentation text) is included here. The shared modules in `src/common/`
are the author's own, shared with his other Control4 drivers under the same
license.

Written by Cory Fair with AI pair-programming (Anthropic's Claude, through
Claude Code; see the `Co-Authored-By` trailers in the history). The
copyright is Cory Fair's.
