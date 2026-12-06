# Research 03: commercial and free Control4 drivers for VIZIO TVs

What the existing Control4 drivers for VIZIO televisions offer, what they cost, what owners and dealers complain about, and what this free driver has to do better. Research only: no code, no design decisions. Written 2026-12-05.

VIZIO, SmartCast, Control4, Composer, Navigator, Snap One, DriverCentral, Crestron, Savant, RTI, URC, Josh.ai, Home Assistant, Homebridge, Hubitat, openHAB and HomeSeer are trademarks of their owners. This project is not affiliated with or endorsed by any of them.

## 1. Purpose and method

The goal is to know what "best in class" means for a Control4 VIZIO driver, so that our free, Apache-2.0 driver for SmartCast TVs (first target: a 2017 VIZIO E65-E1 on the local HTTPS API, port 7345) can be specified against it. On 2026-12-05 I searched the web and fetched vendor pages for Snap One/Control4 (its public driver database, queried directly), DriverCentral (its site search for "vizio" and "smartcast"), Chowmain, Solidified, annex4 and its reseller Automated Now, Domosapiens, Blackwire Designs, Houselogix, Cinegration (Cindev), NeoTrellis and Tidalwave, the Open C4 Drivers directory and GitHub; then complaints on C4 Forums, Reddit, the Home Assistant community and GitHub issues of `home-assistant/core`, `pyvizio`, `vizaio` and `exiva/Vizio_SmartCast_API`; then the VIZIO integrations of Crestron, Savant, RTI, URC, Josh.ai, Home Assistant, openHAB, HomeSeer, Hubitat and Homebridge; and finally the public API notes of `pyvizio`, `vizaio` and `exiva/Vizio_SmartCast_API`.

Rules followed: every claim cites a source from the table in section 7 by its id (for example [S1]); every source was accessed on 2026-12-05. Anything I could not confirm is marked **[unverified]**. Three limits apply throughout:

- **C4 Forums** (c4forums.com) answers HTTP 403 to automated fetches, so its threads are known here only from the titles and snippets a search engine returned; claims drawn from them say so.
- **Reddit** could not be fetched at all [S52], and the search tool returned no Reddit threads for any VIZIO query, so this report contains no Reddit complaints.
- The **Chowmain** product page is a JavaScript application that did not render for the fetcher; its price, trial and version come from the search engine's copy of that page and are marked **[partly verified]**.

Four-part firmware numbers are written with the last part in brackets, for example 4.0.23(.2), so the repository's address scanner does not read them as IPv4 addresses. The only addresses in this document are the project's placeholders (TV 10.0.2.160, controller 10.0.2.10) and multicast groups.

**Headline findings**

1. **No VIZIO driver is certified by Snap One, and VIZIO ships no SDDP.** Querying Snap One's public driver database for VIZIO returns five IR drivers, last modified 2012 to 2014, every one with `certified: false`. For comparison, the same query for Hisense returns 57 entries, the recent ones certified IP drivers from Hisense itself [S15].
2. **Only two commercial SmartCast drivers are on sale today, and both appeared in 2026:** Solidified's "Vizio TV" on DriverCentral ($150 MSRP, first released 2026-02-10) [S1] and Chowmain's "Vizio Smart TV" (about US$120 MSRP, version 20261009, launched October 2026) [S6], [S7].
3. **The long-standing option, annex4's SmartCast driver (open beta January 2018), looks abandoned.** Its reseller page is gone (404), annex4's websites did not answer on 2026-12-05, and forum users report support gone and licences failing [S10], [S13], [S14].
4. **No free or open-source Control4 VIZIO IP driver exists.** There is none in the Open C4 Drivers directory of 347 drivers, none on GitHub or DriverCentral, and none from the other vendors searched [S3], [S16], [S17].
5. **Our first target has no tuner.** The E65-E1 manual marks Channel Up/Down, Last, the number pad and Dash as "Not supported on this model", and the set ships in Eco power mode, in which the network is off while the TV is off [S49], [S37].
6. **Every ecosystem hits the same API problems.** Power-on from Eco mode is impossible. Late-2022 firmware renamed the inputs (HDMI-1 became `hdmi1`), and Home Assistant's issue was closed "not planned". A 2026 firmware dropped volume from the audio settings list. SSDP discovery stopped answering on 2021 firmware [S25], [S28], [S39], [S41].

## 2. Competitor matrix

Cells are terse. "n.d." means the vendor documents nothing on that point. Details and sources follow the table.

| Driver | Vendor | Price (USD) | Protocol | Models | Power on from off | Inputs | Volume | Mute | Nav / transport keys | App launch | Picture / audio settings | State feedback | Discovery | Pairing UX | Control4 OS | Last update |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **Vizio TV** [S1], [S2] | Solidified (via DriverCentral) | $150 MSRP; DriverCentral licence through its Cloud Driver; trial set by the developer (7 to 30 days on DriverCentral) [S4], [S5] | SmartCast HTTPS API, port 7345 (9000 selectable) | "Typically 2016 and newer", VIZIO OS / SmartCast | Quick Start if the TV still has a Power Mode menu (an action sets it); otherwise Wake-on-LAN to the MACs read at pairing | Discrete: tuner, component, HDMI; input names n.d. | "Adjust the volume"; absolute set and level feedback n.d. | Yes (discrete or toggle n.d.) | D-pad, Home, Menu, Guide, Info, special keys; channel up/down with ramping; four buttons remappable | 6 mini apps (Netflix, Disney+, Apple TV+, Prime Video, YouTube, Hulu); "passthrough mode" | n.d. | Only Pairing State and Power State properties documented | None; manual IP, static IP or reservation recommended | Composer actions Start Pairing, then Enter PIN Code | 3.3.0 or later | v20260913 (2026-09-13) |
| **Vizio Smart TV** [S6], [S7], [S8], [S9] | Chowmain Software | About $120 MSRP **[partly verified]**; 90-day trial, then licence through the Chowmain Project Agent | SmartCast API, automatic port detection | SmartCast / VIZIO OS sets; years n.d. | Wake-on-LAN, plus an action that enables Quick Start | Discrete: HDMI, SmartCast, tuner, component | Yes, with feedback of changes made on the TV's remote; absolute set n.d. | Yes, with feedback | Navigation, transport, channel tuning | Launch, current-app feedback, Navigator apps menu, up to 50 universal mini apps and up to 25 custom-app source drivers per TV | n.d. | Two-way; reads the input every 10 s and waits up to 12 s for a switch | n.d. **[unverified]** | PIN shown on the TV; diagnostics submission | 3.1.3 or later is Chowmain's default; this driver's own minimum n.d. | v20261009 (October 2026) |
| **Vizio SmartCast (IP)** [S10], [S11], [S12] | annex4 (resold by Automated Now) | $150 at Automated Now (archived 2025-07-16), "rather shocked by its relatively low price" (review); needs the annex4 LiNK licence driver | SmartCast IP | E, M and P SmartCast models; firmware 4.0.23(.2) or later | Review says to switch the TV to Quick Start | HDMI 1 to 5 (HDMI 5 added in 0.2.75, forum snippet) | Yes; press-and-hold ramp; feedback n.d. | n.d. | Press-and-hold d-pad and volume; button rebinding | Universal mini drivers: Apple TV, Netflix, YouTube, Amazon Prime, Disney+ | n.d. | n.d. | None; manual IP | "Pair" action, PIN typed into a property | n.d.; licence failures after Director upgrades reported for other annex4 drivers | Last version seen 0.2.75 (2018); vendor sites down, reseller page 404 |
| **Control4 database IR drivers** (5) [S15] | Control4 (3), community author (2) | Free with Composer | IR only | L37, VX20L, GV42L, E551VA (pre-SmartCast) | IR; three drivers use "AlwaysOn" power management (Control4 then sends no power commands), E551VA has discrete codes | L37 and GV42L list "Discrete Input Selection" as missing | Up/down only, no feedback | Toggle (VX20L: missing) | Codes marked "non-verified" | None | None | None (one-way IR) | n/a | n/a | Any (`.c4i`) | 2012 to 2014; none certified |
| **Free / open source** [S3], [S16], [S17] | none found | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a | n/a |

### 2.1 Solidified, "Vizio TV" (DriverCentral)

- **Listing.** DriverCentral's only VIZIO product. Searching DriverCentral for "vizio" or "smartcast" returns this one listing, developer Solidified, MSRP $150, 30-day return period, tagged "OS 3.3+" and "Local" [S1], [S3].
- **Licensing.** Through DriverCentral. The driver's documentation lists a "Cloud Status" property showing the DriverCentral licence status, and an "Automatic Updates" property [S2]. DriverCentral's help pages say its Cloud Driver is needed to activate all DriverCentral licences and trials, and that it checks in hourly **[search snippet; page not fetched]** [S5]. Trials last 7 to 30 days, set by each developer [S4].
- **Protocol and setup.** IP control over the LAN, port 7345 by default, 9000 "for some pre-2019 models". The IP address is typed in by hand, and a static IP or DHCP reservation is recommended. Pairing is a Composer action, "Start Pairing", then "Enter PIN Code" with the PIN shown on the TV [S2].
- **Power on from off.** If the TV still has System > Power Mode, the documentation asks for Quick Start and offers an "Enable Quick Start Power Mode" action that reads the mode and sets Quick Start where the TV allows it (added 2026-07-06). On newer models without that menu, the driver uses Wake-on-LAN to the Wi-Fi and Ethernet MAC addresses it reads at pairing (improved 2026-09-13), and the documentation recommends Ethernet for reliable WOL [S1], [S2]. The claim that newer VIZIO models no longer have a Power Mode menu could not be confirmed elsewhere: VIZIO's 2022 V-Series manual still documents Eco and Quick Start [S51] **[unverified for recent models]**.
- **Features.** Discrete power, volume and mute, input switching (tuner, component, HDMI), channel up/down with ramping, d-pad and Home/Menu/Guide/Info and special keys, and six mini apps. The HOME, MENU, GUIDE and INFO buttons can each be remapped to Home, Back, Menu, Guide, Info or nothing. A "Passthrough Mode" keeps a selected mini app selected and forwards commands to it [S1], [S2].
- **What is not there.** The documentation describes no discovery, no input-name import, no volume level or input or app feedback (Power State is the only state property), no picture or audio settings, and no programming events, variables or conditionals [S2].
- **History.** Initial release 2026-02-10; bug fixes 2026-05-19; Quick Start action 2026-07-06; WOL power-on 2026-09-13 [S1].

### 2.2 Chowmain, "Vizio Smart TV"

- **Listing.** chowmain.software lists a "Vizio Smart TV" driver for Control4, about US$120 MSRP, 90-day trial, version 20261009 **[partly verified: from the search engine's copy of the vendor page, which did not render for the fetcher]** [S6]. Connected Magazine's release story is dated 12/10/2026, which in its day-first format is 12 October 2026 and matches the version date [S7].
- **Licensing.** Chowmain's licensed drivers run without limits for a 90-day trial and are then disabled until licensed. Licensing and automatic updates go through the Chowmain Project Agent, and the default minimum is OS 3.1.3 unless a driver says otherwise [S9].
- **Features (from the release story).** Two-way IP control through the SmartCast API with no IR or extra hardware. Power, volume, mute and input selection, with feedback of changes made on the TV's own remote. Wake-on-LAN, plus an action that enables Quick Start. Automatic API port detection and pairing by a PIN shown on the TV. Inputs: HDMI, SmartCast, the antenna tuner and component. Channel tuning and navigation, transport and remote keys. Current-app feedback, app launch and a Navigator apps menu. Up to 50 universal mini apps, and a bundled "VIZIO Custom App" driver that makes individual SmartCast apps separate Control4 sources, up to 25 per TV [S7].
- **Feedback timing.** Chowmain's knowledge base says the driver waits up to 12 seconds for an input switch, reads the current input every 10 seconds, and has Connection Status, Pairing State and a "Display Diagnostics / Submit Diagnostics" tool that warns when the TV's input does not map to a Control4 input [S8].
- **Unknowns.** Discovery (SDDP, mDNS), absolute volume set, picture settings, programming events and variables, and the supported OS for this driver are not stated in anything I could read **[unverified]**.

### 2.3 annex4, "Vizio SmartCast IP Driver" (legacy)

- **History.** Announced as an open beta on C4 Forums in January 2018 with a 60-day trial. Version 0.2.75 added the HDMI 5 input that users needed. The developer said it works only on SmartCast models **[C4 Forums snippets; thread not readable]** [S12].
- **Review.** Residential Systems (Dennis Burger, 2019-01-02) reviewed it with a 75-inch P-Series. The steps were: install annex4 LiNK (licensing and updates), add the driver, type the TV's IP, press Pair, type the PIN into Properties, and switch the TV from Eco to Quick Start. The reviewer found the price low and noted that VIZIO sets have no RS-232 port and no IR input jack [S11].
- **Reseller listing.** Automated Now sold it as SKU ANC4DVIZ for $150, brand and developer "Annex4". Its features were IP control, press-and-hold on the direction and volume buttons, button rebinding and simple pairing. It supported any E, M or P SmartCast model, needed firmware 4.0.23(.2) or later, and came with universal mini drivers for Apple TV, Netflix, YouTube, Amazon Prime and Disney+. It had two 5-star reviews (2021 and 2025, no text) [S10]. The live page now returns 404, and the fetched copy is the Wayback Machine snapshot of 2025-07-16 [S10].
- **Vendor status.** On 2026-12-05, annex4.link refused connections and annex4.com failed its TLS handshake [S14]. C4 Forums threads from 2025 report annex4 not answering support e-mail, a Hydrawise driver unlicensed after a Director upgrade, and an annex4 LG driver that could not be registered after a controller replacement **[snippets only]** [S13]. Annex4 does publish a VS Code extension for DriverWorks on GitHub (`annex4-inc/vscode-control4-ext`), which is unrelated to the TV driver [S13].

### 2.4 Snap One / Control4 database IR drivers

- **Query.** Snap One's public driver search (drivers.control4.com, which returns JSON) has 24,731 entries with modifications up to 2026-12-02, so it is current. A query for VIZIO by manufacturer, wildcard or "smartcast" returns exactly five drivers, all IR, all `certified: false` [S15].
- **The five.** `plasma_ir_vizio_l37.c4i`, `tv_ir_vizio_vx20l.c4i` and `tv_ir_vizio_gv42l.c4i` were created by Control4 in 2006 and 2007 and last modified in 2012. Their notes call the codes "non-verified", list "AlwaysOn" power management and name missing capabilities such as discrete input and discrete mute. `tv_ir_vizio_e551va.c4i` and `tv_E551VA_IR__Vizio.c4i` were added by a community author in 2013 and 2014 with discrete power codes [S15].
- **No SDDP.** No VIZIO entry has SDDP or a certified IP driver, and no source found VIZIO in Control4's SDDP partner lists [S15].

### 2.5 Searched and not found

- **No VIZIO driver found** from Domosapiens, Blackwire Designs, Houselogix, Cinegration/Cindev, NeoTrellis or Tidalwave [S54].
  - Domosapiens and Cinegration sell on DriverCentral, whose site search returns only Solidified's driver [S3]. Cindev's own watch/listen list has Seura but no VIZIO [S17].
  - Houselogix's former third-party Control4 catalogue is now sold through Blackwire, per a CE Pro article **[snippet]** [S55]. Web searches found no VIZIO driver from either [S54].
- **None in the open directories.** The Open C4 Drivers directory indexes 347 open-source drivers. Its only VIZIO mention is another driver's note that VIZIO TVs are not supported [S16]. GitHub searches found no Control4 VIZIO driver [S54].
- **c4diy.com** returned nothing for VIZIO [S54].

## 3. User complaints

"Fault" says whether the problem lies in a driver (fixable by a better driver) or in the TV or its API (only mitigable). Dates are those of the post or report.

| # | Complaint | Source (date) | Fault | How our driver avoids or mitigates it |
|---|---|---|---|---|
| C1 | TV cannot be turned on from off over the network when Power Mode is Eco, which is the factory default on the E65-E1 | HA docs [S22]; HomeSeer guide (2021-08) [S45]; Hubitat driver (2020-01-29) [S46]; openHAB docs [S44]; E-series manual [S49]; exiva notes that WOL fails in Eco [S37] | TV/API limitation | Read the power mode at pairing and on every connect and show it in a Composer property with a warning. Offer a one-click "Set Quick Start" action (Solidified and Chowmain have one). Send Wake-on-LAN to both MACs, captured while the TV was on. Document the IR fallback for Eco owners |
| C2 | Selecting HDMI inputs stopped working after late-2022 firmware: the TV now wants the CNAME (`hdmi1`, `cast`) instead of the display name (HDMI-1) and a fresh HASHVAL. Apps still worked | HA core #83689 (2022-12-09, closed "not planned" 2023-05-30) [S25]; pyvizio #135 (2022-12-09) and #140 (2023-03-11, still failing 2025-05-18) [S34], [S35]; exiva #36 (2022-12-16) [S39]; HA thread (2022-12) [S27] | TV/API change; libraries that never followed it are a driver fault | Read the input list and use each input's CNAME. Read `current_input` for its HASHVAL right before every write, retry once on a HASHVAL error, and verify by reading back. If all that fails, fall back to `INPUT_NEXT` key cycling with verification |
| C3 | An app's name changed ("Prime" became "Prime Video"), so selection by name broke | HA thread (2022-11-17) [S27] | Driver fault (matching by display name) | Key apps by `APP_ID` and `NAME_SPACE`, keep display names as labels only |
| C4 | Volume control vanished after a firmware update: the TV's audio settings no longer contain `volume` (log: `KeyError: 'volume'`) | HA community, M65Q6-L4 firmware 86.910.19(.1-2) (2026-08-10, fixed by a library update 2026-09-02) [S28]; vizaio notes [S36] | TV/API change | Use the flat `/audio/volume/level` and `/audio/volume/mute` endpoints on volume-V2 firmware, fall back to the `audio/volume` settings item, and keep working when either is absent |
| C5 | No volume level feedback: the HomeSeer plugin's authors say the TV does not report volume; Solidified documents no volume feedback; an annex4 LG driver showed none | HomeSeer guide [S45]; Solidified docs [S2]; C4 Forums snippet [S19] | Driver fault (the API does report the level) | Poll and publish the level 0 to 100 to the Control4 volume slider; read back after each change |
| C6 | Volume commands do nothing for a soundbar on the optical output | C4 Forums, user of the annex4 driver **[snippet; date unknown]** [S19]; HomeSeer guide [S45] | TV/API limitation | Read the TV-speaker and audio-output settings. Show "TV speakers off" in Composer, and let the dealer route volume to the receiver driver instead |
| C7 | The commercial driver was abandoned: vendor site down, support e-mail unanswered, licences fail after a controller replacement or Director upgrade | C4 Forums annex4 threads (2025) **[snippets]** [S13]; annex4 sites down (2026-12-05) [S14]; reseller page 404 [S10] | Vendor fault | Free, Apache-2.0, source public, no licence server or internet check-in, nothing to expire |
| C8 | TV's API stops answering after about a day until the TV is rebooted; a SmartCast soundbar went unavailable every ~18 h until a firmware update | exiva #17, 2017 M-series (2018-05-22) [S40]; HA community (2020-09-17) [S31] | TV/API limitation | One request at a time, modest polling, timeouts like VIZIO's own app, backoff. Show a "TV not responding" status instead of failing silently |
| C9 | State flips between "unavailable" and "off" | HA community, P75-C1 (2020-05-06 to 2022-03-13) [S30]; HA PR #46864 (2021-02-24) [S26] | Partly TV (network sleeps when off), partly driver presentation | Keep connection state and power state as separate properties. While the TV is unreachable and was last seen off, report Off, not an error |
| C10 | The driver loses the TV when its IP address changes, so vendors ask for a static IP | HomeSeer guide [S45]; Solidified docs [S2]; Hubitat [S46] | Driver fault | mDNS discovery of `_viziocast._tcp` and following the TV by identity (serial, ESN or MAC) to its new address, as HA does on rediscovery [S22], [S23] |
| C11 | Firmware moved the API from port 9000 to 7345, and a paired TV then had to be deleted and paired again | HomeSeer guide [S45]; exiva notes [S37]; exiva #17 [S40] | Driver fault | Probe 7345 then 9000 on every reconnect, validated by a real `deviceinfo` read (as vizaio does), and keep the token |
| C12 | SSDP M-SEARCH discovery stopped finding the TV after firmware 4.70.27-3 | exiva #31 (2021-12-24, no fix) [S41] | TV/API change | Discover with mDNS, which VIZIO's own app uses exclusively per vizaio; SSDP only as a fallback [S36] |
| C13 | Pairing trouble: the TV shows a PIN but `/pairing/start` returns FAILURE; pairing fails if the TV was off; the PIN appears only briefly | exiva #43 (2025-02-15, open) [S43]; pyvizio README [S32]; Hubitat [S46] | TV/API limitation | Check that the TV is on before pairing, cancel any stale pairing first, report the TV's result code in plain words, and allow a quick retry |
| C14 | Pairing again with the same device id invalidates the earlier token at once | vizaio README [S36] | Driver design (a shared or fixed device id) | Give each driver instance a unique, stable device id. Detect `REQUIRES_PAIRING` and show "Pairing lost, pair again" |
| C15 | The public app-list URL stopped working; one plugin rebuilds its app buttons from VIZIO's server at every start and loses custom changes | exiva #37 (2023-02-28) [S38]; HomeSeer guide [S45] | TV/API (VIZIO's CDN) and driver design | Bundle the app table in the driver, let the dealer add custom apps by id, and never need the internet |
| C16 | SMARTCAST is a virtual input: switching away closes the app, and switching back does not resume it | HomeSeer guide [S45] | TV limitation | Model apps as sources that relaunch the app; never rely on "previous input" for apps |
| C17 | CEC side effects: the TV turns on and off with the Apple TV; advice was to disable CEC and use a wired network | C4 Forums **[snippet; date unknown]** [S18] | TV setting | Document the CEC interplay in the Documentation tab; optionally read and show the TV's CEC setting |
| C18 | Split control: a household disliked using the VIZIO driver for sound and another driver for everything else | C4 Forums **[snippet]** [S18] | Driver fault (incomplete feature set) | One driver with the whole key set, volume and inputs, so no second remote or driver is needed |
| C19 | Discrete mute on and off may behave as a toggle | openHAB docs [S44] | TV/API | Use `/audio/volume/mute` where available; otherwise read the mute state after the command and correct it |
| C20 | Setting an absolute volume is erratic with a soundbar on HDMI ARC | Hubitat known issue (2020-01-29) [S46] | TV/API | Detect the ARC or external audio output and switch to step keys or hand volume to the receiver |
| C21 | Community integrations stall: HA's maintainer has never owned a SmartCast TV and closed the input bug "not planned"; the pyvizio fixes sit unmerged | HA #83689 [S25]; pyvizio #135, #140 and PR #198 [S34], [S35] | Maintenance fault | The owner has the hardware. Record every firmware the driver was tested on, and keep a regression list of the known firmware changes |
| C22 | The HA integration could not power two 65-inch TVs on or off; the owner used HomeKit pairing instead | HA community (2026-01-09) [S29] | Probably TV power mode or network standby **[unverified]** | Same as C1; also report why the power-on failed (Eco mode, no answer to WOL) |
| C23 | Slow feedback: Chowmain's driver may take 12 s to confirm an input and polls it every 10 s; HA polls every 30 s | Chowmain KB [S8]; HA docs [S22] | Driver design (the TV is also slow) | Read back right after every command and poll faster for a few seconds after a change, slowly when idle; use `/state_extended` where the firmware has it |
| C24 | Writing an invalid setting value may brick the set | exiva README warning [S37] | TV/API risk | Only write values taken from the TV's own option list (`menu_native/static/...`); never free text |
| C25 | IR era: VIZIO's IR drivers lack discrete inputs and discrete power, so input switching is painful | Control4 database notes [S15]; C4 Forums thread title about moving an input from HDMI 1 to HDMI 5 [S21]; 2016 dealer comment **[snippet]** [S20] | Driver/TV (IR has no discrete codes) | Use the IP API's discrete inputs and power |

## 4. Other ecosystems: features worth borrowing

| Ecosystem | What it offers | Worth borrowing |
|---|---|---|
| **Home Assistant** `vizio` (uses `vizaio` 0.7.1, quality scale "platinum") [S22], [S23], [S24] | Zeroconf discovery of `_viziocast._tcp.local.` with automatic address update. Setup without a token starts on-screen PIN pairing. Power with state; volume by a configurable step and as an absolute level; mute. Sources merge physical inputs and apps, with app include and exclude lists. Sound-mode selection; play, pause and next/previous (channel on TVs); current app name. A remote entity with the full key set, repeats and delays. Actions to type text and to change any setting. App catalogue refreshed daily, with a bundled fallback. Troubleshooting notes on Eco mode. Polls every 30 s | Discovery with address follow-up; app include/exclude; "type text" for search fields; generic "set any TV setting" from the TV's own option lists; Eco-mode troubleshooting text |
| **vizaio** (MIT, the library behind HA) [S36] | Port probe 7345 then 9000, validated by a `deviceinfo` read. HASHVAL-aware writes with one retry. One request at a time per device. Timeouts copied from VIZIO's Android app (connect 2 s, write 3 s, read 10 s; 30 s for commands). `/state_extended` returns power, power mode, input, app, screen and media state in one request on firmware from about 2022. Flat volume-V2 endpoints. Notes that re-pairing with the same device id revokes the old token. "Blank screen": panel off, audio on | Everything in this row, as behaviour (not code): the probe, the serialised requests, the timeouts, `/state_extended`, volume V2, and a "picture off" command for music listening |
| **openHAB** binding [S44] | mDNS discovery; volume as a 0–100 % dimmer; source list from the TV; `activeApp` launches apps from an editable JSON list and shows the `APP_ID` and `NAME_SPACE` of an unknown running app so it can be added; a write-only `button` channel; warns about Eco mode; notes that mute on and off may only toggle | "Capture the running unknown app" to add it as a custom app; volume as percent |
| **HomeSeer** VizioTV plugin (Three Palms, 2021) [S45] | Discovers TVs. Checks Power Mode at the end of pairing and logs advice to leave Eco. Probes both ports. Builds the input list from the TV and uses the owner's custom input names (read only at pairing). Explains the SMARTCAST virtual input. Volume up/down/mute without a level. App list fetched from VIZIO and filtered by country | The Eco check at pairing; using the TV's custom input names (but re-read them, not only at pairing) |
| **Hubitat** community driver (2020) [S46] | Power, mute, volume up/down/set, channel up/down, child devices per input. Manual pairing with unique pairing id and name per hub. Requires Quick Start. No push, so polling or refresh from rules | Unique pairing identity per controller (see C14) |
| **Homebridge** `homebridge-vizio` [S47] | Power on and off only **[search snippet; listing may be stale]** | Nothing beyond a reminder that power alone is the minimum |
| **Crestron Home** [S48] | Lists VIZIO among supported TV manufacturers, marked as a driver written by Crestron; protocol and features not public **[unverified]** | A sign that the leading competitor platform treats VIZIO as a first-class TV brand |
| **Savant, RTI, URC, Josh.ai** [S54] | Searches found no VIZIO driver or profile for any of them; they did return other brands' pages from RTI's driver store [S53], but no VIZIO entry. Their dealer portals are login-walled and were not checked **[unverified]** | n/a |

## 5. "Must beat": what our free driver must have

Each item is tied to rows above (M = matrix in section 2, C = complaint in section 3).

1. **Free with no strings.** Apache-2.0, no licence driver, no cloud check-in, no trial expiry, no internet needed at any point. The paid drivers cost $120 to $150 per TV and depend on a vendor licence service (M: price column; C7).
2. **Power on from off that actually works, and says why when it cannot.** At pairing and on every connect, read the TV's power mode and show it in Composer. Offer a "Set Quick Start" action. Capture both MACs while the TV is on and send Wake-on-LAN to both, then the power-on key once the API answers. Document IR as the Eco-mode fallback (M: power column; C1, C22).
3. **Truthful power and connection state.** "Off, network asleep" is different from "not responding", and the state does not flap (C9).
4. **Discovery and address following.** Find TVs by mDNS `_viziocast._tcp` and follow a TV to a new IP by its identity, so no static IP is required. No commercial driver documents discovery (M: discovery column; C10, C12).
5. **Port auto-probe.** Try 7345 then 9000 on every reconnect, validated by a real read, without pairing again after a firmware moves the port (M: protocol column; C11).
6. **Pairing that cannot strand the dealer.** Check that the TV is on, cancel stale pairings, enter the PIN in Composer, show the TV's result code in plain words, use a unique device id per driver instance, and detect a revoked token ("pair again") (M: pairing column; C13, C14).
7. **Discrete inputs that survive firmware changes.** Use CNAMEs with a fresh HASHVAL and one retry, verify by reading back, and fall back to cycling (C2, C25).
8. **Inputs and names from the TV.** Read the input list and the owner's custom input names, re-read them on every connect and on demand, and map them to the Control4 inputs, including hidden or missing inputs (C2; HomeSeer row in section 4).
9. **Absolute volume with feedback.** Report the level 0 to 100 to the Control4 slider, using volume-V2 endpoints where present and the settings item otherwise, with ramping on press-and-hold. Neither Solidified nor annex4 documents volume feedback (M: volume column; C4, C5).
10. **Discrete mute with read-back,** corrected if the TV toggled instead (C19).
11. **External-audio awareness.** Detect TV speakers off, optical or ARC, and say so instead of silently failing to change the volume (C6, C20).
12. **The complete remote in one driver.** Navigation, OK, Back, Exit, Menu, Home, Info, CC, Picture mode, Wide, transport, and channel and number keys where the model has a tuner. Press-and-hold ramping (annex4 had it) and remappable buttons (Solidified has four) (M: nav column; C18).
13. **Model awareness.** Hide channel, number and Last keys on sets without a tuner, such as the E65-E1 (Headline finding 5; appendix).
14. **Apps keyed by id, not name.** A bundled catalogue, current-app feedback, capture of an unknown running app, dealer-added custom apps, and apps as Control4 sources or mini apps. This must match Chowmain's 50 mini apps and 25 app sources without its cloud dependence (M: app column; C3, C15, C16).
15. **Picture and audio settings no competitor offers.** Picture mode, sound mode or EQ and other settings, written only with values from the TV's own option lists (M: settings column, all "n.d."; C24).
16. **Fast but gentle state feedback.** Read back right after each command, poll briefly faster after a change and slowly when idle, use `/state_extended` where supported, send one request at a time with timeouts like VIZIO's app, and back off when the TV stops answering. This should beat Chowmain's 10 to 12 s input confirmation (M: feedback column; C8, C23).
17. **Programming support.** Events (power, input, app, volume and mute changes, connection lost or restored), variables for the same states, and conditionals. None of the competitors documents any (M: Solidified details).
18. **Composer status a dealer can act on.** Connection, pairing state, power mode, model, firmware and API version, port, both MACs, last error, and the time of the last good reply. Solidified shows only Pairing State and Power State (M: Solidified details).
19. **Firmware-drift resilience.** Detect the API version, try the modern and legacy endpoint paths (`admin_and_privacy` versus `system`), log unknown replies, and offer a diagnostics action that writes a report without private data (C2, C4, C12, C21).
20. **Any number of TVs** per project, each with its own pairing and no per-TV licence (M: price column).
21. **Documentation tab with the real-world caveats:** Eco versus Quick Start, CEC, external audio, the E65-E1's missing tuner, and why no static IP is needed (C1, C6, C17).
22. **Broad OS support.** Solidified needs OS 3.3.0 or later; our driver targets OS 3.x and 4.x with a stated minimum (M: OS column).

## 6. Appendix: SmartCast local API facts

Context for the list above, as documented by `pyvizio` (MIT), `vizaio` (MIT) and `exiva/Vizio_SmartCast_API` (no licence file, so read only). Paths and codes are facts about the TV's interface. Nothing here is copied code. Facts we will check on our own E65-E1 before relying on them are marked **[to verify on hardware]**.

**Where this appendix and [`01-smartcast-api.md`](01-smartcast-api.md) differ, research 01 wins:** it was read live on the owner's E65-E1. Four differences, found when this note was reviewed on 2026-12-05:

- The E65's certificate CN is `SX7.prod.vizio.com`. `BG2.prod.vizio.com` belongs to the 2016 Marvell sets. Either way the CN names the platform, so it never matches an address (01 §1.2).
- HTTP status codes do carry meaning on the E65: 403 for a missing or bad token, 404 for a route the firmware lacks. A driver reads the status first, then `STATUS.RESULT` (01 §1.3).
- The API keeps answering in standby when the TV is in Quick Start, as the owner's set is (LIVE). It stops only in Eco mode (01 §1.8).
- The E65 lists four HDMI inputs, `hdmi1` to `hdmi4`, in its `deviceinfo` (01 §0). The manual's three-HDMI picture is the family's.

- **Ports and transport.**
  - Port 9000 on firmware before 4.0 and 7345 from 4.0 on [S37]. pyvizio tries 7345 and 9000, with a 5 s default timeout [S33]. vizaio probes 7345 then 9000 and accepts a port only after a real `deviceinfo` read [S36].
  - HTTPS only, with a certificate whose CN is `BG2.prod.vizio.com`, so validation against the address fails [S37]. pyvizio and vizaio turn certificate checking off [S33], [S36].
  - The token goes in an `AUTH` header, and bodies are JSON [S37]. vizaio also sends a `VIZIO-SmartCast-Source` header [S36].
  - Results are reported in `STATUS.RESULT`, not in HTTP status codes [S37]. Result codes include `SUCCESS`, `INVALID_PARAMETER`, `HASHVAL_ERROR`, `BLOCKED` (device busy), `REQUIRES_PAIRING`, `PAIRING_DENIED`, `CHALLENGE_INCORRECT`, `MAX_CHALLENGES_EXCEEDED` and `URI_NOT_FOUND` [S36], [S37].
- **Pairing** [S37], [S33], [S36].
  - `PUT /pairing/start` with `DEVICE_NAME` and `DEVICE_ID` returns `PAIRING_REQ_TOKEN` and `CHALLENGE_TYPE`.
  - `PUT /pairing/pair` with `DEVICE_ID`, `CHALLENGE_TYPE`, `RESPONSE_VALUE` (the PIN on screen) and `PAIRING_REQ_TOKEN` returns `ITEM.AUTH_TOKEN`.
  - `PUT /pairing/cancel` ends a pairing.
  - The TV should be on while pairing [S32]. Pairing again with the same `DEVICE_ID` revokes the earlier token immediately [S36]. Whether tokens ever expire is an open question (exiva #40, 2023, unanswered) [S42].
- **Power.**
  - Power state: `GET /state/device/power_mode`, value in `ITEMS[0].VALUE` [S37], [S33].
  - Power keys: codeset 11, code 0 off, 1 on, 2 toggle [S33].
  - While the TV sleeps its HTTP server stops, so it is woken with a Wake-on-LAN magic packet, which does not work in Eco mode [S37].
  - On the E-series of the E65-E1, Eco is the default and uses under 0.5 W when off. Quick Start powers on faster and powers on when content is cast (manual p. 26) [S49].
- **Device information.**
  - `GET /state/device/deviceinfo` needs no token [S36].
  - `GET /system/versions` [S36].
  - Serial number and firmware version sit under `/menu_native/dynamic/tv_settings/system/system_information/tv_information/`, or under `.../admin_and_privacy/system_information/...` on newer firmware; the ESN is under `uli_information/esn` [S33], [S36].
- **One-request state.** `GET /state_extended` on firmware from about 2022 returns power, power mode, input with its HASHVAL, app, screen mode and media state together [S36]. The 2017 E65-E1 probably lacks it **[to verify on hardware]**.
- **Keys.** `PUT /key_command/` with `{"KEYLIST": [{"CODESET": n, "CODE": n, "ACTION": "KEYPRESS"}]}`, where the action is `KEYPRESS`, `KEYDOWN` or `KEYUP` (hold and release) [S37], [S33]. From pyvizio's TV table [S33]:

  | Function | Codeset, code |
  |---|---|
  | Seek forward, seek back, pause, play | 2,0 · 2,1 · 2,2 · 2,3 |
  | Down, left, OK, up, right | 3,0 · 3,1 · 3,2 · 3,8 · 3,7 |
  | Back, SmartCast, CC toggle, Info, Menu, Home | 4,0 · 4,3 · 4,4 · 4,6 · 4,8 · 4,15 |
  | Volume down, volume up, mute off, mute on, mute toggle | 5,0 · 5,1 · 5,2 · 5,3 · 5,4 |
  | Picture mode, picture size | 6,0 · 6,2 |
  | Next input | 7,1 |
  | Channel down, up, previous | 8,0 · 8,1 · 8,2 |
  | Exit | 9,0 |
  | Power off, on, toggle | 11,0 · 11,1 · 11,2 |

- **Inputs.**
  - List: `GET /menu_native/dynamic/tv_settings/devices/name_input` (custom names in `VALUE.NAME`).
  - Current input: `GET .../devices/current_input`, which returns the value and the `HASHVAL`.
  - Change: `PUT .../devices/current_input` with `{"REQUEST": "MODIFY", "VALUE": <input>, "HASHVAL": <from the current_input read>}` [S37].
  - Since late-2022 firmware the value must be the CNAME (`hdmi1`, `cast`). The CNAME also worked on at least one older set [S39].
  - `SMARTCAST` as the current input means an app is running [S32].
- **Volume.**
  - The level is item `volume` of the audio settings (`/menu_native/dynamic/tv_settings/audio`), maximum 100 on TVs [S33], [S36].
  - Some firmware leaves `volume` and `mute` out of that collection [S36], [S28].
  - Volume-V2 firmware (API version 2.0.0-2031.0014 or later) has flat endpoints that need no HASHVAL: `GET` and `PUT /audio/volume/level`, and `GET` and `PUT /audio/volume/mute` [S36].
  - Relative steps go as key presses (codeset 5) [S36].
- **Settings.**
  - Read: `GET /menu_native/dynamic/tv_settings/{group}`. Option lists: `/menu_native/static/tv_settings/...`.
  - Write: `PUT .../{group}/{item}` with `REQUEST: "MODIFY"`, the item's `HASHVAL` and the value [S37], [S33].
  - Groups include `picture`, `audio`, `timers`, `network`, `channels`, `closed_captions`, `devices`, `system`, `mobile_devices` and `cast` [S37].
  - An invalid value may brick the set [S37].
  - HA exposes this generically as "update setting" (type, name, value) [S24]. The Power Mode item's exact path is **[to verify on hardware]**.
- **Apps.**
  - Launch: `PUT /app/launch` with `{"VALUE": {"APP_ID": ..., "NAME_SPACE": n, "MESSAGE": ...}}`. Current app: `GET /app/current` [S37], [S33].
  - Catalogue: `https://scfs.vizio.com/appservice/vizio_apps_prod.json` and `app_availability_prod.json` (used by vizaio with a bundled fallback). The older catalogue link died in 2023 [S36], [S38].
  - The E-series got on-screen SmartCast apps in an automatic update of August 2017 [S50].
- **Discovery.**
  - mDNS service `_viziocast._tcp.local.`, which VIZIO's own app uses exclusively per vizaio and HA's manifest declares [S36], [S23].
  - Legacy SSDP: `ST: urn:schemas-kinoma-com:device:shell:1` to 239.255.255.250:1900 [S37]; vizaio's fallback uses the DIAL target `urn:dial-multiscreen-org:device:dial:1`, keeping only manufacturer VIZIO [S36].
- **Pacing.** vizaio sends one request at a time per device and uses the Android app's timeouts (connect 2 s, write 3 s, read 10 s; commands 30 s), because slow sets can take seconds to acknowledge a key [S36]. A TV in Eco mode does not answer at all while off [S22], [S37].
- **E65-E1 specifics** (E-series manual covering E55-E1 to E80-E3) [S49].
  - The input menu shows CAST, HDMI-1 to HDMI-3 and COMP; inputs vary by model.
  - Inputs can be renamed with preset or custom names (p. 24).
  - Channel Up/Down, Last, the number pad and Dash are "Not supported on this model", so there is no tuner.
  - CEC settings are on p. 26. The set has an Ethernet port as well as Wi-Fi.

## 7. Sources

All accessed 2026-12-05. "Snippet" means the page refused automated fetching and only a search engine's title or excerpt was seen.

| Id | Source | Notes |
|---|---|---|
| S1 | [DriverCentral: Vizio TV (Solidified)](https://drivercentral.io/platforms/control4-drivers/audio-video/vizio-tv/) | Listing, price, requirements, revisions |
| S2 | [Solidified Vizio TV documentation (PDF)](https://drivercentral.io/index.php?dispatch=dc_docs.get&doc_id=22) | Setup, properties, actions, troubleshooting |
| S3 | [DriverCentral search "vizio"](https://drivercentral.io/index.php?subcats=Y&pcode_from_q=Y&pshort=Y&pfull=Y&pname=Y&pkeywords=Y&search_performed=Y&q=vizio&dispatch=products.search), [search "smartcast"](https://drivercentral.io/index.php?subcats=Y&pcode_from_q=Y&pshort=Y&pfull=Y&pname=Y&pkeywords=Y&search_performed=Y&q=smartcast&dispatch=products.search) | One result each |
| S4 | [DriverCentral: Trial and Showroom](https://drivercentral.io/trial-and-showroom/) | Trial length set by developer |
| S5 | [DriverCentral: What is the Cloud Driver?](https://help.drivercentral.io/121946-What-Is-the-Cloud-Driver) | Snippet: required for licences and trials, hourly check-in |
| S6 | [Chowmain: Vizio Smart TV driver](https://chowmain.software/drivers/control4-vizio) | JavaScript page; price, trial, version from search engine copy **[partly verified]** |
| S7 | [Connected Magazine: Chowmainsoft releases Control4 driver for VIZIO SmartCast TVs](https://connectedmag.com.au/chowmainsoft-releases-control4-driver-for-vizio-smartcast-tvs/) | Dated 12/10/2026 (day-first) |
| S8 | [Chowmain KB: Control4 Vizio input does not change](https://help.chowmain.software/portal/en/kb/articles/control4-vizio-input-does-not-change-from-control4) | 12 s wait, 10 s input poll, diagnostics |
| S9 | [Chowmain KB: How to install Chowmain Control4 drivers](https://help.chowmain.software/portal/en/kb/articles/how-to-install-chowmain-control4-drivers) | Licensing, Project Agent, OS 3.1.3 default |
| S10 | [Automated Now listing, Wayback snapshot 2025-07-16](http://web.archive.org/web/20250716200959/https://automatednow.com/control4-driver-vizio-smartcast-tv/); [live URL (404)](https://automatednow.com/control4-driver-vizio-smartcast-tv/) | annex4 driver, $150, features, firmware |
| S11 | [Residential Systems review, VIZIO 75-inch P-Series (2019-01-02)](https://www.residentialsystems.com/technology/review-vizio-75-inch-p-series-4k-hdr-smartcast-tv) | annex4 setup, LiNK, Quick Start |
| S12 | [C4 Forums: annex4 Vizio SmartCast IP driver open beta](https://www.c4forums.com/forums/topic/25419-annex%E2%81%B4-vizio-smartcast-ip-driver-open-beta/) | 403; snippets (2018, 60-day trial, 0.2.75, HDMI 5) |
| S13 | [C4 Forums: Annex4 Hydrawise support MIA](https://www.c4forums.com/forums/topic/48687-annex4-hydrawise-driver-support-mia), [C4 Forums: Annex4](https://www.c4forums.com/forums/topic/50418-annex4/), [annex4 VS Code extension](https://github.com/annex4-inc/vscode-control4-ext) | 403; snippets on support status (2025) |
| S14 | [annex4.link](https://annex4.link/) (connection refused), [annex4.com](https://www.annex4.com/) (TLS error) | Vendor sites unreachable |
| S15 | [Control4 driver database, query "vizio" (JSON)](https://drivers.control4.com/solr/drivers/browse?q=vizio), [faceted by manufacturer](https://drivers.control4.com/solr/drivers/browse?fq=manufacturer:%22Vizio%22), [query "hisense"](https://drivers.control4.com/solr/drivers/browse?q=hisense) | Five IR drivers, none certified; Hisense 57 |
| S16 | [Open C4 Drivers](https://openc4drivers.github.io/), [index.json](https://openc4drivers.github.io/api/v1/index.json) | 347 drivers, no VIZIO |
| S17 | [Cindev (Cinegration) watch/listen drivers](https://www.cindev.com/watch/listen) | No VIZIO |
| S18 | [C4 Forums: help with vizio driver](https://www.c4forums.com/forums/topic/38040-help-with-vizio-driver/) | 403; snippet (offline, pairing, CEC, split drivers) |
| S19 | [C4 Forums: Vizio soundbar problems](https://www.c4forums.com/forums/topic/10115-vizio-soundbar-problems/), [C4 Forums: Annex4 LG driver issues](https://www.c4forums.com/forums/topic/23060-annex4-lg-driver-issues/) | 403; snippets (optical soundbar volume; no volume feedback) |
| S20 | [C4 Forums: Vizio TVs vs](https://www.c4forums.com/forums/topic/21296-vizio-tvs-vs/) | 403; snippet (2016 dealer comment) |
| S21 | [C4 Forums: Vizio HDMI 1 to HDMI 5, now have to change manually](https://www.c4forums.com/forums/topic/20461-needing-remote-help-see-last-post-need-help-had-to-switch-vizio-hdmi-from-inputhdmi-1-to-inputhdmi-5-now-have-to-manually-change/) | Title only |
| S22 | [Home Assistant: VIZIO SmartCast integration](https://www.home-assistant.io/integrations/vizio/) | Features, 30 s polling, Eco troubleshooting |
| S23 | [HA vizio manifest.json](https://raw.githubusercontent.com/home-assistant/core/dev/homeassistant/components/vizio/manifest.json), [coordinator.py](https://raw.githubusercontent.com/home-assistant/core/dev/homeassistant/components/vizio/coordinator.py), [media_player.py](https://raw.githubusercontent.com/home-assistant/core/dev/homeassistant/components/vizio/media_player.py) | vizaio 0.7.1, zeroconf, platinum, 30 s and daily app refresh |
| S24 | [HA action vizio.update_setting](https://www.home-assistant.io/actions/vizio.update_setting/) | Generic setting writes |
| S25 | [home-assistant/core #83689](https://github.com/home-assistant/core/issues/83689) | Input selection broken; closed not planned |
| S26 | [home-assistant/core PR #46864](https://github.com/home-assistant/core/pull/46864) | Unreachable Eco-mode TVs set up as unavailable |
| S27 | [HA community: Vizio TV Integration](https://community.home-assistant.io/t/vizio-tv-integration/372376/49) | Prime renamed; hdmi1; HASHVAL |
| S28 | [HA community: volume entities disappeared](https://community.home-assistant.io/t/ha-vizio-smartcast-integration-volume-entities-disappeared/1020698) | 2026 firmware dropped volume from settings |
| S29 | [HA community: Vizio TV power solution with HomeKit](https://community.home-assistant.io/t/vizio-tv-power-solution-with-homekit/972584) | 2026-01-09 |
| S30 | [HA community: toggles between unavailable and off](https://community.home-assistant.io/t/vizio-tv-toggles-between-unavailable-and-off/193453) | 2020 to 2022 |
| S31 | [HA community: sound bar unavailable after ~18 hours](https://community.home-assistant.io/t/vizio-smartcast-sound-bar-go-unavailable-after-18-hours/227559) | 2020-09-17 |
| S32 | [pyvizio README](https://github.com/raman325/pyvizio) | MIT; maintenance mode; pairing, commands |
| S33 | [pyvizio const.py](https://raw.githubusercontent.com/raman325/pyvizio/master/pyvizio/const.py), [_protocol.py](https://raw.githubusercontent.com/raman325/pyvizio/master/pyvizio/api/_protocol.py) | Endpoints, key codes, ports, timeout |
| S34 | [pyvizio #135](https://github.com/raman325/pyvizio/issues/135) | Sources no longer work (2022) |
| S35 | [pyvizio #140](https://github.com/raman325/pyvizio/issues/140) | Cannot switch inputs (2023 to 2025) |
| S36 | [vizaio README](https://github.com/raman325/vizaio); source [endpoints.py](https://raw.githubusercontent.com/raman325/vizaio/main/src/vizaio/endpoints.py), [client.py](https://raw.githubusercontent.com/raman325/vizaio/main/src/vizaio/client.py), [discovery.py](https://raw.githubusercontent.com/raman325/vizaio/main/src/vizaio/discovery.py), [apps.py](https://raw.githubusercontent.com/raman325/vizaio/main/src/vizaio/apps.py) | MIT; v0.7.1 released 2026-11-20 |
| S37 | [exiva/Vizio_SmartCast_API README](https://github.com/exiva/Vizio_SmartCast_API) | No licence file; read only |
| S38 | [exiva issues list](https://github.com/exiva/Vizio_SmartCast_API/issues?q=is%3Aissue) | Includes #37 (app list link dead, 2023-02-28) |
| S39 | [exiva #36](https://github.com/exiva/Vizio_SmartCast_API/issues/36) | Input CNAME change (2022-12-16) |
| S40 | [exiva #17](https://github.com/exiva/Vizio_SmartCast_API/issues/17) | TV stops responding (2018-05-22) |
| S41 | [exiva #31](https://github.com/exiva/Vizio_SmartCast_API/issues/31) | M-SEARCH stopped (2021-12-24) |
| S42 | [exiva #40](https://github.com/exiva/Vizio_SmartCast_API/issues/40) | Token expiry unknown (2023-04-19) |
| S43 | [exiva #43](https://github.com/exiva/Vizio_SmartCast_API/issues/43) | Pairing start FAILURE (2025-02-15) |
| S44 | [openHAB Vizio binding](https://www.openhab.org/addons/bindings/vizio/) | Channels, app JSON, Eco note |
| S45 | [HomeSeer VizioTV plugin guide (PDF, 2021-08-23)](https://plugins.homeseer.com/guides/484_VizioTV%20Plugin%20for%20HS4.pdf) | Eco check, ports, names, apps |
| S46 | [Hubitat: Vizio SmartCast Display Driver](https://community.hubitat.com/t/beta-vizio-smartcast-display-driver/33155) | 2020; Quick Start, ARC issue |
| S47 | [npm: homebridge-vizio](https://npmjs.com/package/homebridge-vizio) | Snippet: power only |
| S48 | [Crestron Home: supported manufacturers](https://www.crestron.com/home) | VIZIO listed, written by Crestron |
| S49 | [VIZIO user manual, E55-E1 to E80-E3 incl. E65-E1 (PDF)](https://cdn.vizio.com/documents/e65e0/um-e65e0.pdf) | Eco default, no tuner, inputs, renaming |
| S50 | [VIZIO: SmartCast update (2017-08-08)](https://www.vizio.com/en/news/2017/aug/vizio-announces-smartcast-update) | On-screen apps; model list not on the page |
| S51 | [VIZIO V-Series user manual 2022 (PDF)](https://www.vizio.com/content/dam/asset-portal/us/en/2022/tv/documentation/v-series/V-Series_UM_EN.pdf) | Snippet: Power Mode Eco and Quick Start still present |
| S52 | [Reddit r/C4diy search](https://www.reddit.com/r/C4diy/search/?q=vizio&restrict_sr=1) | Unreachable for the fetcher |
| S53 | [RTI driver store](https://driverstore.rticontrol.com/) | Not searched directly (search engine only) |
| S54 | Web searches of 2026-12-05 for each vendor named in section 2.5 and for Savant, RTI, URC, Josh.ai, GitHub and c4diy VIZIO drivers | No matching product found; an absence has no single URL; dealer portals not checked |
| S55 | [CE Pro: BlackWire presents Control4 drivers (HouseLogix catalogue)](https://www.cepro.com/news/blackwire_control4_home_automation_homekit_freshdesk_roku_notifications/2885/) | Snippet: drivers formerly sold through HouseLogix |

[S1]: https://drivercentral.io/platforms/control4-drivers/audio-video/vizio-tv/
[S2]: https://drivercentral.io/index.php?dispatch=dc_docs.get&doc_id=22
[S3]: https://drivercentral.io/index.php?subcats=Y&pcode_from_q=Y&pshort=Y&pfull=Y&pname=Y&pkeywords=Y&search_performed=Y&q=vizio&dispatch=products.search
[S4]: https://drivercentral.io/trial-and-showroom/
[S5]: https://help.drivercentral.io/121946-What-Is-the-Cloud-Driver
[S6]: https://chowmain.software/drivers/control4-vizio
[S7]: https://connectedmag.com.au/chowmainsoft-releases-control4-driver-for-vizio-smartcast-tvs/
[S8]: https://help.chowmain.software/portal/en/kb/articles/control4-vizio-input-does-not-change-from-control4
[S9]: https://help.chowmain.software/portal/en/kb/articles/how-to-install-chowmain-control4-drivers
[S10]: http://web.archive.org/web/20250716200959/https://automatednow.com/control4-driver-vizio-smartcast-tv/
[S11]: https://www.residentialsystems.com/technology/review-vizio-75-inch-p-series-4k-hdr-smartcast-tv
[S12]: https://www.c4forums.com/forums/topic/25419-annex%E2%81%B4-vizio-smartcast-ip-driver-open-beta/
[S13]: https://www.c4forums.com/forums/topic/50418-annex4/
[S14]: https://annex4.link/
[S15]: https://drivers.control4.com/solr/drivers/browse?q=vizio
[S16]: https://openc4drivers.github.io/
[S17]: https://www.cindev.com/watch/listen
[S18]: https://www.c4forums.com/forums/topic/38040-help-with-vizio-driver/
[S19]: https://www.c4forums.com/forums/topic/10115-vizio-soundbar-problems/
[S20]: https://www.c4forums.com/forums/topic/21296-vizio-tvs-vs/
[S21]: https://www.c4forums.com/forums/topic/20461-needing-remote-help-see-last-post-need-help-had-to-switch-vizio-hdmi-from-inputhdmi-1-to-inputhdmi-5-now-have-to-manually-change/
[S22]: https://www.home-assistant.io/integrations/vizio/
[S23]: https://raw.githubusercontent.com/home-assistant/core/dev/homeassistant/components/vizio/manifest.json
[S24]: https://www.home-assistant.io/actions/vizio.update_setting/
[S25]: https://github.com/home-assistant/core/issues/83689
[S26]: https://github.com/home-assistant/core/pull/46864
[S27]: https://community.home-assistant.io/t/vizio-tv-integration/372376/49
[S28]: https://community.home-assistant.io/t/ha-vizio-smartcast-integration-volume-entities-disappeared/1020698
[S29]: https://community.home-assistant.io/t/vizio-tv-power-solution-with-homekit/972584
[S30]: https://community.home-assistant.io/t/vizio-tv-toggles-between-unavailable-and-off/193453
[S31]: https://community.home-assistant.io/t/vizio-smartcast-sound-bar-go-unavailable-after-18-hours/227559
[S32]: https://github.com/raman325/pyvizio
[S33]: https://raw.githubusercontent.com/raman325/pyvizio/master/pyvizio/const.py
[S34]: https://github.com/raman325/pyvizio/issues/135
[S35]: https://github.com/raman325/pyvizio/issues/140
[S36]: https://github.com/raman325/vizaio
[S37]: https://github.com/exiva/Vizio_SmartCast_API
[S38]: https://github.com/exiva/Vizio_SmartCast_API/issues?q=is%3Aissue
[S39]: https://github.com/exiva/Vizio_SmartCast_API/issues/36
[S40]: https://github.com/exiva/Vizio_SmartCast_API/issues/17
[S41]: https://github.com/exiva/Vizio_SmartCast_API/issues/31
[S42]: https://github.com/exiva/Vizio_SmartCast_API/issues/40
[S43]: https://github.com/exiva/Vizio_SmartCast_API/issues/43
[S44]: https://www.openhab.org/addons/bindings/vizio/
[S45]: https://plugins.homeseer.com/guides/484_VizioTV%20Plugin%20for%20HS4.pdf
[S46]: https://community.hubitat.com/t/beta-vizio-smartcast-display-driver/33155
[S47]: https://npmjs.com/package/homebridge-vizio
[S48]: https://www.crestron.com/home
[S49]: https://cdn.vizio.com/documents/e65e0/um-e65e0.pdf
[S50]: https://www.vizio.com/en/news/2017/aug/vizio-announces-smartcast-update
[S51]: https://www.vizio.com/content/dam/asset-portal/us/en/2022/tv/documentation/v-series/V-Series_UM_EN.pdf
[S52]: https://www.reddit.com/r/C4diy/search/?q=vizio&restrict_sr=1
[S53]: https://driverstore.rticontrol.com/
[S55]: https://www.cepro.com/news/blackwire_control4_home_automation_homekit_freshdesk_roku_notifications/2885/
