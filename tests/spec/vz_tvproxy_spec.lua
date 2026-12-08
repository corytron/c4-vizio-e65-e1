-- vz/tvproxy.lua: the tv proxy on binding 5001 (docs/v1-design.md section 6,
-- D13, D14, D16, D19, D21; R02 sections 3, 4, 7, 8, 10): every command of
-- the union mapped, refused with a trace or logged; PASSTHROUGH unwrapped;
-- notifications only from the TV's own answers, with the template's
-- parameter names; outside changes firing their events. The first part
-- runs on stub collaborators (client, poller, power) and a manual clock;
-- the last part runs the real vz.client and vz.proto over
-- tests/helpers/fake_c4.lua with a small TV (placeholders only).
local proto = require("vz.proto")
local keys = require("vz.keys")
local tvproxy_mod = require("vz.tvproxy")

local function new_clock()
	local clock = { now = 0, timers = {} }
	clock.timer = {
		set_timer = function(ms, fn)
			local t = { due = clock.now + ms, fn = fn }
			function t.Cancel(self)
				self.cancelled = true
			end
			table.insert(clock.timers, t)
			return t
		end,
	}
	function clock.now_ms()
		return clock.now
	end
	function clock.advance(ms)
		local target = clock.now + ms
		while true do
			local next_t
			for _, t in ipairs(clock.timers) do
				if not t.cancelled and not t.fired and t.due <= target and (next_t == nil or t.due < next_t.due) then
					next_t = t
				end
			end
			if not next_t then
				break
			end
			clock.now = math.max(clock.now, next_t.due)
			next_t.fired = true
			next_t.fn()
		end
		clock.now = target
	end
	return clock
end

-- A client that records every call; the spec answers through call.done.
local function new_client()
	local c = { calls = {} }
	local function record(method, fields)
		fields.method = method
		table.insert(c.calls, fields)
		return true
	end
	function c.keys(_, list, done)
		return record("keys", { list = list, done = done })
	end
	function c.request(_, desc, done)
		return record("request", { desc = desc, done = done })
	end
	function c.set(_, builder, read_desc, opts, done)
		return record("set", { builder = builder, read = read_desc, opts = opts, done = done })
	end
	-- The calls of one method not yet answered, oldest first.
	function c.open(method)
		local out = {}
		for _, call in ipairs(c.calls) do
			if call.method == method and not call.answered then
				out[#out + 1] = call
			end
		end
		return out
	end
	function c.answer(call, result)
		assert.is_not_nil(call, "a call to answer")
		call.answered = true
		call.done(result)
	end
	return c
end

local function default_inputs()
	return {
		{ cname = "hdmi1", name = "HDMI-1", label = "Apple TV" },
		{ cname = "hdmi2", name = "HDMI-2", label = "HDMI-2" },
		{ cname = "hdmi3", name = "HDMI-3", label = "HDMI-3" },
		{ cname = "hdmi4", name = "HDMI-4", label = "HDMI-4" },
		{ cname = "comp", name = "COMP", label = "COMP" },
		{ cname = "cast", name = "CAST", label = "CAST" },
	}
end

local function new_poller(st)
	local p = { st = st, kicks = 0 }
	function p.state(self)
		local copy = {}
		for k, v in pairs(self.st) do
			copy[k] = v
		end
		return copy
	end
	function p.kick(self)
		self.kicks = self.kicks + 1
	end
	return p
end

local function new_power()
	local p = { calls = {}, held = false }
	function p.on(self, reason)
		table.insert(self.calls, { "on", reason })
	end
	function p.off(self, reason)
		table.insert(self.calls, { "off", reason })
	end
	function p.held_input(self, binding, cname)
		table.insert(self.calls, { "held_input", binding, cname })
		if self.held then
			self.holding = binding -- as vz.power: state().held_input until it hands it on or drops it
		end
		return self.held
	end
	function p.state(self)
		return { held_input = self.holding }
	end
	return p
end

local quiet = {}
for _, level in ipairs({ "debug", "info", "warn", "error" }) do
	quiet[level] = function() end
end

local function setup(opts)
	opts = opts or {}
	local s = {
		clock = new_clock(),
		client = new_client(),
		poller = new_poller({ power = true, reachable = true, input = "hdmi1", inputs = default_inputs() }),
		power = new_power(),
		sent = {}, actions = {}, events = {}, readbacks = {}, bindings = {},
	}
	if opts.power ~= nil then
		s.poller.st.power = opts.power
	end
	local power_obj = s.power
	if opts.no_power then
		power_obj = nil
	end
	s.px = tvproxy_mod.new({
		client = s.client,
		poller = s.poller,
		power = power_obj,
		send_to_proxy = function(binding, name, params)
			table.insert(s.sent, { binding = binding, name = name, params = params })
			if opts.on_send then
				opts.on_send(name, params)
			end
		end,
		last_action = function(text)
			table.insert(s.actions, text)
		end,
		fire = function(event)
			table.insert(s.events, event)
		end,
		on_readback = function(field, value)
			table.insert(s.readbacks, { field, value })
		end,
		on_bindings = function(why)
			table.insert(s.bindings, why)
		end,
		timer = s.clock.timer,
		now_ms = s.clock.now_ms,
		proxy_var = opts.proxy_var,
		log = quiet,
		proto = proto,
		keys = keys,
	})
	return s
end

local function last(t)
	return t[#t]
end

local function names(sent)
	local out = {}
	for i, n in ipairs(sent) do
		out[i] = n.name
	end
	return out
end

-- vz.proto-shaped answers.
local function read_result(value, hashval)
	return { ok = true, kind = "ok", code = 200, items = { { VALUE = value, HASHVAL = hashval or 101 } } }
end

local function confirmed(value)
	local r = read_result(value)
	r.stage, r.confirmed, r.put, r.attempts = "verify", true, { ok = true, kind = "ok" }, 1
	return r
end

-- The keys of the last keys call.
local function pressed(s)
	local call = last(s.client.open("keys"))
	assert.is_not_nil(call, "a key press")
	local out = {}
	for i, k in ipairs(call.list) do
		out[i] = type(k) == "table" and k.code or k
	end
	return out
end

describe("vz.tvproxy", function()
	describe("power", function()
		it("hands ON and OFF to vz.power and tells the proxy nothing yet", function()
			local s = setup()
			assert.equal("power", s.px:received("ON", {}))
			assert.equal("power", s.px:received("OFF", {}))
			assert.same({ { "on", "proxy" }, { "off", "proxy" } }, s.power.calls)
			assert.equal(0, #s.sent, "no echo of a command (T4)")
			assert.equal(2, s.poller.kicks)
		end)

		it("ends a running hold at OFF", function()
			local s = setup()
			s.px:received("START_DOWN", {})
			assert.equal(1, #s.client.open("keys"))
			s.px:received("OFF", {})
			s.client.answer(s.client.open("keys")[1], { ok = true })
			s.clock.advance(2000)
			assert.equal(1, #s.client.calls, "no repeat after OFF")
		end)
	end)

	describe("SET_INPUT", function()
		it("switches at once when power says the TV is on and settled, and answers after the read-back", function()
			local s = setup()
			assert.equal("input", s.px:received("SET_INPUT", { INPUT = 1001 }))
			assert.same({ "held_input", 1001, "hdmi2" }, s.power.calls[1])
			local call = s.client.open("set")[1]
			assert.equal("input", call.opts.key)
			assert.equal(1500, call.opts.settle_ms)
			assert.same(proto.current_input(), call.read)
			assert.same(proto.set_input("hdmi2", 4242), call.builder(4242))
			assert.is_true(call.opts.expect("HDMI-2", read_result("HDMI-2")))
			assert.is_false(call.opts.expect("HDMI-1", read_result("HDMI-1")))
			assert.equal(0, #s.sent, "nothing before the read-back")
			s.client.answer(call, confirmed("HDMI-2"))
			assert.same({ { binding = 5001, name = "INPUT_CHANGED", params = { INPUT = 1001 } } }, s.sent)
			assert.equal("Input HDMI 2", last(s.actions))
			assert.same({ "input", "hdmi2" }, last(s.readbacks))
			assert.equal(0, #s.events, "a Control4 switch is not an outside change")
		end)

		it("answers with the audio binding id when that is what was asked for (Component's 3004)", function()
			local s = setup()
			s.px:received("SET_INPUT", { INPUT = 3004 })
			s.client.answer(s.client.open("set")[1], confirmed("COMP"))
			assert.same({ INPUT = 3004 }, last(s.sent).params)
		end)

		it("answers even when the TV was already on that input", function()
			local s = setup()
			s.px:notify_from_poll("input", "hdmi1", nil)
			s.sent = {}
			s.px:received("SET_INPUT", { INPUT = 1000 })
			local r = read_result("HDMI-1")
			r.stage, r.confirmed, r.skipped = "read", true, true
			s.client.answer(s.client.open("set")[1], r)
			assert.same({ INPUT = 1000 }, last(s.sent).params)
		end)

		it("reads the input binding id under every spelling Director may use", function()
			for _, params in ipairs({ { ["Input Binding ID"] = 1002 }, { InputBindingID = "1002" },
				{ INPUT = "1002", OUTPUT = 4000 }, { BINDING_ID = 1002 } }) do
				local s = setup()
				assert.equal("input", s.px:received("SET_INPUT", params))
				assert.same(proto.set_input("hdmi3", 1), s.client.open("set")[1].builder(1))
			end
		end)

		it("leaves the input to vz.power while it brings the TV up, and answers when the TV reports it", function()
			local s = setup({ power = false })
			s.power.held = true
			s.px:notify_from_poll("power", false, nil)
			s.px:received("ON", {})
			assert.equal("input", s.px:received("SET_INPUT", { INPUT = 1001 }))
			assert.equal(0, #s.client.calls, "power applies it after the power-on and the Input Switch Delay")
			s.sent = {}
			s.poller.st.power = true
			s.px:notify_from_poll("power", true, false)
			s.px:notify_from_poll("input", "hdmi2", "hdmi1")
			assert.same({ "ON", "INPUT_CHANGED" }, names(s.sent))
			assert.same({ INPUT = 1001 }, s.sent[2].params)
			assert.same({}, s.events, "neither change is outside: Control4 asked for both")
		end)

		it("decides by itself when power answers nothing", function()
			local s = setup()
			s.power.held = nil
			s.px:received("SET_INPUT", { INPUT = 1001 })
			assert.equal(1, #s.client.open("set"), "the TV is on: switch now")
			local off = setup({ power = false })
			off.power.held = nil
			off.px:received("SET_INPUT", { INPUT = 1001 })
			assert.equal(0, #off.client.calls, "the TV is off: power keeps it")
		end)

		it("without vz.power, switches when the TV is on and refuses when it is off", function()
			local s = setup({ no_power = true })
			assert.equal("input", s.px:received("SET_INPUT", { INPUT = 1001 }))
			assert.equal(1, #s.client.open("set"))
			local off = setup({ no_power = true, power = false })
			assert.equal("refused", off.px:received("SET_INPUT", { INPUT = 1001 }))
			assert.equal("Not sent: the TV is off", last(off.actions))
		end)

		it("refuses an id outside the map, never mapping it to a default", function()
			local s = setup()
			assert.equal("refused", s.px:received("SET_INPUT", { INPUT = 1005 }))
			assert.equal("Not switched: no input 1005", last(s.actions))
			assert.equal(0, #s.power.calls)
			assert.equal(0, #s.client.calls)
			assert.equal("refused", s.px:received("SET_INPUT", {}))
			assert.equal("Not switched: no input given", last(s.actions))
		end)

		it("refuses an input the TV does not have", function()
			local s = setup()
			table.remove(s.poller.st.inputs, 4)
			assert.equal("refused", s.px:received("SET_INPUT", { INPUT = 1003 }))
			assert.equal("Not switched: TV has no HDMI 4", last(s.actions))
		end)

		it("reports a switch the read-back does not confirm, and tells the proxy the input it saw", function()
			local s = setup()
			s.px:notify_from_poll("input", "hdmi1", nil)
			s.sent = {}
			s.px:received("SET_INPUT", { INPUT = 1001 })
			local r = read_result("HDMI-3")
			r.ok, r.kind, r.stage, r.confirmed = false, "unconfirmed", "verify", false
			s.client.answer(s.client.open("set")[1], r)
			assert.equal("HDMI 2 not confirmed by the TV", last(s.actions))
			assert.same({ { binding = 5001, name = "INPUT_CHANGED", params = { INPUT = 1002 } } }, s.sent)
			assert.same({}, s.events)
		end)

		it("says so when the TV does not answer the switch", function()
			local s = setup()
			s.px:received("SET_INPUT", { INPUT = 1001 })
			s.client.answer(s.client.open("set")[1], { ok = false, kind = "timeout", stage = "read" })
			assert.equal("HDMI 2: the TV is not answering", last(s.actions))
			assert.equal(0, #s.sent)
		end)

		it("sends nothing for a switch a newer one replaced", function()
			local s = setup()
			s.px:received("SET_INPUT", { INPUT = 1001 })
			s.client.answer(s.client.open("set")[1], { ok = false, kind = "superseded" })
			assert.equal(0, #s.sent)
			assert.equal(0, #s.actions)
		end)

		it("answers once when the poll sees the switch before the read-back", function()
			local s = setup()
			s.px:notify_from_poll("input", "hdmi1", nil)
			s.sent = {}
			s.px:received("SET_INPUT", { INPUT = 1001 })
			s.px:notify_from_poll("input", "hdmi2", "hdmi1")
			s.client.answer(s.client.open("set")[1], confirmed("HDMI-2"))
			assert.same({ { binding = 5001, name = "INPUT_CHANGED", params = { INPUT = 1001 } } }, s.sent)
		end)

		it("presses the input key for PULSE_INPUT: the E65 opens its input picker (#24)", function()
			local s = setup()
			assert.equal("key", s.px:received("PULSE_INPUT", {}))
			assert.same({ "INPUT_NEXT" }, pressed(s))
			local v = setup()
			assert.equal("key", v.px:received("TV_VIDEO", { ROOM_ID = 762 })) -- Navigator's Input button
			assert.same({ "INPUT_NEXT" }, pressed(v))
			local g = setup()
			assert.equal("key", g.px:received("GUIDE", {}))
			assert.same({ "HOME" }, pressed(g))
		end)

		it("switches straight to an input from Navigator's input buttons (#24)", function()
			local s = setup()
			s.px:received("INPUT_HDMI2", {})
			assert.same(proto.set_input("hdmi2", 1), s.client.open("set")[1].builder(1))
			s.client.answer(s.client.open("set")[1], confirmed("HDMI-2"))
			assert.same({ INPUT = 1001 }, last(s.sent).params)
		end)

		it("logs the cycling commands as refused: inputs are chosen directly", function()
			for _, name in ipairs({ "INPUT_TOGGLE" }) do
				local s = setup()
				assert.equal("refused", s.px:received(name, {}))
				assert.equal("Not sent: TV inputs are set directly", last(s.actions))
				assert.equal(0, #s.client.calls)
			end
		end)

		it("switch_input switches by binding, cname or label, for vz.power and programming", function()
			local s = setup()
			local results = {}
			assert.is_true(s.px:switch_input("HDMI 3", "programming", function(ok) table.insert(results, ok) end))
			assert.same(proto.set_input("hdmi3", 1), s.client.open("set")[1].builder(1))
			s.client.answer(s.client.open("set")[1], confirmed("HDMI-3"))
			assert.same({ true }, results)
			assert.same({ INPUT = 1002 }, last(s.sent).params)
			assert.is_true(s.px:switch_input(3004, "power"))
			assert.same(proto.set_input("comp", 1), s.client.open("set")[1].builder(1))
			assert.is_false(s.px:switch_input("usb", "programming", function(ok) table.insert(results, ok) end))
			assert.same({ true, false }, results)
		end)
	end)

	describe("logged commands", function()
		it("logs the default-input, output and code commands without a trace", function()
			for _, name in ipairs({ "SET_DEFAULT_INPUT", "GET_DEFAULT_INPUT", "DISCONNECT_OUTPUT", "CONNECT_OUTPUT",
				"EMIT_CODE", "EMIT_MACRO", "SET_UP_DOWN_SWAP", "BINDING_CHANGE_ACTION" }) do
				local s = setup()
				assert.equal("logged", s.px:received(name, { INPUT = 0 }), name)
				assert.equal(0, #s.actions)
				assert.equal(0, #s.client.calls)
				assert.equal(0, #s.power.calls)
			end
		end)

		it("hints that the Inputs row may be read again at the proxy's start and a page load", function()
			local s = setup()
			s.px:received("GET_DEFAULT_INPUT", {})
			s.px:received("SET_DEFAULT_INPUT", { INPUT = 0 })
			s.px:received("DISCONNECT_OUTPUT", {})
			assert.same({ "GET_DEFAULT_INPUT", "SET_DEFAULT_INPUT" }, s.bindings)
		end)
	end)

	describe("volume", function()
		it("steps on PULSE_VOL_UP, then reads the level back and tells the proxy", function()
			local s = setup()
			assert.equal("volume", s.px:received("PULSE_VOL_UP", { OutputBindingID = 4000 }))
			assert.same({ "VOL_UP" }, pressed(s))
			s.client.answer(s.client.open("keys")[1], { ok = true })
			local read = s.client.open("request")[1]
			assert.same(proto.volume(), read.desc)
			s.client.answer(read, read_result(21))
			assert.same({ { binding = 5001, name = "VOLUME_LEVEL_CHANGED", params = { LEVEL = 21, OUTPUT = 4000 } } },
				s.sent)
			assert.same({ "volume", 21 }, last(s.readbacks))
		end)

		it("folds steps that wait into one run, opposite directions cancelling", function()
			local s = setup()
			s.px:received("PULSE_VOL_UP", {})
			for _, name in ipairs({ "PULSE_VOL_UP", "PULSE_VOL_UP", "PULSE_VOL_DOWN", "PULSE_VOL_UP" }) do
				s.px:received(name, {})
			end
			assert.equal(1, #s.client.calls, "nothing more while the first step is in flight")
			s.client.answer(s.client.open("keys")[1], { ok = true })
			assert.same({ "VOL_UP", "VOL_UP" }, pressed(s))
			s.client.answer(s.client.open("keys")[1], { ok = true })
			assert.equal(1, #s.client.open("request"), "one read after the last run")
		end)

		it("caps a run at 8 steps and drops the rest", function()
			local s = setup()
			s.px:received("PULSE_VOL_DOWN", {})
			for _ = 1, 12 do
				s.px:received("PULSE_VOL_DOWN", {})
			end
			s.client.answer(s.client.open("keys")[1], { ok = true })
			assert.equal(8, #pressed(s))
			s.client.answer(s.client.open("keys")[1], { ok = true })
			assert.equal(0, #s.client.open("keys"), "the four extra steps were dropped, never replayed")
		end)

		it("echoes the output binding id the command carried", function()
			local s = setup()
			s.px:received("PULSE_VOL_UP", { OutputBindingID = "4002" })
			s.client.answer(s.client.open("keys")[1], { ok = true })
			s.client.answer(s.client.open("request")[1], read_result(30))
			assert.same({ LEVEL = 30, OUTPUT = 4002 }, last(s.sent).params)
		end)

		it("writes SET_VOLUME_LEVEL with the coalescing key and answers from the read-back", function()
			local s = setup()
			assert.equal("volume", s.px:received("SET_VOLUME_LEVEL", { LEVEL = 35, OUTPUT = 4000 }))
			local call = s.client.open("set")[1]
			assert.equal("volume", call.opts.key)
			assert.same(proto.volume(), call.read)
			assert.same(proto.set_volume(35, 77), call.builder(77))
			assert.is_true(call.opts.expect(35, read_result(35)))
			assert.is_false(call.opts.expect(34, read_result(34)))
			s.client.answer(call, confirmed(35))
			assert.same({ LEVEL = 35, OUTPUT = 4000 }, last(s.sent).params)
		end)

		it("reads the level under the page's spelling, rounds and clamps it", function()
			local s = setup()
			s.px:received("SET_VOLUME_LEVEL", { Level = "41.6" })
			assert.same(proto.set_volume(42, 1), s.client.open("set")[1].builder(1))
			s.px:received("SET_VOLUME_LEVEL", { LEVEL = 150 })
			assert.same(proto.set_volume(100, 1), s.client.open("set")[2].builder(1))
			assert.equal("refused", s.px:received("SET_VOLUME_LEVEL", { LEVEL = "loud" }))
			assert.equal("Not sent: no volume level given", last(s.actions))
		end)

		it("sends nothing for a level a newer one replaced, and the truth for one not confirmed", function()
			local s = setup()
			s.px:received("SET_VOLUME_LEVEL", { LEVEL = 30 })
			s.px:received("SET_VOLUME_LEVEL", { LEVEL = 31 })
			local calls = s.client.open("set")
			s.client.answer(calls[1], { ok = false, kind = "superseded" })
			assert.equal(0, #s.sent)
			local r = read_result(29)
			r.ok, r.kind, r.stage = false, "unconfirmed", "verify"
			s.client.answer(calls[2], r)
			assert.same({ LEVEL = 29, OUTPUT = 4000 }, last(s.sent).params)
			assert.equal("Volume 31 not confirmed by the TV", last(s.actions))
		end)

		it("never takes a PUT's own answer as the level", function()
			local s = setup()
			s.px:received("SET_VOLUME_LEVEL", { LEVEL = 30 })
			local r = read_result(30)
			r.ok, r.kind, r.stage = false, "invalid", "put"
			s.client.answer(s.client.open("set")[1], r)
			assert.equal(0, #s.sent)
			assert.equal("Volume not set (invalid)", last(s.actions))
		end)

		it("holds START_VOL_UP until STOP_VOL_UP, then reads the level", function()
			local s = setup()
			assert.equal("hold", s.px:received("START_VOL_UP", { OutputBindingID = 4000 }))
			assert.same({ "VOL_UP" }, pressed(s))
			s.client.answer(s.client.open("keys")[1], { ok = true })
			assert.same({ "VOL_UP" }, pressed(s), "the next step once the first answered")
			assert.equal("release", s.px:received("STOP_VOL_UP", {}))
			s.client.answer(s.client.open("keys")[1], { ok = true })
			assert.equal(0, #s.client.open("keys"))
			s.client.answer(s.client.open("request")[1], read_result(27))
			assert.same({ LEVEL = 27, OUTPUT = 4000 }, last(s.sent).params)
		end)

		it("ramps on SET_VOL_UP and logs a stop with no ramp running", function()
			local s = setup()
			assert.equal("hold", s.px:received("SET_VOL_UP", {}))
			assert.same({ "VOL_UP" }, pressed(s))
			assert.equal("release", s.px:received("STOP_VOL_DOWN", {}), "any volume stop ends the ramp")
			assert.equal("logged", s.px:received("STOP_VOL_DOWN", {}))
		end)

		it("says so when a volume hold reaches its cap", function()
			local s = setup()
			s.px:received("START_VOL_DOWN", {})
			for _ = 1, 60 do
				local open = s.client.open("keys")
				if #open == 0 then
					break
				end
				s.client.answer(open[1], { ok = true })
			end
			assert.equal("Volume hold stopped at its limit", last(s.actions))
			assert.equal(1, #s.client.open("request"))
		end)
	end)

	describe("mute", function()
		it("mutes by PUT /audio/volume/mute and answers from the read-back", function()
			local s = setup()
			assert.equal("mute", s.px:received("MUTE_ON", { OutputBindingID = 4000 }))
			local call = s.client.open("set")[1]
			assert.equal("mute", call.opts.key)
			assert.same(proto.mute(), call.read)
			local desc = call.builder(nil)
			assert.equal("PUT", desc.method)
			assert.equal("/audio/volume/mute", desc.path)
			assert.equal('{"MUTE":true}', desc.json)
			assert.is_true(desc.auth)
			assert.is_true(call.opts.expect("On", read_result("On")))
			assert.is_false(call.opts.expect("Off", read_result("Off")))
			s.client.answer(call, confirmed("On"))
			assert.same({ { binding = 5001, name = "MUTE_CHANGED", params = { MUTE = "True", OUTPUT = 4000 } } }, s.sent)
			assert.same({ "mute", true }, last(s.readbacks))
		end)

		it("falls back to the discrete keys when the TV has no flat mute, and stays with them", function()
			local s = setup()
			s.px:received("MUTE_OFF", {})
			s.client.answer(s.client.open("set")[1], { ok = false, kind = "not_found", stage = "put", code = 404 })
			local call = s.client.open("set")[1]
			assert.same(proto.key_command("MUTE_OFF"), call.builder(nil))
			assert.is_true(call.opts.absolute, "one correction if the key toggled")
			assert.equal(300, call.opts.settle_ms)
			s.client.answer(call, confirmed("Off"))
			assert.same({ MUTE = "False", OUTPUT = 4000 }, last(s.sent).params)
			s.px:received("MUTE_ON", {})
			assert.same(proto.key_command("MUTE_ON"), s.client.open("set")[1].builder(nil))
		end)

		it("does not trust a flat mute that answered SUCCESS and changed nothing", function()
			local s = setup()
			s.px:received("MUTE_ON", {})
			local r = read_result("Off")
			r.ok, r.kind, r.stage, r.put = false, "unconfirmed", "verify", { ok = true, kind = "ok" }
			s.client.answer(s.client.open("set")[1], r)
			assert.equal(0, #s.sent, "the keys answer, not this")
			assert.same(proto.key_command("MUTE_ON"), s.client.open("set")[1].builder(nil))
		end)

		it("toggles by reading the mute and writing the opposite", function()
			local s = setup()
			assert.equal("mute", s.px:received("MUTE_TOGGLE", {}))
			local read = s.client.open("request")[1]
			assert.same(proto.mute(), read.desc)
			s.client.answer(read, read_result("On"))
			assert.equal('{"MUTE":false}', s.client.open("set")[1].builder(nil).json)
		end)

		it("uses the toggle key only when the mute cannot be read, then reads it", function()
			local s = setup()
			s.px:received("MUTE_TOGGLE", {})
			s.client.answer(s.client.open("request")[1], { ok = false, kind = "timeout" })
			assert.same({ "MUTE_TOGGLE" }, pressed(s))
			s.client.answer(s.client.open("keys")[1], { ok = true })
			s.client.answer(s.client.open("request")[1], read_result("On"))
			assert.same({ MUTE = "True", OUTPUT = 4000 }, last(s.sent).params)
		end)

		it("refuses mute while the TV is off or silent", function()
			local s = setup({ power = false })
			assert.equal("refused", s.px:received("MUTE_ON", {}))
			assert.equal("Not sent: the TV is off", last(s.actions))
			s.poller.st.power, s.poller.st.reachable = nil, false
			assert.equal("refused", s.px:received("MUTE_TOGGLE", {}))
			assert.equal("Not sent: the TV is not answering", last(s.actions))
			assert.equal(0, #s.client.calls)
		end)
	end)

	describe("while the TV is starting", function()
		it("keeps the newest level and mute and writes them once the TV reports on", function()
			local s = setup({ power = false })
			s.px:notify_from_poll("power", false, nil)
			s.px:received("ON", {})
			assert.equal("volume", s.px:received("SET_VOLUME_LEVEL", { LEVEL = 20 }))
			assert.equal("volume", s.px:received("SET_VOLUME_LEVEL", { LEVEL = 25 }))
			assert.equal("mute", s.px:received("MUTE_OFF", {}))
			assert.equal(0, #s.client.calls)
			assert.equal("refused", s.px:received("PULSE_VOL_UP", {}))
			assert.equal("Not sent: the TV is starting", last(s.actions))
			assert.equal("refused", s.px:received("UP", {}))
			assert.equal("refused", s.px:received("MUTE_TOGGLE", {}))
			s.sent = {}
			s.poller.st.power = true
			s.px:notify_from_poll("power", true, false)
			assert.same({ "ON" }, names(s.sent))
			local sets = s.client.open("set")
			assert.equal(2, #sets)
			assert.same(proto.set_volume(25, 1), sets[1].builder(1))
			assert.equal('{"MUTE":false}', sets[2].builder(nil).json)
			assert.same({}, s.events)
		end)

		it("counts a power-on vz.power runs by itself as starting", function()
			local s = setup({ power = false })
			s.power.state = function() return { on = false, phase = "booting" } end
			assert.equal("volume", s.px:received("SET_VOLUME_LEVEL", { LEVEL = 18 }))
			assert.equal(0, #s.client.calls)
			s.power.state = function() return { on = false, phase = "idle" } end
			assert.equal("refused", s.px:received("SET_VOLUME_LEVEL", { LEVEL = 18 }))
			assert.equal("Not sent: the TV is off", last(s.actions))
		end)

		it("drops what it kept when the TV takes longer than a minute, or at OFF", function()
			local s = setup({ power = false })
			s.px:received("ON", {})
			s.px:received("SET_VOLUME_LEVEL", { LEVEL = 20 })
			s.clock.advance(61000)
			s.px:notify_from_poll("power", true, false)
			assert.equal(0, #s.client.calls)
			local t = setup({ power = false })
			t.px:received("ON", {})
			t.px:received("MUTE_ON", {})
			t.px:received("OFF", {})
			t.px:notify_from_poll("power", true, false)
			assert.equal(0, #t.client.calls)
		end)
	end)

	describe("keys", function()
		it("maps each pulse to its key", function()
			local cases = {
				UP = "UP", DOWN = "DOWN", LEFT = "LEFT", RIGHT = "RIGHT", ENTER = "OK", MENU = "MENU",
				SETTINGS = "MENU", BACK = "BACK", CANCEL = "BACK", INFO = "INFO", EXIT = "EXIT", HOME = "HOME",
				PLAY = "PLAY", PAUSE = "PAUSE", STOP = "STOP", SCAN_FWD = "FF", SCAN_REV = "REW",
				SKIP_FWD = "NEXT", SKIP_REV = "PREV", PULSE_CH_UP = "CH_UP", PULSE_CH_DOWN = "CH_DOWN",
				RECALL = "CH_PREV", PULSE_ASPECT_RATIO = "PIC_SIZE", CLOSED_CAPTION = "CC", CLOSED_CAPTIONED = "CC",
				NUMBER_0 = "DIGIT_0", NUMBER_7 = "DIGIT_7",
			}
			for name, key in pairs(cases) do
				local s = setup()
				assert.equal("key", s.px:received(name, {}), name)
				assert.same({ key }, pressed(s), name)
			end
		end)

		it("sends the number keys as ASCII digits and the pad's symbols as characters", function()
			local s = setup()
			s.px:received("NUMBER_5", {})
			local entry = keys.lookup(s.client.open("keys")[1].list[1])
			assert.same({ 0, 53 }, { entry.codeset, entry.code })
			for name, code in pairs({ STAR = 42, POUND = 35, DASH = 45, HYPHEN = 45 }) do
				local t = setup()
				assert.equal("key", t.px:received(name, {}))
				assert.same({ code }, pressed(t), name)
			end
		end)

		it("takes a command name in any case", function()
			local s = setup()
			assert.equal("key", s.px:received("up", {}))
			assert.same({ "UP" }, pressed(s))
		end)

		it("refuses keys while the TV is off, silent or starting", function()
			local s = setup({ power = false })
			assert.equal("refused", s.px:received("MENU", {}))
			assert.equal("Not sent: the TV is off", last(s.actions))
			s.poller.st.power, s.poller.st.reachable = nil, false
			assert.equal("refused", s.px:received("START_UP", {}))
			assert.equal("Not sent: the TV is not answering", last(s.actions))
			assert.equal(0, #s.client.calls)
		end)

		it("lets at most three presses wait and drops the rest", function()
			local s = setup()
			for _ = 1, 3 do
				assert.equal("key", s.px:received("DOWN", {}))
			end
			assert.equal("dropped", s.px:received("DOWN", {}))
			assert.equal(3, #s.client.calls)
			s.client.answer(s.client.open("keys")[1], { ok = true })
			assert.equal("key", s.px:received("DOWN", {}))
		end)

		it("traces a key the TV did not take", function()
			local s = setup()
			s.px:received("INFO", {})
			s.client.answer(s.client.open("keys")[1], { ok = false, kind = "timeout" })
			assert.equal("Key INFO not taken (timeout)", last(s.actions))
		end)

		it("repeats a held d-pad key every 400 ms until its STOP_", function()
			local s = setup()
			assert.equal("hold", s.px:received("START_DOWN", {}))
			s.client.answer(s.client.open("keys")[1], { ok = true })
			s.clock.advance(400)
			s.client.answer(s.client.open("keys")[1], { ok = true })
			assert.equal("release", s.px:received("STOP_DOWN", {}))
			s.clock.advance(2000)
			assert.equal(2, #s.client.calls)
		end)

		it("presses the other START_ keys once and logs their STOP_", function()
			for start, key in pairs({ START_ENTER = "OK", START_MENU = "MENU", START_CH_UP = "CH_UP",
				START_SCAN_FWD = "FF" }) do
				local s = setup()
				assert.equal("key", s.px:received(start, {}))
				assert.same({ key }, pressed(s))
				assert.equal("logged", s.px:received((start:gsub("^START_", "STOP_")), {}))
				s.clock.advance(2000)
				assert.equal(1, #s.client.calls, start)
			end
		end)

		it("never names a forbidden key, and every key it names exists", function()
			local named = {}
			for _, t in ipairs({ tvproxy_mod.PRESS, tvproxy_mod.HELD_NAV, tvproxy_mod.START_ONCE, tvproxy_mod.VOLUME_HOLD }) do
				for _, key in pairs(t) do
					named[#named + 1] = key
				end
			end
			named[#named + 1] = "MUTE_ON"
			named[#named + 1] = "MUTE_OFF"
			named[#named + 1] = "MUTE_TOGGLE"
			for _, key in ipairs(named) do
				local entry = keys.lookup(key)
				assert.is_not_nil(entry, key)
				assert.is_false(keys.is_forbidden(entry.codeset, entry.code), key)
				assert.is_not.equal(11, entry.codeset, key .. ": power goes only through vz.power")
			end
			for _, ch in pairs(tvproxy_mod.CHARS) do
				assert.is_not_nil(keys.char(ch))
			end
		end)
	end)

	describe("refused and unknown commands", function()
		it("refuses keys the TV lacks, naming them", function()
			local s = setup()
			assert.equal("key", setup().px:received("GUIDE", {})) -- Guide opens SmartCast Home (#24)
			assert.equal("refused", s.px:received("START_PAGE_DOWN", {}))
			assert.equal("Not sent: the TV has no PAGE DOWN key", last(s.actions))
			assert.equal("logged", s.px:received("STOP_PAGE_DOWN", {}))
			for _, name in ipairs({ "PIP", "PVR", "RECORD", "PROGRAM_A", "PROGRAM_D", "PAGE_UP" }) do
				assert.equal("refused", s.px:received(name, {}), name)
			end
			assert.equal(0, #s.client.calls)
		end)

		it("refuses tone in every form: programming commands only (D19)", function()
			local s = setup()
			for _, name in ipairs({ "SET_BASS_LEVEL", "SET_TREBLE_LEVEL", "SET_BALANCE", "SET_BALANCE_UP",
				"PULSE_BASS_UP", "PULSE_TREBLE_DOWN", "PULSE_BALANCE_UP", "START_BASS_DOWN", "START_TREBLE_UP",
				"START_BALANCE_DOWN", "LOUDNESS_ON", "LOUDNESS_OFF", "LOUDNESS_TOGGLE", "SET_LOUDNESS" }) do
				s.actions = {}
				assert.equal("refused", s.px:received(name, { LEVEL = 3 }), name)
				assert.equal("Not sent: tone is a programming command", last(s.actions), name)
			end
			assert.equal("logged", s.px:received("STOP_BASS_DOWN", {}))
			assert.equal(0, #s.client.calls)
		end)

		it("refuses the tuner's commands", function()
			local s = setup()
			for _, name in ipairs({ "SET_CHANNEL", "TUNE_UP", "TUNE_DOWN", "PRESET_UP", "PRESET_DOWN", "SET_PRESET",
				"SEARCH_UP", "SEARCH_DOWN", "START_SEARCH_UP" }) do
				assert.equal("refused", s.px:received(name, { CHANNEL = 5 }), name)
				assert.equal("Not sent: the TV has no tuner", last(s.actions))
			end
			assert.equal("logged", s.px:received("STOP_SEARCH_UP", {}))
		end)

		it("logs an unknown name at debug level only", function()
			local s = setup()
			assert.equal("unknown", s.px:received("FROBNICATE", { X = 1 }))
			assert.equal("unknown", s.px:received("START_FROBNICATE", {}))
			assert.equal(0, #s.actions)
			assert.equal(0, #s.client.calls)
			assert.equal("logged", s.px:received(nil, {}))
			assert.equal("logged", s.px:received("", {}))
		end)
	end)

	describe("PASSTHROUGH", function()
		it("unwraps the inner command once", function()
			local s = setup()
			assert.equal("key", s.px:received("PASSTHROUGH", { PASSTHROUGH_COMMAND = "UP" }))
			assert.same({ "UP" }, pressed(s))
			assert.equal("input", s.px:received("PASSTHROUGH", { passthrough_command = "SET_INPUT", INPUT = 1001 }))
			assert.same(proto.set_input("hdmi2", 1), s.client.open("set")[1].builder(1))
		end)

		it("ignores a nested PASSTHROUGH and one without an inner command", function()
			local s = setup()
			assert.equal("logged", s.px:received("PASSTHROUGH", { PASSTHROUGH_COMMAND = "PASSTHROUGH" }))
			assert.equal("logged", s.px:received("PASSTHROUGH", {}))
			assert.equal(0, #s.client.calls)
		end)
	end)

	describe("notifications from the poll", function()
		it("tells the proxy the power the TV reports, firing the outside events for changes nobody asked for", function()
			local s = setup()
			assert.is_true(s.px:notify_from_poll("power", true, nil))
			assert.same({}, s.events, "the first report after a start is never outside")
			assert.is_true(s.px:notify_from_poll("power", false, true))
			assert.is_true(s.px:notify_from_poll("power", true, false))
			assert.same({ "ON", "OFF", "ON" }, names(s.sent))
			assert.same({}, s.sent[1].params)
			assert.same({ "Turned Off Outside Control4", "Turned On Outside Control4" }, s.events)
		end)

		it("fires no outside event for a power change Control4 asked for", function()
			local s = setup({ power = false })
			s.px:notify_from_poll("power", false, nil)
			s.px:received("ON", {})
			s.px:notify_from_poll("power", true, false)
			s.px:received("OFF", {})
			s.px:notify_from_poll("power", false, true)
			assert.same({ "OFF", "ON", "OFF" }, names(s.sent))
			assert.same({}, s.events)
		end)

		it("sends a change once when two paths report it, and answers a confirming read-back again", function()
			local s = setup()
			s.px:notify_from_poll("power", true, nil)
			assert.is_false(s.px:notify_from_poll("power", true, nil))
			assert.equal(1, #s.sent)
			assert.is_true(s.px:answer("power", true))
			assert.same({ "ON", "ON" }, names(s.sent))
		end)

		it("sends a power change vz.power calls outside even when the proxy was told the same", function()
			local s = setup()
			s.px:notify_from_poll("power", true, nil)
			s.px:notify_from_poll("power", nil, true)
			assert.is_true(s.px:notify_from_poll("power", true, nil, true))
			assert.same({ "ON", "ON" }, names(s.sent))
			assert.same({ "Turned On Outside Control4" }, s.events)
		end)

		it("never sends OFF for an unknown power", function()
			local s = setup()
			s.px:notify_from_poll("power", true, nil)
			assert.is_false(s.px:notify_from_poll("power", nil, true))
			assert.is_false(s.px:notify_from_poll("power", true, nil), "back after a silence: no second ON")
			assert.same({ "ON" }, names(s.sent))
			assert.same({}, s.events)
		end)

		it("takes an explicit outside verdict over its own", function()
			local s = setup()
			s.px:notify_from_poll("power", false, nil)
			s.px:notify_from_poll("power", true, false, false)
			assert.same({}, s.events)
			s.px:received("SET_INPUT", { INPUT = 1001 })
			s.px:notify_from_poll("input", "hdmi1", nil)
			s.px:notify_from_poll("input", "hdmi2", "hdmi1", true)
			assert.same({ "Input Changed Outside Control4" }, s.events)
		end)

		it("reports outside input changes, with no INPUT_CHANGED for inputs that have no binding", function()
			local s = setup()
			s.px:notify_from_poll("power", true, nil)
			s.px:notify_from_poll("input", "hdmi1", nil)
			s.px:notify_from_poll("input", "hdmi4", "hdmi1")
			s.px:notify_from_poll("input", "cast", "hdmi4")
			s.px:notify_from_poll("input", "hdmi1", "cast")
			assert.same({ "ON", "INPUT_CHANGED", "INPUT_CHANGED", "INPUT_CHANGED" }, names(s.sent))
			assert.same({ INPUT = 1000 }, s.sent[2].params)
			assert.same({ INPUT = 1003 }, s.sent[3].params)
			assert.same({ INPUT = 1000 }, s.sent[4].params)
			assert.same({ "Input Changed Outside Control4", "Input Changed Outside Control4",
				"Input Changed Outside Control4" }, s.events)
		end)

		it("holds an INPUT_CHANGED while the proxy was last told OFF, and sends it right after the ON", function()
			local s = setup()
			s.px:notify_from_poll("power", false, nil)
			assert.is_false(s.px:notify_from_poll("input", "hdmi3", "hdmi1"))
			assert.same({ "OFF" }, names(s.sent))
			s.px:notify_from_poll("power", true, false)
			assert.same({ "OFF", "ON", "INPUT_CHANGED" }, names(s.sent))
			assert.same({ INPUT = 1002 }, s.sent[3].params)
		end)

		-- tvsim I3 (#54): a held ON cancelled by the TV going off dropped the
		-- held input, and the poll, which notes only a change, never told it
		it("keeps a held INPUT_CHANGED through an OFF for the next ON", function()
			local s = setup()
			s.px:notify_from_poll("power", false, nil)
			s.px:notify_from_poll("input", "hdmi3", "hdmi1")
			s.px:answer("power", false)
			s.px:notify_from_poll("power", true, false)
			assert.same({ "OFF", "OFF", "ON", "INPUT_CHANGED" }, names(s.sent))
			assert.same({ INPUT = 1002 }, s.sent[4].params)
		end)

		-- tvsim I2 trial 2442 (seed 1, #41): Power On Delay held the first ON's
		-- proxy ON, and with it the answer to that ON's SET_INPUT; a second
		-- room's ON and SET_INPUT came before the hold ran out, which then
		-- released the ON inside the second ON's power window.
		it("drops a held INPUT_CHANGED that a newer SET_INPUT for another input overtook (#41)", function()
			local s = setup({ power = false })
			s.power.held = true
			s.px:notify_from_poll("input", "hdmi2", nil)
			s.px:notify_from_poll("power", false, nil)
			s.px:received("ON", {})
			s.px:received("SET_INPUT", { INPUT = 1000 })
			s.clock.advance(5500) -- the TV is on and settled: power switches, its ON still held (Power On Delay)
			s.poller.st.power = true
			s.power.holding = nil
			s.px:switch_input(1000, "power-on")
			s.clock.advance(2050)
			s.client.answer(s.client.open("set")[1], confirmed("HDMI-1"))
			s.px:notify_from_poll("input", "hdmi1", "hdmi2")
			s.clock.advance(5400)
			s.sent = {}
			s.px:received("ON", {}) -- a second room selects the TV on HDMI 3
			s.px:received("SET_INPUT", { INPUT = 1002 })
			s.px:answer("power", true) -- the first ON's hold runs out
			assert.same({ "ON" }, names(s.sent), "no INPUT_CHANGED for HDMI 1: the switch to HDMI 3 under way answers")
			s.sent = {}
			s.px:switch_input(1002, "power-on")
			s.client.answer(s.client.open("set")[1], confirmed("HDMI-3"))
			assert.same({ { binding = 5001, name = "INPUT_CHANGED", params = { INPUT = 1002 } } }, s.sent)
		end)

		-- tvsim I3 (#54): a SET_INPUT that power dropped (the startup guard,
		-- a failed or replaced ON) overtakes nothing: the held note is the
		-- TV's input
		it("keeps a held INPUT_CHANGED when power dropped the SET_INPUT that came after it (#54)", function()
			local s = setup({ power = false })
			s.power.held = true
			s.px:notify_from_poll("power", false, nil)
			s.px:notify_from_poll("input", "hdmi2", nil) -- held until the ON
			s.px:received("SET_INPUT", { INPUT = 1003 })
			s.power.holding = nil -- power drops it (ON ignored: Director just started)
			s.clock.advance(50000)
			s.sent = {}
			s.px:notify_from_poll("power", true, false) -- the TV turned on by its remote
			assert.same({ "ON", "INPUT_CHANGED" }, names(s.sent))
			assert.same({ INPUT = 1001 }, s.sent[2].params)
		end)

		it("still sends a held INPUT_CHANGED at the ON when no newer SET_INPUT asked for another input (#41)",
			function()
				local s = setup({ power = false })
				s.power.held = true
				s.px:notify_from_poll("input", "hdmi2", nil)
				s.px:notify_from_poll("power", false, nil)
				s.px:received("ON", {})
				s.px:received("SET_INPUT", { INPUT = 1000 })
				s.clock.advance(5500)
				s.poller.st.power = true
				s.px:switch_input(1000, "power-on")
				s.clock.advance(2050)
				s.client.answer(s.client.open("set")[1], confirmed("HDMI-1"))
				s.clock.advance(5400)
				s.sent = {}
				s.px:received("ON", {}) -- a lone ON: nothing else will tell the input
				s.px:answer("power", true)
				assert.same({ "ON", "INPUT_CHANGED" }, names(s.sent))
				assert.same({ INPUT = 1000 }, s.sent[2].params)
			end)

		it("tells volume and mute changes once each, with the template's names", function()
			local s = setup()
			s.px:notify_from_poll("volume", 40, nil)
			s.px:notify_from_poll("volume", 40, 39)
			s.px:notify_from_poll("mute", true, false)
			s.px:notify_from_poll("mute", false, true)
			assert.same({
				{ binding = 5001, name = "VOLUME_LEVEL_CHANGED", params = { LEVEL = 40, OUTPUT = 4000 } },
				{ binding = 5001, name = "MUTE_CHANGED", params = { MUTE = "True", OUTPUT = 4000 } },
				{ binding = 5001, name = "MUTE_CHANGED", params = { MUTE = "False", OUTPUT = 4000 } },
			}, s.sent)
		end)

		it("ignores fields that have no notification", function()
			local s = setup()
			assert.is_false(s.px:notify_from_poll("app", { name_space = 2 }, nil))
			assert.is_false(s.px:notify_from_poll("reachable", false, true))
			assert.is_false(s.px:notify_from_poll("volume", "loud", 3))
			assert.equal(0, #s.sent)
		end)

		it("ends running holds when the TV is reported off", function()
			local s = setup()
			s.px:notify_from_poll("power", true, nil)
			s.px:received("START_UP", {})
			s.px:notify_from_poll("power", false, true)
			s.client.answer(s.client.open("keys")[1], { ok = true })
			s.clock.advance(2000)
			assert.equal(1, #s.client.calls)
		end)

		it("reports what it told", function()
			local s = setup()
			s.px:notify_from_poll("power", true, nil)
			s.px:notify_from_poll("input", "hdmi2", nil)
			s.px:notify_from_poll("volume", 12, nil)
			assert.same({ power = true, input = "hdmi2", volume = 12 }, s.px:told())
		end)
	end)

	describe("lifecycle", function()
		it("routes every name of binding 5001 through register()", function()
			package.loaded["common.dispatch"] = nil
			local dispatch = require("common.dispatch")
			local s = setup()
			s.px:register(dispatch)
			assert.equal("key", dispatch.received_from_proxy(5001, "UP", {}))
			assert.equal("unknown", dispatch.received_from_proxy(5001, "SOMETHING_NEW", {}))
			package.loaded["common.dispatch"] = nil
		end)

		it("does nothing after stop()", function()
			local s = setup()
			s.px:received("START_UP", {})
			s.px:stop()
			assert.is_nil(s.px:received("UP", {}))
			assert.is_false(s.px:notify_from_poll("power", true, nil))
			s.client.answer(s.client.open("keys")[1], { ok = true })
			s.clock.advance(2000)
			assert.equal(1, #s.client.calls)
			assert.equal(0, #s.sent)
		end)

		it("keeps going when a collaborator raises", function()
			local s = setup()
			s.power.on = function() error("boom") end
			assert.equal("power", s.px:received("ON", {}))
			local t = tvproxy_mod.new({ client = s.client, log = quiet, now_ms = s.clock.now_ms, timer = s.clock.timer,
				send_to_proxy = function() error("no proxy") end })
			assert.is_false(t:notify_from_poll("power", true, nil))
		end)

		it("keeps its Last Action texts within 40 characters", function()
			local s = setup()
			s.px:received("START_SOME_EXTREMELY_LONG_COMMAND_NAME", {})
			s.px:received("PROGRAM_A", {})
			s.px:switch_input("HDMI 1")
			s.client.answer(s.client.open("set")[1], confirmed("HDMI-1"))
			for _, text in ipairs(s.actions) do
				assert.is_true(#text <= 40, text)
			end
			assert.equal("Input HDMI 1 (Apple TV)", last(s.actions))
		end)
	end)
end)

-- The real vz.client over fake_c4 -------------------------------------------------

describe("vz.tvproxy with the real vz.client", function()
	local fake = require("helpers.fake_c4")
	local json = require("dkjson")
	local client_mod = require("vz.client")
	local P = proto.PATHS
	local TOKEN = "Zx-TEST-TOKEN-NOT-REAL"

	local function envelope(result, items)
		return json.encode({ STATUS = { RESULT = result, DETAIL = result }, ITEMS = items, URI = "/test" })
	end

	local function setup_real()
		local c4 = fake.install_c4()
		local s = { c4 = c4, tv = { input = "HDMI-1", volume = 20, mute = "Off", flat_mute = true, hashval = 100 },
			sent = {}, log = {} }
		local ctx = {
			host = function() return "10.0.2.160" end,
			port = function() return 7345 end,
			token = function() return TOKEN end,
			url_factory = function() return c4:url() end,
			timer = { set_timer = function(ms, fn) return c4:SetTimer(ms, fn) end },
			now_ms = function() return c4.now_ms end,
			log = quiet,
			proto = proto,
		}
		s.client = client_mod.new(ctx)
		local power = new_power()
		s.px = tvproxy_mod.new({
			client = s.client,
			poller = new_poller({ power = true, reachable = true, inputs = default_inputs() }),
			power = power,
			send_to_proxy = function(binding, name, params)
				table.insert(s.sent, { binding = binding, name = name, params = params })
			end,
			timer = ctx.timer,
			now_ms = ctx.now_ms,
			log = quiet,
		})
		return s
	end

	-- Answers the open transfers like a small TV, one at a time, until none
	-- is open; each request is logged as "METHOD path".
	local function serve(s)
		for _ = 1, 50 do
			local open = s.c4.open_transfers()
			if #open == 0 then
				return
			end
			assert.equal(1, #open, "one request in flight")
			local t = open[1]
			local path = t.url:match("^https://[^/]+(/.*)$")
			table.insert(s.log, t.method .. " " .. path)
			local tv = s.tv
			local body = t.data and t.data ~= "" and json.decode(t.data) or nil
			if t.method == "GET" and path == P.CURRENT_INPUT then
				t:respond(200, envelope("SUCCESS", { { CNAME = "current_input", VALUE = tv.input, HASHVAL = tv.hashval } }))
			elseif t.method == "PUT" and path == P.CURRENT_INPUT then
				local fixed = { hdmi1 = "HDMI-1", hdmi2 = "HDMI-2", hdmi3 = "HDMI-3" }
				tv.input = fixed[body.VALUE] or tv.input
				tv.hashval = tv.hashval + 1
				t:respond(200, envelope("SUCCESS"))
			elseif t.method == "GET" and path == P.VOLUME then
				t:respond(200, envelope("SUCCESS", { { CNAME = "volume", VALUE = tv.volume, HASHVAL = 202 } }))
			elseif t.method == "PUT" and path == P.VOLUME then
				tv.volume = body.VALUE
				t:respond(200, envelope("SUCCESS"))
			elseif t.method == "GET" and path == P.MUTE then
				t:respond(200, envelope("SUCCESS", { { CNAME = "mute", VALUE = tv.mute, HASHVAL = 303 } }))
			elseif t.method == "PUT" and path == "/audio/volume/mute" and tv.flat_mute then
				tv.mute = body.MUTE and "On" or "Off"
				t:respond(200, envelope("SUCCESS"))
			elseif t.method == "PUT" and path == P.KEY_COMMAND then
				local k = body.KEYLIST[1]
				if k.CODESET == 5 and k.CODE == 3 then
					tv.mute = "On"
				elseif k.CODESET == 5 and k.CODE == 2 then
					tv.mute = "Off"
				end
				t:respond(200, envelope("SUCCESS"))
			else
				t:respond(404, "<html><body>Not Found</body></html>")
			end
		end
		error("serve: too many requests")
	end

	local function run(s, ms)
		serve(s)
		for _ = 1, 20 do
			s.c4.advance(ms or 100)
			serve(s)
		end
	end

	it("switches the input with a fresh HASHVAL, waits, reads it back and answers", function()
		local s = setup_real()
		s.px:received("SET_INPUT", { INPUT = 1001 })
		run(s, 500)
		assert.same({ "GET " .. P.CURRENT_INPUT, "PUT " .. P.CURRENT_INPUT, "GET " .. P.CURRENT_INPUT }, s.log)
		assert.same({ { binding = 5001, name = "INPUT_CHANGED", params = { INPUT = 1001 } } }, s.sent)
	end)

	it("mutes through the flat route and answers from the menu read", function()
		local s = setup_real()
		s.px:received("MUTE_ON", {})
		run(s)
		assert.same({ "GET " .. P.MUTE, "PUT /audio/volume/mute", "GET " .. P.MUTE }, s.log)
		assert.same({ MUTE = "True", OUTPUT = 4000 }, s.sent[1].params)
	end)

	it("falls back to the mute key when the route answers 404", function()
		local s = setup_real()
		s.tv.flat_mute = false
		s.px:received("MUTE_ON", {})
		run(s)
		assert.same({ "GET " .. P.MUTE, "PUT /audio/volume/mute", "GET " .. P.MUTE, "PUT " .. P.KEY_COMMAND,
			"GET " .. P.MUTE }, s.log)
		assert.same({ { binding = 5001, name = "MUTE_CHANGED", params = { MUTE = "True", OUTPUT = 4000 } } }, s.sent)
	end)

	it("writes only the newest of several slider levels", function()
		local s = setup_real()
		s.px:received("SET_VOLUME_LEVEL", { LEVEL = 30 })
		s.px:received("SET_VOLUME_LEVEL", { LEVEL = 31 })
		s.px:received("SET_VOLUME_LEVEL", { LEVEL = 32 })
		run(s)
		local puts = 0
		for _, line in ipairs(s.log) do
			if line == "PUT " .. P.VOLUME then
				puts = puts + 1
			end
		end
		assert.equal(32, s.tv.volume)
		assert.equal(1, puts, "the level in flight saw a newer one waiting, and the waiting one was replaced")
		assert.same({ { binding = 5001, name = "VOLUME_LEVEL_CHANGED", params = { LEVEL = 32, OUTPUT = 4000 } } },
			s.sent)
	end)
	describe("the proxy's own variables (#23)", function()
		local function with_vars(vars)
			return function(id) return vars[id] end
		end

		it("nudges the level and the mute when the proxy still holds 0 after the first notes", function()
			local vars = { [1002] = "0", [1008] = "1" }
			local s = setup({ proxy_var = with_vars(vars) })
			s.px:notify_from_poll("volume", 12, nil)
			s.px:notify_from_poll("mute", false, nil)
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS)
			assert.same({ "VOLUME_LEVEL_CHANGED", "VOLUME_LEVEL_CHANGED", "MUTE_CHANGED", "MUTE_CHANGED" }, names(s.sent))
			assert.same({ LEVEL = 11, OUTPUT = 4000 }, s.sent[1].params) -- a step off: the proxy drops a repeat
			assert.same({ LEVEL = 12, OUTPUT = 4000 }, s.sent[2].params)
			assert.same({ MUTE = "True", OUTPUT = 4000 }, s.sent[3].params)
			assert.same({ MUTE = "False", OUTPUT = 4000 }, s.sent[4].params)
		end)

		it("tells the input again, none first, when the proxy still holds 0 (#24 build 40)", function()
			local vars = { [1002] = "12", [1008] = "0", [1003] = "0" }
			local s = setup({ proxy_var = with_vars(vars) })
			s.px:notify_from_poll("volume", 12, nil)
			s.px:notify_from_poll("input", "hdmi2", nil)
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS)
			assert.same({ "INPUT_CHANGED", "INPUT_CHANGED" }, names(s.sent))
			assert.same({ INPUT = 0 }, s.sent[1].params)
			assert.same({ INPUT = 1001 }, s.sent[2].params)
		end)

		it("sends nothing more when the proxy agrees, and checks only once per start", function()
			local vars = { [1002] = "12", [1008] = "0" }
			local s = setup({ proxy_var = with_vars(vars) })
			s.px:notify_from_poll("volume", 12, nil)
			s.px:notify_from_poll("mute", false, nil)
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS)
			assert.same({}, s.sent)
			vars[1002] = "0"
			s.px:notify_from_poll("volume", 13, 12)
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS * 2)
			assert.same({}, s.sent)
		end)

		it("checks nothing without a way to read the proxy, and cancels the check when stopped", function()
			local s = setup()
			s.px:notify_from_poll("volume", 12, nil)
			assert.equal(0, #s.clock.timers)
			local vars = { [1002] = "0" }
			local t = setup({ proxy_var = with_vars(vars) })
			t.px:notify_from_poll("volume", 12, nil)
			t.px:stop()
			t.sent = {}
			t.clock.advance(tvproxy_mod.SYNC_CHECK_MS)
			assert.same({}, t.sent)
		end)

		it("checks the mute and the input from their own first notes, after the level's check (#45)", function()
			local vars = { [1002] = "12", [1008] = "0", [1003] = "0" }
			local s = setup({ proxy_var = with_vars(vars) })
			s.px:notify_from_poll("volume", 12, nil)
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS) -- the level's check: the proxy agrees
			s.clock.advance(4000)
			s.px:notify_from_poll("mute", true, nil)
			s.clock.advance(1000)
			s.px:notify_from_poll("input", "hdmi2", nil)
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_LATE_MS - 1001)
			assert.same({}, s.sent, "a late field waits SYNC_LATE_MS")
			s.clock.advance(1)
			assert.same({ "MUTE_CHANGED", "MUTE_CHANGED" }, names(s.sent), "the mute, SYNC_LATE_MS after its note")
			assert.same({ MUTE = "False", OUTPUT = 4000 }, s.sent[1].params)
			assert.same({ MUTE = "True", OUTPUT = 4000 }, s.sent[2].params)
			s.clock.advance(1000)
			assert.same({ "MUTE_CHANGED", "MUTE_CHANGED", "INPUT_CHANGED", "INPUT_CHANGED" }, names(s.sent))
			assert.same({ INPUT = 0 }, s.sent[3].params)
			assert.same({ INPUT = 1001 }, s.sent[4].params)
			-- Each field once per load: later notes arm nothing again.
			vars[1002], vars[1008], vars[1003] = "0", "0", "0"
			s.px:notify_from_poll("volume", 13, 12)
			s.px:notify_from_poll("mute", false, true)
			s.px:notify_from_poll("input", "hdmi3", "hdmi2")
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS * 3)
			assert.same({}, s.sent)
		end)

		it("sends nothing for a late field the proxy already holds right (#45)", function()
			local vars = { [1002] = "12", [1008] = "1", [1003] = "1002" }
			local s = setup({ proxy_var = with_vars(vars) })
			s.px:notify_from_poll("volume", 12, nil)
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS + 4000)
			s.px:notify_from_poll("mute", true, nil)
			s.px:notify_from_poll("input", "hdmi3", nil)
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS * 3)
			assert.same({}, s.sent)
		end)

		it("cancels a late field's check when stopped (#45)", function()
			local vars = { [1002] = "12", [1008] = "0" }
			local s = setup({ proxy_var = with_vars(vars) })
			s.px:notify_from_poll("volume", 12, nil)
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS + 4000)
			s.px:notify_from_poll("mute", true, nil)
			s.px:stop()
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS * 3)
			assert.same({}, s.sent)
		end)

		-- The proxy as measured on 2026-12-06: it drops a note equal to the value
		-- it last took, and an in-place update re-adds its variables at 0 while
		-- it keeps those values (#23). taken: its values before the update.
		local function updated_proxy(taken)
			local p = { taken = taken, var = { volume = 0, mute = false, input = 0 } }
			function p.on_send(name, params)
				local field, value
				if name == "VOLUME_LEVEL_CHANGED" then
					field, value = "volume", tonumber(params.LEVEL)
				elseif name == "MUTE_CHANGED" then
					field, value = "mute", params.MUTE == "True"
				elseif name == "INPUT_CHANGED" then
					field, value = "input", tonumber(params.INPUT)
				end
				if field and p.taken[field] ~= value then
					p.taken[field] = value
					p.var[field] = value
				end
			end
			function p.proxy_var(id)
				if id == 1002 then
					return tostring(p.var.volume)
				elseif id == 1008 then
					return p.var.mute and "1" or "0"
				elseif id == 1003 then
					return tostring(p.var.input)
				end
			end
			return p
		end

		it("bug I3: an update with the TV off, then a room ON with Input Switch Delay 10 s, muted on hdmi2 (#45)",
			function()
				local proxy = updated_proxy({ volume = 25, mute = true, input = 1001 })
				local s = setup({ power = false, proxy_var = proxy.proxy_var, on_send = proxy.on_send })
				s.power.held = true -- vz.power keeps the SET_INPUT for after the power-on
				local function at(ms)
					s.clock.advance(ms - s.clock.now)
				end
				at(1080)
				s.px:notify_from_poll("power", false, nil)
				at(20000)
				s.px:received("ON", {})
				at(20030)
				s.px:received("SET_INPUT", { INPUT = 1001 })
				at(23120)
				s.px:notify_from_poll("power", true, false, false)
				at(23320)
				s.px:notify_from_poll("volume", 25, nil) -- dropped; the level's check mends it at 28.32 s
				-- Input Switch Delay 10 s: the input and the mute are read only after it.
				at(33160)
				s.px:notify_from_poll("input", "hdmi2", nil) -- dropped by the proxy (1001 taken)
				at(34000)
				s.px:notify_from_poll("mute", true, nil) -- dropped by the proxy (true taken)
				at(38120) -- 15 s after the TV is on (docs/tvsim-model.md, I3)
				assert.same({ volume = 25, mute = true, input = 1001 }, proxy.var)
				at(80000)
				assert.same({ volume = 25, mute = true, input = 1001 }, proxy.var)
				assert.same({ volume = 25, mute = true, input = 1001 }, proxy.taken)
			end)

		it("waits the full SYNC_CHECK_MS for a field told while the load's first check is still pending", function()
			local vars = { [1002] = "12", [1008] = "0" }
			local s = setup({ proxy_var = with_vars(vars) })
			s.px:notify_from_poll("volume", 12, nil)
			s.clock.advance(4000)
			s.px:notify_from_poll("mute", true, nil)
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS - 1)
			assert.same({}, s.sent)
			s.clock.advance(1)
			assert.same({ "MUTE_CHANGED", "MUTE_CHANGED" }, names(s.sent))
		end)

		it("mends every field once after an update with the TV on, all told at once", function()
			local proxy = updated_proxy({ volume = 25, mute = true, input = 1001 })
			local s = setup({ proxy_var = proxy.proxy_var, on_send = proxy.on_send })
			s.px:notify_from_poll("power", true, nil)
			s.px:notify_from_poll("volume", 25, nil)
			s.px:notify_from_poll("mute", true, nil)
			s.px:notify_from_poll("input", "hdmi2", nil)
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS)
			assert.same({ "VOLUME_LEVEL_CHANGED", "VOLUME_LEVEL_CHANGED", "MUTE_CHANGED", "MUTE_CHANGED",
				"INPUT_CHANGED", "INPUT_CHANGED" }, names(s.sent))
			assert.same({ volume = 25, mute = true, input = 1001 }, proxy.var)
			s.sent = {}
			s.clock.advance(tvproxy_mod.SYNC_CHECK_MS * 4)
			assert.same({}, s.sent, "once per field per load")
		end)
	end)
	describe("the room's volume when it selects the TV (#29)", function()
		it("tells the level again on ON, a step off first, and the mute only when muted", function()
			local s = setup()
			s.px:notify_from_poll("volume", 12, nil)
			s.px:notify_from_poll("mute", false, nil)
			s.sent = {}
			s.px:received("ON", {})
			local levels = {}
			for _, n in ipairs(s.sent) do
				if n.name == "VOLUME_LEVEL_CHANGED" then levels[#levels + 1] = n.params.LEVEL end
				assert.are_not.equal("MUTE_CHANGED", n.name)
			end
			assert.same({ 11, 12 }, levels)
			local m = setup()
			m.px:notify_from_poll("mute", true, nil)
			m.sent = {}
			m.px:received("ON", {})
			local mutes = {}
			for _, n in ipairs(m.sent) do
				if n.name == "MUTE_CHANGED" then mutes[#mutes + 1] = n.params.MUTE end
			end
			assert.same({ "False", "True" }, mutes)
		end)

		it("tells nothing on ON before it knows a level", function()
			local s = setup()
			s.sent = {}
			s.px:received("ON", {})
			for _, n in ipairs(s.sent) do
				assert.are_not.equal("VOLUME_LEVEL_CHANGED", n.name)
			end
		end)
	end)
end)
