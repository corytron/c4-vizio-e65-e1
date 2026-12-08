-- The state poll of the SmartCast client (docs/smartcast-client-design.md
-- §2.2, issue #2). The TV pushes nothing (R§9.3, ET F16), so everything the
-- driver knows about it comes from these reads, at cadences each with a
-- stated reason (the owner's minimise-polling rule; ET §8 and Q1):
--   ON_MS 10 s           while on: an outside power or input change shows
--                        within about 10 s;
--   STANDBY_MS 30 s      while off (Quick Start answers power_mode in
--                        standby, R§1.8): a remote or cast power-on shows
--                        within half a minute; also while the power state
--                        is unknown but the TV answers;
--   UNREACHABLE_MS 60 s  while silent (Eco off, unplugged, moved): a TV
--                        switched on by hand is found within a minute, and
--                        every request still has its own deadline;
--   FAST_MS 1 s          for FAST_WINDOW_MS (15 s) after poller:kick(),
--                        which the driver calls after any command, so the
--                        read-back of what it changed shows at once (ET §8
--                        "inside a sequence");
--   RETRY_MS 5 s         after a first failed tick: ET P14 calls the TV
--                        Not Answering only after two failed polls 5 s
--                        apart, never on one.
-- The next tick is timed from the end of the last one, so a slow TV slows
-- the poll down instead of stacking it up; the client keeps one request in
-- flight anyway.
-- A failed tick is one whose read got no answer: it timed out or found no
-- route, or it answered no_host while the client's own verdict is that its
-- last transfer got no answer (client:reachable() false). vz.address
-- withholds the address of a TV that stopped answering until its identity
-- answers again, so the read cannot go out, which is no answer either; this
-- is how an Eco set that went silent at power-off becomes unreachable here
-- (power nil) instead of staying On for ever. A no_host with no such verdict
-- (no address yet, a start) says nothing about the TV and is no failure.
--
-- Power transitions (hardware 2026-12-06): an E65 mutes itself while it
-- shuts down (mute read true a second after POWER_OFF) and comes back up on
-- its last physical input (an app input such as cast does not survive
-- standby). Neither is a change anyone made, so:
--   - while ctx.settling() is true (the driver wires it to vz.power: a
--     Control4 ON or OFF in flight, from its receipt until the OFF is
--     confirmed, or until the ON's settle, Input Switch Delay (s) after the
--     TV read on when the driver woke it), a mute or input read that differs
--     from state() is not taken: state() keeps the value Control4 last heard
--     and on_change stays silent. The first read after the transition takes
--     the real value, so a difference is reported once it has settled (after
--     an OFF the TV is off and nothing keyed is read, so nothing is);
--   - the first input taken after the TV came on (power read 1 after a 0 or
--     nil, outside Control4 too) is reported with the cause "power_on": where
--     the TV came up, not a choice someone made at the TV (the driver passes
--     it to vz.tvproxy as no outside change, so Input Changed Outside
--     Control4 does not fire; INPUT_CHANGED and Input Changed still tell the
--     truth). Volume, the app and the list are read and reported as ever.
--
-- Each tick (contract §2.2; R§9.4 for what each read costs):
--   - power_mode, always (no token needed, R§0);
--   - when it reads on and the client is paired: current_input, then volume,
--     then mute; current_app every APP_EVERY-th (3rd) such tick; input_list
--     every INPUTS_EVERY-th (30th) such tick, on the first one after the TV
--     came on, while no list is known, and in the same tick when the
--     current input is not in the list (once per unknown value, so an input
--     the list never names does not refetch it every tick).
-- The per-on-tick counter starts again at 0 each time the TV comes on and
-- at every poller:start(), so the first keyed round reads everything.
-- A read the firmware lacks (kind not_found, R§1.3) is not asked again
-- until poller:start() runs again (ET T10). A keyed read answered
-- requires_pairing ends the tick's keyed reads (the client reports the lost
-- token once, on_auth_lost); while the token stays refused only one round
-- of keyed reads goes out an hour, to see whether it works again (ET L4,
-- §9: "stop keyed traffic; keep the token; hourly check").
--
-- current_input answers the input's fixed NAME ("HDMI-1"), or "CAST" /
-- "SMARTCAST" for the app input (R§5), so it is matched to a cname through
-- the input list by proto.parse_current_input (cname, name or label;
-- "SMARTCAST" reads as "cast"). One the list does not name is reported as
-- its own text folded the way the fixed names relate to the cnames
-- ("HDMI-1" -> "hdmi1"), which matches deviceinfo's cnames (R§0) wherever
-- the names follow that pattern. (Without parse_current_input in vz.proto,
-- the poller matches cname or name ignoring case, then folds the same way.)
--
-- API (contract §2.2):
--   local poller = require("vz.poller").new(ctx)
--   ctx.client     a vz.client (required); ctx.proto, ctx.timer, ctx.now_ms,
--                  ctx.log as vz.client takes them
--   ctx.settling   function() -> true while a power transition is in flight
--                  (optional; see "Power transitions")
--   poller:start(), poller:stop(), poller:kick()
--   poller:learned(field, value)   input, volume or mute read by another
--     module (tvproxy's read-back): the last value read, no on_change
--   poller:state() -> a copy of { power = bool|nil, input = cname|nil,
--     volume = 0..100|nil, mute = bool|nil, app = {...}|nil,
--     inputs = {...}|nil, reachable = bool|nil, last_ok_ms }
--     reachable is nil until the first verdict, true after any answer
--     (whatever its kind), false after FAILURES_UNREACHABLE (2) ticks in a
--     row without one (timeouts, refused connections), when power becomes
--     nil too (unknown, never Off without evidence: ET P14). The other
--     fields keep the last value read.
--   poller.on_change(fn(field, new, old, cause))   setter (dot or colon
--     call); called once for each field of state() but last_ok_ms that
--     changed (tables compared by content); cause is "power_on" for the
--     first input taken after the TV came on, else nil
-- start() sends the first read at once (call it from OnDriverLateInit or
-- later: the client's deadline is a C4:SetTimer, which the SDK says not to
-- call during OnDriverInit [SDK 34_timer/_1-SetTimer]). stop() cancels the
-- timer and ignores any answer still on its way.

local poller = {}

poller.ON_MS = 10000
poller.STANDBY_MS = 30000
poller.UNREACHABLE_MS = 60000
poller.FAST_MS = 1000
poller.FAST_WINDOW_MS = 15000
poller.RETRY_MS = 5000
poller.FAILURES_UNREACHABLE = 2
poller.APP_EVERY = 3
poller.INPUTS_EVERY = 30
poller.AUTH_RECHECK_MS = 3600000

-- The fields of state() that on_change reports.
poller.FIELDS = { "power", "input", "volume", "mute", "app", "inputs", "reachable" }

-- No answer from the TV.
local TRANSPORT = { timeout = true, unreachable = true }

-- The client's own kinds that say nothing about the TV (nothing was sent,
-- or the request was ended on this side).
local LOCAL = { no_host = true, unpaired = true, refused = true, cancelled = true, superseded = true,
	dropped = true, error = true }

-- Keyed reads stop for this tick on these.
local END_KEYED = { requires_pairing = true, unpaired = true, no_host = true, cancelled = true }

-- The proto function behind each read.
local READS = {
	power = "power_mode",
	input = "current_input",
	volume = "volume",
	mute = "mute",
	app = "current_app",
	inputs = "input_list",
}

local methods = {}
methods.__index = methods

local function same(a, b, depth)
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" or (depth or 0) > 8 then
		return false
	end
	for k, v in pairs(a) do
		if not same(v, b[k], (depth or 0) + 1) then
			return false
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function set_field(self, field, value, cause)
	local old = self._state[field]
	if same(old, value) then
		return
	end
	self._state[field] = value
	local fn = self._on_change
	if type(fn) == "function" then
		local ok, err = pcall(fn, field, value, old, cause)
		if not ok then
			self._log.error("vizio poller: on_change(%s) failed: %s", field, tostring(err))
		end
	end
end

local function guarded(fn, ...)
	if type(fn) ~= "function" then
		return nil
	end
	local ok, value = pcall(fn, ...)
	if ok then
		return value
	end
	return nil
end

local function parse_mute(value)
	if type(value) == "boolean" then
		return value
	end
	if type(value) == "number" then
		return value ~= 0
	end
	if type(value) ~= "string" then
		return nil
	end
	local v = value:lower()
	if v == "on" or v == "true" then
		return true
	elseif v == "off" or v == "false" then
		return false
	end
	return nil
end

local function parse_volume(value)
	local n = tonumber(value)
	if n == nil or n ~= n then
		return nil
	end
	n = math.floor(n + 0.5)
	if n < 0 then
		n = 0
	elseif n > 100 then
		n = 100
	end
	return n
end

-- The cname of the input whose cname or fixed name is `raw`, or nil.
local function resolve(inputs, raw)
	if type(raw) ~= "string" or type(inputs) ~= "table" then
		return nil
	end
	local want = raw:lower()
	for _, entry in ipairs(inputs) do
		if type(entry) == "table" and type(entry.cname) == "string" then
			if entry.cname:lower() == want or (type(entry.name) == "string" and entry.name:lower() == want) then
				return entry.cname
			end
		end
	end
	return nil
end

local function normalize(raw)
	if raw == nil then
		return nil
	end
	local s = (tostring(raw):lower():gsub("[^%w]", ""))
	if s == "" then
		return nil
	end
	return s
end

local function now(self)
	return self._now()
end

local function paired(self)
	local client = self._client
	if type(client.paired) == "function" then
		return client:paired()
	end
	return false
end

-- Whether a read got no answer from the TV (see the header): a transport
-- failure, or no_host while the client's last transfer got no answer.
local function no_answer(self, r)
	if TRANSPORT[r.kind] then
		return true
	end
	if r.kind ~= "no_host" then
		return false
	end
	local client = self._client
	return type(client.reachable) == "function" and guarded(client.reachable, client) == false
end

-- Whether a mute or input read that differs from state() waits for the end
-- of a power transition (see the header).
local function held(self, field, value)
	if same(self._state[field], value) or guarded(self._settling) ~= true then
		return false
	end
	self._log.debug("vizio poller: %s read %s during a power transition: not taken yet", field, tostring(value))
	return true
end

local function auth_lost(self)
	local client = self._client
	if type(client.auth_lost) == "function" then
		return client:auth_lost()
	end
	return false
end

-- The next tick's delay (see the header for the reasons).
local function cadence(self)
	local ms
	if self._failures > 0 and self._failures < poller.FAILURES_UNREACHABLE then
		ms = poller.RETRY_MS
	elseif self._state.reachable == false then
		ms = poller.UNREACHABLE_MS
	elseif self._state.power == true then
		ms = poller.ON_MS
	else
		ms = poller.STANDBY_MS
	end
	if now(self) < self._fast_until and poller.FAST_MS < ms then
		ms = poller.FAST_MS
	end
	return ms
end

local tick -- below

local function cancel_timer(self)
	if self._timer_h then
		pcall(self._timer_h.Cancel, self._timer_h)
		self._timer_h = nil
	end
	self._due = nil
end

local function schedule(self, ms)
	cancel_timer(self)
	local gen = self._gen
	self._due = now(self) + ms
	self._timer_h = self._timer.set_timer(ms, function()
		if gen ~= self._gen or not self._running then
			return
		end
		self._timer_h = nil
		self._due = nil
		tick(self)
	end)
end

local function end_tick(self)
	self._ticking = false
	if not self._running then
		return
	end
	schedule(self, cadence(self))
end

-- The TV answered (any kind but the client's local ones).
local function answered(self)
	self._failures = 0
	self._state.last_ok_ms = now(self)
	set_field(self, "reachable", true)
end

local function failed(self, r)
	self._failures = self._failures + 1
	self._log.debug("vizio poller: no answer (%s), %d in a row", tostring(r.kind), self._failures)
	if self._failures >= poller.FAILURES_UNREACHABLE then
		set_field(self, "reachable", false)
		set_field(self, "power", nil)
	end
	end_tick(self)
end

-- Sends the read for `field`; cb(result) runs only while this run of the
-- poller is still the current one.
local function read(self, field, cb)
	local gen = self._gen
	local built, desc = pcall(self._proto[READS[field]])
	if not built or type(desc) ~= "table" then
		self._log.error("vizio poller: proto.%s: %s", READS[field], tostring(desc))
		return cb({ ok = false, kind = "refused", detail = tostring(desc) })
	end
	local queued = self._client:request(desc, function(r)
		if gen ~= self._gen or not self._running then
			return
		end
		cb(type(r) == "table" and r or { ok = false, kind = "error" })
	end)
	if queued == false then
		-- A stopped client takes nothing and calls nothing back: end the
		-- tick here rather than wait for ever.
		cb({ ok = false, kind = "cancelled", detail = "client stopped" })
	end
end

-- The current input of a current_input answer, against the known list:
-- cname, raw value, and whether the list names that cname. Through
-- proto.parse_current_input when vz.proto has it (it also matches labels
-- and reads "SMARTCAST" as the cast input), else by cname or fixed name,
-- then the folded text (see the header).
local function input_of(self, r)
	local proto = self._proto
	local inputs = self._state.inputs
	local cname, raw
	if type(proto.parse_current_input) == "function" then
		local ok, c, value = pcall(proto.parse_current_input, r, inputs)
		if ok then
			cname, raw = c, value
		end
	else
		raw = guarded(proto.value_of, r)
		if raw ~= nil then
			raw = tostring(raw)
		end
		cname = resolve(inputs, raw) or normalize(raw)
	end
	local listed = false
	if cname ~= nil and type(inputs) == "table" then
		for _, entry in ipairs(inputs) do
			if type(entry) == "table" and entry.cname == cname then
				listed = true
				break
			end
		end
	end
	return cname, raw, listed
end

-- Sets state.input from the current_input answer read this tick.
-- `after_list`: the list was read this tick, so an input it does not name
-- is not worth another list read until the value changes.
local function commit_input(self, after_list)
	local r = self._input_result
	self._input_result = nil
	if r == nil then
		return
	end
	local cname, raw, listed = input_of(self, r)
	if cname == nil then
		return
	end
	if after_list and not listed then
		self._unknown_checked = raw
	end
	if held(self, "input", cname) then
		return
	end
	local cause = nil
	if self._came_on then
		self._came_on = nil
		cause = "power_on"
	end
	set_field(self, "input", cname, cause)
end

local function apply(self, field, r)
	local proto = self._proto
	if field == "input" then
		self._input_result = r
	elseif field == "volume" then
		local v
		if type(proto.parse_volume) == "function" then
			v = parse_volume(guarded(proto.parse_volume, r))
		else
			v = parse_volume(guarded(proto.value_of, r))
		end
		if v ~= nil then
			set_field(self, "volume", v)
		end
	elseif field == "mute" then
		local m
		if type(proto.parse_mute) == "function" then
			m = guarded(proto.parse_mute, r)
		else
			m = parse_mute(guarded(proto.value_of, r))
		end
		if type(m) == "boolean" and not held(self, "mute", m) then
			set_field(self, "mute", m)
		end
	elseif field == "app" then
		set_field(self, "app", guarded(proto.parse_current_app, r))
	end
end

-- After the keyed reads: the input list when it is due or needed, then
-- the current input.
local function finish_keyed(self)
	local need = self._fetch_inputs
	if not need and self._input_result ~= nil then
		local cname, raw, listed = input_of(self, self._input_result)
		if cname ~= nil and not listed and self._unknown_checked ~= raw then
			need = true
		end
	end
	if not need or self._unsupported.inputs then
		commit_input(self, false)
		return end_tick(self)
	end
	read(self, "inputs", function(r)
		if r.ok then
			answered(self)
			local list = guarded(self._proto.parse_inputs, r)
			if type(list) == "table" then
				set_field(self, "inputs", list)
			end
		elseif no_answer(self, r) then
			commit_input(self, false)
			return failed(self, r)
		elseif not LOCAL[r.kind] then
			answered(self)
			if r.kind == "not_found" then
				self._unsupported.inputs = true
				self._log.info("vizio poller: this firmware has no input list read")
			end
		end
		commit_input(self, r.ok)
		end_tick(self)
	end)
end

local function run_steps(self, steps, i)
	local field = steps[i]
	if field == nil then
		return finish_keyed(self)
	end
	if self._unsupported[field] then
		return run_steps(self, steps, i + 1)
	end
	read(self, field, function(r)
		if r.ok then
			answered(self)
			apply(self, field, r)
			return run_steps(self, steps, i + 1)
		end
		if no_answer(self, r) then
			commit_input(self, false)
			return failed(self, r)
		end
		if not LOCAL[r.kind] then
			answered(self)
		end
		if END_KEYED[r.kind] then
			commit_input(self, false)
			return end_tick(self)
		end
		if r.kind == "not_found" then
			self._unsupported[field] = true
			self._log.info("vizio poller: this firmware has no %s read", READS[field])
		end
		return run_steps(self, steps, i + 1)
	end)
end

-- The TV reads on: the keyed reads, when paired (or once an hour while the
-- TV refuses the token, ET L4).
local function keyed_reads(self)
	if not paired(self) then
		if not auth_lost(self) then
			return end_tick(self)
		end
		local t = now(self)
		if self._auth_probe_ms == nil then
			self._auth_probe_ms = t
			return end_tick(self)
		end
		if t - self._auth_probe_ms < poller.AUTH_RECHECK_MS then
			return end_tick(self)
		end
		self._auth_probe_ms = t
		self._log.info("vizio poller: the token was refused; checking once whether it works again")
	else
		self._auth_probe_ms = nil
	end
	local n = self._on_count
	self._on_count = n + 1
	local steps = { "input", "volume", "mute" }
	if n % poller.APP_EVERY == 0 then
		steps[#steps + 1] = "app"
	end
	self._fetch_inputs = (n % poller.INPUTS_EVERY == 0) or self._state.inputs == nil
	self._input_result = nil
	run_steps(self, steps, 1)
end

tick = function(self)
	if not self._running or self._ticking then
		return
	end
	self._ticking = true
	read(self, "power", function(r)
		if r.ok then
			answered(self)
			local power = guarded(self._proto.parse_power, r)
			if power ~= nil then
				if power == true and self._state.power ~= true then
					self._on_count = 0
					self._came_on = true
				end
				set_field(self, "power", power)
			end
			if power == true then
				return keyed_reads(self)
			end
			return end_tick(self)
		end
		if no_answer(self, r) then
			return failed(self, r)
		end
		if not LOCAL[r.kind] then
			-- The TV answered, but not with a power state (a firmware that
			-- wants a key for it, a 404, a body that does not parse).
			answered(self)
			self._log.debug("vizio poller: power_mode answered %s", tostring(r.kind))
		end
		end_tick(self)
	end)
end

-- Public methods -----------------------------------------------------------

function methods:start()
	if self._running then
		return
	end
	self._running = true
	self._gen = self._gen + 1
	self._ticking = false
	self._failures = 0
	self._on_count = 0
	self._unknown_checked = nil
	self._unsupported = {}
	tick(self)
end

function methods:stop()
	if not self._running then
		return
	end
	self._running = false
	self._gen = self._gen + 1
	self._ticking = false
	cancel_timer(self)
end

-- Fast mode: ticks FAST_MS apart for the next FAST_WINDOW_MS. A tick in
-- progress schedules its successor at the fast cadence when it ends;
-- otherwise the waiting tick is brought forward to FAST_MS from now.
function methods:kick()
	self._fast_until = now(self) + poller.FAST_WINDOW_MS
	if not self._running or self._ticking then
		return
	end
	if self._due == nil or self._due - now(self) > poller.FAST_MS then
		schedule(self, poller.FAST_MS)
	end
end

function methods:state()
	local out = {}
	for k, v in pairs(self._state) do
		out[k] = v
	end
	return out
end

-- What another module read from the TV itself (vz.tvproxy's read-back of a
-- switch, a level or a mute it set): taken as the last value read, without
-- on_change (that module told Control4 already), so the next poll compares
-- with it. Without it a change at the TV back to the value the poll last
-- saw, right after Control4 switched away from it, was never told (tvsim
-- I3, #54).
function methods:learned(field, value)
	if field == "input" or field == "volume" or field == "mute" then
		self._state[field] = value
	end
end

function methods:running()
	return self._running
end

local default_timer = {
	set_timer = function(ms, fn) return C4:SetTimer(ms, fn) end,
}

local function default_now()
	return C4:GetTime()
end

function poller.new(ctx)
	ctx = ctx or {}
	assert(type(ctx.client) == "table", "vz.poller needs ctx.client (a vz.client)")
	local self = setmetatable({}, methods)
	self._client = ctx.client
	self._proto = ctx.proto or require("vz.proto")
	self._log = ctx.log or require("common.log")
	self._timer = ctx.timer or default_timer
	self._now = ctx.now_ms or default_now
	self._settling = ctx.settling
	self._state = { reachable = nil, last_ok_ms = nil }
	self._running = false
	self._gen = 0
	self._ticking = false
	self._failures = 0
	self._fast_until = 0
	self._on_count = 0
	self._unsupported = {}
	self.on_change = function(a, b)
		if a == self then
			a = b
		end
		self._on_change = a
	end
	return self
end

return poller
