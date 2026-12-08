-- vz.tvproxy: the `tv` proxy on binding 5001 (docs/v1-design.md section 6,
-- D13, D14, D16, D19, D21; docs/research/02-control4-tv-proxy.md, R02,
-- sections 3, 4, 7, 8 and 10; issue #2).
--
-- Commands (R02 section 3): every name of the union arrives in
-- received(cmd, params), from ReceivedFromProxy(5001, ...) (API
-- 25_proxy/_5-ReceivedFromProxy.md), and ends in one of these:
--   power    ON and OFF go to vz.power (power:on("proxy"), power:off("proxy")),
--            which owns the power sequence, the held OFF and the deadlines;
--   input    SET_INPUT is checked against the fixed map (vz.inputs) and
--            handed to power:held_input(binding, cname): true means power
--            keeps it for after the power-on and its Input Switch Delay (last
--            one wins); false means the TV is on and settled, and this module
--            switches at once (PUT current_input by CNAME with a fresh
--            HASHVAL, read back, one retry: vz.client set);
--   key      a vz.keys press (navigation, menu, transport, digits as ASCII,
--            D19), at most PRESS_MAX_PENDING waiting, the rest dropped;
--   hold     START_VOL_*, SET_VOL_UP and the d-pad's START_* through vz.holds
--            (D14), ended by their STOP_* or the cap;
--   volume   PULSE_VOL_* folded into runs of at most PULSE_RUN_MAX steps
--            (opposite directions cancel, EC4 R8); SET_VOLUME_LEVEL written
--            through vz.client set with the coalescing key "volume", so the
--            newest level replaces a waiting one (D16, EC4 R7);
--   mute     MUTE_ON and MUTE_OFF by PUT /audio/volume/mute where the TV has
--            it, else the discrete keys (5,3)/(5,2), read back with one
--            correction; MUTE_TOGGLE reads the mute and writes the opposite
--            (the toggle key (5,4) only when the read fails);
--   refused  what the TV cannot do (tone D19, tuner, input cycling T14, keys
--            it lacks): a debug line and Last Action (T9);
--   logged   SET_DEFAULT_INPUT, GET_DEFAULT_INPUT (T15), DISCONNECT_OUTPUT,
--            CONNECT_OUTPUT (T16), EMIT_*, SET_UP_DOWN_SWAP, the STOP_ of a
--            START_ that holds nothing: a debug line only;
--   unknown  any other name: a debug line only (T10).
-- PASSTHROUGH is unwrapped once and handled as its PASSTHROUGH_COMMAND (T25).
-- Nothing ever sends (4,17) or (11,2) (D21): no table here names them, and
-- vz.proto.key_command refuses them whatever reaches it.
--
-- While the TV is off or not answering, keys, steps and holds are refused
-- at once with a reason (EC4 R22), and mute too (mute is inert in standby,
-- EC4 R9). While a Control4 ON is still bringing the TV up ("starting": an
-- ON received less than POWER_EXPECT_MS ago and no power-on seen yet), the
-- newest SET_VOLUME_LEVEL and MUTE_ON/OFF are kept and written once the TV
-- reports on (T8); keys, steps and holds are refused. When power:held_input
-- answers nothing (nil) or there is no power object, this module decides
-- itself: switch at once only while the TV is on and no ON or OFF it routed
-- is still under way.
--
-- Polling: poller:kick() (1 s polls for 15 s) after ON, OFF and SET_INPUT
-- only, whose results take the TV seconds to reach; volume, mute and keys
-- are answered by this module's own read-back (one GET), which costs far
-- fewer requests than 15 s of fast polls (the owner's minimise-polling rule).
--
-- Notifications (R02 section 4; TVN 29_tv_protocol_notifications/), sent
-- with C4:SendToProxy(5001, name, params) through ctx.send_to_proxy (API
-- 25_proxy/_6-SendToProxy.md: from binding 1000 up it is a NOTIFY; a table
-- even when empty, T20), and only ever from the TV's own answers, never as
-- the echo of a command (T4, T7, T13, T23):
--   ON, OFF                 {}                     (TVN _9-ON.md, _8-OFF.md)
--   INPUT_CHANGED           { INPUT = binding id } (TVN _5-INPUTCHANGED.md)
--   VOLUME_LEVEL_CHANGED    { LEVEL, OUTPUT }      (TVN _11-VOLUMELEVELCHANGED.md)
--   MUTE_CHANGED            { MUTE = "True"|"False", OUTPUT }  (TVN _7-MUTECHANGED.md)
-- Parameter names follow Snap One's TV template (upper case), where the
-- pages disagree with it (`Level`, `output`), as R02 section 4 and the
-- contract say; the names of the parameters each command arrived with are
-- logged at debug level, so check K4/X3 shows what Director really sends.
-- OUTPUT echoes the output binding id the last volume or mute command
-- carried, else DEFAULT_OUTPUT (4000, the first audio output, D13).
-- Two paths reach a notification:
--   a change    notify_from_poll(field, new, old, outside) with new ~= old,
--               from vz.poller.on_change (or vz.power for power): sent only
--               when it differs from what the proxy was last told, so two
--               paths reporting one change send it once;
--   an answer   a read-back that answers a command (new == old, or this
--               module's own read-backs): always sent, so every command is
--               answered even when nothing changed (T23).
-- INPUT_CHANGED names the binding id the last SET_INPUT asked for when the
-- TV reports that input (an audio id gets an audio id back, AWOL A6), else
-- the video id; inputs with no binding (cast, usb, ...) get none (ET I7).
-- While the proxy was last told OFF, an INPUT_CHANGED waits and goes right
-- after the next ON (vz.power may hold the ON for its Power On Delay, D15);
-- an OFF keeps it for that ON. Unknown power (nil) sends nothing: never Off without
-- evidence (ET P14).
--
-- Outside changes (T18, ET I6, EC4 R16): a power or input change that no
-- Control4 command asked for fires "Turned On Outside Control4", "Turned
-- Off Outside Control4" or "Input Changed Outside Control4" through
-- ctx.fire. The caller's `outside` argument decides when given; otherwise
-- this module decides from its own record of the ON, OFF and SET_INPUT it
-- routed (an expectation per field, POWER_EXPECT_MS / INPUT_EXPECT_MS long,
-- consumed by the first matching report). The first report after a start
-- (nothing told yet) is never outside (T76). The room is never driven.
--
-- Guidelines met (docs/c4-av-guidelines.md): T2 (one queue: vz.client), T3,
-- T4, T6, T7, T8, T9, T10, T11, T12, T13, T14, T15, T16, T17, T18, T20, T22
-- (any order, duplicates fold in power, holds and the coalescing queue),
-- T23, T24 (SET_INPUT alone reaches power, which may power the TV on), T25,
-- T73, T99 (volume works whenever it arrives; nothing assumed about who the
-- room's end point is), T101 (an ON the TV cannot obey sends no ON),
-- T103 (TV-only functions stay programming commands, vz.programming).
--
-- API (contract section 7):
--   local tvproxy = require("vz.tvproxy").new(ctx)
--   ctx.client          vz.client (request, set, keys)
--   ctx.poller          vz.poller (state, kick); optional
--   ctx.power           vz.power (on, off, held_input; colon calls)
--   ctx.inputs          a vz.inputs object; default vz.inputs.new with the
--                       poller's input list
--   ctx.holds           a vz.holds object; default vz.holds.new on the client
--   ctx.send_to_proxy   fn(binding, name, params); default C4:SendToProxy
--   ctx.last_action     fn(text); or ctx.rows with rows:last_action(text)
--   ctx.fire            fn(event_name); or ctx.programming with :fire(name)
--   ctx.on_readback     fn(field, value): a value this module read itself
--                       (input cname, volume, mute), for rows and variables
--   ctx.on_bindings     fn(why): a hint that the proxy started or a page
--                       loaded, so the Inputs row may be read again (T104)
--   ctx.timer, ctx.now_ms, ctx.log, ctx.proto, ctx.keys
--   tvproxy:received(cmd, params)               -> what it did (string)
--   tvproxy:notify_from_poll(field, new, old, outside) -> true if sent
--   tvproxy:answer(field, value)                -> notify_from_poll(field, value, value, false)
--   tvproxy:switch_input(v, why, done)          switch now (binding, cname or
--                                               label); done(ok, result)
--   tvproxy:register(dispatch)                  every name of binding 5001
--   tvproxy:told()                              { power, input, volume, mute }
--   tvproxy:reset()                             forget learned TV facts (flat mute)
--   tvproxy:hold_ended(kind, info)              for a ctx.holds made elsewhere: its on_end
--   tvproxy:stop()
-- SendToProxy is not called before a notification is due, which happens
-- only from poll changes and read-backs, so never during OnDriverInit (API
-- 25_proxy/_6-SendToProxy.md); the default vz.holds arms C4:SetTimer only
-- while a button is held (API 34_timer/_1-SetTimer.md).

local num = require("common.num")
local inputs_mod = require("vz.inputs")

local tvproxy = {}

tvproxy.BINDING = 5001
tvproxy.DEFAULT_OUTPUT = 4000      -- the first audio output (D13; TVEV _0-HEADER.md)

-- The proxy's own variables for the level and the mute, as the house's
-- OS 3.4.3 Director numbers them (read in Composer, 2026-12-06; the TV
-- proxy documents no ids). After an in-place driver update Director re-adds
-- them at 0 while the proxy keeps the level it last took, and it drops a
-- note equal to that level, so the variable stays 0 (#23, hardware). So
-- after the first note of each field (level, mute, input) the driver reads
-- that variable back [API 36_variable/_5-GetDeviceVariable.md] and, where it
-- differs, sends a step off and then the real value: once per field per
-- load, each from its own first note, since the mute and the input may be
-- told long after the level (held through a power-on and its Input Switch
-- Delay, up to 10 s, #45). A field the proxy already holds right gets
-- nothing. The wait is SYNC_CHECK_MS while the load is young (the first
-- poll's notes, a Director still re-adding the variables), and only
-- SYNC_LATE_MS, time for the proxy to take that one note, for a field first
-- told after another field's check has run: so a late mute or input is
-- right within about 15 s of the power-on (docs/tvsim-model.md, I3).
tvproxy.VAR_VOLUME = 1002
tvproxy.VAR_MUTE = 1008
tvproxy.VAR_INPUT = 1003
tvproxy.SYNC_CHECK_MS = 5000
tvproxy.SYNC_LATE_MS = 2000
-- an ON's deadline moved for a late wake (30 s from receipt, #46) + D15's
-- Power On Delay (30 s max) + margin (#56)
tvproxy.POWER_EXPECT_MS = 70000
tvproxy.INPUT_EXPECT_MS = 60000    -- a held input waits for the power-on and Input Switch Delay (10 s max)
tvproxy.PENDING_AUDIO_MS = 60000   -- a level or mute kept for a TV that is starting
tvproxy.PULSE_RUN_MAX = 8          -- ET T12, EC4 R8: one KEYLIST of at most 8 steps
tvproxy.PRESS_MAX_PENDING = 3      -- key presses in flight or waiting; more are dropped
tvproxy.INPUT_SETTLE_MS = 1500     -- the input PUT returns before the switch ends (R01 section 5)
tvproxy.MUTE_KEY_SETTLE_MS = 300   -- a mute key, then its read-back
tvproxy.TEXT_MAX = 40              -- Composer cuts rows at about 40 characters (R02 section 13.1)
tvproxy.FLAT_MUTE_PATH = "/audio/volume/mute" -- R01 section 6, VZA section 31

tvproxy.EVENTS = {
	turned_on = "Turned On Outside Control4",
	turned_off = "Turned Off Outside Control4",
	input = "Input Changed Outside Control4",
}

-- Command tables --------------------------------------------------------------

-- A pulse -> the vz.keys name it presses (R02 section 3, R01 section 4).
local PRESS = {
	UP = "UP", DOWN = "DOWN", LEFT = "LEFT", RIGHT = "RIGHT", ENTER = "OK",
	MENU = "MENU", SETTINGS = "MENU", BACK = "BACK", CANCEL = "BACK", INFO = "INFO",
	EXIT = "EXIT", HOME = "HOME",
	-- The E65 has no guide: Navigator's and the remotes' Guide opens
	-- SmartCast Home; Input presses the TV's input key, which opens its input
	-- picker on screen rather than cycling blindly (T14, R01 section 4).
	-- Owner, 2026-12-06 (#24).
	-- Navigator's Input button sends TV_VIDEO (owner's phone, 2026-12-06).
	GUIDE = "HOME", PULSE_INPUT = "INPUT_NEXT", TV_VIDEO = "INPUT_NEXT",
	PLAY = "PLAY", PAUSE = "PAUSE", STOP = "STOP", SCAN_FWD = "FF", SCAN_REV = "REW",
	SKIP_FWD = "NEXT", SKIP_REV = "PREV",
	-- No tuner (T17), but the channel keys act inside apps (R01 section 4).
	PULSE_CH_UP = "CH_UP", PULSE_CH_DOWN = "CH_DOWN", RECALL = "CH_PREV",
	PULSE_ASPECT_RATIO = "PIC_SIZE", CLOSED_CAPTION = "CC", CLOSED_CAPTIONED = "CC",
}
for d = 0, 9 do
	PRESS["NUMBER_" .. d] = "DIGIT_" .. d -- ASCII digits (D19, R01 section 4)
end
tvproxy.PRESS = PRESS

-- The number pad's other keys, typed as ASCII characters.
tvproxy.CHARS = { STAR = "*", POUND = "#", DASH = "-", HYPHEN = "-" }

-- START_<x> ... STOP_<x> that repeat (D14): the d-pad's four directions.
tvproxy.HELD_NAV = { UP = "UP", DOWN = "DOWN", LEFT = "LEFT", RIGHT = "RIGHT" }

-- START_<x> that press once (a repeated select, back, menu, channel or seek
-- overshoots); their STOP_<x> is logged.
tvproxy.START_ONCE = {
	ENTER = "OK", MENU = "MENU", SETTINGS = "MENU", BACK = "BACK", CANCEL = "BACK", INFO = "INFO",
	EXIT = "EXIT", HOME = "HOME", GUIDE = "HOME", CH_UP = "CH_UP", CH_DOWN = "CH_DOWN", SCAN_FWD = "FF", SCAN_REV = "REW",
}

-- The Navigator button bar's input buttons (driver.xml <transports>, #24):
-- each switches the TV straight to that input, as SET_INPUT would.
tvproxy.INPUT_BUTTONS = { INPUT_HDMI1 = 1000, INPUT_HDMI2 = 1001, INPUT_HDMI3 = 1002, INPUT_HDMI4 = 1003 }

tvproxy.VOLUME_STEP = { PULSE_VOL_UP = 1, PULSE_VOL_DOWN = -1 }
tvproxy.VOLUME_HOLD = { START_VOL_UP = "VOL_UP", START_VOL_DOWN = "VOL_DOWN", SET_VOL_UP = "VOL_UP",
	SET_VOL_DOWN = "VOL_DOWN" }
tvproxy.VOLUME_STOP = { STOP_VOL_UP = true, STOP_VOL_DOWN = true }
tvproxy.MUTE = { MUTE_ON = true, MUTE_OFF = false, MUTE_TOGGLE = "toggle" }

-- Logged, nothing sent, no Last Action (T15, T16; EC4 R15). The first three
-- also tell ctx.on_bindings that the Inputs row may be read again (the
-- proxy's start, a page load, a binding change: AWOL's E2 and E5).
tvproxy.LOG_ONLY = {
	GET_DEFAULT_INPUT = "bindings", SET_DEFAULT_INPUT = "bindings", BINDING_CHANGE_ACTION = "bindings",
	DISCONNECT_OUTPUT = true, CONNECT_OUTPUT = true, EMIT_CODE = true, EMIT_MACRO = true,
	SET_UP_DOWN_SWAP = true,
}

-- Refused with a trace, by reason (T9, T14, T17).
tvproxy.REFUSED = {
	INPUT_TOGGLE = "input_cycle",
	PAGE_UP = "no_key", PAGE_DOWN = "no_key", START_PAGE_UP = "no_key",
	START_PAGE_DOWN = "no_key", PIP = "no_key", PVR = "no_key", RECORD = "no_key",
	PROGRAM_A = "no_key", PROGRAM_B = "no_key", PROGRAM_C = "no_key", PROGRAM_D = "no_key",
	SET_CHANNEL = "tuner", TUNE_UP = "tuner", TUNE_DOWN = "tuner", PRESET_UP = "tuner",
	PRESET_DOWN = "tuner", SET_PRESET = "tuner", SEARCH_UP = "tuner", SEARCH_DOWN = "tuner",
	START_SEARCH_UP = "tuner", START_SEARCH_DOWN = "tuner",
}

-- Tone, loudness and balance in every form (D19: programming commands only).
local TONE_WORDS = { "BASS", "TREBLE", "BALANCE", "LOUDNESS" }

local TEXTS = {
	input_cycle = "Not sent: TV inputs are set directly",
	tuner = "Not sent: the TV has no tuner",
	tone = "Not sent: tone is a programming command",
	off = "Not sent: the TV is off",
	offline = "Not sent: the TV is not answering",
	starting = "Not sent: the TV is starting",
	no_level = "Not sent: no volume level given",
	no_input = "Not switched: no input given",
}

-- Helpers ---------------------------------------------------------------------

local Proxy = {}
Proxy.__index = Proxy

local function cut(text)
	text = tostring(text)
	if #text > tvproxy.TEXT_MAX then
		return string.sub(text, 1, tvproxy.TEXT_MAX)
	end
	return text
end

local function squash(key)
	return (string.gsub(string.upper(tostring(key)), "[ _]", ""))
end

-- A parameter by name, matched upper-cased without spaces and underscores
-- ("INPUT", "Input Binding ID", "InputBindingID"), most wanted first; of two
-- keys that squash alike the first in sorted order wins. Ported from
-- corytron/c4-awolvision-driver@e6b117d src/awol_ltv3500/projector/proxy.lua
-- (param), the owner's own code.
local function param(params, ...)
	if type(params) ~= "table" then
		return nil
	end
	local names = {}
	for k in pairs(params) do
		if type(k) == "string" then
			names[#names + 1] = k
		end
	end
	table.sort(names)
	for _, want in ipairs({ ... }) do
		for _, k in ipairs(names) do
			if squash(k) == want then
				return params[k]
			end
		end
	end
	return nil
end

-- The names of a command's parameters, sorted, never their values.
local function key_names(params)
	local names = {}
	if type(params) == "table" then
		for k in pairs(params) do
			names[#names + 1] = tostring(k)
		end
	end
	table.sort(names)
	return table.concat(names, ", ")
end

local function whole(v)
	local n = num.finite(v)
	if n == nil or n ~= math.floor(n) then
		return nil
	end
	return n
end

local function now(self)
	local ok, t = pcall(self._now)
	return ok and tonumber(t) or 0
end

-- obj:name(...) under pcall: ok, a, b. A missing method is ok = false.
local function call(self, what, obj, name, ...)
	local fn = type(obj) == "table" and obj[name] or nil
	if type(fn) ~= "function" then
		self._log.debug("vizio tvproxy: %s is not available", what)
		return false
	end
	local ok, a, b = pcall(fn, obj, ...)
	if not ok then
		self._log.error("vizio tvproxy: %s failed: %s", what, tostring(a))
		return false
	end
	return true, a, b
end

local function trace(self, text)
	text = cut(text)
	if type(self._last_action) == "function" then
		local ok, err = pcall(self._last_action, text)
		if not ok then
			self._log.error("vizio tvproxy: last_action failed: %s", tostring(err))
		end
	elseif type(self._rows) == "table" then
		call(self, "rows:last_action", self._rows, "last_action", text)
	end
end

local function fire(self, event)
	self._log.debug("vizio tvproxy: event %s", event)
	if type(self._fire) == "function" then
		local ok, err = pcall(self._fire, event)
		if not ok then
			self._log.error("vizio tvproxy: fire(%s) failed: %s", event, tostring(err))
		end
	elseif type(self._programming) == "table" then
		call(self, "programming:fire", self._programming, "fire", event)
	end
end

local function readback(self, field, value)
	if type(self._on_readback) == "function" then
		local ok, err = pcall(self._on_readback, field, value)
		if not ok then
			self._log.error("vizio tvproxy: on_readback(%s) failed: %s", field, tostring(err))
		end
	end
end

local function notify(self, name, params)
	self._log.debug("vizio tvproxy: notify %s", name)
	local ok, err = pcall(self._send, tvproxy.BINDING, name, params or {})
	if not ok then
		self._log.error("vizio tvproxy: SendToProxy %s failed: %s", name, tostring(err))
		return false
	end
	return true
end

local function kick(self)
	if self._poller then
		call(self, "poller:kick", self._poller, "kick")
	end
end

local function poll_state(self)
	if not self._poller then
		return nil
	end
	local ok, st = call(self, "poller:state", self._poller, "state")
	if ok and type(st) == "table" then
		return st
	end
	return nil
end

-- The expectation of `field`, or nil when none or it ran out.
local function expected(self, field)
	local e = self._expect[field]
	if e and now(self) > e.until_ms then
		self._expect[field] = nil
		return nil
	end
	return e
end

local function expect(self, field, value, window)
	self._expect[field] = { value = value, until_ms = now(self) + window }
end

-- What the TV can take now: "on", "off", "starting", "offline" or
-- "unknown" (no verdict yet: the request is sent and the TV answers).
local function tv_state(self)
	local st = poll_state(self)
	local power = self._power_seen
	if st then
		if st.power ~= nil then
			power = st.power
		elseif st.reachable == false then
			power = nil
		end
	end
	if power == true then
		return "on"
	end
	local e = expected(self, "power")
	if e and e.value == true then
		return "starting"
	end
	-- A power-on vz.power runs that did not come through this module (a
	-- programming command, a resumed ON after an update).
	local ok, ps = call(self, "power:state", self._power, "state")
	if ok and type(ps) == "table" and (ps.phase == "waking" or ps.phase == "booting") then
		return "starting"
	end
	if st and st.reachable == false then
		return "offline"
	end
	if power == false then
		return "off"
	end
	return "unknown"
end

-- Calls into vz.client, each done(result) exactly once: a request the
-- client did not take (stopped, or a refused key whose own done comes
-- later) ends here at once, and the later done is ignored.
local function guarded_done(done)
	local settled = false
	return function(result)
		if settled then
			return
		end
		settled = true
		done(type(result) == "table" and result or { ok = false, kind = "error" })
	end
end

-- client:keys(list, done) and client:request(desc, done).
local function client_call(self, method, arg, done)
	local fin = guarded_done(done)
	local client = self._client
	local fn = type(client) == "table" and client[method] or nil
	if type(fn) ~= "function" then
		self._log.error("vizio tvproxy: no client for %s", method)
		return fin({ ok = false, kind = "error", detail = "no client" })
	end
	local ok, queued = pcall(fn, client, arg, fin)
	if not ok then
		self._log.error("vizio tvproxy: client:%s failed: %s", method, tostring(queued))
		return fin({ ok = false, kind = "error", detail = tostring(queued) })
	end
	if queued == false then
		return fin({ ok = false, kind = "refused", detail = "the client took nothing" })
	end
end

local function keys(self, list, done)
	client_call(self, "keys", list, done)
end

local function request(self, desc, done)
	client_call(self, "request", desc, done)
end

-- client:set(builder, read_desc, opts, done), the same way.
local function set(self, builder, read_desc, opts, done)
	local fin = guarded_done(done)
	local client = self._client
	if type(client) ~= "table" or type(client.set) ~= "function" then
		self._log.error("vizio tvproxy: no client for set")
		return fin({ ok = false, kind = "error", detail = "no client" })
	end
	local ok, queued = pcall(client.set, client, builder, read_desc, opts, fin)
	if not ok then
		self._log.error("vizio tvproxy: client:set failed: %s", tostring(queued))
		return fin({ ok = false, kind = "error", detail = tostring(queued) })
	end
	if queued == false then
		return fin({ ok = false, kind = "refused", detail = "the client took nothing" })
	end
end

-- A read's items from a vz.client set result, wrapped for vz.proto's parse
-- functions, only when they come from a read of the item (the first read
-- or the read-back), never from the PUT's own answer.
local function read_of(r)
	if type(r) ~= "table" or r.kind == "superseded" or r.verify ~= nil then
		return nil
	end
	if r.stage ~= "read" and r.stage ~= "verify" then
		return nil
	end
	return { ok = true, items = r.items, item = r.item }
end

local function parse_set(self, fn, r)
	local wrapped = read_of(r)
	if wrapped == nil then
		return nil
	end
	local ok, v = pcall(self._proto[fn], wrapped)
	if ok then
		return v
	end
	return nil
end

local function output_of(self, params)
	local id = whole(param(params, "OUTPUT", "OUTPUTBINDINGID", "OUTPUTID"))
	if id and id > 0 then
		self._output = id
	end
end

local function refuse(self, name, reason, text)
	self._log.debug("vizio tvproxy: %s refused (%s)", name, reason)
	trace(self, text or TEXTS[reason] or ("Not sent: " .. name))
	return "refused"
end

-- Notifications -----------------------------------------------------------------

local flush_on, write_level, write_mute, schedule_sync

-- Whether a reported change is an outside one (see the header).
local function outside_of(self, field, value, reference, explicit)
	local e = expected(self, field)
	local matched = e ~= nil and e.value == value
	if matched then
		self._expect[field] = nil
	end
	if explicit ~= nil then
		return explicit and true or false
	end
	if matched or reference == nil or reference == value then
		return false
	end
	return true
end

local function emit_input(self, cname, answer)
	if not answer and cname == self._told.input then
		return false
	end
	-- The binding the last SET_INPUT asked for answers it, once.
	local binding
	local a = self._asked
	if a and a.cname == cname then
		self._asked = nil
		if now(self) - a.at <= tvproxy.INPUT_EXPECT_MS then
			binding = a.binding
		end
	end
	self._told.input = cname
	binding = binding or inputs_mod.video_of(cname)
	if binding == nil then
		self._log.debug("vizio tvproxy: input %s has no binding; no INPUT_CHANGED", tostring(cname))
		return false
	end
	self._told.input_binding = binding
	local sent = notify(self, "INPUT_CHANGED", { INPUT = binding })
	schedule_sync(self, "input")
	return sent
end

local function input_note(self, cname, old, outside, answer)
	if type(cname) ~= "string" or cname == "" then
		return false
	end
	cname = string.lower(cname)
	local reference = old
	if reference == nil then
		reference = self._told.input
	elseif type(reference) == "string" then
		reference = string.lower(reference)
	end
	if outside_of(self, "input", cname, reference, outside) then
		fire(self, tvproxy.EVENTS.input)
	end
	if self._told.power == false then
		-- Held until the next ON (vz.power may hold it, D15), through an OFF.
		self._held_input = { cname = cname, answer = answer, at = now(self) }
		self._log.debug("vizio tvproxy: INPUT_CHANGED for %s held until the ON", cname)
		return false
	end
	return emit_input(self, cname, answer)
end

local function power_note(self, on, old, outside, answer)
	if on == nil then
		self._power_seen = nil
		return false
	end
	on = on and true or false
	self._power_seen = on
	local reference = old
	if reference == nil then
		reference = self._told.power
	end
	local is_outside = outside_of(self, "power", on, reference, outside)
	-- An explicit outside verdict is the caller's (vz.power's) decision that
	-- the truth changed: it goes even if the proxy was told the same last.
	if not answer and self._told.power == on and outside ~= true then
		return false
	end
	if is_outside then
		fire(self, on and tvproxy.EVENTS.turned_on or tvproxy.EVENTS.turned_off)
	end
	local sent = notify(self, on and "ON" or "OFF", {})
	self._told.power = on
	if on then
		flush_on(self)
	else
		-- the held INPUT_CHANGED stays for the next ON: the TV keeps its
		-- input through standby, and the poll notes only a change, so an
		-- input dropped here (a held ON cancelled, the TV off) would never
		-- reach the proxy (tvsim I3)
		self._pending = {}
		self._pulse_net = 0
		call(self, "holds:stop_all", self._holds, "stop_all", "off")
	end
	return sent
end

-- The log level for the proxy check's results: always, where the log has it.
local function loud(self)
	return self._log.always or self._log.info
end

-- The proxy's variables as Director holds them now: level (number or nil),
-- muted (boolean or nil).
function Proxy:proxy_values()
	local function read(id)
		if type(self._proxy_var) ~= "function" then
			return nil
		end
		local ok, v = pcall(self._proxy_var, id)
		return ok and v or nil
	end
	local level = tonumber(read(tvproxy.VAR_VOLUME))
	local input = tonumber(read(tvproxy.VAR_INPUT))
	local mute = read(tvproxy.VAR_MUTE)
	local muted = nil
	if mute ~= nil then
		muted = tostring(mute) == "1" or string.lower(tostring(mute)) == "true"
	end
	return level, muted, input
end

-- One field of the proxy check: where the proxy's variable differs from
-- what it was last told, tell it again. The proxy drops a value equal to the
-- one it last took (hardware, 2026-12-06), so a step off, the opposite or
-- "no input" goes first and makes the real value a change. True if it told.
local function mend(self, field)
	local level, muted, input = self:proxy_values()
	local told = self._told
	local out = self._output or tvproxy.DEFAULT_OUTPUT
	if field == "volume" then
		if told.volume == nil or level == nil or level == told.volume then
			return false
		end
		loud(self)("vizio tvproxy: the proxy holds volume %s, told %s: telling it again, one step off first",
			tostring(level), tostring(told.volume))
		local off = told.volume > 0 and told.volume - 1 or 1
		notify(self, "VOLUME_LEVEL_CHANGED", { LEVEL = off, OUTPUT = out })
		notify(self, "VOLUME_LEVEL_CHANGED", { LEVEL = told.volume, OUTPUT = out })
	elseif field == "mute" then
		if told.mute == nil or muted == nil or muted == told.mute then
			return false
		end
		loud(self)("vizio tvproxy: the proxy holds mute %s, told %s: telling it again, the opposite first",
			tostring(muted), tostring(told.mute))
		notify(self, "MUTE_CHANGED", { MUTE = told.mute and "False" or "True", OUTPUT = out })
		notify(self, "MUTE_CHANGED", { MUTE = told.mute and "True" or "False", OUTPUT = out })
	elseif field == "input" then
		if told.input_binding == nil or input == nil or input == told.input_binding then
			return false
		end
		-- "No input" first (0, what an update leaves), then the input: a
		-- change the proxy takes, and never a wrong input for a room.
		loud(self)("vizio tvproxy: the proxy holds input %s, told %s: telling it again, none first",
			tostring(input), tostring(told.input_binding))
		notify(self, "INPUT_CHANGED", { INPUT = 0 })
		notify(self, "INPUT_CHANGED", { INPUT = told.input_binding })
	else
		return false
	end
	return true
end

local function cancel_timer(t)
	if t ~= nil then
		pcall(function() t:Cancel() end)
	end
end

-- Once per field per load (#23, #45): after the first note of that field
-- ("volume", "mute" or "input"), compare the proxy's variable with what it
-- was told and tell it again where they differ. Each field has its own
-- check, so a mute or input first told after the level's check (held through
-- a power-on and its Input Switch Delay) is still checked; it waits
-- SYNC_CHECK_MS, or SYNC_LATE_MS once another field's check has run (see
-- VAR_VOLUME). After a nudge, one read SYNC_CHECK_MS after the newest logs
-- what the proxy holds.
schedule_sync = function(self, field)
	local armed = self._sync_armed
	if armed[field] or self._timer == nil or type(self._proxy_var) ~= "function" then
		return
	end
	armed[field] = true
	local timers = self._sync_timers
	local wait = self._sync_ran and tvproxy.SYNC_LATE_MS or tvproxy.SYNC_CHECK_MS
	timers[field] = self._timer.set_timer(wait, function()
		timers[field] = nil
		self._sync_ran = true
		if self._stopped or not mend(self, field) then
			return
		end
		cancel_timer(timers.after)
		timers.after = self._timer.set_timer(tvproxy.SYNC_CHECK_MS, function()
			timers.after = nil
			local l2, m2, i2 = self:proxy_values()
			loud(self)("vizio tvproxy: after telling it again the proxy holds volume %s, mute %s, input %s",
				tostring(l2), tostring(m2), tostring(i2))
		end)
	end)
end

local function volume_note(self, level, answer)
	level = num.int(level, 0, 100)
	if level == nil then
		return false
	end
	if not answer and level == self._told.volume then
		return false
	end
	self._told.volume = level
	local sent = notify(self, "VOLUME_LEVEL_CHANGED", { LEVEL = level, OUTPUT = self._output or tvproxy.DEFAULT_OUTPUT })
	schedule_sync(self, "volume")
	return sent
end

local function mute_note(self, muted, answer)
	if type(muted) ~= "boolean" then
		return false
	end
	if not answer and muted == self._told.mute then
		return false
	end
	self._told.mute = muted
	local sent = notify(self, "MUTE_CHANGED", { MUTE = muted and "True" or "False",
		OUTPUT = self._output or tvproxy.DEFAULT_OUTPUT })
	schedule_sync(self, "mute")
	return sent
end

-- Whether a SET_INPUT asked after the INPUT_CHANGED `held` was held names
-- another input (#41): that switch is under way and its answer (or, when it
-- fails, its read-back) tells the proxy the input, so the held note is stale.
-- Sent anyway, it would reach the proxy inside the newer command's power
-- window, just before that command's own input (tvsim I2: Power On Delay
-- released the first room's ON, and with it the answer to its SET_INPUT,
-- after a second room had selected the TV on another input).
local function overtaken(self, held)
	local a = self._asked
	if a == nil or a.cname == held.cname or held.at == nil or a.at < held.at
		or now(self) - a.at > tvproxy.INPUT_EXPECT_MS then
		return false
	end
	if a.held then
		-- a SET_INPUT power kept for a power-on overtakes only while power
		-- still holds it: a startup guard, a failed or a replaced ON drops
		-- it, and the held note is then the TV's input (tvsim I3, #54)
		local ok, st = call(self, "power:state", self._power, "state")
		return ok and type(st) == "table" and st.held_input == a.binding
	end
	return true
end

-- Right after an ON: the INPUT_CHANGED that waited (unless a newer SET_INPUT
-- overtook it), then the level and the mute kept while the TV was starting.
flush_on = function(self)
	local held = self._held_input
	self._held_input = nil
	if held and overtaken(self, held) then
		self._log.debug("vizio tvproxy: the held INPUT_CHANGED for %s is dropped: SET_INPUT %s overtook it",
			held.cname, tostring(self._asked.binding))
	elseif held then
		emit_input(self, held.cname, held.answer)
	end
	local pending = self._pending
	self._pending = {}
	if pending.at == nil or now(self) - pending.at > tvproxy.PENDING_AUDIO_MS then
		return
	end
	if pending.level ~= nil then
		write_level(self, pending.level)
	end
	if pending.mute ~= nil then
		write_mute(self, pending.mute)
	end
end

function Proxy:notify_from_poll(field, new, old, outside)
	if self._stopped then
		return false
	end
	local answer = new == old and new ~= nil
	if field == "power" then
		return power_note(self, new, old, outside, answer)
	elseif field == "input" then
		return input_note(self, new, old, outside, answer)
	elseif field == "volume" then
		return volume_note(self, new, answer)
	elseif field == "mute" then
		return mute_note(self, new, answer)
	end
	return false
end

function Proxy:answer(field, value)
	return self:notify_from_poll(field, value, value, false)
end

-- Reads ------------------------------------------------------------------------

local function read_volume(self)
	if self._reading.volume then
		self._reading.volume_again = true
		return
	end
	self._reading.volume = true
	request(self, self._proto.volume(), function(r)
		self._reading.volume = false
		if self._stopped then
			return
		end
		local level = r.ok and self._proto.parse_volume(r) or nil
		if level ~= nil then
			readback(self, "volume", level)
			volume_note(self, level, true)
		else
			self._log.debug("vizio tvproxy: volume read-back failed (%s)", tostring(r.kind))
		end
		if self._reading.volume_again then
			self._reading.volume_again = false
			read_volume(self)
		end
	end)
end

local function read_mute(self)
	request(self, self._proto.mute(), function(r)
		if self._stopped then
			return
		end
		local muted = r.ok and self._proto.parse_mute(r) or nil
		if muted ~= nil then
			readback(self, "mute", muted)
			mute_note(self, muted, true)
		end
	end)
end

-- Input --------------------------------------------------------------------------

-- The cname a current_input answer names (r: an ok read).
local function current_cname(self, r)
	local ok, cname = pcall(self._proto.parse_current_input, r, self._inputs:tv_inputs())
	if ok and type(cname) == "string" then
		return string.lower(cname)
	end
	return nil
end

local function input_done(self, cname, id, result, done)
	if self._stopped then
		return
	end
	local label = inputs_mod.label(cname)
	if result.kind == "superseded" then
		self._log.debug("vizio tvproxy: input %s superseded by a newer one", cname)
	elseif result.ok then
		readback(self, "input", cname)
		local a = self._asked
		if a and a.id == id then
			input_note(self, cname, cname, false, true)
		end
		trace(self, "Input " .. self._inputs:describe(cname))
	else
		-- The truth the read-back showed goes to the proxy as a change
		-- (sent only if it differs from what it was told); a read-back of a
		-- Control4 command is never an outside change.
		local wrapped = read_of(result)
		local seen = wrapped and current_cname(self, wrapped)
		if seen then
			readback(self, "input", seen)
			input_note(self, seen, nil, false, false)
		end
		if result.kind == "unconfirmed" then
			trace(self, label .. " not confirmed by the TV")
		elseif result.kind == "timeout" or result.kind == "unreachable" then
			trace(self, label .. ": the TV is not answering")
		else
			trace(self, label .. " refused by the TV (" .. tostring(result.kind) .. ")")
		end
		self._log.info("vizio tvproxy: input %s not confirmed (%s, %s)", cname, tostring(result.kind),
			tostring(result.detail))
	end
	if type(done) == "function" then
		local ok, err = pcall(done, result.ok == true, result)
		if not ok then
			self._log.error("vizio tvproxy: switch_input done failed: %s", tostring(err))
		end
	end
end

-- Records the command (expectation and the binding asked for) and switches.
local function switch_now(self, cname, binding, done)
	self._seq = self._seq + 1
	local id = self._seq
	expect(self, "input", cname, tvproxy.INPUT_EXPECT_MS)
	self._asked = { cname = cname, binding = binding, id = id, at = now(self) }
	local proto = self._proto
	set(self, function(hashval)
		return proto.set_input(cname, hashval)
	end, proto.current_input(), {
		key = "input",
		settle_ms = tvproxy.INPUT_SETTLE_MS,
		expect = function(_, r)
			return current_cname(self, r) == cname
		end,
	}, function(result)
		input_done(self, cname, id, result, done)
	end)
end

function Proxy:switch_input(v, why, done)
	if self._stopped then
		return false
	end
	local binding = whole(v)
	local cname, reason, c
	if binding and inputs_mod.cname_of(binding) then
		cname, reason, c = self._inputs:check(binding)
	else
		cname = inputs_mod.lookup(v)
		binding = cname and inputs_mod.video_of(cname)
		if binding then
			cname, reason, c = self._inputs:check(binding)
		else
			reason = "unmapped"
		end
	end
	if not cname then
		self._log.debug("vizio tvproxy: switch to %s refused (%s)", tostring(v), tostring(reason))
		trace(self, inputs_mod.reason_text(reason, v, c))
		if type(done) == "function" then
			pcall(done, false, { ok = false, kind = "refused", detail = reason })
		end
		return false
	end
	self._log.debug("vizio tvproxy: switching to %s (%s)", cname, tostring(why))
	switch_now(self, cname, binding, done)
	return true
end

local function set_input(self, name, params)
	local raw = param(params, "INPUT", "INPUTBINDINGID", "BINDINGID")
	local binding = whole(raw)
	if binding == nil then
		self._log.debug("vizio tvproxy: %s without an input binding id", name)
		trace(self, TEXTS.no_input)
		return "refused"
	end
	local cname, reason, c = self._inputs:check(binding)
	if not cname then
		self._log.debug("vizio tvproxy: SET_INPUT %d refused (%s)", binding, reason)
		trace(self, inputs_mod.reason_text(reason, binding, c))
		return "refused"
	end
	expect(self, "input", cname, tvproxy.INPUT_EXPECT_MS)
	self._seq = self._seq + 1
	self._asked = { cname = cname, binding = binding, id = self._seq, at = now(self) }
	kick(self)
	local ok, held = call(self, "power:held_input", self._power, "held_input", binding, cname)
	if not ok or held == nil then
		-- power said nothing (or there is none): switch at once only when
		-- the TV is on and no Control4 ON or OFF is still under way;
		-- otherwise power keeps the input, and with no power at all nothing
		-- can bring the TV up, so the input is refused.
		local state = tv_state(self)
		local busy = expected(self, "power") ~= nil
		if state == "on" and not busy then
			held = false
		elseif ok then
			held = true
		elseif state == "unknown" and not busy then
			held = false
		else
			self._asked = nil
			self._expect.input = nil
			return refuse(self, name, (state == "off" or state == "offline") and state or "starting")
		end
	end
	if held then
		self._asked.held = true
		self._log.debug("vizio tvproxy: SET_INPUT %d (%s) kept by power for after the power-on", binding, cname)
		return "input"
	end
	switch_now(self, cname, binding, nil)
	return "input"
end

-- Volume -------------------------------------------------------------------------

local flush_pulses

local function pulses_done(self, r)
	self._pulse_busy = false
	if self._stopped then
		return
	end
	if not r.ok then
		self._log.debug("vizio tvproxy: volume steps not taken (%s)", tostring(r.kind))
		trace(self, "Volume step not taken by the TV")
	end
	if self._pulse_net ~= 0 then
		return flush_pulses(self)
	end
	read_volume(self)
end

flush_pulses = function(self)
	local net = self._pulse_net
	self._pulse_net = 0
	if net == 0 then
		return
	end
	local n = math.min(math.abs(net), tvproxy.PULSE_RUN_MAX)
	if math.abs(net) > n then
		self._log.debug("vizio tvproxy: %d volume steps waiting; %d dropped", math.abs(net), math.abs(net) - n)
	end
	local key = net > 0 and "VOL_UP" or "VOL_DOWN"
	local list = {}
	for i = 1, n do
		list[i] = key
	end
	self._pulse_busy = true
	keys(self, list, function(r)
		pulses_done(self, r)
	end)
end

local function audio_refusal(self, name, state)
	if state == "off" or state == "offline" or state == "starting" then
		return refuse(self, name, state)
	end
	return nil
end

local function pulse(self, name, params)
	local refused = audio_refusal(self, name, tv_state(self))
	if refused then
		return refused
	end
	output_of(self, params)
	self._pulse_net = self._pulse_net + tvproxy.VOLUME_STEP[name]
	if not self._pulse_busy then
		flush_pulses(self)
	end
	return "volume"
end

local function level_done(self, level, r)
	if self._stopped or r.kind == "superseded" then
		return
	end
	local seen = parse_set(self, "parse_volume", r)
	if seen ~= nil then
		readback(self, "volume", seen)
		volume_note(self, seen, true)
	end
	if not r.ok then
		self._log.info("vizio tvproxy: volume %d not confirmed (%s)", level, tostring(r.kind))
		if r.kind == "unconfirmed" then
			trace(self, "Volume " .. level .. " not confirmed by the TV")
		else
			trace(self, "Volume not set (" .. tostring(r.kind) .. ")")
		end
	end
end

write_level = function(self, level)
	local proto = self._proto
	set(self, function(hashval)
		return proto.set_volume(level, hashval)
	end, proto.volume(), {
		key = "volume",
		expect = function(_, r)
			return proto.parse_volume(r) == level
		end,
	}, function(r)
		level_done(self, level, r)
	end)
end

local function set_level(self, name, params)
	local level = num.finite(param(params, "LEVEL", "VOLUMELEVEL", "VOLUME", "VALUE"))
	if level == nil then
		return refuse(self, name, "no_level")
	end
	level = math.floor(num.clamp(level, 0, 100) + 0.5)
	output_of(self, params)
	local state = tv_state(self)
	if state == "starting" then
		self._pending.level = level
		self._pending.at = now(self)
		self._log.debug("vizio tvproxy: volume %d kept until the TV is on", level)
		return "volume"
	end
	local refused = audio_refusal(self, name, state)
	if refused then
		return refused
	end
	write_level(self, level)
	return "volume"
end

-- Mute ---------------------------------------------------------------------------

-- PUT /audio/volume/mute {"MUTE": true|false}: absolute, one request, on
-- firmware whose API version has the flat volume family (R01 section 6, ET
-- F13; whether the E65 takes it is ET V9). vz.proto has no builder for it
-- yet, so the descriptor is built here in vz.proto's shape.
function tvproxy.flat_mute(want)
	return {
		name = "set_mute_flat",
		method = "PUT",
		path = tvproxy.FLAT_MUTE_PATH,
		body = { MUTE = want and true or false },
		json = want and '{"MUTE":true}' or '{"MUTE":false}',
		auth = true,
		key = "mute",
		idempotent = true,
	}
end

-- Answers from the flat mute route that mean "use the keys instead".
local FLAT_UNUSABLE = { not_found = true, invalid = true, failure = true, bad_json = true }

local function mute_done(self, want, r)
	if self._stopped or r.kind == "superseded" then
		return
	end
	local seen = parse_set(self, "parse_mute", r)
	if seen ~= nil then
		readback(self, "mute", seen)
		mute_note(self, seen, true)
	end
	if not r.ok then
		self._log.info("vizio tvproxy: mute %s not confirmed (%s)", tostring(want), tostring(r.kind))
		trace(self, (want and "Mute" or "Unmute") .. " not confirmed by the TV")
	end
end

local function mute_by_keys(self, want)
	local proto = self._proto
	set(self, function()
		return proto.key_command(want and "MUTE_ON" or "MUTE_OFF")
	end, proto.mute(), {
		key = "mute",
		absolute = true, -- one correction when the read-back disagrees (a key that toggled, R02 section 8.2)
		settle_ms = tvproxy.MUTE_KEY_SETTLE_MS,
		expect = function(_, r)
			return proto.parse_mute(r) == want
		end,
	}, function(r)
		mute_done(self, want, r)
	end)
end

write_mute = function(self, want)
	if self._flat_mute == false then
		return mute_by_keys(self, want)
	end
	local proto = self._proto
	set(self, function()
		return tvproxy.flat_mute(want)
	end, proto.mute(), {
		key = "mute",
		expect = function(_, r)
			return proto.parse_mute(r) == want
		end,
	}, function(r)
		if self._stopped then
			return
		end
		local put_ok = type(r.put) == "table" and r.put.ok == true
		if r.stage == "put" and FLAT_UNUSABLE[r.kind] then
			self._flat_mute = false
			self._log.info("vizio tvproxy: the TV has no usable %s (%s); mute goes by keys from now on",
				tvproxy.FLAT_MUTE_PATH, tostring(r.kind))
			return mute_by_keys(self, want)
		end
		if r.kind == "unconfirmed" and put_ok and self._flat_mute == nil then
			-- SUCCESS that changed nothing (SUCCESS is not proof, ET short
			-- answer 6): the route is not trusted until it has worked once.
			self._flat_mute = false
			self._log.info("vizio tvproxy: %s answered but the mute did not change; keys from now on",
				tvproxy.FLAT_MUTE_PATH)
			return mute_by_keys(self, want)
		end
		if r.ok and put_ok then
			self._flat_mute = true
		end
		mute_done(self, want, r)
	end)
end

local function toggle_mute(self)
	request(self, self._proto.mute(), function(r)
		if self._stopped then
			return
		end
		local muted = r.ok and self._proto.parse_mute(r) or nil
		if muted ~= nil then
			return write_mute(self, not muted)
		end
		self._log.debug("vizio tvproxy: mute unreadable (%s); the toggle key goes instead", tostring(r.kind))
		keys(self, { "MUTE_TOGGLE" }, function()
			if not self._stopped then
				read_mute(self)
			end
		end)
	end)
end

local function mute(self, name, params)
	local want = tvproxy.MUTE[name]
	output_of(self, params)
	local state = tv_state(self)
	if state == "starting" and want ~= "toggle" then
		self._pending.mute = want
		self._pending.at = now(self)
		self._log.debug("vizio tvproxy: %s kept until the TV is on", name)
		return "mute"
	end
	local refused = audio_refusal(self, name, state)
	if refused then
		return refused
	end
	if want == "toggle" then
		toggle_mute(self)
	else
		write_mute(self, want)
	end
	return "mute"
end

-- Keys and holds -------------------------------------------------------------------

local function press(self, name, key)
	local state = tv_state(self)
	if state == "off" or state == "offline" or state == "starting" then
		return refuse(self, name, state)
	end
	if self._presses >= tvproxy.PRESS_MAX_PENDING then
		self._log.debug("vizio tvproxy: %s dropped: %d presses already waiting", name, self._presses)
		return "dropped"
	end
	self._presses = self._presses + 1
	local shown = type(key) == "table" and (key.char or "?") or key
	keys(self, { key }, function(r)
		self._presses = math.max(0, self._presses - 1)
		if self._stopped then
			return
		end
		if not r.ok and r.kind ~= "dropped" then
			self._log.debug("vizio tvproxy: key %s not taken (%s)", tostring(shown), tostring(r.kind))
			trace(self, "Key " .. tostring(shown) .. " not taken (" .. tostring(r.kind) .. ")")
		end
	end)
	return "key"
end

local function hold(self, name, kind, key, params)
	local state = tv_state(self)
	if state == "off" or state == "offline" or state == "starting" then
		return refuse(self, name, state)
	end
	if kind == "volume" then
		output_of(self, params)
	end
	call(self, "holds:start", self._holds, "start", kind, key)
	return "hold"
end

local function release(self, name, kind)
	local ok, was = call(self, "holds:stop", self._holds, "stop", kind, name)
	if ok and was then
		return "release"
	end
	self._log.debug("vizio tvproxy: %s with no %s hold running", name, kind)
	return "logged"
end

-- A run of vz.holds ended (its on_end).
local function hold_ended(self, kind, info)
	if self._stopped or type(info) ~= "table" then
		return
	end
	local reason = info.reason
	if reason == "cap_steps" or reason == "cap_time" then
		trace(self, kind == "volume" and "Volume hold stopped at its limit" or "Hold stopped at its limit")
	elseif reason == "failed" then
		trace(self, "Hold stopped: the TV did not take a key")
	end
	if kind == "volume" and info.steps and info.steps > 0 then
		read_volume(self)
	end
end

-- Dispatch -------------------------------------------------------------------------

local function is_tone(name)
	for _, word in ipairs(TONE_WORDS) do
		if string.find(name, word, 1, true) then
			return true
		end
	end
	return false
end

local function key_label(name)
	return (string.gsub(string.gsub(name, "^START_", ""), "_", " "))
end

local function log_only(self, name, params)
	local what = tvproxy.LOG_ONLY[name]
	self._log.debug("vizio tvproxy: %s logged, nothing sent (parameters: %s)", name, key_names(params))
	if what == "bindings" and type(self._on_bindings) == "function" then
		local ok, err = pcall(self._on_bindings, name)
		if not ok then
			self._log.error("vizio tvproxy: on_bindings failed: %s", tostring(err))
		end
	end
	return "logged"
end

local function passthrough(self, params, depth)
	local inner
	local rest = {}
	if type(params) == "table" then
		for k, v in pairs(params) do
			if type(k) == "string" and string.upper(k) == "PASSTHROUGH_COMMAND" then
				inner = v
			else
				rest[k] = v
			end
		end
	end
	if depth > 0 or type(inner) ~= "string" or inner == "" or string.upper(inner) == "PASSTHROUGH" then
		self._log.debug("vizio tvproxy: PASSTHROUGH of %s ignored", tostring(inner))
		return "logged"
	end
	return self:received(inner, rest, depth + 1)
end

-- The room asked for the TV (ON, SET_INPUT): tell it the level and mute
-- again, so a room that had no volume device learns them. The proxy drops a
-- level equal to the one it last took (hardware, 2026-12-06), so the level
-- goes a step off first; the mute is told again only when muted, the
-- opposite first. Owner's Navigator slider read 0 without it (#29).
local function reannounce(self)
	local told = self._told
	local out = self._output or tvproxy.DEFAULT_OUTPUT
	if told.volume ~= nil then
		local off = told.volume > 0 and told.volume - 1 or 1
		notify(self, "VOLUME_LEVEL_CHANGED", { LEVEL = off, OUTPUT = out })
		notify(self, "VOLUME_LEVEL_CHANGED", { LEVEL = told.volume, OUTPUT = out })
	end
	if told.mute == true then
		notify(self, "MUTE_CHANGED", { MUTE = "False", OUTPUT = out })
		notify(self, "MUTE_CHANGED", { MUTE = "True", OUTPUT = out })
	end
end

local function power_command(self, name)
	local on = name == "ON"
	if on then
		reannounce(self)
	end
	expect(self, "power", on, tvproxy.POWER_EXPECT_MS)
	if not on then
		call(self, "holds:stop_all", self._holds, "stop_all", "off")
		self._pending = {}
		self._pulse_net = 0
	end
	kick(self)
	call(self, on and "power:on" or "power:off", self._power, on and "on" or "off", "proxy")
	return "power"
end

-- START_<x> and STOP_<x> of the d-pad, the keys that press once, volume,
-- and everything that ends logged or refused. nil when the name is none of
-- them.
local function start_stop(self, name, params)
	local verb, rest = "START", string.match(name, "^START_(.+)$")
	if rest == nil then
		verb, rest = "STOP", string.match(name, "^STOP_(.+)$")
	end
	if rest == nil then
		return nil
	end
	if tvproxy.HELD_NAV[rest] then
		if verb == "START" then
			return hold(self, name, "nav", tvproxy.HELD_NAV[rest], params)
		end
		return release(self, name, "nav")
	end
	if verb == "STOP" then
		-- The STOP_ of a START_ that held nothing (one press, refused, tone).
		self._log.debug("vizio tvproxy: %s logged, nothing held", name)
		return "logged"
	end
	if tvproxy.START_ONCE[rest] then
		return press(self, name, tvproxy.START_ONCE[rest])
	end
	return nil
end

local function route(self, name, params, depth)
	if name == "ON" or name == "OFF" then
		return power_command(self, name)
	elseif name == "SET_INPUT" then
		return set_input(self, name, params)
	elseif name == "PASSTHROUGH" then
		return passthrough(self, params, depth)
	elseif tvproxy.INPUT_BUTTONS[name] then
		return set_input(self, "SET_INPUT", { INPUT = tvproxy.INPUT_BUTTONS[name] })
	elseif tvproxy.LOG_ONLY[name] then
		return log_only(self, name, params)
	elseif tvproxy.VOLUME_STEP[name] then
		return pulse(self, name, params)
	elseif tvproxy.VOLUME_HOLD[name] then
		return hold(self, name, "volume", tvproxy.VOLUME_HOLD[name], params)
	elseif tvproxy.VOLUME_STOP[name] then
		return release(self, name, "volume")
	elseif name == "SET_VOLUME_LEVEL" then
		return set_level(self, name, params)
	elseif tvproxy.MUTE[name] ~= nil then
		return mute(self, name, params)
	elseif PRESS[name] then
		return press(self, name, PRESS[name])
	elseif tvproxy.CHARS[name] then
		return press(self, name, self._keys.char(tvproxy.CHARS[name]))
	end
	local reason = tvproxy.REFUSED[name]
	if reason == "no_key" then
		return refuse(self, name, reason, "Not sent: the TV has no " .. key_label(name) .. " key")
	elseif reason then
		return refuse(self, name, reason)
	end
	local did = start_stop(self, name, params)
	if did then
		return did
	end
	if is_tone(name) then
		return refuse(self, name, "tone")
	end
	self._log.debug("vizio tvproxy: %s is not a command this driver knows (parameters: %s)", name,
		key_names(params))
	return "unknown"
end

-- One proxy command, by its name as Director sends it. Returns what it
-- did: "power", "input", "key", "dropped", "hold", "release", "volume",
-- "mute", "logged", "refused" or "unknown".
function Proxy:received(cmd, params, depth)
	if self._stopped then
		return nil
	end
	if type(cmd) ~= "string" or cmd == "" then
		self._log.debug("vizio tvproxy: a command with no name")
		return "logged"
	end
	local name = string.upper(cmd)
	self._log.debug("vizio tvproxy: %s received (parameters: %s)", name, key_names(params))
	local ok, did = pcall(route, self, name, type(params) == "table" and params or {}, depth or 0)
	if not ok then
		self._log.error("vizio tvproxy: %s failed: %s", name, tostring(did))
		return "error"
	end
	return did
end

-- Every command of binding 5001 reaches received(), whatever its name
-- (common.dispatch looks the handler up by name; the table's fallback
-- answers every name).
function Proxy:register(dispatch)
	local handlers = dispatch.binding(tvproxy.BINDING)
	setmetatable(handlers, {
		__index = function(_, name)
			if type(name) ~= "string" then
				return nil
			end
			return function(_, params)
				return self:received(name, params)
			end
		end,
	})
	return handlers
end

function Proxy:told()
	local t = self._told
	return { power = t.power, input = t.input, volume = t.volume, mute = t.mute }
end

function Proxy:reset()
	self._flat_mute = nil
end

function Proxy:stop()
	if self._stopped then
		return
	end
	self._stopped = true
	local timers = self._sync_timers
	self._sync_timers = {}
	for _, t in pairs(timers) do
		cancel_timer(t)
	end
	call(self, "holds:destroy", self._holds, "destroy")
end

-- Construction ----------------------------------------------------------------------

local function default_send(binding, name, params)
	C4:SendToProxy(binding, name, params)
end

local function default_now()
	return C4:GetTime()
end

function tvproxy.new(ctx)
	ctx = ctx or {}
	local self = setmetatable({
		_client = ctx.client,
		_poller = ctx.poller,
		_power = ctx.power,
		_send = ctx.send_to_proxy or default_send,
		_last_action = ctx.last_action,
		_rows = ctx.rows,
		_fire = ctx.fire,
		_programming = ctx.programming,
		_on_readback = ctx.on_readback,
		_on_bindings = ctx.on_bindings,
		_now = ctx.now_ms or default_now,
		_timer = ctx.timer or { set_timer = function(ms, fn) return C4:SetTimer(ms, function() fn() end) end },
		_proxy_var = ctx.proxy_var,
		_log = ctx.log or require("common.log"),
		_proto = ctx.proto or require("vz.proto"),
		_keys = ctx.keys or require("vz.keys"),
		_told = {},
		_sync_armed = {},  -- the proxy check's fields armed in this load (#45)
		_sync_timers = {}, -- its pending timers: one per field, and "after"
		_sync_ran = false, -- a field's check has run: later fields wait SYNC_LATE_MS
		_expect = {},
		_pending = {},
		_reading = {},
		_asked = nil,
		_held_input = nil,
		_power_seen = nil,
		_output = nil,
		_flat_mute = nil,
		_pulse_net = 0,
		_pulse_busy = false,
		_presses = 0,
		_seq = 0,
		_stopped = false,
	}, Proxy)
	self._inputs = ctx.inputs or inputs_mod.new({
		tv_inputs = function()
			local st = poll_state(self)
			return st and st.inputs or nil
		end,
	})
	self._holds = ctx.holds or require("vz.holds").new({
		client = ctx.client,
		timer = ctx.timer,
		now_ms = ctx.now_ms,
		log = self._log,
		on_end = function(kind, info)
			hold_ended(self, kind, info)
		end,
	})
	return self
end

-- For a vz.holds made by the coordinator: its on_end calls this.
function Proxy:hold_ended(kind, info)
	return hold_ended(self, kind, info)
end

return tvproxy
