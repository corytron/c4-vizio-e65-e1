<!-- Ported from corytron/c4-appletv-companion@8d4845c docs/status.md -->

# Status of the VIZIO SmartCast TV driver (2026-12-05)

The single page that says what is built, what runs on the house, and what is
open. Contracts and design notes keep their history; where they and this
page disagree about the present, this page and the code win.

**The project is at its scaffold (#1).** Nothing of it runs on the house;
there is no release. The repository holds the tooling, the workflows, the
process documents and a skeleton driver that talks to no TV
([`scaffold-design.md`](scaffold-design.md)). The v1 contract, with its
research and edge cases, comes next.

## What runs on the house

- **Nothing of this project.** `deploy/house.yaml` says `release: none`,
  and no deployment is recorded, so the drift workflow opens no issue.
- **Controller:** OS 3.4.3 (the Hue project's diagnostics of 2026-10-26),
  managed with Composer Pro 3.4.2 on the Windows machine.
- **The TV:** the driver's first target, a 2017 VIZIO E65-E1, on the
  controller's network. Its addresses, serial number and identifiers stay
  in `local/`, which git ignores.

## What the repository holds

- The scaffold (#1): the checks (`tools/check.sh`, the four required CI
  jobs), the build (`tools/build.sh`, one package,
  `build/vizio_smartcast.c4z`), the release and deploy tooling
  (`.github/workflows/release.yml`, `tools/deploy.py`,
  `tools/serve_install.py`), the dev loop (`tools/devserver.py`,
  `tools/devctl.py`, `src/common/devloop.lua`), the GitHub tooling, the
  Windows session's Composer automation (`tools/composer/`), and the
  process documents listed in [`README.md`](README.md).
- The skeleton driver, `src/vizio_smartcast/`: a combo driver with no proxy
  yet, showing Driver Version and Debug Mode, with the dev-loop hook in
  `--dev` builds and a Documentation tab that says it is not ready.

## What is open

Every open item is a GitHub issue on
[corytron/c4-vizio-smartcast](https://github.com/corytron/c4-vizio-smartcast/issues),
on project board 6 "Vizio SmartCast driver".

- **#1, the scaffold:** the port of the process from the owner's other
  drivers; once merged, branch protection with the four checks,
  Discussions, CodeQL default setup and the Scorecard workflow, the labels,
  and the repository made public.
- **The v1 contract:** the `tv` proxy and its bindings, the minimum OS, the
  TV's API as the driver uses it, pairing, and the corner cases on both
  sides, before any code.

## Decided

- The driver talks to the TV's local HTTPS API only: no cloud, no VIZIO
  account, and IR never as the primary control.
- One package, `vizio_smartcast.c4z`; Composer name "VIZIO SmartCast TV",
  manufacturer "VIZIO", creator "corytron (community)".
- Releases carry a codename per X.Y, in `.github/codenames.json`, empty
  until the first build of 1.0 or a 1.0 beta.
