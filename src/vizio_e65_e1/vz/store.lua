-- What the driver keeps across restarts (#2, docs/v1-design.md D4, D5, §7
-- W3; docs/edge-cases-control4.md §2.1, §5 C4 to C7 and §8 T1, T4, T5, T7,
-- cited EC; docs/edge-cases-tv.md §5 PR10 and PR13, cited ET): the pairing
-- token, encrypted and nowhere else; the pairing it belongs to (the serial
-- and DIID of the TV that issued it, when and under what name); this
-- device's own DEVICE_ID; the TV's identity record; the address record of
-- vz/address.lua; and the open-pairing record of vz/pairing.lua (the
-- attempt a later run must cancel, ET PR13).
--
--   local s = require("vz.store").new(ctx)
--   s:load()             -> problems (a list of log-safe texts): reads every
--                           key once (OnDriverInit may: API
--                           26.5_persistence/_3-PersistGetValue.md); later
--                           calls answer from memory
--   s:token()            -> the token, only when the pairing it belongs to
--                           names the stored identity (serial and DIID), else
--                           nil (T96: a token issued by another TV is never
--                           handed out, so it never travels to this one)
--   s:paired()           -> s:token() ~= nil
--   s:token_state()      -> "none" | "ok" | "other_tv" | "no_identity"
--   s:pairing()          -> { serial, diid, at, name } (a copy) or nil
--   s:set_token(token, identity, at_s, name) -> true | nil, why
--                           the token encrypted, then the pairing record
--   s:clear_token()      Forget Pairing (EC C4): both deleted
--   s:device_id()        -> this device's DEVICE_ID (below), drawn and
--                           persisted on the first call; from OnDriverLateInit
--                           on (C4:GetDeviceID is not safe earlier: API
--                           22_miscellaneous/_25.2-SafeUsageTable.md)
--   s:identity()         -> the identity record (vz/identity.lua's seven
--                           fields, a copy) or nil
--   s:set_identity(rec)  -> true (written) | false (unchanged) | nil, why
--   s:clear_identity()
--   s:attempt(), s:set_attempt(a), s:clear_attempt()
--                           the open pairing: { device_id, req_token,
--                           challenge_type, host, port, at }
--   s:address(), s:set_address(rec)
--                           vz/address.lua's record: { ever, pending,
--                           follows, found_by, known, written }
--   s:summary()          -> a log-safe line: what is held, never a value
--   s:redact(line), s:redactor()
--                           the token taken out of a log line (for
--                           devloop.set_redactor)
--   store.usable_token(v), store.make_device_id(device_id, hex)
--
-- The keys (each its own, so a damaged value costs only itself):
--   vz.token            the token, a string, PersistSetValue(name, value,
--                       true): encrypted in the database (API
--                       26.5_persistence/_4-PersistSetValue.md, the optional
--                       `encrypted` flag; _3-PersistGetValue.md decrypts with
--                       the same flag). Never in a property (a property value
--                       lands in project backups, EC §2.1), never logged.
--   vz.pairing          { v, serial, diid, at, name }: the TV the token was
--                       issued by, the epoch seconds of the pairing and the
--                       DEVICE_NAME sent ("paired on 2026-12-05 as Control4"
--                       is all that is ever shown, EC C6)
--   vz.device_id        the DEVICE_ID string
--   vz.identity         the identity record
--   vz.address          the address record
--   vz.pairing_attempt  the open pairing, deleted at every end of one
-- A table is persisted as a table (the SDK's usage note lists tables of
-- numbers, strings, booleans and tables); only the token, a plain string, is
-- encrypted, as the owner's Hue driver keeps its key on the same controllers
-- (corytron/c4-hue-driver src/hue_bridge/bridge/credentials.lua, where update
-- in place and reboot keep it and delete and re-add loses it [verified:
-- hardware, by the Hue project]).
--
-- The DEVICE_ID (ET PR10, EC C7; research §2: the token is bound on the TV to
-- the DEVICE_ID sent at pairing, and pairing again under the same id replaces
-- the old token): "c4vz-<device id>-<12 hex digits>", drawn once per device
-- and kept for good, so a re-pair after a lost token replaces the TV's old
-- entry, and no two devices, projects or controllers share one. The hex part
-- is C4:UUID("RANDOM")'s (API 9_helper/_19.5-uuid.md, OS 3.3.0, the
-- operating system's entropy), or, where that call is missing or fails,
-- math.random mixed with the clock.
--
-- Rules (EC §8): the record in memory is the truth after load(), because
-- PersistGetValue may miss a value written moments earlier (the
-- PersistSetValue usage note); a failed or odd read never deletes anything
-- (T4); a value of a newer shape is kept and its unknown fields written back
-- unchanged (T5); an empty value never stands for a delete
-- (PersistDeleteValue does that, API 26.5_persistence/_2-PersistDeleteValue.md).
-- Writes are strict: a field that fails its check refuses the write. Only
-- changes are written. A storage call that raises is caught and logged.
--
-- Control4 guidelines (docs/c4-av-guidelines.md): T57 (a secret belongs in
-- the encrypted store, not a password property), T89 (the store survives an
-- update in place, not a delete and re-add: the manual says never delete to
-- fix), T96 (the token in the encrypted store only, never logged, never in a
-- property, and handed out only for the TV that issued it).
--
-- Logs: never the token, never a whole serial or DIID (identity.tail only),
-- never a MAC.

local identity = require("vz.identity")
local num = require("common.num")

local store = {}

store.KEY_TOKEN = "vz.token"
store.KEY_PAIRING = "vz.pairing"
store.KEY_DEVICE_ID = "vz.device_id"
store.KEY_IDENTITY = "vz.identity"
store.KEY_ADDRESS = "vz.address"
store.KEY_ATTEMPT = "vz.pairing_attempt"
store.VERSION = 1
store.TOKEN_MAX = 256          -- bytes; tokens seen are about ten characters (research §2)
store.TEXT_MAX = 128           -- bytes of a stored text (found_by, a host, a name)
store.FOLLOWS_MAX = 32         -- follow times kept (identity's caps need a day's worth: at most 6)
store.DEVICE_ID_PREFIX = "c4vz"
store.DEVICE_ID_HEX = 12
store.REDACTED = "[redacted]"

local S = {}
S.__index = S

local function nop() end
local NOLOG = { debug = nop, info = nop, warn = nop, error = nop }

local function copy(t)
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in pairs(t) do
		out[k] = copy(v)
	end
	return out
end

local function same_value(a, b)
	if type(a) ~= type(b) then
		return false
	end
	if type(a) ~= "table" then
		return a == b
	end
	for k, v in pairs(a) do
		if not same_value(v, b[k]) then
			return false
		end
	end
	for k in pairs(b) do
		if a[k] == nil then
			return false
		end
	end
	return true
end

-- A short text fit to store: a string of 1 to TEXT_MAX printable bytes.
local function text(v)
	if type(v) ~= "string" or v == "" or #v > store.TEXT_MAX or v:find("%c") then
		return nil
	end
	return v
end

local function whole(v, lo, hi)
	local n = num.finite(v)
	if n == nil or n ~= math.floor(n) or n < lo or n > hi then
		return nil
	end
	return n
end

-- A token the TV issued that can travel as a header value: a non-empty
-- string with no blanks or control characters, at most TOKEN_MAX bytes
-- (the Hue driver's usable_key rule, its code analysis of 2026-10-22, L6).
function store.usable_token(v)
	return type(v) == "string" and v ~= "" and #v <= store.TOKEN_MAX and not v:find("[%s%c]")
end

-- "c4vz-<device id>-<hex>": hex is cut to DEVICE_ID_HEX lower-case digits.
function store.make_device_id(device_id, hex)
	local id = whole(device_id, 1, 2 ^ 31)
	hex = type(hex) == "string" and hex:lower():gsub("[^%x]", "") or ""
	if #hex < store.DEVICE_ID_HEX then
		return nil
	end
	return string.format("%s-%s-%s", store.DEVICE_ID_PREFIX, id and string.format("%.0f", id) or "0",
		hex:sub(1, store.DEVICE_ID_HEX))
end

local function valid_device_id(v)
	return type(v) == "string" and #v >= 8 and #v <= 64 and v:match("^[%w%-]+$") ~= nil
end

-- The defaults: the DriverWorks calls, each looked up when it is used.
local function default_ctx(ctx)
	local out = {}
	for k, v in pairs(ctx or {}) do
		out[k] = v
	end
	out.log = out.log or require("common.log")
	out.get = out.get or function(name, encrypted) return C4:PersistGetValue(name, encrypted) end
	out.set = out.set or function(name, value, encrypted) C4:PersistSetValue(name, value, encrypted) end
	out.delete = out.delete or function(name) C4:PersistDeleteValue(name) end
	out.my_id = out.my_id or function() return C4:GetDeviceID() end
	out.uuid = out.uuid or function()
		if C4 == nil or type(C4.UUID) ~= "function" then
			return nil
		end
		return C4:UUID("RANDOM")
	end
	out.now_ms = out.now_ms or function() return C4:GetTime() end
	return out
end

function store.new(ctx)
	local s = setmetatable({}, S)
	s.ctx = default_ctx(ctx)
	s.log = s.ctx.log or NOLOG
	s.loaded = false
	s.tok = nil          -- the token (memory is the truth after load)
	s.pair = nil         -- the pairing record
	s.dev_id = nil
	s.ident = nil
	s.addr = nil
	s.att = nil
	s.raw = {}           -- key -> the table as read, for its unknown fields (T5)
	return s
end

-- Storage calls -------------------------------------------------------------

function S:_get(name, encrypted)
	local ok, value = pcall(self.ctx.get, name, encrypted)
	if not ok then
		self.log.warn("store: reading %s failed: %s", name, tostring(value))
		return nil, false
	end
	return value, true
end

function S:_set(name, value, encrypted)
	local ok, err = pcall(self.ctx.set, name, value, encrypted)
	if not ok then
		self.log.warn("store: writing %s failed: %s", name, tostring(err))
		return nil, "persist failed"
	end
	return true
end

function S:_delete(name)
	local ok, err = pcall(self.ctx.delete, name)
	if not ok then
		self.log.warn("store: deleting %s failed: %s", name, tostring(err))
		return nil, "persist failed"
	end
	return true
end

-- Writes `fields` under `name`, keeping the unknown fields of what was read.
function S:_put_table(name, fields)
	local out = copy(self.raw[name]) or {}
	for k in pairs(out) do
		if fields[k] == nil and k ~= "v" and self.known_fields[name][k] then
			out[k] = nil
		end
	end
	for k, v in pairs(fields) do
		out[k] = copy(v)
	end
	out.v = math.max(num.finite(out.v) or 0, store.VERSION)
	if same_value(out, self.raw[name]) then
		return false
	end
	local ok, why = self:_set(name, out, false)
	if not ok then
		return nil, why
	end
	self.raw[name] = out
	return true
end

S.known_fields = {
	[store.KEY_PAIRING] = { serial = true, diid = true, at = true, name = true },
	[store.KEY_IDENTITY] = { serial = true, diid = true, model = true, port = true, mac_eth = true, mac_wifi = true,
		cast_name = true },
	[store.KEY_ADDRESS] = { ever = true, pending = true, follows = true, found_by = true, known = true,
		written = true },
	[store.KEY_ATTEMPT] = { device_id = true, req_token = true, challenge_type = true, host = true, port = true,
		at = true },
}

-- Shapes ----------------------------------------------------------------------

local function clean_pairing(t)
	if type(t) ~= "table" then
		return nil
	end
	local serial = identity.normalise_serial(t.serial)
	if not serial then
		return nil
	end
	return {
		serial = serial,
		diid = identity.normalise_diid(t.diid),
		at = whole(t.at, 0, num.TIME_MAX),
		name = text(t.name),
	}
end

local function clean_follows(list)
	local out = {}
	if type(list) == "table" then
		for _, v in ipairs(list) do
			local t = whole(v, 0, num.TIME_MAX)
			if t then
				out[#out + 1] = t
			end
		end
	end
	while #out > store.FOLLOWS_MAX do
		table.remove(out, 1)
	end
	return out
end

local function clean_address(t)
	t = type(t) == "table" and t or {}
	return {
		ever = t.ever == true,
		pending = text(t.pending),
		follows = clean_follows(t.follows),
		found_by = text(t.found_by),
		known = type(t.known) == "string" and #t.known <= store.TEXT_MAX and not t.known:find("%c") and t.known
			or nil,
		written = text(t.written),
	}
end

local function clean_attempt(t)
	if type(t) ~= "table" then
		return nil
	end
	local req = whole(t.req_token, 0, 2 ^ 53)
	local host = text(t.host)
	if not req or not host or not valid_device_id(t.device_id) then
		return nil
	end
	return {
		device_id = t.device_id,
		req_token = req,
		challenge_type = whole(t.challenge_type, 0, 1000) or 1,
		host = host,
		port = identity.valid_port(t.port),
		at = whole(t.at, 0, num.TIME_MAX),
	}
end

-- Load -------------------------------------------------------------------------

function S:load()
	if self.loaded then
		return {}
	end
	self.loaded = true
	local problems = {}
	local function problem(fmt, ...)
		problems[#problems + 1] = string.format(fmt, ...)
	end

	local tok, ok = self:_get(store.KEY_TOKEN, true)
	if not ok then
		problem("the token could not be read")
	elseif tok ~= nil then
		if store.usable_token(tok) then
			self.tok = tok
		else
			-- Kept in the database (T4): a restore onto another controller
			-- may not decrypt it (EC L15), and that is reported, not repaired.
			problem("the stored token is not usable (did it decrypt? EC L15): pair again")
		end
	end

	local value
	value, ok = self:_get(store.KEY_PAIRING, false)
	if type(value) == "table" then
		self.raw[store.KEY_PAIRING] = copy(value)
		self.pair = clean_pairing(value)
		if not self.pair then
			problem("the pairing record names no TV")
		end
	elseif value ~= nil or not ok then
		problem("the pairing record could not be read")
	end

	value, ok = self:_get(store.KEY_DEVICE_ID, false)
	if valid_device_id(value) then
		self.dev_id = value
	elseif value ~= nil or not ok then
		problem("the stored DEVICE_ID is not usable: a new one is drawn at the next pairing")
	end

	value, ok = self:_get(store.KEY_IDENTITY, false)
	if type(value) == "table" then
		self.raw[store.KEY_IDENTITY] = copy(value)
		self.ident = identity.record(value)
		if not self.ident then
			problem("the identity record names no serial number")
		end
	elseif value ~= nil or not ok then
		problem("the identity record could not be read")
	end

	value, ok = self:_get(store.KEY_ADDRESS, false)
	if type(value) == "table" then
		self.raw[store.KEY_ADDRESS] = copy(value)
	elseif value ~= nil or not ok then
		problem("the address record could not be read")
	end
	self.addr = clean_address(value)

	value, ok = self:_get(store.KEY_ATTEMPT, false)
	if type(value) == "table" then
		self.raw[store.KEY_ATTEMPT] = copy(value)
		self.att = clean_attempt(value)
		if not self.att then
			problem("the open-pairing record is not usable")
		end
	elseif value ~= nil or not ok then
		problem("the open-pairing record could not be read")
	end

	if self.tok and not self.pair then
		problem("a token is stored without the TV it belongs to: pair again")
	end
	for _, p in ipairs(problems) do
		self.log.warn("store: %s", p)
	end
	return problems
end

function S:_ensure()
	if not self.loaded then
		self:load()
	end
end

-- The token ----------------------------------------------------------------------

function S:token_state()
	self:_ensure()
	if not self.tok then
		return "none"
	end
	if not self.pair or not self.ident then
		return "no_identity"
	end
	if identity.same(self.pair, self.ident) then
		return "ok"
	end
	return "other_tv"
end

function S:token()
	if self:token_state() == "ok" then
		return self.tok
	end
	return nil
end

function S:paired()
	return self:token() ~= nil
end

function S:pairing()
	self:_ensure()
	return copy(self.pair)
end

function S:set_token(token, ident, at_s, name)
	self:_ensure()
	if not store.usable_token(token) then
		return nil, "not a usable token"
	end
	local rec = clean_pairing({ serial = type(ident) == "table" and ident.serial or nil,
		diid = type(ident) == "table" and ident.diid or nil, at = at_s, name = name })
	if not rec then
		return nil, "no TV identity for the token"
	end
	local ok, why = self:_set(store.KEY_TOKEN, token, true)
	if not ok then
		return nil, why
	end
	self.tok = token
	ok, why = self:_put_table(store.KEY_PAIRING, rec)
	if ok == nil then
		return nil, why
	end
	self.pair = rec
	return true
end

function S:clear_token()
	self:_ensure()
	self.tok, self.pair = nil, nil
	self.raw[store.KEY_PAIRING] = nil
	local a, why_a = self:_delete(store.KEY_TOKEN)
	local b, why_b = self:_delete(store.KEY_PAIRING)
	if not (a and b) then
		return nil, why_a or why_b
	end
	return true
end

-- The DEVICE_ID --------------------------------------------------------------------

function S:_random_hex()
	local ok, uuid = pcall(self.ctx.uuid)
	if ok and type(uuid) == "string" then
		local hex = uuid:lower():gsub("[^%x]", "")
		if #hex >= store.DEVICE_ID_HEX and not hex:match("^0+$") then
			return hex:sub(-store.DEVICE_ID_HEX)
		end
	end
	-- The fallback: math.random, stirred by the clock (LuaJIT seeds it the
	-- same at every start, so the clock is what differs).
	local got, now = pcall(self.ctx.now_ms)
	local t = got and num.finite(now) or 0
	local out = {}
	for i = 1, store.DEVICE_ID_HEX do
		local r = math.random(0, 15)
		local c = math.floor(t / (16 ^ ((i - 1) % 8))) % 16
		out[i] = string.format("%x", (r + c) % 16)
	end
	return table.concat(out)
end

function S:device_id()
	self:_ensure()
	if self.dev_id then
		return self.dev_id
	end
	local ok, my = pcall(self.ctx.my_id)
	local id = store.make_device_id(ok and my or nil, self:_random_hex())
	self.dev_id = id
	self:_set(store.KEY_DEVICE_ID, id, false)
	self.log.info("store: this device's DEVICE_ID was drawn")
	return id
end

-- The identity -----------------------------------------------------------------------

function S:identity()
	self:_ensure()
	return copy(self.ident)
end

function S:set_identity(rec)
	self:_ensure()
	local clean, why = identity.record(rec)
	if not clean then
		return nil, why
	end
	if same_value(clean, self.ident) then
		return false
	end
	local ok, err = self:_put_table(store.KEY_IDENTITY, clean)
	if ok == nil then
		return nil, err
	end
	self.ident = clean
	return true
end

function S:clear_identity()
	self:_ensure()
	self.ident = nil
	self.raw[store.KEY_IDENTITY] = nil
	return self:_delete(store.KEY_IDENTITY)
end

-- The open pairing ---------------------------------------------------------------------

function S:attempt()
	self:_ensure()
	return copy(self.att)
end

function S:set_attempt(a)
	self:_ensure()
	local clean = clean_attempt(a)
	if not clean then
		return nil, "not an open pairing"
	end
	local ok, why = self:_put_table(store.KEY_ATTEMPT, clean)
	if ok == nil then
		return nil, why
	end
	self.att = clean
	return true
end

function S:clear_attempt()
	self:_ensure()
	if self.att == nil and self.raw[store.KEY_ATTEMPT] == nil then
		return false
	end
	self.att = nil
	self.raw[store.KEY_ATTEMPT] = nil
	return self:_delete(store.KEY_ATTEMPT)
end

-- The address record ----------------------------------------------------------------------

function S:address()
	self:_ensure()
	return copy(self.addr)
end

function S:set_address(rec)
	self:_ensure()
	local clean = clean_address(rec)
	local fields = {}
	for k, v in pairs(clean) do
		fields[k] = v
	end
	if not fields.ever then
		fields.ever = nil
	end
	if #fields.follows == 0 then
		fields.follows = nil
	end
	local ok, why = self:_put_table(store.KEY_ADDRESS, fields)
	if ok == nil then
		return nil, why
	end
	self.addr = clean
	return ok
end

-- Logs ------------------------------------------------------------------------------------

function S:summary()
	self:_ensure()
	local parts = {}
	local state = self:token_state()
	if state == "ok" then
		parts[#parts + 1] = "paired" .. (self.pair.at and num.date(" on %Y-%m-%d", self.pair.at, "") or "")
	elseif state == "other_tv" then
		parts[#parts + 1] = "a token for another TV (serial " .. identity.tail(self.pair.serial) .. ")"
	elseif state == "no_identity" then
		parts[#parts + 1] = "a token without its TV"
	else
		parts[#parts + 1] = "not paired"
	end
	parts[#parts + 1] = self.ident and ("TV serial " .. identity.tail(self.ident.serial)) or "no TV identity"
	parts[#parts + 1] = self.dev_id and "DEVICE_ID drawn" or "no DEVICE_ID yet"
	if self.att then
		parts[#parts + 1] = "an open pairing at " .. self.att.host
	end
	return table.concat(parts, "; ")
end

-- `line` with every occurrence of the token replaced by REDACTED (and the
-- value of an AUTH header or an AUTH_TOKEN field, whatever it holds).
function S:redact(line)
	if type(line) ~= "string" then
		return line
	end
	local tok = self.tok
	if tok then
		local out, pos = {}, 1
		while true do
			local s, e = line:find(tok, pos, true)
			if not s then
				break
			end
			out[#out + 1] = line:sub(pos, s - 1)
			out[#out + 1] = store.REDACTED
			pos = e + 1
		end
		out[#out + 1] = line:sub(pos)
		line = table.concat(out)
	end
	line = line:gsub("(AUTH_TOKEN[\"']?%s*[:=]%s*[\"']?)[^%s,;\"'}]+", "%1" .. store.REDACTED)
	line = line:gsub("(AUTH[\"']?%s*[:=]%s*[\"']?)[^%s,;\"'}]+", "%1" .. store.REDACTED)
	return line
end

function S:redactor()
	return function(line)
		return self:redact(line)
	end
end

return store
