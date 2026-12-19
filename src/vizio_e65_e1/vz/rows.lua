-- vz.rows: the read-only Composer rows this driver computes (docs/v1-design.md
-- §3; issue #2): Status, Last Action, Power State, Power Mode, Current Input,
-- Current App, Volume, TV, Pairing and Inputs, plus the Debug Mode switch
-- that turns itself Off after DEBUG_HOURS. The other rows of §3 belong to
-- their owners (Driver Version to the scaffold, TV Address, Found By, Find
-- And Follow Address, TV Identity and MAC Addresses to vz.address, the two
-- delays to vz.power); rows:set writes them too when an owner asks.
--
-- Rules it keeps:
--   - Every row it owns is at most MAX (40) characters, counted in UTF-8
--     characters: Composer cuts values at about 40 characters in a 1280 px
--     window (R02 §13.1, HOUSE). A longer text is cut with "…", and a cut
--     Last Action or Inputs text goes whole to the log, so nothing is lost.
--   - Texts say what to do ("Not paired: run Pair TV"), never only what is
--     wrong (T56).
--   - A row is written only when its text changes, under pcall: a failed
--     write is logged and never breaks the caller.
--   - Nothing here runs in OnDriverInit: UpdateProperty, SetPropertyAttribs,
--     SetTimer, GetBoundProviderDevice and GetDeviceDisplayName are all "NO"
--     in the safe-usage table [API 22_miscellaneous/_25.2-SafeUsageTable.md].
--     rows:start() is for OnDriverLateInit or later.
--   - The Inputs row names the Control4 source bound to each input, read
--     with C4:GetBoundProviderDevice on the tv proxy's device id (the SDK
--     says to ask the proxy, not the protocol driver) [API
--     32_serial_network_device/_4-GetBoundProviderDevice.md], 0 or nil read
--     as nothing bound (OS 3.4.2 answers 0, the Hue project's hardware note;
--     EC4 F18), beside the TV's own label for it (T104). Composer reports no
--     change of an AV binding (EC4 F18, R12), so the row is read again at
--     start, on Refresh, when the TV's input list changes and every
--     INPUTS_REFRESH_MS (15 min, local Director calls only, no TV traffic).
--   - Peer text (the TV's labels, model, firmware; device names) passes
--     vz.identity.clean before it reaches a row.
--   - Debug Mode (T55): On logs everything; it turns itself Off DEBUG_HOURS
--     (4) after it was turned On, or DEBUG_LONG_DAYS (30) for "On for 30
--     days" (owner, 2026-12-19: a month of logging on the house to catch rare
--     events such as #64). Its deadline is persisted under DEBUG_KEY (epoch
--     seconds, with the value it belongs to) so a Director restart keeps the
--     time that was left; the timer is armed in steps of at most
--     DEBUG_STEP_MS, since 30 days of milliseconds pass 2^31
--     (EC4 T1 lists the Debug Mode deadline among what is persisted). The
--     driver's own UpdateProperty does not call OnPropertyChanged [API
--     24_properties/_3-OnPropertyChanged.md, T58], so the Off is applied here
--     as well as written. Pattern ported from the owner's AWOL driver
--     (corytron/c4-awolvision-driver@e6b117d src/awol_ltv3500/driver.lua,
--     debug_mode and debug_expired), rewritten for this module.
--
-- C4 calls (each through ctx.c4, default the global C4 looked up at call time):
--   C4:UpdateProperty(name, value)        [API 24_properties/_5-UpdateProperty.md]
--   C4:SetPropertyAttribs(name, 0 | 1)    [API 24_properties/_4-SetPropertyAttribs.md: 1 hides]
--   C4:GetDeviceID()                      [API 22_miscellaneous/_11-GetDeviceID.md]
--   C4:GetBoundConsumerDevices(id, 5001)  [API 32_serial_network_device/_3-GetBoundConsumerDevices.md]
--   C4:GetBoundProviderDevice(proxy, b)   [API 32_serial_network_device/_4-GetBoundProviderDevice.md]
--   C4:GetDeviceDisplayName(id)           [API 32_serial_network_device/_6-GetDeviceDisplayName.md]
--   C4:SetTimer(ms, fn) and :Cancel()     [API 34_timer/_1-SetTimer.md]
--   C4:PersistGetValue / PersistSetValue / PersistDeleteValue
--                                         [API 26.5_persistence/_3, _4, _2]
--
-- Control4 AV guidelines met (docs/c4-av-guidelines.md): T21 (reachability
-- on the driver's own rows), T53 (information rows read-only), T55 (Debug
-- Mode turns itself off), T56 (what is wrong and what to do, short), T58
-- (UpdateProperty does not call OnPropertyChanged; SetPropertyAttribs hides
-- a row), T101 (an ON the TV cannot obey says why), T104 (the bound source
-- beside the TV's label).
--
-- API (contract §7: set, status, last_action; the rest added for the rows):
--   local rows = require("vz.rows").new(ctx)
--   ctx.c4          the C4 object (default: the global C4, read at call time)
--   ctx.log         common.log's shape; set_debug(bool) for Debug Mode
--   ctx.timer       { set_timer = function(ms, fn) -> handle with :Cancel() }
--   ctx.epoch()     Unix seconds (default os.time)
--   ctx.persist     { get(key), set(key, value), delete(key) } (default the
--                   C4 persistence calls, unencrypted)
--   ctx.proxy_id()  the tv proxy's device id (default: the first consumer
--                   of binding 5001 of C4:GetDeviceID())
--   state sources, each optional and read under pcall: ctx.address
--   (current() -> host or nil), ctx.client (paired(), auth_lost()),
--   ctx.poller (state()), ctx.pairing (state(): { state, text }), ctx.power
--   (state(): { on }, whose truth wins over the poll's power)
--
-- Who writes what: Power State is vz.power's text, written through
-- rows:set (its truth knows an Eco TV it switched off is off); Pairing is
-- vz.pairing's state().text when it gives one. Status is derived from the
-- state sources, except while another module has put its own text there:
-- vz.power's "power_busy" text stays until it sends "power_idle" (a kind of
-- DERIVED) or another text; any other kind's text lasts until the next
-- change (on_change, pairing, power_mode, update_status).
--
--   rows:set(name, text)          any row; the ten above are cut to MAX
--   rows:get(name)                the text last written (nil before)
--   rows:status(kind, detail)     Status: a kind of rows.STATUS, or a text
--   rows:last_action(text)        Last Action (cut to MAX; whole in the log)
--   rows:update_status()          Status derived from the state sources
--   rows:on_change(field, new, old)  vz.poller's on_change fields: power,
--                                 input, volume, mute, app, inputs, reachable
--   rows:tv(info)                 TV, from vz.proto.parse_device_info's table
--   rows:power_mode(value, found) Power Mode ("Quick Start", "Eco", raw
--                                 text or nil); found == false hides the row
--   rows:pairing(state)           Pairing, from vz.pairing's state()
--   rows:refresh_inputs()         Inputs and Current Input again
--   rows:show(name, visible)      SetPropertyAttribs (0 shown, 1 hidden)
--   rows:debug_mode(value)        the Debug Mode property handler
--   rows:start(), rows:stop()     late init (first writes, the Inputs timer);
--                                 OnDriverDestroyed (every timer cancelled)
--   rows:snapshot()               what Status is derived from (Diagnostics)
--   rows:attach(deps)             state sources built after new()
-- Pure helpers: rows.fit(text, max), rows.input_label(cname, inputs),
-- rows.input_by_binding(id), rows.input_by_cname(cname),
-- rows.input_by_label(text), rows.power_text(power), rows.volume_text(v, m),
-- rows.app_text(app), rows.tv_text(info), rows.short_version(s),
-- rows.power_mode_kind(value), rows.status_kind(snapshot). The input map and
-- its names are vz.inputs' (rows.INPUTS = inputs.list()).

local identity = require("vz.identity")
local apps = require("vz.apps")
local inputs_mod = require("vz.inputs")

local rows = {}

rows.MAX = 40
rows.OTHER_MAX = 255                         -- rows of other owners: a sanity cap only
rows.INPUTS_REFRESH_MS = 15 * 60 * 1000
rows.DEBUG_HOURS = 4
rows.DEBUG_LONG = "On for 30 days"
rows.DEBUG_LONG_DAYS = 30
rows.DEBUG_STEP_MS = 6 * 3600 * 1000
rows.DEBUG_KEY = "vz.debug_until"
rows.PROXY_BINDING = 5001
rows.ELLIPSIS = "\226\128\166"

-- The rows this module owns, in the order of v1-design §3.
rows.NAMES = { "Status", "Last Action", "Power State", "Power Mode", "Current Input", "Current App", "Volume",
	"TV", "Pairing", "Inputs" }
local OWNED = {}
for _, name in ipairs(rows.NAMES) do
	OWNED[name] = true
end

-- The fixed input map of v1-design §2, as vz.inputs holds it: { cname,
-- label, video, audio } for the five inputs, in back-panel order.
rows.INPUTS = inputs_mod.list()
-- The app input (current_input reads "CAST" or "SMARTCAST", R§5).
rows.CAST_LABEL = inputs_mod.label("cast")

-- Status texts by kind, each at most MAX characters and saying what to do.
-- rows:status(kind, detail) also takes kinds of other modules with their
-- own text as detail (vz.power's "power_busy" and "power_failed"), and the
-- kinds of DERIVED, which hand Status back to the state (update_status).
rows.STATUS = {
	on = "Paired, on",
	standby = "Paired, in standby",
	not_paired = "Not paired: run Pair TV",
	no_address = "No TV found: run Find TV",
	other_device = "Not the paired TV there: run Find TV",
	no_answer = "No answer: Eco mode? See Documentation",
	eco_off = "No answer (Eco): use Quick Start Mode",
	pairing_lost = "Pairing lost: run Pair TV",
	pin = "PIN on the TV: run Enter PIN",
	pairing = "Pairing: waiting for the TV",
	connecting = "Connecting to the TV",
	starting = "Starting",
	searching = "Searching for the TV",
	turning_on = "Turning the TV on",
	turning_off = "Turning the TV off",
	power_on_failed = "TV did not turn on: see Last Action",
}

-- vz.address's current() answers nil and a reason when it hands out no
-- address: these reasons mean there is none; "not verified" means there is
-- one whose identity is not confirmed yet (a TV off in Eco), and these mean
-- another device answers there.
local NO_ADDRESS = { ["no address"] = true, ["not an address"] = true }
local OTHER_DEVICE = { ["not a TV"] = true, ["another TV"] = true }

-- Kinds that end any text another module put in Status.
rows.DERIVED = { power_idle = true, idle = true, derived = true }
-- Kinds whose text stays through update_status until the module that set it
-- ends it (vz.power's running sequence); every other text set by a kind
-- lasts until the next change of the state.
rows.STICKY = { power_busy = true }

-- Pairing texts by kind. vz.pairing's state() may answer one of these kinds
-- (or an alias below), a table with `state`/`kind`, or a table with `text`.
rows.PAIRING = {
	paired = "Paired",
	unpaired = "Not paired",
	pin = "PIN on screen, run Enter PIN",
	starting = "Pairing: waiting for the TV",
	lost = "Pairing lost",
}
local PAIRING_ALIASES = {
	ok = "paired", paired = "paired",
	none = "unpaired", not_paired = "unpaired", unpaired = "unpaired", idle = "unpaired", forgotten = "unpaired",
	pin = "pin", waiting = "pin", waiting_pin = "pin", challenge = "pin", pin_on_screen = "pin",
	starting = "starting", pairing = "starting", started = "starting", checking = "starting",
	lost = "lost", auth_lost = "lost", rejected = "lost", revoked = "lost",
}

-- Pure helpers ------------------------------------------------------------

local function utf8_chars(s)
	local n = 0
	for _ in string.gmatch(s, "[^\128-\191]") do
		n = n + 1
	end
	return n
end

-- `text` as a row value of at most `max` (default MAX) UTF-8 characters:
-- control characters become spaces; a longer text keeps its first max - 1
-- characters and ends in "…". Returns the text and whether it was cut.
function rows.fit(text, max)
	max = max or rows.MAX
	if text == nil then
		text = ""
	end
	text = string.gsub(tostring(text), "%c", " ")
	if utf8_chars(text) <= max then
		return text, false
	end
	local out, n = {}, 0
	for ch in string.gmatch(text, "[%z\1-\127\192-\255][\128-\191]*") do
		n = n + 1
		if n > max - 1 then
			break
		end
		out[n] = ch
	end
	local cut = string.gsub(table.concat(out), "%s+$", "")
	return cut .. rows.ELLIPSIS, true
end

local function lower(s)
	return type(s) == "string" and string.lower(s) or nil
end

local function squash(s)
	return string.lower(string.gsub(tostring(s or ""), "[^%w]", ""))
end

function rows.input_by_cname(cname)
	local s = squash(cname)
	for _, entry in ipairs(rows.INPUTS) do
		if entry.cname == s then
			return entry
		end
	end
	return nil
end

-- One of the five inputs by a binding id, its CNAME or the name programming
-- uses ("HDMI 2", any case and spacing): vz.inputs.lookup.
function rows.input_by_label(text)
	if text == nil or text == "" then
		return nil
	end
	return rows.input_by_cname(inputs_mod.lookup(text))
end
rows.input_by_binding = rows.input_by_label

-- The TV's entry for a CNAME in vz.proto.parse_inputs's list, or nil.
local function tv_input(inputs, cname)
	if type(inputs) ~= "table" or cname == nil then
		return nil
	end
	local s = squash(cname)
	for _, input in ipairs(inputs) do
		if type(input) == "table" and squash(input.cname) == s then
			return input
		end
	end
	return nil
end

-- The name of an input as programming and the rows use it: "HDMI 2" for
-- the fixed inputs, "SmartCast" for the app input, else the TV's own name
-- for it, else the CNAME in capitals; nil for no input.
function rows.input_label(cname, inputs)
	if type(cname) ~= "string" or cname == "" then
		return nil
	end
	local known = inputs_mod.label(cname)
	if known ~= cname then
		return known
	end
	local input = tv_input(inputs, cname)
	local name = input and identity.clean(input.name, 24)
	return name or identity.clean(string.upper(tostring(cname)), 24)
end

function rows.power_text(power)
	if power == true then
		return "On"
	elseif power == false then
		return "Standby"
	end
	return "Unknown"
end

function rows.volume_text(volume, mute)
	local v = tonumber(volume)
	if v == nil then
		return mute == true and "Unknown, muted" or "Unknown"
	end
	v = math.floor(v + 0.5)
	if mute == true then
		return string.format("%d, muted", v)
	end
	return tostring(v)
end

-- The app as programming and the rows name it: the catalogue's name, or
-- "Unknown app (namespace/id)", or "" when nothing runs.
function rows.app_text(app)
	if type(app) ~= "table" then
		return ""
	end
	local name = apps.lookup(app)
	if name then
		return name
	end
	local ns = tonumber(app.name_space)
	local id = identity.clean(app.app_id, 24)
	if ns == nil or id == nil then
		return ""
	end
	return string.format("Unknown app (%d/%s)", ns, id)
end

-- The first two numbers of a version ("11.0" of "11.0.0-test", "2.3" of
-- "2.3.0-2125.0003"); never a longer dotted string. nil for no number.
function rows.short_version(s)
	if type(s) ~= "string" then
		return nil
	end
	local a, b = string.match(s, "(%d+)%.(%d+)")
	if a then
		return a .. "." .. b
	end
	return string.match(s, "%d+")
end

-- "E65-E1, firmware 11.0, API 2.3" from vz.proto.parse_device_info's table.
function rows.tv_text(info)
	if type(info) ~= "table" then
		return "Unknown"
	end
	local parts = {}
	parts[#parts + 1] = identity.clean(info.model, 16) or "VIZIO TV"
	local fw = rows.short_version(info.firmware)
	if fw then
		parts[#parts + 1] = "firmware " .. fw
	end
	local api = rows.short_version(info.api_version)
	if api then
		parts[#parts + 1] = "API " .. api
	end
	return table.concat(parts, ", ")
end

-- "quick", "eco" or nil, from the TV's own wording of its power mode.
function rows.power_mode_kind(value)
	local s = lower(value)
	if not s then
		return nil
	end
	if string.find(s, "quick", 1, true) then
		return "quick"
	elseif string.find(s, "eco", 1, true) then
		return "eco"
	end
	return nil
end

local function power_mode_text(value, found)
	if found == false then
		return "Not offered by this TV"
	end
	local kind = rows.power_mode_kind(value)
	if kind == "quick" then
		return "Quick Start"
	elseif kind == "eco" then
		return "Eco: on by Wake-on-LAN only"
	end
	return identity.clean(value, 32) or "Unknown"
end

local function pairing_kind(state)
	if type(state) == "table" then
		state = state.state or state.kind
	end
	if type(state) ~= "string" then
		return nil
	end
	return PAIRING_ALIASES[string.lower(state)]
end

-- Object --------------------------------------------------------------------

local R = {}
R.__index = R

local function c4_of(self)
	return self._c4 or C4
end

-- A log line at `level` (common.log's always, info, warn, ...), falling back
-- to info for a log without that level; a failing log never breaks a row.
local function say(self, level, fmt, ...)
	local log = self._log
	local fn = type(log) == "table" and (log[level] or log.info) or nil
	if type(fn) == "function" then
		pcall(fn, fmt, ...)
	end
end

-- A method of an optional collaborator, under pcall: its answers, or nil.
local function ask(obj, method, ...)
	if type(obj) ~= "table" or type(obj[method]) ~= "function" then
		return nil
	end
	local ok, a, b = pcall(obj[method], obj, ...)
	if ok then
		return a, b
	end
	return nil
end

local function c4_call(self, method, ...)
	local c4 = c4_of(self)
	-- C4 is userdata on the controller, not a table (hardware, OS 3.4.3,
	-- 2026-12-06): test only that the method is there.
	if c4 == nil or type(c4[method]) ~= "function" then
		return false, "no C4:" .. method
	end
	return pcall(c4[method], c4, ...)
end

function R:set(name, text)
	if type(name) ~= "string" or name == "" then
		return false
	end
	local value, cut = rows.fit(text, OWNED[name] and rows.MAX or rows.OTHER_MAX)
	if self._shown[name] == value then
		return true, cut
	end
	local ok, err = c4_call(self, "UpdateProperty", name, value)
	if not ok then
		say(self, "warn", "rows: %s could not be written: %s", name, tostring(err))
		return false
	end
	self._shown[name] = value
	if self._on_write then pcall(self._on_write, name, value) end
	return true, cut
end

function R:get(name)
	return self._shown[name]
end

function R:show(name, visible)
	local attrib = visible == false and 1 or 0
	if (self._hidden[name] or 0) == attrib then
		return
	end
	local ok, err = c4_call(self, "SetPropertyAttribs", name, attrib)
	if not ok then
		say(self, "warn", "rows: %s could not be %s: %s", name, attrib == 1 and "hidden" or "shown", tostring(err))
		return
	end
	self._hidden[name] = attrib
end

function R:last_action(text)
	local full = string.gsub(tostring(text == nil and "" or text), "%c", " ")
	local _, cut = self:set("Last Action", full)
	if cut then
		say(self, "always", "Last Action: %s", full)
	else
		say(self, "info", "Last Action: %s", full)
	end
end

function R:status(kind, detail)
	if kind == nil or rows.DERIVED[kind] then
		self._override = nil
		return self:update_status()
	end
	local text = rows.STATUS[kind]
	local has_detail = detail ~= nil and detail ~= ""
	if text and has_detail then
		local long = string.format("%s (%s)", text, tostring(detail))
		if utf8_chars(long) <= rows.MAX then
			text = long
		end
	elseif not text then
		text = has_detail and tostring(detail) or tostring(kind)
	end
	self._override = rows.STICKY[kind] and text or nil
	self:set("Status", text)
end

-- What the state sources say, for Status and Diagnostics.
function R:snapshot()
	local s = {}
	local state = ask(self._poller, "state")
	state = type(state) == "table" and state or {}
	s.power, s.reachable = state.power, state.reachable
	-- vz.power's truth, where there is one (it knows an Eco TV it switched off
	-- is off, not unknown).
	local power = ask(self._power, "state")
	if type(power) == "table" and power.on ~= nil then
		s.power = power.on
	end
	if self._address == nil then
		s.has_address = true -- no address module: say nothing about it
	else
		local host, why = ask(self._address, "current")
		s.has_address = host ~= nil or (why ~= nil and not NO_ADDRESS[why])
		s.other_device = host == nil and OTHER_DEVICE[why] == true
	end
	s.paired = ask(self._client, "paired") == true
	s.auth_lost = ask(self._client, "auth_lost") == true
	s.pairing = pairing_kind(ask(self._pairing, "state"))
	s.power_mode = self._power_mode_kind
	return s
end

-- The Status kind for a snapshot (the order is the order of urgency).
function rows.status_kind(s)
	if s.pairing == "pin" then
		return "pin"
	elseif s.pairing == "starting" then
		return "pairing"
	elseif not s.has_address then
		return "no_address"
	elseif s.other_device then
		return "other_device"
	elseif s.auth_lost or s.pairing == "lost" then
		return "pairing_lost"
	elseif s.reachable == false then
		return s.power_mode == "eco" and "eco_off" or "no_answer"
	elseif s.reachable == nil then
		return "connecting"
	elseif not s.paired then
		return "not_paired"
	elseif s.power == true then
		return "on"
	elseif s.power == false then
		return "standby"
	end
	return "connecting"
end

function R:update_status()
	if self._override then
		return self:set("Status", self._override)
	end
	self:set("Status", rows.STATUS[rows.status_kind(self:snapshot())])
end

local function current_input_text(self)
	local cname = self._input
	if cname == nil then
		return "Unknown"
	end
	local label = rows.input_label(cname, self._inputs) or "Unknown"
	local extra
	local entry = rows.input_by_cname(cname)
	if entry then
		extra = self._bound[entry.cname]
		if not extra then
			local input = tv_input(self._inputs, cname)
			local tv_label = input and identity.clean(input.label, 24)
			if tv_label and squash(tv_label) ~= squash(input.name) then
				extra = tv_label
			end
		end
	end
	if extra then
		return string.format("%s (%s)", label, extra)
	end
	return label
end

function R:on_change(field, new)
	if field == "power" then
		-- Power State is vz.power's to write (rows:set): its truth knows more
		-- than the poll (EC4, ET P14). The change still moves Status.
		self:update_status()
	elseif field == "input" then
		self._input = new
		self:set("Current Input", current_input_text(self))
	elseif field == "volume" then
		self._volume = new
		self:set("Volume", rows.volume_text(self._volume, self._mute))
	elseif field == "mute" then
		self._mute = new
		self:set("Volume", rows.volume_text(self._volume, self._mute))
	elseif field == "app" then
		local text = rows.app_text(new)
		self:set("Current App", text == "" and "None" or text)
	elseif field == "inputs" then
		self._inputs = new
		self:refresh_inputs()
	elseif field == "reachable" then
		self:update_status()
	end
end

function R:tv(info)
	self._tv = info
	self:set("TV", rows.tv_text(info))
end

function R:power_mode(value, found)
	self._power_mode_kind = found ~= false and rows.power_mode_kind(value) or nil
	self:set("Power Mode", power_mode_text(value, found))
	self:show("Power Mode", found ~= false)
	self:update_status()
end

function R:pairing(state)
	local text
	if type(state) == "table" and type(state.text) == "string" then
		text = state.text
	else
		text = rows.PAIRING[pairing_kind(state) or ""] or "Not paired"
	end
	self:set("Pairing", text)
	self:update_status()
end

-- The tv proxy's device id: ctx.proxy_id(), else the first consumer of
-- binding 5001 of this device [API 32_serial_network_device/_3].
local function proxy_id(self)
	if type(self._proxy_id) == "function" then
		local ok, id = pcall(self._proxy_id)
		return ok and tonumber(id) or nil
	end
	local ok_id, me = c4_call(self, "GetDeviceID")
	if not ok_id or me == nil then
		return nil
	end
	local ok, devs = c4_call(self, "GetBoundConsumerDevices", me, rows.PROXY_BINDING)
	if not ok or type(devs) ~= "table" then
		return nil
	end
	local best
	for id in pairs(devs) do
		id = tonumber(id)
		if id and (best == nil or id < best) then
			best = id
		end
	end
	return best
end

-- The Composer name of what is bound to one input binding of the proxy, or nil.
local function bound_name(self, proxy, binding)
	local ok, id = c4_call(self, "GetBoundProviderDevice", proxy, binding)
	id = ok and tonumber(id) or nil
	if id == nil or id == 0 then
		return nil
	end
	local ok_name, name = c4_call(self, "GetDeviceDisplayName", id)
	return (ok_name and identity.clean(name, 24)) or ("device " .. id)
end

-- One input's part of the Inputs row: "HDMI 1: Apple TV (TV: BLU-RAY)".
local function input_part(self, entry, short)
	local bound = self._bound[entry.cname]
	local input = tv_input(self._inputs, entry.cname)
	local missing = type(self._inputs) == "table" and #self._inputs > 0 and input == nil
	local tv_label = input and identity.clean(input.label, 24)
	if tv_label and squash(tv_label) == squash(input.name) then
		tv_label = nil
	end
	if short then
		if not bound and not tv_label then
			return nil
		end
		local tag = entry.cname == "comp" and "C" or ("H" .. string.sub(entry.cname, -1))
		return tag .. " " .. (bound or ("TV: " .. tv_label))
	end
	local text = entry.label .. ": " .. (bound or (missing and "not on this TV" or "-"))
	if tv_label then
		text = text .. " (TV: " .. tv_label .. ")"
	end
	return text
end

local function inputs_text(self)
	local full, short = {}, {}
	for _, entry in ipairs(rows.INPUTS) do
		full[#full + 1] = input_part(self, entry, false)
		short[#short + 1] = input_part(self, entry, true)
	end
	local long = table.concat(full, "; ")
	if utf8_chars(long) <= rows.MAX then
		return long, long
	end
	if #short == 0 then
		return "Nothing bound: see Connections", long
	end
	return table.concat(short, "; "), long
end

function R:refresh_inputs()
	local proxy = proxy_id(self)
	local bound = {}
	if proxy then
		for _, entry in ipairs(rows.INPUTS) do
			bound[entry.cname] = bound_name(self, proxy, entry.video) or bound_name(self, proxy, entry.audio)
		end
	end
	self._bound = bound
	local text, long = inputs_text(self)
	local ok, cut = self:set("Inputs", text)
	if ok and (cut or text ~= long) and self._inputs_logged ~= long then
		self._inputs_logged = long
		say(self, "always", "Inputs: %s", long)
	end
	if self._input ~= nil then
		self:set("Current Input", current_input_text(self))
	end
	return long
end

-- Debug Mode --------------------------------------------------------------

local function cancel(handle)
	if handle and type(handle.Cancel) == "function" then
		pcall(handle.Cancel, handle)
	end
end

local function debug_span(value)
	if value == rows.DEBUG_LONG then
		return rows.DEBUG_LONG_DAYS * 86400, string.format("%d d", rows.DEBUG_LONG_DAYS) -- 40 characters at most
	end
	return rows.DEBUG_HOURS * 3600, string.format("%d h", rows.DEBUG_HOURS)
end

local function debug_off(self, label)
	self._debug_timer = nil
	pcall(self._log.set_debug, false)
	c4_call(self, "UpdateProperty", "Debug Mode", "Off")
	pcall(self._persist.delete, rows.DEBUG_KEY)
	self:last_action(string.format("Debug Mode turned itself Off after %s", label))
end

-- Arms the next step towards the deadline: at most DEBUG_STEP_MS at a time.
local function debug_arm(self, deadline, label)
	local left = deadline - (tonumber(self._epoch()) or 0)
	if left <= 0 then
		return debug_off(self, label)
	end
	local ms = math.min(math.floor(left * 1000), rows.DEBUG_STEP_MS)
	local timer_ok, handle = pcall(self._timer.set_timer, ms, function()
		debug_arm(self, deadline, label)
	end)
	if timer_ok then
		self._debug_timer = handle
	else
		self._debug_timer = nil
		say(self, "warn", "rows: the Debug Mode timer could not be set: %s", tostring(handle))
	end
end

function R:debug_mode(value)
	local on = value == "On" or value == rows.DEBUG_LONG
	if type(self._log.set_debug) == "function" then
		pcall(self._log.set_debug, on)
	end
	cancel(self._debug_timer)
	self._debug_timer = nil
	if not on then
		pcall(self._persist.delete, rows.DEBUG_KEY)
		return
	end
	local span, label = debug_span(value)
	local now = tonumber(self._epoch()) or 0
	local ok, saved = pcall(self._persist.get, rows.DEBUG_KEY)
	saved = ok and saved or nil
	-- A plain number is an earlier build's deadline, which was always for "On".
	local deadline, mode
	if type(saved) == "table" then
		deadline, mode = tonumber(saved.at), saved.mode
	else
		deadline, mode = tonumber(saved), "On"
	end
	-- A deadline of the other value, or further away than one span (a clock
	-- that moved back, a bad value), is not ours: start a fresh span.
	if deadline == nil or deadline ~= deadline or mode ~= value or deadline > now + span then
		deadline = now + span
		pcall(self._persist.set, rows.DEBUG_KEY, { at = deadline, mode = value })
	end
	debug_arm(self, deadline, label)
end

-- Lifecycle ---------------------------------------------------------------

function R:start()
	self._started = true
	local state = ask(self._poller, "state")
	if type(state) == "table" then
		self._input, self._volume, self._mute, self._inputs = state.input, state.volume, state.mute, state.inputs
		self:set("Volume", rows.volume_text(state.volume, state.mute))
		local app = rows.app_text(state.app)
		self:set("Current App", app == "" and "None" or app)
	else
		self:set("Volume", rows.volume_text(nil, nil))
		self:set("Current App", "None")
	end
	if self._shown["Power State"] == nil then
		self:set("Power State", rows.power_text(nil))
	end
	self:set("Current Input", current_input_text(self))
	if self._shown["TV"] == nil then
		self:set("TV", rows.tv_text(self._tv))
	end
	if self._shown["Power Mode"] == nil then
		self:set("Power Mode", power_mode_text(nil))
	end
	self:pairing(ask(self._pairing, "state"))
	self:refresh_inputs()
	self:update_status()
	self:start_inputs_timer()
end

-- The slow Inputs timer again (start() arms the first one).
function R:start_inputs_timer()
	cancel(self._inputs_timer)
	local ok, handle = pcall(self._timer.set_timer, rows.INPUTS_REFRESH_MS, function()
		self._inputs_timer = nil
		if self._started then
			self:refresh_inputs()
			self:start_inputs_timer()
		end
	end)
	self._inputs_timer = ok and handle or nil
end

function R:stop()
	self._started = false
	cancel(self._inputs_timer)
	self._inputs_timer = nil
	cancel(self._debug_timer)
	self._debug_timer = nil
end

-- Defaults ----------------------------------------------------------------

local function default_timer()
	return {
		set_timer = function(ms, fn)
			return C4:SetTimer(ms, fn)
		end,
	}
end

local function default_persist()
	return {
		get = function(key)
			return C4:PersistGetValue(key)
		end,
		set = function(key, value)
			C4:PersistSetValue(key, value)
		end,
		delete = function(key)
			C4:PersistDeleteValue(key)
		end,
	}
end

function R:attach(deps)
	for _, k in ipairs({ "address", "client", "poller", "pairing", "power" }) do
		if deps[k] ~= nil then
			self["_" .. k] = deps[k]
		end
	end
end

function rows.new(ctx)
	ctx = ctx or {}
	local self = setmetatable({}, R)
	self._c4 = ctx.c4
	self._log = ctx.log or require("common.log")
	self._timer = ctx.timer or default_timer()
	self._epoch = ctx.epoch or os.time
	self._persist = ctx.persist or default_persist()
	self._proxy_id = ctx.proxy_id
	self._address, self._client, self._poller, self._pairing = ctx.address, ctx.client, ctx.poller, ctx.pairing
	self._power = ctx.power
	-- Dev builds: tells the dev loop what was written, since it cannot hook
	-- C4:UpdateProperty while C4 is userdata and Properties lags.
	self._on_write = type(ctx.on_write) == "function" and ctx.on_write or nil
	self._shown = {}
	self._hidden = {}
	self._bound = {}
	self._started = false
	return self
end

return rows
