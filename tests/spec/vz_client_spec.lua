-- vz/client.lua: the SmartCast client (docs/smartcast-client-design.md §1
-- and §2.2): C4:url transfers with TLS verification off, one request in
-- flight, coalescing by key, key presses capped and never coalesced, a
-- deadline on every transfer and the reachability it implies, the
-- write-then-verify primitive, the lost-token report, done() exactly once
-- and never on the caller's stack, cancel_all() and stop(). Runs against
-- tests/helpers/fake_c4.lua (transfers, timers, the clock) and the real
-- vz.proto; answers are TV-shaped JSON with the contract's placeholders
-- (§1.9).
local fake = require("helpers.fake_c4")
local json = require("dkjson")
local proto = require("vz.proto")
local client_mod = require("vz.client")

local HOST = "10.0.2.160"
local TOKEN = "Zx-TEST-TOKEN-NOT-REAL"

-- A TV answer: the JSON envelope (R§1.4).
local function envelope(result, items, item)
	return json.encode({ STATUS = { RESULT = result, DETAIL = result == "SUCCESS" and "Success" or result },
		ITEMS = items, ITEM = item, URI = "/test" })
end

-- A SUCCESS read of one item with VALUE and HASHVAL.
local function value_body(value, hashval)
	return envelope("SUCCESS", { { CNAME = "item", TYPE = "T_VALUE_V1", NAME = "Item", VALUE = value,
		HASHVAL = hashval } })
end

local OK = envelope("SUCCESS")
local REQUIRES_PAIRING = json.encode({ STATUS = { RESULT = "REQUIRES_PAIRING", DETAIL = "Pairing is required" } })

local function recording_log()
	local log = { lines = {} }
	for _, level in ipairs({ "debug", "info", "warn", "error" }) do
		log[level] = function(fmt, ...)
			local ok, msg = pcall(string.format, fmt, ...)
			table.insert(log.lines, level .. ": " .. (ok and msg or tostring(fmt)))
		end
	end
	function log.has(level, pattern)
		for _, line in ipairs(log.lines) do
			if line:sub(1, #level + 1) == level .. ":" and line:find(pattern) then
				return true
			end
		end
		return false
	end
	return log
end

-- A fresh fake controller and client. opts: token (default TOKEN; false for
-- none), proto, timeout_ms, url_factory.
local function setup(opts)
	opts = opts or {}
	local c4 = fake.install_c4()
	local env = { host = HOST, port = 7345, token = TOKEN }
	if opts.token == false then
		env.token = nil
	elseif opts.token then
		env.token = opts.token
	end
	local log = recording_log()
	local ctx = {
		host = function() return env.host end,
		port = function() return env.port end,
		token = function() return env.token end,
		url_factory = opts.url_factory or function() return c4:url() end,
		timer = { set_timer = function(ms, fn) return c4:SetTimer(ms, fn) end },
		now_ms = function() return c4.now_ms end,
		log = log,
		proto = opts.proto or proto,
		timeout_ms = opts.timeout_ms,
	}
	return { c4 = c4, env = env, log = log, ctx = ctx, client = client_mod.new(ctx) }
end

-- done() that records each result, and fails a spec that sees it twice.
local function recorder()
	local results = {}
	local function done(result)
		table.insert(results, result)
	end
	return results, done
end

-- The one open transfer (asserting single flight), answered.
local function answer(c4, code, body)
	local open = c4.open_transfers()
	assert.equal(1, #open, "exactly one transfer in flight")
	open[1]:respond(code, body)
	return open[1]
end

local function open_count(c4)
	return #c4.open_transfers()
end

describe("vz.client", function()
	describe("json_encode", function()
		it("writes Lua arrays as JSON arrays and objects with sorted keys", function()
			local text = client_mod.json_encode({ KEYLIST = { { CODESET = 5, CODE = 1, ACTION = "KEYPRESS" },
				{ CODESET = 5, CODE = 0, ACTION = "KEYPRESS" } } })
			assert.equal('{"KEYLIST":[{"ACTION":"KEYPRESS","CODE":1,"CODESET":5},'
				.. '{"ACTION":"KEYPRESS","CODE":0,"CODESET":5}]}', text)
		end)

		it("writes large HASHVALs as integers, fractions as numbers, and escapes strings", function()
			assert.equal('{"HASHVAL":3263797011}', client_mod.json_encode({ HASHVAL = 3263797011 }))
			assert.equal('{"V":0.5}', client_mod.json_encode({ V = 0.5 }))
			assert.equal('{"S":"a\\"b\\\\c\\n\\u0001"}', client_mod.json_encode({ S = 'a"b\\c\n\1' }))
			assert.equal('{"B":true,"N":"Room A TV"}', client_mod.json_encode({ B = true, N = "Room A TV" }))
			assert.equal("{}", client_mod.json_encode({}))
		end)

		it("refuses what JSON cannot hold", function()
			assert.has_error(function() client_mod.json_encode({ f = function() end }) end)
			assert.has_error(function() client_mod.json_encode({ n = 0 / 0 }) end)
			assert.has_error(function() client_mod.json_encode({ n = math.huge }) end)
			assert.has_error(function() client_mod.json_encode({ [true] = 1 }) end)
			local cycle = {}
			cycle.self = cycle
			assert.has_error(function() client_mod.json_encode(cycle) end)
		end)
	end)

	describe("transfers", function()
		it("sends a GET over HTTPS with verification off, a deadline and fail_on_error off", function()
			local s = setup()
			local results, done = recorder()
			assert.is_true(s.client:request(proto.power_mode(), done))
			local t = s.c4.transfers[1]
			assert.equal("GET", t.method)
			assert.equal("https://10.0.2.160:7345/state/device/power_mode", t.url)
			assert.is_false(t.options.ssl_verify_peer)
			assert.is_false(t.options.ssl_verify_host)
			assert.is_false(t.options.fail_on_error)
			assert.equal(6, t.options.timeout) -- 5 s, plus the grace that leaves our deadline in charge
			assert.equal(3, t.options.connect_timeout)
			assert.equal("application/json", t.headers["Content-Type"])
			assert.is_nil(t.headers.AUTH) -- power_mode needs no token (R§0)
			t:respond(200, value_body(1))
			assert.equal(1, #results)
			assert.is_true(results[1].ok)
			assert.equal("ok", results[1].kind)
			assert.equal(200, results[1].code)
			assert.equal(1, proto.value_of(results[1]))
			assert.equal(0, results[1].ms)
		end)

		it("carries the token in AUTH on a keyed request, and never logs it", function()
			local s = setup()
			s.client:request(proto.current_input(), function() end)
			local t = s.c4.transfers[1]
			assert.equal(TOKEN, t.headers.AUTH)
			t:respond(200, value_body("HDMI-1", 7))
			for _, line in ipairs(s.log.lines) do
				assert.is_nil(line:find(TOKEN, 1, true))
			end
		end)

		it("sends vz.proto's encoded body on a PUT, with KEYLIST a JSON array", function()
			local s = setup()
			local desc = proto.key_command({ "VOL_UP", "VOL_UP" })
			s.client:keys({ "VOL_UP", "VOL_UP" }, function() end)
			local t = s.c4.transfers[1]
			assert.equal("PUT", t.method)
			assert.equal("https://10.0.2.160:7345/key_command/", t.url)
			assert.equal(desc.json, t.data)
			local decoded = json.decode(t.data)
			assert.equal(2, #decoded.KEYLIST)
			assert.equal(5, decoded.KEYLIST[1].CODESET)
			assert.equal(1, decoded.KEYLIST[1].CODE)
			assert.equal("KEYPRESS", decoded.KEYLIST[2].ACTION)
			assert.truthy(t.data:find('"KEYLIST":%['))
		end)

		it("encodes the body itself when a descriptor carries no json", function()
			local s = setup()
			local desc = { method = "PUT", path = "/key_command/", auth = true,
				body = { KEYLIST = { { CODESET = 3, CODE = 2, ACTION = "KEYPRESS" } } } }
			s.client:request(desc, function() end)
			assert.equal('{"KEYLIST":[{"ACTION":"KEYPRESS","CODE":2,"CODESET":3}]}', s.c4.transfers[1].data)
		end)

		it("reads the host and the port again for every request", function()
			local s = setup()
			s.client:request(proto.power_mode(), function() end)
			answer(s.c4, 200, value_body(0))
			s.env.host = "10.0.2.161"
			s.client:request(proto.power_mode(), function() end)
			assert.equal("https://10.0.2.161:7345/state/device/power_mode", s.c4.transfers[2].url)
			answer(s.c4, 200, value_body(0))
			s.env.port = 9000
			s.client:request(proto.power_mode(), function() end)
			assert.equal("https://10.0.2.161:9000/state/device/power_mode", s.c4.transfers[3].url)
			s.env.port = nil
			answer(s.c4, 200, value_body(0))
			s.client:request(proto.power_mode(), function() end)
			assert.equal("https://10.0.2.161:7345/state/device/power_mode", s.c4.transfers[4].url)
		end)

		it("re-reads the host between the steps of one set", function()
			local s = setup()
			s.client:set(function(h) return proto.set_volume(30, h) end, proto.volume(),
				{ expect = function(v) return v == 30 end }, function() end)
			s.env.host = "10.0.2.162" -- followed while the read is in flight
			answer(s.c4, 200, value_body(20, 111))
			assert.equal("https://10.0.2.160:7345/menu_native/dynamic/tv_settings/audio/volume", s.c4.transfers[1].url)
			assert.equal("https://10.0.2.162:7345/menu_native/dynamic/tv_settings/audio/volume", s.c4.transfers[2].url)
		end)

		it("ends a request with no address as no_host, sending nothing", function()
			local s = setup()
			s.env.host = nil
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			assert.equal(0, #s.c4.transfers)
			assert.equal(0, #results) -- never on the caller's stack
			s.c4.advance(1)
			assert.equal(1, #results)
			assert.equal("no_host", results[1].kind)
			assert.is_false(results[1].ok)
			assert.is_nil(s.client:reachable())
		end)

		it("ends a keyed request without a token as unpaired, sending nothing", function()
			local s = setup({ token = false })
			local results, done = recorder()
			s.client:request(proto.volume(), done)
			assert.equal(0, #s.c4.transfers)
			s.c4.advance(1)
			assert.equal("unpaired", results[1].kind)
			assert.is_false(s.client:paired())
		end)

		it("refuses a redirect instead of following it with the token", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.volume(), done)
			local t = s.c4.transfers[1]
			t:redirect(302, "https://192.0.2.7/")
			assert.is_true(t.aborted)
			assert.equal(1, #results)
			assert.equal("http_error", results[1].kind)
			assert.equal(302, results[1].code)
		end)

		it("refuses an oversized body as bad_json", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			answer(s.c4, 200, string.rep(" ", client_mod.MAX_BODY_BYTES + 1))
			assert.equal("bad_json", results[1].kind)
			assert.equal(200, results[1].code)
		end)

		it("turns a classify that raises into bad_json", function()
			local broken = setmetatable({ classify = function() error("boom") end }, { __index = proto })
			local s = setup({ proto = broken })
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			answer(s.c4, 200, value_body(1))
			assert.equal("bad_json", results[1].kind)
		end)

		it("classifies HTTP answers through vz.proto: 403, 404 HTML and 500", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			answer(s.c4, 404, "<html><body>Not Found</body></html>")
			s.client:request(proto.power_mode(), done)
			answer(s.c4, 500, "<html>Internal Server Error</html>")
			assert.equal("not_found", results[1].kind)
			assert.equal("failure", results[2].kind)
			assert.is_true(s.client:reachable())
		end)

		it("ends a transfer that cannot start as unreachable, later", function()
			local s = setup({
				url_factory = function()
					local t = {}
					function t.SetOptions(self) return self end
					function t.OnHeaders(self) return self end
					function t.OnDone(self) return self end
					function t.Get() error("no route") end
					function t.Cancel(self) return self end
					return t
				end,
			})
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			assert.equal(0, #results)
			s.c4.advance(1)
			assert.equal("unreachable", results[1].kind)
			assert.truthy(results[1].detail:find("no route", 1, true))
			assert.is_false(s.client:busy())
		end)

		it("refuses a descriptor without a path", function()
			local s = setup()
			local results, done = recorder()
			s.client:request({ method = "GET" }, done)
			s.client:request({ method = "DELETE", path = "/x" }, done)
			s.c4.advance(1)
			assert.equal(1, #results) -- the second runs once the first has ended
			s.c4.advance(1)
			assert.equal("refused", results[1].kind)
			assert.equal("refused", results[2].kind)
			assert.equal(0, #s.c4.transfers)
		end)
	end)

	describe("single flight", function()
		it("keeps one request in flight and starts the next when it ends", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			s.client:request(proto.current_input(), done)
			s.client:request(proto.volume(), done)
			assert.equal(1, open_count(s.c4))
			assert.is_true(s.client:busy())
			assert.equal(2, s.client:queued())
			answer(s.c4, 200, value_body(1))
			assert.equal(1, #results)
			assert.equal("/menu_native/dynamic/tv_settings/devices/current_input", s.c4.transfers[2].url:match("7345(.*)"))
			answer(s.c4, 200, value_body("HDMI-1", 5))
			answer(s.c4, 200, value_body(20, 9))
			assert.equal(3, #results)
			assert.is_false(s.client:busy())
			assert.equal(3, #s.c4.transfers)
		end)

		it("holds the slot through all the steps of a set", function()
			local s = setup()
			local results, done = recorder()
			s.client:set(function(h) return proto.set_volume(30, h) end, proto.volume(),
				{ expect = function(v) return v == 30 end }, done)
			s.client:request(proto.power_mode(), done)
			answer(s.c4, 200, value_body(20, 111)) -- read
			assert.equal("PUT", s.c4.transfers[2].method)
			answer(s.c4, 200, OK) -- put
			assert.equal("GET", s.c4.transfers[3].method)
			assert.truthy(s.c4.transfers[3].url:find("audio/volume", 1, true))
			answer(s.c4, 200, value_body(30, 112)) -- read back
			assert.equal(1, #results)
			assert.truthy(s.c4.transfers[4].url:find("power_mode", 1, true))
			answer(s.c4, 200, value_body(1))
			assert.equal(2, #results)
		end)

		it("goes on when a done raises, and logs it", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.power_mode(), function() error("listener bug") end)
			s.client:request(proto.power_mode(), done)
			answer(s.c4, 200, value_body(1))
			assert.is_true(s.log.has("error", "listener bug"))
			answer(s.c4, 200, value_body(1))
			assert.equal(1, #results)
		end)

		it("runs a request queued from inside a done", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.power_mode(), function(r)
				table.insert(results, r)
				s.client:request(proto.current_input(), done)
			end)
			answer(s.c4, 200, value_body(1))
			assert.equal(1, open_count(s.c4))
			answer(s.c4, 200, value_body("HDMI-2", 3))
			assert.equal(2, #results)
		end)
	end)

	describe("coalescing", function()
		it("lets the newest of a key replace the waiting one, never the one in flight", function()
			local s = setup()
			local results = {}
			local function tagged(tag)
				return function(r) table.insert(results, { tag = tag, r = r }) end
			end
			s.client:request(proto.set_volume(10), tagged("v10")) -- in flight
			s.client:request(proto.set_volume(20), tagged("v20"))
			s.client:request(proto.set_volume(30), tagged("v30"))
			s.client:request(proto.set_volume(40), tagged("v40"))
			assert.equal(1, s.client:queued())
			s.c4.advance(1)
			assert.equal(2, #results)
			assert.equal("v20", results[1].tag)
			assert.equal("superseded", results[1].r.kind)
			assert.equal("v30", results[2].tag)
			assert.equal("superseded", results[2].r.kind)
			local t = answer(s.c4, 200, OK)
			assert.equal(10, json.decode(t.data).VALUE)
			assert.equal("v10", results[3].tag)
			assert.is_true(results[3].r.ok)
			t = answer(s.c4, 200, OK)
			assert.equal(40, json.decode(t.data).VALUE)
			assert.equal("v40", results[4].tag)
			assert.equal(2, #s.c4.transfers)
		end)

		it("keeps the replaced request's place in the line", function()
			local s = setup()
			local order = {}
			s.client:request(proto.power_mode(), function() table.insert(order, "power") end)
			s.client:request(proto.set_input("hdmi1"), function(r) table.insert(order, "in1:" .. r.kind) end)
			s.client:request(proto.volume(), function() table.insert(order, "volume") end)
			s.client:request(proto.set_input("hdmi2"), function() table.insert(order, "in2") end)
			s.c4.advance(1)
			answer(s.c4, 200, value_body(1))
			local t = answer(s.c4, 200, OK)
			assert.equal("hdmi2", json.decode(t.data).VALUE)
			answer(s.c4, 200, value_body(20, 1))
			assert.same({ "in1:superseded", "power", "in2", "volume" }, order)
		end)

		it("does not coalesce different keys or reads", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			s.client:request(proto.set_volume(10), done)
			s.client:request(proto.set_input("hdmi1"), done)
			s.client:request(proto.volume(), done)
			s.client:request(proto.volume(), done)
			assert.equal(4, s.client:queued())
			for _ = 1, 5 do
				answer(s.c4, 200, OK)
			end
			assert.equal(5, #results)
		end)

		it("ends a waiting set superseded by a newer set of the same key", function()
			local s = setup()
			local results = {}
			s.client:request(proto.power_mode(), function() end)
			s.client:set(function(h) return proto.set_volume(30, h) end, proto.volume(),
				{ expect = function(v) return v == 30 end }, function(r) results.first = r end)
			s.client:set(function(h) return proto.set_volume(40, h) end, proto.volume(),
				{ expect = function(v) return v == 40 end }, function(r) results.second = r end)
			s.c4.advance(1)
			assert.equal("superseded", results.first.kind)
			answer(s.c4, 200, value_body(1))
			answer(s.c4, 200, value_body(20, 1))
			local t = answer(s.c4, 200, OK)
			assert.equal(40, json.decode(t.data).VALUE)
			answer(s.c4, 200, value_body(40, 2))
			assert.is_true(results.second.ok)
		end)
	end)

	describe("key presses", function()
		it("never coalesces presses: each goes, in order", function()
			local s = setup()
			local results, done = recorder()
			s.client:keys({ "VOL_UP" }, done)
			s.client:keys({ "VOL_UP" }, done)
			s.client:keys({ "VOL_DOWN" }, done)
			assert.equal(2, s.client:queued())
			for _ = 1, 3 do
				answer(s.c4, 200, OK)
			end
			assert.equal(3, #results)
			assert.equal(1, json.decode(s.c4.transfers[2].data).KEYLIST[1].CODE)
			assert.equal(0, json.decode(s.c4.transfers[3].data).KEYLIST[1].CODE)
		end)

		it("holds at most 32 waiting presses and drops the oldest, logged", function()
			local s = setup()
			local results = {}
			s.client:request(proto.power_mode(), function() end) -- in flight
			for i = 1, 40 do
				s.client:keys({ codeset = 0, code = 48 + (i % 10) }, function(r)
					table.insert(results, { i = i, kind = r.kind })
				end)
			end
			assert.equal(32, s.client:queued())
			assert.is_true(s.log.has("warn", "oldest was dropped"))
			s.c4.advance(1)
			assert.equal(8, #results)
			for n = 1, 8 do
				assert.equal(n, results[n].i)
				assert.equal("dropped", results[n].kind)
			end
			answer(s.c4, 200, value_body(1))
			answer(s.c4, 200, OK)
			assert.equal(9, results[9].i)
			assert.equal("ok", results[9].kind)
		end)

		it("refuses the forbidden keys (4,17) and the power toggle (11,2), sending nothing", function()
			local s = setup()
			local results, done = recorder()
			assert.is_false(s.client:keys({ { codeset = 4, code = 17 } }, done))
			assert.is_false(s.client:keys({ { codeset = 11, code = 2 } }, done))
			assert.equal(0, #results)
			s.c4.advance(1)
			assert.equal(2, #results)
			assert.equal("refused", results[1].kind)
			assert.equal("refused", results[2].kind)
			assert.equal(0, #s.c4.transfers)
		end)

		it("never retries a press, whatever it answers", function()
			local s = setup()
			local results, done = recorder()
			s.client:keys({ "VOL_UP" }, done)
			answer(s.c4, 200, envelope("FAILURE"))
			s.client:keys({ "VOL_UP" }, done)
			s.c4.advance(5000)
			assert.equal(2, #results)
			assert.equal("failure", results[1].kind)
			assert.equal("timeout", results[2].kind)
			assert.equal(2, #s.c4.transfers)
			assert.equal(0, open_count(s.c4))
		end)
	end)

	describe("timeouts and reachability", function()
		it("ends a silent transfer at its deadline, cancels it, and reports the TV unreachable once", function()
			local s = setup()
			local events = {}
			s.client.on_reachability(function(up, detail) table.insert(events, { up = up, detail = detail }) end)
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			s.client:request(proto.power_mode(), done)
			s.c4.advance(4999)
			assert.equal(0, #results)
			s.c4.advance(1)
			assert.equal(1, #results)
			assert.equal("timeout", results[1].kind)
			assert.is_true(s.c4.transfers[1].cancelled)
			assert.same({ { up = false, detail = "timeout" } }, events)
			assert.is_false(s.client:reachable())
			s.c4.advance(5000) -- the second one times out too: no second event
			assert.equal(2, #results)
			assert.equal(1, #events)
			s.client:request(proto.power_mode(), done)
			answer(s.c4, 200, value_body(0))
			assert.equal(2, #events)
			assert.is_true(events[2].up)
			s.client:request(proto.power_mode(), done)
			answer(s.c4, 403, REQUIRES_PAIRING) -- an answer of any kind is an answer
			assert.equal(2, #events)
		end)

		it("reports the first verdict from unknown", function()
			local s = setup()
			local events = {}
			s.client:on_reachability(function(up) table.insert(events, up) end)
			assert.is_nil(s.client:reachable())
			s.client:request(proto.power_mode(), function() end)
			answer(s.c4, 200, value_body(1))
			assert.same({ true }, events)
		end)

		it("ignores a late answer after the deadline and aborts that transfer", function()
			local s = setup()
			local results, done = recorder()
			local events = {}
			s.client.on_reachability(function(up) table.insert(events, up) end)
			s.client:request(proto.power_mode(), done)
			local t = s.c4.transfers[1]
			s.c4.advance(5000)
			t.cancelled = false -- Director keeps calling back after Cancel() (see the client's header)
			t:respond(200, value_body(1))
			assert.is_true(t.aborted)
			assert.equal(1, #results)
			assert.same({ false }, events)
		end)

		it("reads curl's timeout as timeout and other transfer errors as unreachable", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			s.c4.transfers[1]:fail(28, "Operation timed out")
			s.client:request(proto.power_mode(), done)
			s.c4.transfers[2]:fail(7, "Couldn't connect to server")
			assert.equal("timeout", results[1].kind)
			assert.equal(28, results[1].err_code)
			assert.equal("unreachable", results[2].kind)
			assert.equal(7, results[2].err_code)
			assert.is_false(s.client:reachable())
		end)

		it("takes its deadline from ctx.timeout_ms", function()
			local s = setup({ timeout_ms = 2000 })
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			assert.equal(3, s.c4.transfers[1].options.timeout)
			assert.equal(3, s.c4.transfers[1].options.connect_timeout)
			s.c4.advance(2000)
			assert.equal("timeout", results[1].kind)
		end)
	end)

	describe("write-then-verify", function()
		local function set_volume(s, level, opts, done)
			opts = opts or {}
			if opts.expect == nil then
				opts.expect = function(v) return v == level end
			end
			s.client:set(function(h) return proto.set_volume(level, h) end, proto.volume(), opts, done)
		end

		it("reads for the HASHVAL, writes, reads back and confirms", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 200, value_body(20, 111))
			local put = answer(s.c4, 200, OK)
			assert.same({ REQUEST = "MODIFY", VALUE = 30, HASHVAL = 111 }, json.decode(put.data))
			answer(s.c4, 200, value_body(30, 112))
			assert.equal(1, #results)
			local r = results[1]
			assert.is_true(r.ok)
			assert.equal("ok", r.kind)
			assert.is_true(r.confirmed)
			assert.equal("verify", r.stage)
			assert.equal(30, r.value)
			assert.equal(1, r.attempts)
			assert.equal(112, r.hashval)
			assert.is_true(r.put.ok)
			assert.equal(3, #s.c4.transfers)
		end)

		it("writes nothing when the item already holds the value", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 200, value_body(30, 111))
			assert.is_true(results[1].ok)
			assert.is_true(results[1].skipped)
			assert.equal("read", results[1].stage)
			assert.equal(1, #s.c4.transfers)
		end)

		it("retries once on a disagreeing read-back, with the read-back's HASHVAL", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, OK)
			answer(s.c4, 200, value_body(20, 113)) -- SUCCESS was not proof
			local put = answer(s.c4, 200, OK)
			assert.equal("PUT", put.method)
			assert.equal(113, json.decode(put.data).HASHVAL)
			answer(s.c4, 200, value_body(30, 114))
			assert.is_true(results[1].ok)
			assert.equal(2, results[1].attempts)
			assert.equal(5, #s.c4.transfers)
		end)

		it("gives up after one retry: unconfirmed, never a third write", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, OK)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, OK)
			answer(s.c4, 200, value_body(20, 111))
			assert.equal(1, #results)
			local r = results[1]
			assert.is_false(r.ok)
			assert.equal("unconfirmed", r.kind)
			assert.is_false(r.confirmed)
			assert.equal(20, r.value)
			assert.is_true(r.put.ok)
			assert.equal(2, r.attempts)
			assert.equal(5, #s.c4.transfers)
			assert.equal(0, open_count(s.c4))
		end)

		it("on a hashval answer, reads afresh and writes once more with the new HASHVAL", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, envelope("HASHVAL_ERROR"))
			local read = answer(s.c4, 200, value_body(25, 222)) -- the remote moved it meanwhile
			assert.equal("GET", read.method)
			local put = answer(s.c4, 200, OK)
			assert.equal(222, json.decode(put.data).HASHVAL)
			answer(s.c4, 200, value_body(30, 223))
			assert.is_true(results[1].ok)
			assert.equal(2, results[1].attempts)
		end)

		it("stops after a second hashval answer", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, envelope("HASHVAL_ERROR"))
			answer(s.c4, 200, value_body(20, 222))
			answer(s.c4, 200, envelope("HASHVAL_ERROR"))
			assert.equal("hashval", results[1].kind)
			assert.equal("put", results[1].stage)
			assert.equal(4, #s.c4.transfers)
		end)

		it("never retries a step or a toggle (absolute = false)", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, { absolute = false }, done)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, envelope("HASHVAL_ERROR"))
			assert.equal("hashval", results[1].kind)
			set_volume(s, 30, { absolute = false }, done)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, OK)
			answer(s.c4, 200, value_body(20, 111))
			assert.equal("unconfirmed", results[2].kind)
			assert.equal(5, #s.c4.transfers)
		end)

		it("takes absolute from the descriptor's idempotent flag: a volume key is never retried", function()
			local s = setup()
			local results, done = recorder()
			s.client:set(function() return proto.key_command({ "VOL_UP" }) end, proto.volume(),
				{ expect = function(v) return v == 21 end }, done)
			answer(s.c4, 200, value_body(20, 1))
			answer(s.c4, 200, OK)
			answer(s.c4, 200, value_body(20, 1))
			assert.equal("unconfirmed", results[1].kind)
			assert.equal(3, #s.c4.transfers)
		end)

		it("retries a discrete power key, which vz.proto marks idempotent, only after a fresh read", function()
			local s = setup()
			local results, done = recorder()
			s.client:set(function() return proto.key_command({ "POWER_ON" }) end, proto.power_mode(),
				{ expect = function(v) return v == 1 end }, done)
			assert.equal("GET", s.c4.transfers[1].method) -- the fresh power_mode read comes first (§1.4)
			answer(s.c4, 200, value_body(0))
			answer(s.c4, 200, OK)
			answer(s.c4, 200, value_body(0))
			local put = answer(s.c4, 200, OK)
			assert.equal(1, json.decode(put.data).KEYLIST[1].CODE)
			answer(s.c4, 200, value_body(1))
			assert.is_true(results[1].ok)
			assert.equal(2, results[1].attempts)
		end)

		it("ends at a refused write without reading back", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, envelope("INVALID_PARAMETER"))
			assert.equal("invalid", results[1].kind)
			assert.equal("put", results[1].stage)
			assert.equal(2, #s.c4.transfers)
		end)

		it("reads back after a write that timed out, since it may have landed", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 200, value_body(20, 111))
			s.c4.advance(5000) -- the PUT gets no answer
			assert.equal(0, #results)
			assert.equal("GET", s.c4.open_transfers()[1].method)
			answer(s.c4, 200, value_body(30, 112))
			assert.is_true(results[1].ok)
			assert.equal("timeout", results[1].put.kind)
		end)

		it("ends at a failed first read, writing nothing", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 403, REQUIRES_PAIRING)
			assert.equal("requires_pairing", results[1].kind)
			assert.equal("read", results[1].stage)
			assert.equal(1, #s.c4.transfers)
		end)

		it("calls a write whose read-back fails unconfirmed", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, nil, done)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, OK)
			s.c4.open_transfers()[1]:fail(7, "Connection refused")
			assert.equal("unconfirmed", results[1].kind)
			assert.equal("verify", results[1].stage)
			assert.truthy(results[1].detail:find("unreachable", 1, true))
		end)

		it("waits settle_ms before the read-back, with nothing in flight", function()
			local s = setup()
			local results, done = recorder()
			set_volume(s, 30, { settle_ms = 800 }, done)
			answer(s.c4, 200, value_body(20, 111))
			answer(s.c4, 200, OK)
			assert.equal(0, open_count(s.c4))
			assert.is_true(s.client:busy())
			s.c4.advance(799)
			assert.equal(2, #s.c4.transfers)
			s.c4.advance(1)
			answer(s.c4, 200, value_body(30, 112))
			assert.is_true(results[1].ok)
		end)

		it("gives way to a newer set of the same key before writing", function()
			local s = setup()
			local results = {}
			set_volume(s, 30, nil, function(r) results.first = r end)
			set_volume(s, 40, nil, function(r) results.second = r end)
			answer(s.c4, 200, value_body(20, 111))
			assert.equal("superseded", results.first.kind)
			assert.equal("read", results.first.stage)
			answer(s.c4, 200, value_body(20, 111)) -- the newer set's own read
			local put = answer(s.c4, 200, OK)
			assert.equal(40, json.decode(put.data).VALUE)
			answer(s.c4, 200, value_body(40, 112))
			assert.is_true(results.second.ok)
			for _, t in ipairs(s.c4.transfers) do
				if t.method == "PUT" then
					assert.equal(40, json.decode(t.data).VALUE)
				end
			end
		end)

		it("skips the read-back once a newer set of the same key waits", function()
			local s = setup()
			local results = {}
			set_volume(s, 30, nil, function(r) results.first = r end)
			answer(s.c4, 200, value_body(20, 111))
			set_volume(s, 40, nil, function(r) results.second = r end)
			answer(s.c4, 200, OK)
			assert.equal("superseded", results.first.kind)
			assert.equal("verify", results.first.stage)
			assert.is_true(results.first.put.ok)
			assert.equal("GET", s.c4.open_transfers()[1].method)
		end)

		it("without expect, takes the write's own answer", function()
			local s = setup()
			local results, done = recorder()
			s.client:set(function(h) return proto.set_input("hdmi2", h) end, proto.current_input(), {}, done)
			answer(s.c4, 200, value_body("HDMI-1", 5))
			local put = answer(s.c4, 200, OK)
			assert.same({ REQUEST = "MODIFY", VALUE = "hdmi2", HASHVAL = 5 }, json.decode(put.data))
			assert.is_true(results[1].ok)
			assert.equal("put", results[1].stage)
			assert.equal(2, #s.c4.transfers)
		end)

		it("ends a builder that raises as refused, after the read", function()
			local s = setup()
			local results, done = recorder()
			s.client:set(function(h) if h then error("bad value") end return { key = "x" } end, proto.volume(),
				{ expect = function() return false end }, done)
			answer(s.c4, 200, value_body(20, 1))
			assert.equal("refused", results[1].kind)
			assert.equal(1, #s.c4.transfers)
		end)
	end)

	describe("the lost token", function()
		it("calls on_auth_lost once while the same token keeps being refused", function()
			local s = setup()
			local calls = 0
			s.client.on_auth_lost(function() calls = calls + 1 end)
			assert.is_true(s.client:paired())
			for _ = 1, 3 do
				s.client:request(proto.volume(), function() end)
				answer(s.c4, 403, REQUIRES_PAIRING)
			end
			assert.equal(1, calls)
			assert.is_false(s.client:paired())
			assert.is_true(s.client:auth_lost())
			assert.is_true(s.log.has("warn", "pair again"))
		end)

		it("arms again for a new token", function()
			local s = setup()
			local calls = 0
			s.client:on_auth_lost(function() calls = calls + 1 end)
			s.client:request(proto.volume(), function() end)
			answer(s.c4, 403, REQUIRES_PAIRING)
			s.env.token = "Zx-TEST-TOKEN-NOT-REAL-2"
			assert.is_true(s.client:paired())
			s.client:request(proto.volume(), function() end)
			answer(s.c4, 403, REQUIRES_PAIRING)
			assert.equal(2, calls)
		end)

		it("ignores REQUIRES_PAIRING on a request that carried no token", function()
			local s = setup()
			local calls = 0
			s.client.on_auth_lost(function() calls = calls + 1 end)
			s.client:request(proto.power_mode(), function() end)
			answer(s.c4, 403, REQUIRES_PAIRING)
			assert.equal(0, calls)
			assert.is_true(s.client:paired())
		end)

		it("clears the refusal when the same token is answered again", function()
			local s = setup()
			s.client:request(proto.volume(), function() end)
			answer(s.c4, 403, REQUIRES_PAIRING)
			s.client:request(proto.volume(), function() end)
			answer(s.c4, 200, value_body(20, 1))
			assert.is_true(s.client:paired())
			assert.is_false(s.client:auth_lost())
		end)
	end)

	describe("done exactly once, never re-entrant", function()
		it("never calls done inside request, set, keys or cancel_all", function()
			local s = setup()
			local inside = false
			local results = {}
			local function done(r)
				assert.is_false(inside)
				table.insert(results, r)
			end
			local function call(fn)
				inside = true
				fn()
				inside = false
			end
			call(function() s.client:request(proto.power_mode(), done) end)
			call(function() s.client:set(function(h) return proto.set_volume(1, h) end, proto.volume(), {}, done) end)
			call(function() s.client:set(function(h) return proto.set_volume(2, h) end, proto.volume(), {}, done) end)
			call(function() s.client:keys({ { codeset = 4, code = 17 } }, done) end)
			s.env.host = nil
			call(function() s.client:request(proto.volume(), done) end)
			call(function() s.client:cancel_all() end)
			assert.equal(0, #results)
			s.c4.advance(1)
			assert.equal(5, #results)
		end)

		it("defers an OnDone that Director delivers inside Get", function()
			local c4ref
			local s
			s = setup({
				url_factory = function()
					local t = c4ref:url()
					local get = t.Get
					function t:Get(url, headers)
						get(self, url, headers)
						self:respond(200, value_body(1))
						return self
					end
					return t
				end,
			})
			c4ref = s.c4
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			assert.equal(0, #results)
			s.c4.advance(1)
			assert.equal(1, #results)
			assert.is_true(results[1].ok)
		end)

		it("calls done once when a late OnDone follows a timeout", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			local t = s.c4.transfers[1]
			s.c4.advance(5000)
			t:done(0)
			t:fail(7, "late")
			assert.equal(1, #results)
		end)
	end)

	describe("cancel_all and stop", function()
		it("cancel_all ends every request once, cancels the transfer and leaves the client usable", function()
			local s = setup()
			local results, done = recorder()
			s.client:request(proto.power_mode(), done)
			s.client:request(proto.volume(), done)
			s.client:keys({ "VOL_UP" }, done)
			local t = s.c4.transfers[1]
			s.client:cancel_all()
			assert.is_true(t.cancelled)
			assert.is_false(s.client:busy())
			s.c4.advance(1)
			assert.equal(3, #results)
			for _, r in ipairs(results) do
				assert.equal("cancelled", r.kind)
			end
			assert.equal(1, #s.c4.transfers)
			t:respond(200, value_body(1)) -- late: ignored
			assert.equal(3, #results)
			s.client:request(proto.power_mode(), done)
			answer(s.c4, 200, value_body(1))
			assert.equal(4, #results)
			assert.is_true(results[4].ok)
		end)

		it("cancel_all stops a set in its settle pause", function()
			local s = setup()
			local results, done = recorder()
			s.client:set(function(h) return proto.set_volume(30, h) end, proto.volume(),
				{ expect = function(v) return v == 30 end, settle_ms = 500 }, done)
			answer(s.c4, 200, value_body(20, 1))
			answer(s.c4, 200, OK)
			s.client:cancel_all()
			s.c4.advance(1000)
			assert.equal(1, #results)
			assert.equal("cancelled", results[1].kind)
			assert.equal(2, #s.c4.transfers)
		end)

		it("stop cancels transfers and timers and calls nothing back afterwards", function()
			local s = setup()
			local results, done = recorder()
			local events = 0
			s.client.on_reachability(function() events = events + 1 end)
			s.client.on_auth_lost(function() events = events + 1 end)
			s.client:request(proto.volume(), done)
			s.client:request(proto.set_volume(10), done)
			s.client:request(proto.set_volume(20), done) -- supersedes: a deferred done is pending
			s.client:keys({ { codeset = 4, code = 17 } }, done) -- refused: another pending
			local t = s.c4.transfers[1]
			s.client:stop()
			assert.is_true(t.cancelled)
			assert.same({}, s.c4.active_timers())
			s.c4.advance(60000)
			t.cancelled = false
			t:respond(403, REQUIRES_PAIRING)
			assert.equal(0, #results)
			assert.equal(0, events)
			assert.is_false(s.client:request(proto.power_mode(), done))
			assert.is_false(s.client:keys({ "VOL_UP" }, done))
			s.c4.advance(60000)
			assert.equal(0, #results)
			assert.equal(1, #s.c4.transfers)
			assert.is_false(s.client:busy())
		end)
	end)
end)
