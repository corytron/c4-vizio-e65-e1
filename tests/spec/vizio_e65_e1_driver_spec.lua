-- The VIZIO E65-E1 driver's frame (#2, docs/v1-design.md sections 2
-- to 5): its driver.xml, the rows the scaffold gave it (Driver Version, Debug
-- Mode, the development-only Dev Server), the build kind (the Hue project's
-- I-4 to I-6) and the dev loop's hook, which has the Modern Forms fan
-- driver's shape. The wiring of the vz.* modules is driver_wiring_spec.lua's;
-- the checks every driver passes are in drivers_spec.lua. Ported from
-- corytron/c4-appletv-companion@9aaa899
-- tests/spec/appletv_companion_driver_spec.lua (that project's scaffold spec,
-- itself from corytron/c4-modernforms-driver, tests/spec/fan_driver_spec.lua
-- at 8c47453), with this driver's names and the dev server's port; the
-- scaffold's checks that the v1 driver replaced (a combo driver, no proxy,
-- no connections, nothing but its own timer) became the v1 frame's.

local fake = require("helpers.fake_c4")
local log = require("common.log")

local DRIVER = "vizio_e65_e1"
local NAME = "VIZIO E65-E1"
local PREFIX = "VIZIO E65-E1"
local PREFIX_PAT = (string.gsub(PREFIX, "%-", "%%-")) -- the name has a "-", magic in patterns
-- tools/devserver.py on the development VM (placeholder address, the
-- project's dev-server port), and a second one.
local DEV_SERVER = "192.0.2.7:8084"
local OTHER_SERVER = "192.0.2.9:8084"

local function quiet()
	log.sink = function() end
end

local function capture_log()
	local lines = {}
	log.sink = function(line) lines[#lines + 1] = line end
	return lines
end

local function read(path)
	local file = assert(io.open(path))
	local text = file:read("*a")
	file:close()
	return text
end

local function field(body, tag)
	return body and body:match("<" .. tag .. ">(.-)</" .. tag .. ">")
end

-- How many times the driver asked Director for its version.
local function lookups(c4)
	return #c4.calls_to("GetDriverConfigInfo")
end

-- v1-design.md section 3, in its order, then the development-only row.
local PROPERTY_ORDER = { "Driver Version", "Status", "Last Action", "Power State", "Power Mode", "Current Input",
	"Current App", "Volume", "TV", "Pairing", "TV Address", "Found By", "Find And Follow Address", "TV Identity",
	"MAC Addresses", "Inputs", "Input Switch Delay (s)", "Power On Delay (s)", "Debug Mode", "Dev Server" }

-- The values of `tag` in each `<outer>` block of `xml`, in order.
local function each_field(xml, outer, tag)
	local out = {}
	for body in xml:gmatch("<" .. outer .. ">(.-)</" .. outer .. ">") do
		out[#out + 1] = field(body, tag)
	end
	return out
end

-- `fn()` with the package module `name` answered by `loader` (a function
-- returning the module, or raising as a missing or broken one does; nil:
-- whatever the search path finds); the real module comes back afterwards.
-- Returns what `fn` returns.
local function with_module(name, loader, fn)
	package.loaded[name] = nil
	package.preload[name] = loader
	local ok, result = pcall(fn)
	package.preload[name] = nil
	package.loaded[name] = nil
	assert(ok, result)
	return result
end

local function with_devloop(loader, fn)
	return with_module("common.devloop", loader, fn)
end

-- `fn()` in a package of the given kind: tools/build.sh writes
-- common/build_kind.lua, "dev" or "release", into every package.
local function with_build_kind(kind, fn)
	return with_module("common.build_kind", function() return kind end, fn)
end

-- A stand-in dev loop recording the calls the driver makes, in order.
local function stub_devloop()
	local stub = { calls = {} }
	function stub.start(host)
		stub.calls[#stub.calls + 1] = { "start", host }
		return true
	end
	function stub.stop()
		stub.calls[#stub.calls + 1] = { "stop" }
	end
	return stub
end

-- `fn()` with print replaced by a recorder; returns the lines printed.
local function with_print(fn)
	local printed = {}
	local real_print = _G.print
	_G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
	local ok, err = pcall(fn)
	_G.print = real_print
	assert(ok, err)
	return printed
end

describe("VIZIO E65-E1 driver", function()
	before_each(quiet)
	after_each(function()
		log.set_debug(false)
		log.set_prefix(nil)
	end)

	describe("driver.xml", function()
		local xml = read("src/" .. DRIVER .. "/driver.xml")
		local bare = xml:gsub("<!%-%-.-%-%->", "")

		it("is a protocol driver for the tv proxy on 5001, for ever, with 3.3.0 as its minimum OS", function()
			assert.equal(NAME, field(bare, "name"))
			assert.equal("VIZIO", field(bare, "manufacturer"))
			assert.equal("E65-E1", field(bare, "model"))
			assert.equal("corytron (community)", field(bare, "creator"))
			assert.equal("ip", field(bare, "controlmethod"))
			assert.is_nil(field(bare, "combo"), "no longer the scaffold's combo driver")
			local proxies = {}
			for attrs, name in bare:gmatch("<proxy%s([^>]*)>(.-)</proxy>") do
				proxies[#proxies + 1] = { attrs = attrs, name = name }
			end
			assert.equal(1, #proxies)
			assert.equal("tv", proxies[1].name)
			assert.truthy(proxies[1].attrs:find('proxybindingid="5001"', 1, true))
			assert.truthy(proxies[1].attrs:find('primary="True"', 1, true))
			assert.equal("3.3.0", field(bare, "minimum_os_version"))
			assert.truthy(xml:find("can never change its proxy", 1, true), "the comment gives the reason")
			assert.is_nil(bare:find("<replaces", 1, true))
			local categories = bare:match("<composer_categories>(.-)</composer_categories>")
			assert.truthy(categories, "a composer_categories element (XML 15_common_xml/_100-composercatagories.md)")
			assert.same({ "Audio/Video" }, (function()
				local out = {}
				for c in categories:gmatch("<category>(.-)</category>") do out[#out + 1] = c end
				return out
			end)())
		end)

		it("declares the connections of section 2: the proxy, six inputs (no HDMI audio), three outputs, the room", function()
			local ids, by_id = {}, {}
			for body in bare:match("<connections>(.-)</connections>"):gmatch("<connection[%s>].-</connection>") do
				local id = tonumber(field(body, "id"))
				ids[#ids + 1] = id
				by_id[id] = body
			end
			local function shape(id)
				local b = by_id[id]
				local classes = {}
				for c in b:gmatch("<classname>(.-)</classname>") do classes[#classes + 1] = c end
				return { name = field(b, "connectionname"), type = field(b, "type"), consumer = field(b, "consumer"),
					audio = field(b, "audiosource"), video = field(b, "videosource"), classes = classes }
			end
			-- The room binding in the provider shape of the SDK's TV example
			-- (proxy protocol 116_proxy_and_protocol_best_practices/_2-AUTOBINDINGSANDTVDRIVERS.md),
			-- as the owner's AWOL driver has it.
			assert.same({ name = "Room Selection - Output", type = "7", consumer = "False", audio = "True",
				video = "True", classes = { "VIDEO_SELECTION", "AUDIO_SELECTION", "AUDIO_VOLUME" } }, shape(7000))
			for _, id in ipairs({ 4000, 4001, 4002 }) do
				local out = shape(id)
				assert.same({ "6", "False", "True", "False" }, { out.type, out.consumer, out.audio, out.video },
					"audio output " .. id .. " provides audio")
			end
			for _, id in ipairs({ 1000, 1001, 1002, 1003, 1004, 3004 }) do
				assert.equal("True", shape(id).consumer, "input " .. id .. " consumes")
			end
			assert.same({ 5001, 1000, 1001, 1002, 1003, 1004, 3004, 4000, 4001, 4002, 7000 }, ids)
			assert.truthy(bare:find("<audio_consumer_count>1</audio_consumer_count>", 1, true))
			-- Navigator's button bar (#24): at most 8 buttons, each defined.
			local bar = bare:match("<default_buttons>(.-)</default_buttons>")
			local bar_ids = {}
			for id in bar:gmatch("[%w_]+") do bar_ids[#bar_ids + 1] = id end
			assert.same({ "HOME", "SETTINGS", "BACK", "INFO", "HDMI1", "HDMI2", "HDMI3", "HDMI4" }, bar_ids)
			for _, id in ipairs(bar_ids) do
				assert.truthy(bare:find("<id>" .. id .. "</id>", 1, true), id)
			end
			assert.truthy(bare:find("<capabilities>", 1, true))
			assert.truthy(bare:find("<has_discrete_input_select>True</has_discrete_input_select>", 1, true))
			assert.truthy(bare:find("navigator_display_option", 1, true), "the icon set")
			assert.equal("icons/devices_sm/vizio_e65_e1_16.png", bare:match("<small[^>]*>(.-)</small>"))
			assert.equal("icons/devices_lg/vizio_e65_e1_32.png", bare:match("<large[^>]*>(.-)</large>"))
		end)

		it("declares the rows of section 3 in its order, Dev Server last in development builds only", function()
			assert.same(PROPERTY_ORDER, each_field(bare, "property", "name"))
			local block = xml:match("<!%-%- DEV%-ONLY BEGIN.-<!%-%- DEV%-ONLY END %-%->")
			assert.truthy(block and block:find("<name>Dev Server</name>", 1, true))
			local writable = {}
			for body in bare:gmatch("<property>(.-)</property>") do
				if field(body, "readonly") == "false" then writable[#writable + 1] = field(body, "name") end
			end
			assert.same({ "TV Address", "Find And Follow Address", "Input Switch Delay (s)", "Power On Delay (s)",
				"Debug Mode", "Dev Server" }, writable, "the information rows are read-only (T53)")
		end)

		it("declares the actions of section 4, each with its own sort_order, and the programming of section 5", function()
			local actions = each_field(bare, "action", "name")
			assert.same({ "Find TV", "Pair TV", "Enter PIN", "Cancel Pairing", "Forget Pairing", "Use This Address",
				"Use Quick Start Mode", "Use Last Input At Power On", "Restart TV", "Refresh", "Test Connection",
				"Diagnostics" }, actions)
			local orders = {}
			for i, order in ipairs(each_field(bare, "action", "sort_order")) do
				orders[i] = tonumber(order)
				assert.equal(i - 1, orders[i], actions[i])
			end
			assert.same(actions, each_field(bare, "action", "command"), "each action's command is its name")
			local events = {}
			for _, id in ipairs(each_field(bare, "event", "id")) do events[#events + 1] = tonumber(id) end
			assert.same({ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13 }, events)
			assert.same({ "IS_ON", "CURRENT_INPUT", "CURRENT_APP", "IS_MUTED", "IS_ONLINE" },
				each_field(bare, "conditional", "name"))
			local commands = each_field(bare:match("<commands>(.-)</commands>"), "command", "name")
			assert.equal(14, #commands)
			assert.equal("Launch App", commands[1])
			local _, dynamic = bare:gsub("<type>DYNAMIC_LIST</type>", "")
			assert.equal(2, dynamic, "Set Picture Mode and Sleep Timer, answered by GetCommandParamList")
		end)
	end)

	describe("startup", function()
		it("touches nothing unsafe before late init, then shows its version first with Debug Mode off", function()
			local env, c4 = fake.load_driver(DRIVER, {})
			env.OnDriverInit("DIT_ADDING")
			-- UpdateProperty, SetTimer and GetDriverConfigInfo are not safe
			-- before late init [API 22_miscellaneous/_25.2-SafeUsageTable.md];
			-- the store's reads and the variables are.
			for _, call in ipairs(c4.calls) do
				assert.truthy(call.name == "PersistGetValue" or call.name == "AddVariable", call.name)
			end
			env.OnDriverLateInit("DIT_ADDING")
			assert.equal("1", env.Properties["Driver Version"])
			assert.same({ "Driver Version", "1" }, c4.calls_to("UpdateProperty")[1], "the first row written")
			assert.is_false(log.enabled("debug"))
		end)

		it("applies a Debug Mode already On at late init, and follows its changes", function()
			local env = fake.load_driver(DRIVER, { ["Debug Mode"] = "On" })
			env.OnDriverLateInit("DIT_STARTUP")
			assert.is_true(log.enabled("debug"))
			env.Properties["Debug Mode"] = "Off"
			env.OnPropertyChanged("Debug Mode")
			assert.is_false(log.enabled("debug"))
		end)

		it("logs with its own prefix", function()
			local env = fake.load_driver(DRIVER, { ["Debug Mode"] = "On" })
			env.OnDriverLateInit("DIT_STARTUP")
			local lines = capture_log()
			env.ExecuteCommand("LUA_ACTION", { ACTION = "Some Action" })
			assert.same({ "[DEBUG] " .. PREFIX .. ": ExecuteCommand LUA_ACTION Some_Action",
				"[DEBUG] " .. PREFIX .. ": no command handler for Some_Action" }, lines)
		end)

		it("looks at its version again at 5 s and 10 s while Director answers nothing", function()
			local env, c4 = fake.load_driver(DRIVER, {})
			c4.config_info.version = ""
			env.OnDriverLateInit("DIT_ADDING")
			assert.equal("", env.Properties["Driver Version"])
			assert.equal(1, lookups(c4))
			c4.advance(4999)
			assert.equal(1, lookups(c4))
			c4.advance(1)
			assert.equal(2, lookups(c4), "the second look at 5 s")
			c4.config_info.version = "7"
			c4.advance(10000)
			assert.equal(3, lookups(c4), "the third 10 s later")
			assert.equal("7", env.Properties["Driver Version"])
			c4.advance(60000)
			assert.equal(3, lookups(c4), "found: no fourth look")
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("gives up after the third look", function()
			local env, c4 = fake.load_driver(DRIVER, {})
			c4.config_info.version = ""
			env.OnDriverLateInit("DIT_ADDING")
			c4.advance(15000)
			assert.equal(3, lookups(c4))
			c4.advance(3600000)
			assert.equal(3, lookups(c4))
			assert.equal("", env.Properties["Driver Version"])
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("shows the build's own stamp when Director answers the lookup with nothing", function()
			with_module("common.build_version", function() return "196" end, function()
				local env, c4 = fake.load_driver(DRIVER, {})
				c4.config_info.version = ""
				env.OnDriverLateInit("DIT_ADDING")
				assert.equal("196", env.Properties["Driver Version"])
				c4.advance(60000)
				assert.equal(1, lookups(c4), "no second look")
				env.OnDriverDestroyed("DIT_UPDATING")
			end)
		end)

		it("keeps one look pending when late init runs again, and stops it on destroy", function()
			local env, c4 = fake.load_driver(DRIVER, {})
			c4.config_info.version = ""
			env.OnDriverLateInit("DIT_STARTUP")
			c4.advance(5000)
			assert.equal(2, lookups(c4), "the second look; the third is due 10 s later")
			env.OnDriverLateInit("DIT_UPDATING")
			assert.equal(3, lookups(c4), "late init looks again at once")
			c4.advance(5000)
			assert.equal(4, lookups(c4), "the new chain's second look")
			c4.advance(5000)
			assert.equal(4, lookups(c4), "the replaced chain's third look never comes")
			env.OnDriverDestroyed("DIT_UPDATING")
			assert.same({}, c4.active_timers())
			c4.config_info.version = "7"
			c4.advance(3600000)
			assert.equal(4, lookups(c4))
			assert.equal("", env.Properties["Driver Version"], "no stray write after the destroy")
			assert.has_no.errors(function() env.OnDriverDestroyed("DIT_UPDATING") end, "nothing pending is fine")
		end)

		it("answers an action, a command, a proxy message or a property it does not know with nothing", function()
			local env, c4 = fake.load_driver(DRIVER, {})
			env.OnDriverLateInit("DIT_STARTUP")
			c4.calls = {}
			local lines = capture_log()
			assert.has_no.errors(function()
				env.ExecuteCommand("LUA_ACTION", { ACTION = "Some Action" })
				env.ExecuteCommand("DEV_RELOAD", {})
				env.ReceivedFromProxy(5001, "NO_SUCH_COMMAND", {})
				env.ReceivedFromProxy(5002, "ON", {})
				env.OnPropertyChanged("Driver Version")
			end)
			assert.same({}, c4.calls)
			assert.same({}, lines)
			env.OnDriverDestroyed("DIT_UPDATING")
		end)

		it("makes no network call at start while TV Address is empty: the search waits for its timer", function()
			local env, c4 = fake.load_driver(DRIVER, {})
			env.OnDriverInit("DIT_ADDING")
			env.OnDriverLateInit("DIT_ADDING")
			assert.same({}, c4.transfers)
			for _, name in ipairs({ "CreateNetworkConnection", "NetConnect", "SendToNetwork", "SendToDevice",
				"SendToProxy" }) do
				assert.same({}, c4.calls_to(name), name)
			end
			env.OnDriverDestroyed("DIT_UPDATING")
		end)
	end)

	describe("build kind", function()
		it("a dev build's Driver Version reads <build>-dev, Director's number or the stamp alike", function()
			with_build_kind("dev", function()
				local env = fake.load_driver(DRIVER, {})
				env.OnDriverLateInit("DIT_ADDING")
				assert.equal("1-dev", env.Properties["Driver Version"])
				with_module("common.build_version", function() return "196" end, function()
					local again = fake.load_driver(DRIVER, {})
					again.C4.config_info.version = ""
					again.OnDriverLateInit("DIT_ADDING")
					assert.equal("196-dev", again.Properties["Driver Version"])
				end)
			end)
		end)

		it("a dev build keeps a version that says -dev already as it is", function()
			with_build_kind("dev", function()
				local env, c4 = fake.load_driver(DRIVER, {})
				c4.config_info.version = "196-dev"
				env.OnDriverLateInit("DIT_ADDING")
				assert.equal("196-dev", env.Properties["Driver Version"])
			end)
		end)

		it("a dev build leaves the Lua command window as dp3 opened it", function()
			with_build_kind("dev", function()
				local env, c4 = fake.load_driver(DRIVER, {})
				env.OnDriverInit("DIT_ADDING")
				assert.same({}, c4.calls_to("AllowExecute"))
			end)
		end)

		it("a release build locks the Lua command window in OnDriverInit and shows the bare number", function()
			with_build_kind("release", function()
				local env, c4 = fake.load_driver(DRIVER, {})
				env.OnDriverInit("DIT_ADDING")
				assert.same({ "AllowExecute", false }, { c4.calls[1].name, c4.calls[1].args[1] }, "first of all")
				for i = 2, #c4.calls do
					local name = c4.calls[i].name
					assert.truthy(name == "PersistGetValue" or name == "AddVariable",
						"then only what is safe in OnDriverInit: " .. name)
				end
				assert.equal(1, #c4.calls_to("AllowExecute"))
				env.OnDriverLateInit("DIT_ADDING")
				assert.equal("1", env.Properties["Driver Version"])
			end)
		end)

		it("a release build carries on when AllowExecute fails, with a warning", function()
			with_build_kind("release", function()
				local env, c4 = fake.load_driver(DRIVER, {})
				function c4:AllowExecute() error("not here") end
				local lines = capture_log()
				assert.has_no.errors(function() env.OnDriverInit("DIT_ADDING") end)
				assert.equal(1, #lines)
				assert.truthy(lines[1]:find("^%[WARN%] " .. PREFIX_PAT .. ": C4:AllowExecute%(false%) failed: .*not here"),
					lines[1])
			end)
		end)

		it("a release build never loads the dev loop, even a copy an earlier dev build left behind", function()
			local stub = stub_devloop()
			with_devloop(function() return stub end, function()
				with_build_kind("release", function()
					local env = fake.load_driver(DRIVER, { ["Dev Server"] = DEV_SERVER })
					assert.is_nil(package.loaded["common.devloop"], "not even required")
					assert.is_nil(require("common.dispatch").properties["Dev_Server"])
					env.OnDriverInit("DIT_STARTUP")
					env.OnDriverLateInit("DIT_STARTUP")
					env.Properties["Dev Server"] = OTHER_SERVER
					env.OnPropertyChanged("Dev Server")
					assert.same({}, stub.calls)
				end)
			end)
		end)

		it("takes a build kind it does not know for a run from source: no lock, no suffix", function()
			with_build_kind("beta", function()
				local env, c4 = fake.load_driver(DRIVER, {})
				env.OnDriverInit("DIT_ADDING")
				env.OnDriverLateInit("DIT_ADDING")
				assert.same({}, c4.calls_to("AllowExecute"))
				assert.equal("1", env.Properties["Driver Version"])
			end)
		end)

		it("reads the kind afresh at every load, never an answer an earlier install left in package.loaded", function()
			local env = fake.load_driver(DRIVER, {})
			-- What a Lua state Director kept across an install might still hold.
			package.loaded["common.build_kind"] = "dev"
			local ok, err = pcall(function()
				local chunk = assert(loadfile("src/" .. DRIVER .. "/driver.lua"))
				setfenv(chunk, env)
				chunk()
				env.OnDriverLateInit("DIT_UPDATING")
				assert.equal("1", env.Properties["Driver Version"], "this package has no build_kind module")
			end)
			package.loaded["common.build_kind"] = nil
			assert(ok, err)
		end)
	end)

	describe("dev loop hook", function()
		it("starts the loop last in late init when Dev Server holds a host:port, trimmed", function()
			local stub = stub_devloop()
			with_devloop(function() return stub end, function()
				local env = fake.load_driver(DRIVER, { ["Dev Server"] = " " .. DEV_SERVER .. " " })
				local version_at_start
				stub.start = function(host)
					version_at_start = env.Properties["Driver Version"]
					stub.calls[#stub.calls + 1] = { "start", host }
				end
				env.OnDriverInit("DIT_STARTUP")
				assert.same({}, stub.calls)
				env.OnDriverLateInit("DIT_STARTUP")
				assert.same({ { "start", DEV_SERVER } }, stub.calls, "the replay of the row waits for late init")
				assert.equal("1", version_at_start, "the rest of late init ran first")
			end)
		end)

		it("follows Dev Server changes after late init: a new host starts it there, empty stops it", function()
			local stub = stub_devloop()
			with_devloop(function() return stub end, function()
				local env = fake.load_driver(DRIVER, { ["Dev Server"] = DEV_SERVER })
				env.OnDriverLateInit("DIT_STARTUP")
				local lines = capture_log()
				env.Properties["Dev Server"] = OTHER_SERVER
				env.OnPropertyChanged("Dev Server")
				env.Properties["Dev Server"] = "  "
				env.OnPropertyChanged("Dev Server")
				assert.same({ { "start", DEV_SERVER }, { "start", OTHER_SERVER }, { "stop" } }, stub.calls)
				assert.same({ PREFIX .. ": dev loop: starting against " .. OTHER_SERVER }, lines)
			end)
		end)

		it("with an empty Dev Server only passes the replay's stop on, and starts nothing", function()
			local stub = stub_devloop()
			with_devloop(function() return stub end, function()
				local env = fake.load_driver(DRIVER, {})
				env.OnDriverLateInit("DIT_STARTUP")
				assert.same({ { "stop" } }, stub.calls)
			end)
		end)

		it("a package without common.devloop has no Dev Server handler and prints nothing", function()
			local printed = with_print(function()
				with_devloop(function() error("module 'common.devloop' not found: release build") end, function()
					local env, c4 = fake.load_driver(DRIVER, { ["Dev Server"] = DEV_SERVER })
					assert.is_nil(require("common.dispatch").properties["Dev_Server"])
					env.OnDriverLateInit("DIT_STARTUP")
					env.Properties["Dev Server"] = ""
					env.OnPropertyChanged("Dev Server")
					assert.equal("1", env.Properties["Driver Version"])
					assert.same({}, c4.transfers, "no loop, no request")
					for _, args in ipairs(c4.calls_to("SetTimer")) do
						assert.is_false(args[2], "no repeating timer: the loop's poll is the only one")
					end
					env.OnDriverDestroyed("DIT_UPDATING")
				end)
			end)
			assert.same({}, printed)
		end)

		it("takes the controller's wording for a missing module as a release build too", function()
			local printed = with_print(function()
				with_devloop(function() error("An unknown error occurred") end, function()
					fake.load_driver(DRIVER, {})
					assert.is_nil(require("common.dispatch").properties["Dev_Server"])
				end)
			end)
			assert.same({}, printed)
		end)

		it("says so through print when the dev loop fails to load for another reason", function()
			local printed = with_print(function()
				with_devloop(function() error("boom") end, function()
					fake.load_driver(DRIVER, {})
					assert.is_nil(require("common.dispatch").properties["Dev_Server"])
				end)
			end)
			assert.equal(1, #printed)
			assert.truthy(printed[1]:find("^%[ERROR%] " .. PREFIX_PAT .. ": common%.devloop failed to load: .*boom"),
				printed[1])
		end)

		it("comes through the dev loop's reload: the loop is asked for the same host again, nothing doubles", function()
			local stub = stub_devloop()
			with_devloop(function() return stub end, function()
				local env, c4 = fake.load_driver(DRIVER, { ["Dev Server"] = DEV_SERVER })
				c4.config_info.version = ""
				env.OnDriverLateInit("DIT_STARTUP")
				assert.equal(1, lookups(c4), "a version look pending when the reload comes")
				-- The reload (common/devloop.lua): OnDriverDestroyed, the driver's
				-- modules cleared but the loop's own, driver.lua again, both inits.
				env.OnDriverDestroyed("DIT_UPDATING")
				assert.same({}, c4.active_timers(), "the old code's timers, every module's, are gone")
				for name in pairs(package.loaded) do
					if (name:match("^common%.") or name:match("^vz%.")) and name ~= "common.log"
						and name ~= "common.devloop" then
						package.loaded[name] = nil
					end
				end
				local chunk = assert(loadfile("src/" .. DRIVER .. "/driver.lua"))
				setfenv(chunk, env)
				chunk()
				env.OnDriverInit("DIT_UPDATING")
				env.OnDriverLateInit("DIT_UPDATING")
				assert.same({ { "start", DEV_SERVER }, { "start", DEV_SERVER } }, stub.calls,
					"once per late init; start is the loop's to make idempotent for one host")
				assert.equal(2, lookups(c4))
				c4.advance(5000)
				assert.equal(3, lookups(c4), "one chain of version looks, the new code's")
				c4.advance(10000)
				assert.equal(4, lookups(c4))
				env.Properties["Dev Server"] = ""
				env.OnPropertyChanged("Dev Server")
				assert.same({ "stop" }, stub.calls[3], "the new code's handler answers")
			end)
		end)

		it("drives the real common/devloop.lua: Dev Server starts it, clearing the row stops it", function()
			local env, c4 = fake.load_driver(DRIVER, { ["Dev Server"] = DEV_SERVER })
			local devloop = require("common.devloop") -- the instance the driver loaded
			local real_print = _G.print
			_G.print = function() end -- the loop's own messages bypass log.sink
			local ok, err = pcall(function()
				env.OnDriverLateInit("DIT_STARTUP")
				assert.is_true(devloop.running())
				local repeating = {}
				for _, args in ipairs(c4.calls_to("SetTimer")) do
					if args[2] == true then repeating[#repeating + 1] = args[1] end
				end
				assert.same({ devloop.INTERVAL_MS }, repeating, "one repeating poll timer")
				local to_server = 0
				for _, t in ipairs(c4.transfers) do
					if t.url:find("http://" .. DEV_SERVER .. "/", 1, true) == 1 then to_server = to_server + 1 end
				end
				assert.truthy(to_server >= 1, "the loop talks to the dev server")
				assert.equal(DRIVER, devloop.own_tree(), "it polls for this driver's tree")

				env.Properties["Dev Server"] = ""
				env.OnPropertyChanged("Dev Server")
				assert.is_false(devloop.running())
			end)
			devloop.stop()
			_G.print = real_print
			assert(ok, err)
		end)
	end)
end)
