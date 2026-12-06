-- vz/actions.lua: the Composer actions of docs/v1-design.md §4 and the TV's
-- settings menu behind three of them and four programming commands (the
-- menu catalogue: probe, choices, writes read back, menu actions). Runs on
-- plain stubs for the owners (vz.address, vz.pairing), the client and the
-- rows, with the real vz.proto; TV answers use the placeholders of the
-- client contract §1.9. Also holds the XML of docs/driver-xml-surface.md (and
-- of driver.xml, once it declares <actions>) to the table.
local actions_mod = require("vz.actions")

local TOKEN = "Zx-TEST-TOKEN-NOT-REAL"
local SERIAL = "VIZTEST0000000A"
local MAC = "00:00:5E:00:53:B1"
local HOST = "10.0.2.160"

local function recording_log()
	local log = { lines = {} }
	for _, level in ipairs({ "debug", "info", "warn", "error", "always" }) do
		log[level] = function(fmt, ...)
			local ok, msg = pcall(string.format, fmt, ...)
			table.insert(log.lines, level .. ": " .. (ok and msg or tostring(fmt)))
		end
	end
	function log.text()
		return table.concat(log.lines, "\n")
	end
	return log
end

local function memory_persist(values)
	local store = { values = values or {} }
	store.get = function(key) return store.values[key] end
	store.set = function(key, value) store.values[key] = value end
	return store
end

local function item(t)
	return { ok = true, kind = "ok", items = { t } }
end

local NOT_FOUND = { ok = false, kind = "not_found", code = 404 }
local D = "/menu_native/dynamic/tv_settings/"
local S = "/menu_native/static/tv_settings/"

-- The menus of a TV like the E65 might answer them (shapes of R§1.4, R§8).
local function tv_menus()
	return {
		[D .. "system/power_mode"] = item({ CNAME = "power_mode", TYPE = "T_LIST_V1", VALUE = "Eco Mode", HASHVAL = 11 }),
		[S .. "system/power_mode"] = item({ CNAME = "power_mode", ELEMENTS = { "Eco Mode", "Quick Start" } }),
		[D .. "admin_and_privacy/soft_power_cycle"] = item({ CNAME = "soft_power_cycle", TYPE = "T_ACTION_V1",
			HASHVAL = 12 }),
		[D .. "timers/sleep_timer"] = item({ CNAME = "sleep_timer", TYPE = "T_LIST_X_V1", VALUE = "Off", HASHVAL = 13,
			ELEMENTS = { "Off", "30 Minutes", "60 Minutes" } }),
		[D .. "timers/blank_screen"] = item({ CNAME = "blank_screen", TYPE = "T_ACTION_V1", HASHVAL = 14 }),
		[D .. "picture/picture_mode"] = item({ CNAME = "picture_mode", TYPE = "T_LIST_V1", VALUE = "Standard",
			HASHVAL = 15 }),
		[S .. "picture/picture_mode"] = item({ CNAME = "picture_mode", ELEMENTS = { "Standard", "Calibrated", "Game" } }),
		[D .. "audio/bass"] = item({ CNAME = "bass", TYPE = "T_VALUE_V1", VALUE = 0, HASHVAL = 16 }),
		[S .. "audio/bass"] = item({ CNAME = "bass", MINIMUM = -12, MAXIMUM = 12 }),
		[D .. "audio/balance"] = item({ CNAME = "balance", TYPE = "T_VALUE_ABS_V1", VALUE = 0, HASHVAL = 17,
			MINIMUM = -50, MAXIMUM = 50 }),
	}
end

local function device_info_result()
	return { ok = true, kind = "ok", ms = 42, items = { { VALUE = {
		MODEL_NAME = "E65-E1", API_VERSION = "2.3.0-2125.0003", CAST_NAME = "Room A TV",
		SYSTEM_INFO = { SERIAL_NUMBER = "VIZTEST0000000A", DIID = "00000000-0000-4000-8000-0000000000B1",
			VERSION = "11.0.0-test" },
	} } } }
end

-- A client stub answering from `menus` by path (absent: not_found), with
-- overrides by descriptor name; sets answer `set_answer(put)` (default ok).
local function stub_client(opts)
	opts = opts or {}
	local c = { requests = {}, sets = {}, presses = {}, menus = opts.menus or tv_menus(), by_name = opts.by_name or {},
		is_paired = opts.paired ~= false, lost = opts.auth_lost == true }
	function c:request(desc, done)
		self.requests[#self.requests + 1] = desc
		local answer = self.by_name[desc.name]
		if type(answer) == "function" then
			answer = answer(desc)
		end
		answer = answer or self.menus[desc.path] or NOT_FOUND
		if done then done(answer) end
		return true
	end
	function c:set(builder, read_desc, set_opts, done)
		local put = builder(99)
		self.sets[#self.sets + 1] = { put = put, read = read_desc, opts = set_opts }
		local answer = opts.set_answer and opts.set_answer(put, set_opts) or { ok = true, kind = "ok" }
		if done then done(answer) end
		return true
	end
	function c:paired() return self.is_paired end
	function c:auth_lost() return self.lost end
	function c:reachable() return true end
	function c:busy() return false end
	function c:queued() return 0 end
	return c
end

local function stub_rows()
	local r = { actions = {}, modes = {}, inputs_refreshed = 0, shown = {} }
	function r:last_action(text) self.actions[#self.actions + 1] = text end
	function r:last() return self.actions[#self.actions] end
	function r:power_mode(value, found) self.modes[#self.modes + 1] = { value, found } end
	function r:refresh_inputs() self.inputs_refreshed = self.inputs_refreshed + 1 end
	function r:get(name) return self.shown[name] end
	return r
end

local function stub_programming()
	local p = { modes = {} }
	function p:power_mode(value) self.modes[#self.modes + 1] = value or "nil" end
	function p:vars() return { POWER = "1", INPUT = "hdmi1", APP = "Netflix" } end
	function p:counts() return { fired = 3, last = "Input Changed" } end
	return p
end

local function setup(opts)
	opts = opts or {}
	local log = recording_log()
	local rows = stub_rows()
	local programming = stub_programming()
	local client = opts.client or stub_client(opts)
	local persist = opts.persist or memory_persist()
	local clock = { now = 1000000 }
	local a = actions_mod.new({
		log = log, rows = rows, programming = programming, client = client, persist = persist,
		address = opts.address, pairing = opts.pairing, poller = opts.poller,
		now_ms = function() return clock.now end,
		device_info = opts.device_info,
		driver_version = function() return "42" end,
		os_version = function() return "3.4.3" end,
		on_refresh = opts.on_refresh,
	})
	return a, rows, client, log, persist, programming, clock
end

local function read_file(path)
	local f = io.open(path, "r")
	if not f then return nil end
	local text = f:read("*a")
	f:close()
	return text
end

local function parse_actions(xml)
	local out = {}
	local body = xml:match("<actions>(.-)</actions>") or ""
	for a in body:gmatch("<action>(.-)</action>") do
		local entry = { name = a:match("<name>(.-)</name>"), command = a:match("<command>(.-)</command>"),
			sort_order = tonumber(a:match("<sort_order>(.-)</sort_order>")), params = {} }
		for p in (a:match("<params>(.-)</params>") or ""):gmatch("<param>(.-)</param>") do
			local items = {}
			for it in (p:match("<items>(.-)</items>") or ""):gmatch("<item>(.-)</item>") do
				items[#items + 1] = it
			end
			entry.params[#entry.params + 1] = { name = p:match("<name>(.-)</name>"), type = p:match("<type>(.-)</type>"),
				items = items, default = p:match("<default>(.-)</default>") }
		end
		out[#out + 1] = entry
	end
	return out
end

local function check_actions_xml(xml, where)
	local parsed = parse_actions(xml)
	assert.are.equal(#actions_mod.ACTIONS, #parsed, where)
	for i, a in ipairs(actions_mod.ACTIONS) do
		local x = parsed[i]
		assert.are.equal(a.name, x.name, where)
		assert.are.equal(a.name, x.command, where)
		assert.are.equal(i - 1, x.sort_order, where)
		assert.are.equal(#(a.params or {}), #x.params, where .. " " .. a.name)
		for j, p in ipairs(a.params or {}) do
			assert.are.equal(p.name, x.params[j].name, where)
			assert.are.equal(p.type, x.params[j].type, where)
			assert.are.same(p.items or {}, x.params[j].items, where)
			assert.are.equal(p.default, x.params[j].default, where)
		end
	end
end

describe("vz.actions", function()
	it("loads without touching C4", function()
		local saved_c4, saved_mod = rawget(_G, "C4"), package.loaded["vz.actions"]
		rawset(_G, "C4", setmetatable({}, { __index = function(_, k) error("C4." .. tostring(k) .. " read at load") end }))
		package.loaded["vz.actions"] = nil
		local ok, err = pcall(require, "vz.actions")
		rawset(_G, "C4", saved_c4)
		package.loaded["vz.actions"] = saved_mod
		assert.is_true(ok, err)
	end)

	it("has the actions of §4 in their order", function()
		local want = { "Find TV", "Pair TV", "Enter PIN", "Cancel Pairing", "Forget Pairing", "Use This Address",
			"Use Quick Start Mode", "Use Last Input At Power On", "Restart TV", "Refresh", "Test Connection",
			"Diagnostics" }
		assert.are.equal(#want, #actions_mod.ACTIONS)
		for i, name in ipairs(want) do
			assert.are.equal(name, actions_mod.ACTIONS[i].name)
		end
	end)

	describe("the XML", function()
		it("of docs/driver-xml-surface.md matches the table", function()
			local doc = assert(read_file("docs/driver-xml-surface.md"))
			local parts = {}
			for fence in doc:gmatch("```xml\n(.-)```") do
				if not fence:find("...", 1, true) then
					parts[#parts + 1] = fence
				end
			end
			check_actions_xml(table.concat(parts, "\n"), "driver-xml-surface.md")
		end)

		it("of driver.xml matches it too, once it declares <actions>", function()
			local xml = read_file("src/vizio_smartcast/driver.xml")
			if not (xml and xml:find("<actions>", 1, true)) then
				return
			end
			check_actions_xml(xml, "driver.xml")
		end)
	end)

	it("registers each action under its name with _ for spaces", function()
		local a = setup()
		local dispatch = { actions = {} }
		a:register(dispatch)
		for _, entry in ipairs(actions_mod.ACTIONS) do
			assert.is_function(dispatch.actions[(entry.name:gsub(" ", "_"))], entry.name)
		end
	end)

	describe("pairing actions", function()
		local function stub_pairing()
			local p = { calls = {} }
			function p:start() self.calls[#self.calls + 1] = "start"; return true end
			function p:enter_pin(pin) self.calls[#self.calls + 1] = "pin " .. pin; return false, "Wrong PIN: run Pair TV" end
			function p:cancel() self.calls[#self.calls + 1] = "cancel"; return true, "Pairing cancelled" end
			function p:forget() self.calls[#self.calls + 1] = "forget"; return true, "Pairing forgotten" end
			return p
		end

		it("start, enter the PIN, cancel and forget through vz.pairing", function()
			local pairing = stub_pairing()
			local a, rows = setup({ pairing = pairing })
			a:run("Pair TV")
			assert.are.equal("Pair TV: asking the TV for a PIN", rows:last())
			a:run("Enter_PIN", { PIN = " 0123 " })
			assert.are.equal("Wrong PIN: run Pair TV", rows:last())
			a:run("Cancel Pairing")
			assert.are.equal("Pairing cancelled", rows:last())
			a:run("Forget Pairing", { Confirm = "Yes, forget" })
			assert.are.equal("Pairing forgotten", rows:last())
			assert.are.same({ "start", "pin 0123", "cancel", "forget" }, pairing.calls)
		end)

		it("refuses a PIN that is no digits, and never logs a PIN", function()
			local pairing = stub_pairing()
			local a, rows, _, log = setup({ pairing = pairing })
			a:run("Enter PIN", { PIN = "12a4" })
			assert.are.equal("Enter PIN: type the digits on the TV", rows:last())
			a:run("Enter PIN", { PIN = "4821" })
			assert.are.same({ "pin 4821" }, pairing.calls)
			assert.is_nil(log.text():find("4821", 1, true))
		end)

		it("forgets only on Yes, forget (or with no Confirm parameter at all)", function()
			local pairing = stub_pairing()
			local a, rows = setup({ pairing = pairing })
			a:run("Forget Pairing", { Confirm = "No" })
			assert.are.equal("Forget Pairing: pick Yes, forget", rows:last())
			assert.are.same({}, pairing.calls)
			a:run("Forget Pairing", {})
			assert.are.same({ "forget" }, pairing.calls)
		end)

		it("says when vz.pairing is not there yet", function()
			local a, rows = setup()
			a:run("Pair TV")
			assert.are.equal("Pair TV: not available yet", rows:last())
		end)
	end)

	describe("address actions", function()
		it("Find TV searches through vz.address and shows its answer", function()
			local address = {}
			function address:find(done) done({}, "Find TV: found one TV; run Pair TV") end
			local a, rows = setup({ address = address })
			a:run("Find TV")
			assert.are.same({ "Find TV: searching the network", "Find TV: found one TV; run Pair TV" }, rows.actions)
		end)

		it("Use This Address takes an IPv4 address, or empty for the only TV found", function()
			local used = {}
			local address = {}
			function address:use(ip, done)
				used[#used + 1] = ip or "only"
				done(true, "Using the TV at " .. tostring(ip or "the one found"))
			end
			local a, rows = setup({ address = address })
			a:run("Use This Address", { Address = " " .. HOST .. " " })
			a:run("Use This Address", { Address = "" })
			a:run("Use This Address", { Address = "10.0.2.999" })
			assert.are.same({ HOST, "only" }, used)
			assert.are.equal("Use This Address: type an IPv4 address", rows:last())
		end)

		it("validates IPv4 addresses and PINs", function()
			assert.are.equal("10.0.2.160", actions_mod.ipv4("10.0.2.160"))
			assert.is_nil(actions_mod.ipv4("10.0.2"))
			assert.is_nil(actions_mod.ipv4("10.0.2.256"))
			assert.is_nil(actions_mod.ipv4("tv.local"))
			assert.are.equal("0123", actions_mod.pin("0 1 2 3"))
			assert.is_nil(actions_mod.pin("123"))
			assert.is_nil(actions_mod.pin("123456789"))
		end)
	end)

	describe("probe", function()
		it("reads each feature's item, its choices and range, tries the next path on 404", function()
			local a, rows, client, _, persist, programming = setup()
			local result
			a:probe(false, function(ok, kind) result = { ok, kind } end)
			assert.are.same({ true }, result)
			local pm = a:menu("power_mode")
			assert.are.equal("system/power_mode", pm.path)
			assert.are.equal("Eco Mode", pm.value)
			assert.are.same({ "Eco Mode", "Quick Start" }, pm.elements)
			assert.is_false(a:menu("input_at_power_on").found)
			assert.are.equal("admin_and_privacy/soft_power_cycle", a:menu("restart").path)
			assert.are.same({ "Off", "30 Minutes", "60 Minutes" }, a:menu_options("sleep_timer"))
			assert.are.same({ "Standard", "Calibrated", "Game" }, a:menu_options("picture_mode"))
			assert.are.same({ -12, 12 }, { a:menu("bass").min, a:menu("bass").max })
			assert.is_false(a:menu("treble").found)
			assert.are.same({ -50, 50 }, { a:menu("balance").min, a:menu("balance").max })
			-- the dynamic item had the choices (sleep timer) or the range (balance): no static read
			for _, desc in ipairs(client.requests) do
				assert.is_nil(desc.path:find("static/tv_settings/timers/sleep_timer", 1, true))
				assert.is_nil(desc.path:find("static/tv_settings/audio/balance", 1, true))
			end
			assert.are.same({ { "Eco Mode", true } }, rows.modes)
			assert.are.same({ "Eco Mode" }, programming.modes)
			local saved = persist.values[actions_mod.MENUS_KEY]
			assert.is_true(saved.power_mode.found)
			assert.is_nil(saved.power_mode.value)
			assert.is_false(saved.treble.found)
		end)

		it("reads only GETs, and never writes while probing", function()
			local a, _, client = setup()
			a:probe(true)
			for _, desc in ipairs(client.requests) do
				assert.are.equal("GET", desc.method)
			end
			assert.are.same({}, client.sets)
		end)

		it("reads again at most hourly unless forced", function()
			local a, _, client, _, _, _, clock = setup()
			a:probe(false)
			local n = #client.requests
			a:probe(false)
			assert.are.equal(n, #client.requests)
			clock.now = clock.now + actions_mod.PROBE_MIN_MS
			a:probe(false)
			assert.is_true(#client.requests > n)
			n = #client.requests
			a:probe(true)
			assert.is_true(#client.requests > n)
		end)

		it("stops at a failure that is no 404 and keeps what it knew", function()
			local client = stub_client()
			local a = setup({ client = client })
			a:probe(true)
			client.by_name["menu_get:system/power_mode"] = { ok = false, kind = "timeout" }
			local result
			a:probe(true, function(ok, kind) result = { ok, kind } end)
			assert.are.same({ false, "timeout" }, result)
			assert.are.equal("system/power_mode", a:menu("power_mode").path)
			assert.is_true(a:menu("sleep_timer").found)
		end)

		it("needs a pairing", function()
			local a, _, client = setup({ paired = false })
			local result
			a:probe(true, function(ok, kind) result = { ok, kind } end)
			assert.are.same({ false, "unpaired" }, result)
			assert.are.same({}, client.requests)
		end)

		it("runs when the TV first comes on, then only rereads the power mode", function()
			local a, rows, client = setup()
			a:on_change("power", false)
			assert.are.same({}, client.requests)
			a:on_change("power", true)
			local n = #client.requests
			assert.is_true(n > 5)
			client.menus[D .. "system/power_mode"] = item({ CNAME = "power_mode", VALUE = "Quick Start" })
			a:on_change("power", true)
			assert.are.equal(n + 1, #client.requests)
			assert.are.same({ "Quick Start", true }, rows.modes[#rows.modes])
			assert.are.equal("Quick Start", a:power_mode_setting())
		end)

		it("keeps what it found across a restart, without values, checked field by field", function()
			local persist = memory_persist()
			local a = setup({ persist = persist })
			a:probe(true)
			local b = setup({ persist = persist })
			assert.are.same({ "Off", "30 Minutes", "60 Minutes" }, b:menu_options("sleep_timer"))
			assert.is_nil(b:menu("power_mode").value)
			persist.values[actions_mod.MENUS_KEY] = { power_mode = { found = true, path = "network/wifi" },
				sleep_timer = { found = "yes" }, bass = "x" }
			local c = setup({ persist = persist })
			assert.is_nil(c:menu("power_mode"))
			assert.is_nil(c:menu("sleep_timer"))
			assert.is_nil(c:menu("bass"))
		end)

		it("offers deviceinfo's picture modes before the menu is read", function()
			local a = setup({ device_info = function() return { picture_modes = { "Vivid", "Calibrated" } } end })
			assert.are.same({ "Vivid", "Calibrated" }, a:menu_options("picture_mode"))
			assert.is_nil(a:menu_options("sleep_timer"))
		end)
	end)

	describe("restart by its name (the E65-E1's System > Reboot TV, 2026-12-06)", function()
		local TIMEOUT = { ok = false, kind = "timeout" }
		local REBOOT = { CNAME = "reboot_tv", NAME = "Reboot TV", TYPE = "T_ACTION_V1" }

		local function listing(items)
			return { ok = true, kind = "ok", items = items }
		end

		-- tv_menus without any fixed restart path, its System menu listed as
		-- the E65 shows it: Reboot TV first, then decoys.
		local function e65_menus(system_items)
			local menus = tv_menus()
			menus[D .. "admin_and_privacy/soft_power_cycle"] = nil
			menus[S .. "system"] = listing(system_items or {
				REBOOT,
				{ CNAME = "check_for_updates", NAME = "Check for Updates", TYPE = "T_ACTION_V1" },
				{ CNAME = "power_mode", NAME = "Power Mode", TYPE = "T_LIST_V1" },
				{ CNAME = "reset_and_admin", NAME = "Reset & Admin", TYPE = "T_MENU_V1" },
			})
			menus[D .. "system/reboot_tv"] = item({ CNAME = "reboot_tv", NAME = "Reboot TV", TYPE = "T_ACTION_V1",
				HASHVAL = 21 })
			return menus
		end

		local function read_paths(client)
			local out = {}
			for _, desc in ipairs(client.requests) do
				out[desc.path] = (out[desc.path] or 0) + 1
			end
			return out
		end

		local function probe(a)
			local result
			a:probe(true, function(ok, kind) result = { ok, kind } end)
			return result
		end

		it("finds Reboot TV in System when no fixed path answers, records it like one, and fires it", function()
			local a, rows, client, _, persist = setup({ menus = e65_menus() })
			assert.are.same({ true }, probe(a))
			local e = a:menu("restart")
			assert.is_true(e.found)
			assert.are.equal("system/reboot_tv", e.path)
			assert.are.equal("T_ACTION_V1", e.type)
			local read = read_paths(client)
			for _, p in ipairs({ "system/soft_power_cycle", "admin_and_privacy/soft_power_cycle", "support/restart_tv",
				"system/reboot_tv" }) do
				assert.are.equal(1, read[D .. p], p)
			end
			assert.are.equal(1, read[S .. "system"])
			assert.is_nil(read[D .. "system"])   -- the static listing named it
			assert.is_nil(read[D .. "system/check_for_updates"])
			assert.are.same({}, client.sets)
			local found_line
			for _, line in ipairs(a:diagnostics()) do
				if line:find("^menu restart:") then
					found_line = line
				end
			end
			assert.are.equal("menu restart: system/reboot_tv, T_ACTION_V1", found_line)
			assert.are.equal("Reboot TV", persist.values[actions_mod.MENUS_KEY].restart.name)
			a:run("Restart TV")
			assert.are.equal(1, #client.sets)
			assert.are.equal(D .. "system/reboot_tv", client.sets[1].put.path)
			assert.are.same({ REQUEST = "ACTION", HASHVAL = 99 }, client.sets[1].put.body)
			assert.are.equal("Restart TV: the TV is restarting", rows:last())
			local b = setup({ persist = persist, menus = e65_menus() })
			assert.are.equal("system/reboot_tv", b:menu("restart").path)
		end)

		it("reads the dynamic listing when the static one names no such item, then Admin & Privacy and Support", function()
			local menus = e65_menus()
			menus[S .. "system"] = nil
			menus[D .. "system"] = listing({ REBOOT })
			local a, _, client = setup({ menus = menus })
			assert.are.same({ true }, probe(a))
			assert.are.equal("system/reboot_tv", a:menu("restart").path)
			local read = read_paths(client)
			for _, m in ipairs({ "system", "admin_and_privacy", "support" }) do
				assert.are.equal(1, read[S .. m], m)
				assert.are.equal(1, read[D .. m], m)
			end

			local support = e65_menus()
			support[S .. "system"] = nil
			support[D .. "support"] = listing({ { CNAME = "restart_now", NAME = " restart tv ", TYPE = "T_ACTION_V1" } })
			support[D .. "support/restart_now"] = item({ CNAME = "restart_now", NAME = "Restart TV", TYPE = "T_ACTION_V1" })
			local c = setup({ menus = support })
			probe(c)
			assert.are.equal("support/restart_now", c:menu("restart").path)
		end)

		it("never adopts a decoy: a reset, factory, clear, update, delete or erase, a partial name, no action", function()
			local decoys = {
				{ CNAME = "factory_reset", NAME = "Reset TV to Factory Settings", TYPE = "T_ACTION_V1" },
				{ CNAME = "factory_reset", NAME = "Restart", TYPE = "T_ACTION_V1" },
				{ CNAME = "reboot_clear", NAME = "Reboot", TYPE = "T_ACTION_V1" },
				{ CNAME = "restart_update", NAME = "Restart TV", TYPE = "T_ACTION_V1" },
				{ CNAME = "erase_and_restart", NAME = "restart", TYPE = "T_ACTION_V1" },
				{ CNAME = "delete_reboot", NAME = "REBOOT", TYPE = "T_ACTION_V1" },
				{ CNAME = "system_reset", NAME = "Soft Power Cycle", TYPE = "T_ACTION_V1" },
				{ CNAME = "check_for_updates", NAME = "Check for Updates", TYPE = "T_ACTION_V1" },
				{ CNAME = "reboot_tv_now", NAME = "Reboot TV now", TYPE = "T_ACTION_V1" },
				{ CNAME = "tv_reboot", NAME = "TV Reboot", TYPE = "T_ACTION_V1" },
				{ CNAME = "reboot_tv", NAME = "Rebooot TV", TYPE = "T_ACTION_V1" },
				{ CNAME = "reboot_reset", NAME = "Reboot & Reset", TYPE = "T_ACTION_V1" },
				{ CNAME = "reboot_tv", NAME = "Reboot TV", TYPE = "T_MENU_V1" },
				{ CNAME = "reboot_tv", NAME = "Reboot TV", TYPE = "T_LIST_V1" },
				{ CNAME = "reboot_tv", NAME = "Reboot TV" },
				{ CNAME = "reboot_tv", TYPE = "T_ACTION_V1" },
				{ CNAME = "../reboot", NAME = "Reboot TV", TYPE = "T_ACTION_V1" },
				{ NAME = "Reboot TV", TYPE = "T_ACTION_V1" },
				{ CNAME = "reset_and_admin", NAME = "Reset & Admin", TYPE = "T_MENU_V1" },
			}
			for _, decoy in ipairs(decoys) do
				local menus = e65_menus({ decoy, { CNAME = "power_mode", NAME = "Power Mode", TYPE = "T_LIST_V1" } })
				menus[D .. "system"] = listing({ decoy })
				menus[D .. "system/reboot_tv"] = nil
				if type(decoy.CNAME) == "string" then
					menus[D .. "system/" .. decoy.CNAME] = item(decoy)
				end
				local a, rows, client = setup({ menus = menus })
				local where = tostring(decoy.CNAME) .. " " .. tostring(decoy.NAME) .. " " .. tostring(decoy.TYPE)
				assert.are.same({ true }, probe(a), where)
				assert.is_false(a:menu("restart").found, where)
				assert.is_false((actions_mod.restart_rule(decoy)), where)
				if type(decoy.CNAME) == "string" then
					assert.is_nil(read_paths(client)[D .. "system/" .. decoy.CNAME], where)
				end
				a:run("Restart TV")
				assert.are.equal("Restart TV: not offered by this TV", rows:last(), where)
				assert.are.same({}, client.sets, where)
			end
		end)

		it("adopts none when two items are named as a restart, in one menu or across menus, and logs it", function()
			local two = e65_menus({ REBOOT, { CNAME = "restart", NAME = "Restart", TYPE = "T_ACTION_V1" } })
			local a, _, client, log = setup({ menus = two })
			assert.are.same({ true }, probe(a))
			assert.is_false(a:menu("restart").found)
			assert.is_nil(read_paths(client)[D .. "system/reboot_tv"])
			assert.is_truthy(log.text():find("2 items named as a restart, so none is used", 1, true))

			local across = e65_menus()
			across[D .. "support"] = listing({ { CNAME = "restart_now", NAME = "Restart TV", TYPE = "T_ACTION_V1" } })
			local b = setup({ menus = across })
			probe(b)
			assert.is_false(b:menu("restart").found)

			-- one of the two a decoy: still none
			local with_decoy = e65_menus({ REBOOT, { CNAME = "factory_reset", NAME = "Restart", TYPE = "T_ACTION_V1" } })
			local c = setup({ menus = with_decoy })
			probe(c)
			assert.is_false(c:menu("restart").found)
		end)

		it("lets a fixed path win when one answers, without reading any listing", function()
			for _, fixed in ipairs({ "system/soft_power_cycle", "admin_and_privacy/soft_power_cycle", "support/restart_tv" }) do
				local menus = e65_menus()
				menus[D .. fixed] = item({ CNAME = fixed:match("([^/]+)$"), TYPE = "T_ACTION_V1", HASHVAL = 22 })
				local a, _, client = setup({ menus = menus })
				probe(a)
				assert.are.equal(fixed, a:menu("restart").path)
				local read = read_paths(client)
				for _, m in ipairs({ "system", "admin_and_privacy", "support" }) do
					assert.is_nil(read[S .. m], fixed)
					assert.is_nil(read[D .. m], fixed)
				end
				assert.is_nil(read[D .. "system/reboot_tv"], fixed)
			end
		end)

		it("leaves restart not offered when a listing or the item cannot be read, and reads the rest", function()
			local client = stub_client({ menus = e65_menus(),
				by_name = { ["menu_static:system"] = TIMEOUT, ["menu_get:system"] = TIMEOUT } })
			local a, rows = setup({ client = client })
			assert.are.same({ true }, probe(a))
			assert.is_false(a:menu("restart").found)
			assert.is_true(a:menu("sleep_timer").found)
			assert.is_true(a:menu("bass").found)
			a:run("Restart TV")
			assert.are.equal("Restart TV: not offered by this TV", rows:last())
			assert.are.same({}, client.sets)

			local item_fails = stub_client({ menus = e65_menus(), by_name = { ["menu_get:system/reboot_tv"] = TIMEOUT } })
			local b = setup({ client = item_fails })
			assert.are.same({ true }, probe(b))
			assert.is_false(b:menu("restart").found)

			local gone = e65_menus()
			gone[D .. "system/reboot_tv"] = nil
			local c = setup({ menus = gone })
			probe(c)
			assert.is_false(c:menu("restart").found)
		end)

		it("keeps the path an earlier search found while a listing cannot be read, drops it once it is gone", function()
			local client = stub_client({ menus = e65_menus() })
			local a = setup({ client = client })
			probe(a)
			assert.are.equal("system/reboot_tv", a:menu("restart").path)
			client.by_name["menu_static:system"] = TIMEOUT
			client.by_name["menu_get:system"] = TIMEOUT
			assert.are.same({ true }, probe(a))
			assert.are.equal("system/reboot_tv", a:menu("restart").path)
			client.by_name["menu_static:system"] = nil
			client.by_name["menu_get:system"] = nil
			client.menus[S .. "system"] = listing({ { CNAME = "power_mode", NAME = "Power Mode", TYPE = "T_LIST_V1" } })
			probe(a)
			assert.is_false(a:menu("restart").found)
		end)

		it("keeps a found path across a restart only when it still passes the rule", function()
			local function loaded(entry)
				local b = setup({ persist = memory_persist({ [actions_mod.MENUS_KEY] = { restart = entry } }) })
				return b:menu("restart")
			end
			local good = loaded({ found = true, path = "system/reboot_tv", type = "T_ACTION_V1", name = "Reboot TV" })
			assert.are.equal("system/reboot_tv", good.path)
			assert.is_nil(loaded({ found = true, path = "system/factory_reset", type = "T_ACTION_V1", name = "Restart" }))
			assert.is_nil(loaded({ found = true, path = "network/reboot_tv", type = "T_ACTION_V1", name = "Reboot TV" }))
			assert.is_nil(loaded({ found = true, path = "system/reboot_tv", type = "T_ACTION_V1", name = "Reset" }))
			assert.is_nil(loaded({ found = true, path = "system/reboot_tv", type = "T_ACTION_V1" }))
			assert.is_nil(loaded({ found = true, path = "system/reboot_tv", type = "T_MENU_V1", name = "Reboot TV" }))
			assert.is_nil(loaded({ found = true, path = "system/a/reboot_tv", type = "T_ACTION_V1", name = "Reboot TV" }))
			assert.are.equal("support/restart_tv", loaded({ found = true, path = "support/restart_tv" }).path)
		end)

		it("has the rule: exact names, trimmed and in any case, of an action with a plain CNAME", function()
			for _, name in ipairs({ "Reboot TV", "  reboot tv ", "RESTART TV", "Reboot", "restart", "Soft Power Cycle" }) do
				assert.is_true((actions_mod.restart_rule({ CNAME = "reboot_tv", NAME = name, TYPE = "T_ACTION_V1" })), name)
			end
			assert.is_true((actions_mod.restart_rule({ cname = "reboot_tv", name = "Reboot TV", type = "t_action_v1" })))
			for _, name in ipairs({ "Reboot TV now", "Reboot the TV", "Reboot  TV", "Reboo", "TV", "", "Restart TV?" }) do
				assert.is_false((actions_mod.restart_rule({ CNAME = "reboot_tv", NAME = name, TYPE = "T_ACTION_V1" })), name)
			end
			for _, word in ipairs(actions_mod.NEVER_ADOPT) do
				local ok, why = actions_mod.restart_rule({ CNAME = "reboot_" .. word:upper(), NAME = "Reboot TV",
					TYPE = "T_ACTION_V1" })
				assert.is_false(ok, word)
				assert.are.equal("it mentions " .. word, why)
			end
			assert.is_false((actions_mod.restart_rule(nil)))
			assert.is_false((actions_mod.restart_rule({ CNAME = 7, NAME = "Reboot", TYPE = "T_ACTION_V1" })))
		end)
	end)

	describe("the E65-E1's Reset & Admin > Reboot TV (service_reset, hardware 2026-12-06)", function()
		local PATH = "system/reset_and_admin/service_reset"

		local function menus_with(name)
			local menus = tv_menus()
			menus[D .. "admin_and_privacy/soft_power_cycle"] = nil
			menus[D .. PATH] = item({ CNAME = "service_reset", NAME = name, TYPE = "T_ACTION_V1", HASHVAL = 21 })
			return menus
		end

		local function probe(a)
			local result
			a:probe(true, function(ok, kind) result = { ok, kind } end)
			return result
		end

		it("adopts it while the TV names it Reboot TV, and fires it after reading the name again", function()
			local menus = menus_with("Reboot TV")
			local a, _, client = setup({ menus = menus })
			assert.are.same({ true }, probe(a))
			assert.are.equal(PATH, a:menu("restart").path)
			local before = #client.requests
			a:run("Restart TV")
			local reread = false
			for k = before + 1, #client.requests do
				if client.requests[k].path == D .. PATH then
					reread = true
				end
			end
			assert.is_true(reread)
			assert.are.equal(1, #client.sets)
			assert.are.equal(D .. PATH, client.sets[1].put.path)
		end)

		it("does not adopt it under any other name", function()
			for _, name in ipairs({ "Reset TV", "Reset to Factory Settings", "Reboot TV and Reset", "" }) do
				local a, _, client = setup({ menus = menus_with(name) })
				probe(a)
				assert.are_not.equal(PATH, a:menu("restart").path, name)
				a:run("Restart TV")
				assert.are.same({}, client.sets, name)
			end
		end)

		it("sends nothing when the item no longer reads as Reboot TV at the moment of firing", function()
			local menus = menus_with("Reboot TV")
			local a, _, client = setup({ menus = menus })
			probe(a)
			assert.are.equal(PATH, a:menu("restart").path)
			menus[D .. PATH] = item({ CNAME = "service_reset", NAME = "Reset to Factory Settings", TYPE = "T_ACTION_V1",
				HASHVAL = 22 })
			a:run("Restart TV")
			assert.are.same({}, client.sets)
		end)
	end)

	describe("menu writes", function()
		it("write a choice in the TV's own spelling, read back", function()
			local a, _, client = setup()
			a:probe(true)
			local result
			a:menu_set("sleep_timer", "30 minutes", function(ok, v) result = { ok, v } end)
			assert.are.same({ true, "30 Minutes" }, result)
			local s = client.sets[1]
			assert.are.equal(D .. "timers/sleep_timer", s.put.path)
			assert.are.same({ REQUEST = "MODIFY", VALUE = "30 Minutes", HASHVAL = 99 }, s.put.body)
			assert.are.equal(D .. "timers/sleep_timer", s.read.path)
			assert.is_true(s.opts.expect("30 Minutes"))
			assert.is_false(s.opts.expect("Off"))
		end)

		it("refuse a value outside the TV's list or range, a range unknown, and a feature absent", function()
			local client = stub_client()
			client.menus[S .. "audio/bass"] = nil
			local a = setup({ client = client })
			a:probe(true)
			local said = {}
			local function note(ok, why) said[#said + 1] = { ok, why } end
			a:menu_set("sleep_timer", "45 minutes", note)
			a:menu_set("balance", 60, note)
			a:menu_set("bass", 3, note)
			a:menu_set("treble", 1, note)
			a:menu_set("restart", "x", note)
			assert.are.same({
				{ false, "not one of the TV's options" },
				{ false, "from -50 to 50" },
				{ false, "the TV's range is unknown" },
				{ false, "not offered by this TV" },
				{ false, "not a setting the driver writes" },
			}, said)
			assert.are.same({}, client.sets)
		end)

		it("say when the catalogue was never read or the TV is not paired", function()
			local a = setup()
			local said
			a:menu_set("sleep_timer", "Off", function(ok, why) said = { ok, why } end)
			assert.are.same({ false, "not read yet: run Refresh" }, said)
			local b = setup({ paired = false, persist = memory_persist({ [actions_mod.MENUS_KEY] = {
				sleep_timer = { found = true, path = "timers/sleep_timer", elements = { "Off" } } } }) })
			b:menu_set("sleep_timer", "Off", function(ok, why) said = { ok, why } end)
			assert.are.same({ false, "pair the TV first" }, said)
		end)

		it("say when the read-back disagrees", function()
			local a = setup({ set_answer = function() return { ok = false, kind = "unconfirmed" } end })
			a:probe(true)
			local said
			a:menu_set("picture_mode", "Game", function(ok, why) said = { ok, why } end)
			assert.are.same({ false, "the TV did not take it" }, said)
		end)

		it("fire a menu action as ACTION, then once as the 2017 MODIFY, and keep the verb that worked", function()
			local set_answer = function(put)
				if put.body.REQUEST == "ACTION" then
					return { ok = false, kind = "invalid", status = "PROXY_ERROR" }
				end
				return { ok = true, kind = "ok" }
			end
			local persist = memory_persist()
			local a, _, client = setup({ set_answer = set_answer, persist = persist })
			a:probe(true)
			local said
			a:menu_action("blank_screen", function(ok, why) said = { ok, why } end)
			assert.are.same({ true }, said)
			assert.are.equal(2, #client.sets)
			assert.are.same({ REQUEST = "ACTION", HASHVAL = 99 }, client.sets[1].put.body)
			assert.are.same({ REQUEST = "MODIFY", VALUE = "T_ACTION_V1", HASHVAL = 99 }, client.sets[2].put.body)
			assert.is_false(client.sets[1].opts.absolute)
			assert.are.equal("legacy", persist.values[actions_mod.MENUS_KEY].blank_screen.verb)
			a:menu_action("blank_screen")
			assert.are.equal(3, #client.sets)
			assert.are.equal("MODIFY", client.sets[3].put.body.REQUEST)
		end)
	end)

	describe("settings actions", function()
		it("Use Quick Start Mode writes the TV's own Quick Start choice and shows it", function()
			local a, rows, client, _, _, programming = setup()
			a:probe(true)
			a:run("Use Quick Start Mode")
			assert.are.equal("Quick Start", client.sets[1].put.body.VALUE)
			assert.are.equal(D .. "system/power_mode", client.sets[1].put.path)
			assert.are.equal("Quick Start on: network power-on works", rows:last())
			assert.are.same({ "Quick Start", true }, rows.modes[#rows.modes])
			assert.are.equal("Quick Start", programming.modes[#programming.modes])
			a:run("Use Quick Start Mode")
			assert.are.equal("Quick Start Mode: already set", rows:last())
			assert.are.equal(1, #client.sets)
		end)

		it("reads the catalogue first when it was never read", function()
			local a, rows, client = setup()
			a:run("Use Quick Start Mode")
			assert.are.equal(1, #client.sets)
			assert.are.equal("Quick Start on: network power-on works", rows:last())
		end)

		it("Use Last Input At Power On says when the TV has no such setting", function()
			local a, rows, client = setup()
			a:probe(true)
			a:run("Use Last Input At Power On")
			assert.are.equal("Power-on input: not offered by this TV", rows:last())
			assert.are.same({}, client.sets)
		end)

		it("Use Last Input At Power On writes the TV's own last-used choice", function()
			local client = stub_client()
			client.menus[D .. "system/power/input_at_power_on"] = item({ CNAME = "input_at_power_on",
				TYPE = "T_LIST_X_V1", VALUE = "SmartCast", ELEMENTS = { "SmartCast", "Last Used TV Input" } })
			local a, rows = setup({ client = client })
			a:run("Use Last Input At Power On")
			assert.are.equal("Last Used TV Input", client.sets[1].put.body.VALUE)
			assert.are.equal("Power-on input: the last one used", rows:last())
		end)

		it("Restart TV fires the TV's own restart action", function()
			local a, rows, client = setup()
			a:run("Restart TV")
			assert.are.equal(D .. "admin_and_privacy/soft_power_cycle", client.sets[1].put.path)
			assert.are.equal("Restart TV: the TV is restarting", rows:last())
		end)

		it("Restart TV takes a timeout as the TV restarting, as the E65-E1 drops off before it answers", function()
			local a, rows = setup({ set_answer = function() return { ok = false, kind = "timeout" } end })
			a:run("Restart TV")
			assert.are.equal("Restart TV: the TV went silent, restarting", rows:last())
		end)

		it("say pair first when there is no pairing", function()
			local a, rows = setup({ paired = false })
			a:run("Restart TV")
			assert.are.equal("Restart TV: pair the TV first", rows:last())
		end)
	end)

	describe("Refresh", function()
		it("kicks the poll, rereads the bindings and the catalogue, and runs the driver's part", function()
			local kicked, refreshed = 0, 0
			local poller = { kick = function() kicked = kicked + 1 end }
			local a, rows, client = setup({ poller = poller, on_refresh = function() refreshed = refreshed + 1 end })
			a:run("Refresh")
			assert.are.equal(1, kicked)
			assert.are.equal(1, refreshed)
			assert.are.equal(1, rows.inputs_refreshed)
			assert.is_true(#client.requests > 5)
			assert.are.equal("Refresh: done", rows:last())
		end)

		it("says what is left without a pairing", function()
			local a, rows = setup({ paired = false })
			a:run("Refresh")
			assert.are.equal("Refresh: done; pair the TV for the rest", rows:last())
		end)
	end)

	describe("Test Connection", function()
		it("reads deviceinfo, then a keyed read, and says who answered and how fast", function()
			local client = stub_client({ by_name = { device_info = device_info_result(),
				current_input = { ok = true, kind = "ok", items = { { VALUE = "HDMI-1" } } } } })
			local a, rows = setup({ client = client, address = { current = function() return HOST, 7345 end } })
			a:run("Test Connection")
			assert.are.equal("OK: E65-E1 \226\128\166000A, paired, 42 ms", rows:last())
			assert.are.equal("/state/device/deviceinfo", client.requests[1].path)
			assert.is_false(client.requests[1].auth)
			assert.are.equal("current_input", client.requests[2].name)
		end)

		it("says Eco for silence, and what to do without an address or a pairing", function()
			local silent = stub_client({ by_name = { device_info = { ok = false, kind = "timeout" } } })
			local a, rows = setup({ client = silent })
			a:run("Test Connection")
			assert.are.equal("No answer: Eco mode? See Documentation", rows:last())

			local b, rows_b = setup({ address = { current = function() return nil, "no address" end } })
			b:run("Test Connection")
			assert.are.equal("Test Connection: no address; run Find TV", rows_b:last())

			local verified = 0
			local address = { current = function() return nil, "not verified" end,
				verify_now = function() verified = verified + 1 end }
			local e, rows_e, client_e = setup({ address = address })
			e:run("Test Connection")
			assert.are.equal(1, verified)
			assert.are.equal("Test Connection: checking the TV first", rows_e:last())
			assert.are.same({}, client_e.requests)

			local unpaired = stub_client({ paired = false, by_name = { device_info = device_info_result() } })
			local c, rows_c = setup({ client = unpaired })
			c:run("Test Connection")
			assert.are.equal("Answers, not paired: run Pair TV", rows_c:last())

			local lost = stub_client({ auth_lost = true, by_name = { device_info = device_info_result() } })
			local d, rows_d = setup({ client = lost })
			d:run("Test Connection")
			assert.are.equal("Answers; pairing lost: run Pair TV", rows_d:last())
		end)
	end)

	describe("Diagnostics", function()
		it("logs a report with the serial's last four only, no token, no MAC, no address, no cast name", function()
			local poller = { state = function()
				return { power = true, input = "hdmi1", volume = 30, mute = false, app = { name_space = 3, app_id = "1" },
					last_ok_ms = 995000 }
			end }
			local info = { model = "E65-E1", serial = SERIAL, firmware = "11.0.0-test", api_version = "2.3.0-2125.0003",
				cast_name = "Room A TV", mac = MAC }
			local a, rows, _, log = setup({ poller = poller, device_info = function() return info end,
				address = { current = function() return HOST, 7345 end },
				pairing = { state = function() return { state = "paired", text = "Paired" } end } })
			a:probe(true)
			rows.shown.Status = "Paired, on"
			a:run("Diagnostics")
			local text = log.text()
			assert.is_truthy(text:find("serial \226\128\166000A", 1, true))
			assert.is_truthy(text:find("driver 42, controller OS 3.4.3", 1, true))
			assert.is_truthy(text:find("menu power_mode: system/power_mode", 1, true))
			assert.is_truthy(text:find("menu treble: not offered", 1, true))
			assert.is_truthy(text:find("row Status: Paired, on", 1, true))
			assert.is_truthy(text:find("last answer 5 s ago", 1, true))
			for _, secret in ipairs({ SERIAL, TOKEN, MAC, HOST, "Room A" }) do
				assert.is_nil(text:find(secret, 1, true), secret)
			end
			assert.are.equal("Diagnostics: written to the Lua log", rows:last())
		end)

		it("prints a value for lists and values, never for an action", function()
			local client = stub_client()
			client.menus[D .. "timers/blank_screen"] = item({ CNAME = "blank_screen", TYPE = "T_ACTION_V1",
				VALUE = "T_ACTION_V1", HASHVAL = 14 })
			client.menus[D .. "admin_and_privacy/soft_power_cycle"] = item({ CNAME = "soft_power_cycle",
				TYPE = "T_ACTION_V1", VALUE = "T_ACTION_V1", HASHVAL = 12 })
			local a = setup({ client = client })
			a:probe(true)
			local by = {}
			for _, line in ipairs(a:diagnostics()) do
				local feature = line:match("^menu ([%w_]+):")
				if feature then
					by[feature] = line
				end
			end
			assert.are.equal("menu blank_screen: timers/blank_screen, T_ACTION_V1", by.blank_screen)
			assert.are.equal("menu restart: admin_and_privacy/soft_power_cycle, T_ACTION_V1", by.restart)
			assert.is_truthy(by.power_mode:find(", value Eco Mode$"))
			assert.is_truthy(by.sleep_timer:find(", value Off$"))
			assert.is_truthy(by.bass:find(", value 0$"))
		end)

		it("writes its lines with log.always, so they show with Debug Mode off", function()
			local a, _, _, log = setup()
			local lines = a:diagnostics()
			assert.is_true(#lines > 5)
			for _, line in ipairs(log.lines) do
				if line:find("Diagnostics:", 1, true) then
					assert.are.equal("always:", line:sub(1, 7))
				end
			end
		end)
	end)

	it("reports an action that raises, and ignores an unknown one", function()
		local pairing = { start = function() error("boom") end }
		local a, rows, _, log = setup({ pairing = pairing })
		a:run("Pair TV")
		assert.are.equal("Pair TV: failed, see the log", rows:last())
		assert.is_truthy(log.text():find("boom", 1, true))
		assert.is_false(a:run("No Such Action"))
	end)

	it("starts no probe after stop", function()
		local a, _, client = setup()
		a:stop()
		local result
		a:probe(true, function(ok, kind) result = { ok, kind } end)
		assert.are.same({ false, "stopped" }, result)
		assert.are.same({}, client.requests)
	end)
end)
