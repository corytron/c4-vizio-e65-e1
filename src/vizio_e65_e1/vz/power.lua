-- vz.power: the TV's power sequence (docs/v1-design.md D7, D12, D15 and §6,
-- issue #2). It turns Control4's ON and OFF into the discrete power keys, each
-- after a fresh power_mode read, wakes a silent TV with one bounded
-- Wake-on-LAN burst, holds a SET_INPUT that arrives during a power-on until
-- the TV reads on plus the dealer's Input Switch Delay, holds an OFF that
-- meets a boot until the TV takes it, and is the one place that decides the
-- power truth Control4 is told: the proxy's ON and OFF notifications, the
-- POWER variable, the power events and the Power State row.
--
-- Pattern ported from corytron/c4-awolvision-driver@e6b117d
-- src/awol_ltv3500/projector/power.lua, power_seq.lua and power_hold.lua (the
-- intent, the startup guard, the resume after an update, the hold of the
-- proxy ON) and docs/power-timing-design.md (PT1 to PT4, PE1 to PE7); the
-- functions mac() and seconds() below are ported from wol.lua (M.mac) and
-- delays.lua (seconds) of that commit. The TV is simpler than the projector:
-- power_mode answers 1 (on) or 0 (standby) without a token (R01 §3, ET F8),
-- so the truth is read, never inferred from reachability, except in Eco mode,
-- where a TV in standby is silent (ET F9, P3).
--
-- Sources (R02 = docs/research/02-control4-tv-proxy.md, ET =
-- docs/edge-cases-tv.md, EC4 = docs/edge-cases-control4.md, T = the rows of
-- docs/c4-av-guidelines.md):
--   R02 §9 (all of it): the table of §9.3 is what step_on, step_off and the
--     notifications below do; §9.4's two dealer delays (D15).
--   ET §3 P1 to P15 and §8 ("Power on 11/1, power off 11/0: retry only after
--     a fresh read shows the target not reached"; Wake-on-LAN "only inside a
--     Control4 ON that met silence"); §8's "inside a sequence: one read a
--     second, for at most the sequence's window".
--   EC4 L2 and T3 (an ON interrupted by an update is resumed until its
--     deadline), L11 and Q10 (an ON in the first 30 s after a Director start,
--     the TV off, is ignored), L13 (a TV found on at a start fires Turned On
--     Outside Control4 only when no ON was pending), R1 to R4, R17, R18, R22,
--     D1, D2, D4, D5.
-- Guidelines met (docs/c4-av-guidelines.md): T3 (ON and OFF handled), T4
--   and T23 (ON and OFF notified from the TV's own reads, never as an echo,
--   once per command answered), T5 (boot progress on the driver's own
--   surfaces: Status and state().phase), T18 (outside changes move only the
--   driver's rows, variable and events), T22 (commands in any order and
--   duplicated: they fold, the last one wins), T24 (a lone SET_INPUT while
--   off powers the TV on), T76 (starting sends nothing to the TV but reads),
--   T80 (Wake-on-LAN bounded, never confirming anything by itself), T101 (an
--   ON the TV cannot obey is reported with its reason, never pretended).
--   Departures (written down, each because the TV cannot do what Control4
--   expects): in Eco mode an OFF is confirmed only by the TV's silence (R02
--   §9.4, T4, T21); Power On Delay (s) holds the proxy ON after the TV reads
--   on (D15, the AWOL owner's request; the truth rows are never held).
--
-- DriverWorks calls, each through ctx so the spec runs without a controller
-- (SDK = ~/c4-tools/reference/docs-driverworks-api/source/includes/):
--   C4:SendWOL(mac) [32_serial_network_device/_22-SendWOL.md]: a magic packet
--     broadcast on the local network to port 9 (the port left out); it needs
--     the MAC, does not cross Wi-Fi and confirms nothing;
--   C4:SetTimer(ms, fn) and :Cancel() [34_timer/_1-SetTimer.md] (not during
--     OnDriverInit: nothing here sets a timer before start());
--   C4:GetTime() [34_timer/_2-GetTime.md]: milliseconds since the epoch, so a
--     persisted deadline still means something after an update;
--   C4:PersistGetValue, C4:PersistSetValue, C4:PersistDeleteValue
--     [26.5_persistence/_3-PersistGetValue.md, _4-PersistSetValue.md,
--     _2-PersistDeleteValue.md]: the pending ON and the last power state
--     seen, both unencrypted (no secret in either);
--   Properties[name] [24_properties/_1-Properties_table.md]: the two delays.
--
-- API (docs/v1-design.md §7):
--   local power = require("vz.power").new(ctx)
--   ctx.client       vz.client: client:request(desc, done) for power_mode
--                    reads, client:keys({ "POWER_ON" } | { "POWER_OFF" }, done),
--                    client:paired() and client:reachable() when it has them
--                    (required; reachable() false = its last transfer got no
--                    answer, so a no_host answer is vz.address withholding a
--                    TV that stopped answering: silence, not a missing address)
--   ctx.poller       vz.poller: poller:kick() when a sequence lands (optional)
--   ctx.address      address:macs() -> a list of MAC strings, or a table with
--                    wired / eth / wifi fields, or one string (optional)
--   ctx.rows         rows:set(name, text), rows:status(kind, detail),
--                    rows:last_action(text) (optional)
--   ctx.programming  programming:fire(event_name), programming:set_var(name,
--                    value) (optional)
--   ctx.notify       notify(name, params, info): the proxy notification, "ON"
--                    or "OFF" with {}; info = { on = bool, outside = bool,
--                    answer = bool }: outside is power's verdict that no
--                    Control4 command caused the change, answer that it
--                    answers a Control4 command (T23) and must go even when
--                    the proxy was told the same last (optional; wire it to
--                    vz.tvproxy: answer -> tvproxy:answer("power", on), else
--                    tvproxy:notify_from_poll("power", on, nil, outside))
--   ctx.fire_outside true: power also fires Turned On / Turned Off Outside
--                    Control4 itself; default false, because vz.tvproxy fires
--                    them from info.outside (one writer per event)
--   ctx.timer        { set_timer = function(ms, fn) -> handle with :Cancel() }
--                    called with a dot, as vz.client takes it; default
--                    C4:SetTimer
--   ctx.now_ms()     default C4:GetTime()
--   ctx.persist      persist:get(key), persist:set(key, value),
--                    persist:delete(key); default C4:Persist*Value
--   ctx.send_wol     function(mac); default C4:SendWOL(mac)
--   ctx.property     function(name) -> raw value; default Properties[name]
--   ctx.power_mode_setting  function() -> "eco" | "quickstart" | nil, the
--                    TV's Power Mode menu setting as last read (optional;
--                    any text containing "eco" reads as Eco)
--   ctx.log          common.log's shape; ctx.proto default require("vz.proto")
--
--   power:start(dit)        from OnDriverLateInit with its init type: reads
--                           only; resumes a pending ON, or an OFF whose key
--                           went (#41), after "DIT_UPDATING"
--   power:stop()            from OnDriverDestroyed: timers end, the pending
--                           command stays persisted (an update resumes it)
--   power:on(reason)        a Control4 ON (reason: "proxy", "programming", ...)
--   power:off(reason)       a Control4 OFF
--   power:held_input(binding, cname) -> true | false
--                           a SET_INPUT: true when power holds it (a power-on
--                           runs or is started by it, T24; the last one wins)
--                           and will hand it to on_settled; false when the TV
--                           is on and settled: the caller applies it now
--   power:on_settled(fn)    adds fn(binding | nil, info): called once per
--                           landed Control4 power-on, after power_mode read 1
--                           and, when this driver woke the TV, Input Switch
--                           Delay (s); binding is the held SET_INPUT's (the
--                           last one), nil when none was held. info = { reason
--                           = "turned_on" | "already_on" | "late", woke = bool,
--                           delay_ms = n, cname = the held SET_INPUT's cname
--                           as tvproxy passed it }. A power-on that fails drops the
--                           held input (Last Action says so).
--   power:observed(on, source)  the poller's power field: true, false, or nil
--                           (the poller says nil only after its own two
--                           failed ticks: silence); source default "poll"
--   power:property_changed(name, value) -> true when the property is one of
--                           power's two (logged; read again at the next ON)
--   power:takes_input()     the TV reads on and no power-on is running
--   power:state() -> { on = true | false | nil, phase = "idle" | "waking" |
--     "booting" | "settling" | "stopping", reason, held_input, reported (the
--     proxy was told ON last), intent = { kind, from, deadline, keys, wol,
--     landed } | nil }
--
-- The truth (state().on): true after a power_mode 1; false after a 0, after
-- silence that follows this driver's own POWER_OFF (Eco), after silence while
-- the truth was already false, or after silence while the TV's Power Mode
-- setting reads Eco (ET P3, P11); nil (Unknown) after confirmed silence
-- otherwise: never Off without evidence (ET P14). Silence is confirmed by
-- SILENT_CONFIRM reads in a row without an answer, or by the poller's nil.
-- A read counts as one without an answer when it timed out or found no
-- route (TRANSPORT); when it answered no_host while the client's last
-- transfer got no answer (client:reachable() false: vz.address withholds a
-- TV that stopped answering until its identity answers again, so nothing
-- can be sent, which is no answer either; a no_host with no such verdict is
-- a missing address, never silence); and, inside a Control4 OFF whose
-- POWER_OFF was answered while the Power Mode setting reads Eco, when it
-- answered a failure (ECO_FADING): an E65 in Eco answers power_mode with a
-- FAILURE for about 7 s while it shuts its network down, then goes silent
-- (hardware 2026-12-06), and the OFF is confirmed by that, as by silence.
-- Quick Start answers 0 and is untouched by this.
--
-- What Control4 is told, and when (R02 §4, §9.3; EC4 "What is safe to tell
-- Director"):
--   - ON or OFF to the proxy once per landed Control4 command (T23), and at
--     every change of the truth outside a command (display only: rooms ignore
--     unsolicited notifications, T18); the first state after start() always.
--   - Power On Delay (s): when this driver woke the TV, the proxy ON goes
--     that many seconds after the confirming read, and only with a read no
--     older than FRESH_MS still showing 1; it is cancelled, never sent late,
--     by a Control4 OFF (at receipt), by the TV reading off or going silent,
--     or by stop(). Powered On, POWER and Power State are never held (AWOL
--     PT1). A TV found on or turned on outside Control4 gets no hold (PT3).
--   - Events (docs/v1-design.md §5): Powered On and Powered Off at each
--     change of the truth between On and Standby; Turned On / Turned Off
--     Outside Control4 with them when no Control4 command of that direction
--     runs (fired here only with ctx.fire_outside; always passed as
--     info.outside with the notification, which is then forced); Power-On
--     Failed when a Control4 ON fails (a rule such as the
--     startup guard, or a later command replacing it, is no failure). At the
--     first state after start(), events fire only for a difference from the
--     last state persisted, and the outside ones only when no ON was pending
--     (EC4 L11, L13). While a command waits out the opposite key it replaced
--     (an OFF that met our own boot, an ON after an OFF's key), the transient
--     state it waits through is not announced (AWOL beta 2, E1).
--
-- Sequences (one intent at a time; a new command of the other direction
-- replaces it, the last one wins, ET P13, EC4 R2):
--   ON  - a read no older than FRESH_MS (2 s) shows 1: landed, nothing sent.
--       - It shows 0: POWER_ON, then a read every READ_MS; still 0
--         CONFIRM_MS after the key and on a fresh read: POWER_ON once more
--         (MAX_KEYS in all); the deadline DEADLINE_MS (20 s) from the ON's
--         receipt: Power-On Failed.
--       - Silent (or no address): once per ON, if a MAC is known, the
--         Wake-on-LAN burst (WOL_PACKETS rounds WOL_GAP_MS apart, each round
--         one packet to every MAC known, wired and Wi-Fi), then the reads go
--         on; once the TV answers, as above. Never on a timer outside an ON.
--         Not while the ON waits out a replaced OFF's key, and only on
--         silence one of the ON's own reads met, never on what the command
--         it replaced read (#42: an Eco TV's FAILURE counts as silence only
--         for the OFF it confirms, while the TV still shuts its network down;
--         D7's "if the API is silent"). The driver's client delivers a
--         no_host only once vz.address's identity check has answered
--         (driver.lua, #40, #43), so a TV not verified yet is no silence.
--       - A burst that went out less than WAKE_WINDOW_MS before the deadline
--         moves the deadline once to the end of that window, at most
--         DEADLINE_CAP_MS from receipt, persisted with the ON (#46: an Eco
--         boot after Wake-on-LAN plus one identity check; Power-On Failed
--         only for a TV still off then).
--       - In the first STARTUP_GUARD_MS after start("DIT_STARTUP"), an ON
--         that finds the TV off or silent is ignored (a rule, no event; EC4
--         Q10); one that finds it on lands.
--       - Landed: the proxy ON (or its hold), poller:kick(), then the settle:
--         Input Switch Delay (s) when this driver woke the TV, else at once,
--         then on_settled(held binding).
--       - A boot within LATE_ADOPT_MS after a failed ON that sent a key or a
--         Wake-on-LAN is that ON's: Powered On without the outside event, the
--         proxy ON at once, and the held input after the delay (AWOL PE25).
--   OFF - a fresh read shows 0 (or the truth is Standby and the TV is
--         silent): landed, nothing sent. It shows 1: POWER_OFF, the same
--         retry rule; landed at a read of 0 or at confirmed silence after the
--         key (Eco, "The truth" above for what counts as silence);
--         OFF_DEADLINE_MS: failed (Status, no event: the contract has no
--         Power-Off Failed), "stayed on" only if the TV last read 1, else "not
--         answering". Silence of unknown cause before any key: nothing sent,
--         nothing notified.
--       - An OFF that replaces an ON whose key or Wake-on-LAN went out waits
--         CONFIRM_MS from it for the boot: a read of 1 there gets POWER_OFF
--         as soon as the TV takes it (§6: held and sent, last one wins); 0 or
--         silence to the end of that wait lands it. An ON that replaces an
--         OFF whose key went out waits the same for the TV to reach standby.
--   Every key goes only right after a read no older than FRESH_MS that shows
--   the opposite state, and only from the answer that the read since the
--   previous key brought (contract §1.4; ET F8: on one firmware "power on"
--   toggled). A key already handed to the client is never recalled, and a
--   key still in flight passes from a replaced command to the one replacing
--   it, through any chain of replacements (#44): of the newcomer's own kind,
--   it is the newcomer's key (no second one within CONFIRM_MS); of the other
--   kind, it is the opposite key waited out.
--
-- Persisted (ctx.persist): PERSIST.INTENT, the pending Control4 ON ({ v,
-- kind, reason, received, deadline, input, cname, keys, key_at, wol, wol_at,
-- woke, extended }), or an OFF once its POWER_OFF was pressed ({ v, kind =
-- "off", reason, received, deadline, keys, key_at }, #41), epoch
-- milliseconds, deleted when it ends; an update resumes either until its
-- deadline (an OFF holds the mute and input reads and its outcome, never a
-- new key before CONFIRM_MS from the first). PERSIST.SEEN, the last power
-- state announced (true or false), compared once at start() and never
-- re-applied (EC4 T1, T6).
--
-- Never: sends the power toggle (11,2) (vz.proto refuses it anyway), a power
-- key without the fresh read, a Wake-on-LAN outside an ON that met silence or
-- more than one burst per ON, anything at start() but reads, a /pairing/
-- call; tells Control4 a state no read showed; fights a change made outside
-- Control4.

local M = {}

M.FRESH_MS = 2000           -- a power key goes only after a power_mode read this young (contract §1.4)
M.DEADLINE_MS = 20000       -- a Control4 ON's window from its receipt (D7)
M.OFF_DEADLINE_MS = 20000   -- a Control4 OFF's window from its receipt (as the ON's; ET P8 names none)
M.CONFIRM_MS = 10000        -- from a key to the one retry, and the wait for a replaced command's key (ET P5)
M.READ_MS = 1000            -- between a sequence's reads (ET §8: one read a second inside a sequence)
M.MAX_KEYS = 2              -- power keys per command: one and one retry after a fresh read (ET P5, §8)
M.WOL_PACKETS = 3           -- Wake-on-LAN rounds per ON (D7)
M.WOL_GAP_MS = 1000         -- between the rounds (D7)
M.STARTUP_GUARD_MS = 30000  -- an ON this soon after a Director start, the TV off, is ignored (D12, EC4 Q10)
M.SILENT_CONFIRM = 2        -- reads in a row without an answer before silence counts (ET P14: never one)
M.LATE_ADOPT_MS = 30000     -- a boot this soon after a failed ON is that ON's (AWOL PE25)
-- #46: an Eco boot after Wake-on-LAN (about 6 s, hardware 2026-12-06) plus one
-- identity check of the woken TV (vz/identity.lua: 3 s to connect)
M.WAKE_WINDOW_MS = 10000
M.DEADLINE_CAP_MS = 30000   -- #46: a deadline moved for a late wake, at most this far from receipt

-- The two dealer delays (D15; docs/v1-design.md §3): exact property names,
-- ranges and defaults of driver.xml.
M.PROPERTIES = {
	INPUT_SWITCH = { name = "Input Switch Delay (s)", min = 0, max = 10, default = 2 },
	POWER_ON_DELAY = { name = "Power On Delay (s)", min = 0, max = 30, default = 0 },
}

-- docs/v1-design.md §5's power events, by name.
M.EVENTS = {
	POWERED_ON = "Powered On",
	POWERED_OFF = "Powered Off",
	ON_OUTSIDE = "Turned On Outside Control4",
	OFF_OUTSIDE = "Turned Off Outside Control4",
	ON_FAILED = "Power-On Failed",
}
local EV = M.EVENTS

M.PERSIST = { INTENT = "vz.power.intent", SEEN = "vz.power.seen" }

M.ROW = "Power State"
M.VARIABLE = "POWER"

-- Power State's words (docs/v1-design.md §3).
function M.word(on)
	if on == true then
		return "On"
	elseif on == false then
		return "Standby"
	end
	return "Unknown"
end

-- Status while a sequence runs (rows:status("power_busy", text)); each is at
-- most 40 characters (docs/v1-design.md §3).
M.BUSY = {
	waking = "Waking the TV (Wake-on-LAN)",
	booting = "Turning the TV on",
	settling = "TV on, waiting Input Switch Delay",
	stopping = "Turning the TV off",
}

-- Status when a command fails (rows:status("power_failed", text)).
M.FAILED = {
	eco = "No answer: Eco mode? See Documentation",
	no_answer = "No answer: Eco mode? See Documentation",
	no_mac = "No answer: Eco mode? See Documentation",
	no_address = "No TV address: run Find TV",
	stayed_off = "Power-on failed: the TV stayed off",
	refused = "Power-on refused by the TV",
	no_power_state = "Power-on failed: no power reading",
	unpaired = "Not paired: run Pair TV",
	pairing_lost = "Pairing lost: run Pair TV",
	still_on = "Power-off failed: the TV stayed on",
	not_answering = "TV not answering: not switched off",
}

-- Last Action's phrase per outcome (each line at most 40 characters).
local PHRASES = {
	on = {
		eco = "Power-on failed: Eco mode?",
		no_answer = "Power-on failed: no answer (Eco mode?)",
		no_mac = "Power-on failed: no answer, no MAC",
		no_address = "Power-on failed: no TV address",
		stayed_off = "Power-on failed: the TV stayed off",
		refused = "Power-on failed: the TV refused it",
		no_power_state = "Power-on failed: no power reading",
		unpaired = "Power-on failed: not paired",
		pairing_lost = "Power-on failed: pairing lost",
		startup_guard = "ON ignored: Director just started",
		superseded = "Power-on replaced by OFF",
		dropped_at_start = "Power-on dropped: Director restarted",
		expired = "Power-on expired during the update",
		turned_off_again = "TV went off before its input was set",
		already_on = "On (it was already on)",
	},
	off = {
		still_on = "Power-off failed: the TV stayed on",
		not_answering = "Not switched off: TV not answering",
		no_address = "Not switched off: no TV address",
		unpaired = "Power-off failed: not paired",
		pairing_lost = "Power-off failed: pairing lost",
		superseded = "Power-off replaced by ON",
		dropped_at_start = "Power-off dropped: Director restarted",
		expired = "Power-off expired during the update",
		silence = "Turned off (TV went silent: Eco)",
		already_off = "Off (it was already off)",
		stayed_off = "Off (the TV never came on)",
	},
}

-- Client kinds: no answer from the TV; a key that may have run although no
-- answer came (vz.client MAYBE_SENT, ET T5); nothing learned about the TV.
local TRANSPORT = { timeout = true, unreachable = true }
local NOTHING_LEARNED = { unpaired = true, refused = true, cancelled = true, superseded = true, dropped = true,
	error = true }
-- power_mode answers that count as silence after this driver's POWER_OFF in
-- Eco (see "The truth" in the header).
local ECO_FADING = { failure = true }

-- Ported from corytron/c4-awolvision-driver@e6b117d
-- src/awol_ltv3500/projector/wol.lua (M.mac): "00:00:5E:00:53:B1",
-- "00-00-5E-00-53-B1" or "00005E0053B1" -> the lower-case colon form that
-- C4:SendWOL takes; anything else (an all-zero MAC included) -> nil.
function M.mac(text)
	if type(text) ~= "string" then
		return nil
	end
	local hex = text:lower():gsub("^%s+", ""):gsub("%s+$", "")
	if hex:match("^%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x$") then
		hex = hex:gsub("[:%-]", "")
	end
	if not hex:match("^" .. string.rep("%x", 12) .. "$") or hex == "000000000000" then
		return nil
	end
	return (hex:gsub("(%x%x)", "%1:"):sub(1, 17))
end

-- Ported from corytron/c4-awolvision-driver@e6b117d
-- src/awol_ltv3500/projector/delays.lua (seconds), with one change: a value
-- that is not a number reads as the property's declared default rather than
-- 0, so a fresh device whose Properties table is still empty (EC4 F28)
-- behaves as the row Composer shows. Whole seconds within spec.min..spec.max:
--   nil, "", "abc", "7 s", "1e2", "0x10", a boolean or a table -> default
--   a negative number                                          -> min
--   "7", " 7 ", "+7", "007"; "7.9" and "7,9" (floored)          -> 7
--   above max (+infinity included)                              -> max
-- The text is read by pattern, not tonumber, so "0x10" and "1e2", which a
-- ranged-integer property never holds, are not numbers here.
local function seconds(raw, spec)
	local v
	if type(raw) == "number" then
		v = raw
	elseif type(raw) == "string" then
		local sign, int, frac = raw:match("^%s*([+-]?)(%d*)[.,]?(%d*)%s*$")
		if sign == nil or (int == "" and frac == "") then
			return spec.default
		end
		if sign == "-" then
			return spec.min
		end
		v = tonumber(int ~= "" and int or "0") or math.huge
	else
		return spec.default
	end
	if v ~= v then
		return spec.default
	end
	if v <= spec.min then
		return spec.min
	end
	v = math.floor(v)
	if v > spec.max then
		v = spec.max
	end
	return v
end

-- A delay property's value in milliseconds, from its raw text.
function M.delay_ms(spec, raw)
	return seconds(raw, spec) * 1000
end

-- Defaults: the real DriverWorks calls ------------------------------------------

local default_timer = {
	set_timer = function(ms, fn) return C4:SetTimer(ms, fn) end,
}

local function default_now()
	return C4:GetTime()
end

local default_persist = {
	get = function(_, key) return C4:PersistGetValue(key) end,
	set = function(_, key, value) C4:PersistSetValue(key, value) end,
	delete = function(_, key) C4:PersistDeleteValue(key) end,
}

local function default_send_wol(mac)
	C4:SendWOL(mac)
end

local function default_property(name)
	local props = Properties
	if type(props) == "table" then
		return props[name]
	end
	return nil
end

-- The instance -----------------------------------------------------------------

local P = {}
P.__index = P

local TIMERS = { "read", "deadline", "settle", "report", "wol" }

function M.new(ctx)
	ctx = ctx or {}
	assert(type(ctx.client) == "table", "vz.power needs ctx.client (a vz.client)")
	local self = setmetatable({}, P)
	self._ctx = ctx
	self._client = ctx.client
	self._proto = ctx.proto or require("vz.proto")
	self.log = ctx.log or require("common.log")
	self._timer = ctx.timer or default_timer
	self._now = ctx.now_ms or default_now
	self._persist = ctx.persist or default_persist
	self._send_wol = ctx.send_wol or default_send_wol
	self._property = ctx.property or default_property
	self._handles, self._tokens = {}, {}
	self._listeners = {}
	self._started, self._stopped = false, false
	self._gen = 0
	self._seq = 0               -- observation counter: a read after a key has a higher seq than the key
	self._silent_count = 0
	self._truth = nil           -- true | false | nil
	self._seen = nil            -- the last state announced (events, POWER); persisted
	self._told = nil            -- "ON" | "OFF": the proxy's last notification
	self._last = nil            -- the last observation: { on, silent, no_host, answered, at, seq, source }
	self._intent = nil
	self._report = nil          -- the held proxy ON: { due_passed = bool }
	self._late = nil            -- { until_ms, input, switch_ms, received } after a failed ON that woke
	self._reason = nil
	self._phase_shown = nil
	return self
end

-- Plumbing ----------------------------------------------------------------------

function P:now()
	local ok, v = pcall(self._now)
	return (ok and tonumber(v)) or 0
end

-- A collaborator's method under pcall: ctx[name]:method(...).
function P:call(name, method, ...)
	local o = self._ctx[name]
	if type(o) ~= "table" or type(o[method]) ~= "function" then
		return nil
	end
	local ok, a, b = pcall(o[method], o, ...)
	if not ok then
		self.log.error("vizio power: %s:%s failed: %s", name, method, tostring(a))
		return nil
	end
	return a, b
end

-- A plain function from ctx under pcall.
function P:try(what, fn, ...)
	if type(fn) ~= "function" then
		return nil
	end
	local ok, a = pcall(fn, ...)
	if not ok then
		self.log.error("vizio power: %s failed: %s", what, tostring(a))
		return nil
	end
	return a
end

function P:arm(name, ms, fn)
	self:disarm(name)
	local token = {}
	self._tokens[name] = token
	local ok, handle = pcall(self._timer.set_timer, math.max(1, math.floor(ms)), function()
		if self._stopped or self._tokens[name] ~= token then
			return
		end
		self._tokens[name], self._handles[name] = nil, nil
		local fine, err = pcall(fn, self)
		if not fine then
			self.log.error("vizio power: timer %s failed: %s", name, tostring(err))
		end
	end)
	if ok then
		self._handles[name] = handle
	else
		self._tokens[name] = nil
		self.log.error("vizio power: SetTimer failed: %s", tostring(handle))
	end
end

function P:disarm(name)
	local h = self._handles[name]
	self._tokens[name], self._handles[name] = nil, nil
	if type(h) == "table" and type(h.Cancel) == "function" then
		pcall(h.Cancel, h)
	end
end

function P:armed(name)
	return self._tokens[name] ~= nil
end

function P:persist_get(key)
	local p = self._persist
	if type(p) ~= "table" or type(p.get) ~= "function" then
		return nil
	end
	local ok, v = pcall(p.get, p, key)
	if not ok then
		self.log.error("vizio power: persist get %s failed: %s", key, tostring(v))
		return nil
	end
	return v
end

function P:persist_set(key, value)
	local p = self._persist
	if type(p) == "table" and type(p.set) == "function" then
		local ok, err = pcall(p.set, p, key, value)
		if not ok then
			self.log.error("vizio power: persist set %s failed: %s", key, tostring(err))
		end
	end
end

function P:persist_delete(key)
	local p = self._persist
	if type(p) == "table" and type(p.delete) == "function" then
		local ok, err = pcall(p.delete, p, key)
		if not ok then
			self.log.error("vizio power: persist delete %s failed: %s", key, tostring(err))
		end
	end
end

function P:paired()
	local c = self._client
	if type(c.paired) ~= "function" then
		return true -- unknown here: a key answered "unpaired" tells
	end
	local ok, v = pcall(c.paired, c)
	return not ok or v ~= false
end

function P:eco()
	local s = self:try("power_mode_setting", self._ctx.power_mode_setting)
	return type(s) == "string" and string.find(string.lower(s), "eco", 1, true) ~= nil
end

-- The client's verdict that its last transfer got no answer (vz.client
-- reachable() false); a client without the method has no verdict.
function P:client_down()
	local c = self._client
	if type(c.reachable) ~= "function" then
		return false
	end
	local ok, v = pcall(c.reachable, c)
	return ok and v == false
end

-- A read answered `kind` inside a Control4 OFF whose POWER_OFF the TV took,
-- with the Power Mode setting Eco: the TV shutting its network down.
function P:eco_fading(kind)
	local it = self._intent
	return ECO_FADING[kind] == true and it ~= nil and it.kind == "off" and it.keys > 0 and not it.key_busy
		and self:eco()
end

function P:delays()
	local specs = M.PROPERTIES
	local sw = seconds(self:try("property", self._property, specs.INPUT_SWITCH.name), specs.INPUT_SWITCH)
	local rp = seconds(self:try("property", self._property, specs.POWER_ON_DELAY.name), specs.POWER_ON_DELAY)
	return sw * 1000, rp * 1000
end

-- Every MAC address.macs() names, normalised, without repeats.
function P:macs()
	local raw = self:call("address", "macs")
	local out, seen = {}, {}
	local function add(v)
		local m = M.mac(v)
		if m and not seen[m] then
			seen[m] = true
			out[#out + 1] = m
		end
	end
	if type(raw) == "string" then
		for part in raw:gmatch("[^,;%s]+") do
			add(part)
		end
	elseif type(raw) == "table" then
		for _, v in ipairs(raw) do
			add(v)
		end
		for _, k in ipairs({ "wired", "eth", "ethernet", "mac_eth", "wifi", "wlan", "wireless", "mac_wifi" }) do
			add(raw[k])
		end
	end
	return out
end

-- Surfaces ------------------------------------------------------------------------

function P:row(text)
	if self._started then
		self:call("rows", "set", M.ROW, text)
	end
end

function P:status(kind, text)
	if self._started then
		self:call("rows", "status", kind, text)
	end
end

function P:last_action(text)
	self.log.info("vizio power: %s", text)
	if self._started then
		self:call("rows", "last_action", text)
	end
end

function P:fire(name)
	if name == nil then
		return
	end
	self.log.info("vizio power: event %s", name)
	self:call("programming", "fire", name)
end

-- The proxy notification: once per change, or again when `force` (the answer
-- to a Control4 command, T23, or a change with an outside verdict to carry).
function P:tell(name, force, outside)
	if not force and self._told == name then
		return
	end
	self._told = name
	self.log.info("vizio power: notify %s%s", name, outside and " (outside Control4)" or "")
	self:try("notify", self._ctx.notify, name, {}, { on = name == "ON", outside = outside and true or false,
		answer = (force and not outside) and true or false })
end

function P:phase()
	local it = self._intent
	if not it then
		return "idle"
	end
	if it.kind == "off" then
		return "stopping"
	end
	if it.landed then
		return "settling"
	end
	local l = self._last
	if it.wol_at and (not l or l.silent) then
		return "waking"
	end
	return "booting"
end

-- Status follows the phase while a sequence runs.
function P:show_phase()
	local ph = self:phase()
	if ph == self._phase_shown then
		return
	end
	self._phase_shown = ph
	if ph ~= "idle" then
		self:status("power_busy", M.BUSY[ph])
	end
end

-- A command's outcome: the reason kept for state(), Status and Last Action.
function P:outcome(it, result, reason, phrase)
	self._reason = reason
	self._phase_shown = nil
	local text = phrase or PHRASES[it.kind][reason] or string.format("%s %s (%s)", it.kind, result, reason)
	self:last_action(text)
	if result == "failed" then
		self:status("power_failed", M.FAILED[reason] or text)
	elseif result == "landed" or result == "refused" then
		self:status("power_idle", nil)
	end
	self.log.info("vizio power: %s %s (%s) after %d ms", it.kind, result, tostring(reason),
		self:now() - (it.received or self:now()))
end

-- The truth --------------------------------------------------------------------

function P:set_truth(new, cause)
	local old = self._truth
	if new == old then
		return
	end
	self._truth = new
	self.log.info("vizio power: %s -> %s (%s)", M.word(old), M.word(new), tostring(cause))
	self:row(M.word(new))
	if new ~= true then
		self:report_cancel(new == false and "the TV is off" or "the TV is not answering")
	end
	local it = self._intent
	if new == false and it and it.kind == "on" and it.landed then
		-- an ON settling whose TV went off: its input is not set
		self:end_intent(it)
		self:outcome(it, "failed", "turned_off_again")
	end
	if new ~= nil and self._started then
		self:announce(new)
	end
end

-- What a change of the truth tells Control4 (events, POWER, the proxy).
-- `own`: the state is the doing of a Control4 command that has just ended
-- (catch_up), so it is no outside change.
function P:announce(new, own)
	local it = self._intent
	if it and it.mute == new then
		self.log.debug("vizio power: %s while waiting out a replaced command: not announced", M.word(new))
		return
	end
	local matching = own or (it ~= nil and it.kind == (new and "on" or "off"))
	local late = new and not it and self._late and self:now() <= self._late.until_ms and self._late or nil
	local evs = {}
	local r = self._resolve
	if r then
		self._resolve = nil
		if r.before ~= nil and r.before ~= new then
			evs[1] = new and EV.POWERED_ON or EV.POWERED_OFF
			-- r.intent: the kind of the command pending at start (#41: an OFF too)
			if not matching and r.intent ~= (new and "on" or "off") then
				evs[2] = new and EV.ON_OUTSIDE or EV.OFF_OUTSIDE
			end
		end
	elseif self._seen ~= new then
		evs[1] = new and EV.POWERED_ON or EV.POWERED_OFF
		if not matching and not late then
			evs[2] = new and EV.ON_OUTSIDE or EV.OFF_OUTSIDE
		end
	end
	if self._seen ~= new then
		self._seen = new
		self:persist_set(M.PERSIST.SEEN, new)
	end
	self:call("programming", "set_var", M.VARIABLE, new)
	local outside = evs[2] ~= nil
	self:fire(evs[1])
	if outside and self._ctx.fire_outside then
		self:fire(evs[2])
	end
	if late then
		return self:adopt_late(late)
	end
	if not matching then
		self:tell(new and "ON" or "OFF", outside, outside)
	end
end

-- After a command that did not land: a change it kept from being announced
-- (the state it waited through) is announced now, as its own doing, and the
-- proxy hears the state the TV is in (T23).
function P:catch_up(it)
	if not self._started or self._truth == nil then
		return
	end
	if self._truth ~= self._seen then
		return self:announce(self._truth, it ~= nil and it.mute == self._truth)
	end
	-- the command resumed at start has ended without a change: its record
	-- must not decide a later change's events (an outside OFF, #41)
	self._resolve = nil
	self:tell(self._truth and "ON" or "OFF")
end

-- Observations -----------------------------------------------------------------

function P:saw(on, source)
	self._seq = self._seq + 1
	self._silent_count = 0
	self._last = { on = on, at = self:now(), seq = self._seq, source = source }
	if self._wol then
		self:wol_stop()
	end
	self:set_truth(on, source)
end

-- The TV answered, but not with a power state (a 404, a firmware that wants
-- a key for power_mode, a body that does not parse).
function P:saw_unknown(kind)
	self._seq = self._seq + 1
	self._silent_count = 0
	self._last = { answered = true, kind = kind, at = self:now(), seq = self._seq }
end

-- No address: nothing was sent.
function P:saw_nowhere()
	self._seq = self._seq + 1
	self._last = { silent = true, no_host = true, at = self:now(), seq = self._seq }
end

function P:saw_silence(source, kind)
	self._seq = self._seq + 1
	if source == "read" then
		self._silent_count = self._silent_count + 1
	else
		self._silent_count = math.max(self._silent_count + 1, M.SILENT_CONFIRM)
	end
	self._last = { silent = true, kind = kind, at = self:now(), seq = self._seq, source = source }
	if self._silent_count < M.SILENT_CONFIRM then
		return
	end
	local it = self._intent
	if it and it.kind == "off" and it.keys > 0 then
		return self:set_truth(false, "silence after POWER_OFF (Eco)")
	end
	if self._truth == false then
		return -- standby, then silence: Eco
	end
	if self:eco() then
		return self:set_truth(false, "silence, Power Mode Eco")
	end
	self:set_truth(nil, "silence")
end

function P:on_read(r)
	r = type(r) == "table" and r or { ok = false, kind = "error" }
	if r.ok then
		local ok, p = pcall(self._proto.parse_power, r)
		if ok and p ~= nil then
			self:saw(p, "read")
		else
			self:saw_unknown(r.kind)
		end
	elseif TRANSPORT[r.kind] then
		self:saw_silence("read", r.kind)
	elseif r.kind == "no_host" then
		if self:client_down() then
			self:saw_silence("read", r.kind) -- the TV stopped answering: vz.address withholds it
		else
			self:saw_nowhere()
		end
	elseif self:eco_fading(r.kind) then
		self:saw_silence("read", r.kind)
	elseif not NOTHING_LEARNED[r.kind] then
		self:saw_unknown(r.kind)
	end
	self:after_observation()
end

function P:after_observation()
	if self._stopped then
		return
	end
	local rep = self._report
	if rep and rep.due_passed then
		local l = self._last
		if l and l.on == true and self:now() - l.at <= M.FRESH_MS then
			self:report_release()
		elseif self._truth == true then
			self:read_soon(M.READ_MS)
		end
	end
	self:step()
end

-- The last observation if no older than FRESH_MS and, after a key, newer than
-- the key's answer; else nil.
function P:fresh(it)
	local l = self._last
	if not l or self:now() - l.at > M.FRESH_MS then
		return nil
	end
	if it and it.key_seq and l.seq <= it.key_seq then
		return nil
	end
	return l
end

function P:wants_reads()
	return self._intent ~= nil or (self._report ~= nil and self._report.due_passed)
end

function P:read()
	if self._stopped or self._read_pending then
		return
	end
	self:disarm("read")
	local ok, desc = pcall(self._proto.power_mode)
	if not ok or type(desc) ~= "table" then
		self.log.error("vizio power: proto.power_mode: %s", tostring(desc))
		return
	end
	self._read_pending = true
	local gen = self._gen
	local queued = self._client:request(desc, function(r)
		if gen ~= self._gen then
			return
		end
		self._read_pending = false
		self:on_read(r)
	end)
	if queued == false then
		self._read_pending = false
		if self:wants_reads() then
			self:arm("read", M.READ_MS, P.read)
		end
	end
end

-- A read now (ms 0) or after ms, unless one is in flight or already timed.
function P:read_soon(ms)
	if self._read_pending or self:armed("read") then
		return
	end
	if ms <= 0 then
		return self:read()
	end
	self:arm("read", ms, P.read)
end

-- Intents ------------------------------------------------------------------------

function P:new_intent(kind, reason, from)
	local now = self:now()
	local it = { kind = kind, reason = reason, from = from or "command", received = now, keys = 0 }
	it.deadline = now + (kind == "on" and M.DEADLINE_MS or M.OFF_DEADLINE_MS)
	it.seq0 = self._seq -- observations up to here were made before this command (#40)
	if kind == "on" then
		it.switch_ms, it.report_ms = self:delays()
	end
	return it
end

-- The pending ON as persisted (D12), and an OFF once its POWER_OFF was
-- pressed (#41: an update inside its shutdown resumes it, rather than reading
-- the TV that still reads on as an outside ON); epoch milliseconds, no secret.
function P:save(it)
	if it.late then
		return
	end
	if it.kind == "off" then
		if it.keys > 0 then
			self:persist_set(M.PERSIST.INTENT, { v = 1, kind = "off", reason = it.reason, received = it.received,
				deadline = it.deadline, keys = it.keys, key_at = it.key_at })
		else
			self:persist_delete(M.PERSIST.INTENT) -- no key went (#44: a handed-on key not taken)
		end
		return
	end
	self:persist_set(M.PERSIST.INTENT, { v = 1, kind = "on", reason = it.reason, received = it.received,
		deadline = it.deadline, input = it.input, cname = it.input_cname, keys = it.keys, key_at = it.key_at,
		wol = it.wol or false, wol_at = it.wol_at, woke = it.woke or false, extended = it.extended or false })
end

function P:begin(it)
	self._intent = it
	self._reason = it.reason
	self:save(it)
	if self._started then
		self:arm("deadline", math.max(1, it.deadline - self:now()), P.on_deadline)
		self:step()
	end
end

-- The intent leaves; its timers and its Wake-on-LAN with it.
function P:end_intent(it)
	if self._intent ~= it then
		return
	end
	self._intent = nil
	self:disarm("deadline")
	self:disarm("settle")
	self:wol_stop()
	self:persist_delete(M.PERSIST.INTENT) -- an ON's, or an OFF's once its key went (#41)
	if not self:wants_reads() then
		self:disarm("read")
	end
end

-- `it` is replaced by a command of the other direction (the last one wins).
-- The newcomer waits CONFIRM_MS from a key or a Wake-on-LAN `it` sent, and
-- does not announce the state it waits through.
function P:replace(it, new)
	if it.landed then
		if it.input ~= nil then
			self.log.info("vizio power: the held input %s is dropped (replaced by %s)", tostring(it.input), new.kind)
		end
	else
		new.key_seq = it.key_seq -- nothing read before the replaced command's key decides anything
		-- #44: the key in flight, `it`'s own or one an earlier replaced
		-- command handed on, goes with the newcomer however long the chain
		local flying = it.key_busy and it or it.inflight
		if flying and flying.kind == new.kind then
			-- it does what the newcomer asks: the newcomer's own key (no
			-- second one within CONFIRM_MS), refined when its answer comes
			new.inflight, new.keys, new.key_at = flying, 1, self:now()
			new.woke = new.kind == "on" or nil
		elseif flying then
			new.inflight = flying
			new.opposite_at = self:now() -- refined when the key's answer comes (pressed)
			new.opposite_pending = true
		elseif it.keys > 0 and it.key_at then
			new.opposite_at = it.key_at
		elseif it.wol_at then
			new.opposite_at = it.wol_at
		end
		if new.opposite_at then
			new.mute = it.kind == "on"
		end
		self:outcome(it, "superseded", "superseded", PHRASES[it.kind].superseded)
	end
	self:end_intent(it)
end

function P:on(reason)
	if self._stopped then
		return
	end
	self._late = nil
	local it = self._intent
	if it and it.kind == "on" then
		self.log.info("vizio power: ON folded into the running ON (%s)", tostring(reason))
		return
	end
	local new = self:new_intent("on", reason or "command")
	if it then
		self:replace(it, new)
	end
	self:begin(new)
end

function P:off(reason)
	if self._stopped then
		return
	end
	self._late = nil
	self:report_cancel("a Control4 OFF was received") -- at receipt (AWOL PE5)
	local it = self._intent
	if it and it.kind == "off" then
		self.log.info("vizio power: OFF folded into the running OFF (%s)", tostring(reason))
		return
	end
	local new = self:new_intent("off", reason or "command")
	if it then
		self:replace(it, new)
	end
	self:begin(new)
end

function P:held_input(binding, cname)
	if self._stopped then
		return false
	end
	local it = self._intent
	if it and it.kind == "on" then
		it.input, it.input_cname = binding, cname
		self:save(it)
		self.log.info("vizio power: input %s held for the power-on", tostring(binding))
		return true
	end
	if not it and self._truth == true then
		return false
	end
	-- off, unknown, or an OFF running: the SET_INPUT powers the TV on (T24;
	-- the last command wins over a running OFF)
	self:on("set_input")
	local now_it = self._intent
	if now_it and now_it.kind == "on" then
		now_it.input, now_it.input_cname = binding, cname
		self:save(now_it)
		self.log.info("vizio power: input %s held; the TV is powered on for it", tostring(binding))
	end
	return true
end

function P:takes_input()
	return self._truth == true and not (self._intent and self._intent.kind == "on")
end

function P:on_settled(fn)
	if type(fn) == "function" then
		self._listeners[#self._listeners + 1] = fn
	end
end

-- The startup guard (D12, EC4 Q10; AWOL V31).
function P:guarded(it)
	return self._dit == "DIT_STARTUP" and it.from ~= "resume" and self._start_at ~= nil
		and it.received - self._start_at < M.STARTUP_GUARD_MS
end

-- The sequence ---------------------------------------------------------------------

function P:step()
	if self._stopped or not self._started then
		return
	end
	local it = self._intent
	if not it or it.landed or it.key_busy then
		return
	end
	local now = self:now()
	local f = self:fresh(it)
	if it.kind == "on" then
		self:step_on(it, f, now)
	else
		self:step_off(it, f, now)
	end
	if self._intent then
		self:show_phase()
	end
end

-- Whether the next key may go (the first, or the one retry CONFIRM_MS later).
local function may_press(it, now)
	if it.inflight ~= nil then
		return false -- a key handed on is still in flight: its answer first (#56)
	end
	if it.keys == 0 then
		return true
	end
	return it.keys < M.MAX_KEYS and it.key_at ~= nil and now - it.key_at >= M.CONFIRM_MS
end

-- Still waiting out the replaced command's key or Wake-on-LAN.
local function waiting_out(it, now)
	return it.opposite_at ~= nil and now - it.opposite_at < M.CONFIRM_MS
end

function P:step_on(it, f, now)
	if not f then
		return self:read_soon(0)
	end
	if f.on == true then
		if waiting_out(it, now) then
			return self:read_soon(M.READ_MS)
		end
		return self:land_on(it, it.woke and "turned_on" or "already_on")
	end
	if f.on == nil and not f.silent then
		return self:read_soon(M.READ_MS) -- answered without a power state
	end
	if self:guarded(it) then
		return self:refuse(it, "startup_guard")
	end
	if not self:paired() then
		return self:fail(it, "unpaired")
	end
	if f.on == false then
		if may_press(it, now) then
			return self:press(it, "POWER_ON")
		end
		return self:read_soon(M.READ_MS)
	end
	if waiting_out(it, now) then
		return self:read_soon(M.READ_MS) -- #42: no burst while the replaced OFF's key is waited out
	end
	if not it.wol and f.seq <= (it.seq0 or 0) then
		-- The burst only on silence this ON's own read met (T80: "an ON that
		-- met silence"), never on a verdict the command it replaced was
		-- given: an Eco TV's FAILURE, silence only for the OFF it confirms
		-- (#42: the TV still answers while it shuts its network down), or a
		-- no_host whose identity check began before the TV woke (#40)
		return self:read_soon(0)
	end
	if not it.wol then
		self:wol_start(it)
	end
	return self:read_soon(M.READ_MS)
end

function P:step_off(it, f, now)
	if not f then
		return self:read_soon(0)
	end
	if f.on == false then
		if waiting_out(it, now) then
			return self:read_soon(M.READ_MS)
		end
		return self:land_off(it, it.keys > 0 and "turned_off" or (it.opposite_at and "stayed_off" or "already_off"))
	end
	if f.on == true then
		if not self:paired() then
			return self:fail(it, "unpaired")
		end
		if may_press(it, now) then
			return self:press(it, "POWER_OFF")
		end
		return self:read_soon(M.READ_MS)
	end
	if not f.silent then
		return self:read_soon(M.READ_MS) -- answered without a power state
	end
	if it.keys > 0 then
		if self._truth == false then
			return self:land_off(it, "silence")
		end
		return self:read_soon(M.READ_MS)
	end
	if waiting_out(it, now) then
		return self:read_soon(M.READ_MS)
	end
	if self._truth == false then
		return self:land_off(it, it.opposite_at and "stayed_off" or "already_off")
	end
	if self._silent_count >= M.SILENT_CONFIRM then
		return self:fail(it, f.no_host and "no_address" or "not_answering")
	end
	return self:read_soon(M.READ_MS)
end

function P:press(it, name)
	it.key_busy = true
	it.keys = it.keys + 1
	it.key_at = self:now()
	if name == "POWER_ON" then
		it.woke = true
	end
	self:save(it)
	self.log.info("vizio power: %s (key %d of %d) after a fresh power_mode read", name, it.keys, M.MAX_KEYS)
	local gen = self._gen
	local queued = self._client:keys({ name }, function(r)
		if gen ~= self._gen then
			return
		end
		self:pressed(it, name, r)
	end)
	if queued == false then
		self:pressed(it, name, { ok = false, kind = "cancelled" })
	end
end

function P:pressed(it, name, r)
	it.key_busy = false
	r = type(r) == "table" and r or { ok = false, kind = "error" }
	local acted = r.ok or TRANSPORT[r.kind] -- a key that timed out may have run (ET T5)
	if acted then
		it.key_at = self:now()
	end
	self._seq = self._seq + 1
	it.key_seq = self._seq
	local cur = self._intent
	if cur ~= it then
		-- replaced while in flight (#44: by a chain of commands too, each
		-- handing it on in replace): the newcomer waits from now if it went
		-- out, and not at all if it did not
		if cur and cur.inflight == it then
			cur.inflight = nil
			if cur.kind == it.kind then
				-- the newcomer's own key (replace): counted when it went out
				if acted then
					cur.key_at, cur.key_seq = self:now(), it.key_seq
				else
					cur.keys = cur.keys - 1
					cur.key_at = cur.keys > 0 and cur.key_at or nil
					if cur.keys == 0 and not cur.wol_at then
						cur.woke = nil -- nothing woke the TV (#56)
					end
				end
				self:save(cur)
			elseif cur.opposite_pending then
				cur.opposite_pending = nil
				if acted then
					cur.opposite_at = self:now()
					cur.mute = it.kind == "on"
					cur.key_seq = it.key_seq
				else
					cur.opposite_at, cur.mute = nil, nil
				end
			end
		end
		return self:step()
	end
	if r.kind == "requires_pairing" then
		return self:fail(it, "pairing_lost")
	elseif r.kind == "unpaired" then
		return self:fail(it, "unpaired")
	end
	if not acted then
		it.refused = (it.refused or 0) + 1
		self.log.warn("vizio power: %s not taken (%s)", name, tostring(r.kind))
	end
	self:save(it)
	self:read_soon(M.READ_MS)
end

-- Wake-on-LAN (D7): once per ON, WOL_PACKETS rounds WOL_GAP_MS apart, each
-- round one packet to every MAC known (the TV's wired and Wi-Fi interfaces;
-- C4:SendWOL does not cross Wi-Fi, so the wired one is what can work).
function P:wol_start(it)
	it.wol = true
	local macs = self:macs()
	if #macs == 0 then
		it.no_mac = true
		self.log.info("vizio power: the TV is silent and no MAC is known: no Wake-on-LAN")
		return self:save(it)
	end
	it.woke = true
	it.wol_at = self:now()
	self._wol = { it = it, macs = macs, rounds = 0 }
	self:save(it)
	self:wol_round()
end

function P:wol_round()
	local w = self._wol
	if not w or self._intent ~= w.it or self._stopped then
		self._wol = nil
		return
	end
	w.rounds = w.rounds + 1
	for _, mac in ipairs(w.macs) do
		local ok, err = pcall(self._send_wol, mac)
		if not ok then
			self.log.error("vizio power: SendWOL failed: %s", tostring(err))
		end
	end
	self.log.debug("vizio power: Wake-on-LAN round %d of %d to %d MAC(s)", w.rounds, M.WOL_PACKETS, #w.macs)
	if w.rounds < M.WOL_PACKETS then
		self:arm("wol", M.WOL_GAP_MS, P.wol_round)
	else
		self._wol = nil
	end
end

function P:wol_stop()
	self._wol = nil
	self:disarm("wol")
end

-- Endings ----------------------------------------------------------------------------

function P:land_on(it, how)
	self:disarm("deadline")
	self:wol_stop()
	it.landed = true
	local secs = math.floor((self:now() - (it.received or self:now())) / 1000 + 0.5)
	local phrase
	if how == "turned_on" then
		phrase = string.format("Turned on in %d s", secs)
	elseif how == "late" then
		phrase = string.format("Turned on late, after %d s", secs)
	end
	self:outcome(it, "landed", how, phrase)
	-- the proxy ON: held when this driver woke the TV (D15), else at once (T23)
	if self._report then
		self.log.debug("vizio power: the ON hold already runs; this ON folds into it")
	elseif it.woke and not it.late and (it.report_ms or 0) > 0 then
		self:report_arm(it.report_ms)
	else
		self:tell("ON", true)
	end
	self:call("poller", "kick")
	local delay = it.woke and (it.switch_ms or 0) or 0
	it.settle_ms = delay
	it.how = how
	if delay > 0 then
		self:show_phase()
		self:arm("settle", delay, P.settle_due)
	else
		self:settle(it)
	end
end

function P:settle_due()
	local it = self._intent
	if it and it.kind == "on" and it.landed then
		self:settle(it)
	end
end

function P:settle(it)
	self:end_intent(it)
	if (it.settle_ms or 0) > 0 then
		self._phase_shown = nil
		self:status("power_idle", nil)
	end
	local info = { reason = it.how, woke = it.woke and true or false, delay_ms = it.settle_ms or 0,
		cname = it.input_cname }
	for _, fn in ipairs(self._listeners) do
		local ok, err = pcall(fn, it.input, info)
		if not ok then
			self.log.error("vizio power: on_settled listener failed: %s", tostring(err))
		end
	end
end

function P:land_off(it, how)
	self:end_intent(it)
	local phrase
	if how == "turned_off" then
		phrase = string.format("Turned off in %d s", math.floor((self:now() - it.received) / 1000 + 0.5))
	end
	self:outcome(it, "landed", how, phrase)
	if self._truth == false then
		self:tell("OFF", true)
	end
	self:call("poller", "kick")
end

-- A rule, not a fault: no event (AWOL's "refused").
function P:refuse(it, reason)
	self:end_intent(it)
	if it.input ~= nil then
		self.log.info("vizio power: the held input %s is dropped (%s)", tostring(it.input), reason)
	end
	self:outcome(it, "refused", reason)
	self:catch_up(it)
end

function P:fail(it, reason)
	self:end_intent(it)
	if it.kind == "on" then
		if it.input ~= nil then
			self.log.info("vizio power: the held input %s is dropped (%s)", tostring(it.input), reason)
		end
		if it.woke then
			self._late = { until_ms = self:now() + M.LATE_ADOPT_MS, input = it.input, cname = it.input_cname,
				switch_ms = it.switch_ms, received = it.received }
		end
		self:outcome(it, "failed", reason)
		self:fire(EV.ON_FAILED)
	else
		self:outcome(it, "failed", reason)
		-- an OFF that failed on silence (a remote's power off, the TV gone
		-- from the network) leaves the proxy as it is: the On truth is
		-- stale, and the poll settles it. A TV that still answers, even
		-- without a power state, is taken as still on (T23, #56 m2); Eco's
		-- shutdown answers `failure` too, and Eco is not supported (#54)
		local l = self._last
		if self._truth == true and l ~= nil and l.silent then
			return
		end
	end
	self:catch_up(it)
end

function P:fail_reason(it)
	local l = self._last
	if it.kind == "off" then
		-- "stayed on" only when the TV last read on: an On truth that the
		-- reads since did not confirm (failures, silence) is no such evidence
		if (l and l.on == true) or (l == nil and self._truth == true) then
			return "still_on"
		end
		return (l and l.no_host) and "no_address" or "not_answering"
	end
	if it.keys > 0 and (it.refused or 0) >= it.keys then
		return "refused"
	end
	if l and l.no_host then
		return "no_address"
	end
	if l and l.on == false then
		return "stayed_off"
	end
	if l and l.answered then
		return "no_power_state"
	end
	if self:eco() then
		return "eco"
	end
	if it.no_mac then
		return "no_mac"
	end
	return "no_answer"
end

function P:on_deadline()
	local it = self._intent
	if not it or it.landed then
		return
	end
	if self:extend(it) then
		return
	end
	self:fail(it, self:fail_reason(it))
end

-- #46: an ON whose Wake-on-LAN went out less than WAKE_WINDOW_MS before its
-- deadline (an Eco TV that met the ON while shutting its network down: about
-- 7 s of FAILURE, silence found, then about 6 s to boot and an identity check)
-- gets the rest of that window, once, at most DEADLINE_CAP_MS from receipt,
-- persisted so a resumed ON keeps it. Power-On Failed is for a TV still off
-- then (D7, T101), not for one that is waking.
function P:extend(it)
	if it.kind ~= "on" or it.extended or not it.wol_at then
		return false
	end
	local now = self:now()
	local until_ms = math.min(it.wol_at + M.WAKE_WINDOW_MS, it.received + M.DEADLINE_CAP_MS)
	if until_ms <= now then
		return false
	end
	it.extended, it.deadline = true, until_ms
	self:save(it)
	self.log.info("vizio power: Wake-on-LAN went out %d ms ago: the ON waits %d ms more for the TV to wake",
		now - it.wol_at, until_ms - now)
	self:arm("deadline", until_ms - now, P.on_deadline)
	return true
end

-- A boot after a failed ON that woke the TV: that ON's, late (AWOL PE25).
function P:adopt_late(late)
	self._late = nil
	local it = { kind = "on", reason = "late", from = "late", late = true, woke = true, keys = 0,
		received = late.received, input = late.input, input_cname = late.cname, switch_ms = late.switch_ms,
		report_ms = 0 }
	self._intent = it
	self:land_on(it, "late")
end

-- The hold of the proxy ON (D15; AWOL PT2 to PT4) ---------------------------------------

function P:report_arm(ms)
	self._report = { due_passed = false }
	self.log.info("vizio power: the proxy ON is held for %d ms (Power On Delay)", ms)
	self:arm("report", ms, P.report_due)
end

function P:report_due()
	local rep = self._report
	if not rep then
		return
	end
	rep.due_passed = true
	local l = self._last
	if l and l.on == true and self:now() - l.at <= M.FRESH_MS then
		return self:report_release()
	end
	self:read_soon(0)
end

function P:report_release()
	self._report = nil
	self:disarm("report")
	if self._truth == true then
		self:tell("ON", true)
	end
	if not self:wants_reads() then
		self:disarm("read")
	end
end

function P:report_cancel(why)
	if not self._report then
		return
	end
	self._report = nil
	self:disarm("report")
	self.log.info("vizio power: the held proxy ON is cancelled: %s", why)
end

-- Entry points -------------------------------------------------------------------------

function P:start(dit)
	if self._started or self._stopped then
		return
	end
	self._started = true
	self._dit = dit
	self._start_at = self:now()
	local seen = self:persist_get(M.PERSIST.SEEN)
	local saved = self:persist_get(M.PERSIST.INTENT)
	local before = nil
	if type(seen) == "boolean" then
		before = seen
		self._seen = seen
	end
	-- intent: the kind of the command pending (#41: an OFF too; a record
	-- without a kind is an earlier build's ON)
	self._resolve = { before = before, intent = type(saved) == "table" and (saved.kind == "off" and "off" or "on")
		or nil }
	if type(saved) == "table" and self._intent == nil then
		self:resume(saved, dit)
	end
	self:row(M.word(self._truth))
	if self._truth ~= nil then
		self:announce(self._truth)
	end
	local it = self._intent
	if it then
		self:arm("deadline", math.max(1, it.deadline - self:now()), P.on_deadline)
		self:step()
	end
end

-- D12, EC4 L2 and T3: an ON an update interrupted goes on until its
-- deadline; after a Director start (or past its deadline) it is dropped.
-- #41: so does an OFF whose POWER_OFF went: the TV still reads on for a few
-- seconds of its shutdown and mutes itself, which the resumed OFF waits
-- through (phase "stopping", so the poller holds the mute and the input; the
-- On it reads is not announced) and confirms as Control4's OFF; no second
-- key before CONFIRM_MS from the first.
function P:resume(saved, dit)
	local now = self:now()
	local deadline = tonumber(saved.deadline)
	local received = tonumber(saved.received)
	local kind = saved.kind == "off" and "off" or "on"
	if dit == "DIT_UPDATING" and deadline and received and deadline > now then
		local it = { kind = kind, reason = saved.reason or "resume", from = "resume", received = received,
			deadline = deadline, keys = tonumber(saved.keys) or 0, key_at = tonumber(saved.key_at) }
		if kind == "off" then
			it.mute = true -- the shutdown it resumes still reads on
			self._intent = it
			self._reason = it.reason
			self:last_action("Power-off resumed after the update")
			return
		end
		it.input, it.input_cname, it.wol, it.woke = saved.input, saved.cname, saved.wol == true, saved.woke == true
		it.wol_at, it.extended = tonumber(saved.wol_at), saved.extended == true
		it.switch_ms, it.report_ms = self:delays() -- read again at the resume (AWOL PE2, PE7)
		self._intent = it
		self._reason = it.reason
		self:last_action("Power-on resumed after the update")
		return
	end
	self:persist_delete(M.PERSIST.INTENT)
	self:last_action(PHRASES[kind][dit == "DIT_UPDATING" and "expired" or "dropped_at_start"])
end

function P:stop()
	if self._stopped then
		return
	end
	self._stopped = true
	self._gen = self._gen + 1
	for _, name in ipairs(TIMERS) do
		self:disarm(name)
	end
	self._wol = nil
	self._report = nil
	self._read_pending = false
end

function P:observed(on, source)
	if self._stopped then
		return
	end
	source = source or "poll"
	if on == true or on == false then
		self:saw(on, source)
	else
		self:saw_silence(source, "poll")
	end
	self:after_observation()
end

function P:property_changed(name, value)
	for _, spec in pairs(M.PROPERTIES) do
		if name == spec.name then
			self.log.info("vizio power: %s is now %d s (used from the next ON)", name, seconds(value, spec))
			return true
		end
	end
	return false
end

function P:state()
	local it = self._intent
	return {
		on = self._truth,
		phase = self:phase(),
		reason = self._reason,
		held_input = it and it.kind == "on" and it.input or nil,
		reported = self._told == "ON",
		intent = it and { kind = it.kind, from = it.from, deadline = it.deadline, keys = it.keys,
			wol = it.wol and true or false, landed = it.landed or false } or nil,
	}
end

return M
