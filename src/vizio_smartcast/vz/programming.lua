-- vz.programming: what Composer's programming sees of the TV (docs/v1-design.md
-- §5; issue #2): the fourteen events, the eight variables, the five
-- conditionals and the fourteen device commands. The XML that declares them
-- is docs/driver-xml-surface.md, built from the tables below; the specs check
-- that the two agree.
--
-- Rules it keeps:
--   - Events have fixed ids from 0, never renumbered (T66, T83), and fire
--     with C4:FireEventByID [API 7_event/_4-FireEventByID.md], never in
--     OnDriverInit: until start() (OnDriverLateInit) a fire is dropped with a
--     debug line.
--   - Variables are added in OnDriverInit, always in the order of VARIABLES,
--     read-only, BOOL as "1"/"0" [API 36_variable/_1-AddVariable.md: ids are
--     handed out in order and programming refers to them], seeded from the
--     last values seen (persisted under SEEN_KEY) so a Director restart shows
--     no change (EC4 T6, P2). SetVariable only after init [API
--     36_variable/_7-SetVariable.md]: a value set before start() is applied
--     by start(). The persisted values are only compared against, never acted
--     on (T76, T78: nothing at start re-applies a state).
--   - An event fires only for a real change: the variable that reports it
--     is set first, and the event fires only when the variable held a known
--     value before (persisted, or seen this run) and the new one differs. At
--     start the first values read differ from the persisted ones only if the
--     TV changed while the driver was down (EC4 L13).
--   - One writer per event and variable. This module derives INPUT,
--     INPUT_NAME, APP, VOLUME, MUTE and ONLINE and the events Input Changed,
--     App Changed, Volume Changed, Mute Changed, Went Offline and Came Online
--     from vz.poller's changes and vz.tvproxy's read-backs (on_change), and
--     POWER_MODE from the menu catalogue (power_mode). The others are fired
--     through fire / set_var by their owners: POWER, Powered On, Powered
--     Off and Power-On Failed by vz.power; Turned On / Turned Off Outside
--     Control4 and Input Changed Outside Control4 by vz.tvproxy (or vz.power
--     with its fire_outside); Pairing Lost and Address Changed by the driver
--     from vz.client's on_auth_lost and vz.address's on_address_changed.
--     on_change ignores the power field and its `outside` argument for that
--     reason (T18, T67).
--   - Conditionals are answered by name in TestCondition [FUND
--     10_conditionals/_4-USINGTHETESTCONDITIONFUNCTION.md]; a BOOL's VALUE is
--     its true_text or false_text, LOGIC EQUAL or NOT_EQUAL.
--   - Commands arrive by name in ExecuteCommand [FUND 9_commands/_1-COMMANDS.md].
--     Every write to the TV goes through vz.client (one request in flight,
--     read-back); settings only with values from the TV's own lists (T102,
--     R03 C24), through the menu catalogue of vz.actions (ctx.menus).
--     Set Picture Mode's and Sleep Timer's parameters are DYNAMIC_LIST,
--     answered by param_list for GetCommandParamList [FUND
--     9_commands/_1-COMMANDS.md, "GetCommandParamList"; the owner's Hue sync
--     box driver uses it on OS 3.4.3]. Send Key's Power On and Power Off go
--     through vz.power (contract §1.4: the discrete power keys only after a
--     fresh power_mode read); the forbidden codes (4,17) and (11,2) are not
--     in vz.keys at all and vz.proto refuses them anyway. Select Input and Set
--     Volume go through vz.tvproxy when the driver hands it over, so they take
--     the proxy's path (held input during power-on, coalescing); Select Input
--     bypasses Control4's pathing, as its description says (R02 §13.4).
--   - Outcomes go to Last Action (vz.rows), at most 40 characters.
--
-- Control4 AV guidelines met (docs/c4-av-guidelines.md): T18, T65 to T71
-- (events, variables, conditionals, commands: fixed ids, NAME in every
-- description, sort_order, BOOL "1"/"0", sentences after When/If), T76, T83,
-- T102 (values only from the TV's lists), T103 (TV-only functions as
-- programming commands).
--
-- API (contract §7: fire, set_var, command, test; the rest added):
--   programming.add_variables(opts) -> seeds   OnDriverInit: every variable
--       in order with C4:AddVariable; opts.c4 (default C4), opts.persist
--       ({ get(key) }, default C4:PersistGetValue), opts.log. Returns the
--       values used, for new()'s ctx.seeds.
--   local p = require("vz.programming").new(ctx)
--   ctx: c4, log, timer ({ set_timer(ms, fn) }), persist ({ get, set }),
--        seeds (add_variables' answer: values, and which are persisted
--        ones), client (vz.client),
--        proto, keys, apps (defaults the real modules), power (on(reason),
--        off(reason)), tvproxy (received(cmd, params)), poller (kick()),
--        menus (vz.actions: menu_options, menu_set, menu_action), rows
--        (last_action(text))
--   p:start(), p:stop()                  late init; OnDriverDestroyed
--   p:fire(name_or_id) -> bool           an event by its name or id
--   p:set_var(name, value) -> changed    a variable by name
--   p:on_change(field, new, old)         vz.poller's fields (power ignored)
--   p:power_mode(value)                  POWER_MODE
--   p:command(name, params)              ExecuteCommand for COMMANDS
--   p:test(name_or_id, params) -> bool   TestCondition
--   p:param_list(command, param) -> list GetCommandParamList
--   p:register(dispatch)                 fills dispatch.commands
--   p:vars() -> copy, p:counts() -> { fired, last }
--   p:attach(deps)                       collaborators built after new()

local identity = require("vz.identity")
local num = require("common.num")
local rows_mod = require("vz.rows")
local inputs_mod = require("vz.inputs")

local programming = {}

programming.SEEN_KEY = "vz.seen"
programming.TEXT_MAX = 128        -- Type Text: characters per command
programming.TEXT_CHUNK = 32       -- keys per PUT /key_command/ for Type Text
programming.LAUNCH_VERIFY_MS = 6000 -- an app is read back this long after its launch
programming.STRING_MAX = 128      -- STRING variables are cut to this many bytes
programming.AUDIO_OUTPUT = "4000" -- the first audio output (v1-design D13), for SET_VOLUME_LEVEL

-- §5 events: ids fixed from 0, never renumbered. Descriptions read after
-- "When" and carry NAME [XML 40_events_xml/_25-description.md].
programming.EVENTS = {
	{ id = 0, name = "Powered On", description = "When NAME is turned on" },
	{ id = 1, name = "Powered Off", description = "When NAME is turned off" },
	{ id = 2, name = "Turned On Outside Control4",
		description = "When NAME is turned on outside Control4 (its own remote, casting, CEC)" },
	{ id = 3, name = "Turned Off Outside Control4",
		description = "When NAME is turned off outside Control4 (its own remote, auto power-off)" },
	{ id = 4, name = "Input Changed", description = "When the input of NAME changes" },
	{ id = 5, name = "Input Changed Outside Control4",
		description = "When the input of NAME is changed outside Control4" },
	{ id = 6, name = "App Changed", description = "When the app running on NAME changes" },
	{ id = 7, name = "Volume Changed", description = "When the volume of NAME changes" },
	{ id = 8, name = "Mute Changed", description = "When NAME is muted or unmuted" },
	{ id = 9, name = "Went Offline", description = "When NAME stops answering on the network" },
	{ id = 10, name = "Came Online", description = "When NAME answers on the network again" },
	{ id = 11, name = "Pairing Lost", description = "When NAME no longer accepts the driver's pairing (run Pair TV)" },
	{ id = 12, name = "Power-On Failed", description = "When NAME does not turn on when asked" },
	{ id = 13, name = "Address Changed", description = "When the network address of NAME changes" },
}

-- §5 variables, in AddVariable order (never reordered, T83).
programming.VARIABLES = {
	{ name = "POWER", type = "BOOL", default = "0" },
	{ name = "INPUT", type = "STRING", default = "" },
	{ name = "INPUT_NAME", type = "STRING", default = "" },
	{ name = "APP", type = "STRING", default = "" },
	{ name = "VOLUME", type = "NUMBER", default = "0" },
	{ name = "MUTE", type = "BOOL", default = "0" },
	{ name = "ONLINE", type = "BOOL", default = "0" },
	{ name = "POWER_MODE", type = "STRING", default = "Unknown" },
}

-- The input names programming uses (Select Input's items and the Current
-- Input conditional's): the five fixed inputs of v1-design §2, and for the
-- conditional the app input as well.
local INPUT_ITEMS = {}
for i, entry in ipairs(inputs_mod.list()) do
	INPUT_ITEMS[i] = entry.label
end
local CONDITION_INPUT_ITEMS = {}
for i, label in ipairs(INPUT_ITEMS) do
	CONDITION_INPUT_ITEMS[i] = label
end
CONDITION_INPUT_ITEMS[#CONDITION_INPUT_ITEMS + 1] = rows_mod.CAST_LABEL

-- §5 conditionals: ids from 0; TestCondition gets the name.
programming.CONDITIONALS = {
	{ id = 0, name = "IS_ON", type = "BOOL", var = "POWER", statement = "TV is on",
		description = "NAME is on is STRING", true_text = "True", false_text = "False" },
	{ id = 1, name = "CURRENT_INPUT", type = "LIST", var = "INPUT_NAME", statement = "Current input",
		description = "NAME current input is LOGIC STRING", items = CONDITION_INPUT_ITEMS },
	{ id = 2, name = "CURRENT_APP", type = "STRING", var = "APP", statement = "Current app",
		description = "NAME current app is LOGIC STRING" },
	{ id = 3, name = "IS_MUTED", type = "BOOL", var = "MUTE", statement = "TV is muted",
		description = "NAME is muted is STRING", true_text = "True", false_text = "False" },
	{ id = 4, name = "IS_ONLINE", type = "BOOL", var = "ONLINE", statement = "TV answers on the network",
		description = "NAME answers on the network is STRING", true_text = "True", false_text = "False" },
}

-- Send Key's items: every vz.keys name (the forbidden codes are not among
-- them), shown by these labels; the handler takes a label or a key name.
programming.KEY_LABELS = {
	POWER_ON = "Power On", POWER_OFF = "Power Off",
	VOL_UP = "Volume Up", VOL_DOWN = "Volume Down",
	MUTE_ON = "Mute On", MUTE_OFF = "Mute Off", MUTE_TOGGLE = "Mute Toggle",
	UP = "Up", DOWN = "Down", LEFT = "Left", RIGHT = "Right", OK = "OK",
	BACK = "Back", MENU = "Menu", INFO = "Info", HOME = "Home",
	SMARTCAST = "SmartCast", CC = "Closed Captions", EXIT = "Exit",
	PLAY = "Play", PAUSE = "Pause", FF = "Fast Forward", REW = "Rewind",
	STOP = "Stop", NEXT = "Next", PREV = "Previous",
	CH_UP = "Channel Up", CH_DOWN = "Channel Down", CH_PREV = "Previous Channel",
	PIC_MODE = "Picture Mode", WIDE = "Wide", PIC_SIZE = "Picture Size", INPUT_NEXT = "Next Input",
}
for d = 0, 9 do
	programming.KEY_LABELS["DIGIT_" .. d] = tostring(d)
end

-- Launch App's first item, which is no launch but the HOME key: SmartCast
-- Home's MESSAGE differs by platform (vz.apps), the key does not.
programming.HOME_ITEM = "SmartCast Home"

local function key_items(keys)
	local items = {}
	for _, name in ipairs(keys.names()) do
		items[#items + 1] = programming.KEY_LABELS[name] or name
	end
	return items
end

local function app_items(apps)
	local items = { programming.HOME_ITEM }
	for _, app in ipairs(apps) do
		items[#items + 1] = app.name
	end
	return items
end

-- §5 commands, in sort_order (from 0). params: name, type and, for LIST,
-- items; for RANGED_INTEGER, minimum and maximum. Descriptions carry NAME
-- and PARAMn [XML 35_commands_xml/_20-description.md].
programming.COMMANDS = {
	{ name = "Launch App", description = "Launch PARAM1 on NAME",
		params = { { name = "App", type = "LIST", items = app_items(require("vz.apps")) } } },
	{ name = "Launch Custom App",
		description = "Launch app PARAM2 of name space PARAM1 on NAME (message PARAM3: leave empty)",
		params = {
			{ name = "NAME_SPACE", type = "RANGED_INTEGER", minimum = 0, maximum = 255 },
			{ name = "APP_ID", type = "STRING" },
			{ name = "MESSAGE", type = "STRING" },
		} },
	{ name = "Send Key", description = "Press PARAM1 on the remote of NAME",
		params = { { name = "Key", type = "LIST", items = key_items(require("vz.keys")) } } },
	{ name = "Type Text", description = "Type PARAM1 into the text field shown on NAME",
		params = { { name = "Text", type = "STRING" } } },
	{ name = "Set Volume", description = "Set the volume of NAME to PARAM1",
		params = { { name = "Level", type = "RANGED_INTEGER", minimum = 0, maximum = 100 } } },
	{ name = "Set Picture Mode", description = "Set the picture mode of NAME to PARAM1",
		params = { { name = "Mode", type = "DYNAMIC_LIST" } } },
	{ name = "Blank Screen On", description = "Turn the picture of NAME off and keep the sound" },
	{ name = "Blank Screen Off", description = "Turn the picture of NAME back on (presses Back)" },
	{ name = "Sleep Timer", description = "Set the sleep timer of NAME to PARAM1",
		params = { { name = "Time", type = "DYNAMIC_LIST" } } },
	{ name = "Select Input",
		description = "Switch NAME to PARAM1, turning it on if needed (the Control4 room does not follow)",
		params = { { name = "Input", type = "LIST", items = INPUT_ITEMS } } },
	{ name = "Restart TV", description = "Restart NAME (if the TV offers it)" },
	{ name = "Bass", description = "Set the bass of NAME to PARAM1 (if the TV offers it)",
		params = { { name = "Level", type = "RANGED_INTEGER", minimum = -12, maximum = 12 } } },
	{ name = "Treble", description = "Set the treble of NAME to PARAM1 (if the TV offers it)",
		params = { { name = "Level", type = "RANGED_INTEGER", minimum = -12, maximum = 12 } } },
	{ name = "Balance", description = "Set the balance of NAME to PARAM1 (if the TV offers it)",
		params = { { name = "Level", type = "RANGED_INTEGER", minimum = -50, maximum = 50 } } },
}

-- The DYNAMIC_LIST parameters and the menu feature (vz.actions) behind each.
programming.DYNAMIC = {
	["Set Picture Mode"] = { param = "Mode", feature = "picture_mode" },
	["Sleep Timer"] = { param = "Time", feature = "sleep_timer" },
}
-- What a DYNAMIC_LIST shows before the TV's own list is known (refused if picked).
programming.NO_LIST_ITEM = "(not read yet: turn the TV on, then run Refresh)"

-- Lookups --------------------------------------------------------------------

local EVENT_BY_NAME, EVENT_BY_ID = {}, {}
for _, e in ipairs(programming.EVENTS) do
	EVENT_BY_NAME[e.name] = e
	EVENT_BY_ID[e.id] = e
end
local VAR_BY_NAME = {}
for i, v in ipairs(programming.VARIABLES) do
	VAR_BY_NAME[v.name] = v
	v.order = i
end
local COND_BY_NAME, COND_BY_ID = {}, {}
for _, c in ipairs(programming.CONDITIONALS) do
	COND_BY_NAME[c.name] = c
	COND_BY_ID[c.id] = c
end

local function key_of(name)
	return (string.gsub(tostring(name or ""), "%s+", "_"))
end

local function trim(s)
	if s == nil then
		return ""
	end
	return (string.match(tostring(s), "^%s*(.-)%s*$"))
end

local function squash(s)
	return string.lower(string.gsub(tostring(s or ""), "[^%w]", ""))
end

-- A variable's value in its type's form: BOOL "1"/"0", NUMBER a whole
-- number as text, STRING cleaned and cut; nil when it cannot be one.
function programming.normalize(var_type, value)
	if var_type == "BOOL" then
		if value == true or value == 1 or value == "1" or value == "true" or value == "True" then
			return "1"
		elseif value == false or value == 0 or value == "0" or value == "false" or value == "False" then
			return "0"
		end
		return nil
	elseif var_type == "NUMBER" then
		local n = num.finite(value)
		if n == nil then
			return nil
		end
		return string.format("%d", math.floor(n + 0.5))
	end
	if value == nil then
		return ""
	end
	return identity.clean(value, programming.STRING_MAX) or ""
end

-- OnDriverInit ---------------------------------------------------------------

-- Every variable of VARIABLES in order, each seeded from the persisted last
-- values (SEEN_KEY) when they are valid. Returns seeds = { values = {name =
-- value}, known = {name = true for a persisted seed}, added = {name = ok} }.
function programming.add_variables(opts)
	opts = opts or {}
	local c4 = opts.c4 or C4
	local get = opts.persist and opts.persist.get or function(key)
		return c4:PersistGetValue(key)
	end
	local ok, seen = pcall(get, programming.SEEN_KEY)
	seen = ok and type(seen) == "table" and seen or {}
	local seeds = { values = {}, known = {}, added = {} }
	for _, v in ipairs(programming.VARIABLES) do
		local value = programming.normalize(v.type, seen[v.name])
		if value ~= nil and seen[v.name] ~= nil then
			seeds.known[v.name] = true
		else
			value = v.default
		end
		seeds.values[v.name] = value
		local added, result = pcall(c4.AddVariable, c4, v.name, value, v.type, true, false)
		seeds.added[v.name] = added and result ~= false
		if not seeds.added[v.name] and opts.log then
			-- false from a pcall that ran is Director's answer for a variable
			-- that already exists (a dev-loop reload: hardware 2026-12-06).
			local say = (added and result == false) and opts.log.debug or opts.log.warn
			pcall(say or opts.log.warn, "programming: AddVariable %s failed: %s", v.name, tostring(result))
		end
	end
	return seeds
end

-- Object ---------------------------------------------------------------------

local P = {}
P.__index = P

local function say(self, level, fmt, ...)
	local log = self._log
	local fn = type(log) == "table" and (log[level] or log.info) or nil
	if type(fn) == "function" then
		pcall(fn, fmt, ...)
	end
end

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

local function c4_of(self)
	return self._c4 or C4
end

local function report(self, text)
	local rows = self._rows
	if type(rows) == "table" and type(rows.last_action) == "function" then
		local ok, err = pcall(rows.last_action, rows, text)
		if not ok then
			say(self, "warn", "programming: Last Action failed: %s", tostring(err))
		end
		return
	end
	say(self, "info", "Last Action: %s", text)
end

local function persist_seen(self)
	if type(self._persist) ~= "table" or type(self._persist.set) ~= "function" then
		return
	end
	local copy = {}
	for name, value in pairs(self._vars) do
		copy[name] = value
	end
	local ok, err = pcall(self._persist.set, programming.SEEN_KEY, copy)
	if not ok then
		say(self, "warn", "programming: the last values could not be persisted: %s", tostring(err))
	end
end

local function write_var(self, name, value)
	local c4 = c4_of(self)
	local ok, err = pcall(c4.SetVariable, c4, name, value)
	if not ok then
		say(self, "warn", "programming: SetVariable %s failed: %s", name, tostring(err))
	end
	return ok
end

function P:set_var(name, value)
	local v = VAR_BY_NAME[name]
	if not v then
		say(self, "debug", "programming: no variable %s", tostring(name))
		return false
	end
	local text = programming.normalize(v.type, value)
	if text == nil then
		say(self, "debug", "programming: %s refused value %s", name, tostring(value))
		return false
	end
	self._known[name] = true
	if self._vars[name] == text then
		return false
	end
	self._vars[name] = text
	if self._started then
		write_var(self, name, text)
	else
		self._dirty[name] = true
	end
	persist_seen(self)
	return true
end

function P:fire(name_or_id)
	local e = EVENT_BY_NAME[name_or_id] or EVENT_BY_ID[tonumber(name_or_id)]
	if not e then
		say(self, "warn", "programming: no event %s", tostring(name_or_id))
		return false
	end
	if not self._started then
		say(self, "debug", "programming: %s not fired: the driver is not started", e.name)
		return false
	end
	local c4 = c4_of(self)
	local ok, err = pcall(c4.FireEventByID, c4, e.id)
	if not ok then
		say(self, "warn", "programming: FireEventByID %d failed: %s", e.id, tostring(err))
		return false
	end
	self._fired = self._fired + 1
	self._last_event = e.name
	say(self, "debug", "programming: event %d %s", e.id, e.name)
	return true
end

-- Sets `name` to `value` and answers whether it changed from a known value.
local function change(self, name, value)
	local was_known = self._known[name] == true
	local changed = self:set_var(name, value)
	return changed and was_known
end

local function input_name(self, cname)
	return rows_mod.input_label(cname, self._inputs) or ""
end

function P:on_change(field, new)
	if field == "input" then
		if new == nil then
			return
		end
		self:set_var("INPUT_NAME", input_name(self, new))
		if change(self, "INPUT", new) then
			self:fire("Input Changed")
		end
	elseif field == "inputs" then
		self._inputs = new
		if self._vars.INPUT ~= nil and self._vars.INPUT ~= "" then
			self:set_var("INPUT_NAME", input_name(self, self._vars.INPUT))
		end
	elseif field == "volume" then
		if new ~= nil and change(self, "VOLUME", new) then
			self:fire("Volume Changed")
		end
	elseif field == "mute" then
		if new ~= nil and change(self, "MUTE", new) then
			self:fire("Mute Changed")
		end
	elseif field == "app" then
		if change(self, "APP", rows_mod.app_text(new)) then
			self:fire("App Changed")
		end
	elseif field == "reachable" then
		if new ~= nil and change(self, "ONLINE", new) then
			self:fire(new and "Came Online" or "Went Offline")
		end
	end
end

function P:power_mode(value)
	local kind = rows_mod.power_mode_kind(value)
	local text = kind == "quick" and "Quick Start" or kind == "eco" and "Eco" or identity.clean(value, 32) or "Unknown"
	self:set_var("POWER_MODE", text)
end

-- Conditionals -----------------------------------------------------------------

function P:test(name_or_id, params)
	local c = COND_BY_NAME[name_or_id] or COND_BY_ID[tonumber(name_or_id)]
	if not c then
		say(self, "debug", "programming: no conditional %s", tostring(name_or_id))
		return false
	end
	params = type(params) == "table" and params or {}
	local logic = string.upper(trim(params.LOGIC))
	local value = params.VALUE
	local actual = self._vars[c.var] or ""
	local eq
	if c.type == "BOOL" then
		local state = actual == "1"
		if value == nil or trim(value) == "" then
			eq = state
		else
			eq = squash(value) == squash(state and c.true_text or c.false_text)
		end
	elseif c.type == "LIST" then
		eq = squash(actual) ~= "" and squash(actual) == squash(value)
	else
		eq = string.lower(trim(actual)) == string.lower(trim(value))
	end
	if logic == "NOT_EQUAL" then
		return not eq
	end
	return eq
end

-- Commands ---------------------------------------------------------------------

local CMD = {}

-- The client, or nil after a Last Action saying why there is none.
local function client_of(self, what)
	if not self._started then
		report(self, what .. ": the driver is still starting")
		return nil
	end
	if type(self._client) ~= "table" then
		report(self, what .. ": no connection to the TV yet")
		return nil
	end
	return self._client
end

local function kick(self)
	ask(self._poller, "kick")
end

-- A done(result) for a request that reports only a failure.
local function on_fail(self, what)
	return function(r)
		if type(r) ~= "table" or not r.ok then
			report(self, string.format("%s: %s", what, tostring(type(r) == "table" and r.kind or "failed")))
		end
	end
end

local function key_name(self, value)
	local s = string.lower(trim(value))
	if s == "" then
		return nil
	end
	local name = self._key_by_label[s]
	if name then
		return name
	end
	local k = self._keys.lookup(trim(value))
	return k and k.name or nil
end

CMD["Send_Key"] = function(self, params)
	local name = key_name(self, params.Key)
	if not name then
		return report(self, "Send Key: unknown key")
	end
	local label = programming.KEY_LABELS[name] or name
	if name == "POWER_ON" or name == "POWER_OFF" then
		local method = name == "POWER_ON" and "on" or "off"
		if type(self._power) ~= "table" or type(self._power[method]) ~= "function" then
			return report(self, "Send Key: power goes through On and Off")
		end
		ask(self._power, method, "programming: Send Key " .. label)
		return
	end
	-- Mute keys go through the proxy's mute path, which reads the state and
	-- corrects once: the E65's (5,3) toggles (hardware 2026-12-06).
	local proxy_cmd = ({ MUTE_ON = "MUTE_ON", MUTE_OFF = "MUTE_OFF", MUTE_TOGGLE = "MUTE_TOGGLE" })[name]
	if proxy_cmd and type(self._tvproxy) == "table" and type(self._tvproxy.received) == "function" then
		ask(self._tvproxy, "received", proxy_cmd, {})
		return
	end
	local client = client_of(self, "Send Key")
	if not client then
		return
	end
	client:keys(name, on_fail(self, "Send Key " .. label))
	kick(self)
end

CMD["Type_Text"] = function(self, params)
	local text = params.Text
	if type(text) ~= "string" or text == "" then
		return report(self, "Type Text: no text given")
	end
	if #text > programming.TEXT_MAX then
		return report(self, string.format("Type Text: at most %d characters", programming.TEXT_MAX))
	end
	local list, err = self._keys.text(text)
	if not list then
		say(self, "debug", "programming: Type Text refused: %s", tostring(err))
		return report(self, "Type Text: printable ASCII only")
	end
	local client = client_of(self, "Type Text")
	if not client then
		return
	end
	for i = 1, #list, programming.TEXT_CHUNK do
		local chunk = {}
		for j = i, math.min(i + programming.TEXT_CHUNK - 1, #list) do
			chunk[#chunk + 1] = list[j]
		end
		client:keys(chunk, on_fail(self, "Type Text"))
	end
end

local function cancel(handle)
	if handle and type(handle.Cancel) == "function" then
		pcall(handle.Cancel, handle)
	end
end

-- After a launch: one read of /app/current, LAUNCH_VERIFY_MS later.
local function verify_launch(self, name)
	cancel(self._verify_timer)
	local ok, handle = pcall(self._timer.set_timer, programming.LAUNCH_VERIFY_MS, function()
		self._verify_timer = nil
		if not self._started or type(self._client) ~= "table" then
			return
		end
		self._client:request(self._proto.current_app(), function(r)
			local running = self._proto.parse_current_app(r)
			local running_name = running and self._apps.lookup(running)
			if running_name == name then
				report(self, name .. " is running")
			elseif type(r) == "table" and r.ok then
				report(self, name .. " did not start")
			end
		end)
		kick(self)
	end)
	self._verify_timer = ok and handle or nil
end

local function launch(self, app, label)
	local client = client_of(self, "Launch App")
	if not client then
		return
	end
	local built, desc = pcall(self._proto.launch_app, app)
	if not built then
		say(self, "debug", "programming: launch refused: %s", tostring(desc))
		return report(self, "Launch App: refused for " .. label)
	end
	client:request(desc, function(r)
		if type(r) == "table" and r.ok then
			report(self, "Launching " .. label)
			verify_launch(self, label)
		else
			report(self, string.format("Launch %s: %s", label, tostring(type(r) == "table" and r.kind or "failed")))
		end
	end)
	kick(self)
end

CMD["Launch_App"] = function(self, params)
	local wanted = trim(params.App)
	if squash(wanted) == squash(programming.HOME_ITEM) or squash(wanted) == "home" then
		local client = client_of(self, "Launch App")
		if client then
			client:keys("HOME", on_fail(self, "SmartCast Home"))
			kick(self)
		end
		return
	end
	local app = self._apps.by_name(wanted)
	if not app or app == self._apps.HOME then
		return report(self, "Launch App: unknown app")
	end
	launch(self, app, app.name)
end

CMD["Launch_Custom_App"] = function(self, params)
	local ns = num.int(params.NAME_SPACE, 0, 255)
	local app_id = trim(params.APP_ID)
	local message = trim(params.MESSAGE)
	local app = { name_space = ns, app_id = app_id, message = message ~= "" and message or nil }
	local ok, why = self._apps.launchable(app)
	if ns == nil or not ok then
		say(self, "debug", "programming: custom app refused: %s", tostring(why))
		return report(self, "Launch Custom App: " .. (ns == nil and "name space 0 to 255" or "refused"))
	end
	launch(self, app, self._apps.lookup(app) or ("app " .. app_id))
end

local function tvproxy(self, cmd, params)
	if type(self._tvproxy) == "table" and type(self._tvproxy.received) == "function" then
		local ok, err = pcall(self._tvproxy.received, self._tvproxy, cmd, params)
		if not ok then
			say(self, "warn", "programming: %s through the proxy failed: %s", cmd, tostring(err))
		end
		return true
	end
	return false
end

CMD["Set_Volume"] = function(self, params)
	local level = num.int(params.Level, 0, 100)
	if level == nil then
		return report(self, "Set Volume: a level from 0 to 100")
	end
	if not self._started then
		return report(self, "Set Volume: the driver is still starting")
	end
	if tvproxy(self, "SET_VOLUME_LEVEL", { LEVEL = tostring(level), OUTPUT = programming.AUDIO_OUTPUT }) then
		return
	end
	local client = client_of(self, "Set Volume")
	if not client then
		return
	end
	local proto = self._proto
	client:set(function(h)
		return proto.set_volume(level, h)
	end, proto.volume(), { expect = function(_, r)
		return proto.parse_volume(r) == level
	end }, on_fail(self, "Set Volume"))
	kick(self)
end

CMD["Select_Input"] = function(self, params)
	local entry = rows_mod.input_by_label(params.Input)
	if not entry then
		return report(self, "Select Input: unknown input")
	end
	if not self._started then
		return report(self, "Select Input: the driver is still starting")
	end
	if tvproxy(self, "SET_INPUT", { INPUT = tostring(entry.video) }) then
		return
	end
	local client = client_of(self, "Select Input")
	if not client then
		return
	end
	local proto = self._proto
	client:set(function(h)
		return proto.set_input(entry.cname, h)
	end, proto.current_input(), { expect = function(v)
		return squash(v) == entry.cname
	end }, on_fail(self, "Select Input " .. entry.label))
	kick(self)
end

-- A menu feature's write or action through vz.actions, reporting the outcome.
local function menu_call(self, what, method, feature, value)
	if not self._started then
		return report(self, what .. ": the driver is still starting")
	end
	local menus = self._menus
	if type(menus) ~= "table" or type(menus[method]) ~= "function" then
		return report(self, what .. ": not available yet")
	end
	local function done(ok, detail)
		if ok then
			report(self, value ~= nil and string.format("%s: %s", what, tostring(value)) or (what .. ": done"))
			kick(self)
		else
			report(self, string.format("%s: %s", what, tostring(detail or "failed")))
		end
	end
	local ok, err
	if method == "menu_action" then
		ok, err = pcall(menus.menu_action, menus, feature, done)
	else
		ok, err = pcall(menus.menu_set, menus, feature, value, done)
	end
	if not ok then
		say(self, "warn", "programming: %s failed: %s", what, tostring(err))
		report(self, what .. ": failed")
	end
end

-- A value from a DYNAMIC_LIST: the TV's own spelling of it, or nil.
local function option(self, feature, value)
	local options = ask(self._menus, "menu_options", feature)
	if type(options) ~= "table" then
		return nil
	end
	local s = squash(value)
	for _, o in ipairs(options) do
		if o == value then
			return o
		end
	end
	for _, o in ipairs(options) do
		if squash(o) == s and s ~= "" then
			return o
		end
	end
	return nil
end

CMD["Set_Picture_Mode"] = function(self, params)
	local mode = option(self, "picture_mode", trim(params.Mode))
	if not mode then
		return report(self, "Set Picture Mode: not one of the TV's modes")
	end
	menu_call(self, "Picture mode", "menu_set", "picture_mode", mode)
end

CMD["Sleep_Timer"] = function(self, params)
	local time = option(self, "sleep_timer", trim(params.Time))
	if not time then
		return report(self, "Sleep Timer: not one of the TV's options")
	end
	menu_call(self, "Sleep timer", "menu_set", "sleep_timer", time)
end

CMD["Blank_Screen_On"] = function(self)
	menu_call(self, "Blank screen", "menu_action", "blank_screen")
end

-- Nothing readable shows the blank state; any navigation key lights the
-- panel again (R§8.3), and Back is the one the sources name.
CMD["Blank_Screen_Off"] = function(self)
	local client = client_of(self, "Blank Screen Off")
	if not client then
		return
	end
	client:keys("BACK", on_fail(self, "Blank Screen Off"))
end

CMD["Restart_TV"] = function(self)
	menu_call(self, "Restart TV", "menu_action", "restart")
end

local function tone(feature, label)
	return function(self, params)
		local level = num.int(params.Level, -100, 100)
		if level == nil then
			return report(self, label .. ": a whole number")
		end
		menu_call(self, label, "menu_set", feature, level)
	end
end
CMD["Bass"] = tone("bass", "Bass")
CMD["Treble"] = tone("treble", "Treble")
CMD["Balance"] = tone("balance", "Balance")

function P:command(name, params)
	local key = key_of(name)
	local fn = CMD[key]
	if not fn then
		say(self, "debug", "programming: no command %s", tostring(name))
		return false
	end
	local ok, err = pcall(fn, self, type(params) == "table" and params or {})
	if not ok then
		say(self, "error", "programming: %s failed: %s", key, tostring(err))
		return false
	end
	return true
end

function P:param_list(command, param)
	local d = programming.DYNAMIC[command] or programming.DYNAMIC[string.gsub(tostring(command or ""), "_", " ")]
	if not d or (param ~= nil and param ~= d.param) then
		return {}
	end
	local options = ask(self._menus, "menu_options", d.feature)
	if type(options) ~= "table" or #options == 0 then
		return { programming.NO_LIST_ITEM }
	end
	local list = {}
	for i, o in ipairs(options) do
		list[i] = o
	end
	return list
end

function P:register(dispatch)
	for _, c in ipairs(programming.COMMANDS) do
		local name = c.name
		dispatch.commands[key_of(name)] = function(params)
			return self:command(name, params)
		end
	end
end

-- Lifecycle --------------------------------------------------------------------

function P:start()
	self._started = true
	for _, v in ipairs(programming.VARIABLES) do
		if self._dirty[v.name] then
			self._dirty[v.name] = nil
			write_var(self, v.name, self._vars[v.name])
		end
	end
end

function P:stop()
	self._started = false
	cancel(self._verify_timer)
	self._verify_timer = nil
end

function P:vars()
	local copy = {}
	for name, value in pairs(self._vars) do
		copy[name] = value
	end
	return copy
end

function P:counts()
	return { fired = self._fired, last = self._last_event }
end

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
	}
end

function programming.new(ctx)
	ctx = ctx or {}
	local self = setmetatable({}, P)
	self._c4 = ctx.c4
	self._log = ctx.log or require("common.log")
	self._timer = ctx.timer or default_timer()
	self._persist = ctx.persist or default_persist()
	self._client, self._power, self._tvproxy = ctx.client, ctx.power, ctx.tvproxy
	self._poller, self._menus, self._rows = ctx.poller, ctx.menus, ctx.rows
	self._proto = ctx.proto or require("vz.proto")
	self._keys = ctx.keys or require("vz.keys")
	self._apps = ctx.apps or require("vz.apps")
	local seeds = type(ctx.seeds) == "table" and ctx.seeds or {}
	self._vars, self._known, self._dirty = {}, {}, {}
	for _, v in ipairs(programming.VARIABLES) do
		local seeded = seeds.values and seeds.values[v.name]
		self._vars[v.name] = seeded ~= nil and seeded or v.default
		if seeds.known and seeds.known[v.name] then
			self._known[v.name] = true
		end
	end
	self._key_by_label = {}
	for name, label in pairs(programming.KEY_LABELS) do
		self._key_by_label[string.lower(label)] = name
	end
	self._fired = 0
	self._started = false
	return self
end

-- Late wiring: collaborators built after new() (OnDriverInit builds this
-- object for its seeds; the client and the rest come in late init).
function P:attach(deps)
	for _, k in ipairs({ "client", "power", "tvproxy", "poller", "menus", "rows" }) do
		if deps[k] ~= nil then
			self["_" .. k] = deps[k]
		end
	end
end

return programming
