# Scaffold contract (#1)

Status: contract, 2026-12-05, issue #1. The one text the scaffold port builds against, and the record of where every ported file came from.

The owner decided on 2026-12-05 that this project, a Control4 DriverWorks driver for VIZIO SmartCast TVs (first target: a 2017 VIZIO E65-E1), is **public** (Apache-2.0) and runs in the **same devops style as the Hue driver** (`corytron/c4-hue-driver`, `~/projects/c4-hue-driver`), where the process was born. The newest single-driver port of that process is the Apple TV companion project (`corytron/c4-appletv-companion`, `~/projects/c4-appletv-companion`), itself ported from the AWOL projector project (`corytron/c4-awolvision-driver`, `~/projects/c4-awolvision-driver`) and recorded in its own `docs/scaffold-design.md`. **The Apple TV project is the source of this port**; AWOL, a `tv`-proxy driver, is the reference for anything TV-shaped (its `docs/c4-av-guidelines.md`, `docs/composer-checklist.md`, `docs/dev-loop.md`). Below, "Apple TV" means that checkout at commit `8d4845c` (its `main` on 2026-12-05), "the Apple TV scaffold" means its commit `9aaa899` (the scaffold port, before its v1 features), and "Hue" means `~/projects/c4-hue-driver` at `main`. All three are read only, never edited.

**Adapt, never copy blindly.** Every Apple TV-, AWOL- or projector-specific name, feature, number, port, history line and placeholder goes. Every rule, check and safeguard stays unless this contract says otherwise. Each file's header comment or docstring names its upstream (`Ported from corytron/c4-appletv-companion@<sha> <path>`) wherever the file format allows comments; §7 lists them all.

## 1. Names and numbers

| What | Value |
| --- | --- |
| Repository | `corytron/c4-vizio-smartcast`, public, Apache-2.0; project board 6 "Vizio SmartCast driver" |
| Local checkout | `~/projects/c4-vizio-smartcast` |
| Driver directory, package | `src/vizio_smartcast/` → `build/vizio_smartcast.c4z` (one package; `tools/build.sh` still builds one per `src/*/driver.xml`) |
| Driver in Composer | name "VIZIO SmartCast TV"; manufacturer "VIZIO"; model "SmartCast TV"; creator "corytron (community)"; no `<replaces>` |
| Lua module prefixes | `common.` (shared, the owner's own code) and `vz.` (this driver's modules, `src/vizio_smartcast/vz/`) |
| Dev key | `~/.config/c4-vizio-smartcast/devkey`; environment override `C4_VZ_DEVKEY_FILE`; HMAC domain `c4-vizio-devloop/1` |
| Dev server (`tools/devserver.py`) | port **8084** |
| Install server (`tools/serve_install.py`) | port **8098** |
| Screenshot receiver (`tools/collect.py`) | port **8099** |
| Windows-session folder | `C:\c4-vizio\` (`Composer.psm1`, `Shots.ps1`, `drivers\<tag>\`, `shots\`) |
| CI artifact | `vizio-drivers-build-<run>` |
| Label replacing the Apple TV project's `apple-api` | `vizio-api`: "VIZIO SmartCast API (HTTPS 7345/9000, pairing)" |
| Codenames | `.github/codenames.json` and `.github/codename-notes.json` stay `{}`; the coordinator fills them before the first build of 1.0 or a 1.0 beta |
| Deploy desired state | `deploy/house.yaml` with `release: none` |

Ports in use by the sibling projects, never to be reused: 8080, 8081, 8082, 8083, 8090, 8092, 8093, 8094, 8095, 8096, 8097.

## 2. Placeholders and private data (the repository is public)

| Real thing | Placeholder |
| --- | --- |
| The TV's address | `10.0.2.160` (a second set `10.0.2.161`) |
| Controller | `10.0.2.10` |
| VM, Windows VM | `192.0.2.7`, `192.0.2.8` |
| TV serial number (`SERIAL_NUMBER`) | `VIZTEST0000000A` |
| DIID, IFA and every other UUID the TV reports | `00000000-0000-4000-8000-0000000000B1` |
| SmartCast pairing auth token (`AUTH_TOKEN`) | `Zx-TEST-TOKEN-NOT-REAL` |
| MAC address | `00:00:5E:00:53:B1` (RFC 7042's documentation range) |
| Control4 device ids | this driver 9020, its `tv` proxy 9021, room 9100 |
| Room names, cast name | "Room A", "Room B"; "Room A TV" |

The specs, the fake TV and the v1 contracts (#2) use these as well:

| What | Placeholder |
| --- | --- |
| Another TV (a second set, a replaced set, a different TV answering at the address) | serial number `VIZTEST0000000B`, DIID `00000000-0000-4000-8000-0000000000B2` |
| The TV's Wi-Fi MAC address (`00:00:5E:00:53:B1` is its wired one) | `00:00:5E:00:53:B2` |
| A TV that moved (the address it is followed from or to) | `10.0.2.161`; in `tests/` only, further hosts of 10.0.2.x such as `.162`, `.163` and `.170` |
| The fake TV's mDNS answer (its A record) in the end-to-end runs, which `tests/helpers/real_net.lua` routes to the fake on 127.0.0.1 | `10.0.2.160` |
| A second device of this driver (for the second TV) | device id 9030 |
| More tokens from the fake TV (`--placeholder-tokens`) | `Zx-TEST-TOKEN-NOT-REAL-2`, `-3` and on |

The `.gitleaks.toml` allowlists admit every sibling of these forms (`VIZTEST` and eight hex digits, `00000000-0000-4000-8000-0000000000xx`, the `00:00:5E:00:53:xx` range, a token with a suffix); for addresses, only `10.0.2.160`, `10.0.2.161` and `10.0.2.10` pass outside `tests/`, where any host of 10.0.2.x to 10.0.9.x passes. A document that needs a third TV address names it as a host of 10.0.2.x, never as a full dotted address.

The house's LAN is not one of the documentation ranges, so the private-data rules of the Apple TV project's `.gitleaks.toml`, `tools/deploy.py` and `tools/gh-discussion.py` are kept with these placeholders in their allowlists; that project's own identity and pairing-key rules are replaced by one:

- `vizio-identity`: a UUID in a DIID or IFA context, a `SERIAL_NUMBER` value, or an `AUTH_TOKEN` value, that is not one of the placeholders above.

The `house-subnet` rule stays as it was: any address of the house's own /24, in any spelling, refused everywhere (the prefix is written only inside the rule's pattern, never as a dotted address).

The IPv4 rule is split in two, because the TV's firmware versions are dotted quads (`4.0.23.2`, `11.0.120.1-1`): `lan-address` refuses an address of a private range (10/8, 172.16/12, 192.168/16, 100.64/10) on every line unless it is a placeholder; `ip-address` refuses any other address unless it is a documentation or textbook value, never a host, or on a line that names a firmware or a version. Neither reads a dotted quad followed by `-digit` (a build suffix) or `.digit` (a five-part version) as an address. gitleaks joins a rule's allowlist regexes into one, so a flag in an allowlist regex is scoped to its own group (`(?i:...)`), never a bare `(?i)` that would leak into the next one.

No real value is ever written into a rule. `local/` holds the owner's private notes and captures, stays gitignored, and the `secrets` check fails if git tracks anything there.

## 3. Checks and CI

`tools/check.sh [--strict] [--only <name>...]` runs the Apple TV scaffold's checks in its order, **without `e2e`** at the port (v1 added it, `tools/e2e_tv.sh`, run on the VM only): `lua-lint lua-test lua-limits shell python-lint python-test xml powershell workflows secrets house changelog links doc-tabs`. The four required CI jobs keep their names exactly (`.github/workflows/ci.yml`: `lua`, `tooling`, `powershell`, `secrets`). The tooling uses every core (`tools/parallel.py`, `JOBS=N`, `JOBS=1` serial), as in the sources.

The Apple TV project added a lua-openssl lane after its scaffold (its crypto specs need lua-openssl 0.8.5 under busted). This driver speaks HTTPS through the controller's own `C4:url` and needs no Lua crypto library, so that lane is **not** ported: `tools/check.sh`, `tools/parallel.py`, `tools/setup-checks.sh`, `.github/workflows/ci.yml` and `release.yml` come from the Apple TV scaffold (`9aaa899`), where those files were the plain port, and `tools/tests/test_setup_checks.py` (which tests only that lane) is left out. If a later contract needs lua-openssl, it ports the lane back from the Apple TV project.

## 4. The skeleton driver

`src/vizio_smartcast/driver.xml` and `driver.lua`: a combo driver with **no Control4 proxy yet** (its one `<proxy>` entry names the driver itself, as a combo driver's must). The v1 contract decides the proxy and its bindings (the coordinator adds the `tv` proxy); a released driver can never change its proxy, and the skeleton is never released. Like the Apple TV scaffold's skeleton, it loads, starts and stops cleanly; shows `Driver Version` (`<build>` or `<build>-dev`) and `Debug Mode`; has the dev-loop hook (`--dev` builds only) and the Lua command window in dev builds; and has a Documentation tab (`www/documentation.html`, the manual), with the changelog that `tools/build.sh` renders from `CHANGELOG.md` at its bottom. The minimum OS stays 3.3.0 until the v1 contract justifies another. No icons yet: the Apple TV icon generator draws that project's remote and is not ported; this driver's icons are the v1 contract's (crisp low-poly, never pixel art).

## 5. Ownership

One agent did the port (2026-12-05), with a helper for the seven process documents of `docs/` it lists in §7. Others wrote, at the same time and in the same checkout, the v1 research, edge cases and first modules (`docs/research/*`, `docs/edge-cases-*.md`, `docs/c4-av-guidelines.md`, `docs/smartcast-client-design.md`, `src/vizio_smartcast/vz/`, `src/common/mdns.lua`, their specs, `tools/fakevizio*`); the port neither creates nor edits those, and `docs/README.md` lists them once the coordinator has merged them. No agent runs `git`: the coordinator commits.

## 6. Done

`tools/setup-checks.sh` (once), then `tools/check.sh` passes, `tools/build.sh` and `tools/build.sh --dev` each produce `build/vizio_smartcast.c4z`, nothing tracked names an address of the house's LAN, and no Apple TV, AWOL or projector name is left outside the port-origin headers and the table below. Then the coordinator commits, opens the PR, turns on branch protection with the four checks, Discussions, CodeQL default setup and the Scorecard workflow, syncs the labels, and makes the repository public.

## 7. Where each file came from

"AT" is `corytron/c4-appletv-companion@8d4845c`, "AT-scaffold" is the same repository at `9aaa899`. "Names" means the mechanical renames of §1 and §2 only; anything more is said.

| File(s) here | Origin | What changed |
| --- | --- | --- |
| `CLAUDE.md` | AT `CLAUDE.md`, with AWOL's for the TV rules | Rewritten for this project: goal, targets (the TV's local HTTPS API, no cloud, no IR as primary), board 6, placeholders; every rule kept |
| `README.md`, `CHANGELOG.md` | AT | Rewritten: not ready yet; `## Unreleased` holds the scaffold (#1) |
| `NOTICE`, `SECURITY.md` | AT | Rewritten: VIZIO trademarks; trust boundaries of an HTTPS API with a self-signed certificate and a pairing token |
| `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `LICENSE` | AT | Names, the TV instead of the Apple TV |
| `.busted`, `.luacheckrc`, `ruff.toml`, `.gitignore` | AT | Names (`vz.`; `.busted` resolves `vz.x` to `src/vizio_smartcast/vz/x.lua` and `common.x` to `src/common/x.lua`); `.gitignore` keeps this repository's lines |
| `.gitleaks.toml` | AT | Placeholders of §2; `apple-identity`, `pairing-key` and `pairing-credentials` replaced by `vizio-identity`; `house-subnet` kept; `lan-address` split into `lan-address` and `ip-address` (§2) |
| `deploy/house.yaml` | AT-scaffold | `release: none` |
| `.github/CODEOWNERS`, `ISSUE_TEMPLATE/*`, `PULL_REQUEST_TEMPLATE.md`, `actionlint.yaml`, `dependabot.yml`, `release.yml`, `release-notes.md`, `prerelease-notes.md` | AT | Names; the notes' install, going-back and requirements text written for a TV driver |
| `.github/labels.json` | AT | `apple-api` → `vizio-api` |
| `.github/codenames.json`, `codename-notes.json` | AT-scaffold | `{}` |
| `.github/workflows/ci.yml`, `release.yml` | AT-scaffold | Names, the artifact name; no lua-openssl (§3) |
| `.github/workflows/drift.yml`, `labels.yml`, `scorecard.yml`, `code-scanning-triage.yml`, `dependabot-auto-merge.yml` | AT | Names |
| `src/common/devloop.lua`, `dispatch.lua`, `log.lua`, `num.lua` | AT | Names (the HMAC domain, the module prefixes) |
| `src/vizio_smartcast/driver.xml`, `driver.lua`, `www/documentation.html` | AT-scaffold `src/appletv_companion/` | The skeleton of §4 with this driver's names |
| `tests/helpers/fake_c4.lua` | AT | Without the native crypto stand-ins (`install_crypto`, `crypto_available`, `tests/helpers/c4_crypto.lua`), which only lua-openssl backs; module prefixes `common.`, `vz.` |
| `tests/spec/fake_harness_spec.lua` | AT | Without the crypto block; the skeleton's names and events |
| `tests/spec/devloop_spec.lua`, `dispatch_spec.lua`, `log_spec.lua`, `num_spec.lua`, `drivers_spec.lua` | AT | Names; `drivers_spec.lua` checks this driver's creator and manufacturer |
| `tests/spec/vizio_smartcast_driver_spec.lua` | AT-scaffold `tests/spec/appletv_companion_driver_spec.lua` | Names, the dev server's port |
| `tools/build.sh`, `changelog.py`, `check_doc_tabs.py`, `check_links.py`, `code_scanning_issue.py`, `collect.py`, `deploy.py`, `devctl.py`, `devserver.py`, `gh-discussion.py`, `labels_sync.py`, `lua_limits.py`, `serve_install.py`, `requirements-checks.txt` | AT | Names, ports, placeholders; the private-data filters of `deploy.py` and `gh-discussion.py` gain the rules of §2 |
| `tools/check.sh`, `parallel.py`, `setup-checks.sh` | AT-scaffold | Names; no lua-openssl (§3) |
| `tools/composer/Composer.psm1`, `Shots.ps1` | AT | Names, `C:\c4-vizio\`, the collect port; `Shots.ps1`'s deny check knows this project's placeholders, the TV's identifiers and its auth token |
| `tools/tests/*` | AT (`test_parallel.py` from AT-scaffold) | Names, ports, placeholders; `test_setup_checks.py` not ported (§3) |
| `docs/README.md`, `docs/status.md` | AT | Rewritten for a project at its scaffold |
| `docs/cicd-gitops-design.md`, `changelog-design.md`, `prerelease-design.md`, `release-checklist.md`, `composer-remote.md`, `dev-loop.md` | AT | Names, ports, placeholders; Apple TV history lines removed |
| `docs/composer-checklist.md` | AT, with AWOL's TV rows as the reference | A skeleton: install, version and Debug Mode rows; the v1 rows come with the v1 contract |
| `docs/scaffold-design.md` | AT `docs/scaffold-design.md` | This contract |

Not ported, and why: everything under the Apple TV's `src/appletv_companion/atv/` (its Companion protocol, crypto, mDNS and room logic) and their specs and fixtures; `tests/helpers/fake_atv.lua`, `fake_net.lua` (a TCP and mDNS fake for that transport) and `c4_crypto.lua`; `tools/proto/` (its pyatv prototype); `tools/icons/make_remote_icon.py` (that project's remote icon); `tools/tests/test_setup_checks.py` (§3); `docs/design.md`, `docs/v1-design.md`, `docs/edge-cases-*.md`, `docs/research/`, `docs/images/` and the driver's `www/images/` (that project's own contracts, research and pictures).
