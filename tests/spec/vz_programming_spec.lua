-- vz/programming.lua: the events, variables, conditionals and commands of
-- docs/v1-design.md §5. Runs against tests/helpers/fake_c4.lua for
-- AddVariable, SetVariable, FireEventByID and timers, and plain stubs for
-- the client, the proxy, power and the menu catalogue. Also holds the XML
-- of docs/driver-xml-surface.md (and of driver.xml, once it declares the
-- elements) to the tables. Placeholders only.
local fake = require("helpers.fake_c4")
local programming_mod = require("vz.programming")
local keys = require("vz.keys")
local apps = require("vz.apps")

local function recording_log()
	local log = { lines = {} }
	for _, level in ipairs({ "debug", "info", "warn", "error", "always" }) do
		log[level] = function(fmt, ...)
			local ok, msg = pcall(string.format, fmt, ...)
			table.insert(log.lines, level .. ": " .. (ok and msg or tostring(fmt)))
		end
	end
	return log
end

local function memory_persist(values)
	local store = { values = values or {} }
	store.get = function(key) return store.values[key] end
	store.set = function(key, value) store.values[key] = value end
	return store
end

local function ok_result(value)
	return { ok = true, kind = "ok", items = { { CNAME = "item", VALUE = value, HASHVAL = 7 } } }
end

-- A client stub: records requests, sets and key presses; answers with
-- `respond(kind, desc_or_list)` (default: ok, nothing).
local function stub_client(respond)
	local c = { requests = {}, sets = {}, presses = {} }
	respond = respond or function() return { ok = true, kind = "ok", items = {} } end
	function c:request(desc, done)
		self.requests[#self.requests + 1] = desc
		if done then done(respond("request", desc)) end
		return true
	end
	function c:set(builder, read_desc, opts, done)
		local put = builder(7)
		self.sets[#self.sets + 1] = { put = put, read = read_desc, opts = opts }
		if done then done(respond("set", put, opts)) end
		return true
	end
	function c:keys(list, done)
		self.presses[#self.presses + 1] = list
		if done then done(respond("keys", list)) end
		return true
	end
	function c:paired() return true end
	return c
end

local function stub_rows()
	local r = { actions = {} }
	function r:last_action(text) self.actions[#self.actions + 1] = text end
	function r:last() return self.actions[#self.actions] end
	return r
end

local unpack_list = unpack -- Lua 5.1

local function stub_menus(options)
	local m = { options = options or {}, sets = {}, runs = {}, answer = { true } }
	function m:menu_options(feature) return self.options[feature] end
	function m:menu_set(feature, value, done)
		self.sets[#self.sets + 1] = { feature, value }
		done(unpack_list(self.answer))
	end
	function m:menu_action(feature, done)
		self.runs[#self.runs + 1] = feature
		done(unpack_list(self.answer))
	end
	return m
end

-- A fresh controller, variables added and a started programming object.
local function setup(opts)
	opts = opts or {}
	local c4 = fake.install_c4()
	local persist = memory_persist(opts.seen and { ["vz.seen"] = opts.seen } or nil)
	local log = recording_log()
	local seeds = programming_mod.add_variables({ c4 = c4, persist = persist, log = log })
	local rows = stub_rows()
	local client = opts.client or stub_client(opts.respond)
	local p = programming_mod.new({
		c4 = c4, log = log, persist = persist, seeds = seeds, rows = rows,
		client = client, power = opts.power, tvproxy = opts.tvproxy, menus = opts.menus,
		poller = opts.poller or { kick = function() end },
	})
	if opts.start ~= false then
		p:start()
	end
	return p, c4, rows, client, persist, log
end

local function sets_of(c4, name)
	local out = {}
	for _, args in ipairs(c4.calls_to("SetVariable")) do
		if name == nil or args[1] == name then
			out[#out + 1] = args[2]
		end
	end
	return out
end

-- The XML of one top-level element in a text: the first <tag>...</tag>.
local function block(text, tag)
	return text and text:match("<" .. tag .. ">(.-)</" .. tag .. ">")
end

local function items_of(body)
	local items = {}
	for item in (body:match("<items>(.-)</items>") or ""):gmatch("<item>(.-)</item>") do
		items[#items + 1] = item
	end
	return items
end

local function unescape(s)
	return (s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&amp;", "&"))
end

local function read_file(path)
	local f = io.open(path, "r")
	if not f then return nil end
	local text = f:read("*a")
	f:close()
	return text
end

-- The XML fences of docs/driver-xml-surface.md, joined.
local function surface_xml()
	local doc = assert(read_file("docs/driver-xml-surface.md"), "docs/driver-xml-surface.md is missing")
	local parts = {}
	for fence in doc:gmatch("```xml\n(.-)```") do
		-- the layout sketch of section 1 elides its contents with "..."
		if not fence:find("...", 1, true) then
			parts[#parts + 1] = fence
		end
	end
	return table.concat(parts, "\n")
end

local function parse_commands(xml)
	local out = {}
	for body in (block(xml, "commands") or ""):gmatch("<command>(.-)</command>") do
		local c = { name = unescape(body:match("<name>(.-)</name>")),
			description = unescape(body:match("<description>(.-)</description>")),
			sort_order = tonumber(body:match("<sort_order>(.-)</sort_order>")), params = {} }
		for pb in (body:match("<params>(.-)</params>") or ""):gmatch("<param>(.-)</param>") do
			local items = items_of(pb)
			for i, it in ipairs(items) do items[i] = unescape(it) end
			c.params[#c.params + 1] = { name = pb:match("<name>(.-)</name>"), type = pb:match("<type>(.-)</type>"),
				minimum = tonumber(pb:match("<minimum>(.-)</minimum>")),
				maximum = tonumber(pb:match("<maximum>(.-)</maximum>")), items = items }
		end
		out[#out + 1] = c
	end
	return out
end

local function parse_events(xml)
	local out = {}
	for body in (block(xml, "events") or ""):gmatch("<event>(.-)</event>") do
		out[#out + 1] = { id = tonumber(body:match("<id>(.-)</id>")), name = body:match("<name>(.-)</name>"),
			description = body:match("<description>(.-)</description>"),
			sort_order = tonumber(body:match("<sort_order>(.-)</sort_order>")) }
	end
	return out
end

local function parse_conditionals(xml)
	local out = {}
	for body in (block(xml, "conditionals") or ""):gmatch("<conditional>(.-)</conditional>") do
		out[#out + 1] = { id = tonumber(body:match("<id>(.-)</id>")), name = body:match("<name>(.-)</name>"),
			type = body:match("<type>(.-)</type>"), description = body:match("<description>(.-)</description>"),
			statement = body:match("<condition_statement>(.-)</condition_statement>"),
			true_text = body:match("<true_text>(.-)</true_text>"), false_text = body:match("<false_text>(.-)</false_text>"),
			items = items_of(body) }
	end
	return out
end

-- Every check of the XML against the tables, for one XML text.
local function check_xml(xml, where)
	local commands = parse_commands(xml)
	assert.are.equal(#programming_mod.COMMANDS, #commands, where .. ": commands")
	for i, c in ipairs(programming_mod.COMMANDS) do
		local x = commands[i]
		assert.are.equal(c.name, x.name, where)
		assert.are.equal(c.description, x.description, where .. " " .. c.name)
		assert.are.equal(i - 1, x.sort_order, where .. " " .. c.name)
		assert.are.equal(#(c.params or {}), #x.params, where .. " " .. c.name)
		for j, p in ipairs(c.params or {}) do
			local xp = x.params[j]
			assert.are.equal(p.name, xp.name, where .. " " .. c.name)
			assert.are.equal(p.type, xp.type, where .. " " .. c.name)
			assert.are.equal(p.minimum, xp.minimum, where .. " " .. c.name)
			assert.are.equal(p.maximum, xp.maximum, where .. " " .. c.name)
			assert.are.same(p.items or {}, xp.items, where .. " " .. c.name)
		end
	end
	local events = parse_events(xml)
	assert.are.equal(#programming_mod.EVENTS, #events, where .. ": events")
	for i, e in ipairs(programming_mod.EVENTS) do
		assert.are.same({ id = e.id, name = e.name, description = e.description, sort_order = e.id }, events[i], where)
	end
	local conds = parse_conditionals(xml)
	assert.are.equal(#programming_mod.CONDITIONALS, #conds, where .. ": conditionals")
	for i, c in ipairs(programming_mod.CONDITIONALS) do
		local x = conds[i]
		assert.are.equal(c.id, x.id, where)
		assert.are.equal(c.name, x.name, where)
		assert.are.equal(c.type, x.type, where)
		assert.are.equal(c.description, x.description, where)
		assert.are.equal(c.statement, x.statement, where)
		assert.are.equal(c.true_text, x.true_text, where)
		assert.are.equal(c.false_text, x.false_text, where)
		assert.are.same(c.items or {}, x.items, where)
	end
end

describe("vz.programming", function()
	it("loads without touching C4", function()
		local saved_c4, saved_mod = rawget(_G, "C4"), package.loaded["vz.programming"]
		rawset(_G, "C4", setmetatable({}, { __index = function(_, k) error("C4." .. tostring(k) .. " read at load") end }))
		package.loaded["vz.programming"] = nil
		local ok, err = pcall(require, "vz.programming")
		rawset(_G, "C4", saved_c4)
		package.loaded["vz.programming"] = saved_mod
		assert.is_true(ok, err)
	end)

	describe("the tables of §5", function()
		it("has the fourteen events with fixed ids from 0, each described after When with NAME", function()
			local names = { "Powered On", "Powered Off", "Turned On Outside Control4", "Turned Off Outside Control4",
				"Input Changed", "Input Changed Outside Control4", "App Changed", "Volume Changed", "Mute Changed",
				"Went Offline", "Came Online", "Pairing Lost", "Power-On Failed", "Address Changed" }
			assert.are.equal(#names, #programming_mod.EVENTS)
			for i, name in ipairs(names) do
				local e = programming_mod.EVENTS[i]
				assert.are.equal(i - 1, e.id)
				assert.are.equal(name, e.name)
				assert.is_truthy(e.description:find("^When "), name)
				assert.is_truthy(e.description:find("NAME", 1, true), name)
			end
		end)

		it("has the eight variables in their order and types", function()
			local want = { { "POWER", "BOOL" }, { "INPUT", "STRING" }, { "INPUT_NAME", "STRING" }, { "APP", "STRING" },
				{ "VOLUME", "NUMBER" }, { "MUTE", "BOOL" }, { "ONLINE", "BOOL" }, { "POWER_MODE", "STRING" } }
			for i, w in ipairs(want) do
				assert.are.equal(w[1], programming_mod.VARIABLES[i].name)
				assert.are.equal(w[2], programming_mod.VARIABLES[i].type)
			end
			assert.are.equal(#want, #programming_mod.VARIABLES)
		end)

		it("has the five conditionals with ids from 0, NAME in each", function()
			local want = { { "IS_ON", "BOOL" }, { "CURRENT_INPUT", "LIST" }, { "CURRENT_APP", "STRING" },
				{ "IS_MUTED", "BOOL" }, { "IS_ONLINE", "BOOL" } }
			for i, w in ipairs(want) do
				local c = programming_mod.CONDITIONALS[i]
				assert.are.equal(i - 1, c.id)
				assert.are.equal(w[1], c.name)
				assert.are.equal(w[2], c.type)
				assert.is_truthy(c.description:find("NAME", 1, true))
			end
			assert.are.same({ "HDMI 1", "HDMI 2", "HDMI 3", "HDMI 4", "Component", "SmartCast" },
				programming_mod.CONDITIONALS[2].items)
		end)

		it("has the commands of §5 by name, each with NAME in its description", function()
			local want = { "Launch App", "Launch Custom App", "Send Key", "Type Text", "Set Volume", "Set Picture Mode",
				"Blank Screen On", "Blank Screen Off", "Sleep Timer", "Select Input", "Restart TV", "Bass", "Treble",
				"Balance" }
			for i, name in ipairs(want) do
				local c = programming_mod.COMMANDS[i]
				assert.are.equal(name, c.name)
				assert.is_truthy(c.description:find("NAME", 1, true), name)
				for j, p in ipairs(c.params or {}) do
					assert.is_truthy(c.description:find("PARAM" .. j, 1, true), name .. " PARAM" .. j)
					if p.type == "LIST" then
						assert.is_true(#p.items > 0, name)
					end
				end
			end
			assert.are.equal(#want, #programming_mod.COMMANDS)
		end)

		it("lists every vz.keys name in Send Key and no forbidden code", function()
			local items = programming_mod.COMMANDS[3].params[1].items
			assert.are.equal(#keys.names(), #items)
			for i, name in ipairs(keys.names()) do
				assert.are.equal(programming_mod.KEY_LABELS[name], items[i], name)
				local k = keys.lookup(name)
				assert.is_false(keys.is_forbidden(k.codeset, k.code), name)
			end
		end)

		it("lists the catalogue in Launch App after SmartCast Home", function()
			local items = programming_mod.COMMANDS[1].params[1].items
			assert.are.equal("SmartCast Home", items[1])
			for i, app in ipairs(apps) do
				assert.are.equal(app.name, items[i + 1])
			end
		end)
	end)

	describe("the XML", function()
		it("of docs/driver-xml-surface.md matches the tables", function()
			check_xml(surface_xml(), "driver-xml-surface.md")
		end)

		it("of driver.xml matches them too, once it declares them", function()
			local xml = read_file("src/vizio_smartcast/driver.xml")
			if not (xml and block(xml, "commands") and block(xml, "events") and block(xml, "conditionals")) then
				return
			end
			check_xml(xml, "driver.xml")
		end)
	end)

	describe("add_variables", function()
		it("adds every variable in order, read-only, with its default", function()
			local c4 = fake.install_c4()
			local seeds = programming_mod.add_variables({ c4 = c4, persist = memory_persist() })
			local added = c4.calls_to("AddVariable")
			assert.are.equal(8, #added)
			for i, v in ipairs(programming_mod.VARIABLES) do
				assert.are.same({ v.name, v.default, v.type, true, false }, added[i])
				assert.is_true(seeds.added[v.name])
			end
			assert.are.same({}, seeds.known)
		end)

		it("seeds the persisted last values, and only valid ones", function()
			local c4 = fake.install_c4()
			local persist = memory_persist({ ["vz.seen"] = { POWER = "1", INPUT = "hdmi2", VOLUME = "abc",
				MUTE = "maybe", APP = "Netflix" } })
			local seeds = programming_mod.add_variables({ c4 = c4, persist = persist })
			assert.are.equal("1", c4.variables.POWER.value)
			assert.are.equal("hdmi2", c4.variables.INPUT.value)
			assert.are.equal("0", c4.variables.VOLUME.value)
			assert.are.equal("0", c4.variables.MUTE.value)
			assert.are.equal("Netflix", c4.variables.APP.value)
			assert.is_true(seeds.known.POWER)
			assert.is_nil(seeds.known.VOLUME)
		end)
	end)

	describe("set_var and fire", function()
		it("holds a value set before start and writes it at start", function()
			local p, c4 = setup({ start = false })
			p:set_var("VOLUME", 22)
			assert.are.same({}, sets_of(c4))
			p:start()
			assert.are.same({ "22" }, sets_of(c4, "VOLUME"))
		end)

		it("writes a variable once per change, BOOL as 1 and 0, and persists the values", function()
			local p, c4, _, _, persist = setup()
			assert.is_true(p:set_var("MUTE", true))
			assert.is_false(p:set_var("MUTE", "1"))
			p:set_var("POWER", false)
			assert.are.same({ "1" }, sets_of(c4, "MUTE"))
			assert.are.same({}, sets_of(c4, "POWER")) -- already "0"
			assert.are.equal("1", persist.values["vz.seen"].MUTE)
			assert.is_false(p:set_var("NOPE", 1))
			assert.is_false(p:set_var("VOLUME", "loud"))
		end)

		it("fires by name or id with FireEventByID, never before start", function()
			local p, c4 = setup({ start = false })
			assert.is_false(p:fire("Pairing Lost"))
			assert.are.same({}, c4.events_fired)
			p:start()
			assert.is_true(p:fire("Pairing Lost"))
			assert.is_true(p:fire(13))
			assert.is_false(p:fire("No Such Event"))
			assert.are.same({ 11, 13 }, c4.events_fired)
			assert.are.same({ fired = 2, last = "Address Changed" }, p:counts())
		end)
	end)

	describe("on_change", function()
		it("learns the first values quietly, then fires each change after its variable", function()
			local p, c4 = setup()
			p:on_change("input", "hdmi1", nil)
			p:on_change("volume", 30, nil)
			p:on_change("mute", false, nil)
			p:on_change("reachable", true, nil)
			assert.are.same({}, c4.events_fired)
			assert.are.equal("hdmi1", c4.variables.INPUT.value)
			assert.are.equal("HDMI 1", c4.variables.INPUT_NAME.value)
			p:on_change("input", "hdmi2", "hdmi1")
			p:on_change("volume", 31, 30)
			p:on_change("mute", true, false)
			p:on_change("reachable", false, true)
			p:on_change("reachable", true, false)
			assert.are.same({ 4, 7, 8, 9, 10 }, c4.events_fired)
			assert.are.equal("HDMI 2", c4.variables.INPUT_NAME.value)
			-- the variable is set before its event
			local order = {}
			for _, call in ipairs(c4.calls) do
				if (call.name == "SetVariable" and call.args[1] == "INPUT" and call.args[2] == "hdmi2")
					or (call.name == "FireEventByID" and call.args[1] == 4) then
					order[#order + 1] = call.name
				end
			end
			assert.are.same({ "SetVariable", "FireEventByID" }, order)
		end)

		it("leaves power and the outside events to their owners", function()
			local p, c4 = setup()
			p:on_change("power", true, false, true)
			p:on_change("input", "hdmi1", nil, true)
			p:on_change("input", "hdmi3", "hdmi1", true)
			assert.are.same({}, sets_of(c4, "POWER"))
			assert.are.same({ 4 }, c4.events_fired)
		end)

		it("fires a change from the persisted value at start (EC4 L13)", function()
			local p, c4 = setup({ seen = { INPUT = "hdmi1", APP = "Netflix" } })
			p:on_change("input", "hdmi4", nil)
			p:on_change("app", { name_space = 3, app_id = "1" }, nil)
			assert.are.same({ 4 }, c4.events_fired)
		end)

		it("names apps and fires App Changed, also when one closes", function()
			local p, c4 = setup()
			p:on_change("app", { name_space = 3, app_id = "1" }, nil)
			p:on_change("app", { name_space = 5, app_id = "1" }, {})
			p:on_change("app", nil, {})
			assert.are.equal("", c4.variables.APP.value)
			assert.are.same({ 6, 6 }, c4.events_fired)
		end)

		it("relabels INPUT_NAME when the TV's list names an unmapped input", function()
			local p, c4 = setup()
			p:on_change("input", "av1", nil)
			assert.are.equal("AV1", c4.variables.INPUT_NAME.value)
			p:on_change("inputs", { { cname = "av1", name = "AV", label = "AV" } }, nil)
			assert.are.equal("AV", c4.variables.INPUT_NAME.value)
		end)

		it("writes POWER_MODE in short words", function()
			local p, c4 = setup()
			p:power_mode("Quick Start")
			assert.are.equal("Quick Start", c4.variables.POWER_MODE.value)
			p:power_mode("Eco Mode")
			assert.are.equal("Eco", c4.variables.POWER_MODE.value)
			p:power_mode(nil)
			assert.are.equal("Unknown", c4.variables.POWER_MODE.value)
		end)
	end)

	describe("test", function()
		it("answers the BOOL conditionals by true or false text and LOGIC", function()
			local p = setup()
			p:set_var("POWER", true)
			assert.is_true(p:test("IS_ON", {}))
			assert.is_true(p:test("IS_ON", { VALUE = "True" }))
			assert.is_false(p:test("IS_ON", { VALUE = "False" }))
			assert.is_true(p:test("IS_ON", { VALUE = "False", LOGIC = "NOT_EQUAL" }))
			assert.is_false(p:test(3, { VALUE = "True" }))
			assert.is_false(p:test("IS_ONLINE", {}))
		end)

		it("compares the current input by name and the app as text", function()
			local p = setup()
			p:on_change("input", "hdmi2", nil)
			assert.is_true(p:test("CURRENT_INPUT", { VALUE = "HDMI 2", LOGIC = "EQUAL" }))
			assert.is_false(p:test("CURRENT_INPUT", { VALUE = "HDMI 1", LOGIC = "EQUAL" }))
			assert.is_true(p:test(1, { VALUE = "HDMI 1", LOGIC = "NOT_EQUAL" }))
			p:on_change("app", { name_space = 3, app_id = "1" }, nil)
			assert.is_true(p:test("CURRENT_APP", { VALUE = " netflix ", LOGIC = "EQUAL" }))
			assert.is_false(p:test("CURRENT_APP", { VALUE = "YouTube" }))
			assert.is_false(p:test("NO_SUCH", {}))
		end)
	end)

	describe("param_list", function()
		it("answers the TV's own picture modes and sleep timer choices", function()
			local menus = stub_menus({ picture_mode = { "Standard", "Calibrated" }, sleep_timer = { "Off", "30 minutes" } })
			local p = setup({ menus = menus })
			assert.are.same({ "Standard", "Calibrated" }, p:param_list("Set Picture Mode", "Mode"))
			assert.are.same({ "Off", "30 minutes" }, p:param_list("Sleep Timer", "Time"))
			assert.are.same({}, p:param_list("Launch App", "App"))
			assert.are.same({}, p:param_list("Sleep Timer", "Other"))
		end)

		it("answers one item that says why before the list is known", function()
			local p = setup({ menus = stub_menus({}) })
			assert.are.same({ programming_mod.NO_LIST_ITEM }, p:param_list("Set Picture Mode", "Mode"))
		end)
	end)

	describe("commands", function()
		it("are refused before start", function()
			local p, _, rows, client = setup({ start = false })
			p:command("Send Key", { Key = "Up" })
			assert.are.same({}, client.presses)
			assert.are.equal("Send Key: the driver is still starting", rows:last())
		end)

		it("registers a handler for each command in dispatch.commands", function()
			local p = setup()
			local dispatch = { commands = {} }
			p:register(dispatch)
			for _, c in ipairs(programming_mod.COMMANDS) do
				assert.is_function(dispatch.commands[(c.name:gsub(" ", "_"))], c.name)
			end
		end)

		describe("Send Key", function()
			it("presses a key by label or name, and refuses an unknown one", function()
				local p, _, rows, client = setup()
				p:command("Send Key", { Key = "Volume Up" })
				p:command("Send_Key", { Key = "back" })
				p:command("Send Key", { Key = "7" })
				assert.are.same({ "VOL_UP", "BACK", "DIGIT_7" }, client.presses)
				p:command("Send Key", { Key = "Store Demo" })
				assert.are.equal("Send Key: unknown key", rows:last())
				assert.are.equal(3, #client.presses)
			end)

			it("sends Power On and Power Off through vz.power, never as a bare key", function()
				local calls = {}
				local power = { on = function(_, why) calls[#calls + 1] = "on " .. why end,
					off = function(_, why) calls[#calls + 1] = "off " .. why end }
				local p, _, _, client = setup({ power = power })
				p:command("Send Key", { Key = "Power On" })
				p:command("Send Key", { Key = "POWER_OFF" })
				assert.are.same({ "on programming: Send Key Power On", "off programming: Send Key Power Off" }, calls)
				assert.are.same({}, client.presses)
			end)

			it("says a failed press in Last Action", function()
				local p, _, rows = setup({ respond = function() return { ok = false, kind = "timeout" } end })
				p:command("Send Key", { Key = "OK" })
				assert.are.equal("Send Key OK: timeout", rows:last())
			end)
		end)

		describe("Type Text", function()
			it("types ASCII in chunks of 32 keys", function()
				local p, _, _, client = setup()
				p:command("Type Text", { Text = string.rep("a", 40) })
				assert.are.equal(2, #client.presses)
				assert.are.equal(32, #client.presses[1])
				assert.are.equal(8, #client.presses[2])
				assert.are.equal(97, client.presses[1][1].code)
			end)

			it("refuses non-ASCII, empty and overlong text", function()
				local p, _, rows, client = setup()
				p:command("Type Text", { Text = "caf\195\169" })
				assert.are.equal("Type Text: printable ASCII only", rows:last())
				p:command("Type Text", { Text = "" })
				assert.are.equal("Type Text: no text given", rows:last())
				p:command("Type Text", { Text = string.rep("a", 129) })
				assert.are.equal("Type Text: at most 128 characters", rows:last())
				assert.are.same({}, client.presses)
			end)
		end)

		describe("Launch App", function()
			it("launches a catalogue app and reads back that it runs", function()
				local respond = function(kind, desc)
					if kind == "request" and desc.name == "current_app" then
						return { ok = true, kind = "ok", item = { VALUE = { NAME_SPACE = 3, APP_ID = "1", MESSAGE = "" } } }
					end
					return { ok = true, kind = "ok", items = {} }
				end
				local p, c4, rows, client = setup({ respond = respond })
				p:command("Launch App", { App = "Netflix" })
				assert.are.equal("/app/launch", client.requests[1].path)
				assert.are.equal("Launching Netflix", rows:last())
				c4.advance(programming_mod.LAUNCH_VERIFY_MS)
				assert.are.equal("/app/current", client.requests[2].path)
				assert.are.equal("Netflix is running", rows:last())
			end)

			it("says when the app did not start", function()
				local respond = function(kind, desc)
					if kind == "request" and desc.name == "current_app" then
						return { ok = true, kind = "ok", item = { VALUE = { NAME_SPACE = 5, APP_ID = "1" } } }
					end
					return { ok = true, kind = "ok", items = {} }
				end
				local p, c4, rows = setup({ respond = respond })
				p:command("Launch App", { App = "Netflix" })
				c4.advance(programming_mod.LAUNCH_VERIFY_MS)
				assert.are.equal("Netflix did not start", rows:last())
			end)

			it("goes home with the HOME key and refuses an unknown app", function()
				local p, _, rows, client = setup()
				p:command("Launch App", { App = "SmartCast Home" })
				assert.are.same({ "HOME" }, client.presses)
				p:command("Launch App", { App = "No Such App" })
				assert.are.equal("Launch App: unknown app", rows:last())
				assert.are.same({}, client.requests)
			end)
		end)

		describe("Launch Custom App", function()
			it("launches by name space and id without a message", function()
				local p, _, _, client = setup()
				p:command("Launch Custom App", { NAME_SPACE = "2", APP_ID = "4242", MESSAGE = "" })
				assert.are.equal("/app/launch", client.requests[1].path)
				assert.are.equal(2, client.requests[1].body.VALUE.NAME_SPACE)
				assert.are.equal("4242", client.requests[1].body.VALUE.APP_ID)
			end)

			it("refuses a message the catalogue does not ship, and a bad name space", function()
				local p, _, rows, client = setup()
				p:command("Launch Custom App", { NAME_SPACE = "2", APP_ID = "4242", MESSAGE = "http://example.test/" })
				assert.are.equal("Launch Custom App: refused", rows:last())
				p:command("Launch Custom App", { NAME_SPACE = "300", APP_ID = "1" })
				assert.are.equal("Launch Custom App: name space 0 to 255", rows:last())
				assert.are.same({}, client.requests)
			end)
		end)

		describe("Set Volume and Select Input", function()
			it("go through the proxy when the driver hands it over", function()
				local got = {}
				local tvproxy = { received = function(_, cmd, params) got[#got + 1] = { cmd, params } end }
				local p, _, _, client = setup({ tvproxy = tvproxy })
				p:command("Set Volume", { Level = "35" })
				p:command("Select Input", { Input = "HDMI 2" })
				assert.are.same({ { "SET_VOLUME_LEVEL", { LEVEL = "35", OUTPUT = "4000" } },
					{ "SET_INPUT", { INPUT = "1001" } } }, got)
				assert.are.same({}, client.sets)
			end)

			it("write and read back through the client without the proxy", function()
				local p, _, _, client = setup()
				p:command("Set Volume", { Level = 40 })
				p:command("Select Input", { Input = "Component" })
				assert.are.equal("set_volume", client.sets[1].put.name)
				assert.are.equal(40, client.sets[1].put.body.VALUE)
				assert.is_true(client.sets[1].opts.expect(40, ok_result(40)))
				assert.is_false(client.sets[1].opts.expect(39, ok_result(39)))
				assert.are.equal("comp", client.sets[2].put.body.VALUE)
				assert.is_true(client.sets[2].opts.expect("COMP"))
				assert.is_false(client.sets[2].opts.expect("HDMI-1"))
			end)

			it("refuse a level out of range and an unknown input", function()
				local p, _, rows = setup()
				p:command("Set Volume", { Level = "150" })
				assert.are.equal("Set Volume: a level from 0 to 100", rows:last())
				p:command("Select Input", { Input = "HDMI 9" })
				assert.are.equal("Select Input: unknown input", rows:last())
			end)
		end)

		describe("menu commands", function()
			it("set the picture mode only to one of the TV's modes, in its spelling", function()
				local menus = stub_menus({ picture_mode = { "Standard", "Calibrated Dark" } })
				local p, _, rows = setup({ menus = menus })
				p:command("Set Picture Mode", { Mode = "calibrated dark" })
				assert.are.same({ { "picture_mode", "Calibrated Dark" } }, menus.sets)
				assert.are.equal("Picture mode: Calibrated Dark", rows:last())
				p:command("Set Picture Mode", { Mode = programming_mod.NO_LIST_ITEM })
				assert.are.equal("Set Picture Mode: not one of the TV's modes", rows:last())
				assert.are.equal(1, #menus.sets)
			end)

			it("set the sleep timer, and say why a write failed", function()
				local menus = stub_menus({ sleep_timer = { "Off", "30 minutes" } })
				menus.answer = { false, "the TV did not take it" }
				local p, _, rows = setup({ menus = menus })
				p:command("Sleep Timer", { Time = "30 minutes" })
				assert.are.same({ { "sleep_timer", "30 minutes" } }, menus.sets)
				assert.are.equal("Sleep timer: the TV did not take it", rows:last())
			end)

			it("blank the screen by its menu action and light it again with Back", function()
				local menus = stub_menus({})
				local p, _, rows, client = setup({ menus = menus })
				p:command("Blank Screen On", {})
				assert.are.same({ "blank_screen" }, menus.runs)
				assert.are.equal("Blank screen: done", rows:last())
				p:command("Blank Screen Off", {})
				assert.are.same({ "BACK" }, client.presses)
			end)

			it("restart the TV and set the tone through the catalogue", function()
				local menus = stub_menus({})
				local p, _, rows = setup({ menus = menus })
				p:command("Restart TV", {})
				p:command("Bass", { Level = "3" })
				p:command("Balance", { Level = "-10" })
				assert.are.same({ "restart" }, menus.runs)
				assert.are.same({ { "bass", 3 }, { "balance", -10 } }, menus.sets)
				p:command("Treble", { Level = "x" })
				assert.are.equal("Treble: a whole number", rows:last())
			end)

			it("say so when there is no catalogue yet", function()
				local p, _, rows = setup()
				p:command("Blank Screen On", {})
				assert.are.equal("Blank screen: not available yet", rows:last())
			end)
		end)
	end)
end)
