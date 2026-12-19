<!-- Ported from corytron/c4-appletv-companion@8d4845c docs/status.md -->

# Status of the VIZIO E65-E1 driver (2026-12-08)

The single page that says what is built, what runs on the house, and what is
open. Contracts and design notes keep their history; where they and this
page disagree about the present, this page and the code win.

**Version 1.2 "Teen Groot" is released (build 74, 2026-12-08; build 80, 2026-12-19, adds Debug Mode "On for 30 days")**: the
fixes for the races tvsim (#38) found (#40 to #46, #54, #56), and Eco
power mode declared unsupported (#58). It runs on the house since
2026-12-08 and passed the owner's check at the TV that day (comment on
#45), apart from one stray Control4 OFF seen once in three runs (#64).

**Version 1.1 "Baby Groot" (build 43, 2026-12-06)** ran
on the house before it; 1.0 "Groot" (build 37) came the same day. It was researched, specified and built on 2026-12-05
([`v1-design.md`](v1-design.md), #2, pull request #6), checked on the
owner's E65-E1 and an OS 3.4.3 controller on 2026-12-05 and 06 (the results
are comments on #2 and Discussions #8 and #14), shipped to testers as
v1.0-beta.1 and beta.2, and named for the E65-E1 only (#9): the package is
`vizio_e65_e1.c4z` and the repository `corytron/c4-vizio-e65-e1`. After the
betas it gained Navigator buttons made for the TV (#24), lost the HDMI
audio inputs (#19), and keeps the proxy's volume right after an update
(#23).

## What runs on the house

- **Release 1.2, build 80**, Debug Mode "On for 30 days" until 2027-01-18 (`deploy/house.yaml`), on device "VIZIO
  E65-E1" in the Office room, paired with the TV. Director bound the room's
  video, audio and volume end points to it, and the Office Apple TV is on
  its HDMI 2.
- **Controller:** OS 3.4.3, managed with Composer Pro 3.4.2 on the Windows
  machine.
- **The TV:** a 2017 VIZIO E65-E1 on Wi-Fi, in Quick Start. Its addresses,
  serial number and identifiers stay in `local/`, which git ignores.

## Verified on hardware (2026-12-05 and 06)

Pairing on the first PIN; HTTPS with checking off and the identity by
serial; mDNS discovery (it tells the E65-E1 from the newer VIZIO in another
room); power on in about 3 s and off in about 2.5 s in Quick Start;
Wake-on-LAN from Eco in 6 s, over Wi-Fi; Power Mode read and written; volume,
mute (all three mute keys toggle there, so mute is set directly), inputs and
app launch, each read back; the arrows, OK, Back, Menu, Info, Home and Exit
((4,3) on this set) keys; picture mode (per input); blank screen; sleep
timer; and Restart TV (Reset & Admin > Reboot TV, `service_reset`, fired
only while the TV names it so). Not offered by the E65-E1: power-on input,
bass, treble. Still open: the captions key (no captioned source), the Composer
checklist and the proxy checks. Eco power mode is not supported (#58).

## What the repository holds

- **The scaffold** (#1, merged with pull request #3): the checks
  (`tools/check.sh`, the four required CI jobs), the build
  (`tools/build.sh`, one package, `build/vizio_e65_e1.c4z`), the release
  and deploy tooling (`.github/workflows/release.yml`, `tools/deploy.py`,
  `tools/serve_install.py`), the dev loop (`tools/devserver.py`,
  `tools/devctl.py`, `src/common/devloop.lua`), the GitHub tooling, the
  Windows session's Composer automation (`tools/composer/`), and the
  process documents listed in [`README.md`](README.md).
- **The v1 driver** (#2, pull request #6), `src/vizio_e65_e1/`:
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
[corytron/c4-vizio-e65-e1](https://github.com/corytron/c4-vizio-e65-e1/issues),
on project board 6 "VIZIO E65-E1 driver".

- **#64, a stray Control4 OFF:** once in three runs of the 1.2 check, the
  TV turned off about 2 s after a volume press turned the room on to it
  (the TV already on from its own remote). The driver only acts on an OFF
  it receives; waiting for it to happen again with Debug Mode On.
- **The rest of the hardware checks:** the captions key with a captioned
  source; the steps of
  [`composer-checklist.md`](composer-checklist.md) through the Windows
  session, with the proxy checks X1 to X5 of
  [`research/02-control4-tv-proxy.md`](research/02-control4-tv-proxy.md)
  and the Control4 checks K1 to K12 of
  [`edge-cases-control4.md`](edge-cases-control4.md).
- **The icons' look** is the owner's to approve
  ([`icons-design.md`](icons-design.md) section 7), and the
  checklist [`c4-av-guidelines.md`](c4-av-guidelines.md) still reads Open
  on rows the hardware rounds settled, to move with their evidence.
- **Code scanning:** no open alert on `main` (#4 closed); the CodeQL
  findings of 2026-12-06 were fixed (#11, pull request #12) or dismissed
  with their reasons.

## Decided

- The driver talks to the TV's local HTTPS API only: no cloud, no VIZIO
  account, and IR never as the primary control.
- The driver is for the VIZIO E65-E1 only and named for it (owner,
  2026-12-06, #9). One package, `vizio_e65_e1.c4z`; Composer name
  "VIZIO E65-E1", model "E65-E1", manufacturer "VIZIO", creator
  "corytron (community)".
- v1's decisions ([`v1-design.md`](v1-design.md) section 1), signed off
  by the owner on 2026-12-06 (#7): the `tv` proxy as the only proxy, the
  address in the `TV Address` property, found and followed by the TV's
  identity, the token in the encrypted store only, pairing only on a click,
  minimum OS 3.3.0, TLS verification off for the TV with identity checked
  instead, never the store-demo key or the power toggle.
- The repository is public, with `main` protected by the four required
  checks, and Discussions on.
- Releases carry a codename per X.Y, in `.github/codenames.json`: 1.0 and
  its betas are "Groot", 1.1 "Baby Groot", 1.2 "Teen Groot", with the name's meaning for the release notes in
  `.github/codename-notes.json`.
