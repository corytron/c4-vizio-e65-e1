<!-- Ported from corytron/c4-appletv-companion@8d4845c SECURITY.md -->

# Security policy

This is a personal project for one Control4 home, offered as is under the
Apache License 2.0. Security reports are welcome all the same and are
handled in good faith, on a best-effort basis.

## Supported versions

**None yet: there is no release** (2026-12-05). Once there is, only the
**latest release** on the
[Releases page](https://github.com/corytron/c4-vizio-smartcast/releases)
is supported: the `vizio_smartcast.c4z` attached to it, identified by the
build number it shows as **Driver Version** in Composer. Older builds get no
fixes; update in place through Composer's *Add or Update Driver or Agent...*
([README, Updating](README.md#updating)). Prereleases for testers
(`X.Y-beta.N`) are not supported versions: what you find in one goes to its
Beta feedback form, or, when it is security-sensitive, privately as below.
Development builds (`tools/build.sh --dev`) are for the developer's own test
system, carry the developer's dev-loop key, and are never supported as a
production driver; their Driver Version reads the build number followed by
`-dev`, so one can be told from the release of the same number.

## Reporting a vulnerability

Please do not open a public issue for anything security-sensitive. Use
GitHub's private vulnerability reporting on this repository (**Security >
Report a vulnerability**, or
<https://github.com/corytron/c4-vizio-smartcast/security/advisories/new>).
If that is not available to you, contact the author privately through his
GitHub profile, [@corytron](https://github.com/corytron), instead of
posting details anywhere public.

Include the build number (Driver Version), the Control4 OS version, the
TV's model and firmware version, what you found and how to reproduce it.
Replace your LAN addresses and the TV's identifiers (serial number, DIID,
IFA) with the placeholders ([CONTRIBUTING.md](CONTRIBUTING.md) lists them).
Never send the TV's pairing auth token, from this driver or any other app:
whoever holds it can control the TV.

## The threat model

The v1 contract settles what the driver sends and accepts; this section is
rewritten when it does. What is known already, from the research that set
the project up and from first reads of the author's own TV, is what the TV
itself offers and what the driver is meant to do with it. The research notes
under `docs/research/` carry the sources.

### What the TV offers

A VIZIO SmartCast TV takes commands over a REST API on the local network
(HTTPS on port 7345; port 9000 on sets older than the 2018 firmware), and
protects it only partly:

- **HTTPS that cannot be verified.** The TV presents a certificate signed by
  a private VIZIO authority that is in no trust store and that the TV does
  not send, with a name that is the platform's, the same on every set of a
  family, never the TV's address. The controller therefore cannot verify it:
  the driver has to switch off the checks of the certificate's chain and
  name for this TV, as every client of this API does. The connection is
  encrypted, but anything on the local network that can take over the TV's
  address can pose as the TV and read what the driver sends, the auth token
  included. Pinning the certificate would not tell one set from another of
  the same family. This is a limit of the TV, written down here, not a
  vulnerability of the driver; a network you do not trust is not a place for
  this TV's API, whatever drives it.
- **Pairing.** A client pairs once: it asks the TV to start, the TV shows a
  PIN on screen, the client sends the PIN back, and the TV answers with an
  auth token that the client sends with every request after that. Pairing
  always needs someone who can read the PIN on the screen, and the driver
  starts it only on a click. Anyone on the network can ask the TV to start a
  pairing and put a PIN on its screen (the API answers that request without
  a token, even in standby); published advisories describe guessing the PIN
  and unauthenticated privileged endpoints on sets of the driver's first
  target's age, which only VIZIO's firmware can fix.
- **Reads without a token.** Some state (the device information and the
  power state, among others) answers without a token; most control needs
  it.
- **Discovery is not authenticated.** The TV announces itself over mDNS and
  SSDP, which anyone on the network can imitate. The driver is meant to use
  announcements only to find an address.

So whoever holds the auth token can do with the TV whatever the API allows
(power, inputs, volume, apps) until the TV forgets its pairings; without
it, someone on your network can do only what the TV allows anyone on the
network, which is the TV's own threat model, not this driver's.

### What counts already

- **The auth token.** A release build is meant to keep it only in the
  driver's encrypted persistent storage on the controller, never in a
  Composer property, and never to show it back: not in the Lua output
  (Debug Mode On included), not in a status line or an error text, not in a
  request to anything but the paired TV. Any way to read it out of a release
  build, or to make it pair, re-pair or replace its pairing without a
  click, is a vulnerability.
- **What the driver talks to.** A release build is meant to talk to the TV
  and nowhere else: discovery queries on the controller's own network
  segment and their answers, and HTTPS requests to the address where the TV
  was found, or to the address the dealer typed. Nothing goes to VIZIO, to
  a cloud service or anywhere on the internet. Once the v1 contract names
  the hosts, ports and requests, a way to make a release build talk to
  anything else, send the token anywhere but the TV's address, or open a
  port on the controller that the contract does not name counts.
- **What the driver does to the TV and to rooms.** It turns the TV on and
  off, switches its inputs and changes its volume as Control4 asks and by
  the contract's rules. A way to make it act on a TV or a room it was not
  given, or repeat a command in a loop, counts.
- **What the driver accepts from the network.** Anything on the local
  network can answer a discovery query, and, since the certificate cannot be
  verified, anything that takes over the TV's address can answer a request.
  What the driver takes in is to be bounded before it is used (sizes,
  nesting, numbers) and cleaned before it reaches a Composer row or the log,
  so that an answer cannot forge a log line. A crafted announcement or
  answer that crashes or hangs the driver, or that it lets through
  unbounded, counts.
- **What reaches the driver from inside Control4.** Control4 does not tell
  a driver which driver sent it a command, so any driver in the same
  project, or programming, can send the device commands, and the driver
  cannot authenticate them. The controller, and whoever can change its
  project in Composer, are inside the trust boundary. Composer's actions
  run only when they arrive as Composer sends them (`LUA_ACTION`); a bare
  command of the same name runs nothing. No command may read out the auth
  token or make the driver send a request of the caller's choosing to the
  TV.
- **The development loop.** Development builds (`--dev`) fetch driver code
  from a developer's machine (`tools/devserver.py`, port 8084, plain HTTP on
  the LAN) and run actions queued with `tools/devctl.py`. The controller
  acts only on bundles and command lists signed with HMAC-SHA256 under the
  developer's dev key, which never crosses the wire, and the server's admin
  token is new at every start; but each development package carries the
  key, so a development package is never handed to anyone and never
  installed as the production driver. A development or test package is
  served to the controller only for the one download of its install, from a
  temporary folder under a random path (`tools/serve_install.py`). A
  release build carries none of it: not the dev-loop module, the key, the
  development commands or the development-only parts of `driver.xml`, and
  `tools/build.sh` refuses to package a release build that still has one,
  or a call that opens Composer's Lua command window; a release build
  locks that window when it starts (`C4:AllowExecute(false)`), since
  Director leaves it open otherwise. A released package that carries any
  of it, a release build whose Lua command window runs code, or a way to
  make a release build fetch or run code from the network is a
  vulnerability.
- **Private data leaving the house.** The TV's addresses and identifiers
  and its auth token are the owner's. The project's
  own tooling refuses LAN addresses, MAC addresses, e-mail addresses and
  passwords and the TV's identity and auth token written beside their name
  in what it posts to GitHub
  (`tools/gh-discussion.py`, `tools/deploy.py`), the screenshot tooling in
  what it lets out of the Windows machine (`tools/composer/Shots.ps1`), and
  the `secrets` check in the repository. A way past any of them counts.
- **The release packages.** A package attached to a release that was not
  built and attested by the Release workflow from `main`, or a way to make
  that workflow build from anything else, counts.

Not covered here: Control4 OS, Composer Pro and Director belong to Snap One;
the TV, its firmware and its API to VIZIO. Report problems in them there.

## What is checked automatically

Set up with the repository on 2026-12-05; [`docs/status.md`](docs/status.md)
says which of it is switched on today.

- **Secrets and private data.** Every pull request and every push to `main`
  runs `gitleaks` with the repository's rules (`.gitleaks.toml`) over the
  working tree and the git history of the commit under test; locally,
  `tools/check.sh` runs the same rules over the tree and the history of
  every local branch and tag, and fails if git tracks anything under
  `local/`, where the author keeps his private notes, captures and pairing
  tokens. A real key, token, private key, LAN address, MAC address, TV
  identity (DIID, IFA, serial number) or auth token, e-mail address, or
  password or serial number written beside its name fails it. GitHub's secret
  scanning and push protection are on as well.
- **The Documentation tab.** Composer shows the driver's Documentation tab
  in a web view, so the `doc-tabs` check (in `tools/check.sh` and CI's
  tooling job) refuses a script, a frame, an embedded object, an `on…=`
  attribute, or a source or stylesheet that is not a relative path in it.
- **Code scanning.** GitHub's CodeQL default setup scans the Python tooling
  and the workflows on every pull request, every push to `main` and weekly,
  and OpenSSF Scorecard's findings land beside them on the Security tab.
  After each push to `main` the code scanning triage workflow waits for the
  scans of that commit and keeps one issue labelled `security`, *Code
  scanning: N open alert(s) on main*: opened when alerts appear, updated
  when the set changes, closed when none remain. It never dismisses an
  alert: the maintainer fixes each through a pull request or dismisses it
  with its reason, and checks secret scanning alerts separately, since the
  workflow's token cannot read them. CodeQL has no Lua support: the driver
  is covered by luacheck and the busted specs.
- **Pinned dependencies.** Every GitHub Action in the workflows is pinned to
  a full commit SHA. Dependabot proposes updates once a week, grouped, no
  sooner than 7 days after an upstream release (its cooldown; security
  updates are not delayed), and Dependabot security updates are on. Action
  updates merge on their own once the four required checks pass; updates of
  the Python check tools, pinned with the sha256 of every file in
  `tools/requirements-checks.txt`, are reviewed by hand. Snap One's packager
  and the luarocks tools are pinned in the workflows (a commit, exact
  versions) and moved by hand after reading their changes.
- **OpenSSF Scorecard** rates the repository's practices (pinned actions,
  branch protection, token permissions, signed releases) on every push to
  `main`, when branch protection changes, and weekly:
  <https://scorecard.dev/viewer/?uri=github.com/corytron/c4-vizio-smartcast>.
- **Build provenance.** The Release workflow checks the tag, lints and tests
  in one job, and builds the package from a clean checkout in another,
  which installs none of the lint and test tools; all of them have
  read-only access. A last job, which runs no third-party code, compares
  every packaged file with the commit it was built from, then signs one
  build-provenance attestation for the package; the bundle is also attached
  to the release as `attestations.sigstore.json`, and its in-toto envelope
  as `vizio-drivers.intoto.jsonl`. Verify a download with

  ```sh
  gh attestation verify vizio_smartcast.c4z --repo corytron/c4-vizio-smartcast \
    --signer-workflow corytron/c4-vizio-smartcast/.github/workflows/release.yml \
    --source-digest <commit> --signer-digest <commit> --deny-self-hosted-runners
  ```

  where `<commit>` is the `commit` from the release's `manifest.json`, and
  check the checksum against `SHA256SUMS.txt`. The two digests tie the
  package to the commit it was built from and to that commit's own Release
  workflow. Use GitHub CLI 2.102.0 or newer: `--signer-workflow` is what
  makes the Release workflow the only accepted signer, and older versions
  either lack it or match only the start of the workflow's path
  (GHSA-wjmr-j3rp-mh2g). `tools/deploy.py start` runs the same check before
  an install on the author's house, checks that the tag's commit is on
  `main`, and refuses a package that fails any of it. A package that fails
  either check was not built by this repository's Release workflow: do not
  install it, and report it.

## What to expect

A personal project: no service level, no bounty. The author reads reports
as soon as he can, confirms receipt, and fixes a confirmed problem in a new
build on the Releases page, with a release note saying what changed. You are
credited there if you want to be. Please allow a reasonable time before
publishing details.
