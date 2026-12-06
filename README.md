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

> **Not ready for use: there is no release yet, so do not install anything
> from this repository.** The project was set up on 2026-12-05. The research
> on the TV's local API and on the corner cases on both sides is under way;
> the driver itself is not written, and no build of it talks to a TV yet.
> This page says what the driver is meant to do;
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

## What it is meant to do

The details, and every name below, are settled by the v1 contract, written
under [`docs/`](docs/README.md) before any code; until then this is the plan,
not the description of a driver.

- **A Control4 TV like Control4's own.** The driver takes Control4's `tv`
  proxy, so the TV sits in rooms, Navigators and programming the way
  Control4's own TV drivers do, and follows Control4's published guidance
  for AV devices.
- **Power, inputs, volume and mute** over the TV's local API, with the TV's
  real state read back from the TV.
- **Paired once**, with the PIN the TV shows; the auth token the TV hands
  out is kept in the driver's encrypted storage on the controller, never in
  a Composer property.
- **Careful automation.** What the driver does on its own (finding the TV
  again after an address change, reconnecting, following the TV's state)
  is decided case by case in its contract, from the corner cases on the TV
  and the Control4 side, before it is built.
- **Local only.** The driver talks to the TV over your own network, never
  through a cloud service or a VIZIO account. IR only where the network
  cannot do the job, and nothing relies on HDMI CEC.

Control4 stays the source of truth: the room's sources, power and volume
are Control4's to orchestrate.

## Status and compatibility

The driver does not run anywhere yet. [`docs/status.md`](docs/status.md) is
the one-page current state: what the house runs, what this repository has
built, and what is open. Every open item is an
[issue](https://github.com/corytron/c4-vizio-smartcast/issues); what each
release changed will be in the [changelog](CHANGELOG.md).

### What you need

Expected, to be confirmed by the v1 contract and by testing:

- A Control4 controller on OS 3.x or 4.x, and Composer Pro. The driver will
  declare a minimum OS version and justify it; the skeleton declares 3.3.0
  as a stand-in. The author's controller runs OS 3.4.3.
- A VIZIO SmartCast TV on the controller's network, on Ethernet or Wi-Fi.
  Which models and firmware versions work is settled by testing.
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

Not yet: there is no release. When there is, the driver's **Documentation**
tab in Composer
([`src/vizio_smartcast/www/documentation.html`](src/vizio_smartcast/www/documentation.html),
which today says that the driver is not ready) will be the owner's manual.
Install and update through **Driver > Add or Update Driver or Agent...**.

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

- **In Composer.** The device's Documentation tab will be the full owner's
  manual (`src/vizio_smartcast/www/documentation.html`); it ends with the
  full list of releases.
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
src/common/             the author's shared Lua modules (log, num, dispatch; devloop for development
                        builds only), staged into the package as common/; build.sh adds
                        build_version.lua, and the dev key to a development build
src/vizio_smartcast/    the driver: driver.lua, driver.xml, vz/ (its modules), www/ (its
                        Documentation tab); a skeleton until the v1 contract
tests/                  busted specs (spec/) and the fake DriverWorks runtime (helpers/)
tools/                  build.sh; check.sh (every check, as CI runs it) and setup-checks.sh (its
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
