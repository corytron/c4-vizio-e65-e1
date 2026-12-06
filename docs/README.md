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
[`src/vizio_smartcast/www/documentation.html`](../src/vizio_smartcast/www/documentation.html)
(until the v1 contract it says that the driver is not ready). What each
release changed is in [`CHANGELOG.md`](../CHANGELOG.md); the working rules
of the AI sessions that build the driver are in [`CLAUDE.md`](../CLAUDE.md).

Labels used below: **current** = kept true for the driver and the tools as
they are; **contract** = the specification a piece was built against, with
dated notes where it changed later; **research** = a dated note of what was
found, with its sources; **record** = a dated note that stays as written.

On 2026-12-05 the folder holds the scaffold's documents (#1): the process
of the author's Hue driver
([corytron/c4-hue-driver](https://github.com/corytron/c4-hue-driver)),
ported through his newest single-driver project, as
[`scaffold-design.md`](scaffold-design.md) records. Contracts, research and
reviews are listed here and not on the front page of `README.md`.

## Start here

- [`status.md`](status.md) (current): what runs on the author's house
  (nothing of this project yet), what this repository has built, what is
  open (with the GitHub issues) and what is decided.

## Feature contracts

None yet: the v1 contract comes first. Every feature contract has a
"Control4 guidelines" section that answers the AV checklist (`CLAUDE.md`).

## Research

None yet. Edge cases are written down here before anything is automated:
for each case what happens, how the driver can tell, and whether the driver
acts by itself, offers a click, or does nothing without one.

## Runbooks

How the work is done; each is kept in step with the tools. Ported with the
scaffold (#1); the hardware passes are skeletons until the v1 contract.

- [`release-checklist.md`](release-checklist.md) (current): what a build
  must pass on the development machine, on the dev loop, in Composer and
  with the owner at the TV before it is called good, after a TV firmware
  update and after a controller OS upgrade (the hardware passes name what
  to check and wait for the v1 contract's texts); the frame a first install
  freezes; how a release is named, cut (the Release workflow) and brought
  to the house (`tools/deploy.py`); prereleases.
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
  show, with a "Done" line per step; the install steps are written, the
  TV's are a skeleton until the v1 contract; no step has run.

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
