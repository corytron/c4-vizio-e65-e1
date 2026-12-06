<!-- Ported from corytron/c4-appletv-companion@8d4845c docs/status.md -->

# Status of the VIZIO SmartCast TV driver (2026-12-05)

The single page that says what is built, what runs on the house, and what is
open. Contracts and design notes keep their history; where they and this
page disagree about the present, this page and the code win.

**Version 1 is built and waits for its first hardware session (#2, pull
request #6).** It was researched, specified and built on 2026-12-05
([`v1-design.md`](v1-design.md)), and is tested against an imitation of the
TV (`tools/fakevizio.py`) and of Control4 (`tests/helpers/fake_c4.lua`)
only: no build of it has talked to a real TV or been installed in
Composer. Nothing of it runs on the house, and there is no release and no
beta. Pairing waits for the owner, because the PIN shows on the TV's
screen.

## What runs on the house

- **Nothing of this project.** `deploy/house.yaml` says `release: none`,
  and no deployment is recorded, so the drift workflow opens no issue.
- **Controller:** OS 3.4.3 (the Hue project's diagnostics of 2026-10-26),
  managed with Composer Pro 3.4.2 on the Windows machine.
- **The TV:** the driver's first target, a 2017 VIZIO E65-E1, on the
  controller's network. The research read it live on 2026-12-05
  (unauthenticated reads, a TLS handshake, one mDNS query and the first
  pairing calls, [`research/01-smartcast-api.md`](research/01-smartcast-api.md)
  appendix A); the driver itself has not talked to it. Its addresses,
  serial number and identifiers stay in `local/`, which git ignores.

## What the repository holds

- **The scaffold** (#1, merged with pull request #3): the checks
  (`tools/check.sh`, the four required CI jobs), the build
  (`tools/build.sh`, one package, `build/vizio_smartcast.c4z`), the release
  and deploy tooling (`.github/workflows/release.yml`, `tools/deploy.py`,
  `tools/serve_install.py`), the dev loop (`tools/devserver.py`,
  `tools/devctl.py`, `src/common/devloop.lua`), the GitHub tooling, the
  Windows session's Composer automation (`tools/composer/`), and the
  process documents listed in [`README.md`](README.md).
- **The v1 driver** (#2, pull request #6), `src/vizio_smartcast/`:
  - `driver.xml`: the `tv` proxy on binding 5001, the connections (HDMI 1
    to 4 and Component in, Optical, HDMI ARC and Analog out, the room),
    the capabilities, the icons, minimum OS 3.3.0, and the properties,
    actions, events, conditionals and commands of `v1-design.md` sections
    3 to 5 ([`driver-xml-surface.md`](driver-xml-surface.md));
    `driver.lua` wires the modules.
  - The SmartCast client, the first build wave
    ([`smartcast-client-design.md`](smartcast-client-design.md)):
    `vz/proto.lua`, `vz/keys.lua` and `vz/apps.lua` (the requests, the key
    table, fifty apps), `vz/client.lua` and `vz/queue.lua` (one request in
    flight, coalescing, every change read back), `vz/poller.lua` (every
    10 s while on, 30 s in standby, 60 s while silent, every second for
    15 s after a command), `vz/mdns.lua`, `vz/discovery.lua` and
    `vz/identity.lua` with `src/common/mdns.lua` (mDNS, the identity check
    by serial number and device id, the subnet search on a click only).
  - The Control4 side, the second build wave (`v1-design.md` section 7):
    `vz/tvproxy.lua`, `vz/inputs.lua` and `vz/holds.lua` (the proxy's
    commands, notifications from the TV's state only, the input map, held
    buttons); `vz/power.lua` (the power sequence, Wake-on-LAN, held inputs
    and off, the start-up guard, resuming a power-on an update cut short,
    Power-On Failed); `vz/pairing.lua`, `vz/store.lua` and
    `vz/address.lua` (pairing on a click, the token in the encrypted store,
    the `TV Address` property, finding and following the TV);
    `vz/rows.lua`, `vz/programming.lua` and `vz/actions.lua` (the Composer
    rows, the events, variables, conditionals and commands, the actions).
  - The icons: seven PNG files under `www/icons/`, rendered by
    `tools/icons/render_tv.py` and checked by `tools/icons/check_icons.py`
    ([`icons-design.md`](icons-design.md)).
  - The Documentation tab, `www/documentation.html`: the manual for owners
    and dealers, with "Not yet verified" wherever a hardware check is
    pending.
- **The tests:** a busted spec per module (`tests/spec/vz_*_spec.lua`) on
  the fake DriverWorks runtime; the fake TV, `tools/fakevizio.py` and
  `tools/fakevizio/` (an E65-E1 as the research describes it: HTTPS with a
  certificate whose authority it never sends, pairing with a PIN, Quick
  Start and Eco, inputs, volume, apps, the settings menu, mDNS, and faults
  on request), with its unit tests; and the end-to-end run,
  `tools/e2e_tv.sh` with `tests/e2e/`: the driver's real Lua against the
  fake TV over the VM's loopback (the transport, the client and poller,
  discovery, and the driver's own flows through `driver.lua`). The
  end-to-end run is the `e2e` check of `tools/check.sh`, on the VM only,
  not in CI.

## What is open

Every open item is a GitHub issue on
[corytron/c4-vizio-smartcast](https://github.com/corytron/c4-vizio-smartcast/issues),
on project board 6 "Vizio SmartCast driver".

- **#2, v1**, carried by pull request #6 (open).
- **The hardware session**, when the owner is at the TV, one step at a
  time: the ordered checks of
  [`research/01-smartcast-api.md`](research/01-smartcast-api.md#13-what-to-verify-on-hardware-once-paired)
  section 13 (pairing with the PIN on screen, the power state against a lit
  or dark panel, whether starting a pairing wakes the panel, power-on from
  standby by key and by Wake-on-LAN, the key codes the sources disagree
  on, the settings menu for power mode, power-on input, sleep timer, blank
  screen, tone and restart, mDNS in standby, the volume slider's rate),
  then the steps of [`composer-checklist.md`](composer-checklist.md)
  through the Windows session, with the proxy checks X1 to X5 of
  [`research/02-control4-tv-proxy.md`](research/02-control4-tv-proxy.md)
  and the Control4 checks K1 to K12 of
  [`edge-cases-control4.md`](edge-cases-control4.md). Results go into #2
  as comments and fold back into `v1-design.md`. What they settle: the
  actions and commands offered only if the TV has them (Use Last Input At
  Power On, Restart TV, bass, treble and balance: D9, D10, D19), whether
  `<transports>` is declared (D17), and which "Not yet verified" marks of
  the Documentation tab go.
- **#7, the 21 decisions** D1 to D21 made while the owner was away
  ([`v1-design.md`](v1-design.md) section 1): confirm or reverse each.
- **Before a first beta:** two gaps in the frame of `driver.xml`, which
  freezes at the first install ([`v1-design.md`](v1-design.md) section 9):
  the room connection 7000 is declared a consumer named "Room Selection",
  where Snap One's auto-binding example for TV drivers has a provider
  named "Room Selection - Output" (T43), and `composer_categories` is
  missing (T52). The icons' look is the owner's to approve
  ([`icons-design.md`](icons-design.md) section 7). The departures D4 to D6
  of [`c4-av-guidelines.md`](c4-av-guidelines.md) rest on decisions #7
  asks the owner to confirm, and the checklist's Status column still reads
  Open on every row, to move with its evidence.
- **#4, code scanning:** five Scorecard alerts on `main`, to fix or
  dismiss with their reasons. CodeQL's default setup is not configured yet
  (the code scanning API read `not-configured` on 2026-12-05).
- **Pull request #5:** Dependabot's update of two check tools.

## Decided

- The driver talks to the TV's local HTTPS API only: no cloud, no VIZIO
  account, and IR never as the primary control.
- One package, `vizio_smartcast.c4z`; Composer name "VIZIO SmartCast TV",
  manufacturer "VIZIO", creator "corytron (community)".
- v1's decisions ([`v1-design.md`](v1-design.md) section 1) stand until
  the owner reverses one in #7: the `tv` proxy as the only proxy, the
  address in the `TV Address` property, found and followed by the TV's
  identity, the token in the encrypted store only, pairing only on a click,
  minimum OS 3.3.0, TLS verification off for the TV with identity checked
  instead, never the store-demo key or the power toggle.
- The repository is public, with `main` protected by the four required
  checks, and Discussions on.
- Releases carry a codename per X.Y, in `.github/codenames.json`: 1.0 and
  its betas are "Groot", with the name's meaning for the release notes in
  `.github/codename-notes.json`.
