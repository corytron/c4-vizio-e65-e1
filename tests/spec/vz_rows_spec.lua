-- vz/rows.lua: the computed Composer rows of docs/v1-design.md §3 (Status,
-- Last Action, Power State, Power Mode, Current Input, Current App, Volume,
-- TV, Pairing, Inputs) and Debug Mode's 4-hour auto-off. Runs against
-- tests/helpers/fake_c4.lua for the C4 calls (UpdateProperty,
-- SetPropertyAttribs, the binding lookups, timers, persistence) and plain
-- stubs for the state sources. Placeholders only (§1.9 of the client
-- contract).
local fake = require("helpers.fake_c4")
local rows_mod = require("vz.rows")

local PROXY = 9021

local function recording_log()
	local log = { lines = {}, debug_on = nil }
	for _, level in ipairs({ "debug", "info", "warn", "error", "always" }) do
		log[level] = function(fmt, ...)
			local ok, msg = pcall(string.format, fmt, ...)
			table.insert(log.lines, level .. ": " .. (ok and msg or tostring(fmt)))
		end
	end
	function log.set_debug(on)
		log.debug_on = on
	end
	function log.has(level, pattern)
		for _, line in ipairs(log.lines) do
			if line:sub(1, #level + 1) == level .. ":" and line:find(pattern, 1, true) then
				return true
			end
		end
		return false
	end
	return log
end

local function memory_persist()
	local store = { values = {} }
	store.get = function(key) return store.values[key] end
	store.set = function(key, value) store.values[key] = value end
	store.delete = function(key) store.values[key] = nil end
	return store
end

local function chars(s)
	local n = 0
	for _ in s:gmatch("[^\128-\191]") do
		n = n + 1
	end
	return n
end

-- A fresh fake controller and rows object. opts: state sources and extras.
local function setup(opts)
	opts = opts or {}
	local c4, env = fake.install_c4()
	local log = recording_log()
	local persist = opts.persist or memory_persist()
	local epoch = { now = 1800000000, base_ms = c4.now_ms }
	local ctx = {
		c4 = c4,
		log = log,
		persist = persist,
		-- the wall clock moves with the fake controller's (c4.advance)
		epoch = function() return epoch.now + math.floor((c4.now_ms - epoch.base_ms) / 1000) end,
		proxy_id = opts.proxy_id or function() return PROXY end,
		address = opts.address,
		client = opts.client,
		poller = opts.poller,
		pairing = opts.pairing,
		power = opts.power,
	}
	local rows = rows_mod.new(ctx)
	return rows, c4, env, log, persist, epoch
end

local function writes(c4, name)
	local out = {}
	for _, args in ipairs(c4.calls_to("UpdateProperty")) do
		if args[1] == name then
			out[#out + 1] = args[2]
		end
	end
	return out
end

describe("vz.rows", function()
	it("loads without touching C4", function()
		local saved_c4, saved_mod = rawget(_G, "C4"), package.loaded["vz.rows"]
		rawset(_G, "C4", setmetatable({}, { __index = function(_, k) error("C4." .. tostring(k) .. " read at load") end }))
		package.loaded["vz.rows"] = nil
		local ok, err = pcall(require, "vz.rows")
		rawset(_G, "C4", saved_c4)
		package.loaded["vz.rows"] = saved_mod
		assert.is_true(ok, err)
	end)

	describe("fit", function()
		it("keeps a short text, cuts a long one to 40 characters ending in an ellipsis", function()
			assert.are.equal("Paired, on", (rows_mod.fit("Paired, on")))
			local long = string.rep("a", 50)
			local text, cut = rows_mod.fit(long)
			assert.is_true(cut)
			assert.are.equal(40, chars(text))
			assert.are.equal("\226\128\166", text:sub(-3))
		end)

		it("counts UTF-8 characters, not bytes, and never splits one", function()
			local s = string.rep("\195\169", 40) -- 40 x "é", 80 bytes
			local text, cut = rows_mod.fit(s)
			assert.is_false(cut)
			assert.are.equal(s, text)
			text, cut = rows_mod.fit(s .. "x")
			assert.is_true(cut)
			assert.are.equal(40, chars(text))
			assert.is_truthy(text:find("^[\195\169]+"))
		end)

		it("turns control characters into spaces and reads nil as empty", function()
			assert.are.equal("a b", (rows_mod.fit("a\nb")))
			assert.are.equal("", (rows_mod.fit(nil)))
		end)
	end)

	it("has every Status and Pairing text within 40 characters", function()
		for kind, text in pairs(rows_mod.STATUS) do
			assert.is_true(chars(text) <= 40, kind .. ": " .. text)
		end
		for kind, text in pairs(rows_mod.PAIRING) do
			assert.is_true(chars(text) <= 40, kind .. ": " .. text)
		end
		assert.are.equal("Not paired: run Pair TV", rows_mod.STATUS.not_paired)
		assert.are.equal("No answer: Eco mode? See Documentation", rows_mod.STATUS.no_answer)
		assert.are.equal("Paired, on", rows_mod.STATUS.on)
	end)

	it("owns the ten rows of §3, in its order", function()
		assert.are.same({ "Status", "Last Action", "Power State", "Power Mode", "Current Input", "Current App",
			"Volume", "TV", "Pairing", "Inputs" }, rows_mod.NAMES)
	end)

	describe("set", function()
		it("writes a row once per text and cuts its own rows to 40 characters", function()
			local rows, c4 = setup()
			rows:set("Status", "Paired, on")
			rows:set("Status", "Paired, on")
			assert.are.same({ "Paired, on" }, writes(c4, "Status"))
			rows:set("Current App", string.rep("x", 60))
			assert.are.equal(40, chars(rows:get("Current App")))
		end)

		it("writes through a C4 that is userdata, as on the controller (hardware 2026-12-06)", function()
			local written = {}
			local proxy = newproxy(true)
			getmetatable(proxy).__index = {
				UpdateProperty = function(_, name, value) written[#written + 1] = { name, value } end,
			}
			local rows = rows_mod.new({ c4 = proxy, log = recording_log(), persist = memory_persist() })
			rows:set("Status", "Paired, on")
			assert.are.same({ { "Status", "Paired, on" } }, written)
		end)

		it("tells on_write each value it wrote, and only those", function()
			local seen = {}
			local proxy = newproxy(true)
			getmetatable(proxy).__index = { UpdateProperty = function() end }
			local rows = rows_mod.new({ c4 = proxy, log = recording_log(), persist = memory_persist(),
				on_write = function(name, value) seen[#seen + 1] = { name, value } end })
			rows:set("Power State", "Standby")
			rows:set("Power State", "Standby")
			assert.are.same({ { "Power State", "Standby" } }, seen)
		end)

		it("does not cut another owner's row at 40", function()
			local rows = setup()
			local macs = "00:00:5E:00:53:B1, 00:00:5E:00:53:B1 (Wi-Fi)"
			rows:set("MAC Addresses", macs)
			assert.are.equal(macs, rows:get("MAC Addresses"))
		end)

		it("survives a failing UpdateProperty and logs it", function()
			local rows, c4, _, log = setup()
			c4.UpdateProperty = function() error("boom") end
			assert.is_false(rows:set("Status", "x"))
			assert.is_true(log.has("warn", "Status could not be written"))
		end)
	end)

	describe("last_action", function()
		it("writes the text and logs it whole when the row had to cut it", function()
			local rows, _, _, log = setup()
			rows:last_action("Paired with the TV")
			assert.are.equal("Paired with the TV", rows:get("Last Action"))
			assert.is_false(log.has("always", "Paired with the TV"))
			local long = "Find TV: found Room A TV (E65-E1, serial …000A) at 10.0.2.160; pair it"
			rows:last_action(long)
			assert.are.equal(40, chars(rows:get("Last Action")))
			assert.is_true(log.has("always", long))
		end)
	end)

	describe("status", function()
		it("writes a kind's text, with a detail only when it fits", function()
			local rows = setup()
			rows:status("not_paired")
			assert.are.equal("Not paired: run Pair TV", rows:get("Status"))
			rows:status("on", "HDMI 1")
			assert.are.equal("Paired, on (HDMI 1)", rows:get("Status"))
			rows:status("no_answer", "a detail far too long to fit")
			assert.are.equal(rows_mod.STATUS.no_answer, rows:get("Status"))
		end)

		it("shows another module's text for its own kinds (vz.power's)", function()
			local rows = setup()
			rows:status("power_failed", "Power-on failed: the TV stayed off")
			assert.are.equal("Power-on failed: the TV stayed off", rows:get("Status"))
			rows:status("Some text of its own")
			assert.are.equal("Some text of its own", rows:get("Status"))
		end)

		it("keeps vz.power's busy text through state changes until power_idle", function()
			local poller = { st = { reachable = true, power = true } }
			function poller:state() return self.st end
			local client = { paired = function() return true end, auth_lost = function() return false end }
			local rows = setup({ poller = poller, client = client })
			rows:status("power_busy", "Turning the TV on")
			rows:on_change("reachable", true, nil)
			assert.are.equal("Turning the TV on", rows:get("Status"))
			rows:status("power_idle", nil)
			assert.are.equal("Paired, on", rows:get("Status"))
		end)

		it("lets the next change replace a failure text", function()
			local poller = { st = { reachable = true, power = false } }
			function poller:state() return self.st end
			local client = { paired = function() return true end, auth_lost = function() return false end }
			local rows = setup({ poller = poller, client = client })
			rows:status("power_failed", "Power-on failed: the TV stayed off")
			rows:on_change("power", false, true)
			assert.are.equal("Paired, in standby", rows:get("Status"))
		end)
	end)

	describe("status_kind", function()
		local base = { has_address = true, reachable = true, paired = true, power = true }
		local function with(t)
			local s = {}
			for k, v in pairs(base) do s[k] = v end
			for k, v in pairs(t) do s[k] = v end
			return s
		end

		it("says what to do, in order of urgency", function()
			assert.are.equal("on", rows_mod.status_kind(base))
			assert.are.equal("standby", rows_mod.status_kind(with({ power = false })))
			assert.are.equal("pin", rows_mod.status_kind(with({ pairing = "pin", has_address = false })))
			assert.are.equal("pairing", rows_mod.status_kind(with({ pairing = "starting" })))
			assert.are.equal("no_address", rows_mod.status_kind(with({ has_address = false })))
			assert.are.equal("pairing_lost", rows_mod.status_kind(with({ auth_lost = true, reachable = false })))
			assert.are.equal("no_answer", rows_mod.status_kind(with({ reachable = false })))
			assert.are.equal("eco_off", rows_mod.status_kind(with({ reachable = false, power_mode = "eco" })))
			local unknown = with({})
			unknown.reachable = nil
			assert.are.equal("connecting", rows_mod.status_kind(unknown))
			assert.are.equal("not_paired", rows_mod.status_kind(with({ paired = false })))
			local no_power = with({})
			no_power.power = nil
			assert.are.equal("connecting", rows_mod.status_kind(no_power))
		end)

		it("takes vz.power's truth over the poll's power", function()
			local poller = { state = function() return { reachable = true, power = nil } end }
			local power = { state = function() return { on = false } end }
			local client = { paired = function() return true end, auth_lost = function() return false end }
			local rows = setup({ poller = poller, power = power, client = client })
			rows:update_status()
			assert.are.equal("Paired, in standby", rows:get("Status"))
		end)

		it("reads the pairing state of vz.pairing (waiting, checking, lost)", function()
			local pstate = { state = "waiting", text = "PIN on screen, run Enter PIN" }
			local pairing = { state = function() return pstate end }
			local client = { paired = function() return false end, auth_lost = function() return false end }
			local rows = setup({ pairing = pairing, client = client,
				poller = { state = function() return { reachable = true } end } })
			rows:update_status()
			assert.are.equal(rows_mod.STATUS.pin, rows:get("Status"))
			pstate = { state = "checking", text = "Pairing: checking the PIN" }
			rows:update_status()
			assert.are.equal(rows_mod.STATUS.pairing, rows:get("Status"))
			pstate = { state = "unpaired", text = "Not paired" }
			rows:update_status()
			assert.are.equal(rows_mod.STATUS.not_paired, rows:get("Status"))
		end)

		it("says Connecting, not No TV found, while vz.address is starting (#17)", function()
			local address = { current = function() return nil, "starting" end }
			local client = { paired = function() return true end, auth_lost = function() return false end }
			local poller = { state = function() return {} end }
			local rows = setup({ address = address, client = client, poller = poller })
			rows:update_status()
			assert.are.equal(rows_mod.STATUS.connecting, rows:get("Status"))
		end)

		it("reads vz.address's reasons: no address, not verified, another device", function()
			local why = "no address"
			local address = { current = function() return nil, why end }
			local client = { paired = function() return true end, auth_lost = function() return false end }
			local poller = { state = function() return { reachable = false } end }
			local rows = setup({ address = address, client = client, poller = poller })
			rows:update_status()
			assert.are.equal("No TV found: run Find TV", rows:get("Status"))
			why = "not verified" -- an address whose TV is silent (off in Eco)
			rows:update_status()
			assert.are.equal(rows_mod.STATUS.no_answer, rows:get("Status"))
			why = "another TV"
			rows:update_status()
			assert.are.equal("Not the paired TV there: run Find TV", rows:get("Status"))
		end)
	end)

	describe("on_change", function()
		it("names the current input by Control4's words, with the TV's own label", function()
			local rows = setup({ proxy_id = function() return nil end })
			rows:on_change("input", "hdmi2", nil)
			assert.are.equal("HDMI 2", rows:get("Current Input"))
			rows:on_change("inputs", {
				{ cname = "hdmi1", name = "HDMI-1", label = "HDMI-1" },
				{ cname = "hdmi2", name = "HDMI-2", label = "Apple TV" },
			}, nil)
			assert.are.equal("HDMI 2 (Apple TV)", rows:get("Current Input"))
			rows:on_change("input", "cast", "hdmi2")
			assert.are.equal("SmartCast", rows:get("Current Input"))
		end)

		it("writes Volume as the level and the mute", function()
			local rows = setup()
			rows:on_change("volume", 35, nil)
			assert.are.equal("35", rows:get("Volume"))
			rows:on_change("mute", true, nil)
			assert.are.equal("35, muted", rows:get("Volume"))
			rows:on_change("mute", false, true)
			assert.are.equal("35", rows:get("Volume"))
		end)

		it("names the app from the catalogue, an unknown one by its ids, and none", function()
			local rows = setup()
			rows:on_change("app", { name_space = 3, app_id = "1" }, nil)
			assert.are.equal("Netflix", rows:get("Current App"))
			rows:on_change("app", { name_space = 2, app_id = "999999" }, nil)
			assert.are.equal("Unknown app (2/999999)", rows:get("Current App"))
			rows:on_change("app", nil, {})
			assert.are.equal("None", rows:get("Current App"))
		end)

		it("leaves Power State to vz.power", function()
			local rows, c4 = setup()
			rows:on_change("power", true, false)
			assert.are.same({}, writes(c4, "Power State"))
		end)
	end)

	describe("tv", function()
		it("writes model, firmware and API version, two numbers each", function()
			local rows = setup()
			rows:tv({ model = "E65-E1", firmware = "11.0.0-test", api_version = "2.3.0-2125.0003" })
			assert.are.equal("E65-E1, firmware 11.0, API 2.3", rows:get("TV"))
			assert.is_nil(rows:get("TV"):find("%d+%.%d+%.%d+"))
			rows:tv(nil)
			assert.are.equal("Unknown", rows:get("TV"))
		end)
	end)

	describe("power_mode", function()
		it("writes Quick Start, warns about Eco, and hides the row on a TV without the setting", function()
			local rows, c4 = setup()
			rows:power_mode("Quick Start", true)
			assert.are.equal("Quick Start", rows:get("Power Mode"))
			rows:power_mode("Eco Mode", true)
			assert.are.equal("Eco: on by Wake-on-LAN only", rows:get("Power Mode"))
			assert.are.same({}, c4.calls_to("SetPropertyAttribs"))
			rows:power_mode(nil, false)
			assert.are.equal(1, c4.property_attribs["Power Mode"])
			rows:power_mode("Quick Start", true)
			assert.are.equal(0, c4.property_attribs["Power Mode"])
		end)

		it("says No answer (Eco) once the setting reads Eco and the TV goes silent", function()
			local poller = { state = function() return { reachable = false } end }
			local client = { paired = function() return true end, auth_lost = function() return false end }
			local rows = setup({ poller = poller, client = client })
			rows:power_mode("Eco Mode", true)
			assert.are.equal(rows_mod.STATUS.eco_off, rows:get("Status"))
		end)
	end)

	describe("pairing", function()
		it("shows vz.pairing's own text, or the text of a kind", function()
			local rows = setup()
			rows:pairing({ state = "waiting", text = "PIN on screen, run Enter PIN" })
			assert.are.equal("PIN on screen, run Enter PIN", rows:get("Pairing"))
			rows:pairing("lost")
			assert.are.equal("Pairing lost", rows:get("Pairing"))
			rows:pairing(nil)
			assert.are.equal("Not paired", rows:get("Pairing"))
		end)
	end)

	describe("refresh_inputs", function()
		local function bind(c4, provider, name, binding)
			fake.project.devices[provider] = { name = name, room_id = 7 }
			table.insert(c4.bindings, { provider = provider, provider_binding = 2000, consumer = PROXY,
				consumer_binding = binding, class = "HDMI" })
		end

		it("names the source bound to each input with GetBoundProviderDevice on the proxy", function()
			local rows, c4 = setup()
			bind(c4, 7001, "Apple TV", 1001)
			local long = rows:refresh_inputs()
			assert.are.equal("HDMI 1: -; HDMI 2: Apple TV; HDMI 3: -; HDMI 4: -; Component: -", long)
			assert.are.equal("H2 Apple TV", rows:get("Inputs"))
			local asked = {}
			for _, args in ipairs(c4.calls_to("GetDeviceDisplayName")) do
				asked[#asked + 1] = args[1]
			end
			assert.are.same({ 7001 }, asked)
		end)

		it("reads the TV's own labels", function()
			local rows, c4, _, log = setup()
			bind(c4, 7002, "Xbox", 1003)
			rows:on_change("inputs", {
				{ cname = "hdmi1", name = "HDMI-1", label = "BLU-RAY" },
				{ cname = "hdmi4", name = "HDMI-4", label = "HDMI-4" },
			}, nil)
			assert.are.equal("H1 TV: BLU-RAY; H4 Xbox", rows:get("Inputs"))
			assert.is_true(log.has("always", "HDMI 1: - (TV: BLU-RAY); HDMI 2: not on this TV"))
		end)

		it("reads 0 from GetBoundProviderDevice as nothing bound (OS 3.4.2)", function()
			local rows, c4 = setup()
			c4.GetBoundProviderDevice = function() return 0 end
			rows:refresh_inputs()
			assert.are.equal("Nothing bound: see Connections", rows:get("Inputs"))
			assert.are.same({}, c4.calls_to("GetDeviceDisplayName"))
		end)

		it("finds the proxy as the consumer of binding 5001 when no proxy_id is given", function()
			local seen = {}
			local stub = {
				UpdateProperty = function() end,
				GetDeviceID = function() return 9020 end,
				GetBoundConsumerDevices = function(_, id, binding)
					seen[#seen + 1] = { id, binding }
					return { [PROXY] = "VIZIO E65-E1" }
				end,
				GetBoundProviderDevice = function(_, proxy, binding)
					seen[#seen + 1] = { proxy, binding }
					return 0
				end,
			}
			local rows = rows_mod.new({ c4 = stub, log = recording_log(), persist = memory_persist() })
			rows:refresh_inputs()
			assert.are.same({ 9020, 5001 }, seen[1])
			assert.are.same({ PROXY, 1000 }, seen[2])
		end)

		it("puts the bound source in Current Input", function()
			local rows, c4 = setup()
			bind(c4, 7001, "Apple TV", 1001)
			rows:on_change("input", "hdmi2", nil)
			rows:refresh_inputs()
			assert.are.equal("HDMI 2 (Apple TV)", rows:get("Current Input"))
		end)
	end)

	describe("start and stop", function()
		it("writes the rows, reads the bindings again every 15 minutes, and stops", function()
			local poller = { state = function()
				return { power = true, reachable = true, input = "hdmi1", volume = 20, mute = false,
					app = { name_space = 5, app_id = "1" } }
			end }
			local client = { paired = function() return true end, auth_lost = function() return false end }
			local rows, c4 = setup({ poller = poller, client = client })
			local lookups = 0
			local lookup = c4.GetBoundProviderDevice
			c4.GetBoundProviderDevice = function(...)
				lookups = lookups + 1
				return lookup(...)
			end
			rows:start()
			assert.are.equal("Unknown", rows:get("Power State"))
			assert.are.equal("HDMI 1", rows:get("Current Input"))
			assert.are.equal("20", rows:get("Volume"))
			assert.are.equal("YouTube", rows:get("Current App"))
			assert.are.equal("Paired, on", rows:get("Status"))
			assert.are.equal("Not paired", rows:get("Pairing"))
			local reads = lookups
			assert.is_true(reads > 0)
			c4.advance(rows_mod.INPUTS_REFRESH_MS)
			assert.is_true(lookups > reads)
			reads = lookups
			c4.advance(rows_mod.INPUTS_REFRESH_MS)
			assert.is_true(lookups > reads)
			rows:stop()
			reads = lookups
			c4.advance(rows_mod.INPUTS_REFRESH_MS * 2)
			assert.are.equal(reads, lookups)
		end)

		it("does not overwrite a Power State vz.power already wrote", function()
			local rows = setup()
			rows:set("Power State", "On")
			rows:start()
			assert.are.equal("On", rows:get("Power State"))
		end)
	end)

	describe("debug_mode", function()
		it("turns logging on, persists a deadline 4 hours away, and turns itself off then", function()
			local rows, c4, env, log, persist, epoch = setup()
			rows:debug_mode("On")
			assert.is_true(log.debug_on)
			assert.are.equal(epoch.now + 4 * 3600, persist.values[rows_mod.DEBUG_KEY].at)
			c4.advance(4 * 3600 * 1000 - 1)
			assert.is_true(log.debug_on)
			c4.advance(1)
			assert.is_false(log.debug_on)
			assert.are.equal("Off", env.Properties["Debug Mode"])
			assert.is_nil(persist.values[rows_mod.DEBUG_KEY])
			assert.are.equal("Debug Mode turned itself Off after 4 h", rows:get("Last Action"))
		end)

		it("keeps the time that was left across a restart", function()
			local persist = memory_persist()
			local rows, c4, env, log, _, epoch = setup({ persist = persist })
			persist.values[rows_mod.DEBUG_KEY] = epoch.now + 3600
			rows:debug_mode("On")
			c4.advance(3600 * 1000)
			assert.is_false(log.debug_on)
			assert.are.equal("Off", env.Properties["Debug Mode"])
		end)

		it("turns off at once when the persisted deadline has passed, and restarts a bogus one", function()
			local persist = memory_persist()
			local rows, _, env, log, _, epoch = setup({ persist = persist })
			persist.values[rows_mod.DEBUG_KEY] = epoch.now - 10
			rows:debug_mode("On")
			assert.is_false(log.debug_on)
			assert.are.equal("Off", env.Properties["Debug Mode"])
			persist.values[rows_mod.DEBUG_KEY] = epoch.now + 999999
			rows:debug_mode("On")
			assert.is_true(log.debug_on)
			assert.are.equal(epoch.now + 4 * 3600, persist.values[rows_mod.DEBUG_KEY].at)
		end)

		it("On for 30 days lasts 30 days, in timer steps of at most 6 hours", function()
			local rows, c4, env, log, persist, epoch = setup()
			rows:debug_mode("On for 30 days")
			assert.is_true(log.debug_on)
			assert.are.same({ at = epoch.now + 30 * 86400, mode = "On for 30 days" },
				persist.values[rows_mod.DEBUG_KEY])
			for _ = 1, 30 * 4 - 1 do
				c4.advance(6 * 3600 * 1000)
			end
			c4.advance(6 * 3600 * 1000 - 1)
			assert.is_true(log.debug_on)
			c4.advance(1)
			assert.is_false(log.debug_on)
			assert.are.equal("Off", env.Properties["Debug Mode"])
			assert.is_nil(persist.values[rows_mod.DEBUG_KEY])
			assert.are.equal("Debug Mode turned itself Off after 30 d", rows:get("Last Action"))
		end)

		it("keeps a 30-day window across a restart, and starts afresh on a change of value", function()
			local persist = memory_persist()
			local rows, c4, _, log, _, epoch = setup({ persist = persist })
			persist.values[rows_mod.DEBUG_KEY] = { at = epoch.now + 10 * 86400, mode = "On for 30 days" }
			rows:debug_mode("On for 30 days")
			assert.are.equal(epoch.now + 10 * 86400, persist.values[rows_mod.DEBUG_KEY].at)
			rows:debug_mode("On")
			assert.are.same({ at = epoch.now + 4 * 3600, mode = "On" }, persist.values[rows_mod.DEBUG_KEY])
			rows:debug_mode("On for 30 days")
			assert.are.equal(epoch.now + 30 * 86400, persist.values[rows_mod.DEBUG_KEY].at)
			c4.advance(20 * 86400 * 1000)
			assert.is_true(log.debug_on)
		end)

		it("clears the deadline and the timer when set Off", function()
			local rows, c4, env, log, persist = setup()
			rows:debug_mode("On")
			rows:debug_mode("Off")
			assert.is_false(log.debug_on)
			assert.is_nil(persist.values[rows_mod.DEBUG_KEY])
			env.Properties["Debug Mode"] = "Off"
			c4.advance(5 * 3600 * 1000)
			assert.is_nil(rows:get("Last Action"))
		end)
	end)

	describe("helpers", function()
		it("maps inputs by binding id, CNAME and label through vz.inputs", function()
			assert.are.equal("hdmi2", rows_mod.input_by_binding(1001).cname)
			assert.is_nil(rows_mod.input_by_binding(3001))
			assert.are.equal("comp", rows_mod.input_by_binding(3004).cname)
			assert.are.equal("comp", rows_mod.input_by_label("component").cname)
			assert.are.equal("hdmi3", rows_mod.input_by_label("HDMI3").cname)
			assert.is_nil(rows_mod.input_by_label("HDMI 9"))
			assert.are.equal("SmartCast", rows_mod.input_label("cast"))
			assert.are.equal("AV", rows_mod.input_label("av1", { { cname = "av1", name = "AV" } }))
		end)

		it("reads power modes in the TV's words", function()
			assert.are.equal("quick", rows_mod.power_mode_kind("Quick Start"))
			assert.are.equal("eco", rows_mod.power_mode_kind("Eco Mode"))
			assert.is_nil(rows_mod.power_mode_kind(nil))
		end)
	end)
end)
