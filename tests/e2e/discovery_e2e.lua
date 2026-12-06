-- Finding the TV against the fake (level 3 of the end-to-end harness,
-- docs/v1-design.md §7, W7): vz.discovery, the driver's own code, in the
-- fake runtime, its legacy unicast mDNS query carried by
-- tests/helpers/real_net.lua's UDP helper to the fake's responder (the E65's
-- answer: PTR, SRV with the API port, TXT, A 10.0.2.160) and its identity
-- checks (unauthenticated deviceinfo, vz.identity.http_identify) over real
-- HTTPS. What docs/smartcast-client-design.md §2.3 and docs/edge-cases-tv.md
-- §1 ask of the mechanisms: find_all finds the TV by one window and checks
-- its identity at the announced port, never with a token; find_paired
-- follows the paired TV to a new port (ET A11) and never takes another TV
-- (ET A20); check() tries the stored port, then 7345; a TV in Eco standby is
-- off the network and found by nothing. Run by tools/e2e_tv.sh (never by
-- busted or CI): loopback only.
--
-- The fake: the defaults of tools/e2e_tv.sh (on, Quick Start, mDNS on).

package.path = "tests/?.lua;src/?.lua;src/vizio_smartcast/?.lua;" .. package.path

local lib = require("e2e.lib")
local fake = require("helpers.fake_c4")

local check, expect, eq = lib.check, lib.expect, lib.eq
local LABEL = lib.LABEL
local SERIAL = "VIZTEST0000000A"
local DIID = "00000000-0000-4000-8000-0000000000b1"   -- as identity.normalise_diid gives it

lib.quiet_log()
local log = require("common.log")
local identity = require("vz.identity")

local T = lib.tv()

-- A fresh runtime and discovery instance, on the fake as it is now. The
-- module is loaded afresh too, as a new Lua state of the driver would load
-- it: it remembers per run of the Lua which bindings it created.
local function world()
	local c4 = fake.install_c4()
	T:use(c4)
	package.loaded["vz.discovery"] = nil
	local discovery_mod = require("vz.discovery")
	local w = { c4 = c4, store = {} }
	w.d = discovery_mod.new({
		net = T:net(function() return w.d end),
		controller_ip = function() return "10.0.2.10" end,
		store = {
			get = function(name) return w.store[name] end,
			set = function(name, value) w.store[name] = value end,
		},
		log = log,
	})
	return w
end

local function close(w)
	w.d:stop()
end

local function in_world(fn)
	local w = world()
	local ok, err = pcall(fn, w)
	close(w)
	if not ok then
		error(err, 0)
	end
end

-- Runs start(done) and the runtime until done was called; done's arguments.
local function await(start, max_ms)
	local got
	start(function(...) got = { ... } end)
	expect(T:run_until(function() return got ~= nil end, max_ms or 120000), "no answer within ",
		max_ms or 120000, " ms")
	return unpack(got)
end

local function deviceinfo_reads()
	local out = {}
	for _, e in ipairs(T:log(1000)) do
		if e.path == "/state/device/deviceinfo" then
			out[#out + 1] = e
		end
	end
	return out
end

local found   -- the item find_all found: the record the later checks look for

check("find_all finds the TV by mDNS and checks its identity at the announced port, without a token", function()
	T:reset()
	T:delete("/log")
	in_world(function(w)
		local sent0 = #T.udp_sent
		local list, detail = await(function(done) w.d:find_all(done) end)
		eq(#list, 1, "TVs found (" .. tostring(detail and detail.text) .. ")")
		local item = list[1]
		eq(item.ip, LABEL, "address")
		eq(item.port, T.api_port, "port (the SRV record's)")
		eq(item.serial, SERIAL, "serial")
		eq(item.diid, DIID, "DIID")
		eq(item.how, "mdns", "how")
		eq(item.model, "E65-E1", "model")
		eq(item.cast_name, "Room A TV", "cast name")
		eq(item.mac_eth, "00:00:5E:00:53:B1", "wired MAC (TXT eth)")
		expect(detail.mdns and detail.mdns.answers >= 1, "mDNS answers: ", tostring(detail.mdns and detail.mdns.answers))
		expect(#T.udp_sent - sent0 >= 1, "no datagram went out")
		local reads = deviceinfo_reads()
		eq(#reads, 1, "identity reads")
		eq(reads[1].device_id, nil, "the identity read's AUTH")
		eq(#T.udp_unrouted, 0, "datagrams to a host that is not the fake")
		found = item
	end)
end)

check("find_paired follows the paired TV to its new port after an address change (/move, ET A11)", function()
	expect(found, "find_all found nothing to follow")
	local record = identity.record(found)
	local old = T.api_port
	local new = T:move(0)
	expect(new ~= old, "the fake did not move (port ", tostring(new), ")")
	in_world(function(w)
		local item, how, detail = await(function(done) w.d:find_paired(record, LABEL, done) end)
		expect(item, "not found: ", tostring(how), " (", tostring(detail and detail.text), ")")
		eq(how, "mdns", "how")
		eq(item.port, new, "the new port")
		eq(item.ip, LABEL, "address")
		expect(identity.same(record, item), "find_paired answered another TV")
		local gone, why, kind = await(function(done) w.d:check(LABEL, { old }, done) end)
		eq(gone, nil, "an identity at the old port (" .. tostring(why) .. ")")
		eq(kind, "unreachable", "the old port's kind")
	end)
end)

check("check() of a typed address tries the stored port, then 7345", function()
	expect(found, "find_all found nothing to check")
	in_world(function(w)
		local stale = found.port   -- the port before the move: refused now
		expect(stale ~= T.api_port, "the stored port is still the fake's")
		local item, why = await(function(done) w.d:check(LABEL, stale, done) end)
		expect(item, "no identity at ", LABEL, ": ", tostring(why))
		eq(item.port, 7345, "the port that answered")
		eq(item.serial, SERIAL, "serial")
	end)
end)

check("find_paired never takes another TV: a set with another serial at the address is not found (ET A20)",
	function()
		expect(found, "find_all found nothing to look for")
		local record = identity.record(found)
		T:patch("/state", { serial = "VIZTEST0000000B", diid = "00000000-0000-4000-8000-0000000000B2" })
		local ok, err = pcall(in_world, function(w)
			local item, how, detail = await(function(done) w.d:find_paired(record, LABEL, done) end)
			eq(item, nil, "an item")
			eq(how, "not_found", "how")
			local other = false
			for _, seen in ipairs(detail.items or {}) do
				other = other or seen.serial == "VIZTEST0000000B"
			end
			expect(other, "the other TV was not among the checked")
		end)
		T:patch("/state", { serial = SERIAL, diid = "00000000-0000-4000-8000-0000000000B1" })
		if not ok then
			error(err, 0)
		end
	end)

check("a TV in Eco standby is off the network: no mDNS answer and nothing found", function()
	T:patch("/state", { power_mode = "eco", power = false })
	T:delete("/log")
	local ok, err = pcall(in_world, function(w)
		local list, detail = await(function(done) w.d:find_all(done) end)
		eq(#list, 0, "TVs found")
		eq(detail.mdns and detail.mdns.answers, 0, "mDNS answers")
		eq(#deviceinfo_reads(), 0, "identity reads")
	end)
	T:patch("/state", { power = true, power_mode = "quickstart" })
	if not ok then
		error(err, 0)
	end
end)

lib.finish(T)
