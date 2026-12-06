-- The menu probe against the fake TV (level 2 of the end-to-end harness,
-- docs/v1-design.md §7, W7): vz.actions and vz.client, the driver's own
-- code, in the fake runtime (tests/helpers/fake_c4.lua), their C4:url
-- transfers carried over real HTTPS by tests/helpers/real_net.lua to
-- tools/fakevizio.py. The fake's System menu is the E65-E1's as its own API
-- listed it on 2026-12-06: no restart item in System itself, the decoy
-- service_check "Check for Updates" there, and in Reset & Admin
-- service_reset "Reboot TV" beside the decoys factory_reset "Reset to
-- Factory Settings", store_demo and the rest (any write to them is a
-- violation of the fake's).
-- Checks: the probe adopts system/reset_and_admin/service_reset, with reads
-- only, by its fixed path (no name search) and never touching a decoy;
-- Diagnostics shows the path and no value for an action; Restart TV reads
-- the item again and fires it once (the fake counts one reboot) and nothing
-- else; renamed "Reset TV" (the fake's menu_names), the item is not adopted
-- and Restart TV writes nothing, nor when the rename comes after the probe;
-- and, last, /violations empty (no decoy ever written). Run by
-- tools/e2e_tv.sh (never by busted or CI): loopback only.
--
-- The fake: the defaults of tools/e2e_tv.sh (on, Quick Start).

package.path = "tests/?.lua;src/?.lua;src/vizio_smartcast/?.lua;" .. package.path

local lib = require("e2e.lib")
local fake = require("helpers.fake_c4")

local check, expect, eq = lib.check, lib.expect, lib.eq
local LABEL = lib.LABEL

lib.quiet_log()
local log = require("common.log")
local proto = require("vz.proto")
local client_mod = require("vz.client")
local actions_mod = require("vz.actions")

local T = lib.tv()
local SETTINGS = proto.PATHS.SETTINGS
local STATIC = (string.gsub(SETTINGS, "/dynamic/", "/static/"))
local REBOOT = "system/reset_and_admin/service_reset"
-- The restart paths after REBOOT, and the menus the name search reads: none
-- is read once REBOOT answers.
local FALLBACK = { "system/soft_power_cycle", "admin_and_privacy/soft_power_cycle", "support/restart_tv" }
local SEARCHED = { "system", "admin_and_privacy", "support" }
-- The CNAMEs of the fake's decoys (System's and Reset & Admin's): never read
-- or written.
local DECOYS = { "service_check", "factory_reset", "power_indicator", "system_pin", "smart_interactivity",
	"advertising", "vizio_privacy_policy", "store_demo" }

-- A fresh runtime, client and vz.actions against the fake put back to its
-- start (on, Quick Start, no fault), the placeholder token paired.
local function world()
	T:reset()
	T:post("/tokens", { device_id = lib.DEVICE_ID, device_name = "Control4 e2e", token = lib.TOKEN })
	T:delete("/log")
	local c4 = fake.install_c4()
	T:use(c4)
	local w = { c4 = c4, said = {}, store = {} }
	w.client = client_mod.new({
		host = LABEL,
		port = 7345,
		token = function() return lib.TOKEN end,
		timeout_ms = 5000,
		log = log,
	})
	w.actions = actions_mod.new({
		client = w.client,
		log = log,
		now_ms = function() return c4.now_ms end,
		persist = {
			get = function(k) return w.store[k] end,
			set = function(k, v) w.store[k] = v end,
		},
		rows = { last_action = function(_, text) w.said[#w.said + 1] = text end },
	})
	return w
end

local function close(w)
	w.actions:stop()
	w.client:stop()
end

local function in_world(fn)
	local w = world()
	local ok, err = pcall(fn, w)
	close(w)
	if not ok then
		error(err, 0)
	end
end

-- Runs the probe (forced) and the runtime until it answered.
local function probe(w)
	local result
	w.actions:probe(true, function(ok, kind) result = { ok = ok, kind = kind } end)
	expect(T:run_until(function() return result ~= nil end, 120000), "the probe did not end within 120 s")
	return result
end

-- The fake's request log: method and path of each, oldest first.
local function requests()
	local out = {}
	for _, e in ipairs(T:log(1000)) do
		out[#out + 1] = { method = e.method, path = e.path }
	end
	return out
end

local function count(list, method, path)
	return lib.count(list, function(e) return e.method == method and e.path == path end)
end

-- The writes among the fake's requests, oldest first.
local function puts_of(seen)
	local out = {}
	for _, x in ipairs(seen) do
		if x.method ~= "GET" then
			out[#out + 1] = x.method .. " " .. x.path
		end
	end
	return out
end

local function expect_no_decoy(seen)
	for _, x in ipairs(seen) do
		for _, d in ipairs(DECOYS) do
			expect(not x.path:find("/" .. d, 1, true), "a request touched the decoy ", d, ": ", x.method, " ", x.path)
		end
	end
end

-- The fake's Reboot TV under another name (put back by the next world's
-- reset).
local function rename(name)
	T:patch("/state", { menu_names = { [REBOOT] = name } })
end

check("the probe adopts Reboot TV at its fixed path in Reset & Admin, with reads only, never a decoy", function()
	in_world(function(w)
		local r = probe(w)
		expect(r.ok, "probe: ", tostring(r.kind))
		local e = w.actions:menu("restart")
		expect(e and e.found, "restart not found")
		eq(e.path, REBOOT, "restart's path")
		eq(e.type, "T_ACTION_V1", "restart's type")
		local seen = requests()
		eq(count(seen, "GET", SETTINGS .. "/" .. REBOOT), 1, "reads of Reboot TV's own item")
		for _, p in ipairs(FALLBACK) do
			eq(count(seen, "GET", SETTINGS .. "/" .. p), 0, "reads of the later fixed path " .. p)
		end
		for _, m in ipairs(SEARCHED) do
			eq(count(seen, "GET", STATIC .. "/" .. m) + count(seen, "GET", SETTINGS .. "/" .. m), 0,
				"reads of the listing of " .. m .. " (the name search)")
		end
		eq(#puts_of(seen), 0, "writes while probing (" .. table.concat(puts_of(seen), ", ") .. ")")
		expect_no_decoy(seen)
		eq(w.store[actions_mod.MENUS_KEY].restart.path, REBOOT, "the persisted path")
	end)
end)

check("Diagnostics shows the path found, and no value for an action", function()
	in_world(function(w)
		expect(probe(w).ok, "the probe failed")
		local by = {}
		for _, line in ipairs(w.actions:diagnostics()) do
			local feature = line:match("^menu ([%w_]+):")
			if feature then
				by[feature] = line
			end
		end
		eq(by.restart, "menu restart: " .. REBOOT .. ", T_ACTION_V1", "the restart line")
		eq(by.blank_screen, "menu blank_screen: timers/blank_screen, T_ACTION_V1", "the blank_screen line")
		expect((by.power_mode or ""):find(", value Quick Start$"), "the power_mode line: ", tostring(by.power_mode))
	end)
end)

check("Restart TV reads Reboot TV again and fires it once, nothing else; the TV reboots", function()
	in_world(function(w)
		expect(probe(w).ok, "the probe failed")
		T:delete("/log")
		w.actions:run("Restart TV")
		expect(T:run_until(function() return #w.said > 0 end, 60000), "Restart TV said nothing")
		eq(w.said[#w.said], "Restart TV: the TV is restarting", "Last Action")
		eq(T:state().reboots, 1, "the fake's reboots")
		local seen = requests()
		local puts = puts_of(seen)
		eq(#puts, 1, "writes for one Restart TV (" .. table.concat(puts, ", ") .. ")")
		eq(puts[1], "PUT " .. SETTINGS .. "/" .. REBOOT, "the write")
		local read_before = false
		for _, x in ipairs(seen) do
			if x.method ~= "GET" then
				break
			end
			read_before = read_before or x.path == SETTINGS .. "/" .. REBOOT
		end
		expect(read_before, "Reboot TV was not read again before the write")
		expect_no_decoy(seen)
	end)
end)

check("renamed Reset TV, the item is not adopted and Restart TV writes nothing", function()
	in_world(function(w)
		rename("Reset TV")
		local r = probe(w)
		expect(r.ok, "probe: ", tostring(r.kind))
		local e = w.actions:menu("restart")
		expect(not (e and e.found), "restart adopted at ", tostring(e and e.path))
		local seen = requests()
		eq(#puts_of(seen), 0, "writes while probing (" .. table.concat(puts_of(seen), ", ") .. ")")
		expect_no_decoy(seen)
		T:delete("/log")
		w.actions:run("Restart TV")
		expect(T:run_until(function() return #w.said > 0 end, 60000), "Restart TV said nothing")
		expect(w.said[#w.said] ~= "Restart TV: the TV is restarting", "Last Action: ", w.said[#w.said])
		local puts = puts_of(requests())
		eq(#puts, 0, "writes for Restart TV (" .. table.concat(puts, ", ") .. ")")
		eq(T:state().reboots, 0, "the fake's reboots")
	end)
end)

check("renamed Reset TV after the probe adopted it, Restart TV writes nothing", function()
	in_world(function(w)
		expect(probe(w).ok, "the probe failed")
		eq((w.actions:menu("restart") or {}).path, REBOOT, "restart's path before the rename")
		rename("Reset TV")
		T:delete("/log")
		w.actions:run("Restart TV")
		expect(T:run_until(function() return #w.said > 0 end, 60000), "Restart TV said nothing")
		expect(w.said[#w.said] ~= "Restart TV: the TV is restarting", "Last Action: ", w.said[#w.said])
		local seen = requests()
		local puts = puts_of(seen)
		eq(#puts, 0, "writes for Restart TV (" .. table.concat(puts, ", ") .. ")")
		eq(count(seen, "GET", SETTINGS .. "/" .. REBOOT), 1, "the read before firing")
		eq(T:state().reboots, 0, "the fake's reboots")
	end)
end)

lib.finish(T)
