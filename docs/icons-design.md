# Icons: the TV's own picture in Composer and on Navigators (#2)

Status: contract, 2026-12-05, issue #2, branch `feature/v1-2` (agent W6 of
[`v1-design.md`](v1-design.md) §7; the icon set of its §2). The seven PNG
files it specifies are committed, rendered at their own sizes by
[`tools/icons/render_tv.py`](../tools/icons/render_tv.py) and checked by
[`tools/icons/check_icons.py`](../tools/icons/check_icons.py). The look is
the owner's to approve before a release ships it (§7); the declaration in
`driver.xml` does not wait for that (I2).

The process, the rules and the tools are ported from the owner's AWOL
projector driver (`corytron/c4-awolvision-driver`, `docs/icons-design.md`,
its round 5 of 2026-12-04, the crisp low-poly icon he chose there), with
this driver's paths, model and numbers. Where this file differs from that
one, this file wins for this driver.

## 0. The decisions

| # | Decision | Why |
| --- | --- | --- |
| I1 | The device has **its own icon: the TV itself**, a slim-bezel flat panel on two splayed feet in the 2017 VIZIO E-series look (the house's E65-E1), drawn as a crisp, mirrored low-poly figure of flat-shaded facets, seen from the front right and a little above, with a soft contact shadow. Its screen shows a calm faceted gradient. | The owner's brief for this driver (2026-12-05), in the style he set for his drivers' icons (AWOL round 5: "crisp low-poly drawings with symmetric facets", never pixel art, grain or random triangulation). |
| I2 | The icon pair **and** the Navigator set are declared **in the first build that creates any device anywhere** (a beta, a dev build in a scratch room or the house's own): `<small>`, `<large>`, the proxy's `small_image` and `large_image`, and `navigator_display_option` inside `<capabilities>` (§3). | A proxy device's tree icon is fixed when the device is created ([`edge-cases-control4.md`](edge-cases-control4.md) F20); a `<capabilities>` entry added later costs a controller reboot, while the first build's costs nothing. |
| I3 | **Seven files**, all under the package's `www/icons/` (§2): the Composer pair, 16 and 32 px, and the Navigator set, 70, 90, 300, 512 and 1024 px. | FUND 19 (the pair, 96 DPI), UIB 104 and SDK-OS3 (the Navigator sizes); the folder and the `device/experience_<size>.png` names are Control4's own (FUND 21). |
| I4 | **Every file is rendered at its own size** from one model, each with its own level of detail; none is an enlargement or a reduction of another. | The owner's rule (AWOL N2, R15): crisp at every size. |
| I5 | **The committed PNGs are the source of truth.** The renderer needs numpy and is run by hand when the art changes; the checker is standard library only; `tools/build.sh` runs neither and packages the committed files as it packages every tracked file. | CI installs only the lint tools; a committed file is reviewed, attested and byte-identical in every package (AWOL I8, §8.2). |
| I6 | **No text, letter, logo, wordmark, badge or serial plate**, VIZIO's, Snap One's, Control4's or anyone's, at any size; the screen shows no picture, menu or app. | The repository is public and the icon identifies the product without its maker's marks; `NOTICE` carries the trademark lines. |
| I7 | No OS 4 vector icon ships. | No document read says where `driver.xml` names one or whether a driver outside Control4's database uses it (AWOL I5; R02 §12.2). |
| I8 | The style departs from Control4's smooth vector house look; the subject and function meet the template (§8, T63). | The owner's choice of the look for all his drivers. |

## 1. Sources

| Short name | What |
| --- | --- |
| FUND 19 | `~/c4-tools/reference/docs-driverworks-fundamentals/source/includes/19_driver_icon_management/_1-DRIVERICONMANAGEMENT.md`: the 16 px small and 32 px large image, 96 DPI, `image_source="c4z"` with a path below the package's `www/`, the proxy's `small_image` and `large_image` |
| FUND 21 | `…/docs-driverworks-fundamentals/source/includes/21_universal_minidrivers/_1-OVERVIEW.md`: artwork in `www/icons/`, `device/experience_70.png`, `_90`, `_300` |
| XML 15 | `~/c4-tools/reference/docs-driverworks-xml/source/includes/15_common_xml/_26-small.md`, `_27-large.md`, `_32-proxy.md` |
| UIB 104 | `~/c4-tools/reference/docs-driverworks-proxyprotocol-uibutton/source/includes/104_ui_button_proxy_capabilities/_1-UIBUTTONCAPABILITIES.md`: `navigator_display_option`, `display_icons`, `Icon` with `width` and `height`, and the `controller://driver/<driver file name>/` address rooted at `www/`, whose name must be the driver's file name |
| SDK-OS3, SDK-OS4 | Snap One's icon templates (`icon_templates/OS3/README.md`, `OS4/README.md`) as [`c4-av-guidelines.md`](c4-av-guidelines.md) and the AWOL project read them: 70, 90, 300, 512 and 1024 px for a driver that declares `display_icons`; the art in an 888 px box on the 1024 canvas, 68 from each side and 32 from the top |
| R02 | [`research/02-control4-tv-proxy.md`](research/02-control4-tv-proxy.md): the icon rows of the frame (§5.1) and what the AWOL house showed (its check B3: a `display_icons` set drawn in the Watch list on a Navigator, the app and a Halo) |
| AWOL | The owner's AWOL projector driver, `docs/icons-design.md` (rules R1 to R29, the committed set, the checker) and `tools/icons/render_device.py`, `tools/make_icons.py` (ported, with a "Ported from" line in each tool) |
| UNIT | The E65-E1's published size: 57.64 x 33.10 x 3.11 in without its stand, 57.64 x 35.66 x 11.42 in on it (VIZIO's specification as the retailers' and the manual's tables give it); its bezel, "a sizeable half-inch bezel" (Digital Trends' review of the E65-E1); its feet, two identical stands near the ends that go into the base of the set with two screws each, read off the line drawing on the stand page of VIZIO's quick start guide for the E65-E1 (§4.4) |

## 2. What the package needs

Every path is inside the `.c4z` (the package is `vizio_smartcast.c4z`) and,
in the repository, under `src/vizio_smartcast/`. `image_source="c4z"` makes
a path relative to the package's `www/` folder (FUND 19), and
`controller://driver/vizio_smartcast/` is that folder too (UIB 104). All
names are lower case.

| Size | Purpose | File in the package | Referenced by |
| --- | --- | --- | --- |
| 16x16 | Composer: the System Design tree, the Items pane | `www/icons/devices_sm/vizio_smartcast_16.png` | `<small image_source="c4z">` and the proxy's `small_image` |
| 32x32 | Composer: the List View | `www/icons/devices_lg/vizio_smartcast_32.png` | `<large image_source="c4z">` and the proxy's `large_image` |
| 70x70 | Navigator, smallest | `www/icons/device/experience_70.png` | `navigator_display_option` / `display_icons` on binding 5001 |
| 90x90 | Navigator | `www/icons/device/experience_90.png` | as above |
| 300x300 | Navigator; the app's Watch list draws about this size | `www/icons/device/experience_300.png` | as above |
| 512x512 | the app on high-resolution screens | `www/icons/device/experience_512.png` | as above |
| 1024x1024 | the app on high-resolution screens | `www/icons/device/experience_1024.png` | as above |

The pair keeps the Hue and AWOL drivers' file names and folders
(`devices_sm/<name>_16.png`, `devices_lg/<name>_32.png`), which Composer
showed on the house, under `www/icons/` with the Navigator set (FUND 19
leaves the folders below `www/` to the driver). Not used: FUND 21's
`device_sm.png` and `device_lg.png` names, `<identify_image>`, and the
undocumented `smimagepath` and `lgimagepath` attributes.

## 3. The `driver.xml` text (the coordinator's)

**1. In the header**, right after `<version>`:

```xml
<small image_source="c4z">icons/devices_sm/vizio_smartcast_16.png</small>
<large image_source="c4z">icons/devices_lg/vizio_smartcast_32.png</large>
```

**2. On the proxy** of [`v1-design.md`](v1-design.md) §2 (binding 5001,
name "VIZIO SmartCast TV"), three attributes more:

```xml
<proxy proxybindingid="5001" primary="True" name="VIZIO SmartCast TV" image_source="c4z" small_image="icons/devices_sm/vizio_smartcast_16.png" large_image="icons/devices_lg/vizio_smartcast_32.png">tv</proxy>
```

**3. Inside `<capabilities>`**, in the first build (I2):

```xml
<navigator_display_option proxybindingid="5001">
	<display_icons>
		<Icon width="70" height="70">controller://driver/vizio_smartcast/icons/device/experience_70.png</Icon>
		<Icon width="90" height="90">controller://driver/vizio_smartcast/icons/device/experience_90.png</Icon>
		<Icon width="300" height="300">controller://driver/vizio_smartcast/icons/device/experience_300.png</Icon>
		<Icon width="512" height="512">controller://driver/vizio_smartcast/icons/device/experience_512.png</Icon>
		<Icon width="1024" height="1024">controller://driver/vizio_smartcast/icons/device/experience_1024.png</Icon>
	</display_icons>
</navigator_display_option>
```

`tools/build.sh`'s `check_package` already holds these to the package: every
`image_source="c4z"` path must be a file under `www/`, and every
`display_icons` address must name this package's exact file name and a PNG
under `www/` whose IHDR matches the `Icon`'s `width` and `height`. The
element and its address are documented for the UI Button proxy (UIB 104);
nothing documents them for `tv`, and the AWOL house showed a display's set
drawn in the Watch list anyway (R02). No state group: a TV has no documented
way to switch icons (`ICON_CHANGED` is a UI Button notification).

## 4. The art

### 4.1 The style (the owner's rules, carried over)

From the owner's AWOL round 5 and this driver's brief: few, large, regular
facets; flat-shaded planes, each one tone, meeting at sharp edges; mirrored
left and right; matte; one soft light from the upper left; calm and
soothing. Two tones from dark grey to iron ore, with a subtle cool accent
allowed on the screen. Never pixel art, never grain, noise or a random
triangulation. It must read as the real device at every size.

### 4.2 What the icon depicts

The E65-E1 as UNIT gives it, in millimetres (the model's numbers are
[`render_tv.py`](../tools/icons/render_tv.py)'s):

- **The panel**: 1464 wide and 841 tall (57.64 x 33.10 in). A front slab
  22 deep (read: the thin edge round the set) carries the bezel, a flat ring
  16 wide at 300 px and up (the review's half inch, plus a 6 mm chamfer
  outside it), its corners chamfered 12, with a 2.5 mm step down to the
  screen inside it. Behind the slab a housing with sloped walls makes the
  set's full depth, 79 (3.11 in), flush with the bottom edge, where the feet
  go in (the drawing shows them entering the base).
- **The feet**: two identical feet, 118 in from each end, each a short stem
  out of the base that splits into an inverted V: one leg forward and one
  back, together the stand's 290 depth (11.42 in), both leaning 110 outward,
  so the feet splay. The legs are tapered bars, their toes flat on the
  table.
- **The stand's height**: the published 35.66 in puts the panel 65 above
  the table; the model raises it to 78 and thickens the legs (46 x 34 at the
  hub) so the feet read at 300 px; the smaller sizes go further (§4.5).
- **The view**: from the front right and a little above (yaw 20 degrees,
  elevation 10), so the screen dominates while the right edge, the bezel's
  chamfers and the splay of the feet show the figure's depth.

Left out: the latticework of the real feet, the ports, vents, buttons and
IR window, the rear's screws, and every marking (I6).

### 4.3 The look

Two materials, each a ramp between two sRGB colours (`TONES`):

| Material | Ramp | What it covers | At 300 px |
| --- | --- | --- | --- |
| body | `#2f3236` (deep charcoal) to `#8a8f97` (iron grey) | the slab, the bezel, the housing, the feet | bezel front `#686d73`, top edge `#70757c`, top chamfer `#82878f` (the lightest plane), right edge `#484c51` |
| screen | `#1b1f25` (iron ore) to `#677c90` (a faint cool slate) | the screen | from about `#1d2128` at the lower right to `#4f5f6f` at the upper left, mean `#394450` |

The body's facets are lit by a soft key from the upper left and the front,
a soft fill from the right and a little sky (`L_KEY`, `L_FILL`, `SHADE`),
so the top and its chamfer are the lightest planes, the bezel a mid iron
grey and the right edge darkest; nothing is black. The screen stays darker
than the frame everywhere, so the slim frame draws the TV's outline on
light and dark grounds alike.

**The faceted gradient.** The screen is a regular triangle lattice, 9
columns and 6 rows at 300 px and up (6 x 4 at 70 and 90 px, 3 x 2 at 32 and
16 px): rows of vertices alternate between the cells' ends and their middles,
so each inner vertex meets six triangles, mirrored about the centre line.
The screen itself is flat; its tones are read from the same triangles in a
shading mesh where the screen is a shallow pillow (`SCREEN_DOME`) and the
vertices of one colour of the lattice's three-colouring rise a little more
(`SCREEN_QUILT`), lit from the upper left (`SCREEN_LIGHT`). Every whole
triangle leans toward its one raised corner, so neighbouring facets differ
like a cut stone's, regularly and symmetrically, while the pillow gives the
calm diagonal gradient, lighter at the upper left. The columns are a
multiple of three, which keeps the three-colouring mirrored; the renderer
refuses any other count and any mesh with a facet that has no mirrored twin.

**The shadow**: the ground is not drawn. Its shadow is black with partial
alpha: a dark core and soft skirt round each toe, a lighter strip under the
panel's footprint and a faint one round the stand's whole footprint, each
faded to nothing (`CONTACT`); in the Navigator set it also fades out near
the canvas's sides.

### 4.4 Provenance

The model is numbers in the renderer: the published size and the review's
bezel. The feet's place, shape (a stem and an inverted V) and outward lean
were read by eye off the line drawing on the stand page of VIZIO's quick
start guide for the E65-E1, the way one reads a ruler held against a
picture; the guide was looked at in a scratch folder outside the repository
and nothing of it was traced, sampled, imported or used as an underlay. The
owner's style reference (a photograph of a faceted fox figurine, in the AWOL
project's private notes) was looked at for its style only. No picture is in
the repository but the seven shipped files.

### 4.5 The level of detail per size

| Level | Used for | Bezel, chamfer | Panel above the table | Legs (hub) | Screen lattice | Facets (drawn) |
| --- | --- | --- | --- | --- | --- | --- |
| `nav` | 300, 512, 1024 px | 16, 6 mm | 78 mm | 46 x 34 mm | 9 x 6 | 434 |
| `nav_small` | 70, 90 px | 28, 9 mm | 92 mm | 62 x 46 mm | 6 x 4 | 372 |
| `32` | 32 px | 46, 14 mm | 120 mm | 84 x 64 mm | 3 x 2 | 334 |
| `16` | 16 px | 88 mm, no chamfer | 160 mm | 130 x 96 mm | 3 x 2 | 262 |

So the frame and the feet stay a pixel or more wide at every size. Each
file is rendered 8 times supersampled in each direction (6 at 1024 px) and
box-averaged; the pair's coverage is then firmed so its edge is crisp at
1x, with the shadow's soft alpha kept (AWOL R2). The facet counts include
the faces the view never shows.

## 5. The rules of a committed file

**T** marks what [`check_icons.py`](../tools/icons/check_icons.py) checks;
the numbers are its constants.

### 5.1 Format **T**

PNG, RGBA, 8 bits a channel, not interlaced, filter 0 on every row, exactly
the chunks `IHDR`, `pHYs`, one `IDAT`, `IEND` (no text, time, gamma or
profile, so no path, date or tool name travels in the file); `pHYs` 3780 by
3780 pixels per metre (96 DPI, FUND 19); exactly its size; every fully
transparent pixel (0, 0, 0, 0). The bytes are then a function of the pixels
and zlib.

### 5.2 Every file **T**

- At least 25 % of the pixels opaque and 10 % fully transparent; soft alpha
  only at the edge and in the shadow.
- One object: the opaque pixels form a single 4-connected region (the feet
  joined to the panel).
- It reads on every background: the opaque pixels' mean colour holds 3:1
  (WCAG's ratio, as a yardstick) against white and #f0f0f0, and 1.5:1
  against the dark Navigator wallpaper (24, 30, 44); the **lit parts**, the
  lightest 5 % of the opaque pixels, hold 3:1 against that wallpaper.

The lit share is AWOL R27's rule with 5 % in place of 10 %: a TV's outline is
its slim frame and top edge, about 5 to 7 % of the opaque pixels, and the
next lightest pixels are the screen's, which a dark TV screen should not
need to light. On the dark wallpaper the frame draws the shape; the screen,
a cool slate against the wallpaper's navy, reads by hue and its mean holds
1.5:1.

### 5.3 The pair and the Navigator set **T**

- **The pair** fills its canvas: the top corners transparent, the opaque
  box at least 7/8 of the width and half the height.
- **The Navigator set** fills its frame: the border transparent all round;
  the opaque pixels span 90 to 97 % of the width (the renderer frames 96 %,
  as AWOL R28: about the stock TV glyph's width in the owner's Watch list),
  centred within 1 % (one pixel at least); their rows inside the template
  box's rows (32 to 920 of 1024, one pixel of slack), the base below the
  centre; at least 0.5 % of the canvas partly transparent below the art (the
  shadow); and from 300 px up at least 50 % of the opaque pixels exactly the
  colour of all four neighbours (flat facets, no grain).
- **No stray picture**: the PNG files under `www/icons/` are exactly the
  seven.

### 5.4 The committed set

Measured on this VM (Python 3.14.4, numpy 2.3.5, zlib 1.3.1) with
`python3 -I tools/icons/check_icons.py --report`; the art's box counts only
fully opaque pixels.

| File | Art (opaque box) | Rows | Opaque | Mean colour | Mean: white, #f0f0f0, dark | Lit parts, dark | Flat | Soft below | Bytes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `vizio_smartcast_16.png` | 14 x 11 | 2 to 12 | 46.9 % | (70, 79, 89) | 8.28, 7.27, 2.01 | 3.26 | — | 3.12 % | 558 |
| `vizio_smartcast_32.png` | 30 x 22 | 4 to 25 | 49.9 % | (64, 74, 85) | 9.07, 7.96, 1.84 | 3.34 | — | 1.46 % | 1231 |
| `experience_70.png` | 65 px, 92.9 % | 9 to 54 | 47.5 % | (61, 71, 82) | 9.43, 8.27, 1.77 | 3.18 | — | 1.39 % | 3546 |
| `experience_90.png` | 85 px, 94.4 % | 12 to 70 | 48.0 % | (61, 72, 83) | 9.38, 8.23, 1.78 | 3.37 | — | 1.15 % | 4645 |
| `experience_300.png` | 286 px, 95.3 % | 39 to 238 | 49.7 % | (60, 70, 82) | 9.55, 8.38, 1.74 | 3.34 | 67 % | 0.64 % | 19600 |
| `experience_512.png` | 490 px, 95.7 % | 67 to 408 | 50.0 % | (60, 71, 82) | 9.53, 8.36, 1.75 | 3.47 | 78 % | 0.54 % | 33819 |
| `experience_1024.png` | 982 px, 95.9 % | 134 to 817 | 50.1 % | (60, 71, 82) | 9.52, 8.35, 1.75 | 3.52 | 88 % | 0.54 % | 71237 |

About 135 KB for all seven.

## 6. The tools

The renderer, run by hand (numpy; never by CI or `tools/build.sh`):

```
python3 -I tools/icons/render_tv.py                 render the seven files into the repository
python3 -I tools/icons/render_tv.py --out DIR       the same files under DIR (DIR replaces the repository root)
python3 -I tools/icons/render_tv.py --check         write nothing; exit 1 and name each committed file whose pixels differ
python3 -I tools/icons/render_tv.py --preview DIR   after rendering, write the preview sheets under DIR (§7)
```

The checker, standard library only:

```
python3 -I tools/icons/check_icons.py               check the seven committed files and that no stray PNG is beside them
python3 -I tools/icons/check_icons.py --root DIR    check the files under DIR instead
python3 -I tools/icons/check_icons.py --report      also print each file's measures (§5.4)
python3 -I tools/icons/check_icons.py --preview DIR also write the preview sheets under DIR (§7)
```

- **One source of paths and rules.** `check_icons.py` holds the paths
  (`COMPOSER`, `NAVIGATOR`, `ICONS`), the PNG writer (`encode_png`) and the
  rules (`problems`); the renderer imports it, writes through it, and runs
  `problems` on every file before writing any: a file the check would refuse
  stops the run and nothing is written. A file whose pixels already match is
  left alone, so a run that changes nothing leaves `git status` clean.
- **Determinism.** No clock, no environment but `JOBS`, no randomness: the
  same numpy and zlib give the same bytes (`--check` agrees with the
  committed files, with `JOBS=1` too). Another numpy may move a pixel by a
  level; a re-render that does is an art change, reviewed as one (§7).
- **Parallelism** (the owner's rule for every tool). The renderer renders
  the seven sizes in a process pool, at most `JOBS` at once (default
  `nproc`; `JOBS=1` one after the other), the longest first: 10 to 20 s on
  this VM, bounded by the 1024 px render. The checker is left serial: it
  scans seven files with byte-level scans in well under a second.
- **Style.** Both pass `ruff check tools` and `ruff format --check tools`.
- **CI.** Nothing CI runs imports the renderer. A unit test of the checker
  and the committed files, standard library only, in the form of AWOL's
  `tools/tests/test_make_icons.py`, is the coordinator's to add if wanted
  (`tools/tests/` is not this contract's); until then `check_icons.py` is
  the by-hand check, and `tools/build.sh` checks the declarations (§3).

## 7. The owner's look

`--preview DIR` writes, under a directory git ignores (`local/icons-preview/`
is the usual place, never tracked):

- `sheet.png`: all seven files at 100 % on white, #f0f0f0 and the dark
  wallpaper, one band per background holding the pair at 8x and 4x and every
  size up to 512 px, and a band of the 1024 px file on the three backgrounds;
- `pair.png`: the 16 and 32 px icons at 1x, 4x and 8x on the three
  backgrounds;
- `navigator_<size>.png`: each Navigator file at 100 % on the three
  backgrounds.

Beside them, a scratch script outside the repository made
`watch_list_mock.png`: the owner's own Watch-list screenshot (from the AWOL
project's private notes) with the stock TV glyph in one tile replaced by the
300 px file at the screenshot's scale and the tile's label by "VIZIO TV",
next to the stock art of his other tiles.

A change of the art changes the renderer, re-renders on this VM, keeps §5,
and goes in one commit with the PNGs; its pull request shows the sheets; the
look is the owner's to approve before a release ships it. It never holds up
the declaration (I2): draft art under the same names and sizes is better
than no declaration.

## 8. Control4 guidelines

How each row of [`c4-av-guidelines.md`](c4-av-guidelines.md) that this
contract touches is met.

| Row | Met how |
| --- | --- |
| **T62** 16 and 32 px icons in the `.c4z` under `www/`, `image_source="c4z"`, on the header and the proxy, in the first build ever installed | Met: §2 and §3 declare both in the header and on the proxy, PNG with a 96 DPI `pHYs` chunk (§5.1), in the first build (I2). |
| **T37** the Navigator set, `navigator_display_option` with `display_icons` in 70, 90, 300, 512 and 1024 px, declared in the first build | Met: §2 and §3, each file rendered at its own size in the template's box with a soft shadow (§4.5, §5.3), addressed by the package's exact file name. |
| **T63** simplified art of the device, not a photo, no added text or logo; OS 4's 1024 px vector | Met in subject and function: the TV's own recognisable shape (a slim-bezel panel on two splayed feet) in dark device colours, simplified into facets, made from numbers and not a photo (§4.4), centred, with a soft shadow, and with no text or logo (I6). The OS 4 vector is not shipped (I7). **Departure** for the style, below. |
| **T51** the proxy's `name` is the device's default name | Not touched: "VIZIO SmartCast TV" ([`v1-design.md`](v1-design.md) §2). |

**Departure (for `c4-av-guidelines.md` §7): the icon's style is not
Control4's.** Snap One asks for icons in Control4's look, smooth vector
artwork, so that they appear native (T63). This icon meets the template's
rules in subject and function and departs in its style alone: a crisp,
faceted low-poly figure rendered as a raster. Why: not a limit of the TV
but the owner's choice of the look for his drivers (AWOL D4, narrowed; his
brief for this driver). The coordinator records it in the checklist's §7.

## 9. To see on the hardware

- **Composer** (the Windows session): the 16 px icon in the System Design
  tree for a device created under the first build, and what the List View
  shows for a `tv` device (a status tile or the 32 px file).
- **Navigator, the app and a Halo**: the TV's own picture in the Watch list,
  as AWOL's display showed under its B3; the 300 px file at about its size
  in the app's tile.

Their results go into issue #2 as comments; nothing in this contract waits
for them.
