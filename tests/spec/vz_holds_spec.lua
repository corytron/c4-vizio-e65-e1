-- vz/holds.lua: held buttons as paced runs of presses (docs/v1-design.md
-- D14): a volume hold steps once per answered press, capped at 50 steps or
-- 15 s; a d-pad hold presses every 400 ms, never piling presses up, capped
-- at 10 s; a stop, a failed press, a replacement or stop_all ends a run, and
-- on_end comes once, after the last press in flight answered. Runs on a
-- stub client and a manual clock.
local holds_mod = require("vz.holds")

-- A manual clock with timers that fall due on advance(ms).
local function new_clock()
	local clock = { now = 0, timers = {} }
	clock.timer = {
		set_timer = function(ms, fn)
			local t = { due = clock.now + ms, fn = fn, cancelled = false }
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
	function clock.armed()
		local n = 0
		for _, t in ipairs(clock.timers) do
			if not t.cancelled and not t.fired then
				n = n + 1
			end
		end
		return n
	end
	return clock
end

-- A client whose presses wait until the spec answers them.
local function new_client()
	local c = { presses = {}, open = {}, refuse = false }
	function c.keys(_, list, done)
		if c.refuse then
			return false
		end
		local p = { list = list, done = done }
		table.insert(c.presses, p)
		table.insert(c.open, p)
		return true
	end
	-- Answers the oldest open press.
	function c.answer(result)
		local p = table.remove(c.open, 1)
		assert.is_not_nil(p, "a press to answer")
		p.done(result or { ok = true, kind = "ok" })
	end
	return c
end

local quiet = {}
for _, level in ipairs({ "debug", "info", "warn", "error" }) do
	quiet[level] = function() end
end

local function setup()
	local s = { clock = new_clock(), client = new_client(), ended = {} }
	s.holds = holds_mod.new({
		client = s.client,
		timer = s.clock.timer,
		now_ms = s.clock.now_ms,
		log = quiet,
		on_end = function(kind, info)
			table.insert(s.ended, { kind = kind, info = info })
		end,
	})
	return s
end

local function keys_of(s)
	local out = {}
	for i, p in ipairs(s.client.presses) do
		out[i] = p.list[1]
	end
	return out
end

describe("vz.holds", function()
	describe("volume", function()
		it("presses once at the start and again only when each press has answered", function()
			local s = setup()
			assert.is_true(s.holds:start("volume", "VOL_UP"))
			assert.same({ "VOL_UP" }, keys_of(s))
			s.clock.advance(1000)
			assert.equal(1, #s.client.presses, "nothing more while the press is unanswered")
			s.client.answer()
			assert.equal(2, #s.client.presses)
			s.client.answer()
			assert.equal(3, #s.client.presses)
			assert.equal("VOL_UP", s.holds:active("volume"))
			assert.equal(0, s.clock.armed(), "no repeating timer for volume")
		end)

		it("ends at the stop once the press in flight has answered, with the steps the TV took", function()
			local s = setup()
			s.holds:start("volume", "VOL_DOWN")
			s.client.answer()
			s.client.answer()
			s.clock.advance(300)
			assert.is_true(s.holds:stop("volume", "STOP_VOL_DOWN"))
			assert.is_nil(s.holds:active("volume"))
			assert.equal(0, #s.ended, "on_end waits for the press in flight")
			s.client.answer()
			assert.equal(3, #s.client.presses, "no press after the stop")
			assert.equal(1, #s.ended)
			assert.equal("volume", s.ended[1].kind)
			assert.same({ key = "VOL_DOWN", steps = 3, ms = 300, reason = "stop" }, s.ended[1].info)
		end)

		it("stops itself after 50 steps", function()
			local s = setup()
			s.holds:start("volume", "VOL_UP")
			for _ = 1, 60 do
				if #s.client.open == 0 then
					break
				end
				s.client.answer()
			end
			assert.equal(50, #s.client.presses)
			assert.equal("cap_steps", s.ended[1].info.reason)
			assert.equal(50, s.ended[1].info.steps)
			assert.is_nil(s.holds:active("volume"))
		end)

		it("stops itself after 15 s", function()
			local s = setup()
			s.holds:start("volume", "VOL_UP")
			for _ = 1, 4 do
				s.clock.advance(4000)
				s.client.answer()
			end
			assert.equal(4, #s.client.presses, "the fourth answer came at 16 s: no fifth press")
			assert.equal("cap_time", s.ended[1].info.reason)
			assert.equal(4, s.ended[1].info.steps)
		end)

		it("ends when the TV does not take a press, without retrying it", function()
			local s = setup()
			s.holds:start("volume", "VOL_UP")
			s.client.answer()
			local failure = { ok = false, kind = "timeout" }
			s.client.answer(failure)
			assert.equal(2, #s.client.presses)
			assert.equal("failed", s.ended[1].info.reason)
			assert.equal(1, s.ended[1].info.steps)
			assert.equal(failure, s.ended[1].info.result)
		end)

		it("ends when the client takes no press", function()
			local s = setup()
			s.client.refuse = true
			assert.is_true(s.holds:start("volume", "VOL_UP"))
			assert.equal("failed", s.ended[1].info.reason)
			assert.is_nil(s.holds:active("volume"))
		end)

		it("ignores a duplicate start and lets another key replace the run", function()
			local s = setup()
			s.holds:start("volume", "VOL_UP")
			assert.is_false(s.holds:start("volume", "VOL_UP"))
			assert.equal(1, #s.client.presses)
			assert.is_true(s.holds:start("volume", "VOL_DOWN"))
			assert.equal("VOL_DOWN", s.holds:active("volume"))
			assert.equal(2, #s.client.presses, "the new run presses at once")
			s.client.answer() -- the old run's press
			assert.equal(1, #s.ended)
			assert.equal("replaced", s.ended[1].info.reason)
			assert.equal("VOL_UP", s.ended[1].info.key)
			s.client.answer() -- the new run's press
			assert.equal(3, #s.client.presses)
			assert.same({ "VOL_UP", "VOL_DOWN", "VOL_DOWN" }, keys_of(s))
		end)

		it("ends the run at a stop that names the other direction", function()
			local s = setup()
			s.holds:start("volume", "VOL_UP")
			assert.is_true(s.holds:stop("volume", "STOP_VOL_DOWN"))
			s.client.answer()
			assert.equal("stop", s.ended[1].info.reason)
			assert.is_false(s.holds:stop("volume"), "nothing left to stop")
		end)
	end)

	describe("nav", function()
		it("presses at once, then every 400 ms", function()
			local s = setup()
			s.holds:start("nav", "DOWN")
			assert.equal(1, #s.client.presses)
			s.client.answer()
			s.clock.advance(399)
			assert.equal(1, #s.client.presses)
			s.clock.advance(1)
			assert.equal(2, #s.client.presses)
			s.client.answer()
			s.clock.advance(400)
			assert.same({ "DOWN", "DOWN", "DOWN" }, keys_of(s))
		end)

		it("skips a repeat while the last press is unanswered, so no backlog builds", function()
			local s = setup()
			s.holds:start("nav", "UP")
			s.clock.advance(1200)
			assert.equal(1, #s.client.presses, "three repeats skipped")
			s.client.answer()
			s.clock.advance(400)
			assert.equal(2, #s.client.presses)
		end)

		it("stops at the release and presses nothing after it", function()
			local s = setup()
			s.holds:start("nav", "LEFT")
			s.client.answer()
			s.clock.advance(400)
			s.client.answer()
			assert.is_true(s.holds:stop("nav", "LEFT"))
			s.clock.advance(5000)
			assert.equal(2, #s.client.presses)
			assert.equal(0, s.clock.armed())
			assert.equal("stop", s.ended[1].info.reason)
			assert.equal(2, s.ended[1].info.steps)
		end)

		it("stops itself after 10 s without a release", function()
			local s = setup()
			s.holds:start("nav", "RIGHT")
			for _ = 1, 40 do
				if #s.client.open > 0 then
					s.client.answer()
				end
				s.clock.advance(400)
			end
			assert.equal("cap_time", s.ended[1].info.reason)
			assert.equal(25, #s.client.presses, "one at 0 ms and one per 400 ms before 10 s")
			assert.is_nil(s.holds:active("nav"))
			assert.equal(0, s.clock.armed())
		end)

		it("ends when a press is not taken", function()
			local s = setup()
			s.holds:start("nav", "UP")
			s.client.answer({ ok = false, kind = "refused" })
			s.clock.advance(2000)
			assert.equal(1, #s.client.presses)
			assert.equal("failed", s.ended[1].info.reason)
		end)

		it("runs beside a volume hold", function()
			local s = setup()
			s.holds:start("nav", "UP")
			s.holds:start("volume", "VOL_UP")
			assert.equal("UP", s.holds:active("nav"))
			assert.equal("VOL_UP", s.holds:active("volume"))
		end)
	end)

	describe("stop_all and destroy", function()
		it("stop_all ends every run with its reason", function()
			local s = setup()
			s.holds:start("nav", "UP")
			s.holds:start("volume", "VOL_UP")
			s.client.answer() -- nav's press
			s.client.answer() -- volume's first press: its second goes out
			assert.is_true(s.holds:stop_all("off"))
			assert.equal(1, #s.ended, "volume waits for its press in flight")
			s.client.answer()
			assert.equal(2, #s.ended)
			assert.equal(3, #s.client.presses)
			assert.equal("off", s.ended[1].info.reason)
			assert.equal("off", s.ended[2].info.reason)
			assert.is_false(s.holds:stop_all("off"))
		end)

		it("destroy ends everything without on_end, and nothing starts afterwards", function()
			local s = setup()
			s.holds:start("nav", "UP")
			s.holds:start("volume", "VOL_UP")
			s.holds:destroy()
			s.client.answer()
			s.client.answer()
			s.clock.advance(5000)
			assert.equal(2, #s.client.presses)
			assert.equal(0, #s.ended)
			assert.is_false(s.holds:start("nav", "DOWN"))
		end)
	end)

	it("refuses a kind it does not know", function()
		local s = setup()
		assert.has_error(function()
			s.holds:start("channel", "CH_UP")
		end)
		assert.has_error(function()
			s.holds:start("nav", nil)
		end)
	end)

	it("keeps going when on_end raises", function()
		local s = setup()
		local h = holds_mod.new({ client = s.client, timer = s.clock.timer, now_ms = s.clock.now_ms, log = quiet,
			on_end = function() error("boom") end })
		h:start("nav", "UP")
		h:stop("nav")
		s.client.answer()
		assert.is_true(h:start("nav", "DOWN"))
	end)
end)
