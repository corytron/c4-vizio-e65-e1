# Control4 ⇄ VIZIO E65-E1 driver
@~/projects/.c4-shared/CLAUDE.md

Control4 DriverWorks driver for the **VIZIO E65-E1** (2017, SmartCast), only that model (#9: named and branded for it everywhere): free, open source (Apache-2.0, public `corytron/c4-vizio-e65-e1`), replacing paid drivers. It controls the TV over its own local HTTPS API (power, inputs, volume, mute, real state read back) as a Control4 `tv` device that behaves like Control4's own AV devices. Ported from the Hue project (`~/projects/c4-hue-driver`, reference for what this file leaves open).

## Rules specific to this repo
- Standing approval: act and report. Ask only for a real design choice or something needing Cory's hands: **pairing needs Cory (the PIN on the TV's screen)**, the TV's own remote, a look at the screen, a controller reboot from System Manager.
- **No keys or power while Cory may be watching.** Tests that change the TV or the room run only when he has said the room is free, and restore the state they found. Hands-on tests: one ask, wait for done, next. No long test waits (about a minute at most), no overnight connections to the TV.
- **tvsim follows the driver** (Cory, 2026-12-08): every change to power, the poller, the proxy or the address (`vz/power.lua`, `vz/poller.lua`, `vz/tvproxy.lua`, `vz/address.lua`, their wiring in `driver.lua`) is mirrored in the same PR in the tvsim model (`~/projects/gpu-toolkit/gpu_toolkit/tvsim.py`: the torch `Sim` and the C engine; local commits, no remote) and, where it judges, `tests/helpers/tvsim_replay.lua`; then `tools/tvsim.sh --write-fixture` with 0 model errors. Contract: `docs/tvsim-model.md`.
- **No IR as primary control**: IR only where the TV's API cannot do the job, and the contract says why. TV local API only, no cloud, no VIZIO account.
- **Control4 AV guidelines**: checklist `docs/c4-av-guidelines.md`; every feature contract has a "Control4 guidelines" section; a departure only where the TV cannot, with its reason. Lifecycle research goes to `docs/edge-cases-*.md`; a loop between this driver and another is a bug.
- Never invent SmartCast endpoints: verify against a capture (date, model, firmware) or a cited source. Port 7345 on current firmware, 9000 before the 2018 firmware; the TV's certificate is signed by a private VIZIO authority (`SECURITY.md`). Targets: OS 3.x and 4.x, Composer 3.x-era and date-versioned; min OS in `driver.xml` (stand-in 3.3.0, justify in the v1 contract).
- Do not copy VIZIO's materials or another project's code; facts in our own words with source.
- Private notes (house addresses, TV identifiers, tokens, captures) live in `local/` (gitignored); never quote them in a tracked file, issue, PR, commit or Discussion. The `secrets` check fails if git tracks `local/`. A leak in a PR stays in history: check before pushing.
- Composer files on the Windows VM live in `C:\c4-vizio\`. Controller OS 3.4.3.

## Placeholders (`docs/scaffold-design.md` §2)
TV 10.0.2.160 (second set 10.0.2.161), controller 10.0.2.10, VM 192.0.2.7, Windows VM 192.0.2.8, serial `VIZTEST0000000A`, DIID/IFA/UUIDs `00000000-0000-4000-8000-0000000000B1`, token `Zx-TEST-TOKEN-NOT-REAL`, MAC `00:00:5E:00:53:B1`, C4 ids: driver 9020, `tv` proxy 9021, room 9100; rooms "Room A"/"Room B", cast "Room A TV". Ports in use by siblings, never reuse: 8080 to 8083, 8090, 8092 to 8097; ours: 8084 dev server, 8098 install server, 8099 screenshots.

## Commands
- `tools/setup-checks.sh` once, then `tools/check.sh` before every commit (CI's four required jobs; `--strict`, `--only <name>...`). Alone: `luacheck src tests tools`, `busted tests`, `python3 tools/lua_limits.py`, `python3 tools/check_links.py`. `JOBS=N` caps parallelism, `JOBS=1` serial; anything talking to the TV or GitHub stays serial.
- `tools/build.sh` → `build/vizio_e65_e1.c4z`; `--dev` adds the dev loop (never install it as production, never hand it out).
- Dev loop (only with a `--dev` build): `tools/devserver.py` (8084), `tools/devctl.py status|run|set|reload|wait|log|pin|unpin`, `docs/dev-loop.md`. Key `~/.config/c4-vizio-e65-e1/devkey`: never print or commit it.
- Deploy (`docs/cicd-gitops-design.md`): the house runs a GitHub release, never a VM build. Release workflow (version `X.Y` or `X.Y-beta.N`), PR sets `deploy/house.yaml`, `python3 tools/deploy.py start|done --devices N|failed --note|status|record`; send `build/release/<tag>/BRIEF.md` to the Windows session. Off-tool installs: `python3 -I tools/serve_install.py <packages>` (8098), then `deploy.py record --no-manifest`.
- Board: 6 "VIZIO E65-E1 driver" (`gh project item-add 6 --owner corytron --url <issue>`). Code scanning API: `gh api "repos/corytron/c4-vizio-e65-e1/code-scanning/alerts?state=open"`.
- State: `docs/status.md`. Index: `docs/README.md`. Contracts `docs/*-design.md`, edge cases `docs/edge-cases-*.md`, research `docs/research/`, `docs/composer-checklist.md`, `docs/composer-remote.md`.

Layout: `src/vizio_e65_e1/` (vz/, www/), `src/common/`, `tests/`, `tools/`, `deploy/`, `docs/`, `local/`.
