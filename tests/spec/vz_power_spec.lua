-- vz/power.lua: the power sequence (docs/v1-design.md D7, D12, D15, §6):
-- the power keys only after a power_mode read no older than 2 s, the
-- bounded Wake-on-LAN burst, the 20 s deadline and Power-On Failed, the
-- held SET_INPUT and its Input Switch Delay, the held proxy ON of Power On
-- Delay, the held OFF during a boot, the last command winning, Eco's OFF
-- confirmed by silence, the 30 s startup guard, the resume after an update,
-- and the events and notifications. A stub client and a simulated TV on a
-- manual clock; the real vz.proto builds and reads the descriptors
-- (placeholders only, contract §1.9).
local proto = require("vz.proto")
local power_mod = require("vz.power")

local WIRED = "00:00:5E:00:53:B1"
local WIFI = "00-00-5E-00-53-B2"
local T0 = 1765000000000 -- the clock's start, epoch milliseconds

local quiet = {}
for _, level in ipairs({ "debug", "info", "warn", "error" }) do
	quiet[level] = function() end
end

local function power_result(value)
	return { ok = true, kind = "ok", status = "SUCCESS", items = { { CNAME = "power_mode", VALUE = value } } }
end

-- The harness: h.tv is the TV (power 1 or 0, silent, how it takes keys and
-- Wake-on-LAN); h.queue is the client's one line, served in order, each
-- request answered at once at the current time unless h.manual is set.
local function sim(opts)
	opts = opts or {}
	local h = {
		now = T0, timers = {}, seq = 0, queue = {}, served = {}, reads = 0,
		keys = {}, wol = {}, notes = {}, events = {}, rows = {}, statuses = {}, actions = {}, vars = {},
		store = opts.store or {}, settled = {}, props = opts.props or {}, kicks = 0, changes = {},
		tv = { power = 1, silent = false, takes_keys = true, boot_ms = 0, off_ms = 0, eco = false },
		paired = true, macs = { WIRED, WIFI }, setting = nil, manual = false,
	}
	h.timer = {
		set_timer = function(ms, fn)
			h.seq = h.seq + 1
			local t = { at = h.now + ms, fn = fn, seq = h.seq }
			function t.Cancel(timer)
				timer.cancelled = true
			end
			h.timers[#h.timers + 1] = t
			return t
		end,
	}
	h.client = {
		request = function(_, desc, done)
			h.queue[#h.queue + 1] = { type = "read", desc = desc, done = done }
			return true
		end,
		keys = function(_, list, done)
			h.queue[#h.queue + 1] = { type = "key", list = list, done = done }
			return true
		end,
		paired = function()
			return h.paired
		end,
		-- vz.client's verdict on its last transfer (nil: none yet)
		reachable = function()
			return h.reachable
		end,
	}
	h.ctx = {
		client = h.client,
		poller = { kick = function() h.kicks = h.kicks + 1 end },
		address = { macs = function() return h.macs end },
		rows = {
			set = function(_, name, text) h.rows[name] = text end,
			status = function(_, kind, detail) h.statuses[#h.statuses + 1] = { kind = kind, detail = detail } end,
			last_action = function(_, text) h.actions[#h.actions + 1] = text end,
		},
		programming = {
			fire = function(_, name) h.events[#h.events + 1] = name end,
			set_var = function(_, name, value) h.vars[name] = value end,
		},
		notify = function(name, params, info)
			h.notes[#h.notes + 1] = { name = name, params = params, info = info, at = h.now }
		end,
		timer = h.timer,
		now_ms = function() return h.now end,
		persist = {
			get = function(_, k) return h.store[k] end,
			set = function(_, k, v) h.store[k] = v end,
			delete = function(_, k) h.store[k] = nil end,
		},
		send_wol = function(mac) h.wol[#h.wol + 1] = { mac = mac, at = h.now } end,
		property = function(name) return h.props[name] end,
		power_mode_setting = function() return h.setting end,
		log = quiet,
		proto = proto,
		fire_outside = opts.fire_outside,
	}
	h.power = power_mod.new(h.ctx)
	h.power:on_settled(function(binding, info)
		h.settled[#h.settled + 1] = { binding = binding, info = info, at = h.now }
	end)

	local function apply(change)
		if change.silent ~= nil then
			h.tv.silent = change.silent
		end
		if change.power ~= nil then
			h.tv.power = change.power
		end
	end

	local function key_effect(name)
		local tv = h.tv
		if not tv.takes_keys then
			return
		end
		if name == "POWER_ON" and tv.power == 0 then
			h.changes[#h.changes + 1] = { at = h.now + tv.boot_ms, power = 1 }
		elseif name == "POWER_OFF" and tv.power == 1 then
			if tv.eco then
				h.changes[#h.changes + 1] = { at = h.now + tv.off_ms, power = 0, silent = true }
			else
				h.changes[#h.changes + 1] = { at = h.now + tv.off_ms, power = 0 }
			end
		end
	end

	-- Answers the first waiting request.
	function h.serve_one()
		local job = table.remove(h.queue, 1)
		if not job then
			return false
		end
		local tv = h.tv
		if job.type == "read" then
			assert.equal(proto.PATHS.POWER_MODE, job.desc.path)
			h.reads = h.reads + 1
			if tv.read_answer then
				h.served[#h.served + 1] = { type = "read", at = h.now }
				job.done(tv.read_answer)
			elseif tv.silent then
				h.served[#h.served + 1] = { type = "read", at = h.now, silent = true }
				job.done({ ok = false, kind = "timeout" })
			else
				h.served[#h.served + 1] = { type = "read", at = h.now, value = tv.power }
				job.done(power_result(tv.power))
			end
		else
			local name = job.list[1]
			assert.equal(1, #job.list)
			h.keys[#h.keys + 1] = { name = name, at = h.now }
			h.served[#h.served + 1] = { type = "key", at = h.now, name = name }
			if tv.silent then
				job.done({ ok = false, kind = "timeout" })
			elseif tv.key_answer then
				job.done({ ok = false, kind = tv.key_answer })
			else
				key_effect(name)
				job.done({ ok = true, kind = "ok" })
			end
		end
		return true
	end

	function h.serve()
		if h.manual then
			return
		end
		for _ = 1, 200 do
			if not h.serve_one() then
				return
			end
		end
		error("the queue never emptied")
	end

	-- The poller's power field, recorded as a read.
	function h.observe(on)
		h.served[#h.served + 1] = { type = "read", at = h.now, value = (on == true and 1) or (on == false and 0) or nil,
			silent = on == nil, poll = true }
		h.power:observed(on, "poll")
		h.serve()
	end

	function h.wake_on_wol(after_ms, power)
		h.tv.wakes = { after_ms = after_ms, power = power or 0 }
	end

	-- Advances the clock to `target`, firing timers and TV changes in time
	-- order and serving the queue after each.
	function h.to(target)
		h.serve()
		while true do
			local best
			for _, t in ipairs(h.timers) do
				if not t.cancelled and not t.fired and t.at <= target
					and (not best or t.at < best.at or (t.at == best.at and t.seq < best.seq)) then
					best = t
				end
			end
			local change
			for _, c in ipairs(h.changes) do
				if not c.applied and c.at <= target and (not change or c.at < change.at) then
					change = c
				end
			end
			if change and (not best or change.at <= best.at) then
				change.applied = true
				h.now = math.max(h.now, change.at)
				apply(change)
			elseif best then
				best.fired = true
				h.now = math.max(h.now, best.at)
				best.fn(best)
			else
				break
			end
			h.serve()
		end
		h.now = math.max(h.now, target)
		h.serve()
	end

	function h.run(ms)
		h.to(h.now + ms)
	end

	-- Wake-on-LAN reaching a silent TV that wakes on it.
	local send = h.ctx.send_wol
	h.ctx.send_wol = function(mac)
		send(mac)
		local w = h.tv.wakes
		if w and h.tv.silent and not w.scheduled then
			w.scheduled = true
			h.changes[#h.changes + 1] = { at = h.now + w.after_ms, silent = false, power = w.power }
		end
	end
	h.power._send_wol = h.ctx.send_wol

	return h
end

local function key_names(h)
	local out = {}
	for i, k in ipairs(h.keys) do
		out[i] = k.name
	end
	return out
end

local function note_names(h)
	local out = {}
	for i, n in ipairs(h.notes) do
		out[i] = n.name
	end
	return out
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

local function last(list)
	return list[#list]
end

-- Contract §1.4 and ET P5/P8: every power key comes right after a read no
-- older than FRESH_MS, made since the previous key, that showed the
-- opposite state; never the toggle.
local function assert_fresh_keys(h)
	local last_key_index = 0
	for i, s in ipairs(h.served) do
		if s.type == "key" then
			assert.is_true(s.name == "POWER_ON" or s.name == "POWER_OFF", "only the discrete keys")
			local read
			for j = i - 1, last_key_index + 1, -1 do
				if h.served[j].type == "read" then
					read = h.served[j]
					break
				end
			end
			assert.is_not_nil(read, "a read since the previous key precedes " .. s.name)
			assert.is_true(s.at - read.at <= power_mod.FRESH_MS, "the read is no older than 2 s")
			assert.equal(s.name == "POWER_ON" and 0 or 1, read.value, "the read showed the opposite state")
			last_key_index = i
		end
	end
end

describe("vz.power", function()
	describe("ON", function()
		it("turns a TV in standby on with POWER_ON after a fresh read and tells the proxy at the read of 1", function()
			local h = sim()
			h.tv.power = 0
			h.power:start("DIT_ADDING")
			h.observe(false)
			assert.same({ "OFF" }, note_names(h)) -- the first state after start
			h.run(5000)
			h.power:on("proxy")
			h.run(0)
			assert.same({ "POWER_ON" }, key_names(h))
			assert.equal(1, h.reads, "the poller's read was 5 s old: a fresh read went first")
			h.run(1000)
			assert.same({ "OFF", "ON" }, note_names(h))
			assert.is_true(h.notes[2].info.answer)
			assert.is_false(h.notes[2].info.outside)
			assert.same({ "Powered On" }, h.events)
			assert.equal("On", h.rows["Power State"])
			assert.is_true(h.vars.POWER)
			assert.equal(1, h.kicks)
			assert.equal("Turned on in 1 s", last(h.actions))
			assert_fresh_keys(h)
		end)

		it("sends the key without another read when the last read is no older than 2 s", function()
			local h = sim()
			h.tv.power = 0
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.run(1500)
			h.power:on("proxy")
			h.run(0)
			assert.equal(0, h.reads)
			assert.same({ "POWER_ON" }, key_names(h))
			assert_fresh_keys(h)
		end)

		it("only reads and answers ON when the TV is already on, then settles at once", function()
			local h = sim()
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.run(3000)
			h.power:on("proxy")
			h.run(0)
			assert.same({}, key_names(h))
			assert.same({ "ON", "ON" }, note_names(h))
			assert.is_true(h.notes[2].info.answer)
			assert.same({}, h.events)
			assert.equal(1, #h.settled)
			assert.is_nil(h.settled[1].binding)
			assert.same({ reason = "already_on", woke = false, delay_ms = 0 }, h.settled[1].info)
			assert.equal("On (it was already on)", last(h.actions))
			assert.equal("idle", h.power:state().phase)
		end)

		it("folds duplicate ONs into one sequence and one key", function()
			local h = sim()
			h.tv.power = 0
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.power:on("proxy")
			h.run(100)
			h.power:on("programming")
			h.run(5000)
			assert.same({ "POWER_ON" }, key_names(h))
			assert.equal(1, count(note_names(h), "ON"))
		end)

		it("stops reading once the sequence has ended", function()
			local h = sim()
			h.tv.power = 0
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(5000)
			local reads = h.reads
			h.run(60000)
			assert.equal(reads, h.reads)
		end)

		it("presses POWER_ON once more after 10 s with a fresh 0, then fails at 20 s with the reason", function()
			local h = sim()
			h.tv.power = 0
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(9900)
			assert.same({ "POWER_ON" }, key_names(h))
			h.run(200)
			assert.same({ "POWER_ON", "POWER_ON" }, key_names(h))
			assert.is_true(h.keys[2].at - h.keys[1].at >= power_mod.CONFIRM_MS)
			h.run(9800)
			assert.same({}, h.events)
			h.run(200)
			assert.same({ "Power-On Failed" }, h.events)
			assert.same({ "POWER_ON", "POWER_ON" }, key_names(h))
			assert.same({ "OFF" }, note_names(h))
			assert.same({ kind = "power_failed", detail = "Power-on failed: the TV stayed off" }, last(h.statuses))
			assert.equal("Power-on failed: the TV stayed off", last(h.actions))
			assert.equal("stayed_off", h.power:state().reason)
			assert_fresh_keys(h)
			h.run(60000)
			assert.equal(2, #h.keys)
		end)

		it("fails at once when the TV is not paired and the key is needed", function()
			local h = sim()
			h.tv.power = 0
			h.paired = false
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(0)
			assert.same({}, key_names(h))
			assert.same({ "Power-On Failed" }, h.events)
			assert.same({ kind = "power_failed", detail = "Not paired: run Pair TV" }, last(h.statuses))
		end)

		it("still lands an ON when the TV is on and not paired", function()
			local h = sim()
			h.paired = false
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.run(3000)
			h.power:on("proxy")
			h.run(0)
			assert.same({ "ON", "ON" }, note_names(h))
			assert.same({}, h.events)
		end)

		it("fails with pairing_lost when the TV refuses the key with REQUIRES_PAIRING", function()
			local h = sim()
			h.tv.power = 0
			h.tv.key_answer = "requires_pairing"
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(0)
			assert.same({ "Power-On Failed" }, h.events)
			assert.equal("pairing_lost", h.power:state().reason)
			assert.same({ kind = "power_failed", detail = "Pairing lost: run Pair TV" }, last(h.statuses))
		end)

		it("keeps reading while power_mode answers without a state and fails at 20 s with no key", function()
			local h = sim()
			h.tv.read_answer = { ok = false, kind = "not_found", code = 404 }
			h.power:start("DIT_ADDING")
			h.power:on("proxy")
			h.run(20000)
			assert.same({}, key_names(h))
			assert.same({}, h.wol)
			assert.equal("no_power_state", h.power:state().reason)
			assert.same({ "Power-On Failed" }, h.events)
			assert.is_true(h.reads >= 15 and h.reads <= 21, "about one read a second")
		end)

		it("clears its Status once the Input Switch Delay has passed", function()
			local h = sim()
			h.tv.power = 0
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(1000)
			assert.same({ kind = "power_busy", detail = "TV on, waiting Input Switch Delay" }, last(h.statuses))
			h.run(2000)
			assert.same({ kind = "power_idle" }, last(h.statuses))
		end)

		it("shows booting and then idle in state()", function()
			local h = sim()
			h.tv.power = 0
			h.tv.boot_ms = 3000
			h.props["Input Switch Delay (s)"] = "0"
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(0)
			local st = h.power:state()
			assert.equal("booting", st.phase)
			assert.equal("on", st.intent.kind)
			assert.equal(1, st.intent.keys)
			assert.equal(T0 + power_mod.DEADLINE_MS, st.intent.deadline)
			assert.same({ kind = "power_busy", detail = "Turning the TV on" }, last(h.statuses))
			h.run(4000)
			assert.equal("idle", h.power:state().phase)
			assert.is_true(h.power:state().on)
			assert.same({ kind = "power_idle" }, last(h.statuses))
		end)
	end)

	describe("Wake-on-LAN", function()
		it("sends 3 rounds 1 s apart to the wired and Wi-Fi MACs once the TV is silent, then the key", function()
			local h = sim()
			h.tv.silent = true
			h.wake_on_wol(2500, 0)
			h.power:start("DIT_ADDING")
			h.power:on("proxy")
			h.run(0)
			assert.equal("waking", h.power:state().phase)
			assert.same({ kind = "power_busy", detail = "Waking the TV (Wake-on-LAN)" }, last(h.statuses))
			h.run(5000)
			assert.equal(6, #h.wol)
			for round = 0, 2 do
				assert.same({ mac = "00:00:5e:00:53:b1", at = T0 + round * 1000 }, h.wol[round * 2 + 1])
				assert.same({ mac = "00:00:5e:00:53:b2", at = T0 + round * 1000 }, h.wol[round * 2 + 2])
			end
			assert.same({ "POWER_ON" }, key_names(h))
			-- the first state read after start is told (standby), then the answer
			assert.same({ "OFF", "ON" }, note_names(h))
			assert.same({ "Powered On" }, h.events) -- standby was read, then on: no outside event
			assert_fresh_keys(h)
		end)

		it("sends the burst once per ON, never on a timer, and fails at 20 s naming Eco", function()
			local h = sim()
			h.tv.silent = true
			h.power:start("DIT_ADDING")
			h.power:on("proxy")
			h.power:held_input(1001, "hdmi2")
			h.run(19900)
			assert.equal(6, #h.wol)
			assert.same({}, h.events)
			h.run(100)
			assert.same({ "Power-On Failed" }, h.events)
			assert.same({}, note_names(h))
			assert.same({}, h.settled, "the held input is dropped")
			assert.same({ kind = "power_failed", detail = "No answer: Eco mode? See Documentation" }, last(h.statuses))
			assert.equal("Power-on failed: no answer (Eco mode?)", last(h.actions))
			assert.equal("Unknown", h.rows["Power State"])
			h.run(120000)
			assert.equal(6, #h.wol)
			assert.same({}, h.keys)
		end)

		it("names Eco when the TV's Power Mode setting reads Eco", function()
			local h = sim()
			h.tv.silent = true
			h.setting = "Eco"
			h.power:start("DIT_ADDING")
			h.power:on("proxy")
			h.run(20000)
			assert.equal("eco", h.power:state().reason)
			assert.equal("Power-on failed: Eco mode?", last(h.actions))
			assert.equal("Standby", h.rows["Power State"], "silence with Eco set reads as standby")
		end)

		it("sends no Wake-on-LAN without a MAC and fails at 20 s", function()
			local h = sim()
			h.tv.silent = true
			h.macs = {}
			h.power:start("DIT_ADDING")
			h.power:on("proxy")
			h.run(20000)
			assert.same({}, h.wol)
			assert.equal("no_mac", h.power:state().reason)
			assert.equal("Power-on failed: no answer, no MAC", last(h.actions))
			assert.same({ "Power-On Failed" }, h.events)
		end)

		it("takes MACs in the address module's other shapes and drops bad ones and repeats", function()
			local h = sim()
			h.tv.silent = true
			h.macs = { wired = "00005E0053B1", wifi = "00:00:5e:00:53:b1", eth = "not a mac" }
			h.power:start("DIT_ADDING")
			h.power:on("proxy")
			h.run(0)
			assert.same({ { mac = "00:00:5e:00:53:b1", at = T0 } }, h.wol)
		end)
	end)

	describe("held SET_INPUT", function()
		it("holds the input during a power-on, last one wins, and hands it over after power_mode 1 plus the delay",
			function()
				local h = sim()
				h.tv.power = 0
				h.props["Input Switch Delay (s)"] = "3"
				h.power:start("DIT_ADDING")
				h.observe(false)
				h.power:on("proxy")
				assert.is_true(h.power:held_input(1001, "hdmi2"))
				assert.is_true(h.power:held_input(1002, "hdmi3"))
				assert.equal(1002, h.power:state().held_input)
				h.run(1000) -- the read of 1
				local landed = h.now
				assert.equal("settling", h.power:state().phase)
				assert.same({}, h.settled)
				assert.is_true(h.power:held_input(1003, "hdmi4"))
				h.run(2900)
				assert.same({}, h.settled)
				h.run(100)
				assert.equal(1, #h.settled)
				assert.equal(1003, h.settled[1].binding)
				assert.equal(landed + 3000, h.settled[1].at)
				assert.same({ reason = "turned_on", woke = true, delay_ms = 3000, cname = "hdmi4" }, h.settled[1].info)
				assert.equal("idle", h.power:state().phase)
				assert.is_false(h.power:held_input(1000, "hdmi1"), "on and settled: the caller switches now")
				assert.is_true(h.power:takes_input())
			end)

		it("powers the TV on for a lone SET_INPUT while off (T24)", function()
			local h = sim()
			h.tv.power = 0
			h.power:start("DIT_ADDING")
			h.observe(false)
			assert.is_false(h.power:takes_input())
			assert.is_true(h.power:held_input(1000, "hdmi1"))
			h.run(5000)
			assert.same({ "POWER_ON" }, key_names(h))
			assert.equal(1, #h.settled)
			assert.equal(1000, h.settled[1].binding)
		end)

		it("reads the Input Switch Delay once, when the ON arrives", function()
			local h = sim()
			h.tv.power = 0
			h.props["Input Switch Delay (s)"] = "4"
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.props["Input Switch Delay (s)"] = "9"
			h.run(1000)
			local landed = h.now
			h.run(10000)
			assert.equal(landed + 4000, h.settled[1].at)
		end)

		it("uses the 2 s default for an empty property and settles at once when the ON found the TV on", function()
			local h = sim()
			h.tv.power = 0
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(1000)
			local landed = h.now
			h.run(5000)
			assert.equal(landed + 2000, h.settled[1].at)
			h.run(5000)
			h.power:on("proxy")
			h.run(0)
			assert.equal(2, #h.settled)
			assert.equal(h.now, h.settled[2].at)
		end)

		it("drops the held input when the TV goes off while settling", function()
			local h = sim()
			h.tv.power = 0
			h.props["Input Switch Delay (s)"] = "5"
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.power:held_input(1001, "hdmi2")
			h.run(2000)
			h.tv.power = 0
			h.observe(false)
			h.run(10000)
			assert.same({}, h.settled)
			assert.equal("TV went off before its input was set", last(h.actions))
		end)
	end)

	describe("Power On Delay", function()
		it("holds only the proxy ON, releases it with a fresh read of 1, and never holds the truth", function()
			local h = sim()
			h.tv.power = 0
			h.props["Power On Delay (s)"] = "5"
			h.props["Input Switch Delay (s)"] = "0"
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(1000)
			local landed = h.now
			assert.same({ "Powered On" }, h.events)
			assert.equal("On", h.rows["Power State"])
			assert.is_true(h.vars.POWER)
			assert.same({ "OFF" }, note_names(h))
			assert.is_false(h.power:state().reported)
			local reads = h.reads
			h.run(4900)
			assert.same({ "OFF" }, note_names(h))
			h.run(100)
			assert.same({ "OFF", "ON" }, note_names(h))
			assert.equal(landed + 5000, h.notes[2].at)
			assert.equal(reads + 1, h.reads, "a fresh read went first")
			assert.is_true(h.power:state().reported)
		end)

		it("is cancelled by an OFF at receipt and never sent late", function()
			local h = sim()
			h.tv.power = 0
			h.props["Power On Delay (s)"] = "5"
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(3000)
			h.power:off("proxy")
			h.run(20000)
			assert.equal(0, count(note_names(h), "ON"))
			assert.same({ "POWER_ON", "POWER_OFF" }, key_names(h))
			assert.same({ "OFF", "OFF" }, note_names(h))
			assert_fresh_keys(h)
		end)

		it("is cancelled when the TV reads off before the release", function()
			local h = sim()
			h.tv.power = 0
			h.props["Power On Delay (s)"] = "5"
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(3000)
			h.tv.power = 0
			h.observe(false)
			h.run(20000)
			assert.equal(0, count(note_names(h), "ON"))
		end)

		it("does not hold the ON of a TV found on or turned on outside Control4", function()
			local h = sim()
			h.props["Power On Delay (s)"] = "5"
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.observe(true)
			assert.same({ "OFF", "ON" }, note_names(h))
			h.run(3000)
			h.power:on("proxy")
			h.run(0)
			assert.same({ "OFF", "ON", "ON" }, note_names(h))
		end)
	end)

	describe("OFF", function()
		it("presses POWER_OFF after a fresh read of 1 and tells the proxy at the read of 0", function()
			local h = sim()
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.run(3000)
			h.power:off("proxy")
			h.run(0)
			assert.same({ "POWER_OFF" }, key_names(h))
			assert.equal("stopping", h.power:state().phase)
			h.run(1000)
			assert.same({ "ON", "OFF" }, note_names(h))
			assert.is_true(h.notes[2].info.answer)
			assert.same({ "Powered Off" }, h.events)
			assert.is_false(h.vars.POWER)
			assert.equal("Standby", h.rows["Power State"])
			assert.equal("Turned off in 1 s", last(h.actions))
			assert_fresh_keys(h)
		end)

		it("sends nothing to a TV already off and still answers OFF", function()
			local h = sim()
			h.tv.power = 0
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.run(500)
			h.power:off("proxy")
			h.run(0)
			assert.same({}, key_names(h))
			assert.same({ "OFF", "OFF" }, note_names(h))
			assert.equal("Off (it was already off)", last(h.actions))
		end)

		it("confirms an OFF in Eco mode by the TV's silence after the key", function()
			local h = sim()
			h.tv.eco = true
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.power:off("proxy")
			h.run(0)
			assert.same({ "POWER_OFF" }, key_names(h))
			h.run(1000)
			assert.same({ "ON" }, note_names(h), "one silent read is not enough")
			h.run(1000)
			assert.same({ "ON", "OFF" }, note_names(h))
			assert.same({ "Powered Off" }, h.events)
			assert.equal("Standby", h.rows["Power State"])
			assert.equal("Turned off (TV went silent: Eco)", last(h.actions))
			h.run(60000)
			assert.is_false(h.power:state().on, "silence after standby stays standby")
		end)

		it("does not claim OFF for a TV silent for an unknown reason", function()
			local h = sim()
			h.tv.silent = true
			h.power:start("DIT_ADDING")
			h.power:off("proxy")
			h.run(5000)
			assert.same({}, key_names(h))
			assert.same({}, note_names(h))
			assert.same({}, h.events)
			assert.same({ kind = "power_failed", detail = "TV not answering: not switched off" }, last(h.statuses))
		end)

		-- Hardware 2026-12-06 (the E65-E1, Power Mode Eco): POWER_OFF answered
		-- 200 at 0.1 s, power_mode then answered FAILURE about every 1.2 s from
		-- 3.6 s to 10.4 s, the TV went silent (a timeout at 16.4 s, then
		-- vz.address withheld it), and the OFF failed at 20 s as "the TV
		-- stayed on".
		it("confirms an OFF in Eco by power_mode answering failure after the key, as the E65 does", function()
			local h = sim()
			h.setting = "Eco Mode"
			h.tv.takes_keys = false -- the TV's answers after the key are scripted here
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.power:off("proxy")
			h.run(0)
			assert.same({ "POWER_OFF" }, key_names(h))
			h.run(2000) -- still reads 1 for a few seconds
			h.tv.read_answer = { ok = false, kind = "failure", code = 500 } -- shutting its network down
			h.run(1000)
			assert.same({ "ON" }, note_names(h), "one failure is not enough")
			assert.equal("stopping", h.power:state().phase)
			h.run(1000)
			assert.same({ "ON", "OFF" }, note_names(h))
			assert.is_true(h.notes[2].info.answer)
			assert.same({ "Powered Off" }, h.events)
			assert.equal("Standby", h.rows["Power State"])
			assert.equal("Turned off (TV went silent: Eco)", last(h.actions))
			assert.equal("idle", h.power:state().phase)
			assert.same({ "POWER_OFF" }, key_names(h), "no second key")
			h.tv.read_answer = nil
			h.tv.silent = true
			h.run(60000)
			assert.is_false(h.power:state().on, "the silence after it stays standby")
		end)

		it("keeps reading through failure answers unless the setting is Eco, and lands at the read of 0", function()
			local h = sim()
			h.setting = "Quick Start"
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.power:off("proxy")
			h.run(1000)
			h.tv.read_answer = { ok = false, kind = "failure" }
			h.run(5000)
			assert.equal("stopping", h.power:state().phase)
			assert.same({ "ON" }, note_names(h))
			h.tv.read_answer = nil
			h.tv.power = 0
			h.run(1000)
			assert.same({ "ON", "OFF" }, note_names(h))
			assert.equal("Turned off in 7 s", last(h.actions))
		end)

		it("takes no_host after the client lost the TV as silence: the OFF lands instead of failing as still on", function()
			local h = sim()
			h.tv.takes_keys = false -- the setting not read: failures alone decide nothing
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.power:off("proxy")
			h.run(3000)
			h.tv.read_answer = { ok = false, kind = "failure" }
			h.run(7000)
			assert.equal("stopping", h.power:state().phase)
			h.tv.read_answer = nil
			h.tv.silent = true -- one read times out...
			h.run(1000)
			assert.equal("stopping", h.power:state().phase)
			h.reachable = false -- ...so the client says the TV does not answer...
			h.tv.silent = false
			h.tv.read_answer = { ok = false, kind = "no_host" } -- ...and vz.address withholds it
			h.run(1000)
			assert.same({ "ON", "OFF" }, note_names(h))
			assert.same({ "Powered Off" }, h.events)
			assert.equal("Turned off (TV went silent: Eco)", last(h.actions))
			assert.is_false(h.power:state().on)
		end)

		it("takes no_host without the client's verdict as no address, never as silence", function()
			local h = sim()
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.power:off("proxy")
			h.run(1000)
			h.tv.read_answer = { ok = false, kind = "no_host" }
			h.run(20000)
			assert.same({ "ON" }, note_names(h))
			assert.same({}, h.events)
			assert.same({ kind = "power_failed", detail = "No TV address: run Find TV" }, last(h.statuses))
		end)

		it("names an OFF whose TV last answered without a power state not answering, not stayed on", function()
			local h = sim()
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.power:off("proxy")
			h.run(1000)
			h.tv.read_answer = { ok = false, kind = "failure" }
			h.run(20000)
			assert.same({ kind = "power_failed", detail = "TV not answering: not switched off" }, last(h.statuses))
			assert.equal("Not switched off: TV not answering", last(h.actions))
			assert.same({ "ON" }, note_names(h))
		end)

		it("fails, with no event, when the TV stays on after both keys", function()
			local h = sim()
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.power:off("proxy")
			h.run(20000)
			assert.same({ "POWER_OFF", "POWER_OFF" }, key_names(h))
			assert.same({}, h.events)
			assert.same({ kind = "power_failed", detail = "Power-off failed: the TV stayed on" }, last(h.statuses))
			assert_fresh_keys(h)
		end)
	end)

	describe("the last command wins", function()
		it("holds an OFF that meets a boot and sends it as soon as the TV reads on", function()
			local h = sim()
			h.tv.power = 0
			h.tv.boot_ms = 4000
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.power:held_input(1001, "hdmi2")
			h.run(1000)
			h.power:off("proxy")
			h.run(2000)
			assert.same({ "POWER_ON" }, key_names(h), "the OFF waits for the boot")
			h.run(2000)
			assert.same({ "POWER_ON", "POWER_OFF" }, key_names(h))
			h.run(5000)
			assert.same({ "OFF", "OFF" }, note_names(h))
			assert.same({}, h.events, "the boot of the replaced ON is not announced")
			assert.same({}, h.settled)
			assert.is_false(h.power:state().on)
			assert.equal(1, count(h.actions, "Power-on replaced by OFF"))
			assert_fresh_keys(h)
		end)

		it("lands an OFF that met a boot which never came, with nothing sent", function()
			local h = sim()
			h.tv.power = 0
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(500)
			h.power:off("proxy")
			h.run(15000)
			assert.same({ "POWER_ON" }, key_names(h))
			assert.same({ "OFF", "OFF" }, note_names(h))
			assert.equal("Off (the TV never came on)", last(h.actions))
		end)

		it("turns the TV back on after an OFF whose key went out, once it reaches standby", function()
			local h = sim()
			h.tv.off_ms = 3000
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.power:off("proxy")
			h.run(1000)
			h.power:on("proxy")
			h.run(1500)
			assert.same({ "POWER_OFF" }, key_names(h))
			h.run(3000)
			assert.same({ "POWER_OFF", "POWER_ON" }, key_names(h))
			h.run(5000)
			assert.same({ "ON", "ON" }, note_names(h))
			assert.same({}, h.events, "the standby it waited through is not announced")
			assert.is_true(h.power:state().on)
			assert.equal(1, count(h.actions, "Power-off replaced by ON"))
			assert_fresh_keys(h)
		end)

		it("waits for the answer of a key in flight before deciding how long to wait", function()
			local h = sim()
			h.tv.power = 0
			h.manual = true
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(0)
			assert.equal(1, #h.queue) -- POWER_ON waits in the client
			h.power:off("proxy")
			h.tv.key_answer = "blocked" -- the TV refuses it: nothing to wait for
			h.serve_one()
			h.manual = false
			h.run(0)
			assert.same({ "OFF", "OFF" }, note_names(h))
			assert.equal("Off (it was already off)", last(h.actions))
		end)
	end)

	describe("the startup guard (D12)", function()
		it("ignores an ON in the first 30 s after a Director start while the TV is off, with no event", function()
			local h = sim()
			h.tv.power = 0
			h.power:start("DIT_STARTUP")
			h.observe(false)
			h.run(5000)
			h.power:on("proxy")
			h.run(1000)
			assert.same({}, key_names(h))
			assert.same({}, h.wol)
			assert.same({}, h.events)
			assert.equal("ON ignored: Director just started", last(h.actions))
			h.run(25500)
			h.power:on("proxy")
			h.run(1000)
			assert.same({ "POWER_ON" }, key_names(h))
		end)

		it("sends no Wake-on-LAN to a silent TV in the guard", function()
			local h = sim()
			h.tv.silent = true
			h.power:start("DIT_STARTUP")
			h.power:on("proxy")
			h.run(25000)
			assert.same({}, h.wol)
			assert.same({}, h.events)
		end)

		it("guards an ON that arrived before start", function()
			local h = sim()
			h.tv.power = 0
			h.power:on("proxy")
			h.power:start("DIT_STARTUP")
			h.run(5000)
			assert.same({}, key_names(h))
			assert.equal("ON ignored: Director just started", last(h.actions))
		end)

		it("lands an ON in the guard when the TV is on", function()
			local h = sim()
			h.power:start("DIT_STARTUP")
			h.observe(true)
			h.run(2000)
			h.power:on("proxy")
			h.run(1000)
			assert.same({ "ON", "ON" }, note_names(h))
		end)

		it("does not guard after a driver update or a first add", function()
			for _, dit in ipairs({ "DIT_UPDATING", "DIT_ADDING" }) do
				local h = sim()
				h.tv.power = 0
				h.power:start(dit)
				h.observe(false)
				h.power:on("proxy")
				h.run(1000)
				assert.same({ "POWER_ON" }, key_names(h), dit)
			end
		end)
	end)

	describe("the resume after an update (D12)", function()
		local function interrupted(read_first)
			local store = {}
			local a = sim({ store = store })
			a.tv.power = 0
			a.manual = true
			a.power:start("DIT_ADDING")
			if not read_first then
				a.observe(false)
			end
			a.power:on("proxy")
			a.power:held_input(1001, "hdmi2")
			a.run(0)
			a.power:stop()
			return store, a
		end

		it("resumes the pending ON until its deadline and applies the held input", function()
			local store = interrupted(true) -- stopped while its first read waited
			assert.equal("on", store[power_mod.PERSIST.INTENT].kind)
			local b = sim({ store = store })
			b.tv.power = 0
			b.now = T0 + 3000
			b.power:start("DIT_UPDATING")
			assert.equal("Power-on resumed after the update", b.actions[1])
			b.run(0)
			assert.same({ "POWER_ON" }, key_names(b))
			b.run(5000)
			assert.same({ "OFF", "ON" }, note_names(b))
			assert.equal(1001, b.settled[1].binding)
			assert.equal("hdmi2", b.settled[1].info.cname)
			assert.is_nil(store[power_mod.PERSIST.INTENT])
			assert_fresh_keys(b)
		end)

		it("keeps the retry rule for a key the first instance may have sent", function()
			local store = interrupted(false) -- POWER_ON was handed to the client
			assert.equal(1, store[power_mod.PERSIST.INTENT].keys)
			local b = sim({ store = store })
			b.tv.power = 0
			b.now = T0 + 2000
			b.power:start("DIT_UPDATING")
			b.run(7900)
			assert.same({}, key_names(b))
			b.run(200)
			assert.same({ "POWER_ON" }, key_names(b))
			assert_fresh_keys(b)
		end)

		it("drops a pending ON whose deadline passed", function()
			local store = interrupted(true)
			local b = sim({ store = store })
			b.tv.power = 0
			b.now = T0 + 25000
			b.power:start("DIT_UPDATING")
			b.run(5000)
			assert.same({}, key_names(b))
			assert.equal("Power-on expired during the update", b.actions[1])
			assert.is_nil(store[power_mod.PERSIST.INTENT])
		end)

		it("drops a pending ON after a Director start, and a TV found on is not an outside change", function()
			local store = interrupted(true)
			store[power_mod.PERSIST.SEEN] = false
			local b = sim({ store = store, fire_outside = true })
			b.now = T0 + 3000
			b.power:start("DIT_STARTUP")
			assert.equal("Power-on dropped: Director restarted", b.actions[1])
			b.observe(true)
			b.run(5000)
			assert.same({}, key_names(b))
			assert.same({ "Powered On" }, b.events)
			assert.is_false(b.notes[1].info.outside)
		end)

		it("keeps the pending ON persisted when stopped", function()
			local store, a = interrupted(true)
			a.manual = false
			a.run(0) -- the read already in the client's line is the client's to send
			local reads = a.reads
			a.run(30000)
			assert.equal(reads, a.reads)
			assert.is_table(store[power_mod.PERSIST.INTENT])
		end)
	end)

	describe("events and notifications", function()
		it("tells the first state after start and fires events only for a change from the persisted one", function()
			local h = sim({ store = { [power_mod.PERSIST.SEEN] = true } })
			h.power:start("DIT_STARTUP")
			assert.equal("Unknown", h.rows["Power State"])
			h.observe(true)
			assert.same({ "ON" }, note_names(h))
			assert.same({}, h.events)

			local g = sim({ store = { [power_mod.PERSIST.SEEN] = false }, fire_outside = true })
			g.power:start("DIT_STARTUP")
			g.observe(true)
			assert.same({ "Powered On", "Turned On Outside Control4" }, g.events)
			assert.is_true(g.notes[1].info.outside)
			assert.is_true(g.store[power_mod.PERSIST.SEEN])
		end)

		it("announces at start a state observed before it, and touches no surface before start", function()
			local h = sim({ store = { [power_mod.PERSIST.SEEN] = false } })
			h.power:observed(true, "poll")
			assert.same({}, note_names(h))
			assert.same({}, h.events)
			assert.is_nil(h.rows["Power State"])
			h.power:start("DIT_STARTUP")
			assert.same({ "ON" }, note_names(h))
			assert.same({ "Powered On" }, h.events)
			assert.equal("On", h.rows["Power State"])
		end)

		it("reports changes made outside Control4: events, POWER and the proxy with the outside verdict", function()
			local h = sim()
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.observe(true)
			assert.same({ "Powered On" }, h.events, "the outside events are vz.tvproxy's by default")
			assert.same({ "OFF", "ON" }, note_names(h))
			assert.is_true(h.notes[2].info.outside)
			assert.is_true(h.vars.POWER)
			h.observe(false)
			assert.same({ "Powered On", "Powered Off" }, h.events)
			assert.is_true(h.notes[3].info.outside)

			local g = sim({ fire_outside = true })
			g.power:start("DIT_ADDING")
			g.observe(false)
			g.observe(true)
			g.observe(false)
			assert.same({ "Powered On", "Turned On Outside Control4", "Powered Off", "Turned Off Outside Control4" },
				g.events)
		end)

		it("never calls the TV Off without evidence: silence while on is Unknown", function()
			local h = sim()
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.observe(nil)
			assert.equal("Unknown", h.rows["Power State"])
			assert.is_nil(h.power:state().on)
			assert.same({ "ON" }, note_names(h))
			assert.same({}, h.events)
			h.observe(true)
			assert.same({ "ON" }, note_names(h), "on again: nothing changed for Control4")
			assert.same({}, h.events)
		end)

		it("reads silence as standby while the TV's Power Mode setting is Eco", function()
			local h = sim()
			h.setting = "eco"
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.observe(nil)
			assert.equal("Standby", h.rows["Power State"])
			assert.same({ "Powered Off" }, h.events)
			assert.same({ "ON", "OFF" }, note_names(h))
		end)

		it("counts one silent read of its own as nothing and two as silence", function()
			local h = sim()
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.tv.silent = true
			h.run(3000)
			h.power:on("proxy")
			h.run(0)
			assert.equal(1, h.reads)
			assert.is_true(h.power:state().on)
			h.run(1000)
			assert.equal(2, h.reads)
			assert.is_nil(h.power:state().on)
			assert.equal("Unknown", h.rows["Power State"])
		end)

		it("takes a boot soon after a failed ON as that ON's: no outside event, the input after the delay", function()
			local h = sim({ fire_outside = true })
			h.tv.power = 0
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.power:held_input(1002, "hdmi3")
			h.run(20000)
			assert.same({ "Power-On Failed" }, h.events)
			h.run(5000)
			h.tv.power = 1
			h.observe(true)
			assert.same({ "Power-On Failed", "Powered On" }, h.events)
			assert.equal("ON", last(h.notes).name)
			assert.is_true(last(h.notes).info.answer)
			assert.matches("^Turned on late, after %d+ s$", last(h.actions))
			h.run(2000)
			assert.equal(1002, h.settled[1].binding)
			assert.equal("late", h.settled[1].info.reason)
		end)

		it("calls a boot after the late window an outside one", function()
			local h = sim({ fire_outside = true })
			h.tv.power = 0
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(false)
			h.power:on("proxy")
			h.run(20000 + power_mod.LATE_ADOPT_MS + 1000)
			h.tv.power = 1
			h.observe(true)
			assert.same({ "Power-On Failed", "Powered On", "Turned On Outside Control4" }, h.events)
			assert.same({}, h.settled)
		end)
	end)

	describe("stop", function()
		it("ends the Wake-on-LAN burst and every read", function()
			local h = sim()
			h.tv.silent = true
			h.power:start("DIT_ADDING")
			h.power:on("proxy")
			h.run(0)
			assert.equal(2, #h.wol)
			local reads = h.reads
			h.power:stop()
			h.run(30000)
			assert.equal(2, #h.wol)
			assert.equal(reads, h.reads)
			assert.same({}, h.events)
			h.power:on("proxy")
			h.power:observed(true)
			h.run(1000)
			assert.same({}, h.keys)
		end)
	end)

	describe("helpers", function()
		it("reads the delay properties as whole seconds within their ranges", function()
			local sw = power_mod.PROPERTIES.INPUT_SWITCH
			local rp = power_mod.PROPERTIES.POWER_ON_DELAY
			assert.equal(2000, power_mod.delay_ms(sw, nil))
			assert.equal(2000, power_mod.delay_ms(sw, ""))
			assert.equal(2000, power_mod.delay_ms(sw, "abc"))
			assert.equal(2000, power_mod.delay_ms(sw, "0x10"))
			assert.equal(2000, power_mod.delay_ms(sw, "1e2"))
			assert.equal(0, power_mod.delay_ms(sw, "-3"))
			assert.equal(0, power_mod.delay_ms(sw, "0"))
			assert.equal(3000, power_mod.delay_ms(sw, " 3.7 "))
			assert.equal(3000, power_mod.delay_ms(sw, "3,7"))
			assert.equal(10000, power_mod.delay_ms(sw, "15"))
			assert.equal(10000, power_mod.delay_ms(sw, math.huge))
			assert.equal(2000, power_mod.delay_ms(sw, 0 / 0))
			assert.equal(0, power_mod.delay_ms(rp, nil))
			assert.equal(30000, power_mod.delay_ms(rp, "45"))
			assert.equal(7000, power_mod.delay_ms(rp, 7))
		end)

		it("normalises MAC addresses for C4:SendWOL", function()
			assert.equal("00:00:5e:00:53:b1", power_mod.mac(WIRED))
			assert.equal("00:00:5e:00:53:b2", power_mod.mac(WIFI))
			assert.equal("00:00:5e:00:53:b1", power_mod.mac(" 00005E0053B1 "))
			assert.is_nil(power_mod.mac("00:00:00:00:00:00"))
			assert.is_nil(power_mod.mac("00:00:5E:00:53"))
			assert.is_nil(power_mod.mac(42))
		end)

		it("claims its own two properties only", function()
			local h = sim()
			assert.is_true(h.power:property_changed("Input Switch Delay (s)", "4"))
			assert.is_true(h.power:property_changed("Power On Delay (s)", "1"))
			assert.is_false(h.power:property_changed("TV Address", "10.0.2.160"))
		end)

		it("needs a client", function()
			assert.has_error(function() power_mod.new({}) end)
		end)
	end)

	-- What tvsim (#38, docs/tvsim-model.md) found and the real Lua reproduced
	-- (tests/spec/tvsim_replay_spec.lua). The timings are the E65-E1's
	-- (hardware 2026-12-06): Quick Start off about 2.5 s; Eco answers
	-- power_mode with FAILURE for about 7 s after POWER_OFF, then is silent;
	-- Wake-on-LAN after the silence wakes it in about 6 s. No GPU here: each
	-- is one timeline on the manual clock (the GPU's Monte Carlo found them).
	describe("the tvsim findings", function()
		-- Eco, POWER_OFF taken at T0, the TV's answers scripted: it reads 1
		-- until 1.5 s, then FAILURE (from here on); Wake-on-LAN wakes it in
		-- 6 s, but only once it is silent. Returns go_silent(), which runs
		-- the clock to `silent_at` after T0 and makes the TV silent.
		local function eco_off(h, silent_at)
			h.setting = "Eco Mode"
			h.tv.takes_keys = false
			h.wake_on_wol(6000, 1)
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.power:off("proxy")
			h.run(0)
			assert.same({ "POWER_OFF" }, key_names(h))
			h.run(1500)
			h.tv.read_answer = { ok = false, kind = "failure", code = 500 }
			return function()
				h.run(T0 + silent_at - h.now)
				h.tv.read_answer = nil
				h.tv.silent = true
			end
		end

		it("spends no Wake-on-LAN on an Eco TV that still answers FAILURE after an OFF that landed (#42)", function()
			local h = sim()
			local go_silent = eco_off(h, 8500)
			h.run(1600) -- two FAILURE reads: the OFF lands (silence after POWER_OFF, Eco)
			assert.equal("Turned off (TV went silent: Eco)", last(h.actions))
			h.run(400)
			h.power:on("proxy") -- the room selected again, within 2 s of the last FAILURE
			h.run(0)
			assert.same({}, h.wol, "no burst while the TV answers")
			h.run(4000)
			assert.same({}, h.wol, "FAILURE is no silence for an ON")
			go_silent()
			h.run(3500)
			assert.equal(6, #h.wol)
			assert.is_true(h.wol[1].at >= T0 + 8500, "the burst after the silence")
			h.run(10000)
			assert.is_true(h.power:state().on)
			assert.same({ "Powered Off", "Powered On" }, h.events, "no Power-On Failed")
			assert.equal(1, #h.settled)
		end)

		it("spends no Wake-on-LAN while an ON waits out the Eco OFF it replaced (#42)", function()
			local h = sim()
			local go_silent = eco_off(h, 8500)
			h.run(600) -- one FAILURE read inside the OFF: taken as silence for that OFF
			h.power:on("proxy") -- 2.1 s after the OFF
			h.run(0)
			assert.same({}, h.wol, "the OFF's FAILURE is no silence for the ON")
			go_silent()
			h.run(1000)
			assert.same({}, h.wol, "silent, but the OFF's key is still waited out")
			h.run(T0 + power_mod.CONFIRM_MS + 3500 - h.now)
			assert.equal(6, #h.wol)
			assert.is_true(h.wol[1].at >= T0 + power_mod.CONFIRM_MS, "the burst after CONFIRM_MS from the key")
			h.run(10000)
			assert.is_true(h.power:state().on)
			assert.same({}, h.events, "no Power-On Failed: the burst reached a silent TV")
			assert.same({ "POWER_OFF" }, key_names(h), "an Eco TV woken by Wake-on-LAN needs no POWER_ON")
		end)

		-- tvsim trial 2619: the OFF's identity check began before the TV
		-- woke and answered silence after it had; the ON replacing that OFF
		-- reads again (its own check then verifies the TV) before any burst.
		it("spends the burst only on silence its own read met, never on the replaced command's (#40)", function()
			local h = sim()
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.run(3000)
			h.tv.read_answer = { ok = false, kind = "no_host" } -- vz.address withholds the TV...
			h.reachable = false -- ...that stopped answering
			h.power:off("proxy")
			h.run(0)
			assert.same({}, key_names(h), "silence of unknown cause: no key")
			h.run(500)
			h.tv.read_answer = nil -- its identity answers again: the TV is on
			h.power:on("proxy")
			h.run(0)
			assert.same({}, h.wol, "the OFF's no_host was the OFF's, not this ON's")
			h.run(1000)
			assert.same({}, h.wol)
			assert.same({ "ON", "ON" }, note_names(h))
			assert.equal("On (it was already on)", last(h.actions))
		end)

		it("moves the deadline once when the Wake-on-LAN went out late, and lands a TV waking inside it (#46)",
			function()
				local h = sim()
				h.setting = "Eco Mode"
				h.tv.read_answer = { ok = false, kind = "failure", code = 500 } -- the remote turned it off
				h.power:start("DIT_ADDING")
				h.power:on("proxy")
				h.run(12000)
				h.tv.read_answer = nil
				h.tv.silent = true
				h.wake_on_wol(8500, 1) -- a slow Eco boot: answers 20.5 s after the ON
				h.run(1000)
				assert.is_true(#h.wol >= 2, "the burst starts at the silence")
				local wol_at = h.wol[1].at
				h.run(power_mod.DEADLINE_MS + 100 - (h.now - T0))
				assert.same({}, h.events, "no Power-On Failed at 20 s for a TV that is waking")
				local saved = h.store[power_mod.PERSIST.INTENT]
				assert.equal(wol_at + power_mod.WAKE_WINDOW_MS, saved.deadline, "persisted for a resume")
				assert.is_true(saved.extended)
				h.run(2000)
				assert.is_true(h.power:state().on)
				assert.same({ "Powered On" }, h.events)
				assert.matches("^Turned on in %d+ s$", last(h.actions))
			end)

		it("fails at the end of the moved deadline, once, for a TV that never wakes (#46)", function()
			local h = sim()
			h.setting = "Eco Mode"
			h.tv.read_answer = { ok = false, kind = "failure", code = 500 }
			h.power:start("DIT_ADDING")
			h.power:on("proxy")
			h.run(15000)
			h.tv.read_answer = nil
			h.tv.silent = true
			h.run(1000)
			local wol_at = h.wol[1].at
			local cap = T0 + power_mod.DEADLINE_CAP_MS
			local due = math.min(wol_at + power_mod.WAKE_WINDOW_MS, cap)
			h.run(due - 100 - h.now)
			assert.same({}, h.events)
			h.run(100)
			assert.same({ "Power-On Failed" }, h.events)
			assert.equal("eco", h.power:state().reason)
			h.run(60000)
			assert.same({ "Power-On Failed" }, h.events)
			assert.equal(6, #h.wol, "one burst per ON")
		end)

		it("resumes an OFF whose key went when an update cuts the shutdown short (#41)", function()
			local store = {}
			local a = sim({ store = store })
			a.tv.off_ms = 2500
			a.power:start("DIT_ADDING")
			a.observe(true)
			a.power:off("proxy")
			a.run(0)
			assert.same({ "POWER_OFF" }, key_names(a))
			assert.equal("off", store[power_mod.PERSIST.INTENT].kind, "persisted once the key went")
			a.run(700)
			a.power:stop() -- the update, 0.7 s into the shutdown

			local b = sim({ store = store, fire_outside = true })
			b.now = T0 + 700
			b.changes[1] = { at = T0 + 2500, power = 0 } -- the same TV, still shutting down
			b.power:start("DIT_UPDATING")
			assert.equal("Power-off resumed after the update", b.actions[1])
			assert.equal("stopping", b.power:state().phase, "the poller holds the shutdown mute and input")
			b.observe(true) -- it still reads on
			b.run(1000)
			assert.same({}, note_names(b), "no ON told for a TV shutting down")
			assert.equal("stopping", b.power:state().phase)
			b.run(2000)
			assert.same({ "OFF" }, note_names(b))
			assert.is_true(b.notes[1].info.answer, "Control4's OFF, answered")
			assert.same({ "Powered Off" }, b.events, "no Turned Off Outside Control4")
			assert.same({}, key_names(b), "no second key")
			assert.equal("idle", b.power:state().phase)
			assert.is_nil(store[power_mod.PERSIST.INTENT])
		end)

		-- review of #55: a resumed OFF that failed left the start's record, so
		-- a later power-off by the TV's remote was taken as that OFF's doing
		it("a resumed OFF that fails does not hide a later outside OFF (#41)", function()
			local store = {}
			local a = sim({ store = store })
			a.power:start("DIT_ADDING")
			a.observe(true)
			a.power:off("proxy")
			a.run(0)
			a.power:stop()

			local b = sim({ store = store, fire_outside = true })
			b.now = T0 + 700
			b.tv.takes_keys = false -- the TV stays on
			b.power:start("DIT_UPDATING")
			b.observe(true)
			b.run(power_mod.OFF_DEADLINE_MS + 1000)
			assert.equal("idle", b.power:state().phase)
			b.events = {}
			b.tv.power = 0
			b.observe(false) -- the poll finds it turned off by its remote
			assert.same({ "Powered Off", "Turned Off Outside Control4" }, b.events)
		end)

		it("drops a pending OFF after a Director start or past its deadline (#41)", function()
			for _, case in ipairs({ { "DIT_STARTUP", 1000, "Power-off dropped: Director restarted" },
				{ "DIT_UPDATING", power_mod.OFF_DEADLINE_MS + 1000, "Power-off expired during the update" } }) do
				local store = {}
				local a = sim({ store = store })
				a.power:start("DIT_ADDING")
				a.observe(true)
				a.power:off("proxy")
				a.run(0)
				a.power:stop()
				local b = sim({ store = store })
				b.now = T0 + case[2]
				b.power:start(case[1])
				assert.equal(case[3], b.actions[1])
				assert.is_nil(store[power_mod.PERSIST.INTENT])
				assert.equal("idle", b.power:state().phase)
			end
		end)

		it("carries a POWER_OFF in flight through OFF, SET_INPUT and OFF: one key (#44)", function()
			local h = sim()
			h.tv.off_ms = 2500 -- still reads 1 while it shuts down
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.manual = true -- the key waits in the client (behind an input set's settle)
			h.power:off("proxy")
			h.run(800)
			assert.is_true(h.power:held_input(1001, "hdmi2")) -- a SET_INPUT replaces the OFF
			h.run(700)
			h.power:off("proxy") -- and a second OFF replaces that
			h.manual = false
			h.run(0) -- the first POWER_OFF reaches the TV now
			h.run(1500)
			assert.same({ "POWER_OFF" }, key_names(h), "no second POWER_OFF on a read of the shutdown")
			h.run(5000)
			assert.same({ "POWER_OFF" }, key_names(h))
			assert.is_false(h.power:state().on)
			assert.equal("ON", note_names(h)[1])
			assert.equal("OFF", last(h.notes).name)
			assert.matches("^Turned off in %d+ s$", last(h.actions))
			assert_fresh_keys(h)
		end)

		-- #56 (m4): the first key's answer held past CONFIRM_MS, then not taken
		local function held_key_chain(kind)
			local h = sim()
			h.tv.power = kind == "on" and 0 or 1
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(kind == "on" and false or true)
			h.run(5000)
			local held
			local keys = h.client.keys
			h.client.keys = function(c, list, done)
				if not held then
					h.keys[#h.keys + 1] = { name = list[1], at = h.now }
					held = done
					return true
				end
				return keys(c, list, done)
			end
			local first, other = h.power[kind], h.power[kind == "on" and "off" or "on"]
			first(h.power, "proxy")
			h.run(500)
			other(h.power, "proxy") -- replaced while its key is held
			h.run(500)
			first(h.power, "proxy") -- and the first kind again: it inherits the key in flight
			h.run(power_mod.CONFIRM_MS + 2000)
			assert.equal(1, #h.keys, "no retry while the handed-on key is in flight")
			return h, function()
				held({ ok = false, kind = "refused" }) -- the late answer: not taken
			end
		end

		it("presses no retry while a handed-on key is in flight, and at most MAX_KEYS (#56)", function()
			local h, answer = held_key_chain("off")
			answer()
			h.run(power_mod.OFF_DEADLINE_MS)
			assert.is_true(#h.keys <= power_mod.MAX_KEYS)
		end)

		-- #56 m2: a failed OFF on a TV that still answers (without a power
		-- state) is a TV still on: Control4 hears ON again (T23)
		it("a failed OFF on a TV that answers without a power state tells ON again (#56)", function()
			local store = {}
			local a = sim({ store = store })
			a.power:start("DIT_ADDING")
			a.observe(true)
			a.power:off("proxy")
			a.run(0)
			a.power:stop() -- an update while the OFF runs

			local b = sim({ store = store })
			b.now = T0 + 700
			b.tv.takes_keys = false -- the TV stays on
			b.power:start("DIT_UPDATING")
			b.observe(true) -- on, not announced while the resumed OFF waits
			b.tv.read_answer = { ok = false, kind = "failure", code = 500 }
			b.run(power_mod.OFF_DEADLINE_MS + 1000)
			assert.equal("idle", b.power:state().phase)
			assert.same({ "ON" }, note_names(b), "Control4 hears the TV is still on")
		end)

		it("a failed OFF on silence tells nothing: the poll settles it", function()
			local h = sim()
			h.tv.takes_keys = false
			h.power:start("DIT_ADDING")
			h.observe(true)
			h.run(5000)
			h.power:off("proxy")
			h.run(1000)
			local before = #h.notes
			h.tv.silent = true
			h.run(power_mod.OFF_DEADLINE_MS + 1000)
			assert.equal("idle", h.power:state().phase)
			for i = before + 1, #h.notes do
				assert.are_not.equal("ON", h.notes[i].name)
			end
		end)
	end)
end)
