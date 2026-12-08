# edge-cases-control4: history moved out of `edge-cases-control4.md`

Moved from [`edge-cases-control4.md`](../edge-cases-control4.md) on 2026-12-08 to keep that contract under 40 KB; current decisions stay there. Nothing here is a current rule.

## 14. Decisions for the owner

Numbering continues after the sibling's Q1 to Q7; each becomes an issue
labelled `question`.

- **Q8 (2.1).** Keep the token only in the encrypted store (a restore that
  loses it, or a new controller, costs one `Pair TV` and a PIN), or also in
  a password property that travels with backups? Recommended: encrypted
  store only, with the non-secret identity mirrored in rows.
- **Q9 (L2, T3).** Finish a Control4 power-on that a driver update
  interrupted, up to its deadline? Recommended: yes (as the AWOL owner
  chose); never after a Director restart.
- **Q10 (L11).** If Director replays an `ON` at start-up while the TV is off,
  ignore an `ON` in the first 30 s after a controller start (the AWOL
  guard), or obey it? Recommended: the guard, so a power cut at night does
  not switch the TV on; K10 may retire it.
- **Q11 (R11).** The audio frame: is the TV ever a room's audio end point
  (its own speakers, `has_audio` with discrete volume and mute), and is its
  audio output declared for an ARC return to a receiver? ARC on VIZIO sets
  is reported to need CEC, which conflicts with "nothing relies on CEC".
  Recommended: declare `has_audio` with discrete volume and mute (a TV
  without its own speakers costs nothing: the room's end point is the
  dealer's choice), and declare output 4000 only if the owner wants ARC with
  CEC on for that purpose; decided before the first device (section 11).
- **Q12 (R6, R19).** Hold limits: a volume hold as one step per answered
  request, capped at 50 steps or 15 s; navigation holds give one press.
  Recommended as written, provisional until K9 and the sibling's V13.
- **Q13 (D1, D2).** Ship `Input Switch Delay (s)` (recommended) and `Power On
  Delay (s)` (only if a K4-style check shows a held `ON` is safe)?
- **Q14 (L6, C5).** On delete, update or restart with a PIN on the screen,
  send one pairing cancel, the only request a delete may send?
  Recommended: yes; it changes nothing but the overlay.
- **Q15 (F15).** `throttled_vol_ms_rate`: keep Control4's default 750 ms
  (omit the capability) unless the sibling's V13 shows a level write takes
  longer than about 400 ms, then raise it. Frozen with the frame.
- **Q16 (section 3).** The address on Composer's Network page (AWOL's shape;
  recommended) or in a property (the Hue shape)?

## Sources

Local (read 2026-12-05): the API, Fundamentals, XML and proxy-protocol files
named in each row; `~/projects/c4-hue-driver/docs/` (`design.md`,
`edge-cases-control4.md`, `composer-remote.md`),
`src/hue_bridge/bridge/discovery.lua`, `src/common/mdns.lua`;
`~/projects/c4-awolvision-driver/docs/` (`edge-cases-control4.md`,
`edge-cases-projector.md`, `address-follow-design.md`,
`power-timing-design.md`, `research/10-projector-migration-edge-cases.md`);
`~/projects/c4-appletv-companion/docs/` (`edge-cases-appletv.md`,
`edge-cases-control4.md`); this repository's `docs/scaffold-design.md`.

Web: the TV-side sources are listed in [`edge-cases-tv.md`](../edge-cases-tv.md)
("Sources"); this note cites them only through that note's case ids, except
vizaio's token notes (`VZA §18`,
https://github.com/raman325/vizaio/blob/main/docs/protocol-notes.md).
