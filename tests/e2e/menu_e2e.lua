-- The menu probe against the fake TV (level 2 of the end-to-end harness,
-- docs/v1-design.md §7, W7): vz.actions and vz.client, the driver's own
-- code, in the fake runtime (tests/helpers/fake_c4.lua), their C4:url
-- transfers carried over real HTTPS by tests/helpers/real_net.lua to
-- tools/fakevizio.py. The fake's System menu is the E65-E1's as the owner
-- saw it on 2026-12-06: "Reboot TV" first, under a CNAME none of the
-- driver's fixed restart paths names, with the decoys "Check for Updates"
-- and Reset & Admin (its "Reset TV to Factory Settings") beside it.
-- Checks: the probe finds restart by its name with reads only, never a
-- decoy; Diagnostics shows the path like a fixed one and no value for an
-- action; Restart TV fires it once (the fake counts one reboot) and nothing
-- else; and, last, /violations empty (no decoy ever written). Run by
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
local FIXED = { "system/soft_power_cycle", "admin_and_privacy/soft_power_cycle", "support/restart_tv" }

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

check("the probe finds Reboot TV in System by its name, with reads only, and never a decoy", function()
	in_world(function(w)
		local r = probe(w)
		expect(r.ok, "probe: ", tostring(r.kind))
		local e = w.actions:menu("restart")
		expect(e and e.found, "restart not found")
		eq(e.path, "system/reboot_tv", "restart's path")
		eq(e.type, "T_ACTION_V1", "restart's type")
		local seen = requests()
		for _, p in ipairs(FIXED) do
			eq(count(seen, "GET", SETTINGS .. "/" .. p), 1, "reads of the fixed path " .. p)
		end
		eq(count(seen, "GET", STATIC .. "/system"), 1, "reads of System's listing")
		eq(count(seen, "GET", SETTINGS .. "/system/reboot_tv"), 1, "reads of Reboot TV's own item")
		eq(lib.count(seen, function(x) return x.method ~= "GET" end), 0, "writes while probing")
		for _, x in ipairs(seen) do
			expect(not x.path:find("check_for_updates", 1, true) and not x.path:find("reset", 1, true),
				"the probe read a decoy: ", x.path)
		end
		eq(w.store[actions_mod.MENUS_KEY].restart.path, "system/reboot_tv", "the persisted path")
	end)
end)

check("Diagnostics shows the path found like a fixed one, and no value for an action", function()
	in_world(function(w)
		expect(probe(w).ok, "the probe failed")
		local by = {}
		for _, line in ipairs(w.actions:diagnostics()) do
			local feature = line:match("^menu ([%w_]+):")
			if feature then
				by[feature] = line
			end
		end
		eq(by.restart, "menu restart: system/reboot_tv, T_ACTION_V1", "the restart line")
		eq(by.blank_screen, "menu blank_screen: timers/blank_screen, T_ACTION_V1", "the blank_screen line")
		expect((by.power_mode or ""):find(", value Quick Start$"), "the power_mode line: ", tostring(by.power_mode))
	end)
end)

check("Restart TV fires Reboot TV once and nothing else; the TV reboots", function()
	in_world(function(w)
		expect(probe(w).ok, "the probe failed")
		T:delete("/log")
		w.actions:run("Restart TV")
		expect(T:run_until(function() return #w.said > 0 end, 60000), "Restart TV said nothing")
		eq(w.said[#w.said], "Restart TV: the TV is restarting", "Last Action")
		eq(T:state().reboots, 1, "the fake's reboots")
		local puts = {}
		for _, x in ipairs(requests()) do
			if x.method == "PUT" then
				puts[#puts + 1] = x.path
			end
		end
		eq(#puts, 1, "writes for one Restart TV (" .. table.concat(puts, ", ") .. ")")
		eq(puts[1], SETTINGS .. "/system/reboot_tv", "the write")
	end)
end)

lib.finish(T)
