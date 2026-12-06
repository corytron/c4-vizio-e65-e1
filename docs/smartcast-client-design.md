# SmartCast client: the contract (#2)

Status: contract, 2026-12-05, issue #2. This is the shared text for the first build wave of v1: the driver-side SmartCast client (Lua) and the VM-side fake TV (Python). The Control4 side (the `tv` proxy, properties, actions, power sequencing) belongs to `docs/v1-design.md`, written after `docs/research/02-control4-tv-proxy.md`. The modules here make no assumption about the proxy.

Sources: [`research/01-smartcast-api.md`](research/01-smartcast-api.md) (cited as R§n), [`edge-cases-tv.md`](edge-cases-tv.md) (ET), [`edge-cases-control4.md`](edge-cases-control4.md) (EC). Where this file and those differ, this file wins for the build. Each rule below cites its source.

## 1. Rules every module keeps

1. **Lua 5.1**, tabs, `.luacheckrc`, no globals except the DriverWorks ones. Modules return a table and are loaded with `require("vz.<name>")` or `require("common.<name>")`. No module calls `C4:` at load time. Every `C4` dependency is injected through a `ctx` table with defaults, so busted specs run with `tests/helpers/fake_c4.lua` or with plain stubs.
2. **One request in flight per TV** (R§1.7, ET rules). Requests queue, and a queued request of the same *coalescing key* replaces the older one. A volume level replaces volume level; an input replaces input. Key presses never coalesce, and the queue holds at most 32 of them; past that, the oldest presses are dropped and logged.
3. **SUCCESS is not proof** (R§11, ET). Every state-changing request is followed by a read-back of the state it changed. "Absolute" commands (set input, set volume, power on or off via the discrete keys) are retried once when the read-back disagrees. Steps and toggles are never retried.
4. **No toggle keys for power**: (11,2) is never sent. (11,1) and (11,0) go only after a `power_mode` read no older than 2 s (ET, pyvizio #163).
5. **Never send (4,17)**: it puts 2017 firmware into store demo mode (R§4). `vz.keys` leaves it out and `proto.key_command` refuses it.
6. **Pairing calls only from an explicit dealer action** (R§2, observed 2026-12-05: `/pairing/start` woke the E65). No module calls `/pairing/*` on its own initiative, except one `/pairing/cancel` for an attempt this driver itself started and left open (ET Q14).
7. **TLS:** HTTPS with peer verification and hostname verification both off (`ssl_verify_peer`, `ssl_verify_host`), because the TV's certificate is signed by a private VIZIO CA it never sends and has no subjectAltName (R§1.2). Cite the SDK file for the option names you use: look under `~/c4-tools/reference/docs-driverworks-api/source/includes/35_url/`, and see how the Hue driver does it in `~/projects/c4-hue-driver/src/hue_bridge/bridge/http.lua`.
8. **No internet, ever.** The app catalogue is shipped in `vz/apps.lua`, never fetched (R§7).
9. **Private data:** placeholders only in code, specs and fixtures: TV `10.0.2.160`, serial `VIZTEST0000000A`, UUIDs `00000000-0000-4000-8000-0000000000B1`, token `Zx-TEST-TOKEN-NOT-REAL`, MAC `00:00:5E:00:53:B1`, cast name `Room A TV`. Never write a four-part dotted version string that a LAN-address rule could flag; firmware strings in fixtures are `11.0.0-test`.

## 2. Modules and owners

| Module | Owner | What it is |
| --- | --- | --- |
| `src/vizio_smartcast/vz/proto.lua` + `vz/keys.lua` + `vz/apps.lua` | agent P2 | pure: builds request descriptors, classifies responses, the key table, the app catalogue. No I/O. |
| `src/vizio_smartcast/vz/client.lua` + `vz/queue.lua` | agent P3 | the I/O: `C4:url` transfers, the single-flight queue, coalescing, timeouts, read-back and retry, HASHVAL refresh. Also `vz/poller.lua`, the state poll. |
| `src/vizio_smartcast/vz/mdns.lua` + `vz/discovery.lua` + `vz/identity.lua` | agent P4 | discovery by mDNS `_viziocast._tcp` plus an identity check by unauthenticated deviceinfo; following an address; the click-only /24 sweep. |
| `tools/fakevizio.py` (+ `tools/fakevizio/` if split) | agent P1 | the fake TV for specs, dev-loop and e2e runs on the VM |
| specs `tests/spec/vz_<module>_spec.lua` | the module's owner | busted, one spec file per module |

### 2.1 `vz.proto` (pure)

```lua
local proto = require("vz.proto")
-- request descriptors: { method = "GET"|"PUT", path = "/...", body = <lua table or nil>, auth = true|false, key = <coalescing key or nil>, idempotent = bool }
proto.device_info()                 -- GET /state/device/deviceinfo, auth=false
proto.power_mode()                  -- GET /state/device/power_mode, auth=false
proto.current_input()               -- GET /menu_native/dynamic/tv_settings/devices/current_input
proto.input_list()                  -- GET /menu_native/dynamic/tv_settings/devices/name_input
proto.set_input(cname, hashval)     -- PUT current_input {REQUEST="MODIFY", VALUE=cname, HASHVAL=hashval}; key="input"
proto.volume()                      -- GET /menu_native/dynamic/tv_settings/audio/volume
proto.mute()                        -- GET /menu_native/dynamic/tv_settings/audio/mute
proto.set_volume(level, hashval)    -- PUT audio/volume MODIFY; key="volume"; level clamped 0..100
proto.menu_get(path)                -- GET /menu_native/dynamic/tv_settings/<path>
proto.menu_set(path, value, hashval)-- PUT MODIFY; key="menu:"..path
proto.key_command(list)             -- PUT /key_command/ {KEYLIST={{CODESET=,CODE=,ACTION="KEYPRESS"|"KEYDOWN"|"KEYUP"},...}}; errors on (4,17)
proto.current_app()                 -- GET /app/current
proto.launch_app(app)               -- PUT /app/launch {VALUE={NAME_SPACE=,APP_ID=,MESSAGE=}}; key="app"
proto.pair_start(device_id, name)   -- PUT /pairing/start {DEVICE_ID=,DEVICE_NAME=}, auth=false
proto.pair_finish(device_id, req_token, pin, challenge_type)   -- PUT /pairing/pair
proto.pair_cancel(device_id, req_token, challenge_type)        -- PUT /pairing/cancel
proto.headers(desc, token)          -- {["Content-Type"]="application/json", AUTH=token when desc.auth}
proto.url(host, port, path)         -- "https://host:port/path"

-- response classification: given the HTTP code, headers and body string
proto.classify(code, body) -> result
-- result = { ok = bool, kind = "ok"|"requires_pairing"|"blocked"|"busy"|"invalid"|"hashval"|"not_found"|"pairing_denied"|"max_challenges"|"too_many_paired"|"failure"|"bad_json"|"http_error", status = "<STATUS.RESULT>", detail = "<STATUS.DETAIL>", items = {...}, item = {...}, uri = "..." }
--   kind rules (R§1.3–1.5): HTTP 403 + JSON REQUIRES_PAIRING -> requires_pairing; HTTP 404 with HTML -> not_found (route absent on this firmware); 200 + URI_NOT_FOUND -> not_found; 500 -> failure; HASHVAL_ERROR/INVALID_HASHVAL -> hashval; anything unparseable -> bad_json.
proto.value_of(result)              -- ITEMS[1].VALUE (or nil)
proto.hashval_of(result)            -- ITEMS[1].HASHVAL (or nil)
proto.parse_device_info(result)     -- { model, serial, diid, firmware, api_version, cast_name, inputs = {cnames}, picture_modes = {...}, series, size, capabilities = {...} }
proto.parse_inputs(result)          -- ordered { {cname="hdmi1", name="HDMI-1", label="Apple TV"}, ... } (label = user's name, falls back to name)
proto.parse_power(result)           -- true | false | nil
proto.parse_current_app(result)     -- { name_space, app_id, message } or nil; apps.lookup gives the friendly name
```

`vz.keys`: a table of named keys → `{codeset, code}`, built from R§4 with the conflicting codes marked `test = true` (the driver may expose them, and the hardware session decides): `POWER_ON (11,1)`, `POWER_OFF (11,0)`, `VOL_UP (5,1)`, `VOL_DOWN (5,0)`, `MUTE_ON (5,3)`, `MUTE_OFF (5,2)`, `MUTE_TOGGLE (5,4)`, `UP (3,8)`, `DOWN (3,0)`, `LEFT (3,1)`, `RIGHT (3,7)`, `OK (3,2)`, `BACK (4,0)`, `MENU (4,8)`, `INFO (4,6)`, `HOME (4,15)`, `EXIT (4,3)` (verified on the E65-E1 on 2026-12-06: (9,0), the EXIT of most sources, is accepted and ignored there, and SmartCast Home is `HOME`, so no `SMARTCAST` key is offered), `CC (4,4, test)`, `PLAY (2,3)`, `PAUSE (2,2)`, `FF (2,0)`, `REW (2,1)`, `STOP (2,9, test)`, `NEXT (2,10, test)`, `PREV (2,11, test)`, `CH_UP (8,1)`, `CH_DOWN (8,0)`, `CH_PREV (8,2)`, `PIC_MODE (6,0)`, `WIDE (6,1, test)`, `PIC_SIZE (6,2)`, `INPUT_NEXT (7,1, test)`, and digits/text as ASCII in codeset 0 (`keys.char(c)`, `keys.text(s)`; space 32). It also has `keys.FORBIDDEN = {{4,17}}` and `keys.lookup(name)`.

`vz.apps`: an ordered list of `{ name, name_space, app_id, message }` for the apps known on SmartCast (R§7: Netflix, YouTube, Prime Video, Disney+, Hulu, HBO Max/Max, Plex, Pluto TV, WatchFree+, Haystack, Vudu, Tubi, Crackle, iHeart, and the rest of what the sources agree on), the facts restated in our own words with no code copied. Also `apps.lookup(name_space, app_id, message)` → name or nil, and `apps.by_name(name)`.

### 2.2 `vz.client`, `vz.queue`, `vz.poller`

```lua
local client = require("vz.client").new(ctx)
-- ctx: host(), port() (functions, read on every request so an address follow takes effect at once), token() (nil = unpaired), url_factory (default function() return C4:url() end), now_ms, timer (set_timer(ms, fn) -> handle with :Cancel()), log, timeout_ms (default 5000)
client:request(desc, done(result))   -- through the queue; done(result) once, always from a timer or a transfer callback; never re-entrant
client:set(desc_builder, read_desc, opts, done)  -- the write-then-verify primitive: read (for the fresh HASHVAL) -> PUT -> read back; retry once (absolute) on a mismatch or a hashval kind; opts.expect(value) -> bool
client:keys(list, done)              -- key presses (no coalescing, no retry)
client:busy(), client:cancel_all(), client:stop()
-- client.on_auth_lost(fn): called once when any request answers requires_pairing while a token is set (the driver shows Attention, never re-pairs by itself)
-- client.on_reachability(fn(up, detail)): transitions only (first failure after success, first success after failure)

local poller = require("vz.poller").new(ctx_with_client)
-- cadence (ET Q1; reasons in ET section of the same name): ON 10 s; standby 30 s; unreachable 60 s; "fast" 1 s for up to 15 s after any command (poller:kick()).
-- each tick: power_mode (no token) always; when on and paired: current_input, then volume (+ mute), then current_app every 3rd tick, input_list every 30th tick or after an input-not-in-list.
-- poller:state() -> { power = bool|nil, input = cname|nil, volume = 0..100|nil, mute = bool|nil, app = {...}|nil, inputs = {...}|nil, reachable = bool, last_ok_ms }
-- poller.on_change(fn(field, new, old)) for each field that changed; poller:start(), poller:stop(), poller:kick()
```

### 2.3 `vz.mdns`, `vz.discovery`, `vz.identity`

Port the pattern, not the code verbatim, of `~/projects/c4-hue-driver/src/common/mdns.lua`, `src/hue_bridge/bridge/mdns.lua`, `discovery.lua` and `sweep.lua` (the owner's own Apache-2.0 code, so reuse with a port-origin header is fine). The service is `_viziocast._tcp.local`. TXT records seen live on the E65 include the model, `eth=` and `wifi=` MACs, and `pwr=` (R§9.2). The identity check is an unauthenticated `GET /state/device/deviceinfo` on the SRV port, then 7345; **never 9000 first**, because 9000 on the E65 is the Google Cast stack (R§1.1). Identity = `SERIAL_NUMBER` plus DIID. Names, addresses and cast names never count as identity (ET §1). The decisions on when to adopt or follow are ET §1's; the module exposes the mechanisms (`find_all`, `find_paired(serial, last_ip)`, `find_subnet` on click only, at most hourly) and the driver decides. Every rate limit is a named constant.

### 2.4 `tools/fakevizio.py` (VM-side fake TV)

A standard-library-only Python 3 HTTPS server (a self-signed certificate generated at start into a temp dir with the `openssl` CLI, or a bundled test certificate under `tools/fakevizio/` with CN `fake.vizio.test`), run as `python3 -I tools/fakevizio.py --port 7345 --bind 127.0.0.1 [--model E65-E1] [--power-mode quickstart|eco] [--state-file F] [--control-port N]`. It behaves like the E65 as described in R (shapes taken from R's section 0, appendix A and section 8, rewritten with placeholders):
- unauthenticated: deviceinfo and power_mode; everything else is `REQUIRES_PAIRING` (HTTP 403 JSON) without a valid `AUTH`.
- pairing: start returns `PAIRING_REQ_TOKEN` and "shows" a PIN (printed, and readable over the control port); pair with the right PIN returns `AUTH_TOKEN`; wrong PIN → `INVALID_PIN`/challenge failure; too many attempts → `MAX_CHALLENGES_EXCEEDED`; cancel; and a token bound to `DEVICE_ID`.
- power (11,0/11,1/11,2), volume keys and absolute set, mute discrete and toggle, inputs with HASHVALs that change on every write, current_app and launch, a menu tree large enough for the picture mode, the power mode setting and the sleep timer; key (4,17) puts it into "demo" (a test failure flag).
- `/state_extended` → 404 HTML, as on the E65.
- eco mode: no answers at all while off. Quick Start: answers while off, power_mode 0.
- a boot delay after power on (keys ignored for N seconds, default 0 in tests), and fault injection over the control port: slow responses, BLOCKED, drop the connection, return SUCCESS but ignore the command, a token revoked, an address change (the server rebinds to a new port in tests).
- a control HTTP port (plain, localhost) so specs and e2e scripts can read and set its state as JSON.
- mDNS: optional `--mdns` answering `_viziocast._tcp` queries on a given unicast port, for tests of discovery on the VM.

Tests: `tools/tests/test_fakevizio.py` (unittest), run by `tools/check.sh`'s python-test job.

## 3. Done

`tools/check.sh` passes. Each module's spec covers every rule of section 1 that applies to it. No file outside the owner's list is touched.

## 4. Control4 guidelines

Added 2026-12-05, after the build: the rows of [`c4-av-guidelines.md`](c4-av-guidelines.md) that the first wave's modules meet, as the code stands. The Control4 side (the proxy, Composer, programming) is [`v1-design.md`](v1-design.md) section 9, which covers every row; nothing here is verified on hardware yet.

| Row | How the first wave meets it | Where |
| --- | --- | --- |
| T2, T73 | One request in flight per TV, each waiting for its answer or a 5 s time-out; levels and inputs coalesce, key presses queue (at most 32) (rule 2). | `vz/queue.lua`, `vz/client.lua` |
| T72 | The poll is the heartbeat: 10 s on, 30 s in standby, 60 s silent, 1 s for 15 s after a command; two failed ticks in a row make the TV unreachable and its power Unknown, never Off. | `vz/poller.lua` |
| T74 | Every request is an asynchronous `C4:url` transfer and every wait a timer; no LuaSocket, nothing called at load time (rule 1). | `vz/client.lua` |
| T4, T13, T23 | Every state-changing request is read back, and an absolute one retried once on a mismatch (rule 3), so the Control4 side reports the TV's answer, never the command. | `vz/client.lua` (`set`) |
| T80 | The TV's wired and Wi-Fi MACs are read from its mDNS announcement, for Wake-on-LAN. | `vz/mdns.lua`, `vz/discovery.lua` |
| T95 | **Departure D1** of the checklist: peer and host verification off for the TV (rule 7), the only host the client talks to; a time-out on every transfer. | `vz/client.lua` |
| T96 | The token goes only into the `AUTH` header of a request to the address the caller gives, read on every request; the identity check (an unauthenticated device-information read compared with the stored serial number and DIID) is what lets the caller give it. | `vz/client.lua`, `vz/identity.lua` |
| T97 | A DNS-SD query for `_viziocast._tcp` over the documented UDP calls, on one fixed dynamic binding (6008); the sweep of the subnet runs only on a click, at most hourly. | `vz/mdns.lua`, `vz/discovery.lua`, `src/common/mdns.lua` |
| T98 | No `/pairing/*` call on the client's own initiative (rule 6). | `vz/proto.lua`, `vz/client.lua` |
| T101 | Power keys go only after a fresh power read, never the toggle (rule 4), so a power-on that did not land shows in the next read. | `vz/proto.lua`, `vz/client.lua` |
| T102 | Menu writes carry a value and the item's fresh `HASHVAL`; the values come from the TV's own option lists, which the Control4 side checks (`vz/actions.lua`). | `vz/proto.lua`, `vz/client.lua` |
| T103 | The key table (`vz.keys`), without the store-demo key (4,17) (rule 5), and the app catalogue shipped in the driver (`vz.apps`, rule 8) give the programming commands their lists. | `vz/keys.lua`, `vz/apps.lua` |
