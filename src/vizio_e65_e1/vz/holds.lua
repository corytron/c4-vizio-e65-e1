-- vz.holds: held buttons as paced runs of single key presses
-- (docs/v1-design.md D14; issue #2).
--
-- The TV's API has no key hold that repeats: the official app sends only
-- KEYPRESS, and KEYDOWN/KEYUP are accepted but trigger no long-press
-- behaviour (R01 section 4; ET F12, T11). A Control4 hold (START_VOL_UP ...
-- STOP_VOL_UP, START_UP ... STOP_UP) therefore becomes a run of presses
-- that this module paces and bounds (D14, EC4 R6, T11):
--   volume  one step per answered request: the next press goes when the
--           previous one answered, so nothing piles up in the client's
--           queue; ended by the stop, by VOLUME_MAX_STEPS (50) steps or by
--           VOLUME_MAX_MS (15 s), whichever comes first;
--   nav     a press at once, then one every NAV_REPEAT_MS (400 ms); a tick
--           that finds the last press still unanswered sends nothing (no
--           backlog that keeps the cursor moving after the release, EC4
--           R19); ended by the stop or by NAV_MAX_MS (10 s).
-- A press the TV did not take (any result but ok) ends the run: a run never
-- retries and never hammers a TV that refuses or does not answer (ET
-- section 8: steps and keys are never retried). A START for the hold
-- already running is a duplicate and changes nothing (Director may send
-- commands twice, EC4 F16); a START of another key of the same kind
-- replaces the running hold. A STOP of the same kind ends the running hold
-- whatever its key says, since a hold that never stops is the worse failure
-- (the mismatch is logged). The caps stand until EC4 K9 shows that the stop
-- always arrives.
--
-- When a run ends, on_end(kind, info) runs once, after the last press in
-- flight has answered, so a read-back started there sees the final step:
--   info = { key = "VOL_UP", steps = <presses the TV took>, ms = <length>,
--            reason = "stop" | "cap_steps" | "cap_time" | "failed" |
--                     "replaced" | <the stop_all reason>,
--            result = <the failing press's result, for "failed"> }
--
-- Guidelines (docs/c4-av-guidelines.md): T11 (held pairs repeat until their
-- stop, with a cap), T12 (volume ramps START_VOL_*/STOP_VOL_*, SET_VOL_UP),
-- T73 (one command in flight, each waiting for its answer; no fast
-- repeating timer beyond the 400 ms the contract fixes, and only while a
-- button is held).
--
-- DriverWorks: none directly. Timers come through ctx.timer.set_timer(ms,
-- fn) -> handle with :Cancel() (default C4:SetTimer, API
-- 34_timer/_1-SetTimer.md; a timer is not armed in OnDriverInit), the clock
-- through ctx.now_ms() (default C4:GetTime, API 34_timer/_2-GetTime.md), the
-- presses through ctx.client:keys(list, done) (vz.client, which refuses the
-- forbidden keys through vz.proto.key_command).
--
-- API:
--   local holds = require("vz.holds").new({ client, timer, now_ms, log, on_end })
--   holds:start(kind, key)     kind "volume" | "nav", key a vz.keys name;
--                              true when a run started, false for a
--                              duplicate or after destroy(); raises on a bad kind
--   holds:stop(kind, key)      ends that kind's run (key only for the log);
--                              true when a run was running
--   holds:stop_all(reason)     ends every run, on_end reason = `reason`
--   holds:active(kind)         the running key of that kind, or nil
--   holds:destroy()            ends every run without on_end; nothing runs after

local holds = {}

holds.VOLUME_MAX_STEPS = 50
holds.VOLUME_MAX_MS = 15000
holds.VOLUME_GAP_MS = 0 -- D14: the next step goes as soon as the previous one answered
holds.NAV_REPEAT_MS = 400
holds.NAV_MAX_MS = 10000

local KINDS = { volume = true, nav = true }

local Holds = {}
Holds.__index = Holds

local function default_timer()
	return {
		set_timer = function(ms, fn)
			return C4:SetTimer(ms, function()
				fn()
			end)
		end,
	}
end

local function default_now()
	return C4:GetTime()
end

local function quiet_log()
	return require("common.log")
end

function holds.new(ctx)
	ctx = ctx or {}
	return setmetatable({
		_client = ctx.client,
		_timer = ctx.timer or default_timer(),
		_now = ctx.now_ms or default_now,
		_log = ctx.log or quiet_log(),
		_on_end = ctx.on_end,
		_runs = {},
		_destroyed = false,
	}, Holds)
end

local function cancel(run)
	if run.timer then
		pcall(run.timer.Cancel, run.timer)
		run.timer = nil
	end
end

-- Calls on_end once for a run that has ended and has no press in flight.
local function finish(self, run)
	if run.finished or run.in_flight then
		return
	end
	run.finished = true
	cancel(run)
	if self._runs[run.kind] == run then
		self._runs[run.kind] = nil
	end
	if run.silent or type(self._on_end) ~= "function" then
		return
	end
	local info = {
		key = run.key,
		steps = run.steps,
		ms = self._now() - run.started,
		reason = run.reason,
		result = run.failure,
	}
	local ok, err = pcall(self._on_end, run.kind, info)
	if not ok then
		self._log.error("vizio holds: on_end failed: %s", tostring(err))
	end
end

-- Ends a run: no press after this one; on_end once the press in flight
-- (if any) has answered.
local function halt(self, run, reason)
	if run.ended then
		return
	end
	run.ended = true
	run.reason = reason
	cancel(run)
	if self._runs[run.kind] == run then
		self._runs[run.kind] = nil
	end
	self._log.debug("vizio holds: %s hold of %s ended (%s) after %d step(s)", run.kind, run.key, reason, run.steps)
	finish(self, run)
end

local press -- below

-- The cap of a run, checked before each press: the reason it ends, or nil.
local function capped(self, run)
	if run.kind == "volume" then
		if run.steps >= holds.VOLUME_MAX_STEPS then
			return "cap_steps"
		end
		if self._now() - run.started >= holds.VOLUME_MAX_MS then
			return "cap_time"
		end
	elseif self._now() - run.started >= holds.NAV_MAX_MS then
		return "cap_time"
	end
	return nil
end

local function answered(self, run, result)
	run.in_flight = false
	if self._destroyed then
		return
	end
	if type(result) == "table" and result.ok then
		run.steps = run.steps + 1
	elseif not run.ended then
		run.failure = result
		self._log.debug("vizio holds: a %s press was not taken (%s); the hold ends", run.key,
			type(result) == "table" and tostring(result.kind) or "no result")
		return halt(self, run, "failed")
	end
	if run.ended then
		return finish(self, run)
	end
	if run.kind == "volume" then
		local why = capped(self, run)
		if why then
			return halt(self, run, why)
		end
		if holds.VOLUME_GAP_MS > 0 then
			run.timer = self._timer.set_timer(holds.VOLUME_GAP_MS, function()
				run.timer = nil
				if not run.ended and not self._destroyed then
					press(self, run)
				end
			end)
			return
		end
		return press(self, run)
	end
end

press = function(self, run)
	if run.ended or self._destroyed then
		return
	end
	local client = self._client
	if type(client) ~= "table" or type(client.keys) ~= "function" then
		self._log.error("vizio holds: no client to press %s", run.key)
		run.failure = { ok = false, kind = "error", detail = "no client" }
		return halt(self, run, "failed")
	end
	run.in_flight = true
	local ok, queued = pcall(client.keys, client, { run.key }, function(result)
		answered(self, run, result)
	end)
	if not ok then
		self._log.error("vizio holds: pressing %s failed: %s", run.key, tostring(queued))
		run.in_flight = false
		run.failure = { ok = false, kind = "error", detail = tostring(queued) }
		return halt(self, run, "failed")
	end
	if queued == false and run.in_flight then
		-- The client took nothing: it is stopped (no done ever comes) or it
		-- refused the key (its done comes later, kind "refused", and finds
		-- the run already over). Either way the run ends here.
		run.in_flight = false
		run.failure = { ok = false, kind = "refused", detail = "the client took no press" }
		return halt(self, run, "failed")
	end
end

-- Nav: one tick of the 400 ms repeat.
local function nav_tick(self, run)
	run.timer = nil
	if run.ended or self._destroyed then
		return
	end
	local why = capped(self, run)
	if why then
		return halt(self, run, why)
	end
	if not run.in_flight then
		press(self, run)
	else
		self._log.debug("vizio holds: %s still unanswered; this repeat is skipped", run.key)
	end
	if not run.ended then
		run.timer = self._timer.set_timer(holds.NAV_REPEAT_MS, function()
			nav_tick(self, run)
		end)
	end
end

function Holds:start(kind, key)
	if not KINDS[kind] then
		error("vz.holds: kind must be \"volume\" or \"nav\", got " .. tostring(kind), 2)
	end
	if self._destroyed then
		return false
	end
	if type(key) ~= "string" or key == "" then
		error("vz.holds: key must be a vz.keys name", 2)
	end
	local running = self._runs[kind]
	if running and running.key == key then
		self._log.debug("vizio holds: %s hold of %s already running; duplicate ignored", kind, key)
		return false
	end
	if running then
		halt(self, running, "replaced")
	end
	local run = { kind = kind, key = key, steps = 0, started = self._now() }
	self._runs[kind] = run
	self._log.debug("vizio holds: %s hold of %s starts", kind, key)
	press(self, run)
	if kind == "nav" and not run.ended then
		run.timer = self._timer.set_timer(holds.NAV_REPEAT_MS, function()
			nav_tick(self, run)
		end)
	end
	return true
end

function Holds:stop(kind, key)
	local run = self._runs[kind]
	if run == nil then
		return false
	end
	if key ~= nil and key ~= run.key then
		self._log.debug("vizio holds: stop for %s ends the %s hold of %s", tostring(key), kind, run.key)
	end
	halt(self, run, "stop")
	return true
end

function Holds:stop_all(reason)
	local any = false
	for _, kind in ipairs({ "volume", "nav" }) do
		local run = self._runs[kind]
		if run then
			halt(self, run, reason or "stopped")
			any = true
		end
	end
	return any
end

function Holds:active(kind)
	local run = self._runs[kind]
	return run and run.key or nil
end

function Holds:destroy()
	for _, kind in ipairs({ "volume", "nav" }) do
		local run = self._runs[kind]
		if run then
			run.silent = true
			run.in_flight = false
			halt(self, run, "destroyed")
		end
	end
	self._destroyed = true
end

return holds
