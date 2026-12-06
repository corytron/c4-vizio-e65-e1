-- vz/address.lua: the TV Address property and the glue over vz.discovery and
-- vz.identity (docs/v1-design.md D2, D3, §3's address rows, §4's Find TV and
-- Use This Address; docs/edge-cases-tv.md §1; docs/edge-cases-control4.md
-- §3): adoption, following, the dealer's typed address (pending, typed wins),
-- the clear that stops everything, the switch, identity before the token
-- (current() only for a verified address while a token is held), the claims
-- of other devices, the cadences, and the clicks. Runs on
-- tests/helpers/fake_c4.lua (Properties, UpdateProperty, timers, the clock)
-- with the real vz.store and vz.identity and a stub discovery whose answers
-- the spec gives; placeholders only.
local fake = require("helpers.fake_c4")
local store_mod = require("vz.store")
local address_mod = require("vz.address")
local discovery_mod = require("vz.discovery")

local TOKEN = "Zx-TEST-TOKEN-NOT-REAL"
local TV_A = { ip = "10.0.2.160", port = 7345, serial = "VIZTEST0000000A",
	diid = "00000000-0000-4000-8000-0000000000b1", model = "E65-E1", cast_name = "Room A TV",
	firmware = "11.0.0-test", how = "mdns", mac_eth = "00:00:5E:00:53:B1", mac_wifi = "00:00:5E:00:53:B2" }
local TV_B = { ip = "10.0.2.161", port = 7345, serial = "VIZTEST0000000B",
	diid = "00000000-0000-4000-8000-0000000000b2", model = "M55-E0", cast_name = "Room B TV",
	firmware = "11.0.0-test", how = "mdns" }

local function copy(t, changes)
	local out = {}
	for k, v in pairs(t) do
		out[k] = v
	end
	for k, v in pairs(changes or {}) do
		out[k] = v
	end
	return out
end

local function quiet_log()
	local log = { lines = {} }
	for _, level in ipairs({ "debug", "info", "warn", "error" }) do
		log[level] = function(fmt, ...)
			local ok, msg = pcall(string.format, fmt, ...)
			log.lines[#log.lines + 1] = level .. ": " .. (ok and msg or tostring(fmt))
		end
	end
	return log
end

-- A discovery whose answers the spec gives: each call is recorded with its
-- done; answer(list, ...) calls the oldest one still open.
local function stub_discovery()
	local d = { checks = {}, alls = {}, paireds = {}, subnets = {}, stopped = false }
	function d:check(ip, ports, done) self.checks[#self.checks + 1] = { ip = ip, ports = ports, done = done } end
	function d:find_all(done, want) self.alls[#self.alls + 1] = { done = done, want = want } end
	function d:find_paired(want, last, done)
		self.paireds[#self.paireds + 1] = { want = want, last = last, done = done }
	end
	function d:find_subnet(done, around) self.subnets[#self.subnets + 1] = { done = done, around = around } end
	function d:received(binding) return binding == 6008 end
	function d:status_changed(binding) return binding == 6008 end
	function d:stop() self.stopped = true end
	return d
end

local function answer(list, ...)
	for _, call in ipairs(list) do
		if not call.answered then
			call.answered = true
			call.done(...)
			return call
		end
	end
	error("no open call to answer")
end

local function open_calls(list)
	local n = 0
	for _, call in ipairs(list) do
		if not call.answered then
			n = n + 1
		end
	end
	return n
end

-- A fresh controller, store and address. opts: props (Properties), identity
-- (a stored record), token (true: a token for that identity), record (the
-- address record), siblings (fn), quiet (fn), start (false: not started).
local function setup(opts)
	opts = opts or {}
	local c4, env = fake.install_c4(opts.props or {})
	local log = quiet_log()
	local st = store_mod.new({ log = log })
	st:load()
	if opts.identity then
		st:set_identity(opts.identity)
	end
	if opts.token then
		st:set_token(TOKEN, opts.identity, 1764892800, "Control4")
	end
	if opts.record then
		st:set_address(opts.record)
	end
	local t = { c4 = c4, env = env, store = st, d = stub_discovery(), said = {}, moved = {}, sent = {}, changes = 0,
		log = log }
	t.ad = address_mod.new({
		store = st,
		discovery = t.d,
		log = log,
		last_action = function(text) t.said[#t.said + 1] = text end,
		on_change = function() t.changes = t.changes + 1 end,
		on_address_changed = function(new, old, how) t.moved[#t.moved + 1] = { new = new, old = old, how = how } end,
		siblings = opts.siblings or function() return {} end,
		my_id = function() return 9020 end,
		send = function(id, command, params) t.sent[#t.sent + 1] = { id = id, command = command, params = params } end,
		quiet = opts.quiet,
	})
	if opts.start ~= false then
		t.ad:start("DIT_STARTUP")
	end
	return t
end

local function said(t, pattern)
	for _, text in ipairs(t.said) do
		if text:find(pattern, 1, true) then
			return true
		end
	end
	return false
end

local function updates(t, name)
	local out = {}
	for _, call in ipairs(t.c4.calls) do
		if call.name == "UpdateProperty" and call.args[1] == name then
			out[#out + 1] = call.args[2]
		end
	end
	return out
end

describe("vz.address", function()
	describe("helpers", function()
		it("takes IPv4 addresses and host names, nothing that could move a request", function()
			assert.equal("10.0.2.160", address_mod.valid_host("10.0.2.160"))
			assert.equal("tv.example.test", address_mod.valid_host("tv.example.test"))
			for _, bad in ipairs({ "", "10.0.2.999", "http://10.0.2.160", "a@b", "10.0.2.160/x", "a..b", "a b" }) do
				assert.is_nil(address_mod.valid_host(bad), bad)
			end
		end)

		it("shows the model and the serial's last four, and the MACs", function()
			assert.equal("E65-E1 \226\128\166000A", address_mod.identity_text(TV_A))
			assert.equal(address_mod.UNKNOWN, address_mod.identity_text(nil))
			assert.equal("wired 00:00:5E:00:53:B1, Wi-Fi 00:00:5E:00:53:B2", address_mod.macs_text(TV_A))
			assert.equal(address_mod.UNKNOWN, address_mod.macs_text({ serial = "VIZTEST0000000A" }))
		end)
	end)

	describe("before start (#17)", function()
		it("answers starting, not no address, until start has read TV Address", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.143" }, start = false })
			assert.are.same({ nil, "starting" }, { t.ad:current() })
			t.ad:start("DIT_STARTUP")
			local _, why = t.ad:current()
			assert.are_not.equal("starting", why)
			assert.are_not.equal("no address", why)
		end)
	end)

	describe("an empty address (first add)", function()
		it("searches 5 s after start and adopts the one VIZIO TV (ET A1)", function()
			local t = setup()
			assert.equal(0, #t.d.alls)
			t.c4.advance(discovery_mod.ladder_ms(1))
			assert.equal(1, #t.d.alls)
			answer(t.d.alls, { TV_A }, { unresolved = {} })
			assert.equal("10.0.2.160", t.env.Properties["TV Address"])
			assert.equal("mDNS", t.env.Properties["Found By"])
			assert.equal("E65-E1 \226\128\166000A", t.env.Properties["TV Identity"])
			assert.equal("wired 00:00:5E:00:53:B1, Wi-Fi 00:00:5E:00:53:B2", t.env.Properties["MAC Addresses"])
			assert.equal("VIZTEST0000000A", t.store:identity().serial)
			assert.is_true(said(t, "Found Room A TV (E65-E1, serial \226\128\166000A) at 10.0.2.160:7345"))
			assert.is_true(said(t, "Pair TV"))
			assert.same({ new = "10.0.2.160", old = "", how = "adopted" }, t.moved[1])
			local host, port = t.ad:current()
			assert.equal("10.0.2.160", host)
			assert.equal(7345, port)
			assert.is_true(t.ad:verified())
			-- Adopted: the ladder stops.
			t.c4.advance(3600000)
			assert.equal(1, #t.d.alls)
		end)

		it("offers two TVs and adopts neither; the ladder goes on (ET A2, A3)", function()
			local t = setup()
			t.c4.advance(5000)
			answer(t.d.alls, { TV_A, TV_B }, { unresolved = {} })
			assert.equal("", t.env.Properties["TV Address"] or "")
			assert.is_true(said(t, "Found 2 VIZIO TVs"))
			local offers = t.ad:offers()
			assert.equal(2, #offers)
			assert.equal("10.0.2.160", offers[1].ip)
			assert.truthy(offers[1].text:find("Room A TV", 1, true))
			assert.is_nil(t.ad:current())
			t.c4.advance(discovery_mod.ladder_ms(2))
			assert.equal(2, #t.d.alls)
		end)

		it("says nothing answers yet when the search finds no TV", function()
			local t = setup()
			t.c4.advance(5000)
			answer(t.d.alls, {}, { unresolved = {} })
			assert.is_true(said(t, "No VIZIO TV answers yet"))
			assert.equal("Looking for the TV", t.ad:info().text)
		end)

		it("never searches once the dealer cleared it (ET A14)", function()
			local t = setup({ record = { ever = true, known = "" } })
			t.c4.advance(3600000)
			assert.equal(0, #t.d.alls)
			assert.is_true(t.ad:info().stopped)
			assert.equal("No address: run Find TV", t.ad:info().text)
		end)

		it("never searches with Find And Follow Address Off", function()
			local t = setup({ props = { ["Find And Follow Address"] = "Off" } })
			t.c4.advance(3600000)
			assert.equal(0, #t.d.alls)
		end)

		it("adopts only the stored serial when the identity is known (a lost address)", function()
			local t = setup({ identity = TV_A })
			t.c4.advance(5000)
			answer(t.d.alls, { TV_B }, { unresolved = {} })
			assert.equal("", t.env.Properties["TV Address"] or "")
			t.c4.advance(discovery_mod.ladder_ms(2))
			answer(t.d.alls, { TV_B, TV_A }, { unresolved = {} })
			assert.equal("10.0.2.160", t.env.Properties["TV Address"])
		end)
	end)

	describe("other devices of this driver", function()
		it("asks every sibling for its claim at start, and answers an ask", function()
			local t = setup({ siblings = function() return { 9030 } end })
			assert.equal(1, #t.sent)
			assert.equal(9030, t.sent[1].id)
			assert.equal(address_mod.SIBLING_COMMAND, t.sent[1].command)
			assert.equal("9020", t.sent[1].params.FROM)
			assert.equal("1", t.sent[1].params.ASK)
			assert.is_true(t.ad:sibling({ FROM = "9030", SERIAL = "VIZTEST0000000B", ADDRESS = "10.0.2.161", ASK = "1" }))
			assert.equal(2, #t.sent)
			assert.equal(9030, t.sent[2].id)
			assert.equal("0", t.sent[2].params.ASK)
			assert.is_false(t.ad:sibling({ SERIAL = "x" }))
		end)

		it("offers while a sibling's claim is unknown, then adopts the unclaimed TV (D3, ET A10)", function()
			local t = setup({ siblings = function() return { 9030 } end })
			t.c4.advance(5000)
			answer(t.d.alls, { TV_A }, { unresolved = {} })
			assert.equal("", t.env.Properties["TV Address"] or "")
			assert.is_true(said(t, "have not said"))
			t.ad:sibling({ FROM = "9030", SERIAL = "VIZTEST0000000B", ADDRESS = "10.0.2.161", ASK = "0" })
			t.c4.advance(discovery_mod.ladder_ms(2))
			answer(t.d.alls, { TV_A, TV_B }, { unresolved = {} })
			assert.equal("10.0.2.160", t.env.Properties["TV Address"])
			-- The new claim goes to the sibling.
			local last = t.sent[#t.sent]
			assert.equal("VIZTEST0000000A", last.params.SERIAL)
			assert.equal("10.0.2.160", last.params.ADDRESS)
		end)

		it("reads the siblings from C4:GetDevices by default, unknown when this device is missing", function()
			local c4 = fake.install_c4()
			local st = store_mod.new({ log = quiet_log() })
			st:load()
			local ad = address_mod.new({ store = st, discovery = stub_discovery(), log = quiet_log(),
				my_id = function() return c4.device_id end })
			fake.project.devices[c4.device_id].c4i = address_mod.DRIVER_FILE
			assert.same({}, ad:_sibling_ids())
			fake.project.devices[9030] = { name = "Room B TV", room_id = 7, c4i = address_mod.DRIVER_FILE }
			assert.same({ 9030 }, ad:_sibling_ids())
			fake.project.devices[c4.device_id].c4i = "other.c4z"
			assert.is_nil(ad:_sibling_ids())
		end)
	end)

	describe("a bound address", function()
		it("hands nothing keyed out before its identity answers, then the verified address (T96)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			assert.equal(1, #t.d.checks)
			assert.equal("10.0.2.160", t.d.checks[1].ip)
			assert.is_nil(t.ad:current())
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			local host, port = t.ad:current()
			assert.equal("10.0.2.160", host)
			assert.equal(7345, port)
			assert.equal("10.0.2.160", t.ad:host())
			assert.equal(7345, t.ad:port())
			assert.equal("TV at 10.0.2.160", t.ad:info().text)
		end)

		it("gives the address for pairing and unkeyed reads while no token is held", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A,
				record = { ever = true, known = "10.0.2.160" } })
			assert.equal("10.0.2.160", (t.ad:current()))
			answer(t.d.checks, copy(TV_B, { ip = "10.0.2.160" }))
			assert.is_nil(t.ad:current()) -- another TV answers there: nothing goes
		end)

		it("holds when another TV answers there, and searches once for its own (ET A7)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_B, { ip = "10.0.2.160" }))
			assert.is_nil(t.ad:current())
			assert.is_true(said(t, "10.0.2.160 answers as Room B TV"))
			assert.equal(1, #t.d.paireds)
			answer(t.d.paireds, nil, "not_found", {})
			t.c4.advance(address_mod.RECHECK_MS)
			assert.equal(2, #t.d.checks)
			answer(t.d.checks, copy(TV_B, { ip = "10.0.2.160" }))
			assert.equal(1, #t.d.paireds) -- one search per held episode
		end)

		it("follows the TV to its new address after silence (ET A4)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160", found_by = "mDNS" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			assert.is_true(t.ad:verified())
			t.ad:reachability(false, "timeout")
			assert.is_false(t.ad:verified())
			assert.is_nil(t.ad:current())
			t.c4.advance(1)
			assert.equal(2, #t.d.checks)
			answer(t.d.checks, nil, "no answer", "unreachable")
			t.c4.advance(1)
			assert.equal(1, #t.d.paireds)
			assert.equal("10.0.2.160", t.d.paireds[1].last)
			answer(t.d.paireds, copy(TV_A, { ip = "10.0.2.161" }), "mdns", {})
			assert.equal("10.0.2.161", t.env.Properties["TV Address"])
			assert.equal("followed from 10.0.2.160", t.env.Properties["Found By"])
			assert.is_true(said(t, "Same TV (serial \226\128\166000A) now at 10.0.2.161; was 10.0.2.160"))
			assert.same({ new = "10.0.2.161", old = "10.0.2.160", how = "followed" }, t.moved[1])
			assert.equal(1, #t.store:address().follows)
			assert.equal("10.0.2.161", (t.ad:current()))
			-- The driver's own write coming back is not the dealer's.
			assert.is_true(t.ad:property_changed("TV Address", "10.0.2.161"))
			assert.is_nil(t.store:address().pending)
			assert.is_true(t.ad:verified())
		end)

		it("searches on the ladder while silent and re-checks every minute", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, nil, "no answer", "unreachable")
			t.c4.advance(1)
			answer(t.d.paireds, nil, "not_found", {})
			t.c4.advance(address_mod.RECHECK_MS)
			assert.equal(2, #t.d.checks)
			assert.equal(2, #t.d.paireds) -- the second search, 60 s after the first
		end)

		it("does not search while silence is expected (quiet)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" }, quiet = function() return true end })
			answer(t.d.checks, nil, "no answer", "unreachable")
			t.c4.advance(600000)
			assert.equal(0, #t.d.paireds)
			assert.is_true(#t.d.checks > 1)
		end)

		it("never follows past the caps; offers instead (ET A18)", function()
			local now_s = math.floor(fake.install_c4().now_ms / 1000)
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160", follows = { now_s - 300, now_s - 200, now_s - 100 } } })
			answer(t.d.checks, nil, "no answer", "unreachable")
			t.c4.advance(1)
			answer(t.d.paireds, copy(TV_A, { ip = "10.0.2.161" }), "mdns", {})
			assert.equal("10.0.2.160", t.env.Properties["TV Address"])
			assert.is_true(said(t, "keeps changing"))
		end)

		it("never follows a host name (ET A15)", function()
			local t = setup({ props = { ["TV Address"] = "tv.example.test" }, identity = TV_A, token = true,
				record = { ever = true, known = "tv.example.test" } })
			answer(t.d.checks, nil, "no answer", "unreachable")
			t.c4.advance(600000)
			assert.equal(0, #t.d.paireds)
		end)

		it("stores a new port when the TV answers on another one (ET A11)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = copy(TV_A, { port = 9000 }),
				token = true, record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			assert.equal(7345, t.store:identity().port)
			assert.is_true(said(t, "API port is now 7345"))
			local _, port = t.ad:current()
			assert.equal(7345, port)
		end)

		it("learns the TV a typed address answers as when none is stored (EC N1)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			assert.equal("VIZTEST0000000A", t.store:identity().serial)
			assert.is_true(t.ad:verified())
			assert.is_true(said(t, "10.0.2.160 answers as Room A TV"))
		end)
	end)

	describe("the dealer's edits", function()
		it("keeps a typed address pending until the TV answers there (ET A13)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			t.env.Properties["TV Address"] = "10.0.2.161"
			assert.is_true(t.ad:property_changed("TV_Address", "10.0.2.161"))
			assert.equal("10.0.2.161", t.store:address().pending)
			assert.equal("typed", t.env.Properties["Found By"])
			assert.same({ new = "10.0.2.161", old = "10.0.2.160", how = "typed" }, t.moved[1])
			assert.is_nil(t.ad:current())
			assert.equal("10.0.2.161", t.d.checks[2].ip)
			-- Silent while pending: never a follow or a search.
			answer(t.d.checks, nil, "no answer", "unreachable")
			t.c4.advance(600000)
			assert.equal(0, #t.d.paireds)
			assert.equal("10.0.2.161", t.env.Properties["TV Address"])
			-- The TV answers there: confirmed.
			answer(t.d.checks, copy(TV_A, { ip = "10.0.2.161", how = "address" }))
			assert.is_nil(t.store:address().pending)
			assert.equal("10.0.2.161", (t.ad:current()))
			assert.is_true(said(t, "answers at the typed address 10.0.2.161"))
		end)

		it("holds a typed address that answers as another TV and offers it", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			t.ad:property_changed("TV Address", "10.0.2.161")
			answer(t.d.checks, copy(TV_B, { how = "address" }))
			assert.is_nil(t.ad:current())
			assert.equal("10.0.2.161", t.store:address().pending)
			assert.equal("10.0.2.161", t.ad:offers()[1].ip)
			assert.equal(0, #t.d.paireds)
		end)

		it("stops everything when the dealer clears the address (ET A14)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			t.ad:property_changed("TV Address", "")
			assert.is_nil(t.ad:current())
			assert.is_true(t.store:address().ever)
			assert.is_true(said(t, "TV Address cleared"))
			t.c4.advance(3600000)
			assert.equal(0, #t.d.alls)
			assert.equal(1, #t.d.checks)
			assert.equal("VIZTEST0000000A", t.store:identity().serial) -- identity and token kept
			assert.is_true(t.store:paired())
		end)

		it("takes an edit made while the driver was not running for the dealer's", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.161" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160", written = "10.0.2.160" } })
			assert.equal("10.0.2.161", t.store:address().pending)
			assert.equal("10.0.2.161", t.d.checks[1].ip)
		end)

		it("ignores a search the dealer's edit overtook", function()
			local t = setup({ identity = TV_A })
			t.c4.advance(5000)
			assert.equal(1, #t.d.alls)
			t.env.Properties["TV Address"] = "10.0.2.161"
			t.ad:property_changed("TV Address", "10.0.2.161")
			answer(t.d.alls, { TV_A }, { unresolved = {} })
			assert.equal("10.0.2.161", t.env.Properties["TV Address"])
			assert.equal("10.0.2.161", t.store:address().pending)
			t.c4.advance(3600000)
			assert.equal(1, #t.d.alls)
		end)

		it("refuses a value that is no address and sends nothing", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			t.ad:property_changed("TV Address", "http://10.0.2.161")
			assert.is_nil(t.ad:current())
			assert.equal(1, #t.d.checks)
			assert.is_true(said(t, "is not an address"))
		end)

		it("stops searching when Find And Follow Address goes Off, and resumes On", function()
			local t = setup()
			t.env.Properties["Find And Follow Address"] = "Off"
			assert.is_true(t.ad:property_changed("Find And Follow Address", "Off"))
			t.c4.advance(3600000)
			assert.equal(0, #t.d.alls)
			t.env.Properties["Find And Follow Address"] = "On"
			t.ad:property_changed("Find And Follow Address", "On")
			t.c4.advance(5000)
			assert.equal(1, #t.d.alls)
		end)

		it("leaves other properties alone", function()
			local t = setup()
			assert.is_false(t.ad:property_changed("Debug Mode", "On"))
		end)
	end)

	describe("the clicks", function()
		it("Find TV: mDNS, then the network search when mDNS finds none", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			local got
			assert.is_true(t.ad:find(function(offers, text) got = { offers = offers, text = text } end))
			answer(t.d.alls, {}, { unresolved = {} })
			assert.equal(1, #t.d.subnets)
			assert.equal("10.0.2.160", t.d.subnets[1].around)
			answer(t.d.subnets, { copy(TV_A, { how = "sweep" }), copy(TV_B, { how = "sweep" }) }, { text = "searched" })
			assert.equal(2, #got.offers)
			assert.truthy(got.text:find("Use This Address", 1, true))
			assert.truthy(got.offers[1].text:find("this device's", 1, true))
			assert.equal("10.0.2.160", t.env.Properties["TV Address"])
		end)

		it("Find TV skips the network search when mDNS finds the TV", function()
			local t = setup()
			t.ad:find()
			answer(t.d.alls, { TV_A }, { unresolved = {} })
			assert.equal(0, #t.d.subnets)
			assert.equal("10.0.2.160", t.env.Properties["TV Address"]) -- adoption rules apply to a click too
		end)

		it("Find TV only lists once the address was cleared", function()
			local t = setup({ record = { ever = true, known = "" } })
			local got
			t.ad:find(function(offers) got = offers end)
			answer(t.d.alls, { TV_A }, { unresolved = {} })
			assert.equal(1, #got)
			assert.equal("", t.env.Properties["TV Address"] or "")
		end)

		it("Use This Address switches to another TV, whose pairing is then needed", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			t.ad:find()
			answer(t.d.alls, { TV_A, TV_B }, { unresolved = {} })
			local result
			assert.is_true(t.ad:use("10.0.2.161", function(ok, text) result = { ok = ok, text = text } end))
			answer(t.d.checks, copy(TV_B, { how = "address" }))
			assert.is_true(result.ok)
			assert.equal("10.0.2.161", t.env.Properties["TV Address"])
			assert.equal("VIZTEST0000000B", t.store:identity().serial)
			assert.equal("chosen in Find TV (mDNS)", t.env.Properties["Found By"])
			assert.is_nil(t.store:token()) -- the token belongs to the other TV
			assert.truthy(result.text:find("Pair TV", 1, true))
			assert.equal("10.0.2.161", (t.ad:current())) -- unpaired: the address serves pairing
			assert.same({ new = "10.0.2.161", old = "10.0.2.160", how = "chosen" }, t.moved[1])
		end)

		it("Use This Address refuses a TV another device holds", function()
			local t = setup({ siblings = function() return { 9030 } end })
			t.ad:sibling({ FROM = "9030", SERIAL = "VIZTEST0000000B", ADDRESS = "10.0.2.161", ASK = "0" })
			t.ad:find()
			answer(t.d.alls, { TV_A, TV_B }, { unresolved = {} })
			local result
			assert.is_false(t.ad:use("10.0.2.161", function(ok, text) result = { ok = ok, text = text } end))
			t.c4.advance(1)
			assert.is_false(result.ok)
			assert.truthy(result.text:find("device 9030", 1, true))
		end)

		it("Use This Address keeps a silent address as typed, pending", function()
			local t = setup({ identity = TV_A, record = { ever = true, known = "" } })
			local result
			t.ad:use("10.0.2.161", function(ok, text) result = { ok = ok, text = text } end)
			answer(t.d.checks, nil, "no answer", "unreachable")
			assert.is_true(result.ok)
			assert.equal("10.0.2.161", t.env.Properties["TV Address"])
			assert.equal("10.0.2.161", t.store:address().pending)
		end)

		it("Use This Address refuses what is no TV, and what is no address", function()
			local t = setup()
			local result
			t.ad:use("10.0.2.161", function(ok, text) result = { ok = ok, text = text } end)
			answer(t.d.checks, nil, "HTTP 404", "not_tv")
			assert.is_false(result.ok)
			assert.equal("", t.env.Properties["TV Address"] or "")
			assert.is_false(t.ad:use("not an address!"))
		end)
	end)

	describe("what the other modules ask", function()
		it("pair_target: the stored TV, another TV, silence, no address", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			local got
			t.ad:pair_target(function(...) got = { ... } end)
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			assert.equal("10.0.2.160", got[1])
			assert.equal(7345, got[2])
			assert.equal("VIZTEST0000000A", got[3].serial)
			t.ad:pair_target(function(...) got = { ... } end)
			answer(t.d.checks, copy(TV_B, { ip = "10.0.2.160", how = "address" }))
			assert.is_nil(got[1])
			assert.truthy(got[4]:find("Use This Address 10.0.2.160", 1, true))
			t.ad:pair_target(function(...) got = { ... } end)
			answer(t.d.checks, nil, "no answer", "unreachable")
			assert.truthy(got[4]:find("switch it on", 1, true))
			local empty = setup()
			empty.ad:pair_target(function(...) got = { ... } end)
			empty.c4.advance(1)
			assert.truthy(got[4]:find("run Find TV", 1, true))
		end)

		it("pair_target joins the check in flight and answers after the decision", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, record = { ever = true, known = "10.0.2.160" } })
			local got
			t.ad:pair_target(function(...) got = { ... } end)
			assert.equal(1, #t.d.checks)
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			assert.equal("10.0.2.160", got[1])
			assert.equal("VIZTEST0000000A", t.store:identity().serial) -- learned first
		end)

		it("recheck: nothing keyed until the identity answers again (ET PR11)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			local same
			t.ad:recheck(function(s) same = s end)
			assert.is_nil(t.ad:current())
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			assert.is_true(same)
			t.ad:recheck(function(s) same = s end)
			answer(t.d.checks, copy(TV_B, { ip = "10.0.2.160", how = "address" }))
			assert.is_false(same)
		end)

		it("search_now and verify_now: vz.power's hooks inside an ON (ET A5)", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, nil, "no answer", "unreachable")
			assert.is_true(t.ad:search_now("on"))
			assert.is_true(#t.d.paireds >= 1)
			assert.is_true(t.ad:verify_now())
			assert.equal(2, #t.d.checks)
		end)

		it("forwards the mDNS binding's callbacks to discovery", function()
			local t = setup()
			assert.is_true(t.ad:received(6008, 5353, "data", "10.0.2.160"))
			assert.is_true(t.ad:status_changed(6008, 5353, "ONLINE"))
			assert.is_false(t.ad:received(5001, 1, "x"))
		end)

		it("reports item, MACs and log-safe diagnostics", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			answer(t.d.checks, copy(TV_A, { how = "address", mac_eth = nil, mac_wifi = nil }))
			assert.equal("11.0.0-test", t.ad:item().firmware)
			assert.equal("00:00:5E:00:53:B1", t.ad:macs().mac_eth) -- kept from the store
			for _, line in ipairs(t.ad:diagnostics()) do
				assert.is_nil(line:find("VIZTEST0000000A", 1, true))
				assert.is_nil(line:find("00:00:5E", 1, true))
			end
		end)

		it("writes its rows only from start on, and only when they change", function()
			local t = setup({ start = false })
			assert.equal(0, #updates(t, "Found By"))
			t.ad:start("DIT_ADDING")
			assert.equal(1, #updates(t, "Found By"))
			assert.equal(1, #updates(t, "TV Identity"))
			t.ad:property_changed("Find And Follow Address", "On")
			assert.equal(1, #updates(t, "TV Identity"))
		end)

		it("stops: timers and discovery, and late answers change nothing", function()
			local t = setup({ props = { ["TV Address"] = "10.0.2.160" }, identity = TV_A, token = true,
				record = { ever = true, known = "10.0.2.160" } })
			t.ad:stop()
			assert.is_true(t.d.stopped)
			answer(t.d.checks, copy(TV_A, { how = "address" }))
			assert.is_false(t.ad:verified())
			t.c4.advance(3600000)
			assert.equal(1, #t.d.checks)
			assert.equal(0, open_calls(t.d.alls))
		end)
	end)
end)
