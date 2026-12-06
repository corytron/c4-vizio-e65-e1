-- The driver's own flows end to end (level 4 of the harness, docs/v1-design.md
-- §7, W7): src/vizio_smartcast/driver.lua loaded into the fake runtime as
-- Director loads it (tests/helpers/fake_c4.lua fake.load_driver), its C4:url
-- transfers and its mDNS datagrams carried over real loopback to the fake TV
-- by tests/helpers/real_net.lua (attached to the driver's C4: its network
-- connections, OnConnectionStatusChanged, ReceivedFromNetwork), and driven
-- the way Composer, a room and the TV's own remote would: the actions of §4
-- (LUA_ACTION, the <command> of driver.xml's <actions>), the proxy commands of
-- §6 (ReceivedFromProxy on 5001), and outside changes through the fake's
-- control API. Run by tools/e2e_tv.sh (never by busted or CI): loopback only.
--
-- Checks (each against the contract, docs/v1-design.md):
--   pairing through the actions (D5): Pair TV, the PIN read off the TV's
--     screen (GET /pairing), Enter PIN; the token in the encrypted store only
--     (D4), never in a property or the log (T96);
--   ON from Quick Start standby: the discrete key (11,1), never the toggle
--     (D21), ON told once the TV reads on (§6 truth only), Powered On;
--   ON in Eco standby: the TV silent, no ON told, Power-On Failed (D7, T101);
--   SET_INPUT during a power-on held until the TV reads on plus Input
--     Switch Delay (s) (§6), no write wasted on the boot;
--   the room's OFF: the key (11,0), OFF told, Powered Off;
--   outside changes (the TV's remote, PATCH /state): INPUT_CHANGED and OFF
--     told from the poll, Input Changed / Turned Off Outside Control4 fired;
--   and, last, /violations empty.
-- Every check is SKIPped, with the reason, until the coordinator's wiring
-- lands: driver.lua requiring the v1 modules of §7 and driver.xml's frame of
-- §2 to §4 (the tv proxy on 5001, the TV Address property, the actions).
--
-- The fake: the defaults of tools/e2e_tv.sh (on, Quick Start).

package.path = "tests/?.lua;src/?.lua;src/vizio_smartcast/?.lua;" .. package.path

local lib = require("e2e.lib")
local fake = require("helpers.fake_c4")
local json = require("dkjson")

local check, expect, eq = lib.check, lib.expect, lib.eq
local LABEL = lib.LABEL
local DRIVER = "vizio_smartcast"
local PROXY = 5001
local EVENTS = { powered_on = { 0, "Powered On" }, powered_off = { 1, "Powered Off" },
	turned_on_outside = { 2, "Turned On Outside Control4" }, turned_off_outside = { 3, "Turned Off Outside Control4" },
	input_changed = { 4, "Input Changed" }, input_outside = { 5, "Input Changed Outside Control4" },
	power_on_failed = { 12, "Power-On Failed" } }

local log_lines = lib.quiet_log()

local function read_file(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local text = f:read("*a")
	f:close()
	return text
end

-- driver.xml without its comments.
local XML = (read_file("src/" .. DRIVER .. "/driver.xml") or ""):gsub("<!%-%-.-%-%->", "")

-- The actions driver.xml declares: name -> { command, params = { name, ... } }.
local function declared_actions()
	local out = {}
	local block = XML:match("<actions>(.-)</actions>") or ""
	for body in block:gmatch("<action>(.-)</action>") do
		local name = body:match("<name>%s*(.-)%s*</name>")
		if name then
			local params = {}
			for p in (body:match("<params>(.-)</params>") or ""):gmatch("<param>(.-)</param>") do
				params[#params + 1] = p:match("<name>%s*(.-)%s*</name>")
			end
			out[name] = { command = body:match("<command>%s*(.-)%s*</command>") or name, params = params }
		end
	end
	return out
end
local ACTIONS = declared_actions()

-- What the driver still waits for before its flows can run.
local function missing()
	local out = {}
	local src = read_file("src/" .. DRIVER .. "/driver.lua") or ""
	for _, name in ipairs({ "client", "poller", "power", "tvproxy", "pairing", "store", "address", "rows",
		"programming", "actions" }) do
		if not src:find('"vz.' .. name .. '"', 1, true) and not src:find("'vz." .. name .. "'", 1, true) then
			out[#out + 1] = "driver.lua to require vz." .. name
		end
	end
	if not XML:find('proxybindingid="' .. PROXY .. '"', 1, true) then
		out[#out + 1] = "driver.xml's tv proxy on " .. PROXY
	end
	if not XML:find("<name>TV Address</name>", 1, true) then
		out[#out + 1] = "driver.xml's TV Address property"
	end
	for _, name in ipairs({ "Pair TV", "Enter PIN" }) do
		if not ACTIONS[name] then
			out[#out + 1] = "driver.xml's action " .. name
		end
	end
	return out
end
local WAITING = missing()

local T = lib.tv()
local paired   -- what the pairing check left: { device_id, token, persist, encrypted }

local function gated(name, fn, needs_pairing)
	if #WAITING > 0 then
		return lib.skip(name, "waits for " .. table.concat(WAITING, "; ") .. " (the coordinator's wiring, "
			.. "docs/v1-design.md §7)")
	end
	if needs_pairing and not paired then
		return lib.skip(name, "the pairing check did not leave a paired TV")
	end
	return check(name, fn)
end

-- A world -------------------------------------------------------------------------

local function deep_copy(v)
	if type(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in pairs(v) do
		out[k] = deep_copy(x)
	end
	return out
end

-- A fresh runtime of the driver on the fake put back to its start, the TV
-- Address typed (the placeholder, which real_net routes to the fake).
-- opts.paired: the fake knows the token the pairing check got and the
-- driver's store holds it (its persisted values copied in before init);
-- opts.patch: the fake's state first; opts.max_wait_s: real_net's cap.
local function world(opts)
	opts = opts or {}
	T:reset()
	if opts.paired then
		T:post("/tokens", { device_id = paired.device_id, device_name = paired.device_name, token = paired.token })
	end
	if opts.patch then
		T:patch("/state", opts.patch)
	end
	T:delete("/log")
	T:delete("/keys")
	local w = { rows = {}, events = {} }
	w.env, w.c4 = fake.load_driver(DRIVER, { ["TV Address"] = LABEL })
	local c4 = w.c4
	T:attach(w.env, fake)
	T.max_wait_s = opts.max_wait_s
	if opts.paired then
		for k, v in pairs(paired.persist) do
			c4.persist[k] = deep_copy(v)
		end
		for k, v in pairs(paired.encrypted) do
			c4.persist_encrypted[k] = v
		end
	end
	local update = c4.UpdateProperty
	c4.UpdateProperty = function(me, name, value)
		w.rows[#w.rows + 1] = { name = name, value = tostring(value), at = c4.now_ms }
		return update(me, name, value)
	end
	fake.as(w.env, w.env.OnDriverInit, "DIT_ADDING")
	fake.as(w.env, w.env.OnDriverLateInit, "DIT_ADDING")
	return w
end

local function close(w)
	if type(w.env.OnDriverDestroyed) == "function" then
		pcall(fake.as, w.env, w.env.OnDriverDestroyed, "DIT_LOADED")
	end
	T.max_wait_s = nil
end

local function in_world(opts, fn)
	local w = world(opts)
	local ok, err = pcall(fn, w)
	close(w)
	if not ok then
		error(err, 0)
	end
end

local function prop(w, name)
	return w.env.Properties[name]
end

local function action(w, name, params)
	local a = assert(ACTIONS[name], "driver.xml declares no action " .. name)
	local p = { ACTION = a.command }
	for k, v in pairs(params or {}) do
		p[k] = v
	end
	fake.as(w.env, w.env.ExecuteCommand, "LUA_ACTION", p)
end

local function proxy(w, cmd, params)
	fake.as(w.env, w.env.ReceivedFromProxy, PROXY, cmd, params or {})
end

-- The proxy notifications from index `from` on named `cmd`.
local function notified(w, cmd, from)
	local out = {}
	for i, m in ipairs(w.c4.proxy_messages(PROXY)) do
		if i > (from or 0) and m[1] == cmd then
			out[#out + 1] = m[2] or {}
		end
	end
	return out
end

local function mark(w)
	return { proxy = #w.c4.proxy_messages(PROXY), events = #w.c4.events_fired }
end

-- How many times event `which` (EVENTS) fired from index `from` on, by id or name.
local function fired(w, which, from)
	local id, name = which[1], which[2]
	local n = 0
	for i, e in ipairs(w.c4.events_fired) do
		if i > (from or 0) and (tonumber(e) == id or e == name) then
			n = n + 1
		end
	end
	return n
end

-- Runs the runtime until pred(); a check of the fake's state goes through
-- `tv(pred)`, which asks the fake at most every 500 ms of fake time.
local function run(pred, max_ms, what)
	expect(T:run_until(pred, max_ms), what or "condition", " not met within ", max_ms, " ms")
end

local function tv(pred)
	local last
	return function()
		local now = T:runtime().now_ms
		if last and now - last < 500 then
			return false
		end
		last = now
		return pred(T:state())
	end
end

local function keys_seen()
	local out = {}
	for _, k in ipairs(T:keys()) do
		out[#out + 1] = k.codeset .. "," .. k.code
	end
	return " " .. table.concat(out, " ") .. " "
end

local function settle_power(w, word, max_ms)
	run(function() return prop(w, "Power State") == word end, max_ms or 90000,
		"Power State " .. word .. " (it reads " .. tostring(prop(w, "Power State")) .. ")")
end

-- The checks ----------------------------------------------------------------------

gated("pairing through the actions: Pair TV, the PIN off the TV's screen, Enter PIN; the token stored encrypted",
	function()
		in_world({}, function(w)
			T:wait(5000)
			action(w, "Pair TV")
			run(tv(function() return T:pairing().open end), 30000, "a PIN on the TV")
			local pin = T:pairing().pin
			expect(type(pin) == "string" and #pin == 4, "no PIN on the TV")
			action(w, "Enter PIN", { [ACTIONS["Enter PIN"].params[1] or "PIN"] = pin })
			run(tv(function(s) return #s.paired == 1 end), 30000, "the TV paired")
			run(function() return prop(w, "Pairing") == "Paired" end, 30000,
				"the Pairing row reading Paired (" .. tostring(prop(w, "Pairing")) .. ")")
			local entry = T:state().paired[1]
			local token = entry.token
			local stored
			for k, v in pairs(w.c4.persist) do
				if json.encode({ v }):find(token, 1, true) then
					stored = k
				end
			end
			expect(stored, "the token is not in the store")
			expect(w.c4.persist_encrypted[stored], "the token is stored unencrypted under ", stored)
			for name, value in pairs(w.env.Properties) do
				expect(not tostring(value):find(token, 1, true), "the token is in the property ", name)
			end
			for _, line in ipairs(log_lines) do
				expect(not line:find(token, 1, true), "the token is in the log: ", line)
				expect(not (line:find("%f[%d]" .. pin .. "%f[%D]") and line:lower():find("pin", 1, true)),
					"the PIN is in the log: ", line)
			end
			paired = { device_id = entry.device_id, device_name = entry.device_name, token = token,
				persist = deep_copy(w.c4.persist), encrypted = deep_copy(w.c4.persist_encrypted) }
		end)
	end)

gated("ON from Quick Start standby: the key (11,1), never the toggle; ON told once the TV reads on", function()
	in_world({ paired = true, patch = { power = false } }, function(w)
		settle_power(w, "Standby")
		local m = mark(w)
		proxy(w, "ON")
		run(tv(function(s) return s.power == true end), 40000, "the TV on")
		run(function() return #notified(w, "ON", m.proxy) > 0 end, 40000, "ON told to the proxy")
		settle_power(w, "On", 30000)
		local keys = keys_seen()
		expect(keys:find(" 11,1 ", 1, true), "no POWER_ON key:", keys)
		expect(not keys:find(" 11,2 ", 1, true), "the power toggle was sent:", keys)
		eq(#notified(w, "ON", m.proxy), 1, "ON notifications")
		eq(fired(w, EVENTS.powered_on, m.events), 1, "Powered On")
		eq(fired(w, EVENTS.turned_on_outside, m.events), 0, "Turned On Outside Control4")
	end)
end, true)

gated("ON in Eco standby: the TV silent, no ON told, Power-On Failed", function()
	in_world({ paired = true, max_wait_s = 0.5, patch = { power_mode = "eco", power = false } }, function(w)
		T:wait(20000)
		local m = mark(w)
		proxy(w, "ON")
		run(function() return fired(w, EVENTS.power_on_failed, m.events) > 0 end, 60000, "Power-On Failed")
		eq(#notified(w, "ON", m.proxy), 0, "ON notifications")
		eq(T:state().power, false, "the TV's power")
		for _, mac in ipairs(T.wol) do
			expect(mac:upper():find("00:00:5E:00:53:B", 1, true) or mac:upper():find("00005E0053B", 1, true),
				"Wake-on-LAN to a MAC the TV never announced: ", mac)
		end
		expect(#T.wol <= 6, #T.wol, " Wake-on-LAN packets for one ON (3 rounds of 2 MACs at most)")
	end)
end, true)

gated("SET_INPUT during a power-on is held until the TV reads on plus Input Switch Delay; no write on the boot",
	function()
		in_world({ paired = true, patch = { power = false, options = { boot_delay_s = 1.5 } } }, function(w)
			settle_power(w, "Standby")
			T:delete("/log")
			local m = mark(w)
			proxy(w, "ON")
			proxy(w, "SET_INPUT", { INPUT = "1001" })   -- Director passes strings
			run(tv(function(s) return s.power == true and s.input == "hdmi2" end), 60000, "the TV on HDMI 2")
			local wasted = 0
			for _, e in ipairs(T:log(1000)) do
				if e.method == "PUT" and e.path:find("current_input", 1, true) and tostring(e.note or ""):find("boot") then
					wasted = wasted + 1
				end
			end
			eq(wasted, 0, "input writes the boot swallowed")
			run(function()
				for _, p in ipairs(notified(w, "INPUT_CHANGED", m.proxy)) do
					if tonumber(p.INPUT) == 1001 then
						return true
					end
				end
				return false
			end, 30000, "INPUT_CHANGED 1001 told")
		end)
	end, true)

gated("the room's OFF: the key (11,0), OFF told once the TV reads standby, Powered Off", function()
	in_world({ paired = true }, function(w)
		settle_power(w, "On")
		local m = mark(w)
		proxy(w, "OFF")
		run(tv(function(s) return s.power == false end), 40000, "the TV in standby")
		run(function() return #notified(w, "OFF", m.proxy) > 0 end, 40000, "OFF told to the proxy")
		local keys = keys_seen()
		expect(keys:find(" 11,0 ", 1, true), "no POWER_OFF key:", keys)
		expect(not keys:find(" 11,2 ", 1, true), "the power toggle was sent:", keys)
		eq(fired(w, EVENTS.powered_off, m.events), 1, "Powered Off")
		eq(fired(w, EVENTS.turned_off_outside, m.events), 0, "Turned Off Outside Control4")
	end)
end, true)

gated("outside changes (the TV's remote): INPUT_CHANGED and OFF told from the poll, the Outside events", function()
	in_world({ paired = true }, function(w)
		settle_power(w, "On")
		T:wait(15000)
		local m = mark(w)
		T:patch("/state", { input = "hdmi3" })
		run(function()
			for _, p in ipairs(notified(w, "INPUT_CHANGED", m.proxy)) do
				if tonumber(p.INPUT) == 1002 then
					return true
				end
			end
			return false
		end, 30000, "INPUT_CHANGED 1002 told")
		expect(fired(w, EVENTS.input_outside, m.events) >= 1, "Input Changed Outside Control4 not fired")
		expect(fired(w, EVENTS.input_changed, m.events) >= 1, "Input Changed not fired")
		local m2 = mark(w)
		T:patch("/state", { power = false })
		run(function() return #notified(w, "OFF", m2.proxy) > 0 end, 40000, "OFF told to the proxy")
		eq(fired(w, EVENTS.turned_off_outside, m2.events), 1, "Turned Off Outside Control4")
		eq(#T:keys(), 0, "keys the driver sent for an outside change")
	end)
end, true)

lib.finish(T)
