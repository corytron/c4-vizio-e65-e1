-- The network parsers under fuzz (#37, docs/gpu-tools-design.md section 2):
-- one input in, every parser that reads it run under a guard, one verdict
-- out. tests/fuzz/run_parsers.lua feeds it the inputs of the GPU toolkit's
-- vzfuzz (tools/fuzz_parsers.sh); tests/spec/fuzz_corpus_spec.lua replays
-- the committed corpus (tests/fixtures/fuzz_corpus.lua) through it in CI.
--
-- An input is a record { data = <bytes>, mode = 0..255, code = 0..65535 }
-- of one family:
--   mdns  data is one UDP datagram. It goes to vz/mdns.lua's read (the
--         parse and the candidates), to a second common/mdns.lua instance
--         with a sweep (which may only narrow the addresses), and to a
--         window, the path vz/discovery.lua takes: window(code) wanting the
--         placeholder DIID, take(data, sender) with the sender `mode` names
--         (SENDERS: none as on OS 3.x, a usable one, an internet one, noise),
--         then the same datagram again, which must add nothing. hints() of
--         every candidate and row.
--   json  data is an HTTP body and code its status (0: none). The driver
--         does not decode JSON itself: on the controller C4:JsonDecode does
--         (vz/proto.lua default_decode), so the body is decoded first,
--         outside the guard, by dkjson standing in for Director's decoder,
--         with JSON null spelled as `mode` says (NULLS: the lightuserdata of
--         decodeNull, an empty table as C4:JsonDecode's default, or absent).
--         What is fuzzed is what the driver does with the decoded tables:
--         proto.classify with that decoder, every proto.parse_*, value_of
--         and hashval_of, vz.inputs' checks and texts on the lists, the
--         app lookup, and identity.http_identify's whole answer path through
--         a fake transfer (the unauthenticated identity check, where
--         classify finds C4:JsonDecode and asks for decodeNull, as on the
--         controller).
--
-- The guard: debug.sethook with an instruction count. An input may run
-- BASE_BUDGET plus PER_BYTE instructions per byte of its data; past that,
-- or past WALL_S seconds by the clock, it is a hang. The hook keeps raising
-- once the budget is spent, so a parser's own pcall cannot swallow it for
-- good. A count hook does not see time spent inside one C function
-- (string.find, gsub), so an input slower than SLOW_S seconds in all is a
-- finding too.
--
-- harness.new(opts) -> h   opts.base, opts.per_byte override the budget
-- h:run(family, rec, features) -> verdict
--   verdict.status   "ok", or a finding: "raised" (an error escaped a
--                    parser), "hang", "slow", "internal" (a parser's own
--                    pcall caught an error it did not raise on purpose: the
--                    refusal "not parsed: ..." or "not linked: ..." of
--                    common/mdns.lua, a failed identity check that "could
--                    not be read"), "invariant" (an answer outside what the
--                    parser's header promises)
--   verdict.outcome  a short text of what the parsers made of the input
--                    (refused and why, the kind, which parsers answered),
--                    digits folded: what the corpus spec compares
--   verdict.accepted true when the family's first parser took the input
--                    (mDNS candidates; a classify kind of "ok")
--   verdict.err, verdict.trace   the error and the stack of a finding
--   verdict.notes    texts of what is odd but no finding (a list, maybe
--                    empty): the run counts them apart
--   verdict.instr    instructions counted (in steps of STEP)
--   verdict.features with `features` (a table): the lines and line pairs
--                    of src/ the input ran, as numbers, added to that table
-- harness.minimise(data, keep, max_runs) -> data, runs   ddmin over bytes
-- harness.norm(text), harness.hex(bytes), harness.unhex(text)
-- harness.read_records(path) -> iterator of records (the toolkit's file:
--   [u32 BE length][u8 mode][u16 BE code][data], repeated)

local json = require("dkjson")
local proto = require("vz.proto")
local vzmdns = require("vz.mdns")
local common_mdns = require("common.mdns")
local identity = require("vz.identity")
local inputs = require("vz.inputs")
local apps = require("vz.apps")

local harness = {}

harness.STEP = 1000 -- instructions between two calls of the count hook
harness.BASE_BUDGET = 5000000
harness.PER_BYTE = 2000
harness.WALL_S = 10
harness.SLOW_S = 2
harness.HANG = "fuzz harness: instruction budget spent"

-- The placeholder DIID (docs/scaffold-design.md section 2), lower case as a
-- window wants it.
harness.DIID = "00000000-0000-4000-8000-0000000000b1"

-- Senders, by mode % 5. Addresses outside the placeholders are put together
-- from their octets (the secrets check, .gitleaks.toml).
local function dotted(...)
	return table.concat({ ... }, ".")
end
harness.SENDERS = { [0] = false, "10.0.2.160", dotted(8, 8, 8, 8), "not an address", "192.0.2.7" }

-- JSON null, by mode % 3: C4:JsonDecode with decodeNull gives a
-- lightuserdata (a userdata stands in for it here), without it an empty
-- table (API 12_json/_3-JsonDecode.md); the third spelling leaves the key
-- out, as a decoder that drops nulls would.
local NULL_USERDATA = newproxy(false)
harness.NULLS = { [0] = "userdata", "empty table", "absent" }

local function null_value(null_mode)
	if null_mode == 0 then
		return NULL_USERDATA
	elseif null_mode == 1 then
		return {}
	end
	return nil
end

-- dkjson as C4:JsonDecode: plain tables (no metatables), the null asked
-- for; an error is raised (Director raises on invalid JSON, or answers nil
-- and a message: classify takes both).
local function decode_with(text, null_mode)
	local value, _, err = json.decode(text, 1, null_value(null_mode), nil, nil)
	if value == nil and err then
		error(err, 0)
	end
	return value
end

function harness.norm(text)
	local s = tostring(text)
	s = s:gsub("0x%x+", "0x#")
	s = s:gsub("%d+", "#")
	s = s:gsub("[%c|]", " ")
	if #s > 80 then
		s = s:sub(1, 80)
	end
	return s
end

function harness.hex(s)
	return (s:gsub(".", function(c)
		return string.format("%02x", c:byte())
	end))
end

function harness.unhex(h)
	return (h:gsub("%x%x", function(x)
		return string.char(tonumber(x, 16))
	end))
end

-- Findings raised by the checks below: tables, so the guard tells them from
-- a parser's own error.
local function want(cond, what)
	if not cond then
		error({ invariant = what }, 0)
	end
end

local function internal(what)
	error({ internal = what }, 0)
end

-- Odd but no finding: noted in the verdict, the run goes on.
local notes
local function note(cond, what)
	if not cond and notes then
		notes[#notes + 1] = what
	end
end

local function whole(v, lo, hi)
	return type(v) == "number" and v == v and v == math.floor(v) and v >= lo and v <= hi
end

local function finite(v)
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- A peer's text as identity.clean leaves it: 1 to max bytes, no control
-- character, no blank at either end.
local function clean_text(v, max)
	return v == nil or (type(v) == "string" and #v >= 1 and #v <= max and not v:find("%c")
		and not v:find("^%s") and not v:find("%s$"))
end

local function mac_text(v)
	return v == nil or (type(v) == "string" and v:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") ~= nil
		and v == v:upper() and v ~= "00:00:00:00:00:00" and v ~= "FF:FF:FF:FF:FF:FF")
end

local function string_list(t)
	if type(t) ~= "table" then
		return false
	end
	local n = 0
	for k, v in pairs(t) do
		n = n + 1
		if type(k) ~= "number" or type(v) ~= "string" then
			return false
		end
	end
	return n == #t
end

-- mDNS --------------------------------------------------------------------------

-- A refusal that is a Lua error a parser's own pcall caught: common/mdns.lua
-- writes "not parsed: " before an error that is not one of its own fail()s,
-- and "not linked: " before an error of candidates().
local function mdns_refusal(why)
	want(type(why) == "string" and why ~= "", "a refusal without a reason")
	if why:find("^not parsed: ") or why:find("^not linked: ") then
		internal(why)
	end
end

-- The candidates of the second instance: the sweep below searches the
-- placeholder network only, link-local always kept (common/mdns.lua
-- usable_address).
local SWEEP = common_mdns.new({
	service = "_viziocast._tcp",
	txt = { id = "did", model = "mdl", name = "name", eth = "eth", wifi = "wifi", hsp = "hsp", pwr = "pwr" },
	normalise_id = identity.normalise_diid,
	sweep = {
		searchable = function(ip)
			return ip:find("^10%.0%.2%.") ~= nil
		end,
	},
})

local function check_hints(h)
	want(type(h) == "table", "hints: not a table")
	want(h.diid == nil or (type(h.diid) == "string" and #h.diid <= identity.ID_MAX and h.diid == h.diid:lower()
		and h.diid:match("^[\33-\126]+$") ~= nil), "hints: diid")
	want(clean_text(h.model, identity.TEXT_MAX), "hints: model")
	want(clean_text(h.cast_name, identity.TEXT_MAX), "hints: cast_name")
	want(clean_text(h.pwr, 8), "hints: pwr")
	want(clean_text(h.instance, 128), "hints: instance")
	want(mac_text(h.mac_eth) and mac_text(h.mac_wifi), "hints: a MAC")
	want(h.port == nil or whole(h.port, 1, 65535), "hints: port")
end

local function check_ips(ips)
	want(type(ips) == "table", "ips: not a list")
	for _, ip in ipairs(ips) do
		want(type(ip) == "string" and vzmdns.usable_address(ip), "an address no candidate may have")
	end
end

local function check_candidate(c)
	want(type(c) == "table" and type(c.instance) == "string", "a candidate without its instance")
	want(c.raw_id == nil or type(c.raw_id) == "string", "candidate raw_id")
	want(c.id == identity.normalise_diid(c.raw_id), "candidate id is not its raw_id normalised")
	want(c.host == nil or type(c.host) == "string", "candidate host")
	want(c.port == nil or whole(c.port, 0, 65535), "candidate port")
	check_ips(c.ips)
	want(c.ip == c.ips[1], "candidate ip is not its first address")
	for _, field in ipairs(vzmdns.FIELDS) do
		local v = c[field]
		want(v == nil or (type(v) == "string" and v ~= ""), "candidate TXT field " .. field)
	end
end

local function check_row(row, sender)
	want(type(row) == "table", "a window row that is no table")
	want(type(row.ip) == "string" and vzmdns.usable_address(row.ip), "a window row at an unusable address")
	want(row.via == "a" or (row.via == "from" and row.ip == sender), "a window row's via")
	want(row.id == nil or type(row.id) == "string", "a window row's id")
end

local function run_mdns(rec)
	local data = rec.data
	local cands, msg = vzmdns.read(data)
	local parts = {}
	if cands == nil then
		mdns_refusal(msg)
		parts[1] = "refused:" .. harness.norm(msg)
	else
		want(type(cands) == "table" and type(msg) == "table", "read: candidates without the message")
		want(msg.response == true and msg.opcode == 0, "read: took a query or another opcode")
		local with_ip = 0
		for _, c in ipairs(cands) do
			check_candidate(c)
			check_hints(vzmdns.hints(c))
			if c.ip then
				with_ip = with_ip + 1
			end
		end
		parts[1] = "cands:" .. #cands .. ":" .. with_ip
	end
	-- A sweep narrows the usable addresses and never adds a candidate. It
	-- can give a candidate an address the instance without it does not:
	-- with no SRV target's A record, the "one address in the message"
	-- fallback counts the addresses the sweep keeps (vz/mdns.lua has no
	-- sweep, so the driver never meets it): a note, not a finding.
	local swept = SWEEP.read(data)
	if cands == nil then
		want(swept == nil, "the sweep instance took what vz.mdns refused")
	else
		want(type(swept) == "table" and #swept == #cands, "the sweep instance found other candidates")
		for i, c in ipairs(swept) do
			check_ips(c.ips)
			local allowed = {}
			for _, ip in ipairs(cands[i].ips) do
				allowed[ip] = true
			end
			for _, ip in ipairs(c.ips) do
				want(SWEEP.usable_address(ip), "the sweep instance kept an address it may not search")
				note(allowed[ip], "sweep fallback: an address the instance without a sweep did not give")
			end
		end
	end
	-- The window, as vz/discovery.lua uses it.
	local sender = harness.SENDERS[rec.mode % 5] or nil
	local w = vzmdns.window(rec.code)
	w:want(harness.DIID)
	local added, why = w:take(data, sender)
	if added == nil then
		mdns_refusal(why)
		-- "w:=": the window refused for the reason read gave.
		local text = harness.norm(why)
		parts[2] = (parts[1] == "refused:" .. text) and "w:=" or "w:" .. text
	else
		want(type(added) == "table", "take: no list")
		for _, row in ipairs(added) do
			check_row(row, sender)
			check_hints(vzmdns.hints(row))
		end
		local again = w:take(data, sender)
		want(type(again) == "table" and #again == 0, "the same datagram twice added rows")
		parts[2] = "w:" .. #added
	end
	return table.concat(parts, "|"), cands ~= nil
end

-- JSON ----------------------------------------------------------------------------

local KINDS = {
	ok = true, requires_pairing = true, blocked = true, busy = true, invalid = true, hashval = true,
	not_found = true, pairing_denied = true, max_challenges = true, too_many_paired = true, failure = true,
	bad_json = true, http_error = true,
}

-- A TV list in the shape parse_inputs gives, for parse_current_input.
local FIXED_INPUTS = {
	{ cname = "hdmi1", name = "HDMI-1", label = "Apple TV" },
	{ cname = "cast", name = "CAST", label = "CAST" },
}

local BINDINGS = { 1000, 1001, 1002, 1003, 1004, 3004, 999, "1001" }

local function check_result(r, code)
	want(type(r) == "table", "classify: not a table")
	want(KINDS[r.kind] == true, "classify: an unknown kind")
	want(r.ok == (r.kind == "ok"), "classify: ok and kind disagree")
	want(type(r.items) == "table", "classify: items is not a table")
	want(r.item == nil or type(r.item) == "table", "classify: item")
	for _, k in ipairs({ "status", "detail", "uri" }) do
		want(r[k] == nil or type(r[k]) == "string", "classify: " .. k)
	end
	want(r.code == tonumber(code), "classify: code")
end

local function check_info(info, r)
	if info == nil then
		return
	end
	want(r.ok and type(info) == "table", "parse_device_info: a table for an answer that is not ok")
	for _, k in ipairs({ "model", "serial", "diid", "firmware", "api_version", "cast_name", "series",
		"settings_root" }) do
		want(info[k] == nil or type(info[k]) == "string", "parse_device_info: " .. k)
	end
	want(string_list(info.inputs) and string_list(info.picture_modes), "parse_device_info: a list")
	want(info.size == nil or finite(info.size), "parse_device_info: size")
	want(info.device_type == nil or finite(info.device_type), "parse_device_info: device_type")
	want(type(info.capabilities) == "table", "parse_device_info: capabilities")
	want(info.scpl_capabilities == nil or type(info.scpl_capabilities) == "table", "parse_device_info: scpl")
end

local function check_inputs(list, r)
	want(type(list) == "table", "parse_inputs: not a list")
	want(r.ok or #list == 0, "parse_inputs: inputs from an answer that is not ok")
	for _, e in ipairs(list) do
		want(type(e) == "table" and type(e.cname) == "string" and type(e.name) == "string"
			and type(e.label) == "string" and type(e.hidden) == "boolean" and type(e.readonly) == "boolean",
			"parse_inputs: an entry")
	end
end

local function check_current(cname, raw)
	want((cname == nil and raw == nil) or (type(cname) == "string" and type(raw) == "string"),
		"parse_current_input: cname and raw")
end

local function check_input_texts(list, info, cname)
	for _, binding in ipairs(BINDINGS) do
		for _, tv_list in ipairs({ list, info and info.inputs or false }) do
			if tv_list then
				local c, reason, detail = inputs.check(binding, tv_list)
				want((type(c) == "string" and reason == nil) or (c == nil and type(reason) == "string"),
					"inputs.check")
				if reason then
					want(type(inputs.reason_text(reason, binding, detail)) == "string", "inputs.reason_text")
				end
			end
		end
	end
	local text = inputs.describe(cname or "hdmi1", list)
	want(type(text) == "string", "inputs.describe")
	want(type(inputs.label(cname)) == "string", "inputs.label")
end

-- identity.http_identify through a transfer that answers at once with this
-- record, C4:JsonDecode being the harness's decoder for the record's body.
local function fake_transfer(code, body)
	local t = {}
	function t.SetOptions()
	end
	function t:OnDone(fn)
		self.on_done = fn
	end
	function t:Get(url, headers)
		self.url, self.headers = url, headers
		self.on_done(self, { { code = code, body = body, headers = {} } }, 0, nil)
	end
	return t
end

local function run_identify(rec, decoder_for)
	local saved = rawget(_G, "C4")
	rawset(_G, "C4", {
		JsonDecode = function(_, text, decode_null)
			return decoder_for(decode_null and 0 or 1)(text)
		end,
	})
	local calls, item, why, kind = 0, nil, nil, nil
	local ok, err = pcall(function()
		identity.http_identify({
			proto = proto,
			url_factory = function()
				return fake_transfer(rec.code ~= 0 and rec.code or nil, rec.data)
			end,
		})("10.0.2.160", identity.API_PORT, function(a, b, c)
			calls = calls + 1
			item, why, kind = a, b, c
		end)
	end)
	rawset(_G, "C4", saved)
	if not ok then
		error(err, 0)
	end
	want(calls == 1, "http_identify: done called " .. calls .. " times")
	if item ~= nil then
		want(type(item) == "table" and type(item.serial) == "string"
			and item.serial == identity.normalise_serial(item.serial), "http_identify: an item without a serial")
		want(item.diid == nil or item.diid == identity.normalise_diid(item.diid), "http_identify: diid")
		for _, k in ipairs({ "model", "cast_name", "firmware", "api_version" }) do
			want(clean_text(item[k], identity.TEXT_MAX), "http_identify: " .. k)
		end
		want(type(identity.record(item)) == "table", "identity.record of an item")
		want(type(identity.label(item)) == "string", "identity.label")
		return "item"
	end
	want(type(why) == "string" and (kind == "not_tv" or kind == "unreachable"), "http_identify: why and kind")
	if why:find("^the answer could not be read") or why:find("^the check could not start") then
		internal("http_identify: " .. why)
	end
	return kind .. ":" .. harness.norm(why)
end

local function run_json(rec, decoder_for)
	local code = rec.code ~= 0 and rec.code or nil
	local null_mode = rec.mode % 3
	local r = proto.classify(code, rec.data, decoder_for(null_mode))
	check_result(r, code)
	local flags = {}
	local function flag(letter, v)
		if v ~= nil then
			flags[#flags + 1] = letter
		end
	end
	proto.value_of(r)
	local h = proto.hashval_of(r)
	want(h == nil or (finite(h) and h == math.floor(h)), "hashval_of")
	flag("h", h)
	local info = proto.parse_device_info(r)
	check_info(info, r)
	flag("d", info)
	local list = proto.parse_inputs(r)
	check_inputs(list, r)
	flag("i", list[1])
	local cname, raw = proto.parse_current_input(r)
	check_current(cname, raw)
	flag("c", cname)
	local cname2, raw2 = proto.parse_current_input(r, list)
	check_current(cname2, raw2)
	check_current(proto.parse_current_input(r, FIXED_INPUTS))
	if info then
		check_current(proto.parse_current_input(r, info.inputs))
	end
	local power = proto.parse_power(r)
	want(power == nil or type(power) == "boolean", "parse_power")
	flag("p", power)
	local volume = proto.parse_volume(r)
	want(volume == nil or whole(volume, 0, 100), "parse_volume")
	flag("v", volume)
	local mute = proto.parse_mute(r)
	want(mute == nil or type(mute) == "boolean", "parse_mute")
	flag("m", mute)
	local app = proto.parse_current_app(r)
	if app ~= nil then
		want(type(app) == "table" and finite(app.name_space) and app.name_space ~= apps.NS_INPUT
			and type(app.app_id) == "string" and (app.message == nil or type(app.message) == "string"),
			"parse_current_app")
		local name = apps.lookup(app)
		want(name == nil or type(name) == "string", "apps.lookup")
	end
	flag("a", app)
	local pairing = proto.parse_pairing(r)
	if pairing ~= nil then
		want(type(pairing) == "table" and (pairing.challenge_type == nil or finite(pairing.challenge_type))
			and (pairing.req_token == nil or finite(pairing.req_token))
			and (pairing.token == nil or type(pairing.token) == "string"), "parse_pairing")
	end
	flag("P", pairing)
	check_input_texts(list, info, cname2)
	local id = run_identify(rec, decoder_for)
	return r.kind .. ":" .. table.concat(flags) .. "|id:" .. id, r.ok
end

-- The guard -------------------------------------------------------------------------

-- Feature ids: a number per line of a file under src/ (file id * 10^4 +
-- line: FILE_IDS, else 100 plus a hash of the path, below 1000) and one per
-- pair of lines run one after the other (first * 10^7 + second, below 2^53).
local FILE_IDS = {}
for i, path in ipairs({ "common/mdns.lua", "common/num.lua", "vizio_e65_e1/vz/mdns.lua",
	"vizio_e65_e1/vz/proto.lua", "vizio_e65_e1/vz/identity.lua", "vizio_e65_e1/vz/inputs.lua",
	"vizio_e65_e1/vz/apps.lua", "vizio_e65_e1/vz/keys.lua" }) do
	FILE_IDS[path] = i
end

local function file_id(source)
	local path = source:match("src/(.-)$")
	if not path then
		return false
	end
	local id = FILE_IDS[path]
	if not id then
		id = 0
		for i = 1, #path do
			id = (id * 31 + path:byte(i)) % 899
		end
		id = 100 + id
	end
	return id
end

local function make_hook(state)
	local getinfo, clock = debug.getinfo, os.clock
	local ticks = 0
	local sources = state.sources
	return function(event, line)
		if event == "count" then
			state.count = state.count + harness.STEP
			ticks = ticks + 1
			if state.count > state.budget or (ticks % 64 == 0 and clock() - state.t0 > harness.WALL_S) then
				state.hung = true
				error(harness.HANG, 0)
			end
			return
		end
		local src = getinfo(2, "S").source
		local id = sources[src]
		if id == nil then
			id = file_id(src)
			sources[src] = id
		end
		if id then
			local f = id * 10000 + line
			local features = state.features
			features[f] = true
			if state.prev then
				features[state.prev * 10000000 + f] = true
			end
			state.prev = f
		end
	end
end

local Harness = {}
Harness.__index = Harness

function harness.new(opts)
	opts = opts or {}
	return setmetatable({
		base = opts.base or harness.BASE_BUDGET,
		per_byte = opts.per_byte or harness.PER_BYTE,
		sources = {},
	}, Harness)
end

-- The runner of each family: function(rec, decoder_for) -> outcome,
-- accepted (exposed so the spec can check the guard with runners of its own).
harness.RUNNERS = { mdns = run_mdns, json = run_json }

function Harness:run(family, rec, features)
	local runner = harness.RUNNERS[family]
	if not runner then
		error("fuzz harness: no family " .. tostring(family), 2)
	end
	local decoder_for
	if family == "json" then
		-- Decoded outside the guard: the decoder is Director's, not the
		-- driver's. Each null spelling the run asks for, once.
		local done = {}
		decoder_for = function(null_mode)
			return function(text)
				if text ~= rec.data then
					return decode_with(text, null_mode)
				end
				local d = done[null_mode]
				if not d then
					d = { pcall(decode_with, text, null_mode) }
					done[null_mode] = d
				end
				if d[1] then
					return d[2]
				end
				error(d[2], 0)
			end
		end
		local looks_json = rec.data:find("^%s*[{%[]") ~= nil
		if looks_json then
			pcall(decoder_for(rec.mode % 3), rec.data)
			if #rec.data <= identity.MAX_BODY then
				pcall(decoder_for(0), rec.data)
			end
		end
	end
	local state = {
		count = 0,
		budget = self.base + self.per_byte * #rec.data,
		hung = false,
		t0 = os.clock(),
		features = features,
		sources = self.sources,
	}
	local saved_hook, saved_mask, saved_count = debug.gethook()
	local my_notes = {}
	notes = my_notes
	debug.sethook(make_hook(state), features and "l" or "", harness.STEP)
	local ok, outcome, accepted = xpcall(function()
		return runner(rec, decoder_for)
	end, function(e)
		debug.sethook()
		return { err = e, trace = debug.traceback("", 2) }
	end)
	debug.sethook()
	if saved_hook then
		debug.sethook(saved_hook, saved_mask, saved_count)
	end
	notes = nil
	local v = { instr = state.count, features = features, notes = my_notes }
	if state.hung then
		v.status, v.err = "hang", harness.HANG
		v.trace = (not ok and type(outcome) == "table") and outcome.trace or nil
	elseif not ok then
		local e = outcome.err
		v.trace = outcome.trace
		if type(e) == "table" and e.invariant then
			v.status, v.err = "invariant", e.invariant
		elseif type(e) == "table" and e.internal then
			v.status, v.err = "internal", e.internal
		elseif type(e) == "table" and e.mdns then
			v.status, v.err = "raised", "mdns: " .. tostring(e.mdns)
		else
			v.status, v.err = "raised", tostring(e)
		end
	elseif os.clock() - state.t0 > harness.SLOW_S then
		v.status, v.err, v.outcome, v.accepted = "slow", "slower than " .. harness.SLOW_S .. " s", outcome, accepted
	else
		v.status, v.outcome, v.accepted = "ok", outcome, accepted
	end
	return v
end

-- ddmin (Zeller) over the bytes of `data`: the smallest input it finds for
-- which keep(candidate) is still true, trying at most max_runs candidates.
-- The tail is cut first (most mutated inputs keep their finding in a
-- prefix).
function harness.minimise(data, keep, max_runs)
	max_runs = max_runs or 500
	local runs = 0
	local lo, hi = 0, #data
	while lo < hi and runs < max_runs do
		local mid = math.floor((lo + hi) / 2)
		runs = runs + 1
		if keep(data:sub(1, mid)) then
			hi = mid
		else
			lo = mid + 1
		end
	end
	data = data:sub(1, hi)
	local n = 2
	while #data >= 2 and runs < max_runs do
		local chunk = math.ceil(#data / n)
		local reduced = false
		for i = 0, n - 1 do
			local s, e = i * chunk + 1, math.min((i + 1) * chunk, #data)
			if s <= #data then
				runs = runs + 1
				local cand = data:sub(1, s - 1) .. data:sub(e + 1)
				if keep(cand) then
					data, reduced = cand, true
					n = math.max(n - 1, 2)
					break
				end
				if runs >= max_runs then
					break
				end
			end
		end
		if not reduced then
			if n >= #data then
				break
			end
			n = math.min(n * 2, #data)
		end
	end
	return data, runs
end

function harness.read_records(path)
	local f = assert(io.open(path, "rb"))
	local blob = f:read("*a")
	f:close()
	local pos, index = 1, 0
	return function()
		if pos > #blob then
			return nil
		end
		local a, b, c, d, mode, c1, c2 = blob:byte(pos, pos + 6)
		if not c2 then
			error("fuzz harness: a record header cut short in " .. path, 0)
		end
		local len = ((a * 256 + b) * 256 + c) * 256 + d
		local rec = { mode = mode, code = c1 * 256 + c2, data = blob:sub(pos + 7, pos + 6 + len) }
		pos = pos + 7 + len
		index = index + 1
		return index, rec
	end
end

return harness
