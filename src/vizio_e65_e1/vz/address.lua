-- The TV's address (#2, docs/v1-design.md D2, D3, D11, §3's address rows,
-- §4's Find TV and Use This Address; docs/edge-cases-tv.md §1, cited ET;
-- docs/edge-cases-control4.md §2.2, §3 and §8, cited EC): the `TV Address`
-- property, the glue over vz/discovery.lua and vz/identity.lua that fills it,
-- follows the TV when it moves and checks, before anything keyed goes out,
-- that the address answers as the TV the driver holds (T96). The decisions
-- are identity.decide's (ET §1's automatic, offered and forbidden cases);
-- this module feeds it, acts on what it decides, writes the rows it owns and
-- keeps the address record.
--
--   local ad = require("vz.address").new(ctx)
--   ad:start(dit)            OnDriverLateInit: the record, the rows, the
--                            first identity check or the search ladder
--   ad:current()             -> host, port when the bound address answered,
--                            at its last check, as the stored TV (serial and
--                            DIID); while no usable token is held (pairing
--                            itself, unkeyed reads), host and port unless the
--                            address answers as another device; else nil, why
--   ad:host(), ad:port()     the two halves of current(), for vz.client's
--                            ctx.host and ctx.port
--   ad:verified(), ad:generation()
--   ad:find(done(offers, text))       Find TV (a click): mDNS, then, when
--                            that finds no TV or not the stored one, the
--                            search of the network (discovery's hourly limit)
--   ad:use(ip, done(ok, text))        Use This Address (a click): the
--                            address of an offer, or any address typed; ip
--                            nil or "" takes the only offer
--   ad:offers()              the TVs the last search listed, for Use This
--                            Address: { ip, port, label, text, how,
--                            claimed_by, held_by, current }
--   ad:property_changed(name, value) -> true when the property is this
--                            module's (TV Address, Find And Follow Address)
--   ad:received(binding, port, data, from) -> true when handled
--   ad:status_changed(binding, port, status) -> true when handled
--                            the mDNS binding (discovery.BINDING, 6008,
--                            created dynamically by vz/discovery.lua)
--   ad:reachability(up, detail)       vz.client's on_reachability: a TV
--                            that stops answering loses its verification
--                            until its identity is read again
--   ad:recheck(done(same))   before a token refusal is believed (ET PR11):
--                            the identity read again, nothing keyed meanwhile
--   ad:pair_target(done(host, port, item | nil, nil, nil, why))
--                            vz/pairing.lua's check before /pairing/start
--   ad:verify_now(), ad:search_now(reason)
--                            vz/power.lua's hooks inside a Control4 ON (ET
--                            A5): read the identity now; search for the TV now
--   ad:sibling(params) -> true when handled   the claim message of another
--                            device of this driver (below)
--   ad:info(), ad:item(), ad:macs(), ad:diagnostics()
--   ad:stop()                OnDriverDestroyed: timers, searches, discovery
--
-- ctx (everything but store has a default):
--   store             vz/store.lua's instance: identity(), set_identity(),
--                     address(), set_address(), paired()
--   discovery         vz/discovery.lua's instance, or fn() -> instance;
--                     default discovery.new({ log, now_ms, timer })
--   identity          default vz/identity.lua
--   ladder_ms(step)   default discovery.ladder_ms (ET A3's ladder)
--   property(name)    default Properties[name]
--   update_property(name, value)    default C4:UpdateProperty (API
--                     24_properties/_5-UpdateProperty.md; not in
--                     OnDriverInit, so the rows are written from start on)
--   timer(ms, fn)     one-shot, a handle with :Cancel(); default C4:SetTimer
--                     (API 34_timer/_1-SetTimer.md)
--   now_ms()          default C4:GetTime() (ms since the epoch, API
--                     34_timer/_2-GetTime.md; the follow caps count in s)
--   log, last_action(text), on_change(info),
--   on_address_changed(new, old, how)  how: "adopted" | "followed" |
--                     "chosen" | "typed" (the event Address Changed)
--   quiet()           optional: true while silence is expected (the TV off
--                     in Eco, vz/power.lua): no search ladder then, only
--                     the identity re-check
--   siblings()        the other devices of this driver: a list of ids, or
--                     nil when the lookup fails (unknown, never "none").
--                     Default C4:GetDevices({ C4iNames = DRIVER_FILE and
--                     C4:GetDriverFileName() })
--                     (API 22_miscellaneous/_9-GetDevices.md) without this
--                     device's own id (C4:GetDeviceID, _11-GetDeviceID.md);
--                     a list that lacks this device's own id is unknown
--   my_id()           default C4:GetDeviceID()
--   send(id, command, params)   default C4:SendToDevice(id, command, params,
--                     true, false) (API 32_serial_network_device/
--                     _19-SendToDevice.md: empty values allowed, not logged)
--
-- The property (D2): `TV Address` holds the address, empty = discover. The
-- driver writes it with C4:UpdateProperty when it adopts, follows or takes
-- a Use This Address; Director calls no OnPropertyChanged for that (API
-- 24_properties/_3-OnPropertyChanged.md, usage note), and the record keeps
-- the value written anyway (`written`), so an OnPropertyChanged naming that
-- same value is taken for the driver's own and not the dealer's. Every
-- other change is the dealer's and wins (ET A13): the typed address is
-- `pending` until the stored TV answers there (persisted, never ended by time
-- or a restart), and nothing follows while it is. Clearing it is the stop
-- (ET A14): `ever` plus an empty property means nothing searches, adopts or
-- writes until an address is typed or Use This Address is clicked. A value
-- that changed while the driver was not running (a restore, an edit before
-- late init) is found at start by comparing it with `known` and is the
-- dealer's as well. `Find And Follow Address` Off stops the searches, the
-- adoption and the following, never the identity checks that guard the
-- token. There is no static network connection, no SetBindingAddress and no
-- binding-write gate (D2 overrides AWOL's route C).
--
-- The record (vz/store.lua, `vz.address`): { ever, pending, follows (epoch
-- s of the automatic follows, identity's caps), found_by (the Found By row),
-- known (the property's value last seen or written), written (the value the
-- driver last wrote) }. Written only when it changes; never a desired state.
--
-- Identity before the token (T96; ET §1; EC N4): verified() is true only
-- after an unauthenticated deviceinfo read at the address (discovery:check,
-- vz/identity.lua's http_identify) answered with the stored serial and DIID,
-- in this address's generation. It goes false at every address change, a
-- check that answers otherwise, a typed address still pending, and the first
-- failure of a request (reachability), and comes back only from a check.
-- current() hands the address to vz.client only then, so with a token held
-- no request leaves for an address that has not just passed the check.
--
-- Cadences (the owner's minimize-polling rule, each with its reason):
--   - the identity re-check of a bound address that is not verified, every
--     RECHECK_MS (60 s): D6's unreachable cadence, the one request a minute
--     ET T1 allows a TV that does not answer; it replaces the poll while
--     nothing keyed may go out (vz.client answers no_host meanwhile);
--   - the search ladder of an empty address (never stopped, switch On):
--     find_all at 5 s, then 60 s, 2, 5, 10 min, then every 15 min, one mDNS
--     query each (ET A3; discovery.ladder_ms(n) is the wait before search n);
--   - the search for the stored TV when its address went silent (switch On,
--     not pending, an IPv4 address, not quiet()): find_paired at once (ET A4,
--     P14), then on the same ladder from 60 s, because a TV that moved while
--     off is found only once it answers somewhere (ET A5) and no event says
--     when; at most one mDNS query per step;
--   - one search per held episode (the address answers as another device,
--     ET A7), and searches inside a Control4 ON when vz/power.lua asks
--     (search_now, ET A5). The sweep of the /24 is Find TV's only (a click,
--     at most hourly: discovery's own limit).
--
-- Other devices of this driver (D3; EC L8, L9; ET A2, A8, A10): `claimed`
-- and `held` of identity.decide come from a claim message between devices,
-- because the documented API gives no way to read another device's
-- persisted values (26.5_persistence takes no device id) or properties (24_
-- properties reads only this driver's own and the project's). Each device
-- sends SIBLING_COMMAND to every other device of this driver at start
-- (asking for theirs) and whenever its identity or address changes: {
-- FROM = its id, SERIAL = its stored serial or "", ADDRESS = its TV Address
-- or "", ASK = "1" | "0" }, with C4:SendToDevice, not logged. The receiving
-- driver's ExecuteCommand hands the params to ad:sibling. Claims stay
-- unknown (nil) while any current sibling has not answered, so nothing is
-- adopted then unless the stored serial is the one found.
--
-- Control4 guidelines (docs/c4-av-guidelines.md): T53 (TV Address the only
-- editable row here; Found By, TV Identity and MAC Addresses read-only),
-- T56 (info().text and Last Action say what is wrong and what to do), T58
-- (UpdateProperty calls no OnPropertyChanged, relied on and guarded), T64
-- (the address in a property, D2), T77 (stop() cancels every timer and
-- search), T96 (nothing keyed to an address before its identity read
-- matches), T97 (discovery's fixed dynamic binding, its callbacks forwarded).
-- A written departure: T81's SetBindingAddress is not used, because D2 puts
-- the address in a property and no static connection exists to move.
--
-- Logs: addresses, ports and cast names; a serial or DIID only as
-- identity.tail; never a MAC.

local identity_mod = require("vz.identity")
local common_mdns = require("common.mdns")

local address = {}

address.PROP_ADDRESS = "TV Address"
address.PROP_FOUND_BY = "Found By"
address.PROP_SWITCH = "Find And Follow Address"
address.PROP_IDENTITY = "TV Identity"
address.PROP_MACS = "MAC Addresses"
address.RECHECK_MS = 60000          -- D6's unreachable cadence (see the header)
address.KICK_MS = 1                 -- out of a Director or transfer callback
address.SIBLING_COMMAND = "VZ_ADDRESS_CLAIM"
address.DRIVER_FILE = "vizio_e65_e1.c4z"
address.HOST_MAX = 253
address.UNKNOWN = "Not known yet"

local A = {}
A.__index = A

local function nop() end

local function cancel(handle)
	if handle ~= nil then
		pcall(function() handle:Cancel() end)
	end
end

local function trim(v)
	if v == nil then
		return ""
	end
	return (tostring(v):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- An address a request may use: an IPv4 address (dotted, as common/mdns.lua
-- reads it) or a host name of letters, digits, dots and hyphens (ET A15),
-- nothing that could move a request elsewhere; else nil.
function address.valid_host(v)
	if type(v) ~= "string" or v == "" or #v > address.HOST_MAX then
		return nil
	end
	local dotted = common_mdns.parse_ipv4(v)
	if dotted then
		return dotted
	end
	if v:match("^%d+%.%d+%.%d+%.%d+$") then
		return nil -- four numbers that are not an address (an octet over 255)
	end
	if v:match("^[%w][%w%.%-]*$") and not v:find("..", 1, true) then
		return v
	end
	return nil
end

local function is_ipv4(v)
	return type(v) == "string" and common_mdns.parse_ipv4(v) ~= nil
end

-- "E65-E1 …000A" (v1 §3: the model and the serial's last four only).
function address.identity_text(rec)
	if type(rec) ~= "table" or not identity_mod.normalise_serial(rec.serial) then
		return address.UNKNOWN
	end
	return (identity_mod.clean(rec.model, 24) or "VIZIO TV") .. " " .. identity_mod.tail(rec.serial)
end

-- "wired 00:00:5E:00:53:B1, Wi-Fi 00:00:5E:00:53:B2" (v1 §3).
function address.macs_text(rec)
	local parts = {}
	if type(rec) == "table" then
		local eth, wifi = identity_mod.normalise_mac(rec.mac_eth), identity_mod.normalise_mac(rec.mac_wifi)
		if eth then
			parts[#parts + 1] = "wired " .. eth
		end
		if wifi then
			parts[#parts + 1] = "Wi-Fi " .. wifi
		end
	end
	if #parts == 0 then
		return address.UNKNOWN
	end
	return table.concat(parts, ", ")
end

-- How an item was found, for Found By: "mDNS", "search of 10.0.2.x", "its
-- last address".
local function how_text(item)
	local how = type(item) == "table" and item.how or nil
	if how == "sweep" then
		local a, b, c = tostring(item.ip):match("^(%d+)%.(%d+)%.(%d+)%.%d+$")
		return a and string.format("search of %s.%s.%s.x", a, b, c) or "search of the network"
	elseif how == "address" then
		return "its last address"
	end
	return "mDNS"
end

-- The record of `item`, with what `stored` knows of the same TV (the MACs a
-- plain check does not read, the model, the cast name).
local function merged(stored, item)
	local rec = identity_mod.record(item) or {}
	if type(stored) == "table" and stored.serial == rec.serial then
		for _, f in ipairs({ "diid", "model", "port", "mac_eth", "mac_wifi", "cast_name" }) do
			if rec[f] == nil then
				rec[f] = stored[f]
			end
		end
	end
	return rec
end

local function default_ctx(ctx)
	local out = {}
	for k, v in pairs(ctx or {}) do
		out[k] = v
	end
	assert(out.store, "vz.address: ctx.store is required")
	out.log = out.log or require("common.log")
	out.property = out.property or function(name)
		return Properties ~= nil and Properties[name] or nil
	end
	out.update_property = out.update_property or function(name, value) C4:UpdateProperty(name, value) end
	out.timer = out.timer or function(ms, fn) return C4:SetTimer(ms, function() fn() end) end
	out.now_ms = out.now_ms or function() return C4:GetTime() end
	out.last_action = out.last_action or nop
	out.my_id = out.my_id or function() return C4:GetDeviceID() end
	out.send = out.send or function(id, command, params) C4:SendToDevice(id, command, params, true, false) end
	out.siblings = out.siblings or function()
		if C4 == nil or type(C4.GetDevices) ~= "function" then
			return nil
		end
		-- The package's own file name too, when it is not the usual one (API
		-- 22_miscellaneous/_13.5-GetDriverFileName.md, OS 3.3.0).
		local names = address.DRIVER_FILE
		local okf, file = pcall(function() return C4:GetDriverFileName() end)
		if okf and type(file) == "string" and file ~= names and file:match("^[%w%._%-]+$") then
			names = names .. "," .. file
		end
		local ok, devs = pcall(C4.GetDevices, C4, { C4iNames = names })
		local okm, me = pcall(out.my_id)
		me = okm and tonumber(me) or nil
		if not ok or type(devs) ~= "table" or me == nil then
			return nil
		end
		local list, mine = {}, false
		for id in pairs(devs) do
			local n = tonumber(id)
			if n == me then
				mine = true
			elseif n then
				list[#list + 1] = n
			end
		end
		if not mine then
			return nil -- an enumeration without this device is no answer (AWOL AF3)
		end
		table.sort(list)
		return list
	end
	return out
end

function address.new(ctx)
	local a = setmetatable({}, A)
	a.ctx = default_ctx(ctx)
	a.store = a.ctx.store
	a.identity = a.ctx.identity or identity_mod
	a.log = a.ctx.log
	a.addr = ""            -- the TV Address property, trimmed
	a.host_ok = nil        -- a.addr when a request may use it
	a.gen = 0              -- bumped at every change of the address
	a.bound = nil          -- what the address answered at its last check
	a.vok = false
	a.vport = nil          -- the port the verified answer came from
	a.rec = nil            -- the address record, loaded at start
	a.offer_list = {}
	a.sibs = {}            -- [device id] = { serial, address }
	a.step = 1             -- the ladder's next search
	a.search_kind = nil    -- "all" | "paired" | nil
	a.searching = false
	a.search_id = 0        -- moved on by every search and every address change
	a.timers = {}          -- name -> handle
	a.laters = {}          -- handle -> true
	a.check_waiters = nil  -- the identity check in flight: its callbacks
	a.held_searched = false
	a.said = nil
	a.why = nil
	a.rows = {}            -- property -> the text last written
	a.started = false
	a.stopped = false
	return a
end

-- Plumbing --------------------------------------------------------------------------

function A:_disc()
	if not self.disc then
		local d = self.ctx.discovery
		if type(d) == "function" then
			d = d()
		end
		if d == nil then
			d = require("vz.discovery").new({ log = self.log, now_ms = self.ctx.now_ms, timer = self.ctx.timer })
		end
		self.disc = d
	end
	return self.disc
end

function A:_ladder(step)
	local f = self.ctx.ladder_ms or require("vz.discovery").ladder_ms
	return f(step)
end

function A:_arm(name, ms, fn)
	cancel(self.timers[name])
	local handle
	handle = self.ctx.timer(ms, function()
		if self.timers[name] == handle then
			self.timers[name] = nil
		end
		if self.stopped then
			return
		end
		fn()
	end)
	self.timers[name] = handle
end

function A:_disarm(name)
	cancel(self.timers[name])
	self.timers[name] = nil
end

-- fn() from a timer, never on the caller's stack.
function A:_later(fn)
	local handle
	handle = self.ctx.timer(address.KICK_MS, function()
		self.laters[handle] = nil
		if not self.stopped then
			fn()
		end
	end)
	if handle then
		self.laters[handle] = true
	end
end

function A:_now_s()
	local ok, ms = pcall(self.ctx.now_ms)
	ms = ok and tonumber(ms) or nil
	return ms and math.floor(ms / 1000) or nil
end

function A:_switch()
	local v = trim(self.ctx.property(address.PROP_SWITCH)):lower()
	return v ~= "off"
end

function A:_say(text, force)
	if not force and text == self.said then
		self.log.debug("address: %s", text)
		return
	end
	self.said = text
	self.log.info("address: %s", text)
	pcall(self.ctx.last_action, text)
end

function A:_row(name, text)
	if self.rows[name] == text then
		return
	end
	self.rows[name] = text
	pcall(self.ctx.update_property, name, text)
end

function A:_rows()
	local stored = self.store:identity()
	self:_row(address.PROP_IDENTITY, address.identity_text(stored))
	self:_row(address.PROP_MACS, address.macs_text(stored))
	local found = self.rec.found_by
	if not found then
		found = self.addr == "" and address.UNKNOWN or "typed"
	end
	self:_row(address.PROP_FOUND_BY, found)
end

function A:_persist()
	local ok, why = self.store:set_address(self.rec)
	if ok == nil then
		self.log.warn("address: the address record could not be stored (%s)", tostring(why))
	end
end

function A:_changed()
	if self.ctx.on_change then
		local ok, err = pcall(self.ctx.on_change, self:info())
		if not ok then
			self.log.error("address: on_change failed: %s", tostring(err))
		end
	end
end

function A:_notify_address(new, old, how)
	if self.ctx.on_address_changed and new ~= old then
		local ok, err = pcall(self.ctx.on_address_changed, new, old, how)
		if not ok then
			self.log.error("address: on_address_changed failed: %s", tostring(err))
		end
	end
end

-- Other devices of this driver ------------------------------------------------------

function A:_sibling_ids()
	local ok, ids = pcall(self.ctx.siblings)
	if not ok or type(ids) ~= "table" then
		return nil
	end
	return ids
end

-- claimed { [serial] = id } (nil while any sibling has not told), held { [ip] = id }.
function A:_claims()
	local ids = self:_sibling_ids()
	if not ids then
		return nil, nil
	end
	local claimed, held, complete = {}, {}, true
	for _, id in ipairs(ids) do
		local s = self.sibs[tonumber(id)]
		if s then
			if s.serial then
				claimed[s.serial] = id
			end
			if s.address then
				held[s.address] = id
			end
		else
			complete = false
		end
	end
	if not complete then
		return nil, held
	end
	return claimed, held
end

function A:_claim_params(ask)
	local ok, me = pcall(self.ctx.my_id)
	if not ok or me == nil then
		return nil
	end
	local stored = self.store:identity()
	return { FROM = tostring(me), SERIAL = stored and stored.serial or "", ADDRESS = self.addr or "",
		ASK = ask and "1" or "0" }
end

function A:_announce(ask, only)
	local ids = only and { only } or self:_sibling_ids()
	if not ids or #ids == 0 then
		return
	end
	local params = self:_claim_params(ask)
	if not params then
		return
	end
	for _, id in ipairs(ids) do
		local ok, err = pcall(self.ctx.send, id, address.SIBLING_COMMAND, params)
		if not ok then
			self.log.warn("address: the claim could not be sent to device %s: %s", tostring(id), tostring(err))
		end
	end
end

function A:sibling(params)
	if type(params) ~= "table" then
		return false
	end
	local from = tonumber(params.FROM)
	if not from then
		return false
	end
	self.sibs[from] = {
		serial = self.identity.normalise_serial(params.SERIAL),
		address = address.valid_host(trim(params.ADDRESS)),
	}
	self.log.debug("address: device %d holds serial %s at %s", from,
		self.identity.tail(params.SERIAL), tostring(self.sibs[from].address or "no address"))
	if tostring(params.ASK) == "1" and self.started and not self.stopped then
		self:_announce(false, from)
	end
	return true
end

-- The decision ------------------------------------------------------------------------

function A:_state(extra)
	local claimed, held = self:_claims()
	return {
		switch = self:_switch(),
		address = self.addr ~= "" and self.addr or nil,
		ever = self.rec.ever,
		pending = self.rec.pending,
		stored = self.store:identity(),
		bound = self.bound,
		follows = self.rec.follows,
		now_s = self:_now_s(),
		claimed = claimed,
		held = held,
		unresolved = extra and extra.unresolved or nil,
	}
end

function A:_reset_binding()
	self.bound, self.vok, self.vport, self.held_searched = nil, false, nil, false
	self:_disarm("recheck")
	self:_disarm("search")
	self:_disarm("kick")
	self.search_kind, self.step, self.searching = nil, 1, false
	self.search_id = (self.search_id or 0) + 1
	local waiters = self.check_waiters
	self.check_waiters = nil
	for _, w in ipairs(waiters or {}) do
		self:_later(function() w(nil, "the TV Address changed", "changed") end)
	end
end

-- The driver's own write of the property (adopt, follow, Use This Address).
function A:_write(ip)
	self.gen = self.gen + 1
	self:_reset_binding()
	local ok, err = pcall(self.ctx.update_property, address.PROP_ADDRESS, ip)
	if not ok then
		self.log.error("address: TV Address could not be written: %s", tostring(err))
	end
	self.addr, self.host_ok = ip, address.valid_host(ip)
	self.rec.known, self.rec.written, self.rec.ever, self.rec.pending = ip, ip, true, nil
end

function A:_reverify()
	local stored = self.store:identity()
	local b = self.bound
	local ok = self.host_ok ~= nil and self.rec.pending == nil and type(b) == "table" and b.status == "answered"
		and stored ~= nil and (self.identity.same(stored, b.identity)) == true
	local port = nil
	if ok then
		port = self.identity.valid_port(b.identity.port) or stored.port or self.identity.API_PORT
	end
	if ok ~= self.vok or port ~= self.vport then
		self.vok, self.vport = ok, port
		if ok then
			self.held_searched = false
			self.log.info("address: %s:%d answers as the TV (serial %s): verified", self.host_ok, port,
				self.identity.tail(stored.serial))
		else
			self.log.info("address: %s is not verified (%s)", tostring(self.addr), tostring(self.why))
		end
	end
end

local OFFER_TEXT = {
	several = "Found %d VIZIO TVs: run Find TV, then Use This Address",
	all_claimed = "Every VIZIO TV found is held by another device of this driver",
	address_held = "The TV found is at an address another device of this driver uses",
	claims_unknown = "Found a VIZIO TV; other devices of this driver have not said which they hold: Use This Address",
	unresolved = "Some answers could not be checked: run Find TV again, or Use This Address",
	stored_tv_absent = "The TV this device holds was not found; other VIZIO TVs were: Use This Address to switch",
	hostname = "The TV answers at %s, but TV Address is a host name: type the new address",
	switched_off = "The TV answers at %s; Find And Follow Address is Off: Use This Address to take it",
	capped = "The TV's address keeps changing: reserve it in the router (Use This Address takes it now)",
	diid_mismatch = "A TV with this serial but another DIID answers at %s (a reset?): Use This Address to take it",
}

function A:_offer(d)
	local first = d.offers and d.offers[1] or nil
	local fmt = OFFER_TEXT[d.why] or "VIZIO TVs found: Use This Address"
	local text
	if d.why == "several" then
		text = string.format(fmt, d.offers and #d.offers or 0)
	elseif fmt:find("%s", 1, true) then
		text = string.format(fmt, first and first.ip or "another address")
	else
		text = fmt
	end
	self:_say(text)
end

function A:_adopt(d)
	local t, old = d.target, self.addr
	self:_write(t.ip)
	self.rec.found_by = how_text(t)
	self.store:set_identity(merged(self.store:identity(), t))
	self.bound = { status = "answered", identity = t }
	self:_persist()
	local text = string.format("Found %s at %s:%d", self.identity.label(t), t.ip, t.port or self.identity.API_PORT)
	if d.diid_changed then
		text = text .. "; its DIID changed (a reset?): pair it again (Pair TV)"
	elseif not self.store:paired() then
		text = text .. "; pair it to control it (Pair TV)"
	end
	self:_say(text, true)
	self:_announce(false)
	self:_notify_address(t.ip, old, "adopted")
end

function A:_follow(d)
	local t, old = d.target, self.addr
	self.rec.follows = self.identity.note_follow(self.rec.follows, self:_now_s())
	self:_write(t.ip)
	self.rec.found_by = "followed from " .. tostring(d.from or old)
	self.store:set_identity(merged(self.store:identity(), t))
	self.bound = { status = "answered", identity = t }
	self:_persist()
	self:_say(string.format("Same TV (serial %s) now at %s; was %s", self.identity.tail(t.serial), t.ip, old), true)
	self:_announce(false)
	self:_notify_address(t.ip, old, "followed")
end

function A:_port(d)
	local t = d.target
	self.store:set_identity(merged(self.store:identity(), t))
	self.bound = { status = "answered", identity = t }
	self:_say(string.format("The TV's API port is now %d (after a firmware update?)", t.port), true)
end

function A:_confirm(d)
	local t = d.target
	self.rec.pending = nil
	self.store:set_identity(merged(self.store:identity(), t))
	self.bound = { status = "answered", identity = t }
	self:_persist()
	self:_say(string.format("The TV (serial %s) answers at the typed address %s", self.identity.tail(t.serial),
		self.addr), true)
end

function A:_learn(d)
	local t = d.target
	self.rec.pending = nil
	self.store:set_identity(merged(nil, t))
	self.bound = { status = "answered", identity = t }
	self:_persist()
	local text = string.format("%s answers as %s", self.addr, self.identity.label(t))
	if d.claimed_by then
		text = text .. string.format("; device %s holds the same TV", tostring(d.claimed_by))
	end
	if not self.store:paired() then
		text = text .. "; pair it to control it (Pair TV)"
	end
	self:_say(text, true)
	self:_announce(false)
end

function A:_hold(d)
	local b = self.bound
	local what = (type(b) == "table" and b.status == "answered") and ("as " .. self.identity.label(b.identity))
		or "but not as a VIZIO TV"
	self:_say(string.format("%s answers %s: nothing is sent there", self.addr, what))
	if d.offers and #d.offers > 0 then
		self.offer_list = d.offers
	end
	-- One search for the stored TV per held episode (ET A7), never while a
	-- typed address is pending (ET A13).
	if not self.held_searched and not self.rec.pending and self:_switch() and is_ipv4(self.addr)
		and self.store:identity() then
		self.held_searched = true
		self:_search_paired(nil)
	end
end

local ACTIONS = {
	adopt = A._adopt, follow = A._follow, port = A._port, confirm = A._confirm, learn = A._learn,
	hold = A._hold, offer = A._offer,
}

function A:_apply(d)
	self.why = d.why
	local fn = ACTIONS[d.action]
	if fn then
		fn(self, d)
	elseif d.why == "nothing_found" and not self.rec.ever and self.addr == "" then
		self:_say("No VIZIO TV answers yet: switch the TV on once (or set its Power Mode to Quick Start)")
	end
	self:_reverify()
	self:_rows()
	self:_plan()
	self:_changed()
end

-- Checks and searches -------------------------------------------------------------------

-- The identity check of the address; cb(item | nil, why, kind) after the
-- decision. One check in flight per generation: later callers join it.
function A:_check(cb)
	if not self.host_ok then
		if cb then
			self:_later(function() cb(nil, "no address to check", "unreachable") end)
		end
		return
	end
	if self.check_waiters then
		self.check_waiters[#self.check_waiters + 1] = cb
		return
	end
	self.check_waiters = { cb }
	self:_disarm("recheck")
	local gen = self.gen
	local stored = self.store:identity()
	self:_disc():check(self.host_ok, stored and stored.port or nil, function(item, why, kind)
		if self.stopped or gen ~= self.gen then
			return
		end
		local waiters = self.check_waiters or {}
		self.check_waiters = nil
		self:_checked(item, why, kind)
		for _, w in ipairs(waiters) do
			local ok, err = pcall(w, item, why, kind)
			if not ok then
				self.log.error("address: a check's caller failed: %s", tostring(err))
			end
		end
	end)
end

function A:_checked(item, why, kind)
	if item then
		self.bound = { status = "answered", identity = item }
	elseif kind == "not_tv" then
		self.bound = { status = "not_tv", why = why }
	else
		self.bound = { status = "silent", why = why }
	end
	if not item then
		self.log.info("address: no TV identity at %s: %s", tostring(self.addr), tostring(why))
	end
	self:_apply(self.identity.decide(self:_state(), {}))
end

function A:_search_kind()
	if not self.started or not self:_switch() then
		return nil
	end
	if self.addr == "" then
		return (not self.rec.ever) and "all" or nil
	end
	if not self.host_ok or self.rec.pending or not is_ipv4(self.addr) or self.vok then
		return nil
	end
	if not self.store:identity() then
		return nil
	end
	local b = self.bound
	if type(b) == "table" and b.status == "silent" then
		return "paired"
	end
	return nil
end

-- The timers that run by themselves: the re-check and the ladder.
function A:_plan()
	if self.stopped or not self.started then
		return
	end
	if self.host_ok and not self.vok then
		if not self.timers.recheck and not self.check_waiters then
			self:_arm("recheck", address.RECHECK_MS, function() self:_check(nil) end)
		end
	else
		self:_disarm("recheck")
	end
	local kind = self:_search_kind()
	if kind ~= self.search_kind then
		self:_disarm("search")
		self.search_kind, self.step = kind, 1
		if kind then
			self:_arm("search", kind == "all" and self:_ladder(1) or address.KICK_MS, function() self:_search() end)
		end
	elseif kind and not self.timers.search and not self.searching then
		self:_arm("search", self:_ladder(self.step), function() self:_search() end)
	end
end

function A:_search()
	local kind = self.search_kind
	if not kind or self.searching then
		return
	end
	-- A search an address change overtook ends without touching the ladder
	-- of the new address (_reset_binding moves search_id on).
	self.search_id = (self.search_id or 0) + 1
	local id = self.search_id
	local function after()
		if self.search_id ~= id then
			return
		end
		self.searching = false
		self.step = self.step + 1
		self:_plan()
	end
	if kind == "paired" and self.ctx.quiet then
		local ok, quiet = pcall(self.ctx.quiet)
		if ok and quiet then
			self.log.debug("address: silence is expected (quiet): no search this step")
			return after()
		end
	end
	self.searching = true
	if kind == "all" then
		self:_search_all(after)
	else
		self:_search_paired(after)
	end
end

function A:_found(list, detail)
	local d = self.identity.decide(self:_state({ unresolved = type(detail) == "table" and detail.unresolved or nil }),
		list)
	if d.offers and (#d.offers > 0 or d.action == "offer") then
		self.offer_list = d.offers
	end
	self:_apply(d)
	return d
end

function A:_search_all(after)
	local gen = self.gen
	self:_disc():find_all(function(list, detail)
		if self.stopped then
			return
		end
		if gen == self.gen then
			self:_found(list or {}, detail)
		end
		if after then
			after()
		end
	end, self.store:identity())
end

function A:_search_paired(after)
	local stored = self.store:identity()
	if not stored or not self.host_ok then
		if after then
			self:_later(after)
		end
		return
	end
	local gen = self.gen
	self:_disc():find_paired(stored, self.host_ok, function(item)
		if self.stopped then
			return
		end
		if gen == self.gen then
			self:_found(item and { item } or {}, nil)
		end
		if after then
			after()
		end
	end)
end

-- Lifecycle -----------------------------------------------------------------------------

function A:start(dit)
	if self.started or self.stopped then
		return
	end
	self.started = true
	self.rec = self.store:address()
	local value = trim(self.ctx.property(address.PROP_ADDRESS))
	local known = self.rec.known
	self.addr, self.host_ok = value, address.valid_host(value)
	self:_announce(true)
	if (known == nil and value ~= "") or (known ~= nil and value ~= known) then
		-- Changed while this driver was not running: the dealer's (typed wins).
		self.log.info("address: TV Address is %q, was %q when the driver last ran (%s): the dealer's", value,
			tostring(known), tostring(dit))
		return self:_dealer_edit(value, known)
	end
	self.rec.known = value
	self:_persist()
	self:_rows()
	if self.host_ok then
		self:_check(nil)
	elseif value ~= "" then
		self:_say(string.format("TV Address %q is not an address or host name: nothing is sent", value), true)
	end
	self:_plan()
	self:_changed()
end

function A:_dealer_edit(value, old)
	self.gen = self.gen + 1
	self:_reset_binding()
	self.addr, self.host_ok = value, address.valid_host(value)
	self.rec.known, self.rec.written = value, nil
	if value == "" then
		if old ~= nil and old ~= "" then
			self.rec.ever = true
		end
		self.rec.pending = nil
		self.rec.found_by = self.rec.ever and "cleared: run Find TV" or nil
		self:_say("TV Address cleared: nothing is sent and nothing searches until an address is typed or Use This "
			.. "Address is clicked", true)
	else
		self.rec.ever, self.rec.pending, self.rec.found_by = true, value, "typed"
		if self.host_ok then
			self:_say("TV Address set to " .. value .. ": checking that the TV answers there", true)
		else
			self:_say(string.format("TV Address %q is not an address or host name: nothing is sent", value), true)
		end
	end
	self:_persist()
	self:_rows()
	self:_announce(false)
	self:_notify_address(value, old or "", "typed")
	if self.host_ok then
		self:_check(nil)
	end
	self:_plan()
	self:_changed()
end

function A:property_changed(name, value)
	local key = trim(name):gsub("_", " ")
	if key == address.PROP_ADDRESS then
		if not self.started or self.stopped then
			return true -- start() compares the property with the record
		end
		value = trim(value ~= nil and value or self.ctx.property(address.PROP_ADDRESS))
		if self.rec.written ~= nil and value == self.rec.written and value == self.addr then
			self.log.debug("address: TV Address %s is the driver's own write, not the dealer's", value)
			return true
		end
		self:_dealer_edit(value, self.addr)
		return true
	elseif key == address.PROP_SWITCH then
		if self.started and not self.stopped then
			local on = self:_switch()
			self:_say(on and "Find And Follow Address On: the driver finds and follows the TV"
				or "Find And Follow Address Off: no search, adoption or follow; TV Address is used as it is", true)
			if not on then
				self:_disarm("search")
				self.search_kind, self.searching = nil, false
				self.search_id = (self.search_id or 0) + 1
			end
			self:_plan()
			self:_changed()
		end
		return true
	end
	return false
end

function A:stop()
	if self.stopped then
		return
	end
	self.stopped = true
	for _, h in pairs(self.timers) do
		cancel(h)
	end
	self.timers = {}
	for h in pairs(self.laters) do
		cancel(h)
	end
	self.laters = {}
	self.check_waiters = nil
	if self.disc then
		pcall(self.disc.stop, self.disc)
	end
end

-- Director's network callbacks for the mDNS binding --------------------------------------

function A:received(binding, port, data, from)
	if self.stopped then
		return false
	end
	local ok, handled = pcall(function() return self:_disc():received(binding, port, data, from) end)
	return ok and handled == true
end

function A:status_changed(binding, port, status)
	if self.stopped then
		return false
	end
	local ok, handled = pcall(function() return self:_disc():status_changed(binding, port, status) end)
	return ok and handled == true
end

-- What the other modules ask ----------------------------------------------------------------

function A:current()
	-- Before start() has read TV Address and the store, nothing is known yet:
	-- "starting", not "no address", so Status says Connecting rather than
	-- "No TV found" for that instant (#17).
	if not self.started then
		return nil, "starting"
	end
	if not self.host_ok then
		return nil, self.addr == "" and "no address" or "not an address"
	end
	if self.vok then
		return self.host_ok, self.vport
	end
	if self.store:paired() then
		return nil, "not verified"
	end
	local stored = self.store:identity()
	local b = self.bound
	if type(b) == "table" then
		if b.status == "not_tv" then
			return nil, "not a TV"
		end
		if b.status == "answered" then
			if stored and not self.identity.same(stored, b.identity) then
				return nil, "another TV"
			end
			return self.host_ok, self.identity.valid_port(b.identity.port) or self.identity.API_PORT
		end
	end
	return self.host_ok, (stored and stored.port) or self.identity.API_PORT
end

function A:host()
	return (self:current())
end

function A:port()
	local _, port = self:current()
	return port
end

function A:verified()
	return self.vok
end

function A:generation()
	return self.gen
end

function A:reachability(up)
	if up ~= false or not self.started or self.stopped or not self.vok then
		return
	end
	self.vok, self.vport, self.bound = false, nil, nil
	self.log.info("address: the TV stopped answering at %s; nothing keyed until its identity answers again", self.addr)
	self:_changed()
	self:_arm("kick", address.KICK_MS, function() self:_check(nil) end)
end

function A:recheck(done)
	done = done or nop
	if not self.host_ok or self.stopped then
		return self:_later(function() done(false) end)
	end
	self.vok, self.vport = false, nil
	self:_changed()
	self:_check(function(item)
		local stored = self.store:identity()
		done(item ~= nil and stored ~= nil and (self.identity.same(stored, item)) == true)
	end)
end

function A:verify_now()
	if not self.started or self.stopped or not self.host_ok then
		return false
	end
	self:_check(nil)
	return true
end

function A:search_now(reason)
	if not self.started or self.stopped or not self:_switch() then
		return false
	end
	self.log.info("address: search asked (%s)", tostring(reason or "a click"))
	if self.addr == "" then
		if self.rec.ever then
			return false
		end
		self:_search_all(nil)
		return true
	end
	if not self.vok and is_ipv4(self.addr) and not self.rec.pending and self.store:identity() then
		self:_search_paired(nil)
		return true
	end
	return false
end

function A:pair_target(done)
	if self.stopped then
		return
	end
	if not self.host_ok then
		local why = self.addr == "" and "No TV address: run Find TV (or type TV Address), then Pair TV"
			or "TV Address is not an address: correct it, then Pair TV"
		return self:_later(function() done(nil, nil, nil, why) end)
	end
	local ip = self.host_ok
	self:_check(function(item, _, kind)
		if kind == "changed" then
			return done(nil, nil, nil, "TV Address changed: Pair TV again")
		end
		if not item then
			if kind == "not_tv" then
				return done(nil, nil, nil, ip .. " answers, but not as a VIZIO TV: check TV Address")
			end
			return done(nil, nil, nil, "No answer from the TV at " .. ip
				.. ": switch it on (in Eco mode it is off the network), then Pair TV")
		end
		local stored = self.store:identity()
		if stored and not (self.identity.same(stored, item)) then
			return done(nil, nil, nil, string.format("%s answers as %s, not the TV this device holds (serial %s): "
				.. "Use This Address %s to switch to it, then Pair TV", ip, self.identity.label(item),
				self.identity.tail(stored.serial), ip))
		end
		if self.rec.pending then
			return done(nil, nil, nil, "The typed address is still being checked: Pair TV again in a moment")
		end
		done(ip, self.identity.valid_port(item.port) or self.identity.API_PORT, item)
	end)
end

-- Clicks ----------------------------------------------------------------------------------------

function A:offers()
	local out = {}
	for _, o in ipairs(self.offer_list or {}) do
		local label = self.identity.label(o)
		local text = string.format("%s at %s:%d", label, tostring(o.ip), o.port or self.identity.API_PORT)
		local current = self.host_ok ~= nil and o.ip == self.host_ok
		if current then
			text = text .. " (this device's)"
		elseif o.claimed_by then
			text = text .. string.format(" (held by device %s)", tostring(o.claimed_by))
		elseif o.held_by then
			text = text .. string.format(" (its address is device %s's)", tostring(o.held_by))
		end
		out[#out + 1] = { ip = o.ip, port = o.port, label = label, text = text, how = o.how,
			claimed_by = o.claimed_by, held_by = o.held_by, current = current }
	end
	return out
end

-- Copies of `list`'s TVs (those with a serial) with the claims of the
-- other devices marked, as identity.decide marks its offers.
function A:_marked(list)
	local claimed, held = self:_claims()
	local out = {}
	for _, item in ipairs(list or {}) do
		if type(item) == "table" and self.identity.normalise_serial(item.serial) and item.unresolved ~= true then
			local c = {}
			for k, v in pairs(item) do
				c[k] = v
			end
			c.claimed_by = claimed and claimed[self.identity.normalise_serial(item.serial)] or nil
			c.held_by = held and type(item.ip) == "string" and held[item.ip] or nil
			out[#out + 1] = c
		end
	end
	return out
end

local function merge_lists(a, b)
	local out, seen = {}, {}
	for _, list in ipairs({ a or {}, b or {} }) do
		for _, item in ipairs(list) do
			local key = item.serial or item.ip
			if key and not seen[key] then
				seen[key] = true
				out[#out + 1] = item
			end
		end
	end
	return out
end

function A:_find_text(sweep_detail)
	local offers = self:offers()
	if #offers == 0 then
		local tail = type(sweep_detail) == "table" and sweep_detail.text or nil
		return "Find TV: no VIZIO TV found" .. (tail and ("; " .. tail) or "")
	end
	local parts = {}
	for _, o in ipairs(offers) do
		parts[#parts + 1] = o.text
	end
	return string.format("Find TV: %s; Use This Address to pick one", table.concat(parts, "; "))
end

function A:find(done)
	if self.stopped then
		return false
	end
	local stored = self.store:identity()
	self:_say("Find TV: searching", true)
	local disc = self:_disc()
	local function finish(list, detail, sweep_detail)
		local d = self.identity.decide(self:_state({ unresolved = type(detail) == "table" and detail.unresolved or nil }),
			list)
		-- Find TV lists every TV it found, whatever the decision offers.
		self.offer_list = self:_marked(list)
		self:_apply(d)
		local text = self:_find_text(sweep_detail)
		self:_say(text, true)
		if done then
			done(self:offers(), text)
		end
	end
	disc:find_all(function(list, detail)
		if self.stopped then
			return
		end
		list = list or {}
		local has_stored = false
		for _, item in ipairs(list) do
			has_stored = has_stored or (stored ~= nil and item.serial == stored.serial)
		end
		if #list > 0 and (stored == nil or has_stored) then
			return finish(list, detail, nil)
		end
		disc:find_subnet(function(list2, detail2)
			if self.stopped then
				return
			end
			finish(merge_lists(list, list2), detail, detail2)
		end, is_ipv4(self.host_ok) and self.host_ok or nil)
	end, stored)
	return true
end

function A:use(ip, done)
	done = done or nop
	if self.stopped then
		return false
	end
	ip = trim(ip)
	if ip == "" and #self.offer_list == 1 then
		ip = tostring(self.offer_list[1].ip)
	end
	local host = address.valid_host(ip)
	if not host then
		local text = ip == "" and "Use This Address: run Find TV first, or give an address"
			or string.format("Use This Address: %q is not an address", ip)
		self:_say(text, true)
		self:_later(function() done(false, text) end)
		return false
	end
	local offer
	for _, o in ipairs(self.offer_list) do
		if o.ip == host then
			offer = o
		end
	end
	if offer and offer.claimed_by then
		local text = string.format("Use This Address: that TV is held by device %s; change that device first",
			tostring(offer.claimed_by))
		self:_say(text, true)
		self:_later(function() done(false, text) end)
		return false
	end
	local stored = self.store:identity()
	local ports = offer and self.identity.ports(offer.port, stored and stored.port) or (stored and stored.port)
	local gen = self.gen
	self:_disc():check(host, ports, function(item, why, kind)
		if self.stopped then
			return
		end
		if gen ~= self.gen then
			-- The dealer typed an address meanwhile: the typed one wins (ET A13).
			return done(false, "TV Address changed meanwhile: run Use This Address again")
		end
		local old = self.addr
		local text
		if item then
			local other = stored ~= nil and not (self.identity.same(stored, item))
			self:_write(host)
			if offer then
				for _, f in ipairs({ "mac_eth", "mac_wifi", "model", "cast_name" }) do
					item[f] = item[f] or offer[f]
				end
			end
			self.store:set_identity(other and merged(nil, item) or merged(stored, item))
			self.rec.found_by = offer and ("chosen in Find TV (" .. how_text(offer) .. ")") or "typed (Use This Address)"
			self.bound = { status = "answered", identity = item }
			text = string.format("Using %s at %s:%d", self.identity.label(item), host,
				self.identity.valid_port(item.port) or self.identity.API_PORT)
			if not self.store:paired() then
				text = text .. "; pair it to control it (Pair TV)"
			end
		elseif kind == "not_tv" then
			text = string.format("Use This Address: %s answers, but not as a VIZIO TV (%s); nothing changed", host,
				tostring(why))
			self:_say(text, true)
			return done(false, text)
		else
			self:_write(host)
			self.rec.pending = stored and host or nil
			self.rec.found_by = "typed (Use This Address)"
			self.bound = { status = "silent", why = why }
			text = string.format("No answer at %s yet: it is TV Address now, checked again every minute", host)
		end
		self:_persist()
		self:_say(text, true)
		self:_announce(false)
		self:_notify_address(host, old, "chosen")
		self.why = "chosen"
		self:_reverify()
		self:_rows()
		self:_plan()
		self:_changed()
		done(true, text)
	end)
	return true
end

-- Reads ---------------------------------------------------------------------------------------------

function A:_status_text()
	if self.addr == "" then
		if self.rec and self.rec.ever then
			return "No address: run Find TV"
		end
		if not self:_switch() then
			return "No address: type it or run Find TV"
		end
		return "Looking for the TV"
	end
	if not self.host_ok then
		return "TV Address is not an address"
	end
	if self.vok then
		return "TV at " .. self.addr
	end
	local b = self.bound
	if type(b) ~= "table" then
		return "Checking the TV at " .. self.addr
	end
	if b.status == "silent" then
		return "No answer at " .. self.addr
	end
	if b.status == "not_tv" then
		return self.addr .. " is not a VIZIO TV"
	end
	if self.rec.pending then
		return "Checking the typed " .. self.addr
	end
	return self.addr .. " is another TV: nothing sent"
end

function A:info()
	local stored = self.store:identity()
	local rec = self.rec or {}
	return {
		address = self.addr,
		host = self.host_ok,
		port = self.vport or (stored and stored.port) or nil,
		verified = self.vok,
		pending = rec.pending,
		ever = rec.ever == true,
		stopped = self.addr == "" and rec.ever == true,
		switch = self:_switch(),
		found_by = rec.found_by,
		searching = self.searching or self.check_waiters ~= nil,
		bound = type(self.bound) == "table" and self.bound.status or nil,
		why = self.why,
		offers = #(self.offer_list or {}),
		text = self:_status_text(),
	}
end

-- The last identity answer at the address (model, cast name, firmware, API
-- version), when it answered as the stored TV or no TV is stored.
function A:item()
	local b = self.bound
	if type(b) ~= "table" or b.status ~= "answered" then
		return nil
	end
	local stored = self.store:identity()
	if stored and not (self.identity.same(stored, b.identity)) then
		return nil
	end
	local out = {}
	for k, v in pairs(b.identity) do
		out[k] = v
	end
	return out
end

function A:macs()
	local stored = self.store:identity()
	if not stored then
		return {}
	end
	return { mac_eth = stored.mac_eth, mac_wifi = stored.mac_wifi }
end

-- Log-safe lines for Diagnostics: no MAC, the serial's last four only.
function A:diagnostics()
	local i = self:info()
	local stored = self.store:identity()
	local claimed = self:_claims()
	local recent = self.identity.follows_recent(self.rec and self.rec.follows, self:_now_s())
	return {
		string.format("address: %s (%s); found by %s", i.address ~= "" and i.address or "empty", i.text,
			tostring(i.found_by or "nothing yet")),
		string.format("address: verified %s, pending %s, cleared before %s, Find And Follow %s",
			tostring(i.verified), tostring(i.pending or "no"), tostring(i.ever), i.switch and "On" or "Off"),
		string.format("address: TV %s, port %s, %d follow(s) in the last day, %d offer(s)",
			address.identity_text(stored), tostring(i.port or "unknown"), #recent, i.offers),
		string.format("address: other devices of this driver: %s",
			claimed and "known" or "not all known"),
	}
end

return address
