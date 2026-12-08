-- The replay half of tvsim (#38, docs/gpu-tools-design.md section 3,
-- docs/tvsim-model.md): one timeline of the Monte Carlo model run against
-- the REAL driver, driver.lua and every vz.* module under the fake runtime
-- (tests/helpers/fake_c4.lua), the way tests/spec/driver_wiring_spec.lua runs
-- it, with a TV and a Control4 proxy modelled here, and the six invariants
-- checked on what the driver did.
--
--   local replay = require("helpers.tvsim_replay")
--   local r = replay.run(case[, { trace = true }])
--   r.violations  { I1 = n, ..., I6 = n } (counts; 0 = holds)
--   r.info        { shutdown_mute = n, i4_race = n, ... } (recorded, not violations)
--   r.first       { I1 = "12.345 s ...", ... } the first instance of each
--   r.trace       the event list (with { trace = true }, also the driver's log)
--
-- A case (tests/fixtures/tvsim_cases.lua; gpu_toolkit.tvsim writes the same
-- shape for its counterexamples):
--   mode     "quickstart" | "eco" (the TV's Power Mode)
--   tv       { power = 0|1, input = cname, phys = cname, volume = n, mute = bool }
--            (phys: the last physical input, what a power-on comes up on;
--            default input, or hdmi1 when input is "cast")
--   proxy    { volume = n, mute = bool, input = binding } the values the
--            proxy took last before the run (an update keeps them, #23)
--   start    "updating" | "startup" (how the run begins: an in-place update
--            or a Director start)
--   props    { input_switch = s, power_on_delay = s }
--   timing   { boot, off, mute_at, eco_on, eco_fail, eco_boot, latency,
--            silent, keys = "ignore"|"defer" } (ms; see TIMING)
--   lost     { { from, to }, ... } replies of requests started in [from, to)
--            are lost: the TV acts on the request, no answer comes (the
--            transfer fails at its curl timeout; vz.client's deadline is
--            sooner)
--   events   { { t, what [, value] }, ... }: c4_on, c4_off, set_input
--            (binding), remote_on, remote_off, tv_input (cname), tv_mute
--            (bool), tv_volume (n), update, restart
--   horizon  ms from the start to the end of the run
--
-- Time in every report is ms (or s) from the run's start. Nothing here
-- reaches a network: the fake runtime records C4:url transfers and this file
-- answers them as the TV would, after the case's latency. Each instant is
-- served in a fixed order, which the model keeps too: the driver's timers
-- (c4.advance), then the TV's own transition, then the answers due, then the
-- script's events. The invariants (docs/tvsim-model.md "Invariants") are
-- judged here exactly as gpu_toolkit.tvsim judges them.

local fake = require("helpers.fake_c4")
local json = require("dkjson")
local log = require("common.log")

local M = {}

M.DRIVER = "vizio_e65_e1"
M.TV_IP = "10.0.2.160"
M.TOKEN = "Zx-TEST-TOKEN-NOT-REAL"
M.SERIAL = "VIZTEST0000000A"
M.DIID = "00000000-0000-4000-8000-0000000000B1"
M.MAC = "00:00:5E:00:53:B1"
M.BINDING = 5001
M.PROXY_ID = 9021
M.VAR = { volume = 1002, input = 1003, mute = 1008 }
M.EVENT_ON_FAILED = 12

-- The invariants' constants (docs/tvsim-model.md "Invariants").
M.FRESH_MS = 2000          -- vz.power FRESH_MS: a state no older than this counts as seen
M.CONFIRM_MS = 10000       -- vz.power CONFIRM_MS: I5's window
M.SETTLE_CHECK_MS = 15000  -- I3: "about 15 s after a start"
M.WOL_GAP_MS = 1500        -- Wake-on-LAN packets further apart than this start a new burst
M.CLEAN_MS = 10000         -- I6b: no reply lost this long before a burst
M.INPUT_EXPECT_MS = 60000  -- vz.tvproxy INPUT_EXPECT_MS: an INPUT_CHANGED this soon after SET_INPUT answers it

M.TIMING = {
	boot = 2700,      -- Quick Start: POWER_ON to power_mode 1 (hardware 2026-12-06: about 3 s)
	off = 2500,       -- Quick Start: POWER_OFF to power_mode 0 (about 2.5 s)
	mute_at = 1000,   -- the TV reads muted this long after a power-off starts (hardware 2026-12-06)
	eco_on = 1500,    -- Eco: power_mode still 1 this long after POWER_OFF (driver_wiring_spec's ECO_ON_MS)
	eco_fail = 7000,  -- Eco: then FAILURE this long, then silence (hardware: about 7 s)
	eco_boot = 6000,  -- Eco: Wake-on-LAN or the remote to the API answering (hardware: 6 s)
	latency = 40,     -- every answer, this long after the request started
	silent = 50,      -- a request to a silent TV fails this long after it started
	keys = "ignore",  -- a power key during a boot or shutdown: "ignore" or "defer" to its end
}

local NAMES = { hdmi1 = "HDMI-1", hdmi2 = "HDMI-2", hdmi3 = "HDMI-3", hdmi4 = "HDMI-4", comp = "COMP", cast = "CAST" }
M.BINDINGS = { hdmi1 = 1000, hdmi2 = 1001, hdmi3 = 1002, hdmi4 = 1003, comp = 1004 }

local function ok_body(items)
	return json.encode({ STATUS = { RESULT = "SUCCESS", DETAIL = "Success" }, ITEMS = items })
end

local function plain(result)
	return json.encode({ STATUS = { RESULT = result, DETAIL = result } })
end

local function secs(ms)
	return string.format("%8.3f s", ms / 1000)
end

-- The TV ------------------------------------------------------------------------
-- ps: "on", "standby" (Quick Start, answers 0), "booting", "shutdown" (still
-- reads 1), "fading" (Eco: answers power_mode with FAILURE), "silent" (Eco
-- standby: answers nothing). docs/tvsim-model.md "The TV".

local function new_tv(h, case)
	local c = case.tv or {}
	local tv = {
		h = h,
		eco = case.mode == "eco",
		timing = {},
		input = c.input or "hdmi1",
		volume = c.volume or 20,
		mute = c.mute == true,
		boot_eco = false,
		off_at = nil,
		t_next = nil,
		deferred = nil,
	}
	for k, v in pairs(M.TIMING) do
		tv.timing[k] = v
	end
	for k, v in pairs(case.timing or {}) do
		tv.timing[k] = v
	end
	tv.phys = c.phys or (tv.input ~= "cast" and tv.input or "hdmi1")
	if c.power == 1 then
		tv.ps = "on"
	else
		tv.ps = tv.eco and "silent" or "standby"
	end
	tv.up_since = tv.ps == "on" and 0 or nil -- I3: on without a break since
	tv.last_up = tv.ps == "on" and 0 or -1e9 -- I1: last moment the TV read 1
	return tv
end

local function tv_set(tv, ps, t)
	if tv.ps == ps then
		return
	end
	local was_up = tv.ps == "on" or tv.ps == "shutdown"
	tv.ps = ps
	local up = ps == "on" or ps == "shutdown"
	if was_up and not up then
		tv.last_up = t
	end
	if ps == "on" then
		tv.up_since = t
	elseif ps ~= "on" then
		tv.up_since = nil
	end
	tv.h:say(t, "tv: " .. ps)
end

local function tv_up(tv)
	return tv.ps == "on" or tv.ps == "shutdown"
end

local function tv_answers(tv)
	return tv.ps ~= "silent" and not (tv.ps == "booting" and tv.boot_eco)
end

local function start_boot(tv, t)
	local eco = tv.ps == "silent"
	tv.boot_eco = eco
	tv.deferred = nil
	tv.t_next = t + (eco and tv.timing.eco_boot or tv.timing.boot)
	tv_set(tv, "booting", t)
end

local function start_shutdown(tv, t)
	tv.off_at = t
	tv.deferred = nil
	tv.t_next = t + (tv.eco and tv.timing.eco_on or tv.timing.off)
	tv_set(tv, "shutdown", t)
end

-- The TV's own transitions due by t.
local function tv_advance(tv, t)
	while tv.t_next and tv.t_next <= t do
		local at = tv.t_next
		tv.t_next = nil
		if tv.ps == "booting" then
			tv.input = tv.phys -- it comes up on its last physical input (hardware 2026-12-06)
			tv.off_at = nil   -- the shutdown mute is gone
			tv.h:tv_changed(at)
			tv_set(tv, "on", at)
			if tv.deferred == "off" then
				start_shutdown(tv, at)
			end
		elseif tv.ps == "shutdown" then
			if tv.eco then
				tv.t_next = tv.off_at + tv.timing.eco_on + tv.timing.eco_fail
				tv_set(tv, "fading", at)
			else
				tv_set(tv, "standby", at)
				if tv.deferred == "on" then
					start_boot(tv, at)
				end
			end
		elseif tv.ps == "fading" then
			tv_set(tv, "silent", at)
			if tv.deferred == "on" then
				start_boot(tv, at)
			end
		end
	end
end

-- A power key or a remote press. how: "key" (the API: only an answering TV
-- gets it), "remote" (the TV's own remote or CEC), "wol" (wakes only a
-- silent Eco TV).
local function tv_power(tv, on, how, t)
	local ps = tv.ps
	if how == "wol" then
		if on and ps == "silent" then
			start_boot(tv, t)
		end
		return
	end
	if on then
		if ps == "standby" or ps == "silent" then
			return start_boot(tv, t)
		end
		if (ps == "shutdown" or ps == "fading") and tv.timing.keys == "defer" then
			tv.deferred = "on"
		end
		return
	end
	if ps == "on" then
		return start_shutdown(tv, t)
	end
	if ps == "booting" and tv.timing.keys == "defer" then
		tv.deferred = "off"
	end
end

local function tv_mute_read(tv, t)
	return tv.mute or (tv.off_at ~= nil and t >= tv.off_at + tv.timing.mute_at)
end

-- One request, at time t, as the TV takes it: code, body.
local function tv_answer(tv, tr, t)
	local path = tr.url:match("^https://[^/]+(/.*)$") or ""
	if path == "/state/device/power_mode" then
		if tv.ps == "fading" then
			return 200, plain("FAILURE")
		end
		return 200, ok_body({ { CNAME = "power_mode", TYPE = "T_VALUE_V1", NAME = "Power Mode",
			VALUE = tv_up(tv) and 1 or 0 } })
	elseif path == "/state/device/deviceinfo" then
		return 200, ok_body({ { VALUE = { MODEL_NAME = "E65-E1", API_VERSION = "2.3.0", CAST_NAME = "Room A TV",
			SYSTEM_INFO = { SERIAL_NUMBER = M.SERIAL, DIID = M.DIID, VERSION = "11.0.0-test", MODEL_NAME = "E65-E1" } } } })
	elseif path:find("^/pairing/") then
		return 200, plain("SUCCESS")
	end
	if (tr.headers or {}).AUTH ~= M.TOKEN then
		return 200, plain("REQUIRES_PAIRING")
	end
	local body = tr.data and json.decode(tr.data) or {}
	if path == "/key_command/" then
		for _, k in ipairs(type(body) == "table" and body.KEYLIST or {}) do
			if k.CODESET == 11 and (k.CODE == 1 or k.CODE == 0) then
				tv.h:key(t, k.CODE == 1)
				tv_power(tv, k.CODE == 1, "key", t)
			end
		end
		return 200, plain("SUCCESS")
	elseif path:find("current_input", 1, true) then
		if tr.method == "PUT" then
			local cname = type(body) == "table" and tostring(body.VALUE or ""):lower() or ""
			if tv.ps == "on" and NAMES[cname] then
				if tv.input ~= cname then
					tv.h:tv_changed(t)
				end
				tv.input = cname
				if cname ~= "cast" then
					tv.phys = cname
				end
				tv.h:say(t, "tv: input " .. cname .. " (switched by the driver)")
			end
			return 200, plain("SUCCESS")
		end
		return 200, ok_body({ { CNAME = "current_input", TYPE = "T_LIST_V1", NAME = "Current Input",
			VALUE = NAMES[tv.input], HASHVAL = 11 } })
	elseif path:find("name_input", 1, true) then
		local items = {}
		for _, cname in ipairs({ "hdmi1", "hdmi2", "hdmi3", "hdmi4", "comp" }) do
			items[#items + 1] = { CNAME = cname, NAME = NAMES[cname], VALUE = { NAME = NAMES[cname] } }
		end
		return 200, ok_body(items)
	elseif path:find("/audio/volume", 1, true) and tr.method ~= "PUT" then
		return 200, ok_body({ { CNAME = "volume", VALUE = tv.volume, HASHVAL = 12 } })
	elseif path:find("/audio/mute", 1, true) and tr.method ~= "PUT" then
		return 200, ok_body({ { CNAME = "mute", VALUE = tv_mute_read(tv, t) and "On" or "Off", HASHVAL = 13 } })
	elseif path:find("/system/power_mode", 1, true) then
		return 200, ok_body({ { CNAME = "power_mode", TYPE = "T_LIST_V1", NAME = "Power Mode",
			VALUE = tv.eco and "Eco Mode" or "Quick Start", ELEMENTS = { "Eco Mode", "Quick Start" }, HASHVAL = 14 } })
	end
	return 404, "<html>404 Not Found</html>"
end

-- The Control4 proxy ---------------------------------------------------------------
-- taken: the value each notification is compared with (a note equal to it
-- is dropped, hardware 2026-12-06); var: the proxy's variable, what Navigator
-- shows and C4:GetDeviceVariable answers. An update sets var to 0 and keeps
-- taken (#23, hardware); a Director start resets both (an assumption,
-- docs/tvsim-model.md).

local function new_proxy(case)
	local p = case.proxy or {}
	local taken = { volume = p.volume, mute = p.mute, input = p.input }
	return { taken = taken, var = { volume = p.volume, mute = p.mute, input = p.input } }
end

local function proxy_start(proxy, kind)
	if kind == "startup" then
		proxy.taken = { volume = 0, mute = false, input = 0 }
	end
	proxy.var = { volume = 0, mute = false, input = 0 }
end

-- The harness ----------------------------------------------------------------------

local H = {}
H.__index = H

function H:rel()
	return self.c4.now_ms - self.t0
end

function H:say(t, text)
	self.trace[#self.trace + 1] = secs(t) .. "  " .. text
end

function H:flag(name, t, text)
	self.violations[name] = self.violations[name] + 1
	local line = secs(t) .. "  !! " .. name .. ": " .. text
	self.first[name] = self.first[name] or line
	self.trace[#self.trace + 1] = line
end

function H:note_info(name, t, text)
	self.info[name] = (self.info[name] or 0) + 1
	self.trace[#self.trace + 1] = secs(t) .. "  (" .. name .. ": " .. text .. ")"
end

function H:tv_changed(t)
	self.last_change = t
end

function H:phase()
	local p = self.power
	if not p then
		return "idle", nil
	end
	local ok, st = pcall(p.state, p)
	if not ok or type(st) ~= "table" then
		return "idle", nil
	end
	return st.phase or "idle", st.intent and st.intent.kind or nil
end

-- I5: the power keys the TV received.
function H:key(t, on)
	local name = on and "POWER_ON" or "POWER_OFF"
	self:say(t, "tv: key " .. name)
	local tv = self.tv
	if (on and (tv.ps == "on" or tv.ps == "booting")) or (not on and tv.ps ~= "on" and tv.ps ~= "booting") then
		self:note_info("key_against_state", t, name .. " while the TV is " .. tv.ps)
	end
	local prev = self.last_key[name]
	if prev and t - prev < M.CONFIRM_MS and self.last_cmd_at <= prev then
		self:flag("I5", t, string.format("%s %d ms after the previous one, no Control4 power command between", name,
			t - prev))
	end
	self.last_key[name] = t
end

-- I6: Wake-on-LAN packets, grouped into bursts.
function H:wol(t)
	local burst = self.wol_last == nil or t - self.wol_last > M.WOL_GAP_MS
	self.wol_last = t
	if not burst then
		return
	end
	self:say(t, "driver: Wake-on-LAN burst")
	if self.wol_burst_at and self.last_on_cmd_at <= self.wol_burst_at then
		self:flag("I6", t, "a second Wake-on-LAN burst for one ON")
	end
	if tv_answers(self.tv) and t - self.lost_at >= M.CLEAN_MS then
		self:flag("I6", t, "Wake-on-LAN while the TV answers (" .. self.tv.ps .. ")")
	end
	self.wol_burst_at = t
	tv_power(self.tv, true, "wol", t)
end

-- I4: Power-On Failed.
function H:on_failed(t)
	self:say(t, "driver: Power-On Failed")
	local tv = self.tv
	if tv.ps == "on" and tv.up_since and t - tv.up_since >= M.FRESH_MS then
		self:flag("I4", t, "Power-On Failed while the TV has been on for " .. (t - tv.up_since) .. " ms")
	elseif tv.ps == "on" or tv.ps == "shutdown" then
		self:note_info("i4_race", t, "Power-On Failed while the TV reads on (" .. tv.ps .. ")")
	end
end

-- Every notification to the proxy (binding 5001).
function H:notify(name, params)
	local t = self:rel()
	params = type(params) == "table" and params or {}
	local proxy = self.proxy
	local field, value
	if name == "VOLUME_LEVEL_CHANGED" then
		field, value = "volume", tonumber(params.LEVEL)
	elseif name == "MUTE_CHANGED" then
		field, value = "mute", tostring(params.MUTE) == "True"
	elseif name == "INPUT_CHANGED" then
		field, value = "input", tonumber(params.INPUT)
	end
	self:say(t, string.format("driver: %s %s", name, value == nil and "" or tostring(value)))
	if name == "ON" then
		self.told_on = self.told_on or t
		local tv = self.tv
		if not tv_up(tv) and t - tv.last_up > M.FRESH_MS then
			self:flag("I1", t, "ON notified; the TV is " .. tv.ps .. " and read 1 last " .. (t - tv.last_up) .. " ms ago")
		end
	elseif name == "OFF" then
		self.told_on = nil
		local tv = self.tv
		if tv.ps == "on" and tv.up_since and t - tv.up_since >= M.FRESH_MS then
			self:note_info("false_off", t, "OFF notified while the TV has been on " .. (t - tv.up_since) .. " ms")
		end
	end
	if field then
		-- I2: a burst (notes of one name in one instant) is judged by its last
		-- value; the window is the one open at its first note.
		local phase = self:phase()
		local b = self.burst
		if not (b and b.t == t and b.field == field) then
			self:end_burst()
			b = { t = t, field = field, window = self:window_at(t, phase) }
			self.burst = b
		end
		b.value = value
		if proxy.taken[field] ~= value then
			proxy.taken[field] = value
			proxy.var[field] = value
		end
	end
end

-- The I2 window at t (or nil): open while vz.power runs a Control4 command
-- (phase not idle), and after an OFF while the TV still shuts down.
function H:window_at(t, phase)
	if phase ~= "idle" and not self.win then
		self:open_window(t, select(2, self:phase()))
	end
	local w = self.win
	if w and (phase ~= "idle" or (w.kind == "off" and self.tv.ps == "shutdown")) then
		return w
	end
	return nil
end

function H:open_window(t, kind)
	self.win = { from = t, ref = self.before or self:snapshot(), kind = kind }
	self:say(t, "window opens (" .. tostring(kind) .. ")")
end

function H:end_burst()
	local b = self.burst
	self.burst = nil
	if not b or not b.window or b.field == "volume" then
		return
	end
	local ref = b.window.ref[b.field]
	if b.field == "input" and b.value == self.set_bind and b.t - self.set_at <= M.INPUT_EXPECT_MS then
		return -- the answer to a Control4 SET_INPUT, not a change of the TV's own
	end
	if b.value ~= ref then
		self:flag("I2", b.t, string.format("%s %s reported inside a power window (the proxy had %s)", b.field,
			tostring(b.value), tostring(ref)))
	elseif b.field == "mute" and b.value == true and self.tv.off_at then
		self:note_info("shutdown_mute", b.t, "mute true told while the TV shuts down")
	end
end

-- After every instant: the I2 window follows vz.power's phase.
function H:sample(t, before)
	local phase, kind = self:phase()
	local w = self.win
	if phase ~= "idle" then
		if not w then
			self.before = before or self.before
			self:open_window(t, kind)
			w = self.win
		end
		w.kind = kind or w.kind
	elseif w and not (w.kind == "off" and self.tv.ps == "shutdown") then
		self:say(t, "window closes")
		self.win = nil
		self.idle_since = t -- I3 waits 15 s from here too
	end
	if self.phase_was ~= phase then
		self:say(t, "driver: phase " .. phase)
		self.phase_was = phase
	end
end

function H:snapshot()
	local tk = self.proxy.taken
	return { volume = tk.volume, mute = tk.mute, input = tk.input }
end

-- I3, once per start: the first moment from 15 s after it at which the TV
-- has been on, and the driver has told the proxy ON in this load, for 15 s,
-- with nothing changed at the TV and no Control4 command, received or still
-- under way (a power window open), for 15 s; the
-- proxy's variables must hold the TV's real values then. (A TV the driver
-- cannot see yet is the poll's detection latency, not a stale proxy; an ON
-- told before a Director start says nothing about the new load.)
function H:i3_due(limit)
	local s = self.i3_start
	if s == nil then
		return
	end
	local tv = self.tv
	if tv.ps ~= "on" or not tv.up_since or not self.told_on or self.win then
		return
	end
	local at = math.max(s + M.SETTLE_CHECK_MS, tv.up_since + M.SETTLE_CHECK_MS, self.told_on + M.SETTLE_CHECK_MS,
		(self.last_change or -1e9) + M.SETTLE_CHECK_MS, self.last_cmd_at + M.SETTLE_CHECK_MS,
		(self.idle_since or -1e9) + M.SETTLE_CHECK_MS)
	if at > limit then
		return
	end
	self.i3_start = nil
	local var = self.proxy.var
	local bad = {}
	if var.volume ~= tv.volume then
		bad[#bad + 1] = string.format("volume %s (TV %d)", tostring(var.volume), tv.volume)
	end
	if (var.mute == true) ~= (tv.mute == true) then
		bad[#bad + 1] = string.format("mute %s (TV %s)", tostring(var.mute), tostring(tv.mute))
	end
	local want = M.BINDINGS[tv.input]
	if want and var.input ~= want then
		bad[#bad + 1] = string.format("input %s (TV %s = %d)", tostring(var.input), tv.input, want)
	end
	if #bad > 0 then
		self:flag("I3", at, "the proxy holds " .. table.concat(bad, ", "))
	else
		self:say(at, "I3 checked: the proxy holds the TV's values")
	end
end

-- The runtime ------------------------------------------------------------------------

local function seed_paired(c4)
	c4.persist["vz.token"] = M.TOKEN
	c4.persist_encrypted["vz.token"] = true
	c4.persist["vz.pairing"] = { v = 1, serial = M.SERIAL, diid = M.DIID, at = 1764900000, name = "Control4" }
	c4.persist["vz.identity"] = { v = 1, serial = M.SERIAL, diid = M.DIID, model = "E65-E1", port = 7345,
		mac_eth = M.MAC }
	c4.persist["vz.address"] = { v = 1, known = M.TV_IP, ever = true }
end

function H:hook(env, c4)
	local h = self
	local url = c4.url
	c4.url = function(c)
		local tr = url(c)
		tr.born = h:rel()
		return tr
	end
	local send = c4.SendToProxy
	c4.SendToProxy = function(c, binding, name, params, kind)
		send(c, binding, name, params, kind)
		if tonumber(binding) == M.BINDING then
			h:notify(name, params)
		end
	end
	local fire = c4.FireEventByID
	c4.FireEventByID = function(c, id)
		fire(c, id)
		if tonumber(id) == M.EVENT_ON_FAILED then
			h:on_failed(h:rel())
		end
	end
	c4.SendWOL = function()
		h:wol(h:rel())
	end
	c4.GetBoundConsumerDevices = function(_, _, binding)
		if tonumber(binding) == M.BINDING then
			return { [M.PROXY_ID] = "TV" }
		end
		return nil
	end
	c4.GetDeviceVariable = function(_, id, var)
		if tonumber(id) ~= M.PROXY_ID then
			return nil
		end
		local v = h.proxy.var
		if var == M.VAR.volume then
			return v.volume ~= nil and tostring(v.volume) or nil
		elseif var == M.VAR.mute then
			return v.mute ~= nil and (v.mute and "1" or "0") or nil
		elseif var == M.VAR.input then
			return v.input ~= nil and tostring(v.input) or nil
		end
		return nil
	end
	-- The instances this file watches (read only: state()).
	local power_mod = require("vz.power")
	local new = power_mod.new
	power_mod.new = function(ctx)
		local p = new(ctx)
		h.power = p
		return p
	end
	self.env, self.c4 = env, c4
end

function H:load(dit, kind)
	local now
	local persist, encrypted
	if self.env then
		now = self.c4.now_ms
		persist, encrypted = self.c4.persist, self.c4.persist_encrypted
		pcall(self.env.OnDriverDestroyed)
		for _, timer in ipairs(self.c4.timers) do
			timer.active = false
		end
		self.open = {}
		self.power = nil
	end
	local env, c4 = fake.load_driver(M.DRIVER, self.props)
	if now then
		c4.now_ms = now
		c4.persist, c4.persist_encrypted = persist, encrypted
	else
		self.t0 = c4.now_ms
		seed_paired(c4)
	end
	self:hook(env, c4)
	local t = self:rel()
	if kind then
		proxy_start(self.proxy, kind)
		self:say(t, kind == "startup" and "Director starts the driver" or "the driver is updated in place")
	end
	self.i3_start = t
	self.told_on = nil -- I3 waits for this load's ON (see i3_due)
	local before = self:snapshot()
	self.before = before
	env.OnDriverInit(dit)
	env.OnDriverLateInit(dit)
	self:sample(t, before)
end

-- The earliest active timer's due time (relative), dropping spent ones.
function H:next_timer()
	local live, best = {}, nil
	for _, timer in ipairs(self.c4.timers) do
		if timer.active then
			live[#live + 1] = timer
			if best == nil or timer.due < best then
				best = timer.due
			end
		end
	end
	self.c4.timers = live
	return best and (best - self.t0) or math.huge
end

-- Takes the transfers the driver opened since the last look.
function H:collect()
	for _, tr in ipairs(self.c4.transfers) do
		local born = tr.born or self:rel()
		local lost = false
		for _, w in ipairs(self.case.lost or {}) do
			if born >= w[1] and born < w[2] then
				lost = true
			end
		end
		self.open[#self.open + 1] = { tr = tr, born = born, lost = lost, due = born + self.tv.timing.latency,
			stage = "reach" }
	end
	self.c4.transfers = {}
end

function H:next_transfer()
	local best = math.huge
	for _, o in ipairs(self.open) do
		if o.due < best then
			best = o.due
		end
	end
	return best
end

-- Answers every transfer due by t, in due order (then the order opened). A
-- request reaches the TV `latency` after it started; a TV that does not
-- answer then fails it `silent` after it started.
function H:serve(t)
	local tv = self.tv
	for _ = 1, 1000 do
		self:collect()
		local pick, at
		for i, o in ipairs(self.open) do
			if o.due <= t and (pick == nil or o.due < pick.due) then
				pick, at = o, i
			end
		end
		if not pick then
			return
		end
		local tr = pick.tr
		tv_advance(tv, pick.due)
		if tr.cancelled or tr.finished then
			table.remove(self.open, at) -- given up on: nothing more
		elseif pick.stage == "silent" then
			table.remove(self.open, at)
			tr:fail(7, "Couldn't connect to server")
		elseif pick.stage == "lost" then
			-- curl's own total timeout (the client's deadline came first)
			table.remove(self.open, at)
			tr:fail(28, "Operation timed out")
		elseif not tv_answers(tv) then
			pick.stage = "silent"
			pick.due = math.max(pick.due, pick.born + tv.timing.silent)
		else
			local code, body = tv_answer(tv, tr, pick.due)
			if pick.lost then
				self.lost_at = pick.due
				self:say(pick.due, "net: the answer to " .. tr.method .. " "
					.. (tr.url:match("^https://[^/]+(/.*)$") or "") .. " is lost")
				pick.stage = "lost"
				pick.due = pick.born + 1000 * (tonumber((tr.options or {}).timeout) or 8)
			else
				table.remove(self.open, at)
				tr:respond(code, body)
			end
		end
	end
	error("tvsim_replay: more than 1000 answers in one instant")
end

-- A script event.
function H:apply(ev)
	local t, what, value = ev[1], ev[2], ev[3]
	local env, tv = self.env, self.tv
	tv_advance(tv, t)
	if what == "c4_on" or what == "c4_off" or what == "set_input" then
		self.last_cmd_at = t
		if what ~= "c4_off" then
			self.last_on_cmd_at = t
		end
		self:say(t, "control4: " .. (what == "c4_on" and "ON" or what == "c4_off" and "OFF"
			or ("SET_INPUT " .. tostring(value))))
		if what == "set_input" then
			self.set_bind, self.set_at = tonumber(value), t
			env.ReceivedFromProxy(M.BINDING, "SET_INPUT", { INPUT = tostring(value) })
		else
			env.ReceivedFromProxy(M.BINDING, what == "c4_on" and "ON" or "OFF", {})
		end
	elseif what == "remote_on" or what == "remote_off" then
		self:say(t, "person: the remote's power " .. (what == "remote_on" and "on" or "off"))
		tv_power(tv, what == "remote_on", "remote", t)
	elseif what == "tv_input" then
		if tv.ps == "on" and NAMES[value] then
			self:say(t, "person: input " .. value .. " at the TV")
			if tv.input ~= value then
				self:tv_changed(t)
			end
			tv.input = value
			if value ~= "cast" then
				tv.phys = value
			end
		end
	elseif what == "tv_mute" then
		if tv.ps == "on" then
			self:say(t, "person: mute " .. tostring(value) .. " at the TV")
			if tv.mute ~= (value == true) then
				self:tv_changed(t)
			end
			tv.mute = value == true
		end
	elseif what == "tv_volume" then
		if tv.ps == "on" then
			self:say(t, "person: volume " .. tostring(value) .. " at the TV")
			if tv.volume ~= value then
				self:tv_changed(t)
			end
			tv.volume = value
		end
	elseif what == "update" then
		self:load("DIT_UPDATING", "updating")
	elseif what == "restart" then
		self:load("DIT_STARTUP", "startup")
	else
		error("tvsim_replay: unknown event " .. tostring(what))
	end
end

local function new_harness(case, opts)
	local props = { ["TV Address"] = M.TV_IP, ["Debug Mode"] = (opts or {}).trace and "On" or "Off" }
	local p = case.props or {}
	props["Input Switch Delay (s)"] = tostring(p.input_switch or 2)
	props["Power On Delay (s)"] = tostring(p.power_on_delay or 0)
	local h = setmetatable({
		case = case,
		props = props,
		trace = {},
		violations = { I1 = 0, I2 = 0, I3 = 0, I4 = 0, I5 = 0, I6 = 0 },
		info = {},
		first = {},
		open = {},
		last_key = {},
		last_cmd_at = -1e9,
		last_on_cmd_at = -1e9,
		lost_at = -1e9,
		set_at = -1e9,
		opts = opts or {},
	}, H)
	h.tv = new_tv(h, case)
	h.proxy = new_proxy(case)
	return h
end

-- Runs one case; see the header for what it answers.
function M.run(case, opts)
	opts = opts or {}
	local h = new_harness(case, opts)
	local sink = log.sink
	local lines = h.trace
	log.sink = function(line)
		if opts.trace then
			lines[#lines + 1] = (h.c4 and secs(h:rel()) or "         ") .. "    " .. line
		end
	end
	log.set_debug(opts.trace == true)
	local ok, err = pcall(function()
		h:load(case.start == "startup" and "DIT_STARTUP" or "DIT_UPDATING",
			case.start == "startup" and "startup" or "updating")
		local events = {}
		for _, ev in ipairs(case.events or {}) do
			events[#events + 1] = ev
		end
		table.sort(events, function(a, b) return a[1] < b[1] end)
		local ei = 1
		local horizon = case.horizon or 120000
		for _ = 1, 200000 do
			local now = h:rel()
			h:collect()
			local nt = math.min(h:next_timer(), h:next_transfer(), horizon)
			if h.tv.t_next then
				nt = math.min(nt, h.tv.t_next)
			end
			if events[ei] then
				nt = math.min(nt, events[ei][1])
			end
			if nt < now then
				nt = now
			end
			h:i3_due(nt)
			local before = h:snapshot()
			h.before = before
			h.c4.advance(nt - now)
			tv_advance(h.tv, nt)
			h:serve(nt)
			while events[ei] and events[ei][1] <= nt do
				before = h:snapshot()
				h.before = before
				h:apply(events[ei])
				ei = ei + 1
				h:end_burst()
				h:sample(nt, before)
			end
			h:end_burst()
			h:sample(nt, before)
			if nt >= horizon then
				return
			end
		end
		error("tvsim_replay: the run did not reach its horizon")
	end)
	log.sink = sink
	log.set_debug(false)
	if not ok then
		error(err, 0)
	end
	return { violations = h.violations, info = h.info, first = h.first, trace = h.trace }
end

-- The names of the invariants a result breaks, sorted.
function M.broken(r)
	local out = {}
	for name, n in pairs(r.violations) do
		if n > 0 then
			out[#out + 1] = name
		end
	end
	table.sort(out)
	return out
end

return M
