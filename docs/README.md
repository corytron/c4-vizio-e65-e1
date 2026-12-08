<!-- Ported from corytron/c4-appletv-companion@8d4845c docs/README.md -->

# The docs folder

What each file here is for, and whether it describes the driver as it is now
or is a dated record. Every Markdown file of this folder and of
`research/` is listed once.

One rule runs through all of them: [`status.md`](status.md) is the single
page of the present. Every other note keeps its history as written, with
dated "Superseded" or "Current" lines where behaviour changed later. Where a
note and `status.md` disagree about the present, `status.md` and the code
win.

The owner's manual is not here but in the driver, as its Documentation tab
in Composer:
[`src/vizio_e65_e1/www/documentation.html`](../src/vizio_e65_e1/www/documentation.html)
(written from the v1 contract, #2; what still waits for a check on the TV
or in Composer is marked "Not yet verified" there). What each release
changed is in [`CHANGELOG.md`](../CHANGELOG.md); the working rules of the
AI sessions that build the driver are in [`CLAUDE.md`](../CLAUDE.md).

Labels used below: **current** = kept true for the driver and the tools as
they are; **contract** = the specification a piece was built against, with
dated notes where it changed later; **research** = a dated note of what was
found, with its sources; **record** = a dated note that stays as written.

On 2026-12-05 the folder holds the scaffold's documents (#1): the process
of the author's Hue driver
([corytron/c4-hue-driver](https://github.com/corytron/c4-hue-driver)),
ported through his newest single-driver project, as
[`scaffold-design.md`](scaffold-design.md) records; and, from the same day,
version 1's research, edge cases, checklist and contracts (#2). Contracts,
research and reviews are listed here and not on the front page of
`README.md`.

## Start here

- [`status.md`](status.md) (current): what runs on the author's house
  (nothing of this project yet), what this repository has built, what is
  open (with the GitHub issues) and what is decided.
- [`c4-av-guidelines.md`](c4-av-guidelines.md) (current checklist): the
  owner's rule that the driver behaves like Control4's own TVs, as 104 rows
  (T1 to T104), each with its source in Control4's documentation, why an
  owner or dealer would notice, how it applies to the E65-E1, and a status;
  the gaps and contradictions in Control4's documents, the checks the rows
  wait on, and the departures D1 to D6 (section 7). Ported from the AWOL
  projector driver's display checklist. How v1 meets each row is
  `v1-design.md` section 9; the rows' own Status column still reads Open on
  2026-12-05, and moves with the evidence (section 6).

## Feature contracts

Every feature contract has a "Control4 guidelines" section that answers the
AV checklist (`CLAUDE.md`); the header comments of the Control4-side
modules (`vz/tvproxy.lua`, `vz/power.lua`, `vz/address.lua` and the others
of the second build wave) cite the rows each meets.

- [`v1-design.md`](v1-design.md) (contract, 2026-12-05, #2): version 1 as
  built. The 21 decisions D1 to D21 made while the owner was away, signed
  off by him on 2026-12-06 (#7), the frame of `driver.xml` (the
  `tv` proxy, its connections and capabilities, minimum OS 3.3.0), the
  properties, actions, events, variables, conditionals and commands, how
  the proxy's commands and notifications behave, the second build wave's
  owners, the checks for the hardware session, and (section 9) how v1
  meets every row of the AV checklist, with the module that does it and
  the gaps left before the first install. Where the other v1 notes differ,
  this file wins.
- [`smartcast-client-design.md`](smartcast-client-design.md) (contract,
  2026-12-05, #2): the first build wave. The rules every module keeps (one
  request in flight per TV, every change read back, never the power toggle
  or the store-demo key, pairing only on a click) and the interfaces of the
  SmartCast client (`vz.proto`, `vz.keys`, `vz.apps`, `vz.client`,
  `vz.queue`, `vz.poller`), of discovery and identity (`vz.mdns`,
  `vz.discovery`, `vz.identity`) and of the fake TV,
  `tools/fakevizio.py`; section 4 names the rows of the AV checklist the
  first wave meets.
- [`gpu-tools-design.md`](gpu-tools-design.md) (contract, 2026-12-08, #36,
  #37, #38): the tests that use the shared GPU of the development host
  through `~/projects/gpu-toolkit`: SHA-256 and HMAC vectors for the dev
  loop's pure-Lua hashes, fuzz inputs for the mDNS and TV-reply parsers,
  and a Monte Carlo of the power, poll and proxy logic. Never a driver or
  CI dependency; `tools/check.sh`'s `gpu` check runs them on that host.
- [`tvsim-model.md`](tvsim-model.md) (record, 2026-12-08, #38): the model
  that tvsim, the GPU Monte Carlo of the power, poll and proxy logic, runs,
  with every rule's Lua lines, what it leaves out, the six invariants and
  the findings (issues #40 to #46).
- [`driver-xml-surface.md`](driver-xml-surface.md) (contract, 2026-12-05,
  #2): the `driver.xml` text of v1's properties, actions, commands,
  conditionals and events, generated from the Lua tables, with each
  element checked against Control4's XML reference; the specs of
  `vz.programming` and `vz.actions` fail when a fragment, its table and
  `driver.xml` disagree.
- [`icons-design.md`](icons-design.md) (contract, 2026-12-05, #2): the
  TV's own icon in the owner's crisp low-poly style: the Composer pair (16
  and 32 px) and the Navigator set (70 to 1024 px), all declared in the
  first build, the rules every committed PNG keeps, the renderer and the
  checker under `tools/icons/`, and the style's departure from Control4's
  look. The look is the owner's to approve before a release ships it.

## Research

Edge cases are written down here before anything is automated: for each
case what happens, how the driver can tell, and whether the driver acts by
itself, offers a click, or does nothing without one. The v1 contract
decided between the proposals; where a note and the contract differ, the
contract wins.

- [`research/01-smartcast-api.md`](research/01-smartcast-api.md)
  (research, 2026-12-05): the TV's local HTTPS API mapped as far as public
  sources and a few harmless live reads of the E65-E1 allow: transport and
  certificate, pairing, power, the key codes, inputs, volume, apps, the
  settings menu, device information and discovery, differences across
  firmware eras and the traps reported by other projects; each claim marked
  seen live or from sources only. Its section 13 is the ordered list of
  checks for the hardware session.
- [`research/02-control4-tv-proxy.md`](research/02-control4-tv-proxy.md)
  (research, 2026-12-05): the Control4 side: the `tv` proxy, the commands
  a TV receives and the notifications it sends, capabilities, connections,
  input selection, volume ownership, power, Navigators and remotes, where
  the TV's address lives and how it is followed, the minimum OS, Composer
  best practice, and the Composer checks X1 to X5 before the frame freezes.
- [`research/03-commercial-drivers.md`](research/03-commercial-drivers.md)
  (research, 2026-12-05): the paid and free Control4 drivers for VIZIO TVs,
  what they offer and cost, what owners and dealers complain about, what
  other ecosystems do, and what this driver has to do better.
- [`edge-cases-tv.md`](edge-cases-tv.md) (research, 2026-12-05): the TV
  and network side over the years: the address and the TV's identity,
  firmware updates, resets and replacement, power modes, the API's traps,
  pairing, inputs and CEC, the network; per case automatic, offered or
  forbidden without a click, the hardware checks V1 to V19, and the
  questions the v1 contract answered.
- [`edge-cases-control4.md`](edge-cases-control4.md) (research,
  2026-12-05): the Control4 side: the driver's lifecycle (add, update,
  delete, restore, a new controller), the address binding, the room and the
  proxy, pairing from Composer, dealer settings, what Composer shows,
  timers and persistence, what can never change after the first release,
  and the Composer checks K1 to K12.

## Runbooks

How the work is done; each is kept in step with the tools. Ported with the
scaffold (#1).

- [`release-checklist.md`](release-checklist.md) (current): what a build
  must pass on the development machine, on the dev loop, in Composer and
  with the owner at the TV before it is called good, after a TV firmware
  update and after a controller OS upgrade; the frame a first install
  freezes; how a release is named, cut (the Release workflow) and brought
  to the house (`tools/deploy.py`); prereleases. Its hardware passes carry
  v1's property, action and event names and Status texts, and point at the
  Composer checklist's steps; none has run yet.
- [`dev-loop.md`](dev-loop.md) (current): the development loop. A `--dev`
  build of the driver fetches its Lua from `tools/devserver.py` (port
  8084), reloads itself, runs actions queued with `tools/devctl.py` and
  ships its log back, every bundle and command signed with the developer's
  dev key; dev packages reach the Windows session through
  `tools/serve_install.py` (port 8098).
- [`composer-remote.md`](composer-remote.md) (current): driving Composer
  Pro from the development machine through a Claude Code session on the
  Windows machine (UI Automation from PowerShell,
  `tools/composer/Composer.psm1` and `Shots.ps1`, files under
  `C:\c4-vizio\`), the rules every brief carries (the session's own
  rules included: no ListView reads, no project saves), and what was
  learned about Connections and Programming by synthetic drag.
- [`composer-checklist.md`](composer-checklist.md) (current steps, dated
  results): the steps only Composer, a Navigator, a remote or the TV can
  show, with a "Done" line per step: section A, install and update, from
  the scaffold; sections B to I from the v1 contract (#2): adding the
  device and finding the TV, pairing, the Properties page, actions and
  programming, power, inputs, volume, keys and apps, changes made with the
  TV's own remote, the TV offline, at another address or after a firmware
  update, update in place and removal, each folding in the research's checks it settles. No step
  has run.

## Process and tooling

The contracts the scaffold was built against; the tools and workflows
follow them, and each says where its numbers are cited.

- [`scaffold-design.md`](scaffold-design.md) (contract, record of the port,
  2026-12-05, #1): names and numbers (the package, the dev key, the ports
  8084, 8098 and 8099, the Windows folder, the label `vizio-api`), the
  placeholders and private-data rules of a public repository, the checks
  and CI, the skeleton driver, and where every ported file came from.
- [`cicd-gitops-design.md`](cicd-gitops-design.md) (contract, current
  runbook): one check script for the development machine and CI
  (`tools/check.sh`), the four required jobs, the code scanning issue,
  attested releases from `main` (four jobs, every packaged file compared
  with the commit), `deploy/house.yaml` as the desired state of the house
  (`release: none` until the first install), the GitHub Deployment as the
  observed state, the drift issue, `tools/deploy.py`, what is automatic,
  offered or never without a click, and the first install.
- [`changelog-design.md`](changelog-design.md) (contract, current runbook):
  `CHANGELOG.md`'s format, `tools/changelog.py` (the check, the release
  notes, the Documentation tab's changelog, the stamp), the codename files
  and their blurbs, the notes templates and their blocks for a prerelease
  before the first release.
- [`prerelease-design.md`](prerelease-design.md) (contract, current
  runbook): prereleases for testers: versions `X.Y-beta.N` with tags that
  never move, built from `main` like every release, their notes, the house
  on a prerelease, the Beta feedback form, and a 1.0 beta before 1.0.

## Reviews

None yet.

## History

None yet.

## Archive

History moved out of the contracts above (answered decisions, source lists, past test rounds; none is a current rule): [`archive/edge-cases-control4-history.md`](archive/edge-cases-control4-history.md), [`archive/edge-cases-tv-history.md`](archive/edge-cases-tv-history.md), [`archive/c4-av-guidelines-history.md`](archive/c4-av-guidelines-history.md).
