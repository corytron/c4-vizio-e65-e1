-- The v1 driver's wiring end to end (#2, docs/v1-design.md §7): driver.lua
-- loaded under the fake runtime (tests/helpers/fake_c4.lua) as Director loads
-- it, its C4:url transfers answered by a small in-process TV below (no
-- network: the fake records the transfers and the spec answers them), and
-- each Director entry point checked to reach the module the owners' wiring
-- names: init and late init in DIT_STARTUP and DIT_UPDATING, a proxy command
-- reaching vz.tvproxy and vz.power, a property change reaching vz.address
-- and vz.power, TestCondition and GetCommandParamList answering from
-- vz.programming, actions and commands dispatched, nothing unsafe before late
-- init, every timer cancelled by OnDriverDestroyed, and the poll's power
-- changes going to vz.power alone (one ON, never two). The modules' own
-- behaviour is their specs'; tools/e2e_tv.sh runs the same driver against
-- tools/fakevizio.py over real loopback.

local fake = require("helpers.fake_c4")
local log = require("common.log")
local json = require("dkjson")

local DRIVER = "vizio_e65_e1"
local PROXY = 5001
local TV_IP = "10.0.2.160"
local OTHER_IP = "10.0.2.161"
local TOKEN = "Zx-TEST-TOKEN-NOT-REAL"
local SERIAL = "VIZTEST0000000A"
local DIID = "00000000-0000-4000-8000-0000000000B1"
local MAC = "00:00:5E:00:53:B1"
local VARIABLES = { "POWER", "INPUT", "INPUT_NAME", "APP", "VOLUME", "MUTE", "ONLINE", "POWER_MODE" }
local EVENT = { powered_on = 0, powered_off = 1, turned_on_outside = 2, turned_off_outside = 3,
	input_changed = 4, input_changed_outside = 5, mute_changed = 8, power_on_failed = 12, address_changed = 13 }

local function capture_log()
	local lines = {}
	log.sink = function(line) lines[#lines + 1] = line end
	return lines
end

-- A TV paired with this driver before the run: the store's persisted values
-- as vz.store and vz.address write them (the token encrypted, the pairing and
-- identity records naming the same set, the address record knowing the
-- typed address, so it is no dealer edit).
local function seed_paired(c4, address)
	c4.persist["vz.token"] = TOKEN
	c4.persist_encrypted["vz.token"] = true
	c4.persist["vz.pairing"] = { v = 1, serial = SERIAL, diid = DIID, at = 1764900000, name = "Control4" }
	c4.persist["vz.identity"] = { v = 1, serial = SERIAL, diid = DIID, model = "E65-E1", port = 7345, mac_eth = MAC }
	c4.persist["vz.address"] = { v = 1, known = address, ever = true }
end

-- The TV, answering the fake's transfers by path the way research §0-§6
-- describes the E65 (deviceinfo and power_mode without a token, the rest
-- with it; a Quick Start set answers in standby too). Its keys and the
-- requests it saw are recorded. Options beyond the state: power_mode_menu
-- (the Power Mode setting it answers, e.g. "Eco Mode"), eco_off (POWER_OFF
-- as the E65 takes it in Eco on hardware 2026-12-06: it mutes itself and
-- still reads on for ECO_ON_MS, answers power_mode with FAILURE until
-- ECO_FAIL_MS, then is silent until tv.off_at is cleared), apps (it answers
-- /app/current with tv.app).
local ECO_ON_MS, ECO_FAIL_MS = 1500, 8500

local function new_tv(c4, opts)
	local tv = { power = 1, input = "HDMI-2", volume = 20, mute = "Off", keys = {}, requests = {}, silent = false }
	for k, v in pairs(opts or {}) do
		tv[k] = v
	end
	local function ok(items)
		return json.encode({ STATUS = { RESULT = "SUCCESS", DETAIL = "Success" }, ITEMS = items })
	end
	local function plain(result)
		return json.encode({ STATUS = { RESULT = result, DETAIL = result } })
	end
	local NAMES = { hdmi1 = "HDMI-1", hdmi2 = "HDMI-2", hdmi3 = "HDMI-3", hdmi4 = "HDMI-4", comp = "COMP" }
	-- Where an Eco power-off is: nil (none), "on", "failing" or "gone".
	function tv.eco_phase()
		if tv.off_at == nil then
			return nil
		end
		local since = c4.now_ms - tv.off_at
		return (since < ECO_ON_MS and "on") or (since < ECO_FAIL_MS and "failing") or "gone"
	end
	local function answer(t)
		local path = t.url:match("^https://[^/]+(/.*)$") or ""
		if path == "/state/device/power_mode" then
			if tv.eco_phase() == "failing" then
				return 200, plain("FAILURE")
			end
			return 200, ok({ { CNAME = "power_mode", TYPE = "T_VALUE_V1", NAME = "Power Mode", VALUE = tv.power } })
		elseif path == "/state/device/deviceinfo" then
			return 200, ok({ { VALUE = { MODEL_NAME = "E65-E1", API_VERSION = "2.3.0", CAST_NAME = "Room A TV",
				SYSTEM_INFO = { SERIAL_NUMBER = "VIZTEST0000000A", DIID = DIID, VERSION = "11.0.0-test",
					MODEL_NAME = "E65-E1" } } } })
		elseif path == "/pairing/start" then
			tv.pin_shown = true
			return 200, json.encode({ STATUS = { RESULT = "SUCCESS", DETAIL = "Success" },
				ITEM = { PAIRING_REQ_TOKEN = 4242, CHALLENGE_TYPE = 1 } })
		elseif path == "/pairing/cancel" then
			tv.pin_shown = false
			return 200, plain("SUCCESS")
		end
		if (t.headers or {}).AUTH ~= TOKEN then
			return 200, plain("REQUIRES_PAIRING")
		end
		local body = t.data and json.decode(t.data) or {}
		if path == "/key_command/" then
			for _, k in ipairs(body.KEYLIST or {}) do
				tv.keys[#tv.keys + 1] = k.CODESET .. "," .. k.CODE
				if k.CODESET == 11 and k.CODE == 1 then
					tv.power = 1
				elseif k.CODESET == 11 and k.CODE == 0 and tv.eco_off then
					tv.off_at, tv.mute = c4.now_ms, "On"
				elseif k.CODESET == 11 and k.CODE == 0 then
					tv.power = 0
				end
			end
			return 200, plain("SUCCESS")
		elseif path:find("current_input", 1, true) then
			if t.method == "PUT" then
				tv.input = NAMES[body.VALUE] or body.VALUE
				return 200, plain("SUCCESS")
			end
			return 200, ok({ { CNAME = "current_input", TYPE = "T_LIST_V1", NAME = "Current Input", VALUE = tv.input,
				HASHVAL = 11 } })
		elseif path:find("name_input", 1, true) then
			local items = {}
			for _, cname in ipairs({ "hdmi1", "hdmi2", "hdmi3", "hdmi4", "comp" }) do
				items[#items + 1] = { CNAME = cname, NAME = NAMES[cname], VALUE = { NAME = NAMES[cname] } }
			end
			return 200, ok(items)
		elseif path:find("/audio/volume", 1, true) then
			return 200, ok({ { CNAME = "volume", VALUE = tv.volume, HASHVAL = 12 } })
		elseif path:find("/audio/mute", 1, true) then
			return 200, ok({ { CNAME = "mute", VALUE = tv.mute, HASHVAL = 13 } })
		elseif path:find("/system/power_mode", 1, true) and tv.power_mode_menu then
			return 200, ok({ { CNAME = "power_mode", TYPE = "T_LIST_V1", NAME = "Power Mode", VALUE = tv.power_mode_menu,
				ELEMENTS = { "Eco Mode", "Quick Start" }, HASHVAL = 14 } })
		elseif path == "/app/current" and tv.apps then
			return 200, json.encode({ STATUS = { RESULT = "SUCCESS", DETAIL = "Success" },
				ITEM = { TYPE = "T_APP_V1", VALUE = tv.app } })
		end
		return 404, "<html>404 Not Found</html>"
	end
	-- Answers every open transfer (a silent TV fails them as unreachable),
	-- then lets the client's deferred callbacks run.
	function tv.serve()
		for _ = 1, 20 do
			local open = c4.open_transfers()
			if #open == 0 then
				return
			end
			for _, t in ipairs(open) do
				tv.requests[#tv.requests + 1] = t.method .. " " .. t.url
				if tv.silent or tv.eco_phase() == "gone" then
					t:fail(7, "Couldn't connect to server")
				else
					t:respond(answer(t))
				end
			end
			c4.advance(1)
		end
	end
	-- The clock `ms` forward in steps, answering as it goes.
	function tv.run(ms)
		tv.serve()
		local done = 0
		while done < ms do
			local step = math.min(100, ms - done)
			c4.advance(step)
			done = done + step
			tv.serve()
		end
	end
	return tv
end

-- The driver loaded, with properties, and opts: paired (the store seeded for
-- TV_IP), tv (the TV's state), dit (default DIT_ADDING), no_init (stop after
-- loading).
local function start(props, opts)
	opts = opts or {}
	local env, c4 = fake.load_driver(DRIVER, props or {})
	if opts.paired then
		seed_paired(c4, (props or {})["TV Address"] or TV_IP)
	end
	local tv = new_tv(c4, opts.tv)
	if not opts.no_init then
		env.OnDriverInit(opts.dit or "DIT_ADDING")
		env.OnDriverLateInit(opts.dit or "DIT_ADDING")
	end
	return env, c4, tv
end

local function count(list, value)
	local n = 0
	for _, v in ipairs(list) do
		if v == value then
			n = n + 1
		end
	end
	return n
end

-- The names of the proxy notifications from index `from` on.
local function notified(c4, from)
	local out = {}
	for i, m in ipairs(c4.proxy_messages(PROXY)) do
		if i > (from or 0) then
			out[#out + 1] = m[1]
		end
	end
	return out
end

local function requested(tv, pattern, from)
	local n = 0
	for i, r in ipairs(tv.requests) do
		if i > (from or 0) and r:find(pattern) then
			n = n + 1
		end
	end
	return n
end

local function has_line(lines, pattern)
	for _, line in ipairs(lines) do
		if line:find(pattern) then
			return true
		end
	end
	return false
end

describe("the v1 driver's wiring", function()
	before_each(function()
		capture_log()
	end)
	after_each(function()
		log.set_debug(false)
	end)

	describe("before late init", function()
		it("OnDriverInit reads the store and adds the eight variables in order, and nothing else", function()
			local env, c4 = start({ ["TV Address"] = TV_IP }, { no_init = true, paired = true })
			env.OnDriverInit("DIT_STARTUP")
			local names = {}
			for _, call in ipairs(c4.calls) do
				names[call.name] = true
				assert.truthy(call.name == "PersistGetValue" or call.name == "AddVariable",
					"only PersistGetValue and AddVariable are safe in OnDriverInit, not " .. call.name)
			end
			assert.is_true(names.PersistGetValue and names.AddVariable)
			assert.same(VARIABLES, c4.variable_names)
			for _, args in ipairs(c4.calls_to("PersistGetValue")) do
				if args[1] == "vz.token" then
					assert.is_true(args[2], "the token is read with the encrypted flag")
				end
			end
		end)

		it("sends nothing, writes no row and arms no timer, whatever Director calls before late init", function()
			local env, c4 = start({ ["TV Address"] = TV_IP }, { no_init = true })
			env.OnDriverInit("DIT_STARTUP")
			env.ReceivedFromProxy(PROXY, "ON", {})
			env.ReceivedFromProxy(PROXY, "SET_INPUT", { INPUT = "1001" })
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Find TV" })
			env.ExecuteCommand("Send Key", { Key = "Up" })
			env.Properties["TV Address"] = OTHER_IP
			env.OnPropertyChanged("TV Address")
			env.Properties["Input Switch Delay (s)"] = "5"
			env.OnPropertyChanged("Input Switch Delay (s)")
			env.ReceivedFromNetwork(6008, 5353, "\0\0", TV_IP)
			env.OnConnectionStatusChanged(6008, 5353, "ONLINE")
			assert.is_false(env.TestCondition("IS_ON", { VALUE = "True", LOGIC = "EQUAL" }))
			assert.same({}, env.GetCommandParamList("Set Picture Mode", "Mode"))
			for _, name in ipairs({ "SendToProxy", "UpdateProperty", "SetTimer", "FireEventByID", "SetVariable",
				"SendToDevice", "CreateNetworkConnection", "GetDeviceID" }) do
				assert.same({}, c4.calls_to(name), name)
			end
			assert.same({}, c4.transfers)
		end)
	end)

	describe("late init", function()
		for _, dit in ipairs({ "DIT_STARTUP", "DIT_UPDATING" }) do
			it("in " .. dit .. " builds and starts every module, with its rows, and stops cleanly", function()
				local lines = capture_log()
				local env, c4 = start({}, { dit = dit })
				assert.equal("1", env.Properties["Driver Version"])
				assert.equal("Not paired", env.Properties["Pairing"])
				assert.equal("Unknown", env.Properties["Power State"])
				assert.equal("Not known yet", env.Properties["TV Identity"])
				assert.equal("No TV found: run Find TV", env.Properties["Status"])
				assert.truthy(env.Properties["Inputs"] ~= "")
				local dispatch = require("common.dispatch")
				for _, name in ipairs({ "Find_TV", "Pair_TV", "Enter_PIN", "Forget_Pairing", "Diagnostics" }) do
					assert.is_function(dispatch.actions[name], name)
				end
				for _, name in ipairs({ "Launch_App", "Send_Key", "Set_Picture_Mode", "Select_Input" }) do
					assert.is_function(dispatch.commands[name], name)
				end
				assert.is_function(dispatch.binding(PROXY).ON, "binding 5001 answers every command")
				assert.same({}, c4.transfers, "an empty TV Address sends nothing to any TV")
				for _, line in ipairs(lines) do
					assert.is_nil(line:find("^%[ERROR%]"), line)
				end
				env.OnDriverDestroyed(dit)
				assert.same({}, c4.active_timers())
			end)
		end

		it("checks the typed address, then polls the TV it verified, its power read without a token", function()
			local env, c4, tv = start({ ["TV Address"] = TV_IP }, { paired = true, tv = { power = 0 } })
			tv.run(3000)
			assert.truthy(requested(tv, "^GET https://" .. TV_IP:gsub("%.", "%%.") .. ":7345/state/device/deviceinfo") >= 1)
			assert.truthy(requested(tv, "power_mode") >= 1)
			assert.equal("Paired", env.Properties["Pairing"])
			assert.equal("Standby", env.Properties["Power State"])
			assert.equal("Paired, in standby", env.Properties["Status"])
			assert.equal("E65-E1, firmware 11.0, API 2.3", env.Properties["TV"])
			assert.same({ "OFF" }, notified(c4), "the first state after start is told once")
			assert.equal("0", c4.variables.POWER.value)
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("runs again without a destroy: the earlier objects stop first, nothing doubles", function()
			local env, c4, tv = start({ ["TV Address"] = TV_IP }, { paired = true })
			tv.run(3000)
			local timers = #c4.active_timers()
			env.OnDriverLateInit("DIT_UPDATING")
			tv.run(3000)
			assert.equal(timers, #c4.active_timers(), "one set of timers, the new objects'")
			assert.same(VARIABLES, c4.variable_names, "no variable added twice")
			assert.equal(8, #c4.calls_to("AddVariable"))
			env.OnDriverDestroyed("DIT_UPDATING")
			assert.same({}, c4.active_timers())
		end)
	end)

	describe("Director's calls reach their modules", function()
		it("a proxy ON reaches vz.power through vz.tvproxy: the key after a fresh read, ON told once", function()
			local env, c4, tv = start({ ["TV Address"] = TV_IP }, { paired = true, tv = { power = 0 } })
			tv.run(3000)
			local mark, events = #c4.proxy_messages(PROXY), #c4.events_fired
			local reads = requested(tv, "power_mode")
			env.ReceivedFromProxy(PROXY, "ON", {})
			env.ReceivedFromProxy(PROXY, "SET_INPUT", { INPUT = "1000" })
			tv.run(15000)
			assert.truthy(requested(tv, "power_mode") > reads, "a fresh power_mode read")
			assert.same({ "11,1" }, tv.keys, "POWER_ON once, never the toggle")
			assert.equal(1, count(notified(c4, mark), "ON"))
			local fired = { unpack(c4.events_fired, events + 1) }
			assert.equal(1, count(fired, EVENT.powered_on))
			assert.equal(0, count(fired, EVENT.turned_on_outside))
			assert.equal("HDMI-1", tv.input, "the held SET_INPUT applied after the power-on")
			local inputs = {}
			for i, m in ipairs(c4.proxy_messages(PROXY)) do
				if i > mark and m[1] == "INPUT_CHANGED" then
					inputs[#inputs + 1] = tonumber(m[2].INPUT)
				end
			end
			assert.equal(1000, inputs[#inputs])
			assert.equal("On", env.Properties["Power State"])
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("an unpaired ON fails with its reason: no key, no ON, Power-On Failed", function()
			local env, c4, tv = start({ ["TV Address"] = TV_IP }, { tv = { power = 0 } })
			tv.run(3000)
			local mark = #c4.proxy_messages(PROXY)
			env.ReceivedFromProxy(PROXY, "ON", {})
			tv.run(25000)
			assert.same({}, tv.keys)
			assert.equal(0, count(notified(c4, mark), "ON"))
			assert.equal(1, count(c4.events_fired, EVENT.power_on_failed))
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("TV Address and Find And Follow Address reach vz.address; the delays reach vz.power", function()
			local lines = capture_log()
			local env, c4, tv = start({ ["TV Address"] = TV_IP, ["Debug Mode"] = "On" }, { paired = true })
			tv.run(3000)
			local mark = #tv.requests
			env.Properties["TV Address"] = OTHER_IP
			env.OnPropertyChanged("TV Address")
			assert.equal("typed", env.Properties["Found By"])
			assert.truthy(env.Properties["Last Action"]:find(OTHER_IP, 1, true), env.Properties["Last Action"])
			assert.equal(1, count(c4.events_fired, EVENT.address_changed))
			tv.run(500)
			assert.truthy(requested(tv, OTHER_IP:gsub("%.", "%%.") .. ":7345/state/device/deviceinfo", mark) >= 1)

			env.Properties["Find And Follow Address"] = "Off"
			env.OnPropertyChanged("Find And Follow Address")
			assert.truthy(env.Properties["Last Action"]:find("^Find And Follow Address Off"), env.Properties["Last Action"])

			env.Properties["Input Switch Delay (s)"] = "5"
			env.OnPropertyChanged("Input Switch Delay (s)")
			env.Properties["Power On Delay (s)"] = "3"
			env.OnPropertyChanged("Power On Delay (s)")
			assert.is_true(has_line(lines, "vizio power: Input Switch Delay %(s%) is now 5 s"))
			assert.is_true(has_line(lines, "vizio power: Power On Delay %(s%) is now 3 s"))
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("Debug Mode goes through vz.rows: On arms its 4-hour Off, Off cancels it", function()
			local env, c4 = start({})
			local before = #c4.active_timers()
			env.Properties["Debug Mode"] = "On"
			env.OnPropertyChanged("Debug Mode")
			assert.is_true(log.enabled("debug"))
			assert.equal(before + 1, #c4.active_timers())
			env.Properties["Debug Mode"] = "Off"
			env.OnPropertyChanged("Debug Mode")
			assert.is_false(log.enabled("debug"))
			assert.equal(before, #c4.active_timers())
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("TestCondition and GetCommandParamList answer from vz.programming", function()
			local env, _, tv = start({ ["TV Address"] = TV_IP }, { paired = true, tv = { power = 1 } })
			tv.run(3000)
			assert.is_true(env.TestCondition("IS_ON", { VALUE = "True", LOGIC = "EQUAL" }))
			assert.is_false(env.TestCondition("IS_ON", { VALUE = "False", LOGIC = "EQUAL" }))
			assert.is_true(env.TestCondition("IS_ONLINE", { VALUE = "True", LOGIC = "EQUAL" }))
			assert.is_true(env.TestCondition("CURRENT_INPUT", { VALUE = "HDMI 2", LOGIC = "EQUAL" }))
			assert.is_false(env.TestCondition("NO_SUCH_CONDITION", {}))
			assert.same({ require("vz.programming").NO_LIST_ITEM }, env.GetCommandParamList("Set Picture Mode", "Mode"))
			assert.same({}, env.GetCommandParamList("Launch App", "App"), "a static LIST is no dynamic one")
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("an action reaches vz.actions, a command vz.programming, the claim message vz.address", function()
			local lines = capture_log()
			local env, c4 = start({})
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Diagnostics" })
			assert.equal("Diagnostics: written to the Lua log", env.Properties["Last Action"])
			assert.is_true(has_line(lines, "Diagnostics: driver 1"))
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Forget Pairing", Confirm = "No" })
			local refused = env.Properties["Last Action"]
			assert.truthy(refused:find("^Forget Pairing: pick Yes, forget"), refused)
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Diagnostics" })
			env.ExecuteCommand("Forget Pairing", { Confirm = "Yes, forget" })
			assert.equal("Diagnostics: written to the Lua log", env.Properties["Last Action"],
				"an action runs only as LUA_ACTION")
			local before = env.Properties["Last Action"]
			env.ExecuteCommand("Sleep Timer", { Time = require("vz.programming").NO_LIST_ITEM })
			assert.are_not.equal(before, env.Properties["Last Action"], "the command answered on Last Action")
			-- Another device of this driver asks for this one's claim: vz.address
			-- answers it, to that device only (C4:SendToDevice).
			env.ExecuteCommand("VZ_ADDRESS_CLAIM", { FROM = "2001", SERIAL = "", ADDRESS = "", ASK = "1" })
			local sent = c4.calls_to("SendToDevice")
			assert.equal(1, #sent)
			assert.same({ 2001, "VZ_ADDRESS_CLAIM" }, { sent[1][1], sent[1][2] })
			assert.equal("0", sent[1][3].ASK, "an answer asks nothing back")
			env.OnDriverDestroyed("DIT_UPDATING")
		end)
	end)

	describe("the poll's power", function()
		it("goes to vz.power alone: an outside power-on is told once, with one Turned On Outside Control4", function()
			local env, c4, tv = start({ ["TV Address"] = TV_IP }, { paired = true, tv = { power = 0 } })
			tv.run(3000)
			assert.same({ "OFF" }, notified(c4))
			local mark = #c4.proxy_messages(PROXY)
			tv.power = 1 -- the TV's own remote
			tv.run(35000)
			assert.equal(1, count(notified(c4, mark), "ON"))
			assert.equal(1, count(c4.events_fired, EVENT.turned_on_outside))
			assert.equal(1, count(c4.events_fired, EVENT.powered_on))
			assert.equal("On", env.Properties["Power State"])
			assert.equal("1", c4.variables.POWER.value)
			local mark2 = #c4.proxy_messages(PROXY)
			tv.power = 0
			tv.run(15000)
			assert.equal(1, count(notified(c4, mark2), "OFF"))
			assert.equal(1, count(c4.events_fired, EVENT.turned_off_outside))
			assert.equal(1, count(c4.events_fired, EVENT.powered_off))
			assert.same({}, tv.keys, "nothing sent to the TV for an outside change")
			env.OnDriverDestroyed("DIT_UPDATING")
		end)
	end)

	-- Hardware 2026-12-06 (the E65-E1, Power Mode Eco): POWER_OFF answered,
	-- mute read false -> true a second later (MUTE_CHANGED, Mute Changed),
	-- power_mode answered FAILURE for about 7 s, then the TV went silent and
	-- the OFF failed at 20 s as "the TV stayed on"; at the next wake mute read
	-- true -> false and the input cast -> hdmi2 fired Input Changed Outside
	-- Control4.
	describe("an Eco power-off and the next wake", function()
		local function fired_since(c4, from, id)
			return count({ unpack(c4.events_fired, from + 1) }, id)
		end

		it("ends the OFF as off, tells no shutdown mute, and takes the input it wakes on as no outside change", function()
			local env, c4, tv = start({ ["TV Address"] = TV_IP }, { paired = true,
				tv = { input = "CAST", power_mode_menu = "Eco Mode", eco_off = true } })
			tv.run(3000)
			assert.equal("On", env.Properties["Power State"])
			assert.truthy(tostring(env.Properties["Power Mode"]):find("Eco"), "the setting was read")
			local mark, events = #c4.proxy_messages(PROXY), #c4.events_fired
			env.ReceivedFromProxy(PROXY, "OFF", {})
			tv.run(6000)
			assert.same({ "11,0" }, tv.keys, "POWER_OFF once")
			assert.equal("Standby", env.Properties["Power State"])
			assert.equal("Turned off (TV went silent: Eco)", env.Properties["Last Action"])
			tv.run(30000) -- the TV goes silent; the deadline passes
			assert.equal("Standby", env.Properties["Power State"])
			assert.same({ "OFF" }, notified(c4, mark), "OFF told once, no MUTE_CHANGED")
			assert.equal(1, fired_since(c4, events, EVENT.powered_off))
			assert.equal(0, fired_since(c4, events, EVENT.turned_off_outside))
			assert.equal(0, fired_since(c4, events, EVENT.mute_changed))
			assert.equal(0, fired_since(c4, events, EVENT.power_on_failed))

			-- the next wake, by the TV's own remote, on its last physical input
			tv.off_at, tv.power, tv.mute, tv.input = nil, 1, "Off", "HDMI-2"
			local mark2, events2 = #c4.proxy_messages(PROXY), #c4.events_fired
			tv.run(70000)
			assert.equal("On", env.Properties["Power State"])
			local told = notified(c4, mark2)
			assert.equal(1, count(told, "ON"))
			assert.equal(1, count(told, "INPUT_CHANGED"), "the input it came up on is told")
			assert.equal(0, count(told, "MUTE_CHANGED"))
			assert.equal(1, fired_since(c4, events2, EVENT.turned_on_outside))
			assert.equal(1, fired_since(c4, events2, EVENT.input_changed))
			assert.equal(0, fired_since(c4, events2, EVENT.input_changed_outside))
			assert.equal(0, fired_since(c4, events2, EVENT.mute_changed))
			assert.same({ "11,0" }, tv.keys, "nothing sent for the outside wake")
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("logs a poll's app by its name, never a table's address", function()
			local env, _, tv = start({ ["TV Address"] = TV_IP, ["Debug Mode"] = "On" }, { paired = true,
				tv = { apps = true, app = { NAME_SPACE = 3, APP_ID = "1" } } })
			local lines = capture_log()
			tv.run(3000)
			assert.is_true(has_line(lines, "poll: app nil %-> Netflix"))
			tv.app = nil -- the app closed
			tv.run(31000)
			assert.is_true(has_line(lines, "poll: app Netflix %-> nil"))
			for _, line in ipairs(lines) do
				assert.is_nil(line:find("table: 0x", 1, true), line)
			end
			env.OnDriverDestroyed("DIT_UPDATING")
		end)
	end)

	describe("OnDriverDestroyed", function()
		it("cancels every timer and transfer, and every handler answers nothing afterwards", function()
			local env, c4, tv = start({ ["TV Address"] = TV_IP, ["Debug Mode"] = "On" }, { paired = true,
				tv = { power = 0 } })
			tv.run(3000)
			env.ReceivedFromProxy(PROXY, "ON", {})
			tv.serve()
			assert.truthy(#c4.active_timers() > 0)
			env.OnDriverDestroyed("DIT_UPDATING")
			assert.same({}, c4.active_timers())
			assert.same({}, c4.open_transfers())
			local calls = #c4.calls
			env.ReceivedFromProxy(PROXY, "OFF", {})
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Diagnostics" })
			env.ExecuteCommand("Send Key", { Key = "Up" })
			assert.is_false(env.TestCondition("IS_ON", { VALUE = "False", LOGIC = "EQUAL" }))
			assert.same({}, env.GetCommandParamList("Set Picture Mode", "Mode"))
			c4.advance(3600000)
			assert.equal(calls, #c4.calls, "nothing runs after the destroy")
			assert.same({}, c4.open_transfers())
		end)

		it("sends the one cancel a PIN left open on the TV, before the client stops (D5)", function()
			local env, c4, tv = start({ ["TV Address"] = TV_IP })
			tv.run(3000)
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Pair TV" })
			tv.run(1000)
			assert.is_true(tv.pin_shown)
			assert.equal("PIN on screen, run Enter PIN", env.Properties["Pairing"])
			local before = #c4.transfers
			env.OnDriverDestroyed("DIT_UPDATING")
			local cancels = 0
			for i = before + 1, #c4.transfers do
				if c4.transfers[i].url:find("/pairing/cancel", 1, true) then
					cancels = cancels + 1
				end
			end
			assert.equal(1, cancels)
		end)
	end)

	-- What tvsim (#38, docs/tvsim-model.md) found where vz.power meets
	-- vz.address and the update path, end to end through driver.lua (the
	-- power-only halves are in tests/spec/vz_power_spec.lua). No GPU here:
	-- each is one timeline the GPU's Monte Carlo found.
	describe("the tvsim findings", function()
		local function fired_since(c4, from, id)
			return count({ unpack(c4.events_fired, from + 1) }, id)
		end

		it("waits for the identity check before taking a resumed ON's no_host for silence: no Wake-on-LAN (#40)",
			function()
				local env, c4, tv = start({ ["TV Address"] = TV_IP }, { paired = true, no_init = true,
					tv = { power = 1 } })
				local wol = {}
				c4.SendWOL = function(_, mac) wol[#wol + 1] = mac end
				-- an update 1 s into an ON whose POWER_ON went out: the TV boots
				c4.persist["vz.power.intent"] = { v = 1, kind = "on", reason = "proxy", received = c4.now_ms - 1000,
					deadline = c4.now_ms + 19000, keys = 1, key_at = c4.now_ms - 920, wol = false, woke = true }
				env.OnDriverInit("DIT_UPDATING")
				env.OnDriverLateInit("DIT_UPDATING")
				tv.run(5000)
				assert.same({}, wol, "no Wake-on-LAN to a TV whose address was only not verified yet")
				assert.equal("On", env.Properties["Power State"])
				assert.matches("^Turned on in %d+ s$", env.Properties["Last Action"])
				assert.equal(1, count(notified(c4), "ON"))
				env.OnDriverDestroyed("DIT_UPDATING")
			end)

		it("sends POWER_OFF to an Eco TV its remote turned on while vz.address still withholds it (#43)", function()
			local env, _, tv = start({ ["TV Address"] = TV_IP }, { paired = true,
				tv = { power_mode_menu = "Eco Mode" } })
			tv.run(3000)
			assert.equal("On", env.Properties["Power State"])
			tv.power, tv.silent = 0, true -- off by its remote, in Eco: silent
			tv.run(30000)
			assert.equal("Standby", env.Properties["Power State"])
			tv.power, tv.silent = 1, false -- on by its remote: vz.address re-checks once a minute
			tv.run(5000)
			assert.equal("Standby", env.Properties["Power State"], "not seen yet")
			env.ReceivedFromProxy(PROXY, "OFF", {})
			tv.run(5000)
			assert.same({ "11,0" }, tv.keys, "the OFF reached the TV")
			assert.equal(0, tv.power)
			assert.matches("^Turned off in %d+ s$", env.Properties["Last Action"])
			assert.equal("Standby", env.Properties["Power State"])
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("resumes an OFF an update cut short in the shutdown: no ON, no shutdown mute, no outside event (#41)",
			function()
				local env, c4, tv = start({ ["TV Address"] = TV_IP }, { paired = true,
					tv = { power_mode_menu = "Eco Mode", eco_off = true } })
				tv.run(3000)
				local mark, events = #c4.proxy_messages(PROXY), #c4.events_fired
				env.ReceivedFromProxy(PROXY, "OFF", {})
				tv.run(300)
				assert.same({ "11,0" }, tv.keys)
				assert.equal("On", tv.mute, "the TV mutes itself as it shuts down")
				env.OnDriverLateInit("DIT_UPDATING") -- an update in place, 0.3 s into the shutdown
				assert.equal("Power-off resumed after the update", env.Properties["Last Action"])
				tv.run(30000)
				assert.same({ "11,0" }, tv.keys, "no second key")
				local told = notified(c4, mark)
				assert.equal(0, count(told, "ON"), "the TV shutting down is no outside ON")
				local mute -- what the proxy holds last (a proxy check may nudge the opposite first)
				for i, m in ipairs(c4.proxy_messages(PROXY)) do
					if i > mark and m[1] == "MUTE_CHANGED" then
						mute = m[2].MUTE
					end
				end
				assert.is_not.equal("True", mute, "the shutdown mute is not told")
				assert.equal("OFF", told[#told])
				assert.equal(1, fired_since(c4, events, EVENT.powered_off))
				assert.equal(0, fired_since(c4, events, EVENT.turned_off_outside))
				assert.equal(0, fired_since(c4, events, EVENT.mute_changed))
				assert.equal("Standby", env.Properties["Power State"])
				env.OnDriverDestroyed("DIT_UPDATING")
			end)
	end)
end)
