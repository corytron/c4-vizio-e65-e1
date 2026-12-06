-- vz/identity.lua (#2, docs/smartcast-client-design.md §2.3;
-- docs/edge-cases-tv.md §1, cited ET; docs/edge-cases-control4.md §3, cited
-- EC): the identity record and its normalisers, the ports tried, the
-- unauthenticated identity check over C4:url (on the fake runtime,
-- tests/helpers/fake_c4.lua, with a stub vz.proto that follows the
-- contract's §2.1, and once with the real one), the follow caps, and
-- identity.decide's table: every case of ET §1 that the decision covers.
-- Placeholders only (contract §1.9): TVs 10.0.2.160 and 10.0.2.161 (more
-- hosts of 10.0.2.x and 10.0.3.x for moves), serials VIZTEST0000000A and
-- VIZTEST0000000B, DIIDs 00000000-0000-4000-8000-0000000000B1 and B2, MACs
-- 00:00:5E:00:53:xx, cast names "Room A TV" and "Room B TV".

local fake = require("helpers.fake_c4")
local json = require("dkjson")
local identity = require("vz.identity")

local SERIAL_A, SERIAL_B = "VIZTEST0000000A", "VIZTEST0000000B"
local DIID_A, DIID_B = "00000000-0000-4000-8000-0000000000b1", "00000000-0000-4000-8000-0000000000b2"

local function contains_call(calls, name)
	for _, c in ipairs(calls) do
		if c == name then return true end
	end
	return false
end

local function copy(t, extra)
	local out = {}
	for k, v in pairs(t) do out[k] = v end
	for k, v in pairs(extra or {}) do out[k] = v end
	return out
end

local TV_A = { ip = "10.0.2.160", port = 7345, serial = SERIAL_A, diid = DIID_A, model = "E65-E1",
	cast_name = "Room A TV", mac_eth = "00:00:5E:00:53:B1", how = "mdns" }
local TV_B = { ip = "10.0.2.161", port = 7345, serial = SERIAL_B, diid = DIID_B, model = "E55-E2",
	cast_name = "Room B TV", how = "mdns" }
local STORED_A = assert(identity.record(TV_A))
local MOVED = "10.0.2.170"

-- A stub of vz.proto for the contract's calls (§2.1): enough to read a
-- deviceinfo answer. `calls` records what the check asked of it.
local function stub_proto(opts)
	opts = opts or {}
	local p = { calls = {} }
	function p.device_info()
		p.calls[#p.calls + 1] = "device_info"
		return { method = "GET", path = "/state/device/deviceinfo", auth = opts.auth or false }
	end
	function p.headers(desc, token)
		p.calls[#p.calls + 1] = "headers"
		local h = { ["Content-Type"] = "application/json" }
		if opts.leak then
			h.AUTH = "Zx-TEST-TOKEN-NOT-REAL"
		elseif desc.auth and token then
			h.AUTH = token
		end
		return h
	end
	function p.url(host, port, path)
		return "https://" .. host .. ":" .. port .. path
	end
	function p.classify(code, body)
		p.calls[#p.calls + 1] = "classify"
		if opts.classify_raises then error("classify broke") end
		local value = json.decode(body or "")
		local ok = code == 200 and type(value) == "table" and type(value.STATUS) == "table"
			and value.STATUS.RESULT == "SUCCESS"
		return { ok = ok, kind = ok and "ok" or (code == 404 and "not_found" or "bad_json"),
			items = ok and value.ITEMS or {} }
	end
	function p.parse_device_info(result)
		local v = result.items[1] and result.items[1].VALUE or {}
		return { serial = v.SERIAL, diid = v.DIID, model = v.MODEL, cast_name = v.CAST, firmware = v.FW, api_version = v.API }
	end
	return p
end

local function stub_body(extra)
	local v = { SERIAL = SERIAL_A, DIID = "00000000-0000-4000-8000-0000000000B1", MODEL = "E65-E1", CAST = "Room A TV",
		FW = "11.0.0-test", API = "2.3.0-test" }
	for k, val in pairs(extra or {}) do v[k] = val end
	return json.encode({ STATUS = { RESULT = "SUCCESS", DETAIL = "Success" }, ITEMS = { { VALUE = v } } })
end

describe("vz/identity.lua", function()
	describe("normalisers", function()
		it("keeps a serial as the TV writes it, trimmed, and refuses what cannot be one", function()
			assert.equal(SERIAL_A, identity.normalise_serial(" " .. SERIAL_A .. "\t"))
			assert.equal("viztest0000000a", identity.normalise_serial("viztest0000000a"), "the case is the TV's")
			for _, bad in ipairs({ "", "   ", "VIZ TEST", "VIZ\1TEST", string.rep("A", 65), 12345, false }) do
				assert.is_nil(identity.normalise_serial(bad), tostring(bad))
			end
		end)

		it("lower-cases a DIID, so mDNS and deviceinfo compare whatever their case", function()
			assert.equal(DIID_A, identity.normalise_diid("00000000-0000-4000-8000-0000000000B1"))
			assert.equal(DIID_A, identity.normalise_diid(" " .. DIID_A .. " "))
			assert.is_nil(identity.normalise_diid("not one"))
			assert.is_nil(identity.normalise_diid(nil))
		end)

		it("writes a MAC as C4:GetDeviceMAC does, from TXT's twelve digits or a separated form", function()
			assert.equal("00:00:5E:00:53:B1", identity.normalise_mac("00005e0053b1"))
			assert.equal("00:00:5E:00:53:B1", identity.normalise_mac("00:00:5e:00:53:b1"))
			assert.equal("00:00:5E:00:53:B1", identity.normalise_mac("00-00-5E-00-53-B1"))
			assert.equal("00:00:5E:00:53:B1", identity.normalise_mac("0000.5e00.53b1"))
			for _, bad in ipairs({ "000000000000", "ffffffffffff", "00005e0053b", "00005e0053b1ff", "zz005e0053b1",
				"00:00:5e:00:53", "", 5 }) do
				assert.is_nil(identity.normalise_mac(bad), tostring(bad))
			end
		end)

		it("takes a whole port 1 to 65535", function()
			assert.equal(7345, identity.valid_port(7345))
			assert.equal(7345, identity.valid_port("7345"))
			for _, bad in ipairs({ 0, 65536, 73.5, -1, "x", 0 / 0, math.huge }) do
				assert.is_nil(identity.valid_port(bad), tostring(bad))
			end
		end)

		it("cleans a peer's text: control characters out, cut before a UTF-8 character, nil when empty", function()
			assert.equal("Room A TV", identity.clean("  Room\1 A TV\n "))
			assert.is_nil(identity.clean("\1\2 "))
			assert.is_nil(identity.clean({}))
			local cut = identity.clean(string.rep("a", 9) .. "\195\169" .. "zzz", 10)
			assert.equal(string.rep("a", 9), cut, "the two-byte character is not split")
			assert.equal(64, #identity.clean(string.rep("x", 5000)))
		end)
	end)

	describe("the record", function()
		it("keeps the seven fields, normalised, and nothing else", function()
			local r = identity.record(copy(TV_A, { ip = "10.0.2.160", firmware = "11.0.0-test", mac_wifi = "00005e0053b2",
				diid = "00000000-0000-4000-8000-0000000000B1", token = "Zx-TEST-TOKEN-NOT-REAL" }))
			assert.same({ serial = SERIAL_A, diid = DIID_A, model = "E65-E1", port = 7345, mac_eth = "00:00:5E:00:53:B1",
				mac_wifi = "00:00:5E:00:53:B2", cast_name = "Room A TV" }, r)
			for _, field in ipairs(identity.FIELDS) do
				assert.is_not_nil(r[field], field)
			end
		end)

		it("is nil without a usable serial", function()
			local r, why = identity.record({ diid = DIID_A })
			assert.is_nil(r)
			assert.equal("no serial number", why)
			assert.is_nil(identity.record(nil))
		end)

		it("calls two TVs the same only when the serial and the DIID agree", function()
			assert.same({ true, "same" }, { identity.same(STORED_A, copy(TV_A, { diid = DIID_A:upper() })) })
			assert.same({ false, "other_serial" }, { identity.same(STORED_A, TV_B) })
			assert.same({ false, "other_diid" }, { identity.same(STORED_A, copy(TV_A, { diid = DIID_B })) })
			assert.same({ false, "other_diid" }, { identity.same(STORED_A, copy(TV_A, { diid = false })) })
			assert.same({ true, "same" }, { identity.same({ serial = SERIAL_A }, { serial = SERIAL_A }) },
				"both without a DIID")
			assert.same({ false, "no_identity" }, { identity.same(nil, TV_A) })
			assert.same({ false, "no_identity" }, { identity.same({ cast_name = "Room A TV" }, { cast_name = "Room A TV" }) },
				"a name is never identity")
		end)

		it("names a TV with its serial's tail only, never the whole serial or DIID", function()
			assert.equal("\226\128\166" .. "000A", identity.tail(SERIAL_A))
			assert.equal("none", identity.tail(nil))
			local label = identity.label(TV_A)
			assert.equal("Room A TV (E65-E1, serial \226\128\166000A)", label)
			assert.is_nil(label:find(SERIAL_A, 1, true))
			assert.equal("VIZIO TV", identity.label({}))
			assert.equal("a VIZIO TV", identity.label(nil))
		end)
	end)

	describe("the ports (never 9000 first)", function()
		local saved
		before_each(function() saved = identity.TRY_LEGACY_PORT end)
		after_each(function() identity.TRY_LEGACY_PORT = saved end)

		it("tries the announced port, the stored port, then 7345, each once", function()
			assert.same({ 7345 }, identity.ports(nil, nil))
			assert.same({ 7345 }, identity.ports(7345, 7345))
			assert.same({ 8443, 7345 }, identity.ports(8443, nil))
			assert.same({ 8443, 7444, 7345 }, identity.ports(8443, 7444))
			assert.same({ 7345 }, identity.ports("x", 0))
		end)

		it("puts 9000 last, and only when announced or stored (a pre-2018 set, ET A11)", function()
			assert.same({ 7345, 9000 }, identity.ports(9000, nil))
			assert.same({ 7345, 9000 }, identity.ports(nil, 9000))
			assert.same({ 7345, 9000 }, identity.ports(9000, 9000))
			assert.same({ 7345 }, identity.ports(nil, nil), "never unannounced while TRY_LEGACY_PORT is false")
			identity.TRY_LEGACY_PORT = true
			assert.same({ 7345, 9000 }, identity.ports(nil, nil))
			for _, list in ipairs({ identity.ports(9000, 7345), identity.ports(9000, 9000), identity.ports(nil, nil) }) do
				assert.equal(7345, list[1])
			end
		end)
	end)

	describe("the identity check over HTTPS", function()
		local c4

		before_each(function()
			c4 = fake.install_c4()
		end)

		local function run(ip, port, proto, ctx)
			local got = {}
			local check = identity.http_identify(copy({ proto = proto }, ctx))
			local handle = check(ip, port, function(...) got[#got + 1] = { ... } end)
			return got, handle
		end

		it("GETs deviceinfo at the address and port, without any key, verification off as contract §1.7 says", function()
			local proto = stub_proto()
			local got, handle = run("10.0.2.160", 7345, proto)
			local t = c4.last_transfer()
			assert.equal(t, handle)
			assert.equal("GET", t.method)
			assert.equal("https://10.0.2.160:7345/state/device/deviceinfo", t.url)
			assert.is_nil(t.headers.AUTH)
			assert.equal("application/json", t.headers["Content-Type"])
			assert.same({ fail_on_error = false, timeout = identity.TIMEOUT_S, connect_timeout = identity.CONNECT_TIMEOUT_S,
				ssl_verify_peer = false, ssl_verify_host = false }, t.options)
			assert.same({}, got, "nothing before the answer")
			t:respond(200, stub_body())
			assert.equal(1, #got)
			assert.same({ ip = "10.0.2.160", port = 7345, serial = SERIAL_A, diid = DIID_A, model = "E65-E1",
				cast_name = "Room A TV", firmware = "11.0.0-test", api_version = "2.3.0-test" }, got[1][1])
		end)

		it("never sends a key, even when the descriptor or the headers would carry one", function()
			for _, opts in ipairs({ { auth = true }, { leak = true } }) do
				run("10.0.2.160", 7345, stub_proto(opts))
				assert.is_nil(c4.last_transfer().headers.AUTH)
			end
		end)

		it("says unreachable when no HTTP answer came, and not_tv for an answer that is no TV's", function()
			local got = run("10.0.2.160", 7345, stub_proto())
			c4.last_transfer():fail(7, "Couldn't connect to server")
			assert.same({ nil, "no answer (7: Couldn't connect to server)", "unreachable" }, got[1])
			got = run("10.0.2.160", 7345, stub_proto())
			c4.last_transfer():respond(404, "<html>Not Found</html>")
			assert.same({ nil, "HTTP 404, not_found", "not_tv" }, got[1])
			got = run("10.0.2.160", 7345, stub_proto())
			c4.last_transfer():respond(200, stub_body({ SERIAL = "" }))
			assert.same({ nil, "no serial number in its deviceinfo", "not_tv" }, got[1])
		end)

		it("refuses a body over MAX_BODY before it is decoded", function()
			local proto = stub_proto()
			local got = run("10.0.2.160", 7345, proto)
			c4.last_transfer():respond(200, string.rep(" ", identity.MAX_BODY + 1))
			assert.is_nil(got[1][1])
			assert.equal("not_tv", got[1][3])
			assert.is_false(contains_call(proto.calls, "classify"))
		end)

		it("answers once and never raises when the proto raises", function()
			local got = run("10.0.2.160", 7345, stub_proto({ classify_raises = true }))
			c4.last_transfer():respond(200, stub_body())
			assert.equal(1, #got)
			assert.is_nil(got[1][1])
			assert.equal("not_tv", got[1][3])
			local broken = { device_info = function() error("no descriptor") end }
			got = run("10.0.2.160", 7345, broken)
			assert.equal(1, #got)
			assert.equal("unreachable", got[1][3])
			assert.truthy(got[1][2]:find("could not start", 1, true))
		end)

		it("starts no transfer for an address that could move the request, or a bad port", function()
			for _, ip in ipairs({ "10.0.2.160/x", "user@10.0.2.160", "10.0.2.160:7345", "", "a..b", "-x" }) do
				local before = #c4.transfers
				local got = run(ip, 7345, stub_proto())
				assert.equal(before, #c4.transfers, ip)
				assert.same({ nil, "not an address and port a check can use", "unreachable" }, got[1], ip)
			end
			local got = run("10.0.2.160", 0, stub_proto())
			assert.equal("unreachable", got[1][3])
			run("viziocasttv.local", 7345, stub_proto())
			assert.equal("https://viziocasttv.local:7345/state/device/deviceinfo", c4.last_transfer().url,
				"a typed host name is used as typed (ET A15)")
		end)

		it("uses vz.proto itself when the ctx names none", function()
			local saved = package.loaded["vz.proto"]
			local proto = stub_proto()
			package.loaded["vz.proto"] = proto
			local ok, err = pcall(function()
				local got = {}
				identity.http_identify()("10.0.2.160", 7345, function(...) got[#got + 1] = { ... } end)
				c4.last_transfer():respond(200, stub_body())
				assert.equal(SERIAL_A, got[1][1].serial)
				assert.equal("device_info", proto.calls[1])
			end)
			package.loaded["vz.proto"] = saved
			assert.is_true(ok, err)
		end)

		it("reads a deviceinfo answer through the real vz.proto (a stub preloaded when it is absent)", function()
			local present = pcall(require, "vz.proto")
			if not present then
				package.preload["vz.proto"] = function() return stub_proto() end
			end
			local body = json.encode({ STATUS = { RESULT = "SUCCESS", DETAIL = "Success" }, URI = "/state/device/deviceinfo",
				ITEMS = { { CNAME = "deviceinfo", TYPE = "T_VIZIO_DEVICE_INFO_V1", VALUE = {
					MODEL_NAME = "E65-E1", API_VERSION = "2.3.0-test", CAST_NAME = "Room A TV",
					SYSTEM_INFO = { MODEL_NAME = "E65-E1", VERSION = "11.0.0-test", SERIAL_NUMBER = "VIZTEST0000000A",
						DIID = "00000000-0000-4000-8000-0000000000B1" },
					SERIAL = SERIAL_A, DIID = "00000000-0000-4000-8000-0000000000B1", MODEL = "E65-E1",
				} } } })
			local got = {}
			identity.http_identify()("10.0.2.160", 7345, function(...) got[#got + 1] = { ... } end)
			local t = c4.last_transfer()
			assert.equal("https://10.0.2.160:7345/state/device/deviceinfo", t.url)
			assert.is_nil(t.headers.AUTH)
			t:respond(200, body)
			assert.equal(SERIAL_A, got[1][1].serial)
			assert.equal(DIID_A, got[1][1].diid)
			assert.equal("E65-E1", got[1][1].model)
		end)
	end)

	describe("the follow caps (ET §1, A18)", function()
		local NOW = 1800000000

		it("allows three follows an hour and six a day", function()
			assert.is_true((identity.follow_allowed({}, NOW)))
			assert.is_true((identity.follow_allowed({ NOW - 100, NOW - 200 }, NOW)))
			local ok, next_s, hour, day = identity.follow_allowed({ NOW - 100, NOW - 200, NOW - 3000 }, NOW)
			assert.is_false(ok)
			assert.equal(NOW - 3000 + 3600, next_s, "when the oldest of the hour's three leaves it")
			assert.same({ 3, 3 }, { hour, day })
			local spread = { NOW - 4000, NOW - 8000, NOW - 12000, NOW - 16000, NOW - 20000, NOW - 24000 }
			ok, next_s, hour, day = identity.follow_allowed(spread, NOW)
			assert.is_false(ok)
			assert.equal(NOW - 24000 + 86400, next_s)
			assert.same({ 0, 6 }, { hour, day })
			assert.is_true((identity.follow_allowed({ NOW - 90000, NOW - 100000, NOW - 4000 }, NOW)), "older than a day")
		end)

		it("counts a follow ahead of the clock (a clock that went back), and every follow without a clock", function()
			assert.is_false((identity.follow_allowed({ NOW + 50, NOW + 60, NOW + 70 }, NOW)))
			local ok, next_s = identity.follow_allowed({ 1, 2, 3 }, nil)
			assert.is_false(ok)
			assert.is_nil(next_s)
		end)

		it("notes a follow in a new list, the last day only", function()
			local old = { NOW - 90000, NOW - 10 }
			local new = identity.note_follow(old, NOW)
			assert.same({ NOW - 10, NOW }, new)
			assert.same({ NOW - 90000, NOW - 10 }, old, "the old list is left alone")
			assert.same({ NOW - 10 }, identity.follows_recent({ "x", NOW - 10, 0 / 0, NOW - 90000 }, NOW))
		end)
	end)

	describe("decide", function()
		local NOW = 1800000000

		local function decide(state, candidates)
			local before_state, before_cands = json.encode(state), json.encode(candidates or {})
			local d = identity.decide(state, candidates)
			assert.equal(before_state, json.encode(state), "the state is left alone")
			assert.equal(before_cands, json.encode(candidates or {}), "the candidates are left alone")
			return d
		end

		local function answered(item) return { status = "answered", identity = item } end

		describe("an empty binding (ET A1, A2, A3, A9, A10, A14)", function()
			it("adopts the one TV that answers when no other device holds it (A1)", function()
				local d = decide({ claimed = {} }, { TV_A })
				assert.same({ "adopt", "only_unclaimed" }, { d.action, d.why })
				assert.equal("10.0.2.160", d.target.ip)
				assert.equal(SERIAL_A, d.target.serial)
			end)

			it("offers when the other devices cannot be known (a failed lookup is unknown, never none)", function()
				local d = decide({}, { TV_A })
				assert.same({ "offer", "claims_unknown" }, { d.action, d.why })
				assert.equal(SERIAL_A, d.offers[1].serial)
			end)

			it("offers several TVs, never picking the first, the lowest or the loudest (A2)", function()
				local d = decide({ claimed = {} }, { TV_A, TV_B })
				assert.same({ "offer", "several" }, { d.action, d.why })
				assert.equal(2, #d.offers)
			end)

			it("adopts the one unclaimed TV beside another device's (A10), and never a claimed one", function()
				local d = decide({ claimed = { [SERIAL_A] = 9030 } }, { TV_A, TV_B })
				assert.same({ "adopt", "only_unclaimed" }, { d.action, d.why })
				assert.equal(SERIAL_B, d.target.serial)
				d = decide({ claimed = { [SERIAL_A] = 9030 } }, { TV_A })
				assert.same({ "offer", "all_claimed" }, { d.action, d.why })
				assert.equal(9030, d.offers[1].claimed_by, "listed as used by device 9030")
			end)

			it("never adopts onto an address another device is bound to", function()
				local d = decide({ claimed = {}, held = { ["10.0.2.160"] = 9030 } }, { TV_A })
				assert.same({ "offer", "address_held" }, { d.action, d.why })
				assert.equal(9030, d.offers[1].held_by)
			end)

			it("adopts nothing while any answer is unresolved (A10)", function()
				local d = decide({ claimed = {}, unresolved = { { ip = "10.0.2.161", why = "no answer" } } }, { TV_A })
				assert.same({ "offer", "unresolved" }, { d.action, d.why })
				d = decide({ claimed = {}, unresolved = 1 }, {})
				assert.same({ "none", "unresolved" }, { d.action, d.why })
				d = decide({ claimed = {} }, { TV_A, { ip = "10.0.2.161", unresolved = true } })
				assert.same({ "offer", "unresolved" }, { d.action, d.why })
				d = decide({ claimed = {} }, { TV_A, { ip = "10.0.2.161" } })
				assert.same({ "offer", "unresolved" }, { d.action, d.why }, "an entry without a serial counts too")
			end)

			it("says nothing was found when nothing answered (A3)", function()
				local d = decide({ claimed = {} }, {})
				assert.same({ "none", "nothing_found" }, { d.action, d.why })
				assert.same({}, d.offers)
			end)

			it("adopts the stored serial when it answers (a device that lost its address)", function()
				local d = decide({ stored = STORED_A }, { TV_B, copy(TV_A, { ip = MOVED }) })
				assert.same({ "adopt", "stored_serial" }, { d.action, d.why })
				assert.equal(MOVED, d.target.ip)
				assert.is_false(d.diid_changed)
				d = decide({ stored = STORED_A }, { copy(TV_A, { diid = DIID_B }) })
				assert.same({ "adopt", "stored_serial" }, { d.action, d.why })
				assert.is_true(d.diid_changed, "the same serial with a new DIID: said, for the log")
			end)

			it("offers, never adopts, another TV when a stored one is gone: a replaced TV (A9)", function()
				local d = decide({ stored = STORED_A, claimed = {} }, { TV_B })
				assert.same({ "offer", "stored_tv_absent" }, { d.action, d.why })
				d = decide({ stored = STORED_A, claimed = {} }, {})
				assert.same({ "none", "nothing_found" }, { d.action, d.why })
				d = decide({ stored = STORED_A, claimed = { [SERIAL_A] = 9030 } }, { TV_A })
				assert.same({ "offer", "all_claimed" }, { d.action, d.why })
			end)

			it("stays stopped once the dealer cleared the address (A14), whatever answers", function()
				local d = decide({ ever = true, claimed = {}, stored = STORED_A }, { TV_A })
				assert.same({ "none", "stopped" }, { d.action, d.why })
				assert.equal(1, #d.offers, "listed for a click")
			end)

			it("does nothing by itself with Find And Follow Address Off", function()
				local d = decide({ switch = false, claimed = {} }, { TV_A })
				assert.same({ "none", "switched_off" }, { d.action, d.why })
			end)

			it("decides nothing on a failed read of the binding (a failed read is not an empty page)", function()
				local d = decide({ address_unknown = true, claimed = {} }, { TV_A })
				assert.same({ "none", "address_unknown" }, { d.action, d.why })
				assert.same({ "none", "address_unknown" }, { identity.decide({ address = 42 }).action,
					identity.decide({ address = 42 }).why })
				assert.same({ "none", "nothing_found" }, { identity.decide().action, identity.decide().why })
			end)
		end)

		describe("an address the dealer typed (ET A13, EC N1)", function()
			local function typed(extra)
				return copy({ address = MOVED, ever = true, pending = MOVED, stored = STORED_A, claimed = {} }, extra)
			end

			it("ends pending when the stored TV answers there", function()
				local d = decide(typed({ bound = answered(copy(TV_A, { ip = MOVED })) }))
				assert.same({ "confirm", "pending_confirmed" }, { d.action, d.why })
				assert.equal(MOVED, d.target.ip)
				d = decide(typed({ pending = { address = MOVED }, bound = answered(copy(TV_A, { ip = MOVED })) }))
				assert.same({ "confirm", "pending_confirmed" }, { d.action, d.why })
			end)

			it("learns the identity there when none is stored", function()
				local d = decide(typed({ stored = false, bound = answered(copy(TV_B, { ip = MOVED })) }))
				assert.same({ "learn", "pending_learned" }, { d.action, d.why })
				assert.equal(SERIAL_B, d.target.serial)
			end)

			it("holds when another TV answers there, offering it for Use This TV", function()
				local d = decide(typed({ bound = answered(copy(TV_B, { ip = MOVED })) }))
				assert.same({ "hold", "pending_other" }, { d.action, d.why })
				assert.equal(SERIAL_B, d.offers[1].serial)
				d = decide(typed({ bound = { status = "not_tv" } }))
				assert.same({ "hold", "pending_not_tv" }, { d.action, d.why })
			end)

			it("never follows while pending, even when the stored TV answers elsewhere", function()
				local d = decide(typed({ bound = { status = "silent" } }), { TV_A })
				assert.same({ "none", "pending" }, { d.action, d.why })
				d = decide(typed({ bound = nil }), { TV_A })
				assert.same({ "none", "pending" }, { d.action, d.why })
			end)

			it("keeps checking identity with the switch Off: the token's guard is not a search", function()
				local d = decide(typed({ switch = false, bound = answered(copy(TV_A, { ip = MOVED })) }))
				assert.same({ "confirm", "pending_confirmed" }, { d.action, d.why })
			end)

			it("learns a typed address with no identity stored, and holds one that is no TV", function()
				local base = { address = "10.0.2.160", ever = true, claimed = { [SERIAL_A] = 9030 } }
				local d = decide(copy(base, { bound = answered(TV_A) }))
				assert.same({ "learn", "learned" }, { d.action, d.why })
				assert.equal(9030, d.claimed_by, "the dealer's address wins; the driver may warn")
				d = decide(copy(base, { bound = { status = "not_tv" } }))
				assert.same({ "hold", "bound_not_tv" }, { d.action, d.why })
				d = decide(copy(base, { bound = { status = "silent" } }))
				assert.same({ "none", "waiting" }, { d.action, d.why })
				d = decide(copy(base, { bound = { status = "answered", identity = { model = "E65-E1" } } }))
				assert.same({ "hold", "bound_not_tv" }, { d.action, d.why }, "an answer without a serial is no TV's")
			end)
		end)

		describe("a bound address (ET A4 to A8, A11, A15, A18)", function()
			local function bound(extra)
				return copy({ address = "10.0.2.160", ever = true, stored = STORED_A, claimed = {}, follows = {}, now_s = NOW },
					extra)
			end

			it("leaves a working address alone, whatever else answers", function()
				local d = decide(bound({ bound = answered(TV_A) }), { copy(TV_A, { ip = MOVED }) })
				assert.same({ "none", "bound_ok" }, { d.action, d.why })
				assert.equal(SERIAL_A, d.target.serial)
			end)

			it("stores the new port when the stored TV answered on another one (A11)", function()
				local d = decide(bound({ stored = copy(STORED_A, { port = 9000 }), bound = answered(TV_A) }))
				assert.same({ "port", "port_changed" }, { d.action, d.why })
				assert.equal(7345, d.target.port)
			end)

			it("follows nothing before the bound address was checked", function()
				local d = decide(bound({ bound = nil }), { copy(TV_A, { ip = MOVED }) })
				assert.same({ "none", "bound_unchecked" }, { d.action, d.why })
				d = decide(bound({ bound = { status = "unknown" } }), { copy(TV_A, { ip = MOVED }) })
				assert.same({ "none", "bound_unchecked" }, { d.action, d.why })
			end)

			it("follows the same TV to its new address once the bound one is silent (A4, A5, A6)", function()
				local d = decide(bound({ bound = { status = "silent" } }), { TV_B, copy(TV_A, { ip = MOVED }) })
				assert.same({ "follow", "followed" }, { d.action, d.why })
				assert.equal(MOVED, d.target.ip)
				assert.equal("10.0.2.160", d.from)
			end)

			it("follows when another device now answers at the old address (A7), and each TV its own way (A8)", function()
				local d = decide(bound({ bound = answered(TV_B) }), { TV_B, copy(TV_A, { ip = "10.0.2.161" }) })
				assert.same({ "follow", "followed" }, { d.action, d.why })
				assert.equal("10.0.2.161", d.target.ip)
				d = decide(bound({ bound = { status = "not_tv" } }), { copy(TV_A, { ip = MOVED }) })
				assert.same({ "follow", "followed" }, { d.action, d.why })
			end)

			it("changes the port, not the address, when the TV answers at the same address on another port", function()
				local d = decide(bound({ bound = { status = "silent" } }), { copy(TV_A, { port = 9000, how = "address" }) })
				assert.same({ "port", "port_changed" }, { d.action, d.why })
				assert.equal(9000, d.target.port)
			end)

			it("never follows a host name (A15), only offers", function()
				local d = decide(bound({ address = "viziocasttv.local", bound = { status = "silent" } }),
					{ copy(TV_A, { ip = MOVED }) })
				assert.same({ "offer", "hostname" }, { d.action, d.why })
				assert.equal(MOVED, d.offers[1].ip)
			end)

			it("follows nothing with the switch Off, but still stores a new port (no dealer could)", function()
				local d = decide(bound({ switch = false, bound = { status = "silent" } }), { copy(TV_A, { ip = MOVED }) })
				assert.same({ "offer", "switched_off" }, { d.action, d.why })
				d = decide(bound({ switch = false, stored = copy(STORED_A, { port = 9000 }), bound = answered(TV_A) }))
				assert.same({ "port", "port_changed" }, { d.action, d.why })
			end)

			it("holds the follow past 3 an hour or 6 a day, saying when the next is allowed (A18)", function()
				local hour = { NOW - 60, NOW - 600, NOW - 1200 }
				local d = decide(bound({ follows = hour, bound = { status = "silent" } }), { copy(TV_A, { ip = MOVED }) })
				assert.same({ "offer", "capped" }, { d.action, d.why })
				assert.equal(NOW - 1200 + 3600, d.next_follow_s)
				local day = { NOW - 4000, NOW - 9000, NOW - 14000, NOW - 19000, NOW - 24000, NOW - 29000 }
				d = decide(bound({ follows = day, bound = { status = "silent" } }), { copy(TV_A, { ip = MOVED }) })
				assert.same({ "offer", "capped" }, { d.action, d.why })
				d = decide(bound({ follows = { NOW - 60, NOW - 600 }, bound = { status = "silent" } }),
					{ copy(TV_A, { ip = MOVED }) })
				assert.same({ "follow", "followed" }, { d.action, d.why })
			end)

			it("never follows onto another device's address", function()
				local d = decide(bound({ held = { [MOVED] = 9030 }, bound = { status = "silent" } }),
					{ copy(TV_A, { ip = MOVED }) })
				assert.same({ "offer", "address_held" }, { d.action, d.why })
			end)

			it("offers, never follows, the same serial with another DIID", function()
				local d = decide(bound({ bound = { status = "silent" } }), { copy(TV_A, { ip = MOVED, diid = DIID_B }) })
				assert.same({ "offer", "diid_mismatch" }, { d.action, d.why })
				d = decide(bound({ bound = { status = "silent" } }), { copy(TV_A, { ip = MOVED, diid = false }) })
				assert.same({ "offer", "diid_mismatch" }, { d.action, d.why })
			end)

			it("never follows on a name, a model or an mDNS answer: only the checked serial and DIID", function()
				local d = decide(bound({ bound = { status = "silent" } }),
					{ { ip = MOVED, cast_name = "Room A TV", model = "E65-E1", mac_eth = "00:00:5E:00:53:B1" } })
				assert.same({ "none", "not_found" }, { d.action, d.why })
			end)

			it("holds when the old address answers as something else and the TV is nowhere (A7)", function()
				local d = decide(bound({ bound = answered(TV_B) }), { TV_B })
				assert.same({ "hold", "bound_other" }, { d.action, d.why })
				assert.equal(SERIAL_B, d.offers[1].serial, "offered, never adopted")
			end)

			it("offers other TVs, and says not found, when the bound address is silent and the TV nowhere", function()
				local d = decide(bound({ bound = { status = "silent" } }), { TV_B })
				assert.same({ "offer", "stored_tv_absent" }, { d.action, d.why })
				d = decide(bound({ bound = { status = "silent" } }), {})
				assert.same({ "none", "not_found" }, { d.action, d.why })
			end)
		end)
	end)
end)
