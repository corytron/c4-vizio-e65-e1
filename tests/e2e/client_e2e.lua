-- The SmartCast client against the fake TV (level 2 of the end-to-end
-- harness, docs/v1-design.md §7, W7): vz.client and vz.poller, the driver's
-- own code, in the fake runtime (tests/helpers/fake_c4.lua), their C4:url
-- transfers carried over real HTTPS by tests/helpers/real_net.lua to
-- tools/fakevizio.py. The rules of docs/smartcast-client-design.md §1 seen
-- on the wire: the reads the poller makes (§2.2) and the state it reports;
-- write-then-verify with the HASHVAL just read, and one retry after a
-- HASHVAL_ERROR (§1.3, R§1.6); one request in flight and coalescing under a
-- slider's spam (§1.2); key presses in order and the forbidden (4,17) never
-- sent (§1.5); one retry for an absolute write the TV ignored, none for a
-- step (§1.3); a revoked token reported once (§2.2 on_auth_lost); a late or
-- silent TV called unreachable, never Off (§2.2, ET P14). Run by
-- tools/e2e_tv.sh (never by busted or CI): loopback only.
--
-- The fake: the defaults of tools/e2e_tv.sh (on, Quick Start).

package.path = "tests/?.lua;src/?.lua;src/vizio_smartcast/?.lua;" .. package.path

local lib = require("e2e.lib")
local fake = require("helpers.fake_c4")

local check, expect, eq = lib.check, lib.expect, lib.eq
local LABEL = lib.LABEL

local log_lines = lib.quiet_log()
local log = require("common.log")
local proto = require("vz.proto")
local apps = require("vz.apps")
local client_mod = require("vz.client")
local poller_mod = require("vz.poller")

local T = lib.tv()

-- A fresh runtime and client against the fake put back to its start (on,
-- Quick Start, no fault), with the placeholder token paired unless
-- opts.unpaired. opts.patch changes the fake's state first.
local function world(opts)
	opts = opts or {}
	T:reset()
	if not opts.unpaired then
		T:post("/tokens", { device_id = lib.DEVICE_ID, device_name = "Control4 e2e", token = lib.TOKEN })
	end
	if opts.patch then
		T:patch("/state", opts.patch)
	end
	T:delete("/log")
	T:delete("/stats")
	local c4 = fake.install_c4()
	T:use(c4)
	T.max_wait_s = opts.max_wait_s
	local w = { c4 = c4, token = lib.TOKEN, auth_lost = 0, reach = {} }
	w.client = client_mod.new({
		host = LABEL,
		port = 7345,
		token = function() return w.token end,
		timeout_ms = opts.timeout_ms or 5000,
		log = log,
	})
	w.client.on_auth_lost(function() w.auth_lost = w.auth_lost + 1 end)
	w.client.on_reachability(function(up) w.reach[#w.reach + 1] = up end)
	return w
end

local function close(w)
	if w.poller then
		w.poller:stop()
	end
	w.client:stop()
	T.max_wait_s = nil
end

-- Runs start(done) and the runtime until done was called; the result.
local function await(start, max_ms)
	local result
	start(function(r) result = r end)
	expect(T:run_until(function() return result ~= nil end, max_ms or 60000), "no answer within ",
		max_ms or 60000, " ms")
	return result
end

-- The fake's request log entries for `path` (an exact match), oldest first.
local function requests(path, method)
	local out = {}
	for _, e in ipairs(T:log(1000)) do
		if e.path == path and (method == nil or e.method == method) then
			out[#out + 1] = e
		end
	end
	return out
end

local function in_world(opts, fn)
	local w = world(opts)
	local ok, err = pcall(fn, w)
	close(w)
	if not ok then
		error(err, 0)
	end
end

local function set_volume(w, level, opts, done)
	opts = opts or {}
	opts.expect = function(v) return tonumber(v) == level end
	return w.client:set(function(h) return proto.set_volume(level, h) end, proto.volume(), opts, done)
end

local INPUT_PATH = proto.current_input().path
local VOLUME_PATH = proto.volume().path

check("the poller reads power, input, volume, mute and the app as the TV has them", function()
	in_world({ patch = { input = "hdmi2", volume = 37, mute = true } }, function(w)
		w.poller = poller_mod.new({ client = w.client, log = log })
		w.poller:start()
		local function st() return w.poller:state() end
		local ok = T:run_until(function()
			local s = st()
			return s.power == true and s.input == "hdmi2" and s.volume == 37 and s.mute == true and s.inputs ~= nil
		end, 30000)
		local s = st()
		expect(ok, "poller state: power ", tostring(s.power), ", input ", tostring(s.input), ", volume ",
			tostring(s.volume), ", mute ", tostring(s.mute))
		eq(s.reachable, true, "reachable")
		local netflix = assert(apps.by_name("Netflix"), "vz.apps has no Netflix")
		T:patch("/state", { app = { NAME_SPACE = netflix.name_space, APP_ID = tostring(netflix.app_id),
			MESSAGE = netflix.message } })
		ok = T:run_until(function()
			local a = st().app
			return type(a) == "table" and a.app_id == tostring(netflix.app_id) and st().input == "cast"
		end, 60000)
		local a = st().app or {}
		expect(ok, "app read: ", tostring(a.name_space), "/", tostring(a.app_id), ", input ", tostring(st().input))
		eq(apps.lookup(a.name_space, a.app_id, a.message), "Netflix", "the app's name")
	end)
end)

check("set_input writes with the HASHVAL just read and confirms it by a read-back", function()
	in_world({}, function(w)
		local given = {}
		local r = await(function(done)
			w.client:set(function(h)
				given[#given + 1] = h
				return proto.set_input("hdmi3", h)
			end, proto.current_input(), { expect = function(v) return v == "HDMI-3" end }, done)
		end)
		expect(r.ok and r.confirmed, "set: ", tostring(r.kind), " ", tostring(r.detail))
		eq(r.attempts, 1, "attempts")
		eq(T:state().input, "hdmi3", "the TV's input")
		local seq = {}
		for _, e in ipairs(requests(INPUT_PATH)) do
			seq[#seq + 1] = e.method
		end
		eq(table.concat(seq, ","), "GET,PUT,GET", "requests to current_input")
		local put = requests(INPUT_PATH, "PUT")[1]
		local h = given[#given]
		expect(h ~= nil, "the builder never got a HASHVAL")
		eq(put.body and put.body.HASHVAL, h, "the PUT's HASHVAL")
		eq(put.result, "SUCCESS", "the PUT's answer")
	end)
end)

check("a stale HASHVAL is refused (HASHVAL_ERROR) and the write retried once after a fresh read", function()
	in_world({}, function(w)
		local calls = 0
		local r = await(function(done)
			w.client:set(function(h)
				if h == nil then
					return proto.set_input("hdmi4", nil)   -- the client's probe for the key
				end
				calls = calls + 1
				return proto.set_input("hdmi4", calls == 1 and h + 1 or h)
			end, proto.current_input(), { expect = function(v) return v == "HDMI-4" end }, done)
		end)
		expect(r.ok and r.confirmed, "set: ", tostring(r.kind), " ", tostring(r.detail))
		eq(r.attempts, 2, "attempts")
		eq(T:state().input, "hdmi4", "the TV's input")
		local puts = requests(INPUT_PATH, "PUT")
		eq(#puts, 2, "PUTs")
		eq(puts[1].result, "HASHVAL_ERROR", "the first PUT's answer")
		eq(puts[2].result, "SUCCESS", "the second PUT's answer")
	end)
end)

check("slider spam coalesces: one transfer open at a time, the last level wins, few writes", function()
	in_world({ patch = { volume = 10 } }, function(w)
		local results = {}
		local n = 25
		for i = 1, n do
			set_volume(w, 20 + i, nil, function(r) results[#results + 1] = r end)
			T:wait(15)
		end
		expect(T:run_until(function() return #results == n end, 60000), #results, " of ", n, " sets ended")
		eq(T:state().volume, 20 + n, "the TV's volume")
		local superseded = lib.count(results, function(r) return r.kind == "superseded" end)
		local confirmed = lib.count(results, function(r) return r.ok and r.confirmed end)
		local puts = #requests(VOLUME_PATH, "PUT")
		expect(superseded >= n - 10, "only ", superseded, " of ", n, " sets were superseded")
		expect(confirmed >= 1 and confirmed + superseded == n, confirmed, " confirmed, ", superseded, " superseded")
		expect(puts >= 1 and puts < n / 2, puts, " PUTs for ", n, " levels")
		eq(T.max_open[LABEL], 1, "most transfers the runtime had open at once")
		eq(T:stats().max_in_flight, 1, "the fake's max_in_flight")
	end)
end)

check("key presses arrive in order, never coalesced; (4,17) is refused before anything is sent", function()
	in_world({}, function(w)
		T:delete("/keys")
		local r = await(function(done) w.client:keys({ "UP", "DOWN", "OK" }, done) end)
		expect(r.ok, "keys: ", tostring(r.kind))
		local results = {}
		w.client:keys("LEFT", function(x) results[#results + 1] = x end)
		w.client:keys("RIGHT", function(x) results[#results + 1] = x end)
		w.client:keys("LEFT", function(x) results[#results + 1] = x end)
		expect(T:run_until(function() return #results == 3 end, 30000), "the burst did not end")
		local codes = {}
		for _, k in ipairs(T:keys()) do
			codes[#codes + 1] = k.codeset .. "," .. k.code
		end
		eq(table.concat(codes, " "), "3,8 3,0 3,2 3,1 3,7 3,1", "keys the TV received")
		local refused = await(function(done) w.client:keys({ { codeset = 4, code = 17 } }, done) end)
		eq(refused.kind, "refused", "the (4,17) press")
		eq(#T:keys(), 6, "keys after the refused press")
		eq(T:state().demo, false, "the TV's demo flag")
	end)
end)

check("an absolute write the TV ignored is retried once and confirmed; a step is never retried", function()
	in_world({ patch = { volume = 30 } }, function(w)
		T:fault("ignore", { count = 1 })
		local r = await(function(done) set_volume(w, 55, nil, done) end)
		expect(r.ok and r.confirmed, "absolute set: ", tostring(r.kind), " ", tostring(r.detail))
		eq(r.attempts, 2, "attempts")
		eq(#requests(VOLUME_PATH, "PUT"), 2, "PUTs for the absolute write")
		T:delete("/log")
		T:fault("ignore", { count = 1 })
		local s = await(function(done) set_volume(w, 60, { absolute = false }, done) end)
		eq(s.ok, false, "the step's ok")
		eq(s.kind, "unconfirmed", "the step's kind")
		eq(#requests(VOLUME_PATH, "PUT"), 1, "PUTs for the step")
		eq(T:state().volume, 55, "the TV's volume")
	end)
end)

check("a revoked token is reported once (on_auth_lost), keyed requests refused, no key acts", function()
	in_world({}, function(w)
		local r = await(function(done) w.client:request(proto.current_input(), done) end)
		expect(r.ok, "the first read: ", tostring(r.kind))
		T:post("/tokens/revoke", {})
		T:delete("/keys")
		local kinds = {}
		for _, desc in ipairs({ proto.current_input(), proto.volume(), proto.mute() }) do
			kinds[#kinds + 1] = await(function(done) w.client:request(desc, done) end).kind
		end
		kinds[#kinds + 1] = await(function(done) w.client:keys("UP", done) end).kind
		eq(table.concat(kinds, ","), "requires_pairing,requires_pairing,requires_pairing,requires_pairing",
			"answers after the revoke")
		eq(w.auth_lost, 1, "on_auth_lost calls")
		eq(w.client:auth_lost(), true, "client:auth_lost()")
		eq(w.client:paired(), false, "client:paired()")
		eq(#T:keys(), 0, "keys that acted")
		local pm = await(function(done) w.client:request(proto.power_mode(), done) end)
		expect(pm.ok, "power_mode needs no token: ", tostring(pm.kind))
	end)
end)

check("a TV slower than the deadline is a timeout and unreachable once; its next answer brings it back", function()
	in_world({ timeout_ms = 800 }, function(w)
		local r0 = await(function(done) w.client:request(proto.power_mode(), done) end)
		expect(r0.ok, "the first read: ", tostring(r0.kind))
		T:fault("latency", { ms = 1500, count = 1 })
		local r1 = await(function(done) w.client:request(proto.power_mode(), done) end)
		eq(r1.kind, "timeout", "the late answer's kind")
		local r2 = await(function(done) w.client:request(proto.power_mode(), done) end)
		expect(r2.ok, "the read after: ", tostring(r2.kind))
		local trail = {}
		for _, up in ipairs(w.reach) do
			trail[#trail + 1] = tostring(up)
		end
		eq(table.concat(trail, ","), "true,false,true", "on_reachability")
		T:wait(2000)   -- the late answer lands on a transfer the client gave up: nothing happens
		eq(#w.reach, 3, "on_reachability calls after the late answer")
	end)
end)

check("a silent TV (Eco standby) is unreachable for the poller, its power unknown, never Off", function()
	in_world({ timeout_ms = 1000, max_wait_s = 1, patch = { power_mode = "eco", power = false } }, function(w)
		w.poller = poller_mod.new({ client = w.client, log = log })
		local offs = 0
		w.poller.on_change(function(field, new)
			if field == "power" and new == false then
				offs = offs + 1
			end
		end)
		w.poller:start()
		local ok = T:run_until(function() return w.poller:state().reachable == false end, 30000)
		expect(ok, "the poller never called the silent TV unreachable")
		eq(w.poller:state().power, nil, "power while silent")
		eq(offs, 0, "times power read Off")
		T:patch("/state", { power = true })
		ok = T:run_until(function()
			local s = w.poller:state()
			return s.reachable == true and s.power == true
		end, 90000)
		expect(ok, "the TV switched on by hand was not seen within 90 s")
	end)
end)

check("the token never reached the client's log", function()
	for _, line in ipairs(log_lines) do
		expect(not line:find(lib.TOKEN, 1, true), "a log line holds the token: ", line)
	end
	expect(#log_lines > 0, "the log captured nothing (debug on)")
end)

lib.finish(T)
