-- vz/poller.lua: the state poll (docs/smartcast-client-design.md §2.2):
-- the cadences (on 10 s, standby 30 s, unreachable 60 s, fast 1 s for 15 s
-- after kick(), the 5 s retry before Not Answering), the content of each
-- tick, on_change per field, the input list when an input is not in it, the
-- lost token, stop(). Runs the real vz.client and vz.proto over
-- tests/helpers/fake_c4.lua, with a small TV that answers the transfers by
-- path (placeholders only, contract §1.9).
local fake = require("helpers.fake_c4")
local json = require("dkjson")
local proto = require("vz.proto")
local client_mod = require("vz.client")
local poller_mod = require("vz.poller")

local HOST = "10.0.2.160"
local TOKEN = "Zx-TEST-TOKEN-NOT-REAL"
local P = proto.PATHS

local function envelope(result, items, item)
	return json.encode({ STATUS = { RESULT = result, DETAIL = result }, ITEMS = items, ITEM = item, URI = "/test" })
end

local REQUIRES_PAIRING = json.encode({ STATUS = { RESULT = "REQUIRES_PAIRING", DETAIL = "Pairing is required" } })
local NOT_FOUND_HTML = "<html><head><title>404 Not Found</title></head><body>Not Found</body></html>"

local function default_inputs()
	return {
		{ cname = "hdmi1", name = "HDMI-1", label = "Apple TV" },
		{ cname = "hdmi2", name = "HDMI-2", label = "" },
		{ cname = "hdmi3", name = "HDMI-3", label = "" },
		{ cname = "hdmi4", name = "HDMI-4", label = "" },
		{ cname = "cast", name = "CAST", label = "" },
	}
end

-- The fake TV's answer to a GET of `path`: code, body; nil leaves the
-- transfer unanswered (a silent or slow TV).
local function tv_answer(tv, path, headers)
	if tv.silent or tv.hold then
		return nil
	end
	if tv.override[path] then
		return tv.override[path][1], tv.override[path][2]
	end
	if path == P.POWER_MODE then
		return 200, envelope("SUCCESS", { { CNAME = "power_mode", TYPE = "T_VALUE_V1", VALUE = tv.power } })
	end
	if headers.AUTH ~= TOKEN or not tv.token_ok then
		return 403, REQUIRES_PAIRING
	end
	if path == P.CURRENT_INPUT then
		return 200, envelope("SUCCESS", { { CNAME = "current_input", TYPE = "T_STRING_V1", VALUE = tv.input,
			HASHVAL = 101, ENABLED = "FALSE", HIDDEN = "TRUE" } })
	elseif path == P.NAME_INPUT then
		local items = {}
		for i, input in ipairs(tv.inputs) do
			items[i] = { CNAME = input.cname, NAME = input.name, TYPE = "T_DEVICE_V1",
				VALUE = { NAME = input.label, METADATA = "" } }
		end
		return 200, envelope("SUCCESS", items)
	elseif path == P.VOLUME then
		return 200, envelope("SUCCESS", { { CNAME = "volume", TYPE = "T_VALUE_V1", VALUE = tv.volume, HASHVAL = 202 } })
	elseif path == P.MUTE then
		return 200, envelope("SUCCESS", { { CNAME = "mute", TYPE = "T_LIST_V1", VALUE = tv.mute, HASHVAL = 303 } })
	elseif path == P.APP_CURRENT then
		return 200, envelope("SUCCESS", nil, { TYPE = "T_APP_V1", VALUE = tv.app })
	end
	return 404, NOT_FOUND_HTML
end

local function setup(opts)
	opts = opts or {}
	local c4 = fake.install_c4()
	local env = { host = HOST, token = TOKEN }
	if opts.token == false then
		env.token = nil
	end
	local quiet = {}
	for _, level in ipairs({ "debug", "info", "warn", "error" }) do
		quiet[level] = function() end
	end
	local ctx = {
		host = function() return env.host end,
		port = function() return 7345 end,
		token = function() return env.token end,
		url_factory = function() return c4:url() end,
		timer = { set_timer = function(ms, fn) return c4:SetTimer(ms, fn) end },
		now_ms = function() return c4.now_ms end,
		log = quiet,
		proto = proto,
		-- a power transition in flight (the driver wires it to vz.power)
		settling = function() return env.settling == true end,
	}
	ctx.client = client_mod.new(ctx)
	local s = {
		c4 = c4, env = env, ctx = ctx, client = ctx.client, poller = poller_mod.new(ctx),
		tv = { power = 1, input = "HDMI-1", volume = 20, mute = "Off", inputs = default_inputs(), token_ok = true,
			app = { NAME_SPACE = 2, APP_ID = "1" }, override = {} },
		served = {}, changes = {},
	}
	s.poller.on_change(function(field, new, old, cause)
		table.insert(s.changes, { field = field, new = new, old = old, cause = cause })
	end)
	return s
end

local SHORT = {
	[P.POWER_MODE] = "power", [P.CURRENT_INPUT] = "input", [P.NAME_INPUT] = "inputs", [P.VOLUME] = "volume",
	[P.MUTE] = "mute", [P.APP_CURRENT] = "app",
}

-- Answers the open transfers, one at a time as the client sends them, until
-- none is open or the TV leaves one unanswered.
local function serve(s)
	for _ = 1, 100 do
		local open = s.c4.open_transfers()
		if #open == 0 then
			return
		end
		assert.equal(1, #open, "one request in flight")
		local t = open[1]
		local path = t.url:match("^https://[^/]+(/.*)$")
		local code, body = tv_answer(s.tv, path, t.headers)
		if code == nil then
			return
		end
		table.insert(s.served, SHORT[path] or path)
		t:respond(code, body)
	end
	error("serve: too many requests")
end

-- What was read since the last call, in order.
local function reads(s)
	local out = s.served
	s.served = {}
	return out
end

local function advance(s, ms)
	s.c4.advance(ms)
	serve(s)
end

-- The delay of the poller's armed timer (the only timer while the client is idle).
local function next_delay(s)
	local active = s.c4.active_timers()
	assert.equal(1, #active, "one timer armed")
	return active[1].due - s.c4.now_ms
end

local function changes_of(s, field)
	local out = {}
	for _, c in ipairs(s.changes) do
		if c.field == field then
			out[#out + 1] = c
		end
	end
	return out
end

describe("vz.poller", function()
	describe("tick content", function()
		it("reads power, input, volume, mute, the app and the input list on the first tick of a TV that is on", function()
			local s = setup()
			s.poller:start()
			serve(s)
			assert.same({ "power", "input", "volume", "mute", "app", "inputs" }, reads(s))
			local st = s.poller:state()
			assert.is_true(st.power)
			assert.equal("hdmi1", st.input)
			assert.equal(20, st.volume)
			assert.is_false(st.mute)
			assert.same({ name_space = 2, app_id = "1" }, st.app)
			assert.equal(5, #st.inputs)
			assert.equal("Apple TV", st.inputs[1].label)
			assert.is_true(st.reachable)
			assert.equal(s.c4.now_ms, st.last_ok_ms)
			assert.equal(poller_mod.ON_MS, next_delay(s))
		end)

		it("reads the app every 3rd tick and the input list every 30th", function()
			local s = setup()
			s.poller:start()
			serve(s)
			reads(s)
			local apps, lists = 0, 0
			for _ = 1, 30 do
				advance(s, 10000)
				for _, r in ipairs(reads(s)) do
					if r == "app" then apps = apps + 1 end
					if r == "inputs" then lists = lists + 1 end
				end
			end
			-- ticks 1..30 after the first (counter 1..30): the app on 3, 6, ..., 30; the list on 30
			assert.equal(10, apps)
			assert.equal(1, lists)
			advance(s, 10000)
			assert.same({ "power", "input", "volume", "mute" }, reads(s))
		end)

		it("reads only power_mode while the TV is off, every 30 s", function()
			local s = setup()
			s.tv.power = 0
			s.poller:start()
			serve(s)
			assert.same({ "power" }, reads(s))
			assert.is_false(s.poller:state().power)
			assert.equal(poller_mod.STANDBY_MS, next_delay(s))
			advance(s, 29999)
			assert.same({}, reads(s))
			advance(s, 1)
			assert.same({ "power" }, reads(s))
		end)

		it("reads only power_mode while unpaired", function()
			local s = setup({ token = false })
			s.poller:start()
			serve(s)
			assert.same({ "power" }, reads(s))
			assert.is_true(s.poller:state().power)
			assert.is_nil(s.poller:state().input)
			advance(s, 10000)
			assert.same({ "power" }, reads(s))
		end)

		it("starts the counter again each time the TV comes on", function()
			local s = setup()
			s.poller:start()
			serve(s)
			advance(s, 10000)
			reads(s)
			s.tv.power = 0
			advance(s, 10000)
			assert.same({ "power" }, reads(s))
			s.tv.power = 1
			advance(s, 30000)
			assert.same({ "power", "input", "volume", "mute", "app", "inputs" }, reads(s))
		end)

		it("reads mute On as true and clamps nothing a sane TV sends", function()
			local s = setup()
			s.tv.mute = "On"
			s.tv.volume = 100
			s.poller:start()
			serve(s)
			assert.is_true(s.poller:state().mute)
			assert.equal(100, s.poller:state().volume)
		end)

		it("takes a power_mode answer of another kind as an answer, without keyed reads", function()
			local s = setup()
			s.tv.override[P.POWER_MODE] = { 403, REQUIRES_PAIRING }
			s.poller:start()
			serve(s)
			assert.same({ "power" }, reads(s))
			assert.is_true(s.poller:state().reachable)
			assert.is_nil(s.poller:state().power)
			assert.equal(poller_mod.STANDBY_MS, next_delay(s))
		end)
	end)

	describe("on_change", function()
		it("reports each field that changed, once, with the old value", function()
			local s = setup()
			s.poller:start()
			serve(s)
			local first = {}
			for _, c in ipairs(s.changes) do
				first[c.field] = (first[c.field] or 0) + 1
				assert.is_nil(c.old)
			end
			assert.same({ reachable = 1, power = 1, input = 1, volume = 1, mute = 1, app = 1, inputs = 1 }, first)
			s.changes = {}
			advance(s, 10000)
			assert.same({}, s.changes)
			s.tv.volume = 35
			s.tv.input = "HDMI-2"
			advance(s, 10000)
			assert.equal(2, #s.changes)
			assert.same({ field = "volume", new = 35, old = 20 }, changes_of(s, "volume")[1])
			assert.same({ field = "input", new = "hdmi2", old = "hdmi1" }, changes_of(s, "input")[1])
		end)

		-- tvsim I3 (#54): Control4 switched to HDMI 2 (tvproxy's read-back
		-- told it), then a person went back to HDMI 1 before the next poll
		it("compares with a value learned from another module's read-back (#54)", function()
			local s = setup()
			s.poller:start()
			serve(s)
			s.changes = {}
			s.poller:learned("input", "hdmi2")
			assert.same({}, s.changes, "learned is not a change")
			assert.equal("hdmi2", s.poller:state().input)
			advance(s, 10000) -- the TV still reads HDMI-1
			assert.same({ field = "input", new = "hdmi1", old = "hdmi2" }, changes_of(s, "input")[1])
		end)

		it("compares tables by content: a list read again unchanged is no change", function()
			local s = setup()
			s.poller:start()
			serve(s)
			s.changes = {}
			for _ = 1, 30 do
				advance(s, 10000)
			end
			assert.same({}, changes_of(s, "inputs"))
			assert.same({}, changes_of(s, "app"))
			s.tv.app = nil -- the app closed
			for _ = 1, 3 do
				advance(s, 10000)
			end
			local app = changes_of(s, "app")
			assert.equal(1, #app)
			assert.is_nil(app[1].new)
		end)

		it("accepts the colon call for the setter, and survives a listener that raises", function()
			local s = setup()
			local seen = 0
			s.poller:on_change(function()
				seen = seen + 1
				error("listener bug")
			end)
			s.poller:start()
			serve(s)
			assert.equal(7, seen)
			assert.is_true(s.poller:state().reachable)
		end)
	end)

	describe("cadences", function()
		it("calls a silent TV unreachable after two failed ticks 5 s apart, then polls every 60 s", function()
			local s = setup()
			s.poller:start()
			serve(s)
			s.changes = {}
			s.tv.silent = true
			advance(s, 10000) -- tick: power_mode, unanswered
			advance(s, 5000) -- its deadline
			assert.same({}, s.changes)
			assert.equal(poller_mod.RETRY_MS, next_delay(s))
			advance(s, 5000)
			advance(s, 5000)
			assert.same({ field = "reachable", new = false, old = true }, changes_of(s, "reachable")[1])
			assert.same({ field = "power", new = nil, old = true }, changes_of(s, "power")[1])
			assert.is_false(s.poller:state().reachable)
			assert.equal("hdmi1", s.poller:state().input) -- the rest keeps the last value read
			assert.equal(poller_mod.UNREACHABLE_MS, next_delay(s))
			s.tv.silent = false
			advance(s, 60000)
			assert.is_true(s.poller:state().reachable)
			assert.is_true(s.poller:state().power)
			assert.equal(poller_mod.ON_MS, next_delay(s))
		end)

		it("counts a no_host as a failed tick while the client says the TV stopped answering", function()
			local s = setup()
			s.poller:start()
			serve(s)
			s.changes = {}
			s.tv.silent = true
			advance(s, 10000) -- tick: power_mode, unanswered
			advance(s, 5000) -- its deadline: the client's verdict is no answer
			assert.is_false(s.client:reachable())
			s.env.host = nil -- vz.address withholds the TV until its identity answers again
			advance(s, 5000) -- the retry: no_host
			advance(s, 1)
			assert.same({ field = "reachable", new = false, old = true }, changes_of(s, "reachable")[1])
			assert.same({ field = "power", new = nil, old = true }, changes_of(s, "power")[1])
			assert.equal(poller_mod.UNREACHABLE_MS, next_delay(s))
		end)

		it("takes a no_host without the client's verdict as nothing learned", function()
			local s = setup()
			s.env.host = nil -- no address yet
			s.poller:start()
			advance(s, 1)
			advance(s, poller_mod.STANDBY_MS)
			advance(s, 1)
			assert.is_nil(s.poller:state().reachable)
			assert.same({}, s.changes)
			assert.equal(poller_mod.STANDBY_MS, next_delay(s))
		end)

		it("gives a TV silent from the start its first verdict after the retry", function()
			local s = setup()
			s.tv.silent = true
			s.poller:start()
			advance(s, 5000)
			assert.is_nil(s.poller:state().reachable)
			advance(s, 5000)
			advance(s, 5000)
			assert.same({ { field = "reachable", new = false, old = nil } }, s.changes)
		end)

		it("forgives one failed tick when the next one answers", function()
			local s = setup()
			s.poller:start()
			serve(s)
			s.changes = {}
			s.tv.silent = true
			advance(s, 10000)
			advance(s, 5000)
			s.tv.silent = false
			advance(s, 5000)
			assert.same({}, s.changes)
			assert.equal(poller_mod.ON_MS, next_delay(s))
		end)

		it("times the next tick from the end of the last one", function()
			local s = setup()
			s.tv.power = 0
			s.tv.hold = true
			s.poller:start()
			advance(s, 3000)
			s.tv.hold = false
			serve(s)
			assert.equal(poller_mod.STANDBY_MS, next_delay(s))
		end)

		it("polls every second for 15 s after kick(), then goes back to its cadence", function()
			local s = setup()
			s.poller:start()
			serve(s)
			reads(s)
			advance(s, 4000)
			s.poller:kick()
			assert.equal(poller_mod.FAST_MS, next_delay(s))
			local ticks = 0
			for _ = 1, 15 do
				advance(s, 1000)
				local r = reads(s)
				assert.equal("power", r[1])
				ticks = ticks + 1
			end
			assert.equal(15, ticks)
			assert.equal(poller_mod.ON_MS, next_delay(s))
		end)

		it("lets a tick in progress schedule its successor at the fast cadence after kick()", function()
			local s = setup()
			s.tv.hold = true
			s.poller:start()
			s.poller:kick()
			assert.equal(1, #s.c4.open_transfers())
			s.tv.hold = false
			serve(s)
			assert.equal(poller_mod.FAST_MS, next_delay(s))
		end)

		it("does not delay a tick already due sooner than the fast cadence", function()
			local s = setup()
			s.tv.silent = true
			s.poller:start()
			advance(s, 5000) -- the first failure: retry in 5 s
			advance(s, 4500)
			s.poller:kick()
			assert.equal(500, next_delay(s))
		end)
	end)

	-- Hardware 2026-12-06 (the E65-E1): mute read false -> true a second after
	-- POWER_OFF (MUTE_CHANGED and Mute Changed fired), true -> false at the
	-- next wake, and the input cast -> hdmi2 right after it (Input Changed
	-- Outside Control4 fired).
	describe("power transitions", function()
		it("keeps the mute Control4 heard while the TV shuts down: no change at the off, none at the wake", function()
			local s = setup()
			s.poller:start()
			serve(s)
			reads(s)
			s.changes = {}
			s.env.settling = true -- a Control4 OFF in flight
			s.poller:kick()
			s.tv.mute = "On" -- the E65 mutes itself while it shuts down
			advance(s, 1000)
			assert.same({ "power", "input", "volume", "mute" }, reads(s))
			assert.same({}, changes_of(s, "mute"))
			assert.is_false(s.poller:state().mute)
			s.tv.power = 0
			advance(s, 1000)
			s.env.settling = false -- the OFF confirmed
			advance(s, 30000)
			s.tv.power, s.tv.mute = 1, "Off" -- the next wake
			advance(s, 30000)
			advance(s, 10000)
			assert.same({}, changes_of(s, "mute"))
			assert.is_false(s.poller:state().mute)
		end)

		it("reports a mute that still differs once the transition has ended, once", function()
			local s = setup()
			s.poller:start()
			serve(s)
			s.changes = {}
			s.env.settling = true
			s.poller:kick()
			s.tv.mute = "On"
			advance(s, 1000)
			assert.same({}, s.changes)
			s.env.settling = false
			advance(s, 1000)
			assert.same({ { field = "mute", new = true, old = false } }, s.changes)
			advance(s, 1000)
			assert.equal(1, #s.changes)
		end)

		it("gives the first input after the TV came on the cause power_on, and later ones none", function()
			local s = setup()
			s.tv.input = "CAST"
			s.poller:start()
			serve(s)
			assert.equal("cast", s.poller:state().input)
			s.tv.power = 0 -- turned off
			advance(s, 10000)
			s.changes = {}
			s.tv.power, s.tv.input = 1, "HDMI-2" -- on again, by its remote: on its last physical input
			advance(s, 30000)
			assert.same({ field = "input", new = "hdmi2", old = "cast", cause = "power_on" }, changes_of(s, "input")[1])
			s.tv.input = "HDMI-1" -- someone at the TV
			advance(s, 10000)
			assert.same({ field = "input", new = "hdmi1", old = "hdmi2" }, changes_of(s, "input")[2])
		end)

		it("holds an input read while a Control4 ON settles, then reports it with the cause power_on", function()
			local s = setup()
			s.tv.input = "CAST"
			s.poller:start()
			serve(s)
			s.tv.power = 0
			advance(s, 10000)
			s.changes = {}
			s.env.settling = true -- the ON's Input Switch Delay
			s.tv.power, s.tv.input = 1, "HDMI-2"
			advance(s, 30000)
			assert.same({}, changes_of(s, "input"))
			assert.equal("cast", s.poller:state().input)
			assert.equal(1, #changes_of(s, "power"), "power and the rest are reported as ever")
			s.env.settling = false
			advance(s, 10000)
			assert.same({ { field = "input", new = "hdmi2", old = "cast", cause = "power_on" } }, changes_of(s, "input"))
		end)

		it("takes the first input after the TV came on even when it did not change, so later ones have no cause", function()
			local s = setup()
			s.poller:start()
			serve(s)
			s.tv.power = 0
			advance(s, 10000)
			s.tv.power = 1
			advance(s, 30000)
			s.changes = {}
			s.tv.input = "HDMI-3"
			advance(s, 10000)
			assert.same({ { field = "input", new = "hdmi3", old = "hdmi1" } }, changes_of(s, "input"))
		end)
	end)

	describe("the input list", function()
		it("reads the list in the same tick when the current input is not in it, once per unknown value", function()
			local s = setup()
			s.poller:start()
			serve(s)
			reads(s)
			s.tv.input = "HDMI-5"
			advance(s, 10000)
			assert.same({ "power", "input", "volume", "mute", "inputs" }, reads(s))
			assert.equal("hdmi5", s.poller:state().input)
			advance(s, 10000)
			assert.same({ "power", "input", "volume", "mute" }, reads(s))
			s.tv.input = "HDMI-6"
			table.insert(s.tv.inputs, { cname = "hdmi6", name = "HDMI-6", label = "Blu-ray" })
			advance(s, 10000)
			assert.same({ "power", "input", "volume", "mute", "app", "inputs" }, reads(s))
			assert.equal("hdmi6", s.poller:state().input)
			assert.equal(6, #s.poller:state().inputs)
		end)

		it("reads SMARTCAST as the cast input", function()
			local s = setup()
			s.tv.input = "SMARTCAST"
			s.poller:start()
			serve(s)
			assert.equal("cast", s.poller:state().input)
		end)

		it("reports the input once, after the list it needed", function()
			local s = setup()
			s.tv.input = "HDMI-2"
			s.poller:start()
			serve(s)
			local input = changes_of(s, "input")
			assert.equal(1, #input)
			assert.equal("hdmi2", input[1].new)
		end)
	end)

	describe("what the firmware lacks, and the lost token", function()
		it("stops asking for a read the firmware answers 404 until start() runs again", function()
			local s = setup()
			s.tv.override[P.APP_CURRENT] = { 404, NOT_FOUND_HTML }
			s.poller:start()
			serve(s)
			assert.same({ "power", "input", "volume", "mute", "app", "inputs" }, reads(s))
			for _ = 1, 3 do
				advance(s, 10000)
			end
			for _, r in ipairs(reads(s)) do
				assert.not_equal("app", r)
			end
			s.poller:stop()
			s.poller:start()
			serve(s)
			local again = reads(s)
			assert.equal("app", again[5])
		end)

		it("ends the keyed reads on REQUIRES_PAIRING, then checks the token once an hour", function()
			local saved = poller_mod.AUTH_RECHECK_MS
			poller_mod.AUTH_RECHECK_MS = 60000
			local ok, err = pcall(function()
				local s = setup()
				local lost = 0
				s.client.on_auth_lost(function() lost = lost + 1 end)
				s.tv.token_ok = false
				s.poller:start()
				serve(s)
				assert.same({ "power", "input" }, reads(s))
				assert.equal(1, lost)
				assert.is_true(s.poller:state().reachable)
				for _ = 1, 6 do
					advance(s, 10000)
					assert.same({ "power" }, reads(s))
				end
				advance(s, 10000) -- 60 s after the first tick that saw the refusal
				assert.same({ "power", "input" }, reads(s))
				assert.equal(1, lost)
				s.tv.token_ok = true
				for _ = 1, 6 do
					advance(s, 10000)
				end
				reads(s)
				advance(s, 10000)
				assert.equal("input", reads(s)[2])
				assert.is_true(s.client:paired())
				advance(s, 10000)
				assert.same({ "power", "input", "volume", "mute" }, reads(s))
			end)
			poller_mod.AUTH_RECHECK_MS = saved
			assert(ok, err)
		end)
	end)

	describe("start and stop", function()
		it("stops for good: no tick, and no change from an answer still on its way", function()
			local s = setup()
			s.tv.hold = true
			s.poller:start()
			assert.is_true(s.poller:running())
			s.poller:stop()
			assert.is_false(s.poller:running())
			s.tv.hold = false
			serve(s)
			assert.same({}, s.changes)
			advance(s, 120000)
			assert.same({ "power" }, reads(s)) -- only the one answered after stop()
			assert.equal(1, #s.c4.transfers)
			s.poller:kick()
			assert.same({}, s.c4.active_timers())
		end)

		it("starts again after a stop, and ignores a second start", function()
			local s = setup()
			s.poller:start()
			s.poller:start()
			assert.equal(1, #s.c4.transfers)
			serve(s)
			s.poller:stop()
			s.poller:start()
			serve(s)
			assert.equal(poller_mod.ON_MS, next_delay(s))
		end)

		it("hands out a copy of its state", function()
			local s = setup()
			s.poller:start()
			serve(s)
			local st = s.poller:state()
			st.power = false
			assert.is_true(s.poller:state().power)
		end)

		it("keeps its cadence when the client has been stopped under it", function()
			local s = setup()
			s.client:stop()
			s.poller:start()
			assert.equal(0, #s.c4.transfers)
			assert.is_nil(s.poller:state().reachable)
			assert.equal(poller_mod.STANDBY_MS, next_delay(s))
		end)

		it("needs a client", function()
			assert.has_error(function() poller_mod.new({}) end)
		end)
	end)
end)
