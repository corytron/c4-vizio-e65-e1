-- vz.actions: the Composer actions of docs/v1-design.md §4 (issue #2) and
-- the TV's own settings menu behind three of them and behind four
-- programming commands (the menu catalogue: power mode, power-on input,
-- restart, sleep timer, blank screen, picture mode, bass, treble, balance).
--
-- The actions, in sort_order: Find TV, Pair TV, Enter PIN, Cancel Pairing,
-- Forget Pairing, Use This Address, Use Quick Start Mode, Use Last Input At
-- Power On, Restart TV, Refresh, Test Connection, Diagnostics. Each is a
-- LUA_ACTION whose ACTION is the <command> element [FUND
-- 12.3_custom_select_implementation/_1-Overview.md, "Action Command"], here
-- the action's own name, so common/dispatch.lua finds it under the name with
-- "_" for spaces. The XML is docs/driver-xml-surface.md, built from
-- ACTIONS; the specs check that the two agree.
--
-- Rules it keeps:
--   - Pairing only on a click (D5, T98): Pair TV, Enter PIN, Cancel Pairing
--     and Forget Pairing call vz.pairing and nothing else does. The PIN is an
--     action parameter, never a property (property values land in project
--     backups) and never logged.
--   - The TV's configuration changes only on a click and only to a value
--     from its own option list, read back (D8, D9, D10, T102): Use Quick
--     Start Mode writes the power-mode item's own "Quick Start" element, Use
--     Last Input At Power On the power-on input's own "last" element, through
--     vz.client's write-then-verify (set). Nothing here writes on its own.
--   - The menu catalogue is read (probe) once a run when the TV is on and
--     paired, at most once an hour unless Refresh asks, and the power-mode
--     item once more each time the TV comes on (the owner's minimise-polling
--     rule; the menus push nothing, R§9.3). Each feature's paths are tried in
--     order (the 2016-2018 tree first, R§8.2); a path the firmware lacks
--     answers 404 (kind not_found) and the next is tried; a feature with no
--     path is "not offered by this TV" and its action or command says so. Any
--     other failure ends the probe and keeps what was known. Restart alone is
--     also found by its own name when none of its fixed paths answers (the
--     E65-E1 lists "Reboot TV" first in its System menu under a CNAME no
--     source knows, hardware finding of 2026-12-06): the listings of System,
--     Admin & Privacy and Support are read (the static tree, the dynamic one
--     when the static gives no such item) and the one item adopted that is
--     a T_ACTION_V1 named exactly "Reboot TV", "Restart TV", "Reboot",
--     "Restart" or "Soft Power Cycle" (trimmed, any case), never one whose
--     NAME or CNAME holds reset, factory, clear, update, delete or erase,
--     never on a partial match, none when two match (actions.restart_rule);
--     its own item is then read like a fixed path's and recorded under its
--     path. A failed search ends nothing: the feature stays not offered (or
--     keeps the path an earlier search found). List choices
--     come from the item's own ELEMENTS (the dynamic tree for T_LIST_X_V1,
--     the static tree for T_LIST_V1), ranges from the static tree's MINIMUM
--     and MAXIMUM (R§1.4, R§8.1, R§8.3); without them nothing is written.
--     What was found (never a value) is persisted under MENUS_KEY, so
--     GetCommandParamList has the TV's lists after a restart.
--   - Menu actions (blank screen, restart) go as REQUEST "ACTION" first; if
--     the TV refuses that verb (kind invalid or failure, as newer firmware
--     answers MODIFY with PROXY_ERROR the other way round, R§8.3), once as
--     the 2017-era MODIFY "T_ACTION_V1"; the verb that worked is kept.
--     Which one the E65 takes is hardware check R§13 step 19.
--   - Diagnostics writes a report to the log with no private data: the
--     serial's last four characters only, no token, no MAC, no address, no
--     cast, room or device names (C6, D4).
--   - Outcomes go to Last Action (vz.rows), at most 40 characters.
--
-- The static tree has no builder in vz.proto; static_desc below derives its
-- descriptor from proto.menu_get's (same validated path, /static/ for
-- /dynamic/), so vz.proto stays the one place paths are checked.
--
-- Control4 AV guidelines met (docs/c4-av-guidelines.md): T59 (actions are
-- for set-up, each with a unique sort_order), T96 (the PIN and the token
-- never logged), T98 (pairing only on a click), T102 (TV settings only from
-- its own lists, only on a click), T56 (outcomes say what to do).
--
-- API (contract §7's owners are called as written there):
--   local actions = require("vz.actions").new(ctx)
--   ctx: address (find(done(offers, text)), use(ip | nil, done(ok, text)),
--        current()), pairing (start(),
--        enter_pin(pin), cancel(), forget(), state()), client (vz.client),
--        poller (kick(), state()), rows (last_action, refresh_inputs,
--        power_mode, show, get, snapshot), programming (power_mode, vars,
--        counts), proto (default vz.proto), log, timer, now_ms, persist
--        ({ get, set }), device_info() (vz.proto.parse_device_info's table
--        of the paired TV, or nil), driver_version(), os_version(),
--        on_refresh() (the driver's own part of Refresh)
--   actions:run(name, params)           an action by name ("Find TV" or "Find_TV")
--   actions:register(dispatch)          fills dispatch.actions
--   actions:probe(force, done(ok, kind)) the menu catalogue
--   actions:on_change(field, new, old)  vz.poller's fields (power: probe or
--                                       the power-mode read)
--   actions:menu(feature) -> copy|nil   a catalogue entry
--   actions:power_mode_setting() -> text|nil  for vz.power
--   actions:menu_options(feature) -> list|nil   the TV's own choices
--   actions:menu_set(feature, value, done(ok, detail))
--   actions:menu_action(feature, done(ok, detail))
--   actions:diagnostics() -> lines      also written to the log
--   actions:stop()
--   actions.restart_named(item), actions.restart_rule(item) -> ok, why
--                                       the name search's rule, for the specs

local identity = require("vz.identity")
local num = require("common.num")
local rows_mod = require("vz.rows")

local actions = {}

actions.MENUS_KEY = "vz.menus"
actions.PROBE_MIN_MS = 3600000
actions.CONFIRM_FORGET = "Yes, forget"
actions.ELEMENTS_MAX = 64

-- §4, in sort_order (from 0). params as in driver.xml.
actions.ACTIONS = {
	{ name = "Find TV" },
	{ name = "Pair TV" },
	{ name = "Enter PIN", params = { { name = "PIN", type = "STRING" } } },
	{ name = "Cancel Pairing" },
	{ name = "Forget Pairing", params = {
		{ name = "Confirm", type = "LIST", items = { "No", actions.CONFIRM_FORGET }, default = "No" } } },
	{ name = "Use This Address", params = { { name = "Address", type = "STRING" } } },
	{ name = "Use Quick Start Mode" },
	{ name = "Use Last Input At Power On" },
	{ name = "Restart TV" },
	{ name = "Refresh" },
	{ name = "Test Connection" },
	{ name = "Diagnostics" },
}

-- The menu catalogue: each feature's kind and its paths under tv_settings,
-- the 2016-2018 tree first (R§8.2, R§1.8, R§6; R§3 for the reboot action,
-- support/restart_tv as newer firmware's clients know it). `discover`: the
-- menus whose listings are searched by name when no path answers (restart).
actions.MENUS = {
	{ feature = "power_mode", kind = "list", paths = { "system/power_mode", "system/power/power_mode" } },
	{ feature = "input_at_power_on", kind = "list",
		paths = { "system/power/input_at_power_on", "system/input_at_power_on" } },
	{ feature = "restart", kind = "action",
		paths = { "system/reset_and_admin/service_reset", "system/soft_power_cycle", "admin_and_privacy/soft_power_cycle",
			"support/restart_tv" },
		-- Paths adopted, and fired, only while the TV names the item as a
		-- restart (restart_named): service_reset sits beside factory_reset.
		named = { ["system/reset_and_admin/service_reset"] = true },
		discover = { "system", "admin_and_privacy", "support" } },
	{ feature = "sleep_timer", kind = "list", paths = { "timers/sleep_timer", "system/timers/sleep_timer" } },
	{ feature = "blank_screen", kind = "action", paths = { "timers/blank_screen", "system/timers/blank_screen" } },
	{ feature = "picture_mode", kind = "list", paths = { "picture/picture_mode" } },
	{ feature = "bass", kind = "value", paths = { "audio/bass" } },
	{ feature = "treble", kind = "value", paths = { "audio/treble" } },
	{ feature = "balance", kind = "value", paths = { "audio/balance" } },
}
local MENU_DEF = {}
for _, def in ipairs(actions.MENUS) do
	MENU_DEF[def.feature] = def
end

-- The verbs of a refused menu action that send it again as the older verb.
local LEGACY_AFTER = { invalid = true, failure = true }

-- The names a restart action is adopted under, trimmed and case-folded
-- (exact matches only), and the words that forbid adopting an item whatever
-- its name (in its NAME or its CNAME, any case).
actions.RESTART_NAMES = { "reboot tv", "restart tv", "reboot", "restart", "soft power cycle" }
actions.NEVER_ADOPT = { "reset", "factory", "clear", "update", "delete", "erase" }
local RESTART_NAME = {}
for _, n in ipairs(actions.RESTART_NAMES) do
	RESTART_NAME[n] = true
end

-- Helpers ------------------------------------------------------------------------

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

-- A field of a decoded JSON object in any case (keys come in mixed case
-- across firmware, R§1.4).
local function field(t, name)
	if type(t) ~= "table" then
		return nil
	end
	local v = t[name]
	if v == nil then
		v = t[string.lower(name)]
	end
	if v == nil then
		for k, x in pairs(t) do
			if type(k) == "string" and string.upper(k) == name then
				return x
			end
		end
	end
	return v
end

local function text_of(v)
	if type(v) == "number" then
		return tostring(v)
	end
	return identity.clean(v, 64)
end

-- An IPv4 address as four numbers 0..255, or nil.
function actions.ipv4(s)
	s = trim(s)
	local a, b, c, d = string.match(s, "^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	if not a then
		return nil
	end
	for _, part in ipairs({ a, b, c, d }) do
		if #part > 3 or tonumber(part) > 255 then
			return nil
		end
	end
	return string.format("%d.%d.%d.%d", tonumber(a), tonumber(b), tonumber(c), tonumber(d))
end

-- The PIN as typed: digits only (spaces dropped), 4 to 8 of them; nil otherwise.
function actions.pin(s)
	local digits = string.gsub(trim(s), "%s+", "")
	if not string.match(digits, "^%d%d%d%d%d?%d?%d?%d?$") then
		return nil
	end
	return digits
end

-- The item a menu read answered for `path`: the one whose CNAME is the
-- path's last segment, or the only item when it is no submenu; nil otherwise.
local function find_item(items, path)
	if type(items) ~= "table" then
		return nil
	end
	local last = string.lower(string.match(path, "([^/]+)$") or "")
	for _, item in ipairs(items) do
		if type(item) == "table" and string.lower(tostring(field(item, "CNAME") or "")) == last then
			return item
		end
	end
	if #items == 1 and type(items[1]) == "table" then
		local kind = string.upper(tostring(field(items[1], "TYPE") or ""))
		if field(items[1], "CNAME") == nil and not string.find(kind, "^T_MENU") then
			return items[1]
		end
	end
	return nil
end

-- An item's ELEMENTS as a list of strings (strings, numbers, or tables
-- with VALUE or NAME), or nil when it has none.
local function elements_of(item)
	local raw = field(item, "ELEMENTS")
	if type(raw) ~= "table" or #raw == 0 then
		return nil
	end
	local out = {}
	for _, e in ipairs(raw) do
		local s = type(e) == "table" and (text_of(field(e, "VALUE")) or text_of(field(e, "NAME"))) or text_of(e)
		if s then
			out[#out + 1] = s
		end
		if #out >= actions.ELEMENTS_MAX then
			break
		end
	end
	return #out > 0 and out or nil
end

local function is_action_type(kind)
	return type(kind) == "string" and string.upper(trim(kind)) == "T_ACTION_V1"
end

-- Whether a menu item answers to one of the restart names: a T_ACTION_V1
-- whose NAME, trimmed and case-folded, is exactly one of RESTART_NAMES.
function actions.restart_named(item)
	if type(item) ~= "table" or not is_action_type(field(item, "TYPE")) then
		return false
	end
	local name = field(item, "NAME")
	return type(name) == "string" and RESTART_NAME[string.lower(trim(name))] == true
end

-- The whole rule for adopting a restart action found by its name: named as
-- above, its CNAME one plain path segment, and neither NAME nor CNAME
-- holding a NEVER_ADOPT word. true, or false and why.
function actions.restart_rule(item)
	if not actions.restart_named(item) then
		return false, "not an action named as a restart"
	end
	local cname = field(item, "CNAME")
	if type(cname) ~= "string" or not string.find(cname, "^[%w_%-]+$") then
		return false, "no plain CNAME"
	end
	local name, lower_cname = string.lower(field(item, "NAME")), string.lower(cname)
	for _, word in ipairs(actions.NEVER_ADOPT) do
		if string.find(name, word, 1, true) or string.find(lower_cname, word, 1, true) then
			return false, "it mentions " .. word
		end
	end
	return true
end

-- A feature's own fixed path, or nil.
local function fixed_path(def, path)
	for _, p in ipairs(def.paths) do
		if p == path then
			return p
		end
	end
	return nil
end

-- Whether a persisted path is one the name search could have adopted:
-- <menu>/<cname> under one of def.discover, the entry passing the rule.
local function discovered_ok(def, e)
	local parent, cname = string.match(tostring(e.path or ""), "^([^/]+)/([^/]+)$")
	if not parent or type(def.discover) ~= "table" then
		return false
	end
	local known = false
	for _, p in ipairs(def.discover) do
		known = known or p == parent
	end
	return known and actions.restart_rule({ NAME = e.name, TYPE = e.type, CNAME = cname }) == true
end

-- Object -------------------------------------------------------------------------

local A = {}
A.__index = A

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

local function report(self, text)
	local rows = self._rows
	if type(rows) == "table" and type(rows.last_action) == "function" then
		local ok, err = pcall(rows.last_action, rows, text)
		if not ok then
			say(self, "warn", "actions: Last Action failed: %s", tostring(err))
		end
		return
	end
	say(self, "info", "Last Action: %s", text)
end

-- An owner's answer to an action (vz.pairing answers true | false, text):
-- a text is the outcome to show as it is (the owners write texts for Last
-- Action); false without one a refusal; anything else leaves Last Action
-- to the owner.
local function outcome(self, what, ok, a, b)
	if not ok then
		say(self, "warn", "actions: %s failed: %s", what, tostring(a))
		return report(self, what .. ": failed, see the log")
	end
	if type(a) == "string" and a ~= "" then
		return report(self, a)
	end
	if type(b) == "string" and b ~= "" then
		return report(self, b)
	end
	if a == false then
		return report(self, what .. ": refused")
	end
end

-- A done(ok_or_list, text) for an owner that answers later (vz.address's
-- find and use): its text, when it gives one, is the outcome.
local function later(self, what)
	return function(a, text)
		if type(text) == "string" and text ~= "" then
			report(self, text)
		elseif a == false then
			report(self, what .. ": refused")
		end
	end
end

-- Calls owner:method(...) when the owner has it, reporting the outcome.
local function call_owner(self, what, owner, method, ...)
	if type(owner) ~= "table" or type(owner[method]) ~= "function" then
		return report(self, what .. ": not available yet")
	end
	return outcome(self, what, pcall(owner[method], owner, ...))
end

local function paired(self)
	return type(self._client) == "table" and ask(self._client, "paired") == true
end

local function save_menus(self)
	local out = {}
	for feature, e in pairs(self._menus) do
		if type(e) == "table" and e.found ~= nil then
			out[feature] = { found = e.found, path = e.path, type = e.type, elements = e.elements, min = e.min,
				max = e.max, verb = e.verb, name = e.name }
		end
	end
	if type(self._persist) == "table" and type(self._persist.set) == "function" then
		local ok, err = pcall(self._persist.set, actions.MENUS_KEY, out)
		if not ok then
			say(self, "warn", "actions: the menu catalogue could not be persisted: %s", tostring(err))
		end
	end
end

-- The persisted catalogue, each entry checked field by field (a value of
-- another shape is dropped, never trusted).
local function load_menus(self)
	if type(self._persist) ~= "table" or type(self._persist.get) ~= "function" then
		return {}
	end
	local ok, saved = pcall(self._persist.get, actions.MENUS_KEY)
	if not ok or type(saved) ~= "table" then
		return {}
	end
	local out = {}
	for feature, def in pairs(MENU_DEF) do
		local e = saved[feature]
		if type(e) == "table" and type(e.found) == "boolean" then
			local entry = { found = e.found }
			local discovered = e.found and fixed_path(def, e.path) == nil and discovered_ok(def, e)
			if e.found and (fixed_path(def, e.path) or discovered) then
				entry.path = e.path
				entry.name = discovered and text_of(e.name) or nil
				entry.type = text_of(e.type)
				entry.elements = type(e.elements) == "table" and elements_of({ ELEMENTS = e.elements }) or nil
				entry.min, entry.max = num.finite(e.min), num.finite(e.max)
				entry.verb = (e.verb == "action" or e.verb == "legacy") and e.verb or nil
				out[feature] = entry
			elseif not e.found then
				out[feature] = entry
			end
		end
	end
	return out
end

local function static_desc(proto, path)
	local desc = proto.menu_get(path)
	desc.path = string.gsub(desc.path, "^/menu_native/dynamic/", "/menu_native/static/")
	desc.name = "menu_static:" .. path
	return desc
end

local function publish_power_mode(self)
	local e = self._menus.power_mode
	if type(e) ~= "table" or e.found == nil then
		return
	end
	if e.found then
		ask(self._rows, "power_mode", e.value, true)
		ask(self._programming, "power_mode", e.value)
	else
		ask(self._rows, "power_mode", nil, false)
		ask(self._programming, "power_mode", nil)
	end
end

-- The static tree's ELEMENTS, MINIMUM and MAXIMUM for an entry; done() always.
local function read_static(self, entry, done)
	local ok, desc = pcall(static_desc, self._proto, entry.path)
	if not ok then
		return done()
	end
	self._client:request(desc, function(r)
		local item = type(r) == "table" and r.ok and find_item(r.items, entry.path) or nil
		if item then
			entry.elements = entry.elements or elements_of(item)
			entry.min = entry.min or num.finite(field(item, "MINIMUM"))
			entry.max = entry.max or num.finite(field(item, "MAXIMUM"))
		end
		done()
	end)
end

-- The name search's helpers ------------------------------------------------------

-- A menu's listing: the static tree's when it holds an item named as a
-- restart, else the dynamic tree's. done(items) or done(nil, "absent" | kind).
local function read_listing(self, menu, done)
	local function dynamic()
		local ok, desc = pcall(self._proto.menu_get, menu)
		if not ok then
			return done(nil, "absent")
		end
		self._client:request(desc, function(r)
			if type(r) ~= "table" then
				return done(nil, "error")
			elseif r.ok then
				return done(type(r.items) == "table" and r.items or {})
			elseif r.kind == "not_found" then
				return done(nil, "absent")
			end
			done(nil, tostring(r.kind))
		end)
	end
	local ok, desc = pcall(static_desc, self._proto, menu)
	if not ok then
		return dynamic()
	end
	self._client:request(desc, function(r)
		if type(r) == "table" and r.ok and type(r.items) == "table" then
			for _, item in ipairs(r.items) do
				if actions.restart_named(item) then
					return done(r.items)
				end
			end
		end
		dynamic()
	end)
end

local function describe_item(menu, item)
	return string.format("%s/%s (%s)", menu, identity.clean(field(item, "CNAME"), 32) or "?",
		identity.clean(field(item, "NAME"), 32) or "?")
end

-- The one item the listings of def.discover name as a restart:
-- done(path, name), or done(nil, nil, failure kind) when a listing could not
-- be read; nil, nil, nil when none (or more than one) is to be adopted.
local function find_by_name(self, def, done)
	local matches, i = {}, 0
	local function step()
		i = i + 1
		local menu = def.discover[i]
		if not menu then
			if #matches ~= 1 then
				if #matches > 1 then
					local names = {}
					for k, m in ipairs(matches) do
						names[k] = describe_item(m.menu, m.item)
					end
					say(self, "warn", "actions: %s: %d items named as a restart, so none is used: %s", def.feature,
						#matches, table.concat(names, ", "))
				end
				return done(nil)
			end
			local m = matches[1]
			local ok, why = actions.restart_rule(m.item)
			if not ok then
				say(self, "warn", "actions: %s: %s is not used: %s", def.feature, describe_item(m.menu, m.item), why)
				return done(nil)
			end
			local path = m.menu .. "/" .. field(m.item, "CNAME")
			if not pcall(self._proto.menu_action, path) then
				say(self, "warn", "actions: %s: %s is a path the driver never writes", def.feature, path)
				return done(nil)
			end
			return done(path, field(m.item, "NAME"))
		end
		read_listing(self, menu, function(items, kind)
			if items == nil and kind ~= "absent" then
				return done(nil, nil, kind)
			end
			for _, item in ipairs(items or {}) do
				say(self, "debug", "actions: %s: %s lists %s, %s", def.feature, menu, describe_item(menu, item),
					tostring(field(item, "TYPE")))
				if actions.restart_named(item) then
					matches[#matches + 1] = { menu = menu, item = item }
				end
			end
			step()
		end)
	end
	step()
end

-- Restart by name, when none of its fixed paths answered: the item found is
-- read again under its own path (the read a fixed path gets) and must still
-- pass the rule. done() always; the entry is set (found, not offered, or the
-- path an earlier search found, kept when a read fails).
local function discover(self, def, previous, done)
	local function keep_or_absent(kind)
		say(self, "info", "actions: %s: the menu search stopped: %s", def.feature, tostring(kind))
		local kept = type(previous) == "table" and previous.found and previous.path
			and not fixed_path(def, previous.path) and previous or nil
		self._menus[def.feature] = kept or { found = false }
		done()
	end
	find_by_name(self, def, function(path, name, failed)
		if failed then
			return keep_or_absent(failed)
		elseif not path then
			self._menus[def.feature] = { found = false }
			return done()
		end
		self._client:request(self._proto.menu_get(path), function(r)
			if type(r) ~= "table" or (not r.ok and r.kind ~= "not_found") then
				return keep_or_absent(type(r) == "table" and r.kind or "error")
			end
			local item = r.ok and find_item(r.items, path) or nil
			local cname = string.match(path, "([^/]+)$")
			local check = item and { NAME = field(item, "NAME") or name, TYPE = field(item, "TYPE"), CNAME = cname }
			if not (check and actions.restart_rule(check)) then
				say(self, "warn", "actions: %s: %s did not read back as that action", def.feature, path)
				self._menus[def.feature] = { found = false }
				return done()
			end
			say(self, "info", "actions: %s: found by its name at %s", def.feature, path)
			self._menus[def.feature] = { found = true, path = path, name = text_of(check.NAME),
				type = text_of(field(item, "TYPE")),
				verb = type(previous) == "table" and previous.path == path and previous.verb or nil }
			done()
		end)
	end)
end

-- One feature: done("found" | "absent" | "error", kind).
local function probe_feature(self, def, done)
	local i = 0
	local previous = self._menus[def.feature]
	local function next_path()
		i = i + 1
		local path = def.paths[i]
		if not path and def.discover then
			return discover(self, def, previous, function()
				done(self._menus[def.feature].found and "found" or "absent")
			end)
		elseif not path then
			self._menus[def.feature] = { found = false }
			return done("absent")
		end
		local ok, desc = pcall(self._proto.menu_get, path)
		if not ok then
			return next_path()
		end
		self._client:request(desc, function(r)
			if type(r) ~= "table" then
				return done("error", "error")
			end
			if r.kind == "not_found" then
				return next_path()
			end
			if not r.ok then
				return done("error", r.kind)
			end
			local item = find_item(r.items, path)
			if not item then
				return next_path()
			end
			if def.named and def.named[path] and not actions.restart_named(item) then
				say(self, "warn", "actions: %s: %s is not named as a restart (%s): not used", def.feature, path,
					tostring(identity.clean(field(item, "NAME"), 32)))
				return next_path()
			end
			local entry = { found = true, path = path, type = text_of(field(item, "TYPE")),
				value = text_of(field(item, "VALUE")), elements = elements_of(item),
				min = num.finite(field(item, "MINIMUM")), max = num.finite(field(item, "MAXIMUM")),
				verb = type(previous) == "table" and previous.path == path and previous.verb or nil }
			self._menus[def.feature] = entry
			local needs_static = (def.kind == "list" and entry.elements == nil)
				or (def.kind == "value" and (entry.min == nil or entry.max == nil))
			if not needs_static then
				return done("found")
			end
			read_static(self, entry, function()
				done("found")
			end)
		end)
	end
	next_path()
end

local function finish_probe(self, ok, kind)
	self._probing = false
	if ok then
		self._probed_at = self._now()
	end
	save_menus(self)
	publish_power_mode(self)
	local waiters = self._waiters
	self._waiters = {}
	for _, fn in ipairs(waiters) do
		local cb_ok, err = pcall(fn, ok, kind)
		if not cb_ok then
			say(self, "warn", "actions: a probe callback failed: %s", tostring(err))
		end
	end
end

function A:probe(force, done)
	done = type(done) == "function" and done or function() end
	if self._stopped then
		return done(false, "stopped")
	end
	if self._probing then
		self._waiters[#self._waiters + 1] = done
		return
	end
	local now = self._now()
	if not force and self._probed_at and now - self._probed_at < actions.PROBE_MIN_MS then
		return done(true)
	end
	if not paired(self) then
		return done(false, "unpaired")
	end
	self._probing = true
	self._waiters = { done }
	local i = 0
	local function step()
		i = i + 1
		local def = actions.MENUS[i]
		if not def then
			return finish_probe(self, true)
		end
		probe_feature(self, def, function(status, kind)
			if status == "error" then
				say(self, "info", "actions: the menu read stopped at %s: %s", def.feature, tostring(kind))
				return finish_probe(self, false, kind)
			end
			step()
		end)
	end
	step()
end

-- The power-mode item's value again (each time the TV comes on).
local function refresh_power_mode(self)
	local e = self._menus.power_mode
	if type(e) ~= "table" or not e.found or not paired(self) then
		return
	end
	local ok, desc = pcall(self._proto.menu_get, e.path)
	if not ok then
		return
	end
	self._client:request(desc, function(r)
		local item = type(r) == "table" and r.ok and find_item(r.items, e.path) or nil
		if item then
			e.value = text_of(field(item, "VALUE"))
			publish_power_mode(self)
		end
	end)
end

function A:on_change(field_name, new)
	if field_name ~= "power" or new ~= true then
		return
	end
	if self._probed_at == nil then
		self:probe(false)
	else
		refresh_power_mode(self)
	end
end

function A:menu(feature)
	local e = self._menus[feature]
	if type(e) ~= "table" then
		return nil
	end
	local copy = {}
	for k, v in pairs(e) do
		copy[k] = v
	end
	return copy
end

-- The TV's Power Mode setting as last read ("Quick Start", "Eco Mode", ...),
-- or nil: vz.power's ctx.power_mode_setting.
function A:power_mode_setting()
	local e = self._menus.power_mode
	return type(e) == "table" and e.found and e.value or nil
end

function A:menu_options(feature)
	local e = self._menus[feature]
	local list = type(e) == "table" and e.found and e.elements or nil
	if list == nil and feature == "picture_mode" and not (type(e) == "table" and e.found == false) then
		local info = type(self._device_info) == "function" and select(2, pcall(self._device_info)) or nil
		list = type(info) == "table" and type(info.picture_modes) == "table" and #info.picture_modes > 0
			and info.picture_modes or nil
	end
	if type(list) ~= "table" then
		return nil
	end
	local copy = {}
	for i, v in ipairs(list) do
		copy[i] = v
	end
	return copy
end

-- The entry a write uses, or nil and why not.
local function writable(self, feature, kind)
	local def = MENU_DEF[feature]
	if not def or def.kind ~= kind then
		return nil, "not a setting the driver writes"
	end
	local e = self._menus[feature]
	if type(e) ~= "table" or e.found == nil then
		if feature == "picture_mode" and self:menu_options(feature) then
			e = { found = true, path = def.paths[1] }
			self._menus[feature] = e
		else
			return nil, "not read yet: run Refresh"
		end
	end
	if not e.found then
		return nil, "not offered by this TV"
	end
	if not paired(self) then
		return nil, "pair the TV first"
	end
	return e
end

local function same_value(a, b)
	if type(b) == "number" then
		return tonumber(a) == b
	end
	return a == b or (type(a) == "string" and squash(a) == squash(b) and squash(b) ~= "")
end

function A:menu_set(feature, value, done)
	done = type(done) == "function" and done or function() end
	local def = MENU_DEF[feature]
	local e, why = writable(self, feature, def and def.kind == "value" and "value" or "list")
	if not e then
		return done(false, why)
	end
	local v
	if def.kind == "list" then
		for _, o in ipairs(self:menu_options(feature) or {}) do
			if o == value or (v == nil and squash(o) == squash(value) and squash(value) ~= "") then
				v = o
			end
		end
		if v == nil then
			return done(false, "not one of the TV's options")
		end
	else
		local n = num.int(value)
		if e.min == nil or e.max == nil then
			return done(false, "the TV's range is unknown")
		end
		if n == nil or n < e.min or n > e.max then
			return done(false, string.format("from %d to %d", e.min, e.max))
		end
		v = n
	end
	local proto = self._proto
	self._client:set(function(h)
		return proto.menu_set(e.path, v, h)
	end, proto.menu_get(e.path), { expect = function(current)
		return same_value(current, v)
	end }, function(r)
		if type(r) == "table" and r.ok then
			e.value = type(v) == "number" and tostring(v) or v
			if feature == "power_mode" then
				publish_power_mode(self)
			end
			return done(true, v)
		end
		local kind = type(r) == "table" and r.kind or "failed"
		done(false, kind == "unconfirmed" and "the TV did not take it" or kind)
	end)
end

function A:menu_action(feature, done)
	done = type(done) == "function" and done or function() end
	local e, why = writable(self, feature, "action")
	if not e then
		return done(false, why)
	end
	local proto = self._proto
	local function try(legacy)
		self._client:set(function(h)
			return proto.menu_action(e.path, h, legacy)
		end, proto.menu_get(e.path), { absolute = false }, function(r)
			if type(r) == "table" and r.ok then
				local verb = legacy and "legacy" or "action"
				if e.verb ~= verb then
					e.verb = verb
					save_menus(self)
				end
				return done(true)
			end
			local kind = type(r) == "table" and r.kind or "failed"
			if not legacy and e.verb == nil and LEGACY_AFTER[kind] then
				say(self, "info", "actions: %s refused REQUEST ACTION (%s); trying MODIFY T_ACTION_V1", feature, kind)
				return try(true)
			end
			done(false, kind)
		end)
	end
	local def = MENU_DEF[feature]
	if not (def and def.named and def.named[e.path]) then
		return try(e.verb == "legacy")
	end
	-- Read the item again right before firing: fired only while the TV still
	-- names it as a restart (it sits beside factory_reset).
	self._client:request(proto.menu_get(e.path), function(r)
		local item = type(r) == "table" and r.ok and find_item(r.items, e.path) or nil
		if not (item and actions.restart_named(item)) then
			say(self, "warn", "actions: %s: %s does not read as a restart: nothing sent", feature, e.path)
			return done(false, "not a restart")
		end
		try(e.verb == "legacy")
	end)
end

-- Actions ------------------------------------------------------------------------

local ACT = {}

ACT["Find_TV"] = function(self)
	report(self, "Find TV: searching the network")
	call_owner(self, "Find TV", self._address, "find", later(self, "Find TV"))
end

ACT["Pair_TV"] = function(self)
	report(self, "Pair TV: asking the TV for a PIN")
	call_owner(self, "Pair TV", self._pairing, "start")
end

ACT["Enter_PIN"] = function(self, params)
	local pin = actions.pin(params.PIN)
	if not pin then
		return report(self, "Enter PIN: type the digits on the TV")
	end
	report(self, "Enter PIN: checking it with the TV")
	call_owner(self, "Enter PIN", self._pairing, "enter_pin", pin)
end

ACT["Cancel_Pairing"] = function(self)
	call_owner(self, "Cancel Pairing", self._pairing, "cancel")
end

ACT["Forget_Pairing"] = function(self, params)
	if params.Confirm ~= nil and params.Confirm ~= actions.CONFIRM_FORGET then
		return report(self, "Forget Pairing: pick Yes, forget")
	end
	call_owner(self, "Forget Pairing", self._pairing, "forget")
end

-- Empty: the only TV Find TV listed (vz.address's use(nil)).
ACT["Use_This_Address"] = function(self, params)
	local typed = trim(params.Address)
	local ip = nil
	if typed ~= "" then
		ip = actions.ipv4(typed)
		if not ip then
			return report(self, "Use This Address: type an IPv4 address")
		end
	end
	call_owner(self, "Use This Address", self._address, "use", ip, later(self, "Use This Address"))
end

-- An action on one menu feature, reading the catalogue first when it was
-- never read (a TV that was off or unpaired so far).
local function with_menu(self, what, feature, fn)
	local e = self._menus[feature]
	if type(e) == "table" and e.found ~= nil then
		return fn()
	end
	if not paired(self) then
		return report(self, what .. ": pair the TV first")
	end
	report(self, what .. ": reading the TV's settings")
	self:probe(false, function(ok, kind)
		local entry = self._menus[feature]
		if type(entry) == "table" and entry.found ~= nil then
			return fn()
		end
		report(self, string.format("%s: TV settings unreadable (%s)", what, tostring(ok and "none" or kind)))
	end)
end

-- Writes the first of the TV's own choices whose text contains `word`.
local function set_choice(self, what, feature, word, done_text)
	with_menu(self, what, feature, function()
		local e = self._menus[feature]
		if not e.found then
			return report(self, what .. ": not offered by this TV")
		end
		local target
		for _, o in ipairs(self:menu_options(feature) or {}) do
			if target == nil and string.find(string.lower(o), word, 1, true) then
				target = o
			end
		end
		if target == nil then
			return report(self, what .. ": no such choice on this TV")
		end
		if e.value == target then
			return report(self, string.format("%s: already set", what))
		end
		self:menu_set(feature, target, function(ok, detail)
			if ok then
				report(self, done_text)
			else
				report(self, string.format("%s: %s", what, tostring(detail)))
			end
		end)
	end)
end

ACT["Use_Quick_Start_Mode"] = function(self)
	set_choice(self, "Quick Start Mode", "power_mode", "quick", "Quick Start on: network power-on works")
end

ACT["Use_Last_Input_At_Power_On"] = function(self)
	set_choice(self, "Power-on input", "input_at_power_on", "last", "Power-on input: the last one used")
end

ACT["Restart_TV"] = function(self)
	with_menu(self, "Restart TV", "restart", function()
		self:menu_action("restart", function(ok, detail)
			-- The E65-E1 drops off the network before it answers the PUT
			-- (hardware 2026-12-06): a timeout there is the restart itself.
			if ok then
				report(self, "Restart TV: the TV is restarting")
			elseif detail == "timeout" then
				report(self, "Restart TV: the TV went silent, restarting")
			else
				report(self, "Restart TV: " .. tostring(detail))
			end
		end)
	end)
end

ACT["Refresh"] = function(self)
	report(self, "Refresh: reading the TV again")
	ask(self._poller, "kick")
	ask(self._rows, "refresh_inputs")
	if type(self._on_refresh) == "function" then
		local ok, err = pcall(self._on_refresh)
		if not ok then
			say(self, "warn", "actions: Refresh's driver part failed: %s", tostring(err))
		end
	end
	self:probe(true, function(ok, kind)
		if ok then
			report(self, "Refresh: done")
		elseif kind == "unpaired" then
			report(self, "Refresh: done; pair the TV for the rest")
		else
			report(self, "Refresh: TV settings unreadable (" .. tostring(kind) .. ")")
		end
	end)
end

local function no_answer_text(kind)
	if kind == "timeout" or kind == "unreachable" then
		return rows_mod.STATUS.no_answer
	elseif kind == "no_host" then
		return "Test Connection: no address; run Find TV"
	end
	return "Test Connection: the TV answered " .. tostring(kind)
end

-- vz.address's reasons for handing out no address (its current()).
local ADDRESS_WHY = {
	["no address"] = "Test Connection: no address; run Find TV",
	["not an address"] = "Test Connection: TV Address is no address",
	["not a TV"] = "Test Connection: not a TV there; run Find TV",
	["another TV"] = "Test Connection: another TV there; Find TV",
}

ACT["Test_Connection"] = function(self)
	local client = self._client
	if type(client) ~= "table" then
		return report(self, "Test Connection: not available yet")
	end
	if self._address ~= nil then
		local host, why = ask(self._address, "current")
		if host == nil and why == "not verified" then
			-- The token goes only to a checked address (T96): check it now.
			ask(self._address, "verify_now")
			return report(self, "Test Connection: checking the TV first")
		elseif host == nil then
			return report(self, ADDRESS_WHY[why] or ADDRESS_WHY["no address"])
		end
	end
	report(self, "Test Connection: asking the TV")
	local proto = self._proto
	local started = self._now()
	client:request(proto.device_info(), function(r)
		if type(r) ~= "table" or not r.ok then
			return report(self, no_answer_text(type(r) == "table" and r.kind or "failed"))
		end
		local ms = tonumber(r.ms) or (self._now() - started)
		local info = proto.parse_device_info(r)
		if type(info) ~= "table" or info.serial == nil then
			return report(self, "Test Connection: not a VIZIO TV")
		end
		local who = string.format("%s %s", identity.clean(info.model, 12) or "TV", identity.tail(info.serial))
		if ask(client, "auth_lost") then
			return report(self, "Answers; pairing lost: run Pair TV")
		end
		if not paired(self) then
			return report(self, "Answers, not paired: run Pair TV")
		end
		client:request(proto.current_input(), function(r2)
			if type(r2) == "table" and r2.ok then
				report(self, string.format("OK: %s, paired, %d ms", who, ms))
			elseif type(r2) == "table" and r2.kind == "requires_pairing" then
				report(self, "Answers; pairing lost: run Pair TV")
			else
				report(self, "Answers; keyed read: " .. tostring(type(r2) == "table" and r2.kind or "failed"))
			end
		end)
	end)
end

ACT["Diagnostics"] = function(self)
	self:diagnostics()
	report(self, "Diagnostics: written to the Lua log")
end

-- Diagnostics ------------------------------------------------------------------

local function yes_no(v)
	if v == nil then
		return "unknown"
	end
	return v and "yes" or "no"
end

local function menu_line(def, e)
	if type(e) ~= "table" or e.found == nil then
		return string.format("menu %s: not read yet", def.feature)
	elseif not e.found then
		return string.format("menu %s: not offered", def.feature)
	end
	local parts = { string.format("menu %s: %s", def.feature, tostring(e.path)) }
	if e.type then
		parts[#parts + 1] = tostring(e.type)
	end
	if e.elements then
		local names = {}
		for i, v in ipairs(e.elements) do
			names[i] = tostring(v)
		end
		parts[#parts + 1] = string.format("%d choices (%s)", #e.elements, table.concat(names, " | "))
	end
	if e.min and e.max then
		parts[#parts + 1] = string.format("%d..%d", e.min, e.max)
	end
	if e.verb then
		parts[#parts + 1] = "verb " .. e.verb
	end
	if e.value ~= nil and (def.kind == "list" or def.kind == "value") then
		parts[#parts + 1] = "value " .. tostring(e.value)
	end
	return table.concat(parts, ", ")
end

local function default_os_version()
	local ok, v = pcall(function()
		return C4:GetVersionInfo()
	end)
	local s = ok and type(v) == "table" and v.version or nil
	return type(s) == "string" and (string.match(s, "^(%d+%.%d+%.%d+)") or rows_mod.short_version(s)) or nil
end

local function default_driver_version()
	local ok, v = pcall(function()
		return C4:GetDriverConfigInfo("version")
	end)
	return ok and v ~= nil and tostring(v) or nil
end

-- Runs fn() under pcall: its answer, or nil.
local function try_call(fn)
	if type(fn) ~= "function" then
		return nil
	end
	local ok, v = pcall(fn)
	return ok and v or nil
end

function A:diagnostics()
	local lines = {}
	local function add(fmt, ...)
		local ok, s = pcall(string.format, fmt, ...)
		lines[#lines + 1] = ok and s or tostring(fmt)
	end
	add("driver %s, controller OS %s", tostring(try_call(self._driver_version) or "?"),
		tostring(try_call(self._os_version) or "?"))
	local info = try_call(self._device_info)
	if type(info) == "table" then
		add("TV %s, firmware %s, API %s, serial %s", identity.clean(info.model, 24) or "?",
			rows_mod.short_version(info.firmware) or "?", rows_mod.short_version(info.api_version) or "?",
			identity.tail(info.serial))
	else
		add("TV not identified yet")
	end
	local client = self._client
	local host, why = ask(self._address, "current")
	local addr = self._address == nil and "?" or (host ~= nil and "verified")
		or ("none: " .. (identity.clean(why, 24) or "unknown"))
	add("address %s, reachable %s, paired %s, pairing lost %s", addr,
		yes_no(ask(client, "reachable")), yes_no(ask(client, "paired")), yes_no(ask(client, "auth_lost")))
	local pstate = ask(self._pairing, "state")
	pstate = type(pstate) == "table" and (pstate.state or pstate.kind) or pstate
	add("pairing state %s", identity.clean(pstate, 24) or "?")
	local st = ask(self._poller, "state")
	st = type(st) == "table" and st or {}
	local since = st.last_ok_ms and math.floor((self._now() - st.last_ok_ms) / 1000) or nil
	add("power %s, input %s, app %s, volume %s, last answer %s",
		rows_mod.power_text(st.power), identity.clean(st.input, 16) or "?",
		rows_mod.app_text(st.app) ~= "" and rows_mod.app_text(st.app) or "none",
		rows_mod.volume_text(st.volume, st.mute), since and (since .. " s ago") or "never")
	for _, def in ipairs(actions.MENUS) do
		lines[#lines + 1] = menu_line(def, self._menus[def.feature])
	end
	add("client busy %s, waiting %s", yes_no(ask(client, "busy")), tostring(ask(client, "queued") or "?"))
	local vars = ask(self._programming, "vars")
	if type(vars) == "table" then
		local parts = {}
		for _, name in ipairs({ "POWER", "INPUT", "INPUT_NAME", "APP", "VOLUME", "MUTE", "ONLINE", "POWER_MODE" }) do
			parts[#parts + 1] = name .. "=" .. tostring(vars[name] or "")
		end
		add("variables %s", table.concat(parts, " "))
	end
	local counts = ask(self._programming, "counts")
	if type(counts) == "table" then
		add("events fired %s, last %s", tostring(counts.fired or 0), tostring(counts.last or "none"))
	end
	for _, name in ipairs({ "Status", "Power State", "Power Mode", "Current App", "Volume", "TV", "Pairing" }) do
		local v = ask(self._rows, "get", name)
		if v ~= nil then
			add("row %s: %s", name, v)
		end
	end
	for _, line in ipairs(lines) do
		say(self, "always", "Diagnostics: %s", line)
	end
	return lines
end

-- Dispatch ---------------------------------------------------------------------

function A:run(name, params)
	local key = key_of(name)
	local fn = ACT[key]
	if not fn then
		say(self, "debug", "actions: no action %s", tostring(name))
		return false
	end
	local ok, err = pcall(fn, self, type(params) == "table" and params or {})
	if not ok then
		say(self, "error", "actions: %s failed: %s", key, tostring(err))
		report(self, tostring(name) .. ": failed, see the log")
		return false
	end
	return true
end

function A:register(dispatch)
	for _, a in ipairs(actions.ACTIONS) do
		local name = a.name
		dispatch.actions[key_of(name)] = function(params)
			return self:run(name, params)
		end
	end
end

-- OnDriverDestroyed: no probe starts afterwards (vz.client:stop() ends the
-- transfers and their callbacks).
function A:stop()
	self._stopped = true
	self._probing = false
	self._waiters = {}
end

local function default_now()
	return C4:GetTime()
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

function actions.new(ctx)
	ctx = ctx or {}
	local self = setmetatable({}, A)
	self._log = ctx.log or require("common.log")
	self._proto = ctx.proto or require("vz.proto")
	self._now = ctx.now_ms or default_now
	self._persist = ctx.persist or default_persist()
	self._address, self._pairing, self._client = ctx.address, ctx.pairing, ctx.client
	self._poller, self._rows, self._programming = ctx.poller, ctx.rows, ctx.programming
	self._device_info = ctx.device_info
	self._driver_version = ctx.driver_version or default_driver_version
	self._os_version = ctx.os_version or default_os_version
	self._on_refresh = ctx.on_refresh
	self._menus = load_menus(self)
	self._waiters = {}
	self._probing = false
	return self
end

-- Late wiring, for collaborators built after new().
function A:attach(deps)
	for _, k in ipairs({ "address", "pairing", "client", "poller", "rows", "programming" }) do
		if deps[k] ~= nil then
			self["_" .. k] = deps[k]
		end
	end
	if deps.device_info ~= nil then
		self._device_info = deps.device_info
	end
	if deps.on_refresh ~= nil then
		self._on_refresh = deps.on_refresh
	end
end

return actions
