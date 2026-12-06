-- Finding VIZIO SmartCast TVs on the controller's network (#2,
-- docs/smartcast-client-design.md §2.3; docs/edge-cases-tv.md §1, cited ET;
-- docs/edge-cases-control4.md §3 and X5, cited EC): one legacy unicast mDNS
-- query for _viziocast._tcp.local, then the identity check (vz/identity.lua)
-- of every address that answered; and, on a click only and at most once an
-- hour, the sweep of the controller's /24 on TCP 7345. Local only, never the
-- internet. This module finds and checks; it decides nothing: the driver
-- hands what it finds to identity.decide and acts on the decision.
--
-- Ported from corytron/c4-hue-driver@6978ec9 src/hue_bridge/bridge/discovery.lua
-- (find_all, find_paired, find_subnet, the shared window and identity checks)
-- and src/hue_bridge/bridge/sweep.lua (the TCP sweep, folded in here), with
-- the window of src/hue_syncbox/syncbox/discovery.lua (common/mdns.lua's
-- window); the owner's own Apache-2.0 code, adapted: the identity is a
-- serial and a DIID read without a key, at the announced port, then 7345
-- (identity.ports, never 9000 first); find_paired never sweeps (a sweep
-- without a click is forbidden, ET A3, A5) and checks the last address on
-- its other ports instead (ET A11); find_subnet keeps its hourly limit for
-- clicks too (ET §1, "the sweep").
--
--   local d = discovery.new(ctx)
--   d:find_all(done(list, detail), want)
--       first add, the search ladder, Find TV: one mDNS window (about 3 s),
--       then the identity check of every address that answered. `want`
--       (optional: a record, or a DIID) is taken beyond the window's cap and
--       checked first.
--   d:find_paired(want, last_ip, done(item | nil, how, detail))
--       the stored TV after its bound address stopped answering as it
--       (ET A4, A5, A7): mDNS, the answers naming its DIID first, then those
--       naming none, then the rest (a TXT id is only a hint, ET A20); then
--       last_ip on identity.ports(nil, stored port), the port change of ET
--       A11. `want` is the record (serial and DIID) or a serial. The first
--       address where identity.same(want, item) holds (the serial alone when
--       `want` names no DIID) comes back, never another TV's; every TV it
--       checked is in detail.items, for identity.decide. how: "mdns" | "address" with an item; "not_found",
--       "error" or "cancelled" (another TV was asked for) without one.
--   d:find_subnet(done(list, detail), around_ip)
--       Find TV's "search the network", on a click only: the TCP 7345 sweep
--       of around_ip's /24 (when given) and the controller's, at most
--       SWEEP_MAX_NETS, then the identity check of every address that
--       accepted; at most once per SWEEP_INTERVAL_MS, clicked or not
--       (detail.limited and detail.next_sweep_ms when held back).
--   d:check(ip, ports, done(item | nil, why, kind))
--       the identity check of one address (the bound one, a typed one, Use
--       This Address): `ports` a list, or the stored port, which becomes
--       identity.ports(nil, port). kind "unreachable" | "not_tv".
--   d:received(binding, port, data, from)    ReceivedFromNetwork
--   d:status_changed(binding, port, status)  OnConnectionStatusChanged
--       each true for discovery's binding (handled, whatever the state),
--       false for any other: the driver passes everything else on.
--   d:owns(binding), d:busy(), d:sweep_wait_ms(), d:subnet_nets(around_ip),
--   d:stop()
--   discovery.ladder_ms(step)       the wait before search `step` + 1 of the
--                                   ladder (ET A3)
--   discovery.subnet_label(nets)    the text of the offered sweep
--   discovery.searchable(ip), discovery.sweep_nets(centres, n),
--   discovery.sweep_plan(centres, skip, n), discovery.start_sweep(opts)
--
-- An item: { ip, port, serial, diid, model, cast_name, firmware,
-- api_version, mac_eth, mac_wifi, how = "mdns" | "address" | "sweep" }: the
-- identity check's answer, the MACs (and, when deviceinfo lacks them, the
-- model and the cast name) from the TXT record of the same DIID at the same
-- address. Lists hold one item per identity (the first address kept), at
-- most MAX_LIST, sorted by cast name, then serial. detail: { text (one line
-- for Last Action or the log), mdns = { answers, rejected, dropped,
-- candidates, sent, online, error, ms }, checked, unchecked, items (every TV
-- checked, find_paired), dropped = { { ip, why } }, unresolved = { {
-- instance, ip, why } } (find_all: the mDNS answers no identity check
-- resolved, which identity.decide counts, ET A10), error, ms }.
--
-- Every done comes once, from a timer, never inside the call that asked or
-- inside a Director callback. A second call while one of the same kind runs
-- joins it (find_paired: for the same TV) and gets the same answer; two
-- sweeps never run at once. d:stop() (OnDriverDestroyed) cancels
-- everything: the binding is disconnected, every TCP client closed, every
-- transfer and timer cancelled, and no done is called afterwards.
--
-- ctx (everything has a default):
--   identify(ip, port, done(item | nil, why, kind))  one unauthenticated
--                    deviceinfo read; may return a handle with :Cancel().
--                    Default identity.http_identify({ proto, url_factory })
--   proto, url_factory  for the default identify (vz/proto.lua; C4:url)
--   controller_ip()  default C4:GetControllerNetworkAddress()
--   log              default common.log
--   now_ms()         default C4:GetTime() (ms since the epoch, so the
--                    persisted sweep time survives a restart)
--   timer(ms, fn)    one-shot, returns a handle with :Cancel(); default
--                    C4:SetTimer
--   net = { create(binding, address), connect(binding, port, kind),
--           send(binding, port, data), disconnect(binding, port) }
--                    default C4:CreateNetworkConnection, C4:NetConnect,
--                    C4:SendToNetwork, C4:NetDisconnect
--   tcp()            a new TCP client; default C4:CreateTCPClient (none
--                    when the controller lacks it: no sweep)
--   store = { get(name), set(name, value) }  default C4:PersistGetValue /
--                    C4:PersistSetValue
--   mdns             default vz/mdns.lua
--   binding          default discovery.BINDING
--
-- DriverWorks calls, with the SDK file of each (API/ is
-- ~/c4-tools/reference/docs-driverworks-api/source/includes/, 32/ its
-- 32_serial_network_device/):
--   C4:CreateNetworkConnection(6008, "224.0.0.251")  32/_1 (the type is NetConnect's)
--   C4:NetConnect(6008, 5353, "UDP")                 32/_23
--   C4:SendToNetwork(6008, 5353, query)              32/_20 (NUL bytes allowed)
--   C4:NetDisconnect(6008, 5353)                     32/_24
--   OnConnectionStatusChanged(binding, port, status) 32/_27
--   ReceivedFromNetwork(binding, port, data, from)   32/_15 ("from" only since OS 4.0.0)
--   C4:GetControllerNetworkAddress()                 32/_5 (the master controller's)
--   C4:CreateTCPClient(), client:OnConnect, :OnError, :Connect, :Close
--                                                    API/14_lua_tcp_client/_1, _6, _8, _3, _2
--   C4:url() and its methods                         API/35_url/ (vz/identity.lua)
--   C4:SetTimer, C4:GetTime                          API/34_timer/_1, _2
--   C4:PersistGetValue, C4:PersistSetValue           API/26.5_persistence/_3, _4
-- None may run in OnDriverInit (each page says so); the driver searches from
-- OnDriverLateInit on.
--
-- The UDP pattern is the Hue driver's, which the owner's controller ran
-- (dev build 447, OS 3.4.2, Hue #334) [verified: hardware, by the Hue
-- project]: CreateNetworkConnection once per run of the Lua, NetConnect
-- "UDP" for one window, the legacy unicast query from Director's ephemeral
-- port once "ONLINE" (or after ONLINE_WAIT_MS), once more after REPEAT_MS,
-- answers taken for WINDOW_MS, then NetDisconnect. Port 5353 itself is
-- Director's: no query from it. ReceivedFromNetwork named no sender on OS
-- 3.4.2; on OS 4.x its fourth argument becomes a second candidate address,
-- checked like the first. That the TV answers this query from the
-- controller is [assumed] until K2 (EC §12); it answered the VM (research
-- §9.2, LIVE).
--
-- The binding: one fixed id, BINDING = 6008, for every search of every run,
-- never cleared (no SetBindingAddress with ''), as the Hue driver keeps its
-- own 6008, for its reasons (bridge/discovery.lua there): an id cleared and
-- created again inherited the old connection or did nothing on OS 3.4.3
-- (Hue's bridge/netcheck.lua, verified on hardware), and a fresh id per
-- search would leave a dead binding in the project each time (Hue #329).
-- Network bindings belong to their device (API 32/_1), so two devices of
-- this driver each search on their own 6008 (EC X5). 6009 is the spare. The
-- TV's own address binding (the static connection the dealer types the
-- address into) is the driver's, not this module's; this module never
-- touches it.
--
-- What an mDNS answer must be to count (common/mdns.lua's window): an
-- answer to this window's query, its id repeated; every address it names,
-- and the sender's on OS 4.x, private, link-local or documentation, never
-- the internet; at most MAX_ANSWERS datagrams parsed per window, and as many
-- again that name a wanted DIID.
--
-- Cost (the rate limits, every one a named constant below): one datagram
-- per window (two, the repeat); one unkeyed GET per address and port tried,
-- one at a time, at most IDENTITY_MAX addresses per job within
-- IDENTITY_CAP_MS; per sweep at most SWEEP_MAX_NETS × 254 TCP connects,
-- SWEEP_IN_FLIGHT at once, one every SWEEP_GAP_MS, nothing written, at most
-- once per SWEEP_INTERVAL_MS (its time persisted, STORE_LAST_SWEEP, before
-- it starts, so no restart resets it). The search ladder's cadence
-- (LADDER_MS, then LADDER_REPEAT_MS) and the ON's second search
-- (ON_SEARCH_AGAIN_MS) are the driver's to run (ET A3, A5).
--
-- Logs: addresses, ports and cast names; a serial or a DIID only as
-- identity.tail (research §9.1); never a MAC.

local common_mdns = require("common.mdns")
local identity = require("vz.identity")
local vzmdns = require("vz.mdns")

local discovery = {}

discovery.BINDING = 6008
discovery.ONLINE_WAIT_MS = 1500        -- the query goes out after this even without "ONLINE"
discovery.REPEAT_MS = 1000             -- the query once more, for a lost datagram
discovery.WINDOW_MS = 3000             -- answers taken after the first query (ET §1: 1 s repeat, 3 s)
discovery.IDENTIFY_WAIT_MS = 12000     -- per address and port (identity.TIMEOUT_S is 8 s)
discovery.IDENTITY_MAX = 16            -- addresses given the identity check per job
discovery.IDENTITY_CAP_MS = 60000      -- the identity stage after mDNS, and after a sweep's last connect
discovery.JOB_CAP_MS = 330000          -- a safety net: any job ends by then (a sweep of two /24 included)
discovery.MAX_LIST = 16                -- TVs listed
discovery.SWEEP_INTERVAL_MS = 3600000  -- a sweep at most once an hour, clicked or not (ET §1)
discovery.STORE_LAST_SWEEP = "vz.discovery.last_sweep_ms"
discovery.SWEEP_PORT = identity.API_PORT -- 7345: never a sweep of 9000 (research §1.1)
discovery.SWEEP_IN_FLIGHT = 4          -- connects at once, never more (the Hue house: 83 s per /24)
discovery.SWEEP_CONNECT_MS = 1500      -- a connect still pending then is closed: no answer
discovery.SWEEP_GAP_MS = 125           -- between two starts: at most 8 a second
discovery.SWEEP_CAP_PER_NET_MS = 110000 -- per /24 of the plan
discovery.SWEEP_MAX_NETS = 2
discovery.LADDER_MS = { 5000, 60000, 120000, 300000, 600000 } -- ET A3: 5 s, 60 s, 2, 5, 10 min
discovery.LADDER_REPEAT_MS = 900000    -- then every 15 min, one query each
discovery.ON_SEARCH_AGAIN_MS = 30000   -- ET A5: inside a Control4 ON, a second search 30 s in
discovery.ITEM_TEXT_MAX = 128          -- bytes of an mDNS instance name kept

-- The networks a sweep may cover: the leading octets and the prefix length
-- (RFC 1918 and RFC 5737's documentation networks; never the internet).
discovery.SWEEP_RANGES = {
	{ 10, bits = 8 }, { 172, 16, bits = 12 }, { 192, 168, bits = 16 },
	{ 192, 0, 2, bits = 24 }, { 198, 51, 100, bits = 24 }, { 203, 0, 113, bits = 24 },
}

-- binding -> true once CreateNetworkConnection ran in this run of the Lua.
local created = {}

local D = {}
D.__index = D

-- A timer, a transfer or a TCP client may be userdata on the controller.
local function cancel(handle)
	if handle ~= nil then
		pcall(function() handle:Cancel() end)
	end
end

local function have_c4(name)
	return C4 ~= nil and type(C4[name]) == "function"
end

local function contains(list, value)
	for _, v in ipairs(list) do
		if v == value then
			return true
		end
	end
	return false
end

function discovery.ladder_ms(step)
	step = math.max(1, math.floor(tonumber(step) or 1))
	return discovery.LADDER_MS[step] or discovery.LADDER_REPEAT_MS
end

local function default_ctx(ctx)
	local out = {}
	for k, v in pairs(ctx or {}) do
		out[k] = v
	end
	out.log = out.log or require("common.log")
	out.now_ms = out.now_ms or function() return C4:GetTime() end
	out.timer = out.timer or function(ms, fn)
		return C4:SetTimer(ms, function() fn() end)
	end
	out.controller_ip = out.controller_ip or function()
		if not have_c4("GetControllerNetworkAddress") then
			return nil
		end
		local ok, ip = pcall(C4.GetControllerNetworkAddress, C4)
		return ok and ip or nil
	end
	out.identify = out.identify or identity.http_identify({ proto = out.proto, url_factory = out.url_factory })
	out.net = out.net or {
		create = function(binding, address) C4:CreateNetworkConnection(binding, address) end,
		connect = function(binding, port, kind) C4:NetConnect(binding, port, kind) end,
		send = function(binding, port, data) C4:SendToNetwork(binding, port, data) end,
		disconnect = function(binding, port) C4:NetDisconnect(binding, port) end,
	}
	out.store = out.store or {
		get = function(name) return C4:PersistGetValue(name) end,
		set = function(name, value) C4:PersistSetValue(name, value) end,
	}
	out.mdns = out.mdns or vzmdns
	return out
end

function discovery.new(ctx)
	local d = setmetatable({}, D)
	d.ctx = default_ctx(ctx)
	d.log = d.ctx.log
	d.mdns = d.ctx.mdns
	d.binding = tonumber(d.ctx.binding) or discovery.BINDING
	d.window = nil       -- the mDNS window, shared by every job that waits for it
	d.identities = {}    -- "ip|ports" -> the identity check in flight, shared too
	d.jobs = {}          -- kind -> the job of that kind ("all", "paired", "subnet")
	d.sweeping = nil     -- the sweep task running
	d.late = 0           -- datagrams outside a window
	d.query_id = math.floor(tonumber(d.ctx.now_ms()) or 0) % 65535
	return d
end

function D:now()
	return tonumber(self.ctx.now_ms()) or 0
end

-- `fn` from a timer, under pcall, unless stopped; a raise goes to `on_error`
-- (or the log).
function D:_after(ms, fn, on_error)
	return self.ctx.timer(math.max(1, math.floor(ms)), function()
		if self.stopped then
			return
		end
		local ok, err = pcall(fn)
		if not ok then
			self.log.warn("discovery: a step failed: %s", tostring(err))
			if on_error then
				pcall(on_error, tostring(err))
			end
		end
	end)
end

function D:owns(binding)
	return tonumber(binding) == self.binding
end

function D:busy()
	return next(self.jobs) ~= nil or self.window ~= nil or self.sweeping ~= nil or next(self.identities) ~= nil
end

-- Jobs ---------------------------------------------------------------------------

-- A job's answer to every caller waiting for it, once, from a timer.
function D:_deliver(job, ...)
	if job.over then
		return
	end
	job.over = true
	cancel(job.cap_timer)
	if self.jobs[job.kind] == job then
		self.jobs[job.kind] = nil
	end
	if job.task then
		self:_end_task(job.task, "the search ended")
	end
	local args, n = { ... }, select("#", ...)
	local waiters = job.waiters
	self:_after(1, function()
		for _, done in ipairs(waiters) do
			local ok, err = pcall(done, unpack(args, 1, n))
			if not ok then
				self.log.warn("discovery: a %s caller failed: %s", job.kind, tostring(err))
			end
		end
	end)
end

function D:_job(kind, done, fail)
	local job = { kind = kind, waiters = { done }, t0 = self:now(), fail = fail, items = {}, dropped = {},
		checked = 0, unchecked = 0 }
	self.jobs[kind] = job
	job.cap_timer = self:_after(discovery.JOB_CAP_MS, function()
		job.fail(string.format("stopped at the %d s cap", math.floor(discovery.JOB_CAP_MS / 1000)))
	end)
	return job
end

-- A callback of `job`'s that fails the job, rather than leaving it waiting,
-- when it raises.
function D:_guard(job, fn)
	return function(...)
		if self.stopped or job.over then
			return
		end
		local ok, err = pcall(fn, ...)
		if not ok then
			self.log.warn("discovery: %s search failed: %s", job.kind, tostring(err))
			pcall(job.fail, "an error: " .. tostring(err))
		end
	end
end

-- The mDNS window -------------------------------------------------------------------

function D:_query(w)
	w.sent = w.sent + 1 -- first: an answer may come before SendToNetwork returns
	local ok, err = pcall(self.ctx.net.send, self.binding, self.mdns.PORT, w.mw:query())
	if not ok then
		self.log.warn("discovery: SendToNetwork failed: %s", tostring(err))
		if w.sent == 1 then
			w.error = "could not send the mDNS query: " .. tostring(err)
			self:_close_window(w)
		end
	end
end

function D:_send(w, why)
	if not w.open or w.sent > 0 then
		return
	end
	cancel(w.online_timer)
	self.log.debug("discovery: query 0x%04x sent, %d ms after NetConnect%s", w.mw.query_id, self:now() - w.t0,
		why and ("; " .. why) or "")
	local fail = function(e)
		w.error = w.error or e
		self:_close_window(w)
	end
	w.end_timer = self:_after(discovery.WINDOW_MS, function() self:_close_window(w) end, fail)
	w.repeat_timer = self:_after(discovery.REPEAT_MS, function()
		if w.open then
			self:_query(w)
		end
	end, fail)
	self:_query(w)
end

function D:_close_window(w)
	if not w.open then
		return
	end
	w.open = false
	cancel(w.online_timer)
	cancel(w.end_timer)
	cancel(w.repeat_timer)
	if w.connected then
		local ok, err = pcall(self.ctx.net.disconnect, self.binding, self.mdns.PORT)
		if not ok then
			self.log.warn("discovery: NetDisconnect failed: %s", tostring(err))
		end
	end
	if self.window == w then
		self.window = nil
	end
	local mw = w.mw
	local info = { answers = mw.answers, rejected = mw.rejected, dropped = mw.dropped, candidates = #mw.cands,
		online = w.online == true, sent = w.sent, error = w.error, ms = self:now() - w.t0 }
	self.log.debug("discovery: window closed after %d ms: %d answer(s), %d not usable, %d over the cap, "
		.. "%d candidate address(es)%s", info.ms, info.answers, info.rejected, info.dropped, info.candidates,
		info.error and ("; " .. info.error) or "")
	if self.stopped then
		return
	end
	for _, waiter in ipairs(w.waiters) do
		self:_after(1, function()
			local copy = {}
			for i, c in ipairs(mw.cands) do
				copy[i] = c
			end
			waiter(copy, info)
		end)
	end
end

-- `cb(rows, info)` after the window, joining the one open. `want`
-- (optional): a normalised DIID a caller waits for, whose answers the
-- window takes beyond its cap.
function D:_mdns(cb, want)
	local w = self.window
	if w then
		w.waiters[#w.waiters + 1] = cb
		w.mw:want(want)
		return
	end
	self.query_id = self.query_id % 65535 + 1
	w = { waiters = { cb }, mw = self.mdns.window(self.query_id), open = true, sent = 0, t0 = self:now() }
	w.mw:want(want)
	self.window = w
	local net = self.ctx.net
	local ok, err = pcall(function()
		if not created[self.binding] then
			net.create(self.binding, self.mdns.GROUP)
			created[self.binding] = true
			self.log.debug("discovery: binding %d created for %s", self.binding, self.mdns.GROUP)
		end
		-- As Snap One's SSDP module and the Hue driver do: a stale connection
		-- of an earlier window is closed first.
		pcall(net.disconnect, self.binding, self.mdns.PORT)
		w.connected = true
		net.connect(self.binding, self.mdns.PORT, "UDP")
	end)
	if not ok then
		w.error = "could not open the mDNS connection: " .. tostring(err)
		self.log.warn("discovery: %s", w.error)
		return self:_close_window(w)
	end
	if w.open and w.sent == 0 then
		w.online_timer = self:_after(discovery.ONLINE_WAIT_MS, function()
			self:_send(w, string.format("no ONLINE within %d ms, sent anyway", discovery.ONLINE_WAIT_MS))
		end, function(e)
			w.error = w.error or e
			self:_close_window(w)
		end)
	end
end

function D:status_changed(binding, port, status)
	if not self:owns(binding) then
		return false
	end
	local w = self.window
	if self.stopped or not w or not w.open then
		self.log.debug("discovery: %s on binding %s port %s outside a search", tostring(status), tostring(binding),
			tostring(port))
		return true
	end
	if tostring(status):upper() == "ONLINE" then
		w.online = true
		local ok, err = pcall(self._send, self, w, nil)
		if not ok then
			self.log.warn("discovery: the query failed: %s", tostring(err))
		end
	end
	return true
end

function D:received(binding, port, data, from)
	if not self:owns(binding) then
		return false
	end
	local w = self.window
	if self.stopped or not w or not w.open or w.sent == 0 or type(data) ~= "string" then
		self.late = self.late + 1
		self.log.debug("discovery: %s bytes on binding %s port %s outside a search",
			type(data) == "string" and #data or "no", tostring(binding), tostring(port))
		return true
	end
	local ok, added, why = pcall(w.mw.take, w.mw, data, from)
	if not ok then
		self.log.warn("discovery: an answer not taken: %s", tostring(added))
	elseif not added then
		self.log.debug("discovery: an answer of %d bytes not used: %s", #data, identity.clean(why, 200) or "?")
	else
		for _, c in ipairs(added) do
			local h = self.mdns.hints(c)
			self.log.debug("discovery: %s: DIID %s, model %s, address %s (%s), port %s",
				h.instance or "an unnamed instance", identity.tail(h.diid), h.model or "none", c.ip, c.via,
				tostring(h.port))
		end
	end
	return true
end

-- Identity ----------------------------------------------------------------------------

-- The item of an identity answer at ip:port, normalised, or nil.
local function item_of(found, ip, port)
	local record = identity.record(found)
	if not record then
		return nil
	end
	record.ip = ip
	record.port = identity.valid_port(found.port) or port
	record.firmware = identity.clean(found.firmware)
	record.api_version = identity.clean(found.api_version)
	return record
end

function D:_identified(key, f, item, why, kind)
	if f.over then
		return
	end
	f.over = true
	if self.identities[key] == f then
		self.identities[key] = nil
	end
	if item then
		self.log.debug("discovery: %s:%d answers as %s", f.ip, item.port, identity.label(item))
	end
	for _, waiter in ipairs(f.waiters) do
		self:_after(1, function() waiter(item, why, kind) end)
	end
end

-- The next port of `f`, its answer from a timer.
function D:_try_port(key, f)
	if f.over or self.stopped then
		return
	end
	f.i = f.i + 1
	local port = f.ports[f.i]
	if not port then
		return self:_identified(key, f, nil, table.concat(f.errors, "; "), f.kind)
	end
	local try = {}
	f.try = try
	local function finish(found, why, kind)
		if try.over then
			return
		end
		try.over = true
		cancel(try.guard)
		self:_after(1, function()
			if f.over then
				return
			end
			local item = type(found) == "table" and item_of(found, f.ip, port) or nil
			if item then
				return self:_identified(key, f, item)
			end
			if found then
				why, kind = "an answer without a serial number", "not_tv"
			end
			f.errors[#f.errors + 1] = string.format("port %d: %s", port, identity.clean(why, 160) or "no answer")
			if kind == "not_tv" then
				f.kind = "not_tv" -- something answered: more than unreachable
			end
			self:_try_port(key, f)
		end)
	end
	try.guard = self:_after(discovery.IDENTIFY_WAIT_MS, function()
		cancel(try.handle)
		finish(nil, string.format("no answer within %d s", math.floor(discovery.IDENTIFY_WAIT_MS / 1000)),
			"unreachable")
	end)
	local ok, handle = pcall(self.ctx.identify, f.ip, port, function(found, why, kind)
		local fine, err = pcall(finish, found, why, kind)
		if not fine then
			self.log.warn("discovery: the identity answer of %s failed: %s", f.ip, tostring(err))
		end
	end)
	if not ok then
		finish(nil, "the identity check could not start: " .. tostring(handle), "unreachable")
	elseif not try.over then
		try.handle = handle
	end
end

-- `cb(item | nil, why, kind)` for `ip` on `ports` in order, from a timer,
-- sharing a check in flight.
function D:_identify(ip, ports, cb)
	local key = ip .. "|" .. table.concat(ports, ",")
	local f = self.identities[key]
	if f then
		f.waiters[#f.waiters + 1] = cb
		return
	end
	f = { waiters = { cb }, ip = ip, ports = ports, i = 0, errors = {}, kind = "unreachable" }
	self.identities[key] = f
	self:_try_port(key, f)
end

function D:check(ip, ports, done)
	if self.stopped or type(done) ~= "function" then
		return
	end
	if type(ports) ~= "table" then
		ports = identity.ports(nil, ports)
	end
	local list = {}
	for _, p in ipairs(ports) do
		p = identity.valid_port(p)
		if p and not contains(list, p) then
			list[#list + 1] = p
		end
	end
	if type(ip) ~= "string" or ip == "" or #list == 0 then
		self:_after(1, function() done(nil, "no address or port to check", "unreachable") end)
		return
	end
	self:_identify(ip, list, done)
end

-- The identity check of `entries` ({ ip, ports }), one at a time, at most
-- IDENTITY_MAX and within IDENTITY_CAP_MS; on_result(entry, item, why,
-- kind) returns true to stop; then on_end(stopped, unchecked).
function D:_check_each(job, entries, on_result, on_end)
	local i, t0 = 0, self:now()
	local step
	step = function()
		i = i + 1
		local entry = entries[i]
		if not entry then
			return on_end(false, 0)
		end
		if i > discovery.IDENTITY_MAX or self:now() - t0 >= discovery.IDENTITY_CAP_MS then
			local left = #entries - i + 1
			job.unchecked = job.unchecked + left
			for j = i, #entries do
				job.dropped[#job.dropped + 1] = { ip = entries[j].ip, why = "not checked (the identity checks' cap)" }
			end
			self.log.info("discovery: %d address(es) left without the identity check (its cap)", left)
			return on_end(false, left)
		end
		job.checked = job.checked + 1
		self:_identify(entry.ip, entry.ports, self:_guard(job, function(item, why, kind)
			if on_result(entry, item, why, kind) then
				return on_end(true, #entries - i)
			end
			step()
		end))
	end
	step()
end

-- Items --------------------------------------------------------------------------------

-- The addresses of the window's rows, one entry per address with its rows,
-- ordered by rank(row) (lower first; an address takes its best row's rank),
-- then by first appearance. entry: { ip, port (announced), rows, rank }.
local function entries_of(mdns, rows, rank)
	local by_ip, order = {}, {}
	for _, row in ipairs(rows) do
		local e = by_ip[row.ip]
		if not e then
			e = { ip = row.ip, rows = {}, rank = math.huge, n = #order + 1 }
			by_ip[row.ip] = e
			order[#order + 1] = e
		end
		e.rows[#e.rows + 1] = row
		e.port = e.port or mdns.hints(row).port
		e.rank = math.min(e.rank, rank(row))
	end
	table.sort(order, function(a, b)
		if a.rank ~= b.rank then
			return a.rank < b.rank
		end
		return a.n < b.n
	end)
	return order
end

-- `item` with what the TXT record of its DIID at its address adds: the
-- MACs, and the model and cast name when deviceinfo had none. A record
-- naming another DIID adds nothing (a stale or foreign record, ET A20).
local function decorate(mdns, item, entry, how)
	item.how = how
	for _, row in ipairs(entry and entry.rows or {}) do
		local h = mdns.hints(row)
		if h.diid == nil or h.diid == item.diid then
			item.mac_eth = item.mac_eth or h.mac_eth
			item.mac_wifi = item.mac_wifi or h.mac_wifi
			item.model = item.model or h.model
			item.cast_name = item.cast_name or h.cast_name
		end
	end
	return item
end

-- One item per identity (the first address kept).
function D:_add_item(items, item)
	for _, other in ipairs(items) do
		if identity.same(other, item) then
			if other.ip ~= item.ip then
				self.log.debug("discovery: serial %s answers at %s and at %s; %s kept", identity.tail(item.serial),
					other.ip, item.ip, other.ip)
			end
			return other
		end
	end
	items[#items + 1] = item
	return item
end

local function sorted(items)
	table.sort(items, function(a, b)
		local an, bn = tostring(a.cast_name or ""):lower(), tostring(b.cast_name or ""):lower()
		if an ~= bn then
			return an < bn
		end
		return a.serial < b.serial
	end)
	local out = {}
	for i = 1, math.min(#items, discovery.MAX_LIST) do
		out[i] = items[i]
	end
	return out
end

local function tvs_text(n)
	return n == 1 and "1 VIZIO TV" or (n .. " VIZIO TVs")
end

-- The mDNS instances no identity check resolved: one whose DIID no item
-- has, or, naming none, none of whose addresses gave an item (ET A10: no
-- adoption while one is left).
local function unresolved_of(mdns, rows, items, dropped)
	local why_at, by_key, order = {}, {}, {}
	for _, d in ipairs(dropped) do
		why_at[d.ip] = why_at[d.ip] or d.why
	end
	for _, row in ipairs(rows) do
		local key = row.id or ("?" .. tostring(row.instance):lower())
		local u = by_key[key]
		if not u then
			u = { diid = row.id, instance = mdns.hints(row).instance, ips = {} }
			by_key[key] = u
			order[#order + 1] = u
		end
		u.ips[#u.ips + 1] = row.ip
	end
	local out = {}
	for _, u in ipairs(order) do
		local resolved, other = false, false
		for _, item in ipairs(items) do
			if u.diid then
				resolved = resolved or item.diid == u.diid
			else
				resolved = resolved or contains(u.ips, item.ip)
			end
			other = other or contains(u.ips, item.ip)
		end
		if not resolved then
			local why = other and "another TV answers at its address" or why_at[u.ips[1]] or "no identity answer"
			out[#out + 1] = { instance = u.instance, ip = u.ips[1], why = why }
		end
	end
	return out
end

-- A DIID from `want` (a record or a DIID), normalised, or nil.
local function want_diid(want)
	if type(want) == "table" then
		return identity.normalise_diid(want.diid)
	end
	return identity.normalise_diid(want)
end

-- find_all ---------------------------------------------------------------------------------

function D:find_all(done, want)
	if self.stopped or type(done) ~= "function" then
		return
	end
	local diid = want_diid(want)
	local running = self.jobs.all
	if running then
		running.waiters[#running.waiters + 1] = done
		if diid and self.window then
			self.window.mw:want(diid)
		end
		return
	end
	local job
	job = self:_job("all", done, function(text)
		self:_deliver(job, sorted(job.items), { text = "the search stopped: " .. text, error = text,
			dropped = job.dropped, unresolved = {}, checked = job.checked, unchecked = job.unchecked })
	end)
	self:_mdns(self:_guard(job, function(rows, info)
		local entries = entries_of(self.mdns, rows, function(row)
			return (diid ~= nil and row.id == diid) and 1 or 2
		end)
		for _, e in ipairs(entries) do
			e.ports = identity.ports(e.port, nil)
		end
		self:_check_each(job, entries, function(entry, item, why)
			if item then
				self:_add_item(job.items, decorate(self.mdns, item, entry, "mdns"))
			else
				job.dropped[#job.dropped + 1] = { ip = entry.ip, why = why }
				self.log.debug("discovery: %s answered mDNS but not the identity check: %s", entry.ip, tostring(why))
			end
			return false
		end, function()
			local unresolved = unresolved_of(self.mdns, rows, job.items, job.dropped)
			local text
			if info.error then
				text = "mDNS search failed: " .. info.error
			elseif #job.items == 0 then
				text = info.answers == 0 and "no VIZIO TV answered" or "no answer led to a VIZIO TV"
			else
				text = tvs_text(#job.items) .. " found by mDNS"
			end
			self.log.info("discovery: %s (%d answer(s), %d address(es) checked, %d unresolved)", text, info.answers,
				job.checked, #unresolved)
			self:_deliver(job, sorted(job.items), { text = text, mdns = info, dropped = job.dropped,
				unresolved = unresolved, checked = job.checked, unchecked = job.unchecked, error = info.error,
				ms = self:now() - job.t0 })
		end)
	end), diid)
end

-- find_paired ------------------------------------------------------------------------------

function D:find_paired(want, last_ip, done)
	if self.stopped or type(done) ~= "function" then
		return
	end
	local wanted = identity.record(type(want) == "table" and want or { serial = want })
	if not wanted then
		self:_after(1, function()
			done(nil, "error", { text = "no serial number to look for", error = "no serial number to look for" })
		end)
		return
	end
	local key = wanted.serial .. "|" .. tostring(wanted.diid)
	local running = self.jobs.paired
	if running and running.key == key then
		running.waiters[#running.waiters + 1] = done
		return
	end
	if running then
		running.fail_as("cancelled", "another TV was asked for")
	end
	local job
	job = self:_job("paired", done, function(text)
		job.fail_as("error", text)
	end)
	job.fail_as = function(how, text)
		self:_deliver(job, nil, how, { text = "the search stopped: " .. text, error = text, items = job.items,
			dropped = job.dropped })
	end
	job.key = key
	local last = common_mdns.parse_ipv4(last_ip)
	if last and not self.mdns.usable_address(last) then
		last = nil
	end
	self:_mdns(self:_guard(job, function(rows, info)
		self:_paired_checks(job, wanted, last, rows, info)
	end), wanted.diid)
end

function D:_paired_checks(job, wanted, last, rows, info)
	local tail = identity.tail(wanted.serial)
	-- The answers naming its DIID, then those naming none, then the rest.
	local entries = entries_of(self.mdns, rows, function(row)
		if wanted.diid ~= nil and row.id == wanted.diid then
			return 1
		end
		return row.id == nil and 2 or 3
	end)
	for _, e in ipairs(entries) do
		e.ports = identity.ports(e.port, wanted.port)
	end
	local listed = false
	for _, e in ipairs(entries) do
		listed = listed or e.ip == last
	end
	if last and not listed then
		entries[#entries + 1] = { ip = last, rows = {}, last = true, ports = identity.ports(nil, wanted.port) }
	end
	self:_check_each(job, entries, function(entry, item, why)
		if not item then
			job.dropped[#job.dropped + 1] = { ip = entry.ip, why = why }
			return false
		end
		item = self:_add_item(job.items, decorate(self.mdns, item, entry, entry.last and "address" or "mdns"))
		-- A record names a DIID: both must match; a serial alone: the serial
		-- (identity.decide still compares the DIID it stores).
		if (wanted.diid and identity.same(wanted, item)) or (not wanted.diid and item.serial == wanted.serial) then
			job.found = item
			return true
		end
		self.log.debug("discovery: %s answers as serial %s, not %s", entry.ip, identity.tail(item.serial), tail)
		return false
	end, function()
		local found = job.found
		if found then
			local text = found.how == "address" and "found at its last address" or "found by mDNS"
			self.log.info("discovery: serial %s %s at %s:%d", tail, text, found.ip, found.port)
			return self:_deliver(job, found, found.how, { text = text, mdns = info, items = job.items,
				dropped = job.dropped, checked = job.checked, ms = self:now() - job.t0 })
		end
		local text = info.error and ("not found (mDNS failed: " .. info.error .. ")")
			or (#rows == 0 and "not found (no mDNS answer)" or "not found (no answer checked out)")
		self.log.info("discovery: serial %s %s", tail, text)
		self:_deliver(job, nil, "not_found", { text = text, mdns = info, items = job.items, dropped = job.dropped,
			checked = job.checked, unchecked = job.unchecked, error = info.error, ms = self:now() - job.t0 })
	end)
end

-- The sweep ----------------------------------------------------------------------------------

-- The four octets of a dotted address, or nil.
local function octets(ip)
	local text = common_mdns.parse_ipv4(ip)
	if not text then
		return nil
	end
	local a, b, c, d = text:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	return { tonumber(a), tonumber(b), tonumber(c), tonumber(d) }
end

-- True when the /24 of `ip` may be swept; else false and why.
function discovery.searchable(ip)
	local o = octets(ip)
	if not o then
		return false, "not an IPv4 address"
	end
	for _, r in ipairs(discovery.SWEEP_RANGES) do
		local inside = o[1] == r[1]
		if r.bits == 12 then
			inside = inside and o[2] >= r[2] and o[2] <= r[2] + 15
		elseif r.bits >= 16 then
			inside = inside and o[2] == r[2] and (r.bits == 16 or o[3] == r[3])
		end
		if inside then
			return true
		end
	end
	return false, "not a private network"
end

-- The networks of a sweep, in order, without their hosts: { { net =
-- "a.b.c", centre = d }, ... }, and the centres skipped with why. `centres`
-- is a list (nil holes allowed, up to n) of addresses whose /24 to cover.
-- No API gives a driver its netmask, so nothing wider than a /24 is ever
-- guessed.
function discovery.sweep_nets(centres, n)
	local nets, skipped, seen = {}, {}, {}
	for i = 1, n or discovery.SWEEP_MAX_NETS do
		local ip = centres and centres[i]
		if ip ~= nil and ip ~= "" then
			local o = octets(ip)
			local ok, why = discovery.searchable(ip)
			local net = o and string.format("%d.%d.%d", o[1], o[2], o[3])
			if not ok then
				skipped[#skipped + 1] = { ip = tostring(ip), why = why }
			elseif not seen[net] and #nets < discovery.SWEEP_MAX_NETS then
				seen[net] = true
				nets[#nets + 1] = { net = net, centre = o[4] }
			end
		end
	end
	return nets, skipped
end

-- The addresses to try: { hosts = { ip, ... }, nets = { "a.b.c", ... },
-- skipped = { { ip, why } } }: each /24 from its centre outward (centre, +1,
-- -1, +2, ...), .1 to .254, the addresses in `skip` (the controller's own)
-- left out.
function discovery.sweep_plan(centres, skip, n)
	local out = { hosts = {}, nets = {}, skipped = {} }
	local never = {}
	for _, ip in pairs(skip or {}) do
		local o = octets(ip)
		if o then
			never[table.concat(o, ".")] = true
		end
	end
	local nets
	nets, out.skipped = discovery.sweep_nets(centres, n)
	for _, entry in ipairs(nets) do
		local net = entry.net
		out.nets[#out.nets + 1] = net
		local centre = entry.centre >= 1 and entry.centre <= 254 and entry.centre or 1
		local function add(h)
			local addr = net .. "." .. h
			if h >= 1 and h <= 254 and not never[addr] then
				out.hosts[#out.hosts + 1] = addr
			end
		end
		add(centre)
		for k = 1, 253 do
			add(centre + k)
			add(centre - k)
		end
	end
	return out
end

local function nets_text(nets)
	local parts = {}
	for _, net in ipairs(nets or {}) do
		parts[#parts + 1] = net .. ".x"
	end
	return table.concat(parts, " and ")
end

-- The offered sweep's text, naming its networks in order, or nil for none.
-- Each /24 takes about 90 s (the Hue house: 83 s).
function discovery.subnet_label(nets)
	nets = nets or {}
	if #nets == 0 then
		return nil
	elseif #nets == 1 then
		return string.format("Search every address of %s.x (about 2 minutes)", nets[1])
	end
	return string.format("Search every address of %s.x and %s.x (about 4 minutes)", nets[1], nets[2])
end

-- One sweep run (the Hue driver's bridge/sweep.lua, folded in): which hosts
-- accept a TCP connection on opts.port. Nothing is written on any
-- connection: each is closed as soon as it opens, fails or times out.
--   local run = discovery.start_sweep(opts)
--   opts = { hosts, port, in_flight, connect_ms, gap_ms, cap_ms,
--            tcp = fn() -> client | nil, timer(ms, fn), now_ms(), log,
--            on_open(ip, ms), on_done(result) }
--   run:stop(why), run:running()
--   result = { total, tried, open = { { ip, ms } }, timeouts, errors, failed,
--              aborted, ms, max_in_flight, stopped = why | nil, error }
-- on_done comes once, from a 1 ms timer, never inside a TCP callback or
-- inside run:stop. A client:Close of a pending connect calls its OnError
-- later (API 14_lua_tcp_client/_2-Close.md); that late call is ignored.
local Run = {}
Run.__index = Run

function Run:running()
	return not self.done
end

function Run:_after(ms, fn)
	return self.opts.timer(math.max(1, math.floor(ms)), function()
		local ok, err = pcall(fn)
		if not ok then
			self.log.warn("discovery sweep: a step failed: %s", tostring(err))
			self.result.error = self.result.error or tostring(err)
			self:stop("an error")
		end
	end)
end

function Run:_finish()
	if self.done then
		return
	end
	self.done = true
	cancel(self.cap_timer)
	cancel(self.pump_timer)
	self.cap_timer, self.pump_timer = nil, nil
	local r = self.result
	r.ms = self.opts.now_ms() - self.t0
	self.log.info("discovery sweep: %d of %d addresses in %.1f s%s: %d open on %d, %d silent, %d refused or failed, "
		.. "%d could not start, %d closed at the stop", r.tried, r.total, r.ms / 1000,
		r.stopped and (", stopped (" .. r.stopped .. ")") or "", #r.open, self.port, r.timeouts, r.errors, r.failed,
		r.aborted)
	local on_done = self.opts.on_done
	self.opts.timer(1, function()
		if on_done then
			local ok, err = pcall(on_done, r)
			if not ok then
				self.log.warn("discovery sweep: on_done failed: %s", tostring(err))
			end
		end
	end)
end

local function close_client(h)
	local client = h.client
	if client then
		pcall(function() client:Close(false) end)
	end
end

-- The end of one connect, once: "open", "timeout", "error", "failed" or "aborted".
function Run:_result(h, outcome, msg)
	if h.over then
		return
	end
	h.over = true
	cancel(h.timer)
	self.live[h] = nil
	self.in_flight = self.in_flight - 1
	local r = self.result
	local ms = self.opts.now_ms() - h.t0
	if outcome == "aborted" then
		r.aborted = r.aborted + 1
	elseif outcome == "open" then
		r.open[#r.open + 1] = { ip = h.ip, ms = ms }
		if self.opts.on_open and not self.done then
			local ok, err = pcall(self.opts.on_open, h.ip, ms)
			if not ok then
				self.log.warn("discovery sweep: on_open failed: %s", tostring(err))
			end
		end
	elseif outcome == "timeout" then
		r.timeouts = r.timeouts + 1
	elseif outcome == "error" then
		r.errors = r.errors + 1
	elseif outcome == "failed" then
		r.failed = r.failed + 1
		if r.failed <= 3 then
			self.log.warn("discovery sweep: a connect to %s could not start: %s", h.ip, tostring(msg))
		end
	end
	if outcome ~= "aborted" then
		self:_schedule(1)
	end
end

function Run:_schedule(ms)
	if self.pump_timer or self.done then
		return
	end
	self.pump_timer = self:_after(ms, function()
		self.pump_timer = nil
		self:_pump()
	end)
end

function Run:_connect(ip)
	local h = { ip = ip, t0 = self.opts.now_ms() }
	local r = self.result
	self.in_flight = self.in_flight + 1
	r.max_in_flight = math.max(r.max_in_flight, self.in_flight)
	self.last_start = h.t0
	self.live[h] = true
	r.tried = r.tried + 1
	h.timer = self:_after(self.connect_ms, function()
		if not h.over then
			self:_result(h, "timeout")
			close_client(h)
		end
	end)
	local ok, err = pcall(function()
		local client = self.opts.tcp()
		if not client then
			error("no TCP client", 0)
		end
		h.client = client
		client:OnConnect(function(c)
			local fine, why = pcall(self._result, self, h, "open")
			-- Closed whatever happened: nothing is ever written.
			pcall(function() c:Close(false) end)
			if not fine then
				self.log.warn("discovery sweep: OnConnect failed: %s", tostring(why))
			end
		end)
		client:OnError(function(_, code, msg)
			local fine, why = pcall(self._result, self, h, "error", tostring(code) .. " " .. tostring(msg))
			if not fine then
				self.log.warn("discovery sweep: OnError failed: %s", tostring(why))
			end
		end)
		if client:Connect(ip, self.port) == nil then
			error("Connect answered nil", 0)
		end
	end)
	if not ok then
		self:_result(h, "failed", tostring(err))
		close_client(h)
	end
end

function Run:_pump()
	if self.done then
		return
	end
	local hosts = self.opts.hosts
	while self.in_flight < self.limit and self.index < #hosts do
		local wait = self.last_start and (self.last_start + self.gap_ms - self.opts.now_ms()) or 0
		if wait > 0 then
			return self:_schedule(wait)
		end
		self.index = self.index + 1
		self:_connect(hosts[self.index])
		if self.done then
			return
		end
	end
	if self.index >= #hosts and self.in_flight == 0 then
		self:_finish()
	end
end

-- Every pending connect closed and counted as aborted; on_done follows.
function Run:stop(why)
	if self.done then
		return
	end
	self.result.stopped = self.result.stopped or why or "stopped"
	self.index = #self.opts.hosts
	local pending = {}
	for h in pairs(self.live) do
		pending[#pending + 1] = h
	end
	for _, h in ipairs(pending) do
		self:_result(h, "aborted")
		close_client(h)
	end
	self:_finish()
end

function discovery.start_sweep(opts)
	local run = setmetatable({}, Run)
	run.opts = opts
	run.log = opts.log or require("common.log")
	run.port = opts.port or discovery.SWEEP_PORT
	run.limit = math.max(1, math.min(math.floor(opts.in_flight or discovery.SWEEP_IN_FLIGHT),
		discovery.SWEEP_IN_FLIGHT))
	run.connect_ms = opts.connect_ms or discovery.SWEEP_CONNECT_MS
	run.gap_ms = opts.gap_ms or discovery.SWEEP_GAP_MS
	run.index, run.in_flight, run.live = 0, 0, {}
	run.t0 = opts.now_ms()
	run.result = { total = #opts.hosts, tried = 0, open = {}, timeouts = 0, errors = 0, failed = 0, aborted = 0,
		max_in_flight = 0 }
	if type(opts.tcp) ~= "function" then
		run.result.error = "no C4:CreateTCPClient on this controller"
		run.log.warn("discovery sweep: %s", run.result.error)
		run:_finish()
		return run
	end
	run.cap_timer = run:_after(opts.cap_ms or discovery.SWEEP_CAP_PER_NET_MS, function()
		run:stop("the time cap")
	end)
	run:_pump()
	return run
end

function D:sweep_wait_ms()
	local now = self:now()
	local last = self.last_sweep
	local ok, stored = pcall(self.ctx.store.get, discovery.STORE_LAST_SWEEP)
	stored = ok and tonumber(stored) or nil
	if stored and (not last or stored > last) then
		last = stored
	end
	if not last or last > now then
		return 0 -- never swept, or a clock that went back: allowed
	end
	return math.max(0, last + discovery.SWEEP_INTERVAL_MS - now)
end

function D:_record_sweep()
	local now = self:now()
	self.last_sweep = now
	local ok, err = pcall(self.ctx.store.set, discovery.STORE_LAST_SWEEP, now)
	if not ok then
		self.log.warn("discovery: could not store the sweep time: %s", tostring(err))
	end
end

function D:_tcp()
	if self.ctx.tcp then
		return self.ctx.tcp
	end
	if have_c4("CreateTCPClient") then
		return function() return C4:CreateTCPClient() end
	end
	return nil
end

-- The controller's address, or nil.
function D:_controller()
	local ok, controller = pcall(self.ctx.controller_ip)
	if not ok then
		self.log.warn("discovery: the controller's address could not be read: %s", tostring(controller))
		controller = nil
	end
	if type(controller) ~= "string" or controller == "" then
		controller = nil
	end
	return controller
end

-- The networks find_subnet(done, around_ip) would search, in its order
-- ("10.0.2", ...): the /24 of around_ip first, then the controller's.
function D:subnet_nets(around_ip)
	local nets = discovery.sweep_nets({ around_ip, self:_controller() }, discovery.SWEEP_MAX_NETS)
	local out = {}
	for i, entry in ipairs(nets) do
		out[i] = entry.net
	end
	return out
end

-- A sweep of `plan` for `job`: on_identity(ip, item, why) for every address
-- that accepted, then on_end(result, task).
function D:_sweep(job, plan, on_identity, on_end)
	local task = { job = job, plan = plan, on_identity = on_identity, on_end = on_end, queue = {}, checked = 0,
		unchecked = 0 }
	job.task = task
	self.sweeping = task
	self:_record_sweep()
	self.log.info("discovery: searching %s for VIZIO TVs (%d addresses, port %d)", nets_text(plan.nets),
		#plan.hosts, discovery.SWEEP_PORT)
	task.run = discovery.start_sweep({
		hosts = plan.hosts,
		port = discovery.SWEEP_PORT,
		cap_ms = discovery.SWEEP_CAP_PER_NET_MS * math.max(1, #plan.nets),
		tcp = self:_tcp(),
		timer = function(ms, fn) return self:_after(ms, fn, function(e) task.job.fail(e) end) end,
		now_ms = function() return self:now() end,
		log = self.log,
		on_open = function(ip)
			if task.over then
				return
			end
			task.queue[#task.queue + 1] = ip
			self:_pump_task(task)
		end,
		on_done = function(result)
			if task.over then
				return
			end
			task.result = result
			task.stage_a_done = true
			task.tail_timer = self:_after(discovery.IDENTITY_CAP_MS, function()
				self.log.info("discovery: the identity checks after the sweep stopped at their cap")
				self:_end_task(task, "the identity cap")
			end, function(e) task.job.fail(e) end)
			self:_pump_task(task)
		end,
	})
end

function D:_pump_task(task)
	if task.over or task.busy then
		return
	end
	if task.job.over then
		return self:_end_task(task, "the search ended")
	end
	local ip = table.remove(task.queue, 1)
	if ip and task.checked >= discovery.IDENTITY_MAX then
		task.unchecked = task.unchecked + 1 + #task.queue
		task.queue = {}
		ip = nil
	end
	if ip then
		task.busy = true
		task.checked = task.checked + 1
		self:_identify(ip, { discovery.SWEEP_PORT }, self:_guard(task.job, function(item, why)
			task.busy = false
			if task.over then
				return
			end
			task.on_identity(ip, item, why)
			self:_pump_task(task)
		end))
		return
	end
	if task.stage_a_done then
		self:_end_task(task, nil)
	end
end

function D:_end_task(task, why)
	if task.over then
		return
	end
	task.over = true
	cancel(task.tail_timer)
	if task.run and task.run:running() then
		task.run:stop(why or "ended")
	end
	if self.sweeping == task then
		self.sweeping = nil
	end
	local result = task.result or (task.run and task.run.result) or {}
	if not task.job.over then
		local ok, err = pcall(task.on_end, result, task)
		if not ok then
			self.log.warn("discovery: the end of a sweep failed: %s", tostring(err))
			pcall(task.job.fail, "an error: " .. tostring(err))
		end
	end
end

local function plan_refusal(plan, controller)
	local parts = {}
	for _, s in ipairs(plan.skipped) do
		parts[#parts + 1] = string.format("%s is %s", s.ip, s.why)
	end
	if not controller then
		parts[#parts + 1] = "no controller address"
	end
	return "no network to search" .. (#parts > 0 and (": " .. table.concat(parts, "; ")) or "")
end

-- find_subnet ------------------------------------------------------------------------------

function D:find_subnet(done, around_ip)
	if self.stopped or type(done) ~= "function" then
		return
	end
	local running = self.jobs.subnet
	if running then
		running.waiters[#running.waiters + 1] = done
		return
	end
	local job
	job = self:_job("subnet", done, function(text)
		self:_deliver(job, sorted(job.items), { text = "the search stopped: " .. text, error = text,
			dropped = job.dropped, unresolved = {} })
	end)
	local wait = self:sweep_wait_ms()
	if wait > 0 then
		local text = string.format("the network search runs at most once an hour (next in %d min)",
			math.max(1, math.ceil(wait / 60000)))
		self.log.info("discovery: %s", text)
		return self:_deliver(job, {}, { text = text, limited = true, next_sweep_ms = self:now() + wait,
			dropped = {}, unresolved = {} })
	end
	local controller = self:_controller()
	local plan = discovery.sweep_plan({ around_ip, controller }, { controller }, discovery.SWEEP_MAX_NETS)
	if #plan.hosts == 0 then
		local text = plan_refusal(plan, controller)
		self.log.info("discovery: %s", text)
		return self:_deliver(job, {}, { text = text, error = text, dropped = {}, unresolved = {} })
	end
	self:_sweep(job, plan, function(ip, item, why)
		if item then
			self:_add_item(job.items, decorate(self.mdns, item, nil, "sweep"))
		else
			job.dropped[#job.dropped + 1] = { ip = ip, why = why }
			self.log.debug("discovery sweep: %s accepts port %d but is not a VIZIO TV: %s", ip, discovery.SWEEP_PORT,
				tostring(why))
		end
	end, function(result, task)
		local summary = { nets = plan.nets, total = result.total, tried = result.tried,
			open = result.open and #result.open or 0, ms = result.ms, stopped = result.stopped, error = result.error,
			unchecked = task.unchecked, skipped = plan.skipped }
		local text
		if result.error then
			text = "the search of " .. nets_text(plan.nets) .. " failed: " .. result.error
		else
			text = string.format("searched %s: %s (of %d address(es) that accept port %d)", nets_text(plan.nets),
				#job.items == 0 and "no VIZIO TV" or tvs_text(#job.items), summary.open, discovery.SWEEP_PORT)
		end
		self.log.info("discovery: %s", text)
		self:_deliver(job, sorted(job.items), { text = text, sweep = summary, dropped = job.dropped, unresolved = {},
			checked = task.checked, unchecked = task.unchecked, error = result.error, ms = self:now() - job.t0 })
	end)
end

-- Stop ----------------------------------------------------------------------------------------

-- OnDriverDestroyed: everything cancelled, no done afterwards.
function D:stop()
	if self.stopped then
		return
	end
	self.stopped = true
	local w = self.window
	if w then
		self:_close_window(w)
	end
	for _, job in pairs(self.jobs) do
		job.over = true
		cancel(job.cap_timer)
	end
	self.jobs = {}
	local task = self.sweeping
	if task then
		task.over = true
		cancel(task.tail_timer)
		if task.run and task.run:running() then
			task.run:stop("the driver stopped")
		end
	end
	self.sweeping = nil
	for _, f in pairs(self.identities) do
		f.over = true
		if f.try then
			f.try.over = true
			cancel(f.try.guard)
			cancel(f.try.handle)
		end
	end
	self.identities = {}
end

return discovery
