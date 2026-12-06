-- The TV's identity and the address decisions (#2, docs/smartcast-client-design.md
-- §2.3; docs/edge-cases-tv.md §1, cited ET; docs/edge-cases-control4.md §3,
-- cited EC): what makes a TV the TV a device holds, the unauthenticated
-- check that reads it, the caps on automatic follows, and identity.decide,
-- the pure function that turns what the driver knows and what a search
-- found into one decision under ET §1's automatic, offered and forbidden
-- rules. The driver owns the binding, the store and the texts; this module
-- writes nothing and keeps no state.
--
-- Identity is the pair (SERIAL_NUMBER, DIID) from GET /state/device/deviceinfo
-- without a key (ET §1, F5; research §9.1: both answer in standby). The
-- model, cast name, firmware, MACs, address and port are shown, never keyed
-- on (ET A12). The serial and the DIID name one set for good, so they never
-- reach a log whole (research §9.1): logs carry identity.tail(...) only.
--
-- The record (identity.record, what the driver persists):
--   { serial, diid, model, port, mac_eth, mac_wifi, cast_name }
-- serial and diid as normalised below; port the API port the TV answered
-- on; mac_eth and mac_wifi from the mDNS TXT eth= and wifi= (twelve hex
-- digits there, "00:00:5E:00:53:B1" here, the shape C4:GetDeviceMAC answers,
-- API 32_serial_network_device/_7-GetDeviceMAC.md); cast_name for display.
-- An item (a TV a check or a search saw) is a record plus ip, firmware,
-- api_version and how ("mdns" | "sweep" | "address").
--
-- Functions:
--   identity.clean(text, max)        a peer's text fit for a row or a log line,
--                                    or nil
--   identity.normalise_serial(v), identity.normalise_diid(v),
--   identity.normalise_mac(v), identity.valid_port(v)    nil when not one
--   identity.record(t)               the record's seven fields of `t`, normalised,
--                                    or nil without a serial
--   identity.same(a, b)              true, "same" | false, "no_identity" |
--                                    "other_serial" | "other_diid"
--   identity.ports(announced, stored)  the ports to try, in order (below)
--   identity.tail(text)              "…" and the last four characters, for logs
--   identity.label(item)             "Room A TV (E65-E1, serial …000A)"
--   identity.http_identify(ctx)      the default identity check:
--                                    function(ip, port, done) -> transfer
--   identity.follows_recent(follows, now_s), identity.follow_allowed(follows,
--   now_s), identity.note_follow(follows, now_s)    the follow caps
--   identity.decide(state, candidates)   the decision (below)
--
-- The ports (contract §2.3; research §1.1; ET A11): the port the TV
-- announces (its SRV record, or TXT hsp), then the stored port, then
-- API_PORT (7345), each once. LEGACY_PORT (9000) is never first: on the E65
-- it is the Google Cast stack, which ends the handshake (research §1.1,
-- LIVE). It is tried last, and only when the TV announced it, when the
-- stored port is 9000 (a pre-2018 set that a firmware update may move to
-- 7345, F4), or when TRY_LEGACY_PORT is set (false until V2 shows a set of
-- this family that needs it unannounced). No other port is ever tried.
--
-- The identity check (identity.http_identify): one C4:url GET of
-- proto.device_info()'s path at https://ip:port, no AUTH header ever (the
-- token goes only to an address that has just passed this check, ET §1),
-- peer and host verification off (contract §1.7: the TV's certificate is
-- signed by a private VIZIO CA it never sends and names no address; option
-- names from API 35_url/_12-SetOption.md: ssl_verify_peer, ssl_verify_host,
-- fail_on_error, timeout, connect_timeout), the answer classified by
-- proto.classify and read by proto.parse_device_info (vz/proto.lua, the
-- contract's §2.1). done(info, nil) with info = an item; done(nil, why,
-- kind) with kind "unreachable" (no HTTP answer: refused, timed out, TLS)
-- or "not_tv" (an answer, but not a VIZIO deviceinfo with a serial). A body
-- over MAX_BODY bytes is refused before it is decoded. done comes once,
-- from the transfer's OnDone (API 35_url/_8-OnDone.md); a raise inside the
-- check comes back as a failure, never out of the call.
--
-- identity.decide(state, candidates) -> decision
--   state:
--     switch          Find And Follow Address: false is Off (nil reads On)
--     address         the binding's settled address (nil or "" = empty);
--                     address_unknown = true when its read failed (EC §3:
--                     a failed read is not an empty page)
--     ever            the binding has held an address (empty + ever =
--                     stopped by the dealer, ET A14)
--     pending         an address the dealer typed that the stored TV has
--                     not answered at yet (a string, or { address })
--     stored          the record, or nil
--     bound           what the bound address answered, or nil (unchecked):
--                     { status = "answered", identity = item } |
--                     { status = "silent" } (no answer past the driver's
--                     not-answering threshold) | { status = "not_tv" } (an
--                     answer, not a TV's) | { status = "unknown" }
--     follows         the epochs (s) of past automatic follows
--     now_s           now, epoch seconds (the caps; without it every follow
--                     listed counts, the safe side)
--     claimed         { [serial] = device id } of the TVs other devices of
--                     this driver hold; nil = unknown (a failed lookup is
--                     unknown, never "none")
--     held            { [ip] = device id } of addresses other devices of
--                     this driver are bound to (optional)
--     unresolved      the search's unresolved answers (vz/discovery.lua
--                     detail.unresolved: a list, or a count)
--   candidates: items a search checked (vz/discovery.lua's lists); an
--     entry without a serial, or with unresolved = true, counts as
--     unresolved
--   decision: { action, why, target, offers, from, next_follow_s,
--               diid_changed, claimed_by }
--     action  "adopt"   fill the empty binding with target.ip, store
--                       target's record (ET A1)
--             "follow"  move the binding from `from` to target.ip (ET A4,
--                       A5, A6); the driver records it with note_follow
--             "port"    same address, store target.port (ET A11)
--             "confirm" pending ends: the stored TV answers there (ET A13)
--             "learn"   store target's record: a typed address with no
--                       identity yet (EC N1)
--             "hold"    the bound address answers as something else:
--                       nothing keyed goes there (ET A7, A13)
--             "offer"   list `offers` for a click (Find TV, Use This TV,
--                       Use This Address); nothing automatic
--             "none"    nothing to do (`why` says why; offers may be set)
--     why     a key for the driver's texts; the table is in the spec
--             (tests/spec/vz_identity_spec.lua) and in the code below
--     offers  copies of the candidates a click may take, each with
--             claimed_by (device id) and held_by (device id) when another
--             device holds its TV or its address
-- The rules, first match (ET §1; AWOL address-follow-design.md AF2 to AF4):
--   * a failed read of the binding decides nothing;
--   * empty binding: stopped when it ever held an address (the dealer's
--     clear is permanent, ET A14); nothing with the switch Off; with a
--     stored identity only the stored serial is adopted (a lost address,
--     ET §1), anything else is offered (a replaced TV is never adopted, ET
--     A9); without one, adopt when exactly one TV answers that no other
--     device holds, every answer is resolved and the other devices are known
--     (ET A1, A10); several, none free, or unknown claims: offer (ET A2);
--   * bound address, pending: confirm, learn or hold on what the bound
--     address answers; never a follow while pending (ET A13);
--   * bound address answering as a TV with no identity stored: learn (EC N1);
--   * bound address answering as the stored TV: nothing (a working address
--     is never moved), or "port" when it answered on another port;
--   * bound address silent or answering as something else: follow only to
--     where the stored serial AND DIID answer (a "port" when that is the
--     bound address itself); never for a hostname (ET A15), with the switch
--     Off, onto another device's address, or past FOLLOWS_PER_HOUR or
--     FOLLOWS_PER_DAY (ET A18): those are offers. The same serial with
--     another DIID is offered, never followed. Not found: hold when the
--     bound address answers as something else, else nothing (other TVs
--     offered, never adopted).
-- The switch Off stops adoption and following, never the identity checks
-- that guard the token (confirm, learn, hold) nor a port change: the port
-- lives in the store, not on the Network page, so no dealer could make that
-- fix by hand (automation that makes a later manual fix harder is wrong,
-- and so is a fix nobody can make).

local num = require("common.num")
local mdns = require("common.mdns")

local identity = {}

identity.API_PORT = 7345           -- firmware 4.0 and later (research §1.1, LIVE on the E65)
identity.LEGACY_PORT = 9000        -- firmware before 4.0; the Cast stack on the E65 (research §1.1)
identity.TRY_LEGACY_PORT = false   -- 9000 unannounced: V2 decides (ET §10)
identity.CONNECT_TIMEOUT_S = 3     -- the official app connects within 2 s (ET F15)
identity.TIMEOUT_S = 8             -- and reads within 10 s (ET F15); one unkeyed read
identity.MAX_BODY = 65536          -- bytes: a deviceinfo is a few KB; a longer body is not decoded
identity.TEXT_MAX = 64             -- bytes of a peer's text kept (model, cast name, firmware)
identity.ID_MAX = 64               -- bytes of a serial or a DIID
identity.FOLLOWS_PER_HOUR = 3      -- automatic follows (ET §1, AWOL AF11's caps)
identity.FOLLOWS_PER_DAY = 6
identity.HOUR_S = 3600
identity.DAY_S = 86400

identity.FIELDS = { "serial", "diid", "model", "port", "mac_eth", "mac_wifi", "cast_name" }

-- A continuation byte of a UTF-8 character (0x80-0xBF).
local function continuation(b)
	return b ~= nil and b >= 0x80 and b <= 0xBF
end

-- A peer's text, fit for a row or a log line: at most `max` bytes (default
-- TEXT_MAX), cut before a UTF-8 character, control characters removed,
-- blanks around it trimmed; nil for a non-string or what is left empty.
-- Only the first bytes are read, so a megabyte costs no more than a name
-- (the Hue project's peer_text, its security review of 2026-11-13, N-4).
function identity.clean(value, max)
	if type(value) == "number" then
		value = tostring(value)
	end
	if type(value) ~= "string" then
		return nil
	end
	max = math.max(4, math.floor(num.finite(max) or identity.TEXT_MAX))
	local text = value:sub(1, max + 3)
	if #text > max then
		local n = max
		for _ = 1, 3 do
			if not continuation(text:byte(n + 1)) then
				break
			end
			n = n - 1
		end
		text = text:sub(1, n)
	end
	text = text:gsub("%c", ""):match("^%s*(.-)%s*$")
	if text == "" then
		return nil
	end
	return text
end

-- An identifier: printable ASCII without blanks, 1 to ID_MAX bytes, blanks
-- around it trimmed.
local function identifier(v)
	if type(v) ~= "string" or #v > identity.ID_MAX + 64 then
		return nil
	end
	local text = v:match("^%s*(.-)%s*$")
	if text == "" or #text > identity.ID_MAX or not text:match("^[\33-\126]+$") then
		return nil
	end
	return text
end

-- The serial number as the TV writes it (compared exactly).
function identity.normalise_serial(v)
	return identifier(v)
end

-- The DIID in lower case: a UUID on the E65 (research §9.2), compared
-- without regard to case (mDNS and deviceinfo may write it differently).
function identity.normalise_diid(v)
	local text = identifier(v)
	return text and text:lower() or nil
end

-- A MAC as "00:00:5E:00:53:B1": twelve hex digits, bare or separated by
-- ":" or "-" (or dotted in groups of four); nil for anything else and for
-- the all-zero and broadcast addresses, which name no interface.
function identity.normalise_mac(v)
	if type(v) ~= "string" or #v > 32 then
		return nil
	end
	local text = v:match("^%s*(.-)%s*$")
	local hex
	if text:match("^%x%x%x%x%x%x%x%x%x%x%x%x$") then
		hex = text
	elseif text:match("^%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x[:%-]%x%x$") then
		hex = text:gsub("[:%-]", "")
	elseif text:match("^%x%x%x%x%.%x%x%x%x%.%x%x%x%x$") then
		hex = text:gsub("%.", "")
	else
		return nil
	end
	hex = hex:upper()
	if hex == "000000000000" or hex == "FFFFFFFFFFFF" then
		return nil
	end
	return (hex:gsub("(%x%x)", "%1:"):sub(1, 17))
end

-- A TCP port: a whole number 1 to 65535 (a number or a string of one).
function identity.valid_port(v)
	local n = num.finite(v)
	if n == nil or n ~= math.floor(n) or n < 1 or n > 65535 then
		return nil
	end
	return n
end

-- The record's seven fields of `t` (an item, a stored record, a table read
-- back from the store), normalised; nil and why without a usable serial.
function identity.record(t)
	if type(t) ~= "table" then
		return nil, "no identity"
	end
	local serial = identity.normalise_serial(t.serial)
	if not serial then
		return nil, "no serial number"
	end
	return {
		serial = serial,
		diid = identity.normalise_diid(t.diid),
		model = identity.clean(t.model),
		port = identity.valid_port(t.port),
		mac_eth = identity.normalise_mac(t.mac_eth),
		mac_wifi = identity.normalise_mac(t.mac_wifi),
		cast_name = identity.clean(t.cast_name),
	}
end

-- The same TV: the same serial and the same DIID (both absent counts as the
-- same; one absent does not).
function identity.same(a, b)
	local sa = type(a) == "table" and identity.normalise_serial(a.serial) or nil
	local sb = type(b) == "table" and identity.normalise_serial(b.serial) or nil
	if not sa or not sb then
		return false, "no_identity"
	end
	if sa ~= sb then
		return false, "other_serial"
	end
	if identity.normalise_diid(a.diid) ~= identity.normalise_diid(b.diid) then
		return false, "other_diid"
	end
	return true, "same"
end

function identity.ports(announced, stored)
	local out, seen, legacy = {}, {}, identity.TRY_LEGACY_PORT == true
	local function add(p)
		p = identity.valid_port(p)
		if not p or seen[p] then
			return
		end
		seen[p] = true
		if p == identity.LEGACY_PORT then
			legacy = true
			return
		end
		out[#out + 1] = p
	end
	add(announced)
	add(stored)
	add(identity.API_PORT)
	if legacy then
		out[#out + 1] = identity.LEGACY_PORT
	end
	return out
end

-- "…" and the last four characters of an identifier, for logs and rows: a
-- serial or a DIID never appears whole (research §9.1).
function identity.tail(text)
	text = identifier(text)
	if not text then
		return "none"
	end
	return "\226\128\166" .. text:sub(-4)
end

-- "Room A TV (E65-E1, serial …000A)": how a TV is named in Last Action and
-- the Find TV list (ET A1).
function identity.label(item)
	if type(item) ~= "table" then
		return "a VIZIO TV"
	end
	local name = identity.clean(item.cast_name, 32) or "VIZIO TV"
	local parts = {}
	parts[#parts + 1] = identity.clean(item.model, 24)
	if identity.normalise_serial(item.serial) then
		parts[#parts + 1] = "serial " .. identity.tail(item.serial)
	end
	if #parts == 0 then
		return name
	end
	return name .. " (" .. table.concat(parts, ", ") .. ")"
end

-- The identity check over HTTPS --------------------------------------------

-- A host fit for a URL: an IPv4 address, or a host name of letters, digits,
-- dots and hyphens (a typed name, ET A15); nothing that could move the
-- request elsewhere ("@", "/", ":" and the like).
local function url_host(ip)
	if type(ip) ~= "string" or #ip == 0 or #ip > 253 then
		return nil
	end
	local dotted = mdns.parse_ipv4(ip)
	if dotted then
		return dotted
	end
	if ip:match("^[%w][%w%.%-]*$") and not ip:find("..", 1, true) then
		return ip
	end
	return nil
end

-- The item of a deviceinfo answer at ip:port, or nil and why.
local function item_of(proto, result, ip, port)
	local ok, info = pcall(proto.parse_device_info, result)
	if not ok or type(info) ~= "table" then
		return nil, "a deviceinfo answer that could not be read"
	end
	local serial = identity.normalise_serial(info.serial)
	if not serial then
		return nil, "no serial number in its deviceinfo"
	end
	return {
		ip = ip, port = port, serial = serial, diid = identity.normalise_diid(info.diid),
		model = identity.clean(info.model), cast_name = identity.clean(info.cast_name),
		firmware = identity.clean(info.firmware), api_version = identity.clean(info.api_version),
	}
end

-- What one finished transfer says: item, or nil, why and kind.
local function answer_of(proto, responses, code, msg, ip, port)
	if code ~= 0 then
		return nil, string.format("no answer (%s: %s)", tostring(code), identity.clean(msg, 120) or "no detail"),
			"unreachable"
	end
	local r = type(responses) == "table" and responses[#responses] or nil
	if type(r) ~= "table" then
		return nil, "no answer", "unreachable"
	end
	local body = type(r.body) == "string" and r.body or ""
	if #body > identity.MAX_BODY then
		return nil, string.format("an answer of %d bytes, more than %d", #body, identity.MAX_BODY), "not_tv"
	end
	local ok, result = pcall(proto.classify, r.code, body)
	if not ok or type(result) ~= "table" then
		return nil, "an answer that could not be classified", "not_tv"
	end
	if not result.ok then
		return nil, string.format("HTTP %s, %s", tostring(r.code), identity.clean(result.kind, 32) or "not ok"),
			"not_tv"
	end
	local item, why = item_of(proto, result, ip, port)
	if not item then
		return nil, why, "not_tv"
	end
	return item
end

local function default_url()
	return C4:url()
end

function identity.http_identify(ctx)
	ctx = ctx or {}
	return function(ip, port, done)
		local over = false
		local function finish(item, why, kind)
			if over then
				return
			end
			over = true
			done(item, why, kind)
		end
		local host, p = url_host(ip), identity.valid_port(port)
		if not host or not p then
			finish(nil, "not an address and port a check can use", "unreachable")
			return nil
		end
		local transfer
		local ok, err = pcall(function()
			local proto = ctx.proto or require("vz.proto")
			local desc = proto.device_info()
			local headers = proto.headers(desc, nil) or {}
			-- Never a key here, whatever the descriptor says (ET §1).
			headers.AUTH = nil
			transfer = (ctx.url_factory or default_url)()
			transfer:SetOptions({
				fail_on_error = false,
				timeout = identity.TIMEOUT_S,
				connect_timeout = identity.CONNECT_TIMEOUT_S,
				ssl_verify_peer = false,
				ssl_verify_host = false,
			})
			transfer:OnDone(function(_, responses, code, msg)
				local fine, item, why, kind = pcall(answer_of, proto, responses, code, msg, host, p)
				if not fine then
					return finish(nil, "the answer could not be read: " .. tostring(item), "not_tv")
				end
				finish(item, why, kind)
			end)
			transfer:Get(proto.url(host, p, desc.path), headers)
		end)
		if not ok then
			finish(nil, "the check could not start: " .. tostring(err), "unreachable")
		end
		return transfer
	end
end

-- The follow caps ---------------------------------------------------------------

-- The follows of the last DAY_S, oldest first (times ahead of now_s, a
-- clock that went back, are kept: the safe side). Without now_s every
-- finite time is kept.
function identity.follows_recent(follows, now_s)
	local now = num.finite(now_s)
	local out = {}
	for _, t in ipairs(type(follows) == "table" and follows or {}) do
		t = num.finite(t)
		if t and (now == nil or now - t < identity.DAY_S) then
			out[#out + 1] = t
		end
	end
	table.sort(out)
	return out
end

-- true, or false and the epoch when the next follow is allowed (nil without
-- now_s), with the counts of the hour and the day.
function identity.follow_allowed(follows, now_s)
	local now = num.finite(now_s)
	local day = identity.follows_recent(follows, now)
	local hour = {}
	for _, t in ipairs(day) do
		if now == nil or now - t < identity.HOUR_S then
			hour[#hour + 1] = t
		end
	end
	local next_s
	if #hour >= identity.FOLLOWS_PER_HOUR and now then
		next_s = hour[#hour - identity.FOLLOWS_PER_HOUR + 1] + identity.HOUR_S
	end
	if #day >= identity.FOLLOWS_PER_DAY and now then
		local d = day[#day - identity.FOLLOWS_PER_DAY + 1] + identity.DAY_S
		next_s = math.max(next_s or d, d)
	end
	local ok = #hour < identity.FOLLOWS_PER_HOUR and #day < identity.FOLLOWS_PER_DAY
	return ok, (not ok) and next_s or nil, #hour, #day
end

-- The list with one more follow at now_s (a new table; the old one is left
-- alone), only the last DAY_S kept.
function identity.note_follow(follows, now_s)
	local out = identity.follows_recent(follows, now_s)
	local now = num.finite(now_s)
	if now then
		out[#out + 1] = now
	end
	return out
end

-- The decision -------------------------------------------------------------------

local function out(action, why, extra)
	local d = { action = action, why = why }
	for k, v in pairs(extra or {}) do
		d[k] = v
	end
	return d
end

local function claimed_by(state, c)
	return type(state.claimed) == "table" and state.claimed[c.serial] or nil
end

local function held_by(state, ip)
	return type(state.held) == "table" and type(ip) == "string" and state.held[ip] or nil
end

-- The candidates that are TVs (a serial), normalised, and how many are not.
local function sort_candidates(candidates)
	local list, unresolved = {}, 0
	for _, c in ipairs(type(candidates) == "table" and candidates or {}) do
		local serial = type(c) == "table" and c.unresolved ~= true and identity.normalise_serial(c.serial) or nil
		if serial then
			local copy = {}
			for k, v in pairs(c) do
				copy[k] = v
			end
			copy.serial, copy.diid = serial, identity.normalise_diid(c.diid)
			list[#list + 1] = copy
		else
			unresolved = unresolved + 1
		end
	end
	return list, unresolved
end

-- Copies of `list` with the claims and the holds marked, for a click.
local function offers_of(state, list)
	local offers = {}
	for _, c in ipairs(list) do
		local copy = {}
		for k, v in pairs(c) do
			copy[k] = v
		end
		copy.claimed_by = claimed_by(state, c)
		copy.held_by = held_by(state, c.ip)
		offers[#offers + 1] = copy
	end
	return offers
end

local function count(v)
	if type(v) == "table" then
		return #v
	end
	return math.max(0, math.floor(num.finite(v) or 0))
end

local function empty(address)
	return address == nil or address == ""
end

-- The empty binding (ET A1, A2, A3, A9, A10, A14).
local function decide_empty(state, list, unresolved)
	local offers = offers_of(state, list)
	if state.ever then
		return out("none", "stopped", { offers = offers })
	end
	if state.switch == false then
		return out("none", "switched_off", { offers = offers })
	end
	local stored = identity.record(state.stored)
	if stored then
		for _, c in ipairs(list) do
			if c.serial == stored.serial then
				if claimed_by(state, c) then
					return out("offer", "all_claimed", { offers = offers })
				end
				if held_by(state, c.ip) then
					return out("offer", "address_held", { offers = offers })
				end
				return out("adopt", "stored_serial", { target = c, offers = offers, diid_changed = c.diid ~= stored.diid })
			end
		end
		return out(#list > 0 and "offer" or "none", #list > 0 and "stored_tv_absent" or "nothing_found",
			{ offers = offers })
	end
	if unresolved > 0 then
		return out(#list > 0 and "offer" or "none", "unresolved", { offers = offers })
	end
	if #list == 0 then
		return out("none", "nothing_found", { offers = offers })
	end
	if type(state.claimed) ~= "table" then
		return out("offer", "claims_unknown", { offers = offers })
	end
	-- `held`: TVs no device claims at an address another device is bound to.
	local free, held = {}, 0
	for _, c in ipairs(list) do
		if not claimed_by(state, c) then
			if held_by(state, c.ip) then
				held = held + 1
			else
				free[#free + 1] = c
			end
		end
	end
	if #free == 1 then
		return out("adopt", "only_unclaimed", { target = free[1], offers = offers })
	end
	local why = #free > 1 and "several" or (held > 0 and "address_held" or "all_claimed")
	return out("offer", why, { offers = offers })
end

-- What the bound address answered, against the stored identity.
local function bound_class(bound, stored)
	if type(bound) ~= "table" then
		return "unchecked", nil
	end
	if bound.status == "answered" then
		local item = identity.record(bound.identity) and bound.identity or nil
		if not item then
			return "not_tv", nil
		end
		if not stored then
			return "tv", item
		end
		return identity.same(stored, item) and "same" or "other", item
	elseif bound.status == "silent" or bound.status == "not_tv" then
		return bound.status, nil
	end
	return "unchecked", nil
end

local function same_host(a, b)
	if type(a) ~= "string" or type(b) ~= "string" then
		return false
	end
	return (mdns.parse_ipv4(a) or a:lower()) == (mdns.parse_ipv4(b) or b:lower())
end

-- The bound address stopped answering as the stored TV (ET A4 to A8, A11,
-- A15, A18).
local function decide_moved(state, list, stored, class)
	local address = state.address
	local exact, serial_only, others = nil, nil, {}
	for _, c in ipairs(list) do
		if identity.same(stored, c) then
			exact = exact or c
		elseif c.serial == stored.serial then
			serial_only = serial_only or c
		else
			others[#others + 1] = c
		end
	end
	if exact then
		if same_host(exact.ip, address) then
			return out("port", "port_changed", { target = exact })
		end
		local offer = offers_of(state, { exact })
		if not mdns.parse_ipv4(address) then
			return out("offer", "hostname", { offers = offer })
		end
		if state.switch == false then
			return out("offer", "switched_off", { offers = offer })
		end
		if held_by(state, exact.ip) then
			return out("offer", "address_held", { offers = offer })
		end
		local ok, next_s = identity.follow_allowed(state.follows, state.now_s)
		if not ok then
			return out("offer", "capped", { offers = offer, next_follow_s = next_s })
		end
		return out("follow", "followed", { target = exact, from = mdns.parse_ipv4(address) })
	end
	if serial_only then
		return out("offer", "diid_mismatch", { offers = offers_of(state, { serial_only }) })
	end
	if class == "other" or class == "not_tv" then
		return out("hold", "bound_other", { offers = offers_of(state, others) })
	end
	return out(#others > 0 and "offer" or "none", #others > 0 and "stored_tv_absent" or "not_found",
		{ offers = offers_of(state, others) })
end

-- The binding holds an address (ET A4 to A8, A11 to A13, A15; EC N1).
local function decide_bound(state, list)
	local stored = identity.record(state.stored)
	local class, item = bound_class(state.bound, stored)
	local pending = state.pending
	if type(pending) == "table" then
		pending = pending.address
	end
	if type(pending) == "string" and pending ~= "" then
		if class == "same" then
			return out("confirm", "pending_confirmed", { target = item })
		elseif class == "tv" then
			return out("learn", "pending_learned", { target = item, claimed_by = claimed_by(state, item) })
		elseif class == "other" then
			return out("hold", "pending_other", { offers = offers_of(state, { item }) })
		elseif class == "not_tv" then
			return out("hold", "pending_not_tv")
		end
		return out("none", "pending")
	end
	if class == "tv" then
		return out("learn", "learned", { target = item, claimed_by = claimed_by(state, item) })
	end
	if not stored then
		if class == "not_tv" then
			return out("hold", "bound_not_tv")
		end
		return out("none", "waiting")
	end
	if class == "same" then
		if identity.valid_port(item.port) and item.port ~= stored.port then
			return out("port", "port_changed", { target = item })
		end
		return out("none", "bound_ok", { target = item })
	end
	if class == "unchecked" then
		return out("none", "bound_unchecked")
	end
	return decide_moved(state, list, stored, class)
end

function identity.decide(state, candidates)
	state = type(state) == "table" and state or {}
	local list, unresolved = sort_candidates(candidates)
	unresolved = unresolved + count(state.unresolved)
	if state.address_unknown then
		return out("none", "address_unknown")
	end
	if empty(state.address) then
		return decide_empty(state, list, unresolved)
	end
	if type(state.address) ~= "string" then
		return out("none", "address_unknown")
	end
	return decide_bound(state, list)
end

return identity
