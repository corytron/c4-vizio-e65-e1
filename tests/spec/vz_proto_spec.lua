-- vz.proto: request descriptors, body encoding, answer classification and
-- parsing, against docs/smartcast-client-design.md sections 1 and 2.1 and
-- the shapes of docs/research/01-smartcast-api.md (sections 0, 1, 2, 4-7).
-- Answers are built here as Lua tables and encoded with dkjson (the pure Lua
-- JSON library the fake C4 runtime already uses), and decoded with it too,
-- so no C4 runtime is needed. Placeholders only (contract §1.9).

local json = require("dkjson")

describe("vz.proto", function()
	local proto, keys, apps

	setup(function()
		proto = require("vz.proto")
		keys = require("vz.keys")
		apps = require("vz.apps")
	end)

	local TOKEN = "Zx-TEST-TOKEN-NOT-REAL"
	local DEVICE_ID = "c4-test-device"

	-- A JSON envelope with STATUS and the given fields.
	local function envelope(result, fields)
		local t = { STATUS = { RESULT = result, DETAIL = result == "SUCCESS" and "Success" or "Detail" } }
		for k, v in pairs(fields or {}) do
			t[k] = v
		end
		return json.encode(t)
	end

	-- classify a SUCCESS answer with the given fields.
	local function ok_answer(fields)
		return proto.classify(200, envelope("SUCCESS", fields), json.decode)
	end

	local function decoded(desc)
		return json.decode(desc.json)
	end

	it("loads without touching C4", function()
		-- busted gives each spec file its own environment: the module sees _G.
		local saved_c4 = rawget(_G, "C4")
		local saved = {}
		for _, m in ipairs({ "vz.proto", "vz.keys", "vz.apps" }) do
			saved[m] = package.loaded[m]
			package.loaded[m] = nil
		end
		rawset(_G, "C4", setmetatable({}, { __index = function(_, k) error("C4." .. tostring(k) .. " read at load") end }))
		local ok, err = pcall(require, "vz.proto")
		rawset(_G, "C4", saved_c4)
		for m, v in pairs(saved) do
			package.loaded[m] = v
		end
		assert.is_true(ok, err)
	end)

	describe("read descriptors", function()
		it("reads deviceinfo and power_mode without a token, as the TV answers them in standby", function()
			for _, d in ipairs({ proto.device_info(), proto.power_mode() }) do
				assert.equal("GET", d.method)
				assert.is_false(d.auth)
				assert.is_true(d.idempotent)
				assert.is_nil(d.body)
				assert.is_nil(d.json)
				assert.is_nil(d.key)
			end
			assert.equal("/state/device/deviceinfo", proto.device_info().path)
			assert.equal("/state/device/power_mode", proto.power_mode().path)
		end)

		it("reads the menu leaves and the running app with the token", function()
			local want = {
				[proto.current_input()] = "/menu_native/dynamic/tv_settings/devices/current_input",
				[proto.input_list()] = "/menu_native/dynamic/tv_settings/devices/name_input",
				[proto.volume()] = "/menu_native/dynamic/tv_settings/audio/volume",
				[proto.mute()] = "/menu_native/dynamic/tv_settings/audio/mute",
				[proto.current_app()] = "/app/current",
			}
			for d, path in pairs(want) do
				assert.equal("GET", d.method)
				assert.equal(path, d.path)
				assert.is_true(d.auth)
				assert.is_true(d.idempotent)
				assert.is_nil(d.key)
				assert.is_string(d.name)
			end
		end)

		it("reads any menu path under tv_settings, and the root", function()
			assert.equal("/menu_native/dynamic/tv_settings/picture/picture_mode",
				proto.menu_get("picture/picture_mode").path)
			assert.equal("/menu_native/dynamic/tv_settings/timers/sleep_timer",
				proto.menu_get("/timers/sleep_timer/").path)
			assert.equal("/menu_native/dynamic/tv_settings", proto.menu_get("").path)
			assert.equal("menu_get:picture/picture_mode", proto.menu_get("picture/picture_mode").name)
		end)

		it("refuses a menu path that could leave the menu or carry a query", function()
			for _, bad in ipairs({ "../state", "picture/../../x", "a//b", "a b", "a?HASHONLY=TRUE", "a#b", "./a" }) do
				assert.has_error(function() proto.menu_get(bad) end)
			end
			assert.has_error(function() proto.menu_get(nil) end)
		end)
	end)

	describe("write descriptors", function()
		it("switches input by CNAME with current_input's HASHVAL, coalescing on the input key", function()
			local d = proto.set_input("hdmi1", 1234567890)
			assert.equal("PUT", d.method)
			assert.equal("/menu_native/dynamic/tv_settings/devices/current_input", d.path)
			assert.same({ REQUEST = "MODIFY", VALUE = "hdmi1", HASHVAL = 1234567890 }, d.body)
			assert.same(d.body, decoded(d))
			assert.equal("input", d.key)
			assert.is_true(d.idempotent)
			assert.is_true(d.auth)
		end)

		it("leaves HASHVAL out when none is given (older sets do not check it)", function()
			local d = proto.set_input("cast")
			assert.same({ REQUEST = "MODIFY", VALUE = "cast" }, d.body)
			assert.is_nil(string.find(d.json, "HASHVAL", 1, true))
		end)

		it("refuses a missing CNAME or a HASHVAL that is not a whole number", function()
			assert.has_error(function() proto.set_input("") end)
			assert.has_error(function() proto.set_input(nil, 1) end)
			assert.has_error(function() proto.set_input("hdmi1", 1.5) end)
			assert.has_error(function() proto.set_input("hdmi1", "abc") end)
			assert.has_error(function() proto.set_input("hdmi1", 0 / 0) end)
		end)

		it("sets the volume as a whole number clamped to 0..100, coalescing on the volume key", function()
			local cases = { { 37, 37 }, { 150, 100 }, { -5, 0 }, { 33.4, 33 }, { 33.5, 34 }, { "42", 42 } }
			for _, c in ipairs(cases) do
				local d = proto.set_volume(c[1], 77)
				assert.equal(c[2], d.body.VALUE)
				assert.equal(77, d.body.HASHVAL)
				assert.equal("MODIFY", d.body.REQUEST)
			end
			local d = proto.set_volume(10, 1)
			assert.equal("/menu_native/dynamic/tv_settings/audio/volume", d.path)
			assert.equal("volume", d.key)
			assert.is_true(d.idempotent)
			assert.has_error(function() proto.set_volume(0 / 0, 1) end)
			assert.has_error(function() proto.set_volume(math.huge, 1) end)
			assert.has_error(function() proto.set_volume(nil, 1) end)
		end)

		it("writes a menu value with its own coalescing key", function()
			local d = proto.menu_set("picture/picture_mode", "Game", 99)
			assert.equal("/menu_native/dynamic/tv_settings/picture/picture_mode", d.path)
			assert.same({ REQUEST = "MODIFY", VALUE = "Game", HASHVAL = 99 }, d.body)
			assert.equal("menu:picture/picture_mode", d.key)
			assert.is_true(d.idempotent)
			assert.equal(5, proto.menu_set("audio/bass", 5, 1).body.VALUE)
		end)

		it("refuses a boolean menu value, which crashes the TV's parser, and other non-values", function()
			assert.has_error(function() proto.menu_set("system/x", true, 1) end)
			assert.has_error(function() proto.menu_set("system/x", nil, 1) end)
			assert.has_error(function() proto.menu_set("system/x", 0 / 0, 1) end)
			assert.has_error(function() proto.menu_set("system/x", {}, 1) end)
			assert.has_error(function() proto.menu_set("", "On", 1) end)
		end)

		it("never writes the network, channel, paired-device or reset menus", function()
			for _, path in ipairs({ "network/connection_type", "channels/find_channels", "mobile_devices/x",
				"system/reset_and_admin/reset_tv_to_factory_defaults", "admin_and_privacy/reset_to_factory",
				"system/Factory_Settings", "Network" }) do
				assert.error_matches(function() proto.menu_set(path, "On", 1) end, "never writes", nil, true)
				assert.error_matches(function() proto.menu_action(path, 1) end, "never writes", nil, true)
			end
			assert.has_no.errors(function() proto.menu_get("network/connection_type") end)
		end)

		it("fires the E65-E1's Reboot TV under Reset & Admin, by that exact path only, and never sets it", function()
			local d = proto.menu_action("system/reset_and_admin/service_reset", 3)
			assert.same({ REQUEST = "ACTION", HASHVAL = 3 }, d.body)
			assert.error_matches(function() proto.menu_set("system/reset_and_admin/service_reset", "On", 1) end,
				"never writes", nil, true)
			for _, path in ipairs({ "system/reset_and_admin/factory_reset", "system/reset_and_admin/store_demo",
				"system/reset_and_admin/service_reset/x", "system/reset_and_admin/Service_Reset",
				"reset_and_admin/service_reset", "system/reset_and_admin" }) do
				assert.error_matches(function() proto.menu_action(path, 1) end, "never writes", nil, true)
			end
		end)

		it("fires a menu action with REQUEST ACTION, or the 2017 MODIFY form when asked", function()
			local d = proto.menu_action("timers/blank_screen", 5)
			assert.same({ REQUEST = "ACTION", HASHVAL = 5 }, d.body)
			assert.equal("menu:timers/blank_screen", d.key)
			assert.is_false(d.idempotent)
			local legacy = proto.menu_action("timers/blank_screen", 5, true)
			assert.same({ REQUEST = "MODIFY", VALUE = "T_ACTION_V1", HASHVAL = 5 }, legacy.body)
			assert.has_no.errors(function() proto.menu_action("admin_and_privacy/soft_power_cycle", 1) end)
		end)
	end)

	describe("key_command", function()
		it("sends a KEYLIST array of key presses by name, entry or raw pair", function()
			local d = proto.key_command({ "VOL_UP", keys.VOL_DOWN, { codeset = 3, code = 2 }, { CODESET = 4, CODE = 0 },
				keys.char("a") })
			assert.equal("PUT", d.method)
			assert.equal("/key_command/", d.path)
			assert.is_true(d.auth)
			assert.same({
				{ CODESET = 5, CODE = 1, ACTION = "KEYPRESS" },
				{ CODESET = 5, CODE = 0, ACTION = "KEYPRESS" },
				{ CODESET = 3, CODE = 2, ACTION = "KEYPRESS" },
				{ CODESET = 4, CODE = 0, ACTION = "KEYPRESS" },
				{ CODESET = 0, CODE = 97, ACTION = "KEYPRESS" },
			}, d.body.KEYLIST)
			assert.same(d.body, decoded(d))
			assert.matches('^{"KEYLIST":%[{', d.json)
			assert.equal("key_command:VOL_UP+VOL_DOWN+OK+BACK+0,97", d.name)
		end)

		it("takes a single key and a default action, and an action per key", function()
			local d = proto.key_command("VOL_UP", "KEYDOWN")
			assert.same({ { CODESET = 5, CODE = 1, ACTION = "KEYDOWN" } }, d.body.KEYLIST)
			d = proto.key_command(keys.VOL_UP)
			assert.equal(1, #d.body.KEYLIST)
			d = proto.key_command({ { codeset = 5, code = 1, action = "KEYUP" }, "VOL_UP" })
			assert.equal("KEYUP", d.body.KEYLIST[1].ACTION)
			assert.equal("KEYPRESS", d.body.KEYLIST[2].ACTION)
		end)

		it("types text from vz.keys.text", function()
			local d = proto.key_command(keys.text("abc 123"))
			assert.equal(7, #d.body.KEYLIST)
			assert.equal(32, d.body.KEYLIST[4].CODE)
		end)

		it("never coalesces key presses", function()
			assert.is_nil(proto.key_command("VOL_UP").key)
			assert.is_nil(proto.key_command("POWER_ON").key)
		end)

		it("is idempotent only for discrete power presses, so steps and toggles are never retried", function()
			assert.is_true(proto.key_command("POWER_ON").idempotent)
			assert.is_true(proto.key_command("POWER_OFF").idempotent)
			assert.is_false(proto.key_command("VOL_UP").idempotent)
			assert.is_false(proto.key_command("MUTE_ON").idempotent)
			assert.is_false(proto.key_command("MUTE_TOGGLE").idempotent)
			assert.is_false(proto.key_command({ "POWER_ON", "VOL_UP" }).idempotent)
			assert.is_false(proto.key_command("POWER_ON", "KEYDOWN").idempotent)
		end)

		it("refuses (4,17), store demo mode, in every spelling", function()
			for _, k in ipairs({ { 4, 17 }, { codeset = 4, code = 17 }, { CODESET = 4, CODE = 17 }, { "4", "17" } }) do
				assert.error_matches(function() proto.key_command({ k }) end, "refusing key (4,17)", nil, true)
			end
			assert.error_matches(function() proto.key_command({ "OK", { 4, 17 } }) end, "refusing", nil, true)
		end)

		it("refuses (11,2): power never toggles", function()
			assert.error_matches(function() proto.key_command({ { 11, 2 } }) end, "refusing key (11,2)", nil, true)
		end)

		it("refuses an unknown name, an empty list, a bad action and a bad pair", function()
			assert.has_error(function() proto.key_command("POWER_TOGGLE") end)
			assert.has_error(function() proto.key_command({}) end)
			assert.has_error(function() proto.key_command(nil) end)
			assert.has_error(function() proto.key_command("VOL_UP", "LONGPRESS") end)
			assert.has_error(function() proto.key_command({ { codeset = 5 } }) end)
			assert.has_error(function() proto.key_command({ { codeset = 5, code = 1.5 } }) end)
			assert.has_error(function() proto.key_command({ { codeset = -1, code = 1 } }) end)
			assert.has_error(function() proto.key_command({ 5 }) end)
		end)
	end)

	describe("launch_app", function()
		it("launches a catalogue entry with an explicit null MESSAGE on the wire", function()
			local d = proto.launch_app(apps.by_name("Netflix"))
			assert.equal("PUT", d.method)
			assert.equal("/app/launch", d.path)
			assert.equal("app", d.key)
			assert.is_true(d.auth)
			assert.is_false(d.idempotent)
			assert.same({ VALUE = { NAME_SPACE = 3, APP_ID = "1" } }, d.body)
			assert.equal('{"VALUE":{"NAME_SPACE":3,"APP_ID":"1","MESSAGE":null}}', d.json)
			assert.equal("launch_app:Netflix", d.name)
		end)

		it("launches by name, keeping a catalogue MESSAGE as a string", function()
			local d = proto.launch_app("Pluto TV")
			local value = decoded(d).VALUE
			assert.equal(0, value.NAME_SPACE)
			assert.equal("E6F74C01", value.APP_ID)
			assert.equal(apps.by_name("Pluto TV").message, value.MESSAGE)
			assert.is_string(value.MESSAGE)
		end)

		it("launches a payload with no MESSAGE, such as one a dealer copied from /app/current", function()
			local d = proto.launch_app({ name_space = 2, app_id = 4 })
			assert.same({ VALUE = { NAME_SPACE = 2, APP_ID = "4" } }, d.body)
		end)

		it("refuses an unknown name, a URL MESSAGE and an input", function()
			assert.has_error(function() proto.launch_app("Not An App") end)
			assert.error_matches(function()
				proto.launch_app({ name_space = 4, app_id = "3001", message = "https://example.com/page" })
			end, "catalogue", nil, true)
			assert.has_error(function() proto.launch_app({ name_space = 8, app_id = "hdmi1" }) end)
			assert.has_error(function() proto.launch_app(nil) end)
		end)
	end)

	describe("pairing", function()
		it("starts with the driver's own id and name, without a token", function()
			local d = proto.pair_start(DEVICE_ID, "Control4 test")
			assert.equal("PUT", d.method)
			assert.equal("/pairing/start", d.path)
			assert.is_false(d.auth)
			assert.is_nil(d.key)
			assert.is_false(d.idempotent)
			assert.same({ DEVICE_ID = DEVICE_ID, DEVICE_NAME = "Control4 test" }, d.body)
			assert.has_error(function() proto.pair_start("", "x") end)
			assert.has_error(function() proto.pair_start(DEVICE_ID, nil) end)
		end)

		it("finishes with the PIN as a string, leading zeros kept", function()
			local d = proto.pair_finish(DEVICE_ID, 123456, "0042")
			assert.equal("/pairing/pair", d.path)
			assert.is_false(d.auth)
			assert.same({ DEVICE_ID = DEVICE_ID, CHALLENGE_TYPE = 1, RESPONSE_VALUE = "0042",
				PAIRING_REQ_TOKEN = 123456 }, d.body)
			assert.matches('"RESPONSE_VALUE":"0042"', d.json)
			assert.equal("0042", proto.pair_finish(DEVICE_ID, 1, 42).body.RESPONSE_VALUE)
			assert.equal("1234", proto.pair_finish(DEVICE_ID, 1, " 1234 ").body.RESPONSE_VALUE)
			assert.equal(2, proto.pair_finish(DEVICE_ID, 1, "1234", 2).body.CHALLENGE_TYPE)
		end)

		it("refuses a PIN that is not digits and a request token that is not a whole number", function()
			assert.has_error(function() proto.pair_finish(DEVICE_ID, 1, "12a4") end)
			assert.has_error(function() proto.pair_finish(DEVICE_ID, 1, "") end)
			assert.has_error(function() proto.pair_finish(DEVICE_ID, 1, -3) end)
			assert.has_error(function() proto.pair_finish(DEVICE_ID, 1, nil) end)
			assert.has_error(function() proto.pair_finish(DEVICE_ID, nil, "1234") end)
			assert.has_error(function() proto.pair_finish(DEVICE_ID, 1.5, "1234") end)
		end)

		it("cancels with the request token of the attempt it started", function()
			local d = proto.pair_cancel(DEVICE_ID, 123456)
			assert.equal("/pairing/cancel", d.path)
			assert.is_false(d.auth)
			assert.same({ DEVICE_ID = DEVICE_ID, CHALLENGE_TYPE = 1, RESPONSE_VALUE = "1111",
				PAIRING_REQ_TOKEN = 123456 }, d.body)
			assert.has_error(function() proto.pair_cancel(DEVICE_ID, nil) end)
		end)

		it("is the only builder that reaches /pairing/", function()
			local others = {
				proto.device_info(), proto.power_mode(), proto.current_input(), proto.input_list(),
				proto.set_input("hdmi1", 1), proto.volume(), proto.mute(), proto.set_volume(5, 1),
				proto.menu_get("picture"), proto.menu_set("picture/picture_mode", "Game", 1),
				proto.menu_action("timers/blank_screen", 1), proto.key_command("OK"), proto.current_app(),
				proto.launch_app("YouTube"),
			}
			for _, d in ipairs(others) do
				assert.is_nil(string.find(d.path, "^/pairing"), d.path)
			end
		end)
	end)

	describe("headers", function()
		it("always sends JSON, and the token in AUTH only where the request needs it", function()
			local h = proto.headers(proto.current_input(), TOKEN)
			assert.equal("application/json", h["Content-Type"])
			assert.equal(TOKEN, h.AUTH)
			assert.is_nil(h.Authorization)
			assert.is_nil(proto.headers(proto.power_mode(), TOKEN).AUTH)
			assert.is_nil(proto.headers(proto.pair_start(DEVICE_ID, "x"), TOKEN).AUTH)
			assert.is_nil(proto.headers(proto.current_input(), nil).AUTH)
			assert.is_nil(proto.headers(proto.current_input(), "").AUTH)
		end)
	end)

	describe("url", function()
		it("builds an https URL on port 7345 by default", function()
			assert.equal("https://10.0.2.160:7345/state/device/power_mode",
				proto.url("10.0.2.160", nil, "/state/device/power_mode"))
			assert.equal("https://10.0.2.160:9000/key_command/", proto.url("10.0.2.160", 9000, "/key_command/"))
			assert.equal("https://10.0.2.160:7345/app/current", proto.url("10.0.2.160", 7345, "app/current"))
			assert.equal("https://[fe80::1]:7345/", proto.url("fe80::1"))
			assert.equal(7345, proto.DEFAULT_PORT)
		end)

		it("refuses a host with a scheme, a path or spaces, and a bad port", function()
			for _, host in ipairs({ "https://10.0.2.160", "10.0.2.160/x", "10.0.2.160 ", "", "u@10.0.2.160" }) do
				assert.has_error(function() proto.url(host, 7345, "/") end)
			end
			assert.has_error(function() proto.url(nil, 7345, "/") end)
			for _, port in ipairs({ 0, 70000, 7345.5, "x" }) do
				assert.has_error(function() proto.url("10.0.2.160", port, "/") end)
			end
		end)
	end)

	describe("encode", function()
		it("writes null, arrays, nested objects and escapes", function()
			assert.equal("null", proto.encode(proto.NULL))
			assert.equal('[1,"a",true]', proto.encode({ 1, "a", true }))
			assert.equal('{"a":{"b":[2]}}', proto.encode({ a = { b = { 2 } } }))
			assert.equal('"q\\"b\\\\n\\nt\\tc\\u0001"', proto.encode('q"b\\n\nt\tc\1'))
			assert.equal('"caf\195\169"', proto.encode("caf\195\169"))
		end)

		it("writes whole numbers as integers, also past 2^31", function()
			assert.equal("4294967295", proto.encode(4294967295))
			assert.equal("-7", proto.encode(-7))
			assert.equal("0.5", proto.encode(0.5))
		end)

		it("orders fields as the SmartCast documents do", function()
			assert.equal('{"REQUEST":"MODIFY","VALUE":"x","HASHVAL":1}',
				proto.encode({ HASHVAL = 1, VALUE = "x", REQUEST = "MODIFY" }))
			assert.equal('{"CODESET":5,"CODE":1,"ACTION":"KEYPRESS"}',
				proto.encode({ ACTION = "KEYPRESS", CODE = 1, CODESET = 5 }))
			assert.equal('{"REQUEST":"x","A":1,"B":2}', proto.encode({ B = 2, REQUEST = "x", A = 1 }))
		end)

		it("refuses what JSON cannot hold", function()
			assert.has_error(function() proto.encode(0 / 0) end)
			assert.has_error(function() proto.encode(math.huge) end)
			assert.has_error(function() proto.encode(print) end)
			assert.has_error(function() proto.encode({ [true] = 1 }) end)
		end)
	end)

	describe("classify", function()
		it("reads a SUCCESS envelope", function()
			local r = ok_answer({ URI = "/state/device/power_mode",
				ITEMS = { { CNAME = "power_mode", TYPE = "T_VALUE_V1", VALUE = 1 } } })
			assert.is_true(r.ok)
			assert.equal("ok", r.kind)
			assert.equal(200, r.code)
			assert.equal("SUCCESS", r.status)
			assert.equal("Success", r.detail)
			assert.equal("/state/device/power_mode", r.uri)
			assert.equal("power_mode", r.items[1].CNAME)
			assert.is_nil(r.item)
		end)

		it("reads the HTTP status first: 403 or 401 means pair again, with or without an envelope", function()
			local r = proto.classify(403, envelope("REQUIRES_PAIRING", { URI = "/audio/volume/level" }), json.decode)
			assert.equal("requires_pairing", r.kind)
			assert.is_false(r.ok)
			assert.equal("REQUIRES_PAIRING", r.status)
			assert.equal("requires_pairing", proto.classify(403, "", json.decode).kind)
			assert.equal("requires_pairing", proto.classify(401, nil, json.decode).kind)
		end)

		it("reads a 404 as a route this firmware lacks, HTML or not", function()
			local r = proto.classify(404, "<html><body>Not Found</body></html>", json.decode)
			assert.equal("not_found", r.kind)
			assert.equal("HTTP 404", r.detail)
			assert.is_nil(r.status)
			assert.same({}, r.items)
		end)

		it("reads 500 as a failure", function()
			assert.equal("failure", proto.classify(500, "<html>Internal Server Error</html>", json.decode).kind)
			assert.equal("failure", proto.classify(503, "", json.decode).kind)
		end)

		it("maps every STATUS.RESULT of a 200 answer to its kind", function()
			local cases = {
				SUCCESS = "ok",
				REQUIRES_PAIRING = "requires_pairing",
				BLOCKED = "blocked",
				BUSY = "busy",
				ABORTED = "busy",
				INVALID_PARAMETER = "invalid",
				VALUE_OUT_OF_RANGE = "invalid",
				READ_ONLY_ERROR = "invalid",
				PROXY_ERROR = "invalid",
				TYPE_ERROR = "invalid",
				HASHVAL_ERROR = "hashval",
				INVALID_HASHVAL = "hashval",
				URI_NOT_FOUND = "not_found",
				PAIRING_DENIED = "pairing_denied",
				CHALLENGE_INCORRECT = "pairing_denied",
				INVALID_PIN = "pairing_denied",
				MAX_CHALLENGES_EXCEEDED = "max_challenges",
				TOO_MANY_PAIRED_DEVICES = "too_many_paired",
				FAILURE = "failure",
				REQUIRES_SYSTEM_PIN = "failure",
				SOMETHING_NEW = "failure",
			}
			for result, kind in pairs(cases) do
				local r = proto.classify(200, envelope(result), json.decode)
				assert.equal(kind, r.kind, result)
				assert.equal(kind == "ok", r.ok, result)
				assert.equal(result, r.status)
			end
		end)

		it("reads keys and results in any case, as early firmware wrote them", function()
			local r = proto.classify(200, '{"status":{"result":"success","detail":"Success"},"items":[{"value":1}]}',
				json.decode)
			assert.equal("ok", r.kind)
			assert.is_true(proto.parse_power(r))
		end)

		it("calls an answer it cannot read bad_json", function()
			assert.equal("bad_json", proto.classify(200, "<html>oops</html>", json.decode).kind)
			assert.equal("bad_json", proto.classify(200, '{"STATUS":', json.decode).kind)
			assert.equal("bad_json", proto.classify(200, '{"URI":"/x"}', json.decode).kind)
			assert.equal("bad_json", proto.classify(200, "[1,2]", json.decode).kind)
			assert.equal("bad_json", proto.classify(200, "", json.decode).kind)
			assert.equal("bad_json", proto.classify(200, nil, json.decode).kind)
			assert.equal("HTTP 200", proto.classify(200, "", json.decode).detail)
		end)

		it("survives a decoder that raises or answers nil and a message", function()
			local raising = function() error("bad json") end
			local quiet = function() return nil, "bad json" end
			assert.equal("bad_json", proto.classify(200, envelope("SUCCESS"), raising).kind)
			assert.equal("bad_json", proto.classify(200, envelope("SUCCESS"), quiet).kind)
		end)

		it("calls anything else http_error", function()
			assert.equal("http_error", proto.classify(302, "", json.decode).kind)
			assert.equal("http_error", proto.classify(418, "", json.decode).kind)
			assert.equal("http_error", proto.classify(nil, envelope("SUCCESS"), json.decode).kind)
			assert.equal("http_error", proto.classify(0, "", json.decode).kind)
		end)

		describe("without a decoder", function()
			local saved_c4

			-- the module reads the C4 of _G, not this file's environment
			before_each(function()
				saved_c4 = rawget(_G, "C4")
			end)

			after_each(function()
				rawset(_G, "C4", saved_c4)
			end)

			it("uses C4:JsonDecode at call time, asking for nulls as a value of their own", function()
				local seen
				rawset(_G, "C4", {
					JsonDecode = function(_, text, decode_null)
						seen = decode_null
						return json.decode(text)
					end,
				})
				assert.equal("ok", proto.classify(200, envelope("SUCCESS")).kind)
				assert.is_true(seen)
			end)

			it("calls the answer bad_json when there is no C4 either", function()
				rawset(_G, "C4", nil)
				assert.equal("bad_json", proto.classify(200, envelope("SUCCESS")).kind)
			end)
		end)
	end)

	describe("JSON null", function()
		-- C4:JsonDecode turns null into an empty table by default, or into a
		-- lightuserdata with decodeNull (API 12_json); dkjson takes the value
		-- to use for null as its third argument.
		local function decoder(null)
			return function(text) return json.decode(text, 1, null) end
		end
		local body = '{"STATUS":{"RESULT":"SUCCESS","DETAIL":"Success"},'
			.. '"ITEM":{"TYPE":"T_APP_V1","VALUE":{"NAME_SPACE":3,"APP_ID":"1","MESSAGE":null}}}'
		local idle = '{"STATUS":{"RESULT":"SUCCESS","DETAIL":"Success"},"ITEM":{"TYPE":"T_APP_V1","VALUE":null}}'

		it("reads null as absent whichever way the decoder spells it", function()
			for _, null in ipairs({ json.null, {}, newproxy() }) do
				local app = proto.parse_current_app(proto.classify(200, body, decoder(null)))
				assert.same({ name_space = 3, app_id = "1" }, app)
				assert.is_nil(proto.parse_current_app(proto.classify(200, idle, decoder(null))))
				assert.is_nil(proto.value_of(proto.classify(200, idle, decoder(null))))
			end
		end)
	end)

	describe("value_of and hashval_of", function()
		it("read the first item, or the single ITEM", function()
			local r = ok_answer({ ITEMS = { { CNAME = "volume", VALUE = 25, HASHVAL = 4000000001 } } })
			assert.equal(25, proto.value_of(r))
			assert.equal(4000000001, proto.hashval_of(r))
			r = ok_answer({ ITEM = { TYPE = "T_JSON_OBJECT_V1", VALUE = { LEVEL = 12, MUTE = false }, HASHVAL = 3 } })
			assert.same({ LEVEL = 12, MUTE = false }, proto.value_of(r))
			assert.equal(3, proto.hashval_of(r))
		end)

		it("answer nil when there is no item, no value or a HASHVAL that is not a whole number", function()
			local r = ok_answer({})
			assert.is_nil(proto.value_of(r))
			assert.is_nil(proto.hashval_of(r))
			assert.is_nil(proto.hashval_of(ok_answer({ ITEMS = { { HASHVAL = "x" } } })))
			assert.is_nil(proto.hashval_of(ok_answer({ ITEMS = { { HASHVAL = 1.5 } } })))
			assert.is_nil(proto.value_of(nil))
		end)
	end)

	describe("parse_device_info", function()
		local function deviceinfo(extra)
			local value = {
				MODEL_NAME = "E65-E1",
				API_VERSION = "2.3.0-2125.0003",
				CAST_NAME = "Room A TV",
				SETTINGS_ROOT = "tv_settings",
				INPUTS = { "hdmi1", "hdmi2", "comp", "cast", "airplay", "watchfree" },
				SYSTEM_PICTURE_MODES = { "Standard", "Calibrated", "Game" },
				SYSTEM_INFO = {
					SERIES = "E",
					SIZE = 65,
					DEVICE_TYPE = 0,
					MODEL_NAME = "E65-E1",
					VERSION = "11.0.0-test",
					SERIAL_NUMBER = "VIZTEST0000000A",
					DIID = "00000000-0000-4000-8000-0000000000B1",
				},
				CAPABILITIES = { TUNER = false, RJ45 = true, HDR = { 1, 2 } },
			}
			for k, v in pairs(extra or {}) do
				value[k] = v
			end
			return ok_answer({ URI = "/state/device/deviceinfo",
				ITEMS = { { CNAME = "deviceinfo", TYPE = "T_VIZIO_DEVICE_INFO_V1", VALUE = value } } })
		end

		it("reads the identity, the model, the firmware and the inputs", function()
			local info = proto.parse_device_info(deviceinfo())
			assert.equal("E65-E1", info.model)
			assert.equal("VIZTEST0000000A", info.serial)
			assert.equal("00000000-0000-4000-8000-0000000000B1", info.diid)
			assert.equal("11.0.0-test", info.firmware)
			assert.equal("2.3.0-2125.0003", info.api_version)
			assert.equal("Room A TV", info.cast_name)
			assert.same({ "hdmi1", "hdmi2", "comp", "cast", "airplay", "watchfree" }, info.inputs)
			assert.same({ "Standard", "Calibrated", "Game" }, info.picture_modes)
			assert.equal("E", info.series)
			assert.equal(65, info.size)
			assert.equal(0, info.device_type)
			assert.equal("tv_settings", info.settings_root)
			assert.is_false(info.capabilities.TUNER)
			assert.is_true(info.capabilities.RJ45)
			assert.is_nil(info.scpl_capabilities)
		end)

		it("reports SCPL_CAPABILITIES, the mark of 2021+ firmware", function()
			local info = proto.parse_device_info(deviceinfo({ SCPL_CAPABILITIES = { state_extended = "1.0.0" } }))
			assert.equal("1.0.0", info.scpl_capabilities.state_extended)
		end)

		it("answers nil for a failed answer or one with no value", function()
			assert.is_nil(proto.parse_device_info(proto.classify(404, "<html></html>", json.decode)))
			assert.is_nil(proto.parse_device_info(ok_answer({ ITEMS = { { CNAME = "deviceinfo" } } })))
			assert.is_nil(proto.parse_device_info(nil))
		end)
	end)

	describe("parse_inputs", function()
		local function device(cname, name, label, extra)
			local t = { CNAME = cname, NAME = name, TYPE = "T_DEVICE_V1", VALUE = { NAME = label, METADATA = "" } }
			for k, v in pairs(extra or {}) do
				t[k] = v
			end
			return t
		end

		it("lists name_input in order with the user's label, falling back to the fixed name", function()
			local r = ok_answer({ ITEMS = {
				device("hdmi1", "HDMI-1", "Apple TV"),
				device("hdmi2", "HDMI-2", ""),
				device("comp", "COMP", "", { HIDDEN = "TRUE" }),
				device("cast", "CAST", "", { READONLY = "TRUE" }),
			} })
			assert.same({
				{ cname = "hdmi1", name = "HDMI-1", label = "Apple TV", hidden = false, readonly = false },
				{ cname = "hdmi2", name = "HDMI-2", label = "HDMI-2", hidden = false, readonly = false },
				{ cname = "comp", name = "COMP", label = "COMP", hidden = true, readonly = false },
				{ cname = "cast", name = "CAST", label = "CAST", hidden = false, readonly = true },
			}, proto.parse_inputs(r))
		end)

		it("reads the devices menu of newer firmware, skipping its submenus and current_input", function()
			local r = ok_answer({ ITEMS = {
				{ CNAME = "current_input", TYPE = "T_STRING_V1", VALUE = "HDMI-1" },
				{ CNAME = "name_input", TYPE = "T_MENU_V1", NAME = "Name Input" },
				{ CNAME = "hdmi1", TYPE = "T_INPUT_V2", NAME = "HDMI-1", CUSTOM_NAME = "Blu-ray" },
				{ TYPE = "T_INPUT_V2", NAME = "no cname" },
			} })
			assert.same({ { cname = "hdmi1", name = "HDMI-1", label = "Blu-ray", hidden = false, readonly = false } },
				proto.parse_inputs(r))
		end)

		it("answers an empty list for a failed answer", function()
			assert.same({}, proto.parse_inputs(proto.classify(403, "", json.decode)))
			assert.same({}, proto.parse_inputs(ok_answer({})))
		end)
	end)

	describe("parse_current_input", function()
		local inputs = {
			{ cname = "hdmi1", name = "HDMI-1", label = "Apple TV" },
			{ cname = "cast", name = "CAST", label = "CAST" },
		}
		local function current(value)
			return ok_answer({ ITEMS = { { CNAME = "current_input", TYPE = "T_STRING_V1", VALUE = value } } })
		end

		it("turns the fixed name current_input reports into a CNAME", function()
			local cname, raw = proto.parse_current_input(current("HDMI-1"), inputs)
			assert.equal("hdmi1", cname)
			assert.equal("HDMI-1", raw)
			assert.equal("hdmi1", (proto.parse_current_input(current("HDMI-1"))))
			assert.equal("hdmi2", (proto.parse_current_input(current("HDMI-2"), inputs)))
			assert.equal("comp", (proto.parse_current_input(current("COMP"))))
		end)

		it("reads CAST and SMARTCAST as the app input", function()
			assert.equal("cast", (proto.parse_current_input(current("CAST"), inputs)))
			assert.equal("cast", (proto.parse_current_input(current("SMARTCAST"), inputs)))
			assert.equal("cast", (proto.parse_current_input(current("SMARTCAST"))))
		end)

		it("matches a user's label too", function()
			assert.equal("hdmi1", (proto.parse_current_input(current("Apple TV"), inputs)))
		end)

		it("answers nil for a failed answer or no value", function()
			assert.is_nil(proto.parse_current_input(proto.classify(403, "", json.decode), inputs))
			assert.is_nil(proto.parse_current_input(ok_answer({}), inputs))
		end)
	end)

	describe("parse_power", function()
		local function power(value)
			return ok_answer({ ITEMS = { { CNAME = "power_mode", TYPE = "T_VALUE_V1", VALUE = value } } })
		end

		it("reads 1 as on and 0 as standby", function()
			assert.is_true(proto.parse_power(power(1)))
			assert.is_false(proto.parse_power(power(0)))
			assert.is_true(proto.parse_power(power("1")))
		end)

		it("answers nil for any other value or a failed answer", function()
			assert.is_nil(proto.parse_power(power(2)))
			assert.is_nil(proto.parse_power(power("on")))
			assert.is_nil(proto.parse_power(ok_answer({})))
			assert.is_nil(proto.parse_power(proto.classify(500, "", json.decode)))
		end)
	end)

	describe("parse_volume and parse_mute", function()
		local function leaf(value)
			return ok_answer({ ITEMS = { { VALUE = value } } })
		end
		local function flat(value)
			return ok_answer({ ITEM = { VALUE = value } })
		end

		it("read the menu leaves", function()
			assert.equal(33, proto.parse_volume(leaf(33)))
			assert.equal(100, proto.parse_volume(leaf(140)))
			assert.is_true(proto.parse_mute(leaf("On")))
			assert.is_false(proto.parse_mute(leaf("Off")))
		end)

		it("read the flat volume answers", function()
			assert.equal(12, proto.parse_volume(flat({ LEVEL = 12, MUTE = true })))
			assert.is_true(proto.parse_mute(flat({ LEVEL = 12, MUTE = true })))
			assert.is_false(proto.parse_mute(flat(false)))
		end)

		it("answer nil for anything else", function()
			assert.is_nil(proto.parse_volume(leaf("loud")))
			assert.is_nil(proto.parse_mute(leaf("Maybe")))
			assert.is_nil(proto.parse_volume(proto.classify(403, "", json.decode)))
			assert.is_nil(proto.parse_mute(proto.classify(403, "", json.decode)))
		end)
	end)

	describe("parse_current_app", function()
		local function current(value)
			return ok_answer({ ITEM = { TYPE = "T_APP_V1", VALUE = value } })
		end

		it("reads the running app's payload, which vz.apps names", function()
			local app = proto.parse_current_app(current({ NAME_SPACE = 2, APP_ID = "75", MESSAGE = json.null }))
			assert.same({ name_space = 2, app_id = "75" }, app)
			assert.equal("Disney+", (apps.lookup(app)))
			app = proto.parse_current_app(current({ NAME_SPACE = 4, APP_ID = "1",
				MESSAGE = '{"app":"home","bundle":"bundles/home"}' }))
			assert.equal('{"app":"home","bundle":"bundles/home"}', app.message)
		end)

		it("answers nil when nothing runs, or when the TV reports an input as an app", function()
			assert.is_nil(proto.parse_current_app(current(json.null)))
			assert.is_nil(proto.parse_current_app(ok_answer({ ITEM = { TYPE = "T_APP_V1" } })))
			assert.is_nil(proto.parse_current_app(current({ NAME_SPACE = 8, APP_ID = "hdmi1" })))
			assert.is_nil(proto.parse_current_app(proto.classify(403, "", json.decode)))
		end)
	end)

	describe("parse_pairing", function()
		it("reads the request token after a start and the token after a pair", function()
			local started = proto.parse_pairing(ok_answer({ ITEM = { CHALLENGE_TYPE = 1, PAIRING_REQ_TOKEN = 123456 } }))
			assert.same({ challenge_type = 1, req_token = 123456 }, started)
			local paired = proto.parse_pairing(ok_answer({ ITEM = { AUTH_TOKEN = "Zx-TEST-TOKEN-NOT-REAL" } }))
			assert.equal(TOKEN, paired.token)
		end)

		it("answers nil for a refused pairing", function()
			assert.is_nil(proto.parse_pairing(proto.classify(200, envelope("BLOCKED"), json.decode)))
			assert.is_nil(proto.parse_pairing(proto.classify(200, envelope("PAIRING_DENIED"), json.decode)))
		end)
	end)
end)
