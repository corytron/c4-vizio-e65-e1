# edge-cases-tv: history moved out of `edge-cases-tv.md`

Moved from [`edge-cases-tv.md`](../edge-cases-tv.md) on 2026-12-08 to keep that contract under 40 KB; current decisions stay there. Nothing here is a current rule.

## 12. Decisions for the owner

Each becomes an issue labelled `question` (the sibling's continue the
numbering).

- **Q1 (section 8).** Polling cadence: on every 10 s (alternating power and
  input), off in Quick Start every 30 s, silent every 60 s, one a second
  inside a sequence. Recommended as written; slower means outside changes
  show later.
- **Q2 (P4).** Offer a `Use Quick Start Mode` action that writes the TV's
  Power Mode (one write, read back), or only tell the owner to change it in
  the TV's menu? Recommended: offer it; never automatic, since it raises
  standby power.
- **Q3 (P7).** Offer setting the TV's power-on input to the last used input,
  so SmartCast does not take the screen after Control4 switches the TV on?
  Recommended: the manual's menu step plus the same kind of one-click offer
  as Q2.
- **Q4 (P6).** Send a bounded Wake-on-LAN burst inside a Control4 `ON` that
  meets silence, when a MAC is known? Recommended: yes (harmless if ignored;
  never on a timer). V16 shows whether it ever wakes this set.
- **Q5 (T1).** Offer a `Restart TV` action for a wedged API, if V12 finds the
  soft power cycle on the E65? Recommended: yes, as a click, never
  automatic.
- **Q6 (T9).** Turn certificate verification off for the TV only (a written
  departure: the certificate cannot match an address), or pin the TV's
  issuer if V4 shows a stable VIZIO CA? Recommended: off, unless V4 finds a
  stable issuer whose validity covers the years ahead.
- **Q7 (A10), a confirmation, not a new choice.** The owner's rule adopts
  the one unclaimed TV even in a two-TV project; the residual (a second set
  invisible in Eco) is caught by the PIN appearing on the wrong screen.
  Keep it, or offer instead whenever the project holds two devices of this
  driver (AWOL's AF5)? Recommended: keep the owner's rule.

## Sources

- pyvizio: https://github.com/raman325/pyvizio (code read at `57b9921`);
  issues #7, #14, #112, #114, #118, #133, #140, #151, #163, #175, #199.
- vizaio: https://github.com/raman325/vizaio (`docs/protocol-notes.md`,
  `docs/android-app-findings.md`, `docs/websocket-protocol-notes.md` at
  `5131743`).
- exiva's notes: https://github.com/exiva/Vizio_SmartCast_API (README at
  `6fa77e7`); issues #3, #9, #15, #17, #26, #27, #28, #31, #36, #43.
- heathbar/vizio-smart-cast issues #1, #9, #23:
  https://github.com/heathbar/vizio-smart-cast/issues
- JohnWickham/homebridge-vizio issue #1:
  https://github.com/JohnWickham/homebridge-vizio/issues/1
- Home Assistant: integration page https://www.home-assistant.io/integrations/vizio/;
  code https://github.com/home-assistant/core/tree/dev/homeassistant/components/vizio;
  issues #176369, #179254, #181128, #181206, #181309.
- VIZIO 2017 E-series quick start guide, Power Mode:
  https://manualslib.com/manual/1269957/Vizio-E43-E2-E50-E1-E50x-E1-E50-E3-E55-E1-E55-E2-E60-E3.html?page=14
- VIZIO CEC settings (D-series manual):
  https://www.manualslib.com/manual/2699188/Vizio-D24h-E1.html?page=37
- Firmware delivery (third-party support guide):
  https://sites.google.com/squaretrade.com/tvts/home/vizio/vizio-firmware-updates
- DriverWorks (local): API `35_url/`, `32_serial_network_device/_1`, `_7`,
  `_15`, `_22`, `_23`; the owner's Hue driver `src/common/mdns.lua`,
  `src/hue_bridge/bridge/discovery.lua`, `docs/design.md`; the AWOL
  project's `docs/address-follow-design.md`, `docs/edge-cases-projector.md`.
