-- VIZIO E65-E1 driver (#2, docs/v1-design.md): the wiring of the
-- vz.* modules into Director's entry points. Each module owns its part of
-- the contract (its header says which) and takes every collaborator through
-- its ctx; this file builds them in the order the module owners asked for,
-- hands Director's calls to them and tears them down again. It holds no
-- behaviour of its own beyond that glue, the scaffold's build kind, Driver
-- Version and dev-loop hook, and the two adapters below (power's view of the
-- address and of the client).
--
-- The scaffold this replaces (#1, docs/scaffold-design.md section 4) was
-- ported from corytron/c4-appletv-companion@9aaa899
-- src/appletv_companion/driver.lua; its build kind, Driver Version, dev-loop
-- and AllowExecute logic are kept as they were. From the Hue project
-- (corytron/c4-hue-driver at 215821c, its security review of 2026-11-13, I-4
-- to I-6) come the build kind: a dev build's Driver Version reads
-- "<build>-dev", a release build never loads the dev loop, even a copy an
-- earlier dev build left behind, and a release build locks Composer's Lua
-- command window.
--
-- Entry points and the SDK file of each (API = docs-driverworks-api,
-- FUND = docs-driverworks-fundamentals, under ~/c4-tools/reference/):
--   OnDriverInit, OnDriverLateInit, OnDriverDestroyed
--                                API 22_miscellaneous/_25-OnDriverInit.md,
--                                _25.1-OnDriverLateInit.md, _24-OnDriverDestroyed.md
--   ExecuteCommand, ReceivedFromProxy, OnPropertyChanged
--                                through common/dispatch.lua (its header)
--   TestCondition(name, tParams) FUND 10_conditionals/_4-USINGTHETESTCONDITIONFUNCTION.md
--   GetCommandParamList(command, param)
--                                FUND 9_commands/_1-COMMANDS.md (DYNAMIC_LIST)
--   ReceivedFromNetwork(binding, port, data)
--                                API 32_serial_network_device/_15-ReceivedFromNetwork.md
--   OnConnectionStatusChanged(binding, port, status)
--                                API 32_serial_network_device/_27-OnConnectionStatusChanged.md
-- Both network callbacks serve the mDNS binding vz.discovery creates
-- dynamically (6008): there is no static network connection (D2).
--
-- Order (the owners' wiring): OnDriverInit loads the store and adds the
-- eight variables (both safe there: API 22_miscellaneous/_25.2-SafeUsageTable.md);
-- OnDriverLateInit builds and starts everything else, because UpdateProperty,
-- SetTimer, SendToProxy, GetDeviceID and FireEventByID are not safe earlier.
-- Before late init every handler here is a no-op, apart from Debug Mode.
--
-- The dev loop's reload runs OnDriverDestroyed, this file again, then
-- OnDriverInit and OnDriverLateInit("DIT_UPDATING"), so all of this may run
-- twice in one Lua state: handlers are registered at load into the fresh
-- dispatch module, every timer armed by any module is cancelled in
-- OnDriverDestroyed, and a late init that runs again without a destroy tears
-- the earlier objects down first.

local log = require("common.log")
local dispatch = require("common.dispatch")
local store_mod = require("vz.store")
local address_mod = require("vz.address")
local client_mod = require("vz.client")
local poller_mod = require("vz.poller")
local pairing_mod = require("vz.pairing")
local power_mod = require("vz.power")
local tvproxy_mod = require("vz.tvproxy")
local rows_mod = require("vz.rows")
local programming_mod = require("vz.programming")
local actions_mod = require("vz.actions")

-- Prefix of every line this driver logs.
local LOG_PREFIX = "VIZIO E65-E1"
log.set_prefix(LOG_PREFIX)

-- What kind of build this is: tools/build.sh writes common/build_kind.lua
-- into every package, "dev" in a --dev build and "release" otherwise; the
-- specs have none, and then the kind is nil, neither. It is read afresh from
-- the package: an answer cached in package.loaded could be an earlier
-- install's, should Director keep a Lua state across an install (the Hue
-- project's I-6).
local build_kind = (function()
	package.loaded["common.build_kind"] = nil
	local ok, kind = pcall(require, "common.build_kind")
	return ok and (kind == "dev" or kind == "release") and kind or nil
end)()

-- Dev builds only (tools/build.sh --dev ships common/devloop.lua): the
-- driver fetches its code from a server on the LAN and reloads itself.
-- See docs/dev-loop.md. Release builds have no such module, so this is nil;
-- a release build does not even look for it.
local function optional(name)
	local ok, module = pcall(require, name)
	if ok then
		return module
	end
	-- Absent in release builds (expected); anything else is a real error that
	-- must be visible, since the loop is how the controller gets tested. A
	-- missing module reads "not found" under busted and "An unknown error
	-- occurred" on the controller [hardware 2026-10-24, the Hue project].
	local reason = tostring(module):lower()
	if not (reason:find("not found", 1, true) or reason:find("unknown error", 1, true)) then
		print("[ERROR] " .. LOG_PREFIX .. ": " .. name .. " failed to load: " .. tostring(module))
	end
	return nil
end
local devloop = nil
if build_kind ~= "release" then
	devloop = optional("common.devloop")
end

local late_init_done = false

-- The running objects, by name: store and seeds from OnDriverInit; rows,
-- programming, actions, address, client, poller, pairing, power and tvproxy
-- from OnDriverLateInit; nil before and after. Callbacks look their
-- collaborators up here when they run, never through a captured local, so a
-- callback that outlives its objects finds nothing instead of a stopped one.
local S = {}

-- Development command (signed, dev builds only): which button-bar buttons
-- Navigator shows, for finding what it draws (#24, proxy protocol 31.5
-- _5-Proxyinterface.md: UPDATE_TRANSPORTS_BUTTONS { replace }).
if devloop and type(devloop.set_signed_commands) == "function" then
	devloop.set_signed_commands({
		Transports_Buttons = function(params)
			C4:SendToProxy(5001, "UPDATE_TRANSPORTS_BUTTONS", { replace = tostring(params.LIST or "") })
		end,
		Proxy_Values = function()
			local level, muted, input = S.tvproxy:proxy_values()
			print(string.format("proxy values: volume %s, mute %s, input %s", tostring(level), tostring(muted),
				tostring(input)))
		end,
	})
end

-- The objects in the order OnDriverDestroyed stops them (pairing first, so
-- its one cancel goes before the client stops), with each one's stop method.
local TEARDOWN = {
	{ "pairing", "destroyed" }, { "client", "stop" }, { "poller", "stop" }, { "power", "stop" },
	{ "tvproxy", "stop" }, { "address", "stop" }, { "rows", "stop" }, { "programming", "stop" },
	{ "actions", "stop" },
}

-- obj:method(...) for the running object `name`, under pcall: its answers,
-- or nil when there is no such object or the call raised (logged).
local function ask(name, method, ...)
	local o = S[name]
	if type(o) ~= "table" or type(o[method]) ~= "function" then
		return nil
	end
	local ok, a, b = pcall(o[method], o, ...)
	if not ok then
		log.error("%s:%s failed: %s", name, method, tostring(a))
		return nil
	end
	return a, b
end

-- Properties ---------------------------------------------------------------

local function prop(name, value)
	C4:UpdateProperty(name, tostring(value == nil and "" or value))
end

-- Director answers the version lookup with nothing at the first init of a
-- device created by AddDevice [hardware 2026-10-24, the Hue project], so the
-- build's own stamp (common/build_version.lua, written by tools/build.sh) is
-- the fallback. A dev build reads "<build>-dev", so it is never taken for
-- the release with the same build number; the number itself is what
-- Composer compares.
local build_version_ok, build_version = pcall(require, "common.build_version")
local function driver_version()
	local v = C4:GetDriverConfigInfo("version")
	if v == nil or tostring(v) == "" then
		v = build_version_ok and tostring(build_version) or ""
	end
	v = tostring(v)
	if v ~= "" and build_kind == "dev" and not v:find("%-dev$") then
		v = v .. "-dev"
	end
	return v
end

-- Director fills a new device's property table late: at the first init of
-- a device created by AddDevice the replay of the properties reaches no
-- handler [hardware 2026-10-24, the Hue project], so late init writes the
-- read-only row itself (it has no property handler) and looks again twice
-- while it is empty. A late init run again starts over instead of adding a
-- second chain.
local version_timer = nil

local function cancel_version_timer()
	if version_timer then
		version_timer:Cancel()
		version_timer = nil
	end
end

local function show_driver_version(attempt)
	cancel_version_timer()
	local v = driver_version()
	prop("Driver Version", v)
	if v == "" and attempt < 3 then
		version_timer = C4:SetTimer(5000 * attempt, function()
			version_timer = nil
			show_driver_version(attempt + 1)
		end)
	end
end

-- Debug Mode: vz.rows' handler from late init on (On logs everything and
-- turns itself Off after 4 hours, T55); before it, the scaffold's plain
-- switch, so an early change is not lost.
dispatch.properties["Debug_Mode"] = function(value)
	if S.rows then
		S.rows:debug_mode(value)
	else
		log.set_debug(value == "On")
	end
end

-- The address rows are vz.address's, the two delays vz.power's; each module
-- takes the property's name as Composer shows it. Before late init (the
-- replay included) there is no module yet: address:start and power read
-- the values themselves.
for _, name in ipairs({ address_mod.PROP_ADDRESS, address_mod.PROP_SWITCH }) do
	dispatch.properties[(name:gsub("%s+", "_"))] = function(value)
		ask("address", "property_changed", name, value)
	end
end
for _, spec in pairs(power_mod.PROPERTIES) do
	local name = spec.name
	dispatch.properties[(name:gsub("%s+", "_"))] = function(value)
		ask("power", "property_changed", name, value)
	end
end

-- Another device of this driver's claim message (C4:SendToDevice, which
-- reaches ExecuteCommand; vz.address's header). Not a <commands> entry.
dispatch.commands[address_mod.SIBLING_COMMAND] = function(params)
	ask("address", "sibling", params)
end

-- Dev loop -------------------------------------------------------------------

local function trimmed(value)
	return tostring(value or ""):match("^%s*(.-)%s*$")
end

-- Dev Server (a development-only row of driver.xml): host:port of tools/devserver.py;
-- empty stops the loop. A value set before late init (the replay of the
-- properties) waits for late init, which starts the loop last. A release
-- build registers no handler: it has neither the row nor the module.
if devloop then
	dispatch.properties["Dev_Server"] = function(value)
		local host = trimmed(value)
		if host == "" then
			devloop.stop()
		elseif late_init_done then
			log.always("dev loop: starting against %s", host)
			devloop.start(host)
		end
	end
end

-- Adapters ---------------------------------------------------------------------

-- vz.power's view of the address: address:macs() answers { mac_eth,
-- mac_wifi }, while vz.power reads a list (or wired/eth/wifi fields), so the
-- two MACs are handed over as a list.
local power_address = {
	macs = function()
		local m = ask("address", "macs")
		local out = {}
		if type(m) == "table" then
			out[#out + 1] = m.mac_eth
			out[#out + 1] = m.mac_wifi
		end
		return out
	end,
}

-- vz.power's view of the client: the client itself, except that a power read
-- answered no_host (the address not verified, a TV that went silent) has
-- vz.address read the identity now (ET A5; a check already running is
-- joined), so a TV woken inside the ON's window is used inside it, not at the
-- next 60 s re-check, and waits for that check before power hears anything
-- (#40, #43): vz.address withholds the TV until its identity answers, after
-- a start or an update and after the TV stopped answering, so a no_host
-- alone says nothing about the TV now (an Eco TV switched on by its remote
-- stays withheld for up to a minute). When the check verifies the TV, the
-- read goes again and power gets the TV's answer; when it does not (silence,
-- another device, no address), power gets the no_host, now a verdict, and
-- takes it as before (silence or a missing address). address:recheck is the
-- check with a callback (verify_now has none); with the address already
-- unverified (a no_host says it is) it only tells on_change again, and it
-- answers every caller unless vz.address stops, which only the teardown
-- does, power stopping with it.
-- Power reads only during its sequences and once at start. The client's
-- reachability verdict goes along, so power can tell a no_host that means
-- the TV stopped answering (silence) from a missing address.
local power_client = {
	request = function(_, desc, done)
		local c = S.client
		if not c then
			return false
		end
		return c:request(desc, function(r)
			if type(r) ~= "table" or r.kind ~= "no_host" then
				return done(r)
			end
			local sent = false
			local function deliver(result)
				if not sent then
					sent = true
					done(result)
				end
			end
			local function again()
				local now_c = S.client
				if not now_c or now_c:request(desc, deliver) == false then
					deliver(r)
				end
			end
			local a = S.address
			if type(a) ~= "table" then
				return deliver(r)
			end
			if ask("address", "verified") then
				return again() -- verified since the client answered
			end
			local ok, err = pcall(a.recheck, a, function(same)
				if same then
					again()
				else
					deliver(r)
				end
			end)
			if not ok then
				log.error("address:recheck failed: %s", tostring(err))
				deliver(r)
			end
		end)
	end,
	keys = function(_, list, done)
		local c = S.client
		if not c then
			return false
		end
		return c:keys(list, done)
	end,
	paired = function()
		local c = S.client
		return c ~= nil and c:paired()
	end,
	reachable = function()
		local c = S.client
		if not c then
			return nil
		end
		return c:reachable()
	end,
}

-- Callbacks ----------------------------------------------------------------------

-- Fields of vz.poller's state that only a keyed read sets: a change of one
-- means the TV took the token again.
local KEYED = { input = true, volume = true, mute = true, app = true, inputs = true }

-- A poll value for the debug log: an app by its name, a list by its length,
-- never a table's address.
local function shown(field, v)
	if type(v) ~= "table" then
		return tostring(v)
	end
	if field == "app" then
		local name = rows_mod.app_text(v)
		return name ~= "" and name or "an app"
	end
	return string.format("%d item(s)", #v)
end

-- vz.poller's on_change: power goes to vz.power alone, which decides what
-- Control4 is told (ON and OFF reach the proxy through vz.power's notify, so
-- never twice); every other field to vz.tvproxy's notifications; all of them
-- to the variables, the rows and the menu probe (vz.rows and
-- vz.programming leave Power State and POWER to vz.power). The first input
-- after the TV came on (cause "power_on", vz.poller's header) is where the
-- TV came up, so vz.tvproxy hears it as no outside change.
local function on_poll_change(field, new, old, cause)
	log.debug("poll: %s %s -> %s%s", tostring(field), shown(field, old), shown(field, new),
		cause and (" (" .. tostring(cause) .. ")") or "")
	if field == "power" then
		ask("power", "observed", new, "poll")
	elseif field == "input" and cause == "power_on" then
		ask("tvproxy", "notify_from_poll", field, new, old, false)
	else
		ask("tvproxy", "notify_from_poll", field, new, old)
	end
	if KEYED[field] and new ~= nil and S.client and not S.client:auth_lost() then
		ask("pairing", "recovered")
	end
	ask("programming", "on_change", field, new, old)
	ask("rows", "on_change", field, new, old)
	ask("actions", "on_change", field, new, old)
end

-- vz.power's notify: an answer to a Control4 command always goes (T23);
-- a change goes with vz.power's outside verdict, vz.tvproxy firing the
-- Outside Control4 events from it (one writer per event).
local function on_power_notify(_, _, info)
	info = type(info) == "table" and info or {}
	if info.answer then
		ask("tvproxy", "answer", "power", info.on)
	else
		ask("tvproxy", "notify_from_poll", "power", info.on, nil, info.outside)
	end
end

-- vz.address's on_change: the TV row from the identity the address answered
-- (kept while the TV is silent), Status, and one quick poll when the
-- address becomes verified (nothing keyed went out before).
local function on_address_change(info)
	local item = ask("address", "item")
	if item then
		ask("rows", "tv", item)
	end
	ask("rows", "update_status")
	local verified = type(info) == "table" and info.verified == true
	if verified and not S.verified then
		ask("poller", "kick")
	end
	S.verified = verified
end

-- While the TV is off in Eco, silence is expected: vz.address then only
-- re-checks the identity and does not search.
local function address_quiet()
	local st = ask("power", "state")
	if type(st) ~= "table" or st.on ~= false then
		return false
	end
	local mode = ask("actions", "power_mode_setting")
	return type(mode) == "string" and mode:lower():find("eco", 1, true) ~= nil
end

local function last_action(text)
	ask("rows", "last_action", text)
end

-- vz.client's on_auth_lost: believed only once the identity is read again
-- and is the same TV (ET PR11); then Pairing Lost.
local function on_auth_lost()
	ask("address", "recheck", function(same)
		if same then
			ask("pairing", "lost")
			ask("programming", "fire", "Pairing Lost")
			ask("rows", "update_status")
		end
	end)
end

-- Build ------------------------------------------------------------------------

local function key(name)
	return (string.gsub(name, "%s+", "_"))
end

-- The values the variables were seeded with, read again without adding
-- them (a late init that runs again: the variables exist, the persisted
-- last values are the newer ones).
local function seeds_again()
	return programming_mod.add_variables({
		log = log,
		c4 = { AddVariable = function() return true end },
		persist = { get = function(name) return C4:PersistGetValue(name) end },
	})
end

-- OnDriverInit's part, also run by a late init that came without one.
local function ensure_init()
	if not S.store then
		S.store = store_mod.new({ log = log })
		for _, problem in ipairs(S.store:load() or {}) do
			log.warn("store: %s", tostring(problem))
		end
		if devloop and type(devloop.set_redactor) == "function" then
			devloop.set_redactor(S.store:redactor())
		end
	end
	if not S.seeds then
		S.seeds = programming_mod.add_variables({ log = log })
	end
end

-- Stops every object (TEARDOWN's order) and takes back what they registered
-- in dispatch; the store and the seeds stay.
local function teardown()
	for _, step in ipairs(TEARDOWN) do
		ask(step[1], step[2])
	end
	for _, a in ipairs(actions_mod.ACTIONS) do
		dispatch.actions[key(a.name)] = nil
	end
	for _, c in ipairs(programming_mod.COMMANDS) do
		dispatch.commands[key(c.name)] = nil
	end
	local handlers = dispatch.binding(tvproxy_mod.BINDING)
	setmetatable(handlers, nil)
	for name in pairs(handlers) do
		handlers[name] = nil
	end
	for _, step in ipairs(TEARDOWN) do
		S[step[1]] = nil
	end
	S.verified = nil
end

-- The rows, the programming surface and the actions: built first, so the
-- replay of the properties (Debug Mode) and everything after can report.
local function build_surfaces()
	S.rows = rows_mod.new({ log = log, on_write = devloop and devloop.note_property or nil })
	S.programming = programming_mod.new({ log = log, seeds = S.seeds, rows = S.rows })
	S.seeds_used = true
	S.programming:start()
	S.actions = actions_mod.new({ log = log, rows = S.rows, programming = S.programming,
		driver_version = driver_version })
end

-- The address, the client and its poll, pairing.
local function build_network()
	local store = S.store
	S.address = address_mod.new({
		store = store,
		log = log,
		last_action = last_action,
		on_change = on_address_change,
		on_address_changed = function()
			ask("programming", "fire", "Address Changed")
		end,
		quiet = address_quiet,
	})
	S.client = client_mod.new({
		host = function() return ask("address", "host") end,
		port = function() return ask("address", "port") end,
		token = function() return store:token() end,
		log = log,
	})
	-- A power transition in flight (a Control4 ON until its settle, an OFF
	-- until it is confirmed): vz.poller then keeps the mute and input
	-- Control4 last heard (its header, "Power transitions").
	S.poller = poller_mod.new({ client = S.client, log = log, settling = function()
		local st = ask("power", "state")
		return type(st) == "table" and st.phase ~= nil and st.phase ~= "idle"
	end })
	S.pairing = pairing_mod.new({
		client = S.client,
		store = store,
		address = S.address,
		log = log,
		last_action = last_action,
		on_change = function(state)
			ask("rows", "pairing", state)
		end,
		on_paired = function()
			ask("actions", "probe", false)
			ask("poller", "kick")
		end,
		auth_lost = function()
			return S.client ~= nil and S.client:auth_lost()
		end,
	})
end

-- The power sequence and the tv proxy.
local function build_av()
	S.power = power_mod.new({
		client = power_client,
		poller = S.poller,
		address = power_address,
		rows = S.rows,
		programming = S.programming,
		power_mode_setting = function() return ask("actions", "power_mode_setting") end,
		notify = on_power_notify,
		log = log,
	})
	S.tvproxy = tvproxy_mod.new({
		-- The proxy's own variables, read back once after the first level
		-- and mute notes (#23) [API 36_variable/_5-GetDeviceVariable.md].
		proxy_var = function(var_id)
			local devs = C4:GetBoundConsumerDevices(C4:GetDeviceID(), 5001)
			local proxy
			for id in pairs(devs or {}) do
				id = tonumber(id)
				if id and (proxy == nil or id < proxy) then
					proxy = id
				end
			end
			return proxy and C4:GetDeviceVariable(proxy, var_id) or nil
		end,
		client = S.client,
		poller = S.poller,
		power = S.power,
		rows = S.rows,
		programming = S.programming,
		on_readback = function(field, value)
			ask("poller", "learned", field, value)
			ask("programming", "on_change", field, value)
			ask("rows", "on_change", field, value)
		end,
		on_bindings = function()
			ask("rows", "refresh_inputs")
		end,
		log = log,
	})
	S.power:on_settled(function(binding)
		if binding then
			ask("tvproxy", "switch_input", binding, "power-on")
		end
	end)
end

-- The late wiring: the collaborators each object could not have at new(),
-- the handlers of the actions, commands and binding 5001, the callbacks.
local function wire()
	S.rows:attach({ address = S.address, client = S.client, poller = S.poller, pairing = S.pairing,
		power = S.power })
	S.programming:attach({ client = S.client, power = S.power, tvproxy = S.tvproxy, poller = S.poller,
		menus = S.actions })
	S.actions:attach({
		address = S.address,
		pairing = S.pairing,
		client = S.client,
		poller = S.poller,
		device_info = function() return ask("address", "item") end,
		on_refresh = function() ask("address", "verify_now") end,
	})
	S.actions:register(dispatch)
	S.programming:register(dispatch)
	S.tvproxy:register(dispatch)
	S.poller.on_change(on_poll_change)
	S.client.on_reachability(function(up, detail)
		ask("address", "reachability", up, detail)
		ask("rows", "update_status")
	end)
	S.client.on_auth_lost(on_auth_lost)
end

local function build_and_start(dit)
	S.store:device_id()
	build_surfaces()
	-- Every property handler once, so the state matches Composer: Debug Mode
	-- through vz.rows now; the address and power rows wait for their modules.
	dispatch.replay_properties(Properties)
	show_driver_version(1)
	build_network()
	build_av()
	wire()
	S.rows:start()
	S.address:start(dit)
	S.pairing:late_init()
	S.power:start(dit)
	S.poller:start()
end

-- Lifecycle ----------------------------------------------------------------

dispatch.install(_G)

-- A release build locks Composer's Lua command window, belt and braces, since
-- the SDK says it is locked by default [verified: API
-- 22_miscellaneous/_2-AllowExecute.md, callable in OnDriverInit]; a dev build
-- keeps the window dp3 --allowexecute opens for it, and a driver that does
-- not say which it is (the specs) is left as it is.
local function lock_command_window()
	if build_kind ~= "release" or type(C4.AllowExecute) ~= "function" then
		return
	end
	local ok, err = pcall(C4.AllowExecute, C4, false)
	if not ok then
		log.warn("C4:AllowExecute(false) failed: %s", tostring(err))
	end
end

-- The store (PersistGetValue) and the variables (AddVariable, in their
-- fixed order) are safe here; nothing else is touched before late init.
function OnDriverInit()
	lock_command_window()
	local ok, err = pcall(ensure_init)
	if not ok then
		log.error("init failed: %s", tostring(err))
	end
end

function OnDriverLateInit(dit)
	if late_init_done then
		teardown()
	end
	if S.seeds_used then
		S.seeds = seeds_again()
		S.seeds_used = nil
	end
	local ok, err = pcall(function()
		ensure_init()
		build_and_start(dit)
	end)
	if not ok then
		-- What could start runs; the dev loop below still starts, so a broken
		-- build can be replaced.
		log.error("late init failed: %s", tostring(err))
		show_driver_version(1)
	end
	late_init_done = true
	-- Dev builds: the dev loop starts last, so a reload pushed through it
	-- sees a fully initialised driver.
	if devloop then
		local host = trimmed(Properties["Dev Server"])
		if host ~= "" then
			devloop.start(host)
		end
	end
end

-- The dev loop keeps running: its reload calls this before it loads the new
-- code, and its state outlives the reload; Director kills every timer of a
-- driver that is really destroyed [verified: API
-- 22_miscellaneous/_24-OnDriverDestroyed.md]. Every module cancels its own
-- timers in its stop (vz.power keeps a pending ON persisted, so an update
-- resumes it, D12).
function OnDriverDestroyed()
	cancel_version_timer()
	teardown()
	late_init_done = false
end

-- Programming: a conditional (FUND 10_conditionals/_4) and a DYNAMIC_LIST
-- parameter's choices (FUND 9_commands/_1), both vz.programming's.
function TestCondition(name, params)
	return ask("programming", "test", name, params) == true
end

function GetCommandParamList(command, param)
	local list = ask("programming", "param_list", command, param)
	return type(list) == "table" and list or {}
end

-- The mDNS binding of vz.discovery (dynamic, 6008), through vz.address.
function ReceivedFromNetwork(binding, port, data, from)
	ask("address", "received", binding, port, data, from)
end

function OnConnectionStatusChanged(binding, port, status)
	ask("address", "status_changed", binding, port, status)
end
