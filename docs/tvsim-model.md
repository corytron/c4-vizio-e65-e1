# tvsim: the model of power, poll and proxy (#38)

The third GPU tool of [`gpu-tools-design.md`](gpu-tools-design.md) (section 3): a Monte Carlo of
the driver's power sequence, state poll and proxy notifications, run as millions of randomized
timelines at once on the host's shared GPU (`gpu_toolkit.tvsim` in `~/projects/gpu-toolkit`,
VM-side only), with every counterexample replayed against the real Lua. This page says what the
model holds, where each rule comes from (file and lines of `src/vizio_e65_e1/` as of build 43 plus
the #23 and #29 changes; the model has followed every driver change since, through 1.2, build 74,
so a line number may have moved), what it leaves out, and how the invariants are judged. It is
a **contract** for the tool and a **record** of what it found (dated below).

## The three pieces

| Piece | File | What it does |
|---|---|---|
| The model | `~/projects/gpu-toolkit/gpu_toolkit/tvsim.py` | the TV, the proxy, `vz.power`, `vz.poller`, `vz.tvproxy` and the wiring of `driver.lua`, twice: `Sim`, in torch (each trial one element of every state tensor, each loop step every trial's next event at once, branches as masks), the readable reference that writes traces and cases; and the engine, the same rules as scalar C, one trial per CUDA thread (or per OpenMP iteration on the CPU), which does the runs. Its tests require both to give the same verdict on every trial |
| The replay | [`tests/helpers/tvsim_replay.lua`](../tests/helpers/tvsim_replay.lua), [`tests/helpers/tvsim_run.lua`](../tests/helpers/tvsim_run.lua) | one timeline against the **real** driver: `driver.lua` and every `vz.*` module loaded under the fake runtime (`tests/helpers/fake_c4.lua`) as `tests/spec/driver_wiring_spec.lua` loads them, with the same TV and proxy as the model, and the same invariant checks |
| The fixture and spec | [`tests/fixtures/tvsim_cases.lua`](../tests/fixtures/tvsim_cases.lua), [`tests/spec/tvsim_replay_spec.lua`](../tests/spec/tvsim_replay_spec.lua) | the timelines CI replays on the CPU: hand-written ones, passing trials that exercise each invariant, and counterexamples the real driver reproduces (pending until fixed) |

[`tools/tvsim.sh`](../tools/tvsim.sh) runs the model (default 10⁶ timelines), replays what it kept
and, with `--write-fixture`, writes the fixture. The discipline: a counterexample the real Lua also
breaks is a real bug (the fixture keeps it, the spec marks it pending with its issue); one the real
Lua passes means the model is wrong, and the model is fixed. The same goes for a passing trial the
real Lua breaks. `tools/tvsim.sh` exits 1 on either kind of disagreement and on a real bug the
fixture does not hold yet.

Why two: the model is event-heavy (about 1,500 lockstep steps per batch, each a few thousand
small tensor operations), so the masked torch version is bound by how fast the host can launch
operations (0.5 s a step on the loaded host, measured 2026-12-08), while the engine runs 10⁶
timelines in a fraction of a second on the GPU. Both share every rule below; where this page cites a
Lua line, the torch method and the C function of the same name carry it.

## The timelines

Each trial draws, from a hash of (seed, trial id, call site), so that it replays on its own:

- the TV: Power Mode Eco (40 %) or Quick Start; on (55 %) or off; its input (HDMI 1 to 4, 20 %
  each, Component 5 %, cast 15 %, whose last physical input is an HDMI), volume 0 to 100, muted
  (25 %);
- what the proxy took last before the run: the TV's values (70 %) or others;
- the start: an in-place update (60 %) or a Director start;
- the dealer delays: Input Switch Delay 0, 2 (50 %), 5 or 10 s; Power On Delay 0 (70 %), 3 or 10 s;
- the TV's timings, each with jitter: Quick Start boot 2.2 to 3.2 s and shutdown 2.2 to 2.8 s
  (hardware 2026-12-06: about 3 and 2.5 s); the mute 0.8 to 1.2 s into a shutdown; Eco: still
  reads on 1.2 to 1.8 s after POWER_OFF, then answers `failure` for 6 to 8 s (hardware: about
  7 s), then silent; Eco boot after Wake-on-LAN or the remote 5 to 7 s (hardware: 6 s); every
  answer 20 to 200 ms after the request; a request to a silent TV fails after 50 ms (60 %) or
  3 s (the connect timeout); a power key that reaches a TV in a boot or shutdown is ignored or
  applied at its end (50/50, an assumption: the hardware notes do not say);
- lost answers: in 15 % of trials up to three windows (50 ms to 12 s) in which the TV acts on
  every request it gets but no answer comes back;
- eight actions at gaps of 0.5 to 5 s (30 %), 5 to 20 s (40 %) or 20 to 60 s: a room selecting
  the TV (ON, then SET_INPUT 30 ms later, the order rooms use: 22 %), a room off (OFF, 18 %), a
  lone ON (6 %) or SET_INPUT (8 %), the TV's remote or CEC turning it on (8 %) or off (8 %), a
  person changing the input (8 %), the mute (6 %) or the volume (6 %) at the TV, an update
  (6 %), a Director start (6 %); then 60 s to settle.

These scripts are far denser than a household's evening, to reach the races; counts below are per
busy script, not per day.

## The TV (model and replay alike)

States: on; standby (Quick Start: answers, power_mode 0); booting (Quick Start: answers 0; from
Eco: silent); shutdown (still reads 1); fading (Eco: power_mode answers `FAILURE`, other reads
answer); silent (Eco standby). A boot ends on the last physical input (cast does not survive
standby) with the shutdown mute gone; from `mute_at` into a shutdown until the next boot, mute
reads true (hardware 2026-12-06). POWER_ON and POWER_OFF act only on an answering TV;
Wake-on-LAN wakes only a silent one; the remote works in every state. A person's input, mute or
volume change at the TV happens only while it is on. Answers are as
`driver_wiring_spec.lua`'s fake TV gives them; the input PUT switches an on TV.

## The Control4 proxy (model and replay alike)

For each of volume, mute and input the proxy has `taken` (what it last took: a notification
equal to it is dropped, hardware 2026-12-06) and `var` (its variable, what Navigator shows and
`C4:GetDeviceVariable` answers: 1002 volume, 1008 mute, 1003 input). An in-place update sets every
`var` to 0 and keeps `taken` (#23, hardware); a Director start resets both to 0 (an
**assumption**: the notes do not say what a Director start does to the proxy).

## The driver: the rules modelled and their source

`vz/power.lua`:

| Rule | Lines |
|---|---|
| constants FRESH_MS 2 s, DEADLINE_MS and OFF_DEADLINE_MS 20 s, CONFIRM_MS 10 s, READ_MS 1 s, MAX_KEYS 2, WOL 3 rounds 1 s apart, STARTUP_GUARD_MS 30 s, SILENT_CONFIRM 2, LATE_ADOPT_MS 30 s | 227-237 |
| the Power Mode setting as last read decides Eco | 575-578 |
| a `failure` answer inside an OFF whose key went, Eco: silence | 591-597 |
| the truth: `set_truth`, the held ON cancelled, a settling ON ended by off | 720-740 |
| what a change of the truth tells: events' outside verdict, `seen` persisted, the late adoption, the proxy | 745-785 |
| `catch_up` after a command that did not land | 790-798 |
| observations: `saw`, `saw_unknown`, `saw_nowhere`, `saw_silence` (two in a row, the poller's nil counts as confirmed) | 802-848 |
| `on_read` by answer kind; `after_observation` (the held ON released on a fresh 1) | 850-889 |
| `fresh` (2 s, newer than the key's answer); `read`, `read_soon` | 893-944 |
| intents: `new_intent`, `save` (persisted), `begin`, `end_intent`, `replace` (the newcomer waits out the opposite key or Wake-on-LAN, mutes the state it waits through) | 948-1019 |
| `on`, `off` (fold, replace, the held ON cancelled at OFF's receipt) | 1021-1054 |
| `held_input` (T24: SET_INPUT powers on) | 1056-1080 |
| the startup guard | 1093-1096 |
| `step`, `may_press`, `waiting_out`, `step_on`, `step_off` | 1100-1202 |
| `press`, `pressed` (a key replaced in flight) | 1204-1261 |
| Wake-on-LAN: once per ON, 3 rounds, stopped by any answer | 1266-1305 |
| `land_on` (Power On Delay's hold, the kick, the settle), `settle`, `land_off` | 1309-1375 |
| `refuse`, `fail` (Power-On Failed, the late window), `on_deadline`, `adopt_late` | 1378-1452 |
| the hold of the proxy ON | 1456-1493 |
| `start` (the first state's events, the resume), `resume` (an update keeps the ON until its deadline) | 1497-1544 |
| `observed` (the poller's power) | 1560-1571 |

`vz/poller.lua`:

| Rule | Lines |
|---|---|
| cadences: 10 s on, 30 s standby or unknown, 60 s unreachable, 5 s after one failure, 1 s for 15 s after a kick | 104-113, 292-307, 632-640 |
| the next tick from the end of the last | 319-339 |
| `answered`, `failed` (two in a row: unreachable, power nil) | 342-356 |
| a no_host answer counts as no answer only while the client is down | 262-271 |
| mute and input held while vz.power's phase is not idle | 275-281 |
| the tick: power, then input, volume, mute, the app every 3rd (404 once: never again this load), the list every 30th, at each power-on and for an input it does not name | 505-601 |
| the input committed after the list; the first after a power-on with the cause `power_on` | 416-438, 471-503 |

`vz/tvproxy.lua`:

| Rule | Lines |
|---|---|
| the proxy check: once per start, 5 s after the first note; a step off and the level, the opposite mute and the mute, input 0 and the input, where the proxy's variables differ from what it was told | 148-151, 645-718 |
| `emit_input` (the binding the last SET_INPUT asked for), `input_note` (held while the proxy was told OFF) | 557-603 |
| `power_note` (an answer always goes; a change only when it differs or carries an outside verdict), `flush_on` | 605-636, 750-767 |
| `volume_note`, `mute_note` | 720-746 |
| `reannounce` on ON: the level a step off first, the mute again only when muted (#29) | 1339-1351 |
| `power_command`: reannounce, kick, power:on or off | 1353-1367 |
| `set_input`: kick, `held_input`, else switch now; `switch_now`; `input_done` | 841-901, 933-977 |

`driver.lua`: the wiring of every piece above.

| Rule | Lines |
|---|---|
| power's client: a no_host read asks vz.address for a check | 283-314 |
| `on_poll_change`: power to vz.power alone; the input it came up on as no outside change; the rest to vz.tvproxy | 342-358 |
| `on_power_notify`: an answer as `tvproxy:answer`, a change with the outside verdict | 363-370 |
| `on_address_change`: the first verified kicks the poll | 375-386 |
| the settling hook: power's phase not idle | 504-507 |
| `on_settled`: the held SET_INPUT switches | 567-571 |
| the start order: address, power, poller | 600-615 |

What shapes the timing, from the modules around them:

| Rule | Lines |
|---|---|
| `vz.client`: one request in flight, the rest in order; a 5 s deadline; a no_host answer 1 ms later; reachability from each answer | `vz/client.lua` 114-120, 318-330, 371-405, 417-540, 572-588, 766-785 |
| `vz.client:set` for the input: read, PUT, 1.5 s, read back, one retry, superseded by a waiting set | `vz/client.lua` 654-753 |
| `vz.address`: a TV that stopped answering is withheld (no_host) until an identity check answers; the check's result 2 ms after its answer; a re-check a minute while not verified; `verify_now` joins a running check | `vz/address.lua` 171-172, 397-408, 756-800, 822-843, 1105-1135 |
| `vz.address`: after a check finds silence, a search for the paired TV at once and then on the ladder (60 s, 2, 5, 10 min, then every 15 min), skipped while `quiet()` (the driver believes an Eco TV off); each search is an mDNS window of 4.5 s (nothing answers it here) and then a check of the last address, which verifies it when the TV answers | `vz/address.lua` 801-875, 902-921; `vz/discovery.lua` 168-185, 222-225, 846-900; `driver.lua` 390-397 |
| the identity check: its own transfer, 8 s | `vz/identity.lua` 152-153, 417-460 |
| `vz.actions`: the menu catalogue (21 reads on the replay's TV, the power mode first) at the first power-on of each load, then one read per power-on; the Power Mode setting known from its first answer | `vz/actions.lua` 127-143, 701-765, 781-784 |

## What the model leaves out

- Events other than Power-On Failed (Powered On/Off, the Outside Control4 ones, Input Changed):
  none feeds an invariant. tvproxy's expectations only feed those events, and are left out.
- Volume and mute commands from Control4 (levels, steps, holds, mute, toggles), keys, apps, menus
  beyond the catalogue's request count: no script sends them.
- Pairing (always paired), the token refused, the address moving or being searched (mDNS), a
  second device of the driver.
- Rows, variables and programming (they never write back into the three modules).
- The DEFER_MS hops of the client and the TV's answers inside one millisecond: events at the same
  millisecond are taken timers first, then the TV, then answers, then the script, as the replay
  harness serves them; the replay agrees to the millisecond on the traces compared.

## Invariants (as both halves judge them)

| | Rule | Judged |
|---|---|---|
| I1 | ON is never notified for a TV that is off | an ON notification while the TV is neither on nor shutting down and has not been for more than FRESH_MS (2 s) |
| I2 | no mute or input change reported between Control4's OFF and the confirmed off, or between ON and settled | windows: from the moment vz.power's phase leaves idle until it is idle again, and for an OFF until the TV has also finished shutting down; a burst of notes of one kind in one instant (a nudge, then the value) is judged by its last value; violated when that differs from what the proxy took before the window opened. An INPUT_CHANGED naming the binding a SET_INPUT asked for in the last 60 s (`INPUT_EXPECT_MS`) is that command's answer, not a change of the TV's own, and is not judged |
| I3 | about 15 s after a start or update, the proxy holds the TV's real volume, mute and input | once per load, at the first moment from 15 s after it at which the TV has been on, and the driver has told the proxy ON, for 15 s, with nothing changed at the TV and no Control4 command received or still under way (a power window open; #54) for 15 s: the proxy's variables must equal the TV's volume, mute and input (cast, which has no binding, is not compared). A TV the driver has not seen yet (an Eco TV switched on by its remote, found within the poll's stated minute) is the poll's detection latency, not a stale proxy |
| I4 | Power-On Failed fires only when the TV is really off at the deadline | violated when it fires while the TV has been on for FRESH_MS; on for less (a race) is recorded as `i4_race` |
| I5 | never two power keys within the confirm window | two keys of one kind reaching the TV less than CONFIRM_MS (10 s) apart with no Control4 power command (ON, OFF, SET_INPUT) between them (keys of opposite kinds are by design: an OFF that replaces an ON) |
| I6 | Wake-on-LAN only after silence, at most once per ON | a burst (packets 1.5 s apart or more start a new one) with no Control4 ON or SET_INPUT since the previous burst; or a burst while the TV answers and no answer was lost in the last 10 s |

Recorded for information: `shutdown_mute` (a mute of true told inside a window while the TV shuts
down), `false_off` (OFF told while the TV has been on for 2 s), `i4_race`, `key_against_state` (a
POWER_ON reaching an on or booting TV, a POWER_OFF a TV that is not on), `lossy` (an answer was
lost in the trial). Each count is shown for every trial and for the trials with no lost answer.

## Findings (2026-12-08, record)

Run: `tools/tvsim.sh` (10⁶ timelines, seed 1), counts in [the table below](#counts); every
counterexample kept was replayed against the real Lua, and the model agreed with the real driver on
every one of them (the run that validated it: 86 kept cases of 10⁵ timelines, 0 disagreements, after
the model errors listed at the end were fixed). The named timelines are `HAND_BUGS` in
`gpu_toolkit/tvsim.py` and the `bug I…` cases of the fixture. What they rest on beyond the code:
the hardware notes of 2026-12-06 and three assumptions (Eco ignores Wake-on-LAN while it shuts its
network down; a request to a silent TV fails after 50 ms or 3 s; a Director start resets the
proxy's variables).

1. **I3, the proxy's mute and input stay at 0 after an update** (the main finding; every I3
   counterexample examined has this one cause). The proxy check runs once per load, 5 s after the
   first note (`vz/tvproxy.lua` 663-718). When the mute or the input is not told by then (held while
   a power transition settles, `vz/poller.lua` 275-281: Input Switch Delay of about 4 s or more,
   the TV off or going off at the update, a power-on soon after it), the later notes equal what the
   proxy took before the update and are dropped (hardware 2026-12-06), so its variables keep the 0
   the update left: Navigator shows the TV unmuted, or on no input, while it is muted or on an
   HDMI. The reannounce on ON (`vz/tvproxy.lua` 1339-1351) mends the level and a muted mute at
   the next ON, never the input. Ideas: run the check 5 s after the first note of each field of a
   load (or again after the first mute and input notes), or nudge the first INPUT_CHANGED and
   MUTE_CHANGED of a load the way the check does. Named timeline: `bug I3`.
2. **I6, then Power-On Failed and the TV stays off: Eco, a room turned off and selected again within
   about 8 s.** The ON (or SET_INPUT) that replaces the OFF takes the TV's `FAILURE` answers while it
   shuts its network down (counted as silence inside the OFF, `vz/power.lua` 591-597, or still
   fresh from the OFF's own verdict) as silence, and spends its one Wake-on-LAN burst
   (`vz/power.lua` 1158-1161, 1266-1279) before the TV is asleep; once it is, no burst is left,
   the room's next ONs fold into the running one (1026-1030), Power-On Failed fires at 20 s and the
   TV stays off. Rests on the assumption that an E65 in Eco ignores Wake-on-LAN during those 7 s
   (a hardware check: OFF, then Wake-on-LAN 3 s later). Ideas: no burst while `waiting_out` the
   replaced OFF's key, or a second burst once silence is confirmed after it. Named timeline: `bug
   I6: Eco, the room off and on again 3 s later`.
3. **I6, Wake-on-LAN to a TV that answers, when the ON's first read finds no address**: an ON
   resumed after an update or received in the first moment of a load (the address is not verified
   yet: no_host counts as silence, `vz/power.lua` 821-824 and 1158-1161; named timeline `bug I6: an
   update during an ON's boot`), or an ON while vz.address withholds a TV that came back (an Eco TV
   switched on by its remote). The packets are harmless, but the ON's one burst is spent. Idea: on
   no_host, let the check `verify_now` starts (`driver.lua` 283-295) answer before calling it
   silence.
4. **A Control4 OFF that does not turn the TV off** (not one of the six invariants; recorded as
   `false_off`). An Eco TV switched on by its own remote is not seen for up to a minute (the driver
   believes it off, so vz.address does not search, `driver.lua` 390-397, and re-checks once a
   minute). A room OFF in that minute reads no_host, takes it as silence with the truth already
   Standby, lands "already off" (`vz/power.lua` 1195-1196) and tells OFF; the TV stays on, and the
   poll then reports it on as an outside change. Same root as 3. Trial 35 of seed 1 shows it.
5. **I4, a false Power-On Failed: Eco, an ON that meets the TV's shutdown.** The ON waits out the
   `FAILURE` phase (about 7 s), sees silence (a failed connect takes up to 3 s), wakes the TV (6 s)
   and needs its identity read again (up to 3 s per failed check) before the reads go through:
   more than the 20 s deadline, so Power-On Failed fires 2 to 4 s after the TV came on, and the late
   adoption (`vz/power.lua` 1392-1396, 1445-1452) then lands it with its input. Programming on
   Power-On Failed misfires. Rests on the 3 s connect-failure assumption.
6. **I2, an update or Director start within the 2.5 s of an OFF's shutdown**: the OFF is not
   persisted (only a pending ON is, D12; `vz/power.lua` 959-966), so the new driver reads the
   shutting-down TV as On, tells ON, and then reports the shutdown mute, which is exactly what the
   settling hook exists to prevent. Named timeline: `bug I2`. Also rare: an INPUT_CHANGED answering
   an earlier SET_INPUT, held while Power On Delay held the ON (`vz/tvproxy.lua` 596-600), goes out
   inside the next ON's window, just before that ON's own input.
7. **I1: never.** No ON was told for a TV that was off, in any trial.
8. **I5, two POWER_OFF keys 0.7 s apart (one trial in 10⁶; trial 193130 of seed 1).** A room OFF's
   POWER_OFF waits in the client's queue behind an input set (its 1.5 s settle holds the client,
   `vz/client.lua` 700-716); a SET_INPUT then replaces that OFF (its key still in flight:
   `opposite_pending`), and a second OFF replaces that ON. The ON had pressed nothing, so
   `replace()` (`vz/power.lua` 998-1019) hands the second OFF neither a `key_seq` nor an
   `opposite_at`: it presses its own POWER_OFF on a read older than the first key, which reaches the
   TV 0.7 s before it. Harmless on discrete keys, but it breaks the rule that a key goes only after a
   read newer than the previous key's answer (contract §1.4). Idea: keep the in-flight key's
   sequence at the power object, not on the intent, so any later intent's `fresh()` waits for it.

### Counts

10⁶ timelines, seed 1, answers lost in windows in 15 % of them (`tools/tvsim.sh`, 2026-12-08, on
the GPU: 0.64 s end to end, 1.19 s in an earlier run at a higher load). Counts are of trials, in every trial and in the trials where no answer was lost.
The scripts are far denser than a household's evening (eight actions in a few minutes, a power
command or a person at the TV in most of them), so these are rates per busy script, not per day.

| | all trials | no answer lost |
|---|---|---|
| I1 | 0 | 0 |
| I2 | 2,256 (0.23 %) | 2,019 (0.20 %) |
| I3 | 33,419 (3.34 %) | 27,723 (2.77 %) |
| I4 | 1,122 (0.11 %) | 582 (0.06 %) |
| I5 | 1 | 1 |
| I6 | 53,143 (5.31 %) | 45,963 (4.60 %) |
| `shutdown_mute` (info) | 25,380 | 22,700 |
| `false_off` (info) | 16,148 | 4,538 |
| `i4_race` (info) | 337 | 289 |
| `key_against_state` (info) | 13,101 | 11,693 |
| `lossy` (info) | 101,467 | 0 |

The replay of what that run kept: 41 cases (10 hand-written, 18 passing trials that exercise each
invariant, 13 counterexamples), 24 agree that every invariant holds, 17 real bugs, 0 disagreements.

### After the fixes (2026-12-08)

Fixed in the pull request for #40 to #46, with two more found while checking it: a failed OFF told
the proxy ON from a stale On read (I1, 40 trials, caused by the #41 fix), and an OFF dropped an
input held for the proxy's next ON (I3). Rerun with the same parameters:

| | before | after | after, no answer lost |
|---|---|---|---|
| I1 | 0 | 0 | 0 |
| I2 | 2,256 | 957 | 865 |
| I3 | 33,419 | 1,284 | 268 |
| I4 | 1,122 | 862 | 25 |
| I5 | 1 | 0 | 0 |
| I6 | 53,143 | 2,080 | 1,909 |

The fixture keeps the first counterexamples as regressions (`fixed #…`) and the remaining
counterexamples pending under #54, which says what each one is.

Later the same day (#54): Eco is not supported (the I4 and I6 residuals and 6 I1 timelines are
Eco's); I3 was narrowed to wait 15 s after a power command has finished, not only after it was
received (a slow ON with Power On Delay and Input Switch Delay is not a stale proxy), and two real
causes were fixed: a SET_INPUT power dropped (startup guard) no longer overtakes a held input, and
the poller learns the input tvproxy's read-back found. I3 with no answer lost: 268 to 52.

### Model errors found and fixed on the way (the replay's discipline)

- The menu catalogue was counted as 24 reads; the real probe makes 21 (three of the reads counted
  were the poller's, which use the same `menu_native` paths). It delayed power's reads behind it.
- The identity check's result reaches vz.address 2 ms after the answer (two 1 ms hops).
- vz.address's search for the paired TV (an mDNS window, then the last address checked) was
  missing: without it the model found an Eco TV switched on by its remote up to a minute late.
- I2 at first counted the answer to a SET_INPUT (an input the TV really took, read back 1.5 s
  later, after a room OFF) and I3 a TV the driver could not see yet; both definitions were
  narrowed (above) to what the invariants mean.
