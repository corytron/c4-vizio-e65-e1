-- vz.proto: the SmartCast local API as data (docs/smartcast-client-design.md
-- section 2.1). It builds request descriptors and reads answers; it does no
-- I/O, keeps no state and calls no C4 function at load. vz.client sends what
-- it builds.
--
-- Facts from docs/research/01-smartcast-api.md (R§n):
--   - one HTTPS API on port 7345 (9000 only on pre-2018 firmware), GET to
--     read and PUT to write, JSON bodies, the token in a literal AUTH header
--     (R§1.1, R§1.3);
--   - every answer is a JSON envelope {STATUS={RESULT,DETAIL}, URI, ITEMS or
--     ITEM}, but the HTTP status carries meaning too: 403 means pair again,
--     404 (with HTML) means no such route on this firmware (R§1.3-1.5);
--   - a menu write is MODIFY with the item's current HASHVAL (R§1.6);
--   - keys go by codeset and code (R§4, vz.keys), inputs by CNAME (R§5),
--     apps by NAME_SPACE, APP_ID and MESSAGE (R§7, vz.apps).
--
-- Rules of contract §1 kept here:
--   §1.2 every write carries its coalescing key (desc.key): "input",
--        "volume", "menu:<path>", "app"; key presses and reads carry none.
--   §1.3 desc.idempotent says whether a retry after a disagreeing read-back
--        is safe: the absolute writes and the discrete power keys only.
--   §1.4 and §1.5 key_command refuses (11,2) and (4,17) (vz.keys.FORBIDDEN).
--   §1.6 only pair_start, pair_finish and pair_cancel build /pairing/ paths.
-- And two of R's warnings: menu writes never reach the network, channel scan,
-- paired-device or reset menus (R§8.3), and an app launch carries only a
-- MESSAGE the catalogue ships (R§7 "Risks", vz.apps.launchable).
--
-- Descriptor: { name = <short label for logs>, method = "GET"|"PUT",
--   path = "/...", body = <Lua table or nil>, json = <body as JSON text or
--   nil>, auth = bool, key = <coalescing key or nil>, idempotent = bool }.
-- `body` is the Lua table of the contract; `json` is the same body encoded
-- here, with the arrays the TV expects and an explicit null MESSAGE, because
-- Director's C4:JsonEncode writes Lua arrays as objects unless asked
-- (API 12_json/_2-JsonEncode.md, encodeArrays) and refuses the lightuserdata
-- null in a table. A client may send desc.json as it is.
--
-- Builders raise an error for an argument no caller should pass (a forbidden
-- key, an unknown app MESSAGE, a dangerous menu path); classify and the
-- parse functions never raise.

local keys = require("vz.keys")
local apps = require("vz.apps")
local num = require("common.num")

local proto = {}

proto.DEFAULT_PORT = 7345
proto.LEGACY_PORT = 9000 -- the API on firmware older than 4.0 (R§1.1); manual override only

local SETTINGS = "/menu_native/dynamic/tv_settings"

proto.PATHS = {
	DEVICE_INFO = "/state/device/deviceinfo",
	POWER_MODE = "/state/device/power_mode",
	SETTINGS = SETTINGS,
	CURRENT_INPUT = SETTINGS .. "/devices/current_input",
	NAME_INPUT = SETTINGS .. "/devices/name_input",
	VOLUME = SETTINGS .. "/audio/volume",
	MUTE = SETTINGS .. "/audio/mute",
	KEY_COMMAND = "/key_command/", -- the trailing slash is part of the path in every source (R§4)
	APP_CURRENT = "/app/current",
	APP_LAUNCH = "/app/launch",
	PAIR_START = "/pairing/start",
	PAIR_FINISH = "/pairing/pair",
	PAIR_CANCEL = "/pairing/cancel",
}
local PATHS = proto.PATHS

-- JSON encoding of request bodies ----------------------------------------------

-- Marks an explicit JSON null in a body under construction. It never reaches
-- desc.body (the field is left out there); desc.json writes it as null.
proto.NULL = setmetatable({}, { __tostring = function() return "proto.NULL" end })
local NULL = proto.NULL

-- Fields in the order the SmartCast documents write them; others follow in
-- alphabetical order. JSON objects are unordered, so this only keeps the
-- wire text the familiar one.
local FIELD_ORDER = {}
for i, f in ipairs({
	"REQUEST", "VALUE", "HASHVAL", "KEYLIST", "CODESET", "CODE", "ACTION",
	"NAME_SPACE", "APP_ID", "MESSAGE", "DEVICE_ID", "DEVICE_NAME",
	"CHALLENGE_TYPE", "RESPONSE_VALUE", "PAIRING_REQ_TOKEN",
}) do
	FIELD_ORDER[f] = i
end

local function field_before(a, b)
	local ra, rb = FIELD_ORDER[a], FIELD_ORDER[b]
	if ra and rb then
		return ra < rb
	elseif ra or rb then
		return ra ~= nil
	end
	return a < b
end

local ESCAPES = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
	["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function encode_string(s)
	return '"' .. string.gsub(s, '[%c"\\]', function(c)
		return ESCAPES[c] or string.format("\\u%04x", string.byte(c))
	end) .. '"'
end

local function is_array(t)
	local n = #t
	if n == 0 then
		return false
	end
	local count = 0
	for _ in pairs(t) do
		count = count + 1
	end
	return count == n
end

local encode

local function encode_table(t)
	local parts = {}
	if is_array(t) then
		for i = 1, #t do
			parts[i] = encode(t[i])
		end
		return "[" .. table.concat(parts, ",") .. "]"
	end
	local names = {}
	for k in pairs(t) do
		if type(k) ~= "string" then
			error("proto: a body object key must be a string", 0)
		end
		names[#names + 1] = k
	end
	table.sort(names, field_before)
	for i, k in ipairs(names) do
		parts[i] = encode_string(k) .. ":" .. encode(t[k])
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

encode = function(v)
	if v == NULL then
		return "null"
	end
	local tv = type(v)
	if tv == "string" then
		return encode_string(v)
	elseif tv == "boolean" then
		return tostring(v)
	elseif tv == "number" then
		if num.finite(v) == nil then
			error("proto: a body number must be finite", 0)
		end
		-- whole numbers as integers ("%d" overflows past 2^31 on a 32-bit
		-- controller; HASHVALs reach ten digits, R§1.6)
		if v == math.floor(v) and math.abs(v) < 2 ^ 53 then
			return string.format("%.0f", v)
		end
		return string.format("%.17g", v)
	elseif tv == "table" then
		return encode_table(v)
	end
	error("proto: cannot encode a " .. tv .. " in a body", 0)
end

-- A body as JSON text (the encoder desc.json uses; exposed for the client
-- and the specs).
function proto.encode(body)
	return encode(body)
end

-- The body without its NULL markers (desc.body).
local function without_nulls(v)
	if type(v) ~= "table" or v == NULL then
		return v
	end
	local copy = {}
	for k, x in pairs(v) do
		if x ~= NULL then
			copy[k] = without_nulls(x)
		end
	end
	return copy
end

-- Descriptors -------------------------------------------------------------------

local function get(name, path, auth)
	return { name = name, method = "GET", path = path, auth = auth ~= false, idempotent = true }
end

local function put(name, path, wire, opts)
	return {
		name = name,
		method = "PUT",
		path = path,
		body = without_nulls(wire),
		json = encode(wire),
		auth = opts.auth ~= false,
		key = opts.key,
		idempotent = opts.idempotent == true,
	}
end

-- A HASHVAL argument: nil (left out: older sets do not check it, R§1.6) or a
-- whole number.
local function hashval_arg(fn, hashval)
	if hashval == nil then
		return nil
	end
	local h = num.finite(hashval)
	if h == nil or h ~= math.floor(h) then
		error("proto." .. fn .. ": hashval must be a whole number or nil", 0)
	end
	return h
end

local function nonempty_string(fn, what, v)
	if type(v) ~= "string" or v == "" then
		error("proto." .. fn .. ": " .. what .. " must be a non-empty string", 0)
	end
	return v
end

-- Menu paths are relative to tv_settings: "picture/picture_mode". Segments
-- are CNAMEs (letters, digits, "_", "-", "."); no empty, "." or ".." segment.
local function menu_path(fn, path)
	if type(path) ~= "string" then
		error("proto." .. fn .. ": path must be a string", 0)
	end
	local p = string.gsub(string.gsub(path, "^/+", ""), "/+$", "")
	if p == "" then
		return p
	end
	for segment in string.gmatch(p .. "/", "([^/]*)/") do
		if segment == "" or segment == "." or segment == ".."
			or not string.find(segment, "^[%w_%-%.]+$") then
			error("proto." .. fn .. ": bad menu path " .. string.format("%q", path), 0)
		end
	end
	return p
end

-- Menus a driver never writes (R§8.3): network settings, which can cut the TV
-- off the network; channel scans; the paired-device list; and resets.
local NEVER_WRITE = { network = true, channels = true, mobile_devices = true, reset_and_admin = true }

-- The one exception, by exact path and only for firing an action: the
-- E65-E1's "Reboot TV" sits under Reset & Admin with the CNAME service_reset
-- (hardware 2026-12-06), beside factory_reset and store_demo, which stay
-- refused. vz.actions also checks the item's name before every firing.
proto.REBOOT_PATH = "system/reset_and_admin/service_reset"

local function writable_path(fn, path)
	local p = menu_path(fn, path)
	if p == "" then
		error("proto." .. fn .. ": path must name a menu item", 0)
	end
	if fn == "menu_action" and p == proto.REBOOT_PATH then
		return p
	end
	for segment in string.gmatch(p, "[^/]+") do
		local s = string.lower(segment)
		if NEVER_WRITE[s] or string.find(s, "reset", 1, true) or string.find(s, "factory", 1, true) then
			error("proto." .. fn .. ": the driver never writes " .. p, 0)
		end
	end
	return p
end

local function settings_path(p)
	if p == "" then
		return SETTINGS
	end
	return SETTINGS .. "/" .. p
end

-- Unauthenticated reads (R§0: both answer without a token, even in standby).
function proto.device_info()
	return get("device_info", PATHS.DEVICE_INFO, false)
end

function proto.power_mode()
	return get("power_mode", PATHS.POWER_MODE, false)
end

function proto.current_input()
	return get("current_input", PATHS.CURRENT_INPUT)
end

function proto.input_list()
	return get("input_list", PATHS.NAME_INPUT)
end

-- Switch input by CNAME ("hdmi1"), which every firmware accepts (R§5), with
-- current_input's own HASHVAL read just before (R§1.6).
function proto.set_input(cname, hashval)
	nonempty_string("set_input", "cname", cname)
	local h = hashval_arg("set_input", hashval)
	return put("set_input", PATHS.CURRENT_INPUT, { REQUEST = "MODIFY", VALUE = cname, HASHVAL = h },
		{ key = "input", idempotent = true })
end

function proto.volume()
	return get("volume", PATHS.VOLUME)
end

function proto.mute()
	return get("mute", PATHS.MUTE)
end

-- Absolute volume through the menu leaf; the level is rounded and clamped to
-- 0..100, the TV range (R§6).
function proto.set_volume(level, hashval)
	local v = num.finite(level)
	if v == nil then
		error("proto.set_volume: level must be a number", 2)
	end
	v = math.floor(num.clamp(v, 0, 100) + 0.5)
	local h = hashval_arg("set_volume", hashval)
	return put("set_volume", PATHS.VOLUME, { REQUEST = "MODIFY", VALUE = v, HASHVAL = h },
		{ key = "volume", idempotent = true })
end

function proto.menu_get(path)
	local p = menu_path("menu_get", path)
	local d = get("menu_get", settings_path(p))
	d.name = "menu_get:" .. p
	return d
end

-- A menu write: a string from the item's ELEMENTS or a number within its
-- range (R§8.3). Booleans are refused: a JSON true where the TV expects the
-- string "TRUE" crashes its parser (R§1.3, HTTP 500).
function proto.menu_set(path, value, hashval)
	local p = writable_path("menu_set", path)
	if type(value) == "number" then
		if num.finite(value) == nil then
			error("proto.menu_set: value must be finite", 2)
		end
	elseif type(value) ~= "string" then
		error("proto.menu_set: value must be a string or a number", 2)
	end
	local h = hashval_arg("menu_set", hashval)
	local d = put("menu_set", settings_path(p), { REQUEST = "MODIFY", VALUE = value, HASHVAL = h },
		{ key = "menu:" .. p, idempotent = true })
	d.name = "menu_set:" .. p
	return d
end

-- Fire a menu action (T_ACTION_V1, for example timers/blank_screen): newer
-- firmware takes REQUEST "ACTION"; 2017-2018 clients sent MODIFY with VALUE
-- "T_ACTION_V1" (legacy = true). Which one the E65 takes is on the hardware
-- checklist (R§8.3, R§13 step 19). Not in the contract's list; added for it.
function proto.menu_action(path, hashval, legacy)
	local p = writable_path("menu_action", path)
	local h = hashval_arg("menu_action", hashval)
	local wire
	if legacy then
		wire = { REQUEST = "MODIFY", VALUE = "T_ACTION_V1", HASHVAL = h }
	else
		wire = { REQUEST = "ACTION", HASHVAL = h }
	end
	local d = put("menu_action", settings_path(p), wire, { key = "menu:" .. p })
	d.name = "menu_action:" .. p
	return d
end

local ACTIONS = { KEYPRESS = true, KEYDOWN = true, KEYUP = true }

local function key_entry(k, default_action)
	if type(k) == "string" then
		local found = keys.lookup(k)
		if not found then
			error("proto.key_command: unknown key " .. string.format("%q", k), 0)
		end
		k = found
	end
	if type(k) ~= "table" then
		error("proto.key_command: a key must be a name or a table", 0)
	end
	local codeset = num.finite(k.codeset or k.CODESET or k[1])
	local code = num.finite(k.code or k.CODE or k[2])
	if codeset == nil or code == nil or codeset ~= math.floor(codeset) or code ~= math.floor(code)
		or codeset < 0 or codeset > 255 or code < 0 or code > 65535 then
		error("proto.key_command: codeset and code must be whole numbers", 0)
	end
	local forbidden, reason = keys.is_forbidden(codeset, code)
	if forbidden then
		error(string.format("proto.key_command: refusing key (%d,%d): %s", codeset, code, reason), 0)
	end
	local action = k.action or k.ACTION or default_action
	if not ACTIONS[action] then
		error("proto.key_command: action must be KEYPRESS, KEYDOWN or KEYUP", 0)
	end
	return { CODESET = codeset, CODE = code, ACTION = action }
end

-- Key presses. `list` is one key or a list of keys, each a vz.keys name
-- ("VOL_UP"), a vz.keys entry, or a table with codeset, code and optionally
-- action; `action` is the default action (KEYPRESS when nil). The keys run in
-- order (R§1.7). Never coalesced (no key); idempotent only when every key is
-- a discrete power key pressed (contract §1.3). Raises on (4,17) and (11,2).
function proto.key_command(list, action)
	action = action or "KEYPRESS"
	if type(list) == "string" or (type(list) == "table" and (list.codeset ~= nil or list.CODESET ~= nil)) then
		list = { list }
	end
	if type(list) ~= "table" or #list == 0 then
		error("proto.key_command: list must hold at least one key", 2)
	end
	local keylist = {}
	local absolute = true
	for i, k in ipairs(list) do
		local e = key_entry(k, action)
		keylist[i] = e
		absolute = absolute and e.ACTION == "KEYPRESS" and keys.is_absolute(e.CODESET, e.CODE)
	end
	local names = {}
	for i, e in ipairs(keylist) do
		names[i] = keys.name_of(e.CODESET, e.CODE) or string.format("%d,%d", e.CODESET, e.CODE)
	end
	local d = put("key_command", PATHS.KEY_COMMAND, { KEYLIST = keylist }, { idempotent = absolute })
	d.name = "key_command:" .. table.concat(names, "+")
	return d
end

function proto.current_app()
	return get("current_app", PATHS.APP_CURRENT)
end

-- Launch an app: a vz.apps entry, an app name or alias, or a table with
-- name_space, app_id and message. Raises unless vz.apps.launchable accepts it.
function proto.launch_app(app)
	if type(app) == "string" then
		local found = apps.by_name(app)
		if not found then
			error("proto.launch_app: unknown app " .. string.format("%q", app), 2)
		end
		app = found
	end
	local ok, reason = apps.launchable(app)
	if not ok then
		error("proto.launch_app: " .. reason, 2)
	end
	local app_id = app.app_id
	if type(app_id) == "number" then
		app_id = string.format("%.0f", app_id)
	end
	local message = app.message
	if message == nil or message == "" then
		message = NULL
	end
	local d = put("launch_app", PATHS.APP_LAUNCH,
		{ VALUE = { NAME_SPACE = tonumber(app.name_space), APP_ID = app_id, MESSAGE = message } },
		{ key = "app" })
	d.name = "launch_app:" .. (apps.lookup(app) or app_id)
	return d
end

-- Pairing (R§2). Called only from an explicit dealer action (contract §1.6);
-- no AUTH header. The PIN goes as a string with its leading zeros: a number
-- gives CHALLENGE_INCORRECT (R§2).
function proto.pair_start(device_id, device_name)
	nonempty_string("pair_start", "device_id", device_id)
	nonempty_string("pair_start", "device_name", device_name)
	return put("pair_start", PATHS.PAIR_START, { DEVICE_ID = device_id, DEVICE_NAME = device_name },
		{ auth = false })
end

local function req_token_arg(fn, req_token)
	local t = num.finite(req_token)
	if t == nil or t ~= math.floor(t) then
		error("proto." .. fn .. ": req_token must be the whole number pair_start answered", 0)
	end
	return t
end

local function challenge_arg(fn, challenge_type)
	if challenge_type == nil then
		return 1 -- a PIN shown on screen, the only type known for TVs (R§2)
	end
	local c = num.finite(challenge_type)
	if c == nil or c ~= math.floor(c) then
		error("proto." .. fn .. ": challenge_type must be a whole number", 0)
	end
	return c
end

function proto.pair_finish(device_id, req_token, pin, challenge_type)
	nonempty_string("pair_finish", "device_id", device_id)
	local t = req_token_arg("pair_finish", req_token)
	local p
	if type(pin) == "number" then
		if num.finite(pin) == nil or pin < 0 or pin >= 1e8 or pin ~= math.floor(pin) then
			error("proto.pair_finish: pin must be digits", 2)
		end
		p = string.format("%04d", pin)
	elseif type(pin) == "string" then
		p = string.match(pin, "^%s*(%d+)%s*$")
	end
	if not p or #p > 8 then
		error("proto.pair_finish: pin must be digits", 2)
	end
	return put("pair_finish", PATHS.PAIR_FINISH, {
		DEVICE_ID = device_id,
		CHALLENGE_TYPE = challenge_arg("pair_finish", challenge_type),
		RESPONSE_VALUE = p,
		PAIRING_REQ_TOKEN = t,
	}, { auth = false })
end

-- Abandon a pairing this driver started (contract §1.6). The body is the
-- documented shape of the community API document, the one that names the
-- request token: the pair body with a dummy PIN (R§2).
function proto.pair_cancel(device_id, req_token, challenge_type)
	nonempty_string("pair_cancel", "device_id", device_id)
	local t = req_token_arg("pair_cancel", req_token)
	return put("pair_cancel", PATHS.PAIR_CANCEL, {
		DEVICE_ID = device_id,
		CHALLENGE_TYPE = challenge_arg("pair_cancel", challenge_type),
		RESPONSE_VALUE = "1111",
		PAIRING_REQ_TOKEN = t,
	}, { auth = false })
end

-- HTTP headers for a descriptor: JSON content type always (R§1.3); the token
-- in AUTH (the whole value, no "Bearer") when the request needs it and one is
-- held.
function proto.headers(desc, token)
	local h = { ["Content-Type"] = "application/json" }
	if desc and desc.auth and type(token) == "string" and token ~= "" then
		h.AUTH = token
	end
	return h
end

-- "https://host:port/path". An IPv6 literal is bracketed; port defaults to
-- 7345. Raises on a host with a scheme, a path or spaces in it.
function proto.url(host, port, path)
	if type(host) ~= "string" or host == "" or string.find(host, "[/%s@?#]") then
		error("proto.url: host must be a bare address or name", 2)
	end
	if string.find(host, ":", 1, true) and not string.find(host, "^%[") then
		host = "[" .. host .. "]"
	end
	local p = port == nil and proto.DEFAULT_PORT or num.finite(port)
	if p == nil or p ~= math.floor(p) or p < 1 or p > 65535 then
		error("proto.url: port must be 1..65535", 2)
	end
	path = path or "/"
	if string.sub(path, 1, 1) ~= "/" then
		path = "/" .. path
	end
	return string.format("https://%s:%d%s", host, p, path)
end

-- Answers -----------------------------------------------------------------------

-- A field of a decoded object by name, in any case: keys come in mixed case
-- across firmware (R§1.4).
local function field(t, name)
	if type(t) ~= "table" then
		return nil
	end
	local v = t[name]
	if v ~= nil then
		return v
	end
	v = t[string.lower(name)]
	if v ~= nil then
		return v
	end
	for k, x in pairs(t) do
		if type(k) == "string" and string.upper(k) == name then
			return x
		end
	end
	return nil
end

-- JSON null arrives as an empty table from C4:JsonDecode by default, or as a
-- lightuserdata with decodeNull (API 12_json/_1-c4json-null.md,
-- _3-JsonDecode.md); both read as nil here.
local function present(v)
	if v == nil or type(v) == "userdata" or (type(v) == "table" and next(v) == nil) then
		return nil
	end
	return v
end

local function text(v)
	v = present(v)
	if type(v) == "string" then
		return v
	elseif type(v) == "number" then
		return tostring(v)
	end
	return nil
end

-- text(), with an empty string read as absent (an input the user never
-- renamed has VALUE.NAME "", R§5).
local function label_text(v)
	local s = text(v)
	if s == "" then
		return nil
	end
	return s
end

local function default_decode(body)
	if C4 == nil or type(C4.JsonDecode) ~= "function" then
		error("proto.classify: no JSON decoder (pass one, or run where C4:JsonDecode exists)", 0)
	end
	return C4:JsonDecode(body, true)
end

local RESULT_KINDS = {
	SUCCESS = "ok",
	REQUIRES_PAIRING = "requires_pairing",
	BLOCKED = "blocked",
	BUSY = "busy",
	ABORTED = "busy",
	INVALID_PARAMETER = "invalid",
	VALUE_OUT_OF_RANGE = "invalid",
	READ_ONLY_ERROR = "invalid",
	PROXY_ERROR = "invalid",
	TYPE_ERROR = "invalid",
	HASHVAL_ERROR = "hashval",
	INVALID_HASHVAL = "hashval",
	URI_NOT_FOUND = "not_found",
	PAIRING_DENIED = "pairing_denied",
	CHALLENGE_INCORRECT = "pairing_denied",
	INVALID_PIN = "pairing_denied",
	MAX_CHALLENGES_EXCEEDED = "max_challenges",
	TOO_MANY_PAIRED_DEVICES = "too_many_paired",
}
proto.RESULT_KINDS = RESULT_KINDS

-- Read an answer: the HTTP status code, the body text and an optional JSON
-- decoder (decode(text) -> value; it may also return nil and a message, or
-- raise). Without one, C4:JsonDecode is used, looked up at call time.
--
-- result = { ok, kind, code, status = STATUS.RESULT, detail = STATUS.DETAIL
--   (or "HTTP <code>" when there is no envelope), items = ITEMS (always a
--   list), item = ITEM or nil, uri = URI }.
-- kind, in this order (R§1.3-1.5):
--   401/403 (any body)       -> requires_pairing (newer sets answer a
--                               replaced token with a bare 403, R§1.3)
--   404 (any body)           -> not_found (route absent on this firmware)
--   500..599                 -> failure
--   200..299 not a JSON object, or no STATUS -> bad_json
--   200..299 by STATUS.RESULT (any case): SUCCESS ok; REQUIRES_PAIRING
--     requires_pairing; BLOCKED blocked; BUSY, ABORTED busy;
--     INVALID_PARAMETER, VALUE_OUT_OF_RANGE, READ_ONLY_ERROR, PROXY_ERROR,
--     TYPE_ERROR invalid; HASHVAL_ERROR, INVALID_HASHVAL hashval;
--     URI_NOT_FOUND not_found; PAIRING_DENIED, CHALLENGE_INCORRECT,
--     INVALID_PIN pairing_denied; MAX_CHALLENGES_EXCEEDED max_challenges;
--     TOO_MANY_PAIRED_DEVICES too_many_paired; FAILURE and anything else
--     failure
--   anything else (no code, 1xx, 3xx, other 4xx) -> http_error
function proto.classify(code, body, decode)
	code = tonumber(code)
	local json
	if type(body) == "string" and string.find(body, "^%s*[{%[]") then
		local ok, value = pcall(decode or default_decode, body)
		if ok and type(value) == "table" then
			json = value
		end
	end
	local status = json and present(field(json, "STATUS"))
	local result = {
		ok = false,
		code = code,
		status = status and text(field(status, "RESULT")) or nil,
		detail = status and text(field(status, "DETAIL")) or nil,
		items = {},
		item = nil,
		uri = json and text(field(json, "URI")) or nil,
	}
	if json then
		local items = present(field(json, "ITEMS"))
		if type(items) == "table" then
			result.items = items
		end
		local item = present(field(json, "ITEM"))
		if type(item) == "table" then
			result.item = item
		end
	end
	if not status and code then
		result.detail = "HTTP " .. code
	end

	if code == 401 or code == 403 then
		result.kind = "requires_pairing"
	elseif code == 404 then
		result.kind = "not_found"
	elseif code and code >= 500 and code <= 599 then
		result.kind = "failure"
	elseif code and code >= 200 and code <= 299 then
		if not status then
			result.kind = "bad_json"
		else
			result.kind = RESULT_KINDS[string.upper(result.status or "")] or "failure"
		end
	else
		result.kind = "http_error"
	end
	result.ok = result.kind == "ok"
	return result
end

-- The first item of an answer: ITEMS[1], or ITEM for the answers that carry
-- one item (pairing, /app/current, the flat volume reads; R§1.4).
local function first_item(result)
	if type(result) ~= "table" then
		return nil
	end
	local items = result.items
	if type(items) == "table" and type(items[1]) == "table" then
		return items[1]
	end
	if type(result.item) == "table" then
		return result.item
	end
	return nil
end

-- ITEMS[1].VALUE (or ITEM.VALUE), nil when absent or null.
function proto.value_of(result)
	return present(field(first_item(result), "VALUE"))
end

-- ITEMS[1].HASHVAL (or ITEM.HASHVAL) as a number, or nil.
function proto.hashval_of(result)
	local h = num.finite(present(field(first_item(result), "HASHVAL")))
	if h == nil or h ~= math.floor(h) then
		return nil
	end
	return h
end

local function string_list(v)
	local out = {}
	if type(v) == "table" then
		for _, x in ipairs(v) do
			local s = text(x)
			if s then
				out[#out + 1] = s
			end
		end
	end
	return out
end

-- The unauthenticated deviceinfo (R§0, R§9.1), or nil when the answer is not
-- a successful one. Field names are the contract's, plus settings_root,
-- device_type and scpl_capabilities (present on 2021+ sets only, R§10: the
-- era test). serial and diid identify the set for good: keep them out of logs.
function proto.parse_device_info(result)
	if type(result) ~= "table" or not result.ok then
		return nil
	end
	local value = proto.value_of(result)
	if type(value) ~= "table" then
		return nil
	end
	local si = present(field(value, "SYSTEM_INFO"))
	if type(si) ~= "table" then
		si = {}
	end
	local caps = present(field(value, "CAPABILITIES"))
	local scpl = present(field(value, "SCPL_CAPABILITIES"))
	return {
		model = text(field(value, "MODEL_NAME")) or text(field(si, "MODEL_NAME")),
		serial = text(field(si, "SERIAL_NUMBER")),
		diid = text(field(si, "DIID")),
		firmware = text(field(si, "VERSION")),
		api_version = text(field(value, "API_VERSION")),
		cast_name = text(field(value, "CAST_NAME")),
		inputs = string_list(present(field(value, "INPUTS"))),
		picture_modes = string_list(present(field(value, "SYSTEM_PICTURE_MODES"))),
		series = text(field(si, "SERIES")),
		size = num.finite(present(field(si, "SIZE"))),
		capabilities = type(caps) == "table" and caps or {},
		settings_root = text(field(value, "SETTINGS_ROOT")),
		device_type = num.finite(present(field(si, "DEVICE_TYPE"))),
		scpl_capabilities = type(scpl) == "table" and scpl or nil,
	}
end

-- Children of the devices menu that are not inputs.
local NOT_INPUTS = { current_input = true, current_inputs = true, name_input = true }

local function flag(v)
	v = present(v)
	if type(v) == "boolean" then
		return v
	end
	return type(v) == "string" and string.upper(v) == "TRUE"
end

-- The input list from name_input (R§5): ordered { cname, name, label,
-- hidden, readonly }, label being the user's name for the input and falling
-- back to the fixed name. Hidden inputs are listed too (selecting one fails,
-- R§11.4). Also reads the `devices` menu of newer firmware, skipping its
-- submenus and its current_input entries. {} when the answer is not a
-- successful one.
function proto.parse_inputs(result)
	local out = {}
	if type(result) ~= "table" or not result.ok or type(result.items) ~= "table" then
		return out
	end
	for _, item in ipairs(result.items) do
		local cname = type(item) == "table" and text(field(item, "CNAME"))
		local kind = cname and (text(field(item, "TYPE")) or "") or ""
		if cname and not NOT_INPUTS[string.lower(cname)] and not string.find(string.upper(kind), "^T_MENU") then
			local name = text(field(item, "NAME")) or cname
			local value = present(field(item, "VALUE"))
			local label = (type(value) == "table"
				and (label_text(field(value, "NAME")) or label_text(field(value, "CUSTOM_NAME"))))
				or label_text(field(item, "CUSTOM_NAME"))
			out[#out + 1] = {
				cname = cname,
				name = name,
				label = label or name,
				hidden = flag(field(item, "HIDDEN")),
				readonly = flag(field(item, "READONLY")),
			}
		end
	end
	return out
end

local function squash(s)
	return string.lower(string.gsub(s, "[^%w]", ""))
end

-- The current input as a CNAME. current_input's VALUE is the input's fixed
-- name ("HDMI-1"), not its CNAME, and reads "CAST" or "SMARTCAST" for the app
-- input (R§5). With `inputs` (from parse_inputs) the name is matched against
-- their names, CNAMEs and labels; without, or with no match, it is folded the
-- way the fixed names relate to the CNAMEs ("HDMI-1" -> "hdmi1"). Returns
-- cname, raw value; nil when the answer has no value. Not in the contract's
-- list; the poller's state holds CNAMEs, so it is added here.
function proto.parse_current_input(result, inputs)
	if type(result) ~= "table" or not result.ok then
		return nil
	end
	local raw = text(proto.value_of(result))
	if not raw then
		return nil
	end
	local s = squash(raw)
	if s == "smartcast" then
		s = "cast"
	end
	if type(inputs) == "table" then
		for _, input in ipairs(inputs) do
			if type(input) == "table" and input.cname and (squash(input.cname) == s
				or (input.name and squash(input.name) == s) or (input.label and squash(input.label) == s)) then
				return input.cname, raw
			end
		end
	end
	return s, raw
end

-- Power from power_mode: true (1, on), false (0, standby), nil otherwise.
function proto.parse_power(result)
	if type(result) ~= "table" or not result.ok then
		return nil
	end
	local v = num.finite(proto.value_of(result))
	if v == 1 then
		return true
	elseif v == 0 then
		return false
	end
	return nil
end

-- Volume 0..100 from the menu leaf (VALUE a number) or the flat read (VALUE
-- {LEVEL, MUTE}, R§6); nil otherwise. Not in the contract's list.
function proto.parse_volume(result)
	if type(result) ~= "table" or not result.ok then
		return nil
	end
	local v = proto.value_of(result)
	if type(v) == "table" then
		v = present(field(v, "LEVEL"))
	end
	v = num.finite(v)
	if v == nil then
		return nil
	end
	return math.floor(num.clamp(v, 0, 100) + 0.5)
end

-- Mute from the menu leaf ("On"/"Off", R§6) or a flat read (a boolean, or
-- {LEVEL, MUTE}); nil otherwise. Not in the contract's list.
function proto.parse_mute(result)
	if type(result) ~= "table" or not result.ok then
		return nil
	end
	local v = proto.value_of(result)
	if type(v) == "table" then
		v = present(field(v, "MUTE"))
	end
	if type(v) == "boolean" then
		return v
	end
	if type(v) == "string" then
		local u = string.upper(v)
		if u == "ON" or u == "TRUE" then
			return true
		elseif u == "OFF" or u == "FALSE" then
			return false
		end
	end
	return nil
end

-- The running app from /app/current: { name_space, app_id, message } or nil
-- when nothing runs (VALUE null or absent) or when the TV reports a physical
-- input as an app (NAME_SPACE 8, R§7). vz.apps.lookup gives its name.
function proto.parse_current_app(result)
	if type(result) ~= "table" or not result.ok then
		return nil
	end
	local v = proto.value_of(result)
	if type(v) ~= "table" then
		return nil
	end
	local ns = num.finite(present(field(v, "NAME_SPACE")))
	local app_id = text(field(v, "APP_ID"))
	if ns == nil or app_id == nil or ns == apps.NS_INPUT then
		return nil
	end
	return { name_space = ns, app_id = app_id, message = text(field(v, "MESSAGE")) }
end

-- The pairing answers' ITEM (R§2): { challenge_type, req_token } after
-- pair_start, { token } after pair_finish; nil when the answer is not a
-- successful one. The token is a secret: keep it out of logs. Not in the
-- contract's list.
function proto.parse_pairing(result)
	if type(result) ~= "table" or not result.ok then
		return nil
	end
	local item = first_item(result)
	if type(item) ~= "table" then
		return nil
	end
	return {
		challenge_type = num.finite(present(field(item, "CHALLENGE_TYPE"))),
		req_token = num.finite(present(field(item, "PAIRING_REQ_TOKEN"))),
		token = text(field(item, "AUTH_TOKEN")),
	}
end

return proto
