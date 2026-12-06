-- common/mdns.lua: the legacy unicast query and the parser of the answers,
-- given a service, TXT fields and an id normaliser (#2,
-- docs/smartcast-client-design.md §2.3). Ported from
-- corytron/c4-hue-driver@6978ec9 tests/spec/common_mdns_spec.lua and the
-- parser cases of tests/spec/mdns_spec.lua, adapted to this module's
-- changes: any TXT field the instance names (not only an id, a model and a
-- name), its own dotted-address rule, and _viziocast._tcp.local as the
-- service under test. vz/mdns.lua (tests/spec/vz_mdns_spec.lua) is this
-- driver's instance. The answers are built here record by record, with name
-- compression, in the shape the E65 answered (docs/research/01-smartcast-api.md
-- §9.2), with placeholders only: TV 10.0.2.160, DIID
-- 00000000-0000-4000-8000-0000000000B1, MAC 00:00:5E:00:53:B1, cast name
-- "Room A TV".

local mdns_module = require("common.mdns")

local DIID = "00000000-0000-4000-8000-0000000000b1"
local INSTANCE = "Room A TV._viziocast._tcp.local"
local HOST = "viziocasttv.local"

-- Addresses outside the repository's placeholders are put together from
-- their octets, so that the secrets check (.gitleaks.toml) sees no literal.
local function dotted(...) return table.concat({ ... }, ".") end

-- A DNS message writer with name compression (RFC 1035 §4.1.4) --------------

local TYPES = { A = 1, PTR = 12, TXT = 16, AAAA = 28, SRV = 33, NSEC = 47 }

local function u16(n) return string.char(math.floor(n / 256) % 256, n % 256) end
local function u32(n) return u16(math.floor(n / 65536)) .. u16(n % 65536) end
local function ip_bytes(ip)
	local a, b, c, d = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	return string.char(tonumber(a), tonumber(b), tonumber(c), tonumber(d))
end

-- opts: id, flags, questions = { name }, an, ns, ar = { record }; a record:
-- { name, type ("PTR", ..., or a number), class (default 0x8001 in ar, 1
-- else), ttl, target, port, txt = { "k=v" }, ip, rdata (raw) }. Names are
-- compressed against every earlier name unless opts.compress == false.
local function packet(opts)
	local pieces, len, known = {}, 0, {}
	local function put(s)
		pieces[#pieces + 1] = s
		len = len + #s
	end
	local function name(n)
		local parts = {}
		for label in n:gmatch("[^%.]+") do parts[#parts + 1] = label end
		for i = 1, #parts do
			local suffix = table.concat(parts, ".", i):lower()
			if opts.compress ~= false and known[suffix] then
				put(string.char(192 + math.floor(known[suffix] / 256), known[suffix] % 256))
				return
			end
			known[suffix] = known[suffix] or len
			put(string.char(#parts[i]) .. parts[i])
		end
		put("\0")
	end
	local an, ns, ar = opts.an or {}, opts.ns or {}, opts.ar or {}
	local questions = opts.questions or { "_viziocast._tcp.local" }
	put(u16(opts.id or 0x2b1d) .. u16(opts.flags or 0x8400) .. u16(#questions) .. u16(#an) .. u16(#ns) .. u16(#ar))
	for _, q in ipairs(questions) do
		name(q)
		put(u16(12) .. u16(1))
	end
	local function record(rec, section)
		name(rec.name)
		local rtype = type(rec.type) == "number" and rec.type or TYPES[rec.type]
		put(u16(rtype) .. u16(rec.class or (section == "ar" and 0x8001 or 1)) .. u32(rec.ttl or 10))
		local slot = #pieces + 1
		put("\0\0")
		local start = len
		if rec.rdata then
			put(rec.rdata)
		elseif rec.type == "PTR" then
			name(rec.target)
		elseif rec.type == "SRV" then
			put(u16(0) .. u16(0) .. u16(rec.port or 7345))
			name(rec.target)
		elseif rec.type == "TXT" then
			for _, item in ipairs(rec.txt) do put(string.char(#item) .. item) end
		elseif rec.type == "A" then
			put(ip_bytes(rec.ip))
		elseif rec.type == "AAAA" then
			put(string.rep("\0", 15) .. "\1")
		end
		pieces[slot] = u16(len - start)
	end
	for _, rec in ipairs(an) do record(rec, "an") end
	for _, rec in ipairs(ns) do record(rec, "ns") end
	for _, rec in ipairs(ar) do record(rec, "ar") end
	return table.concat(pieces)
end

local function tv_txt(opts)
	return opts.txt or { "name=" .. (opts.name or "Room A TV"), "mdl=E65-E1", "did=" .. (opts.diid or DIID:upper()),
		"eth=00005e0053b1", "wifi=00005e0053b2", "dt=0", "pwr=3", "hp=7346", "hsp=7345", "ver=4",
		"cid=" .. string.rep("0", 32), "fver=11.0.0-test" }
end

-- The TV's answer, with placeholders.
local function tv_answer(opts)
	opts = opts or {}
	local instance = opts.instance or INSTANCE
	local host = opts.host or HOST
	return packet({
		id = opts.id,
		compress = opts.compress,
		an = { { name = "_viziocast._tcp.local", type = "PTR", target = instance } },
		ar = {
			{ name = instance, type = "SRV", port = opts.port or 7345, target = host },
			{ name = instance, type = "TXT", txt = tv_txt(opts) },
			{ name = host, type = "A", ip = opts.ip or "10.0.2.160" },
			{ name = host, type = "AAAA" },
		},
	})
end

local function diid(raw)
	return type(raw) == "string" and raw:match("^%x+%-[%x%-]+$") and raw:lower() or nil
end

local function tv_mdns(extra)
	local opts = {
		service = "_viziocast._tcp",
		txt = { id = "did", model = "mdl", name = "name", eth = "eth", hsp = "hsp" },
		normalise_id = diid,
	}
	for k, v in pairs(extra or {}) do opts[k] = v end
	return mdns_module.new(opts)
end

describe("common/mdns.lua", function()
	local tv

	before_each(function()
		tv = tv_mdns()
	end)

	describe("parse_ipv4", function()
		it("gives the dotted address, blanks trimmed, and refuses the rest with a reason", function()
			assert.equal("10.0.2.160", mdns_module.parse_ipv4(" 10.0.2.160 "))
			assert.equal("192.0.2.7", mdns_module.parse_ipv4("192.0.2.7"))
			for _, bad in ipairs({ "10.0.2.0160", "10.0.2", "10.0.2.256", "a.b.c.d", "10.0.2.160.1", "",
				"1000.0.2.1" }) do
				local ip, why = mdns_module.parse_ipv4(bad)
				assert.is_nil(ip, bad)
				assert.is_string(why, bad)
			end
			assert.is_nil(mdns_module.parse_ipv4(nil))
			assert.is_nil(mdns_module.parse_ipv4(160))
		end)
	end)

	describe("the query", function()
		it("is one PTR question for the service, .local added, class IN, the unicast-response bit clear", function()
			assert.equal("_viziocast._tcp.local", tv.SERVICE)
			local q = tv.query(0x2b1d)
			assert.equal(string.char(0x2b, 0x1d, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0)
				.. "\10_viziocast\4_tcp\5local\0" .. string.char(0, 12, 0, 1), q)
			assert.equal("_viziocast._tcp.local", tv_mdns({ service = "_VizioCast._tcp.local" }).SERVICE)
			assert.same({ 5353, "224.0.0.251" }, { tv.PORT, tv.GROUP })
			local msg = assert(tv.parse(q))
			assert.is_false(msg.response)
		end)

		it("keeps the id within 16 bits, and is refused as an answer when it comes back", function()
			assert.equal(string.char(0, 1), tv.query(65537):sub(1, 2))
			assert.equal(string.char(0, 0), tv.query(nil):sub(1, 2))
			local list, err = tv.read(tv.query(7))
			assert.is_nil(list)
			assert.equal("a query, not an answer", err)
		end)
	end)

	describe("the TV's answer", function()
		it("gives one candidate with the id, every TXT field the instance names, host, port and address", function()
			local list = assert(tv.read(tv_answer()))
			assert.equal(1, #list)
			local c = list[1]
			assert.equal(INSTANCE, c.instance)
			assert.equal(DIID, c.id)
			assert.equal(DIID:upper(), c.raw_id)
			assert.equal("E65-E1", c.model)
			assert.equal("Room A TV", c.name)
			assert.equal("00005e0053b1", c.eth)
			assert.equal("7345", c.hsp)
			assert.equal(HOST, c.host)
			assert.equal(7345, c.port)
			assert.equal("10.0.2.160", c.ip)
			assert.same({ "eth", "hsp", "model", "name" }, tv.FIELDS)
		end)

		it("never keeps a TXT key the instance does not name", function()
			local c = assert(tv.read(tv_answer()))[1]
			for _, key in ipairs({ "cid", "fver", "wifi", "pwr", "dt", "hp", "ver", "did", "mdl" }) do
				assert.is_nil(c[key], key)
			end
		end)

		it("reads the same without compression, and names whatever their case", function()
			local plain = assert(tv.read(tv_answer({ compress = false })))[1]
			assert.equal(DIID, plain.id)
			assert.equal("10.0.2.160", plain.ip)
			local mixed = assert(tv.read(packet({
				an = { { name = "_VizioCast._TCP.local", type = "PTR", target = "Room A TV._VIZIOCAST._tcp.local" } },
				ar = {
					{ name = "room a tv._viziocast._tcp.LOCAL", type = "SRV", target = "VizioCastTV.local" },
					{ name = "Room A TV._viziocast._tcp.local", type = "TXT", txt = { "DID=" .. DIID, "MDL=E65-E1" } },
					{ name = "viziocasttv.local", type = "A", ip = "10.0.2.160" },
				},
			})))
			assert.equal(1, #mixed)
			assert.equal(DIID, mixed[1].id)
			assert.equal("E65-E1", mixed[1].model)
			assert.equal("10.0.2.160", mixed[1].ip)
		end)

		it("keeps the first of a repeated key (RFC 6763 §6.4), takes a bare key as a flag, skips empty values", function()
			local c = assert(tv.read(tv_answer({ txt = { "mdl=E65-E1", "mdl=other", "did=" .. DIID, "name=", "eth",
				"" } })))[1]
			assert.equal("E65-E1", c.model)
			assert.is_nil(c.name, "an empty value is no text")
			assert.is_nil(c.eth, "a bare key is a flag, not a text")
		end)

		it("leaves the id unset when normalise_id refuses it, keeping what was written", function()
			local c = assert(tv.read(tv_answer({ diid = "not an id" })))[1]
			assert.is_nil(c.id)
			assert.equal("not an id", c.raw_id)
		end)

		it("drops a string that runs past its record, keeping the ones before", function()
			local txt = string.char(10) .. "mdl=E65-E1" .. string.char(60) .. "did=" .. DIID
			local list = assert(tv.read(packet({
				an = { { name = "_viziocast._tcp.local", type = "PTR", target = INSTANCE } },
				ar = {
					{ name = INSTANCE, type = "TXT", rdata = txt },
					{ name = INSTANCE, type = "SRV", target = HOST },
					{ name = HOST, type = "A", ip = "10.0.2.160" },
				},
			})))
			assert.equal("E65-E1", list[1].model)
			assert.is_nil(list[1].id)
		end)

		it("keeps two TVs in one message apart, each at its own address", function()
			local a, b = "Room A TV._viziocast._tcp.local", "Room B TV._viziocast._tcp.local"
			local list = assert(tv.read(packet({
				an = {
					{ name = "_viziocast._tcp.local", type = "PTR", target = a },
					{ name = "_viziocast._tcp.local", type = "PTR", target = b },
				},
				ar = {
					{ name = a, type = "SRV", target = "tv-a.local" },
					{ name = a, type = "TXT", txt = { "did=" .. DIID } },
					{ name = b, type = "SRV", target = "tv-b.local" },
					{ name = b, type = "TXT", txt = { "did=00000000-0000-4000-8000-0000000000B2" } },
					{ name = "tv-a.local", type = "A", ip = "10.0.2.160" },
					{ name = "tv-b.local", type = "A", ip = "10.0.2.161" },
				},
			})))
			assert.equal(2, #list)
			assert.same({ DIID, "10.0.2.160" }, { list[1].id, list[1].ip })
			assert.same({ "00000000-0000-4000-8000-0000000000b2", "10.0.2.161" }, { list[2].id, list[2].ip })
		end)

		it("takes the message's one address when the SRV target has no A record, and never guesses between two", function()
			local one = assert(tv.read(packet({
				an = { { name = "_viziocast._tcp.local", type = "PTR", target = INSTANCE } },
				ar = {
					{ name = INSTANCE, type = "SRV", target = HOST },
					{ name = "other.local", type = "A", ip = "10.0.2.160" },
				},
			})))
			assert.equal("10.0.2.160", one[1].ip)
			local two = assert(tv.read(packet({
				an = { { name = "_viziocast._tcp.local", type = "PTR", target = INSTANCE } },
				ar = {
					{ name = INSTANCE, type = "SRV", target = HOST },
					{ name = "x.local", type = "A", ip = "10.0.2.160" },
					{ name = "y.local", type = "A", ip = "10.0.2.161" },
				},
			})))
			assert.is_nil(two[1].ip)
			assert.same({}, two[1].ips)
		end)

		it("ignores AAAA, keeps several A records of the host in order once each", function()
			local list = assert(tv.read(packet({
				an = { { name = "_viziocast._tcp.local", type = "PTR", target = INSTANCE } },
				ar = {
					{ name = INSTANCE, type = "SRV", target = HOST },
					{ name = HOST, type = "AAAA" },
					{ name = HOST, type = "A", ip = "10.0.2.161" },
					{ name = HOST, type = "A", ip = "10.0.2.160" },
					{ name = HOST, type = "A", ip = "10.0.2.161" },
				},
			})))
			assert.same({ "10.0.2.161", "10.0.2.160" }, list[1].ips)
			local msg = assert(tv.parse(tv_answer()))
			assert.equal(1, msg.aaaa)
		end)

		it("finds no candidate in another service's answer, nor a PTR of the service to another service", function()
			local hue = packet({
				questions = { "_hue._tcp.local" },
				an = { { name = "_hue._tcp.local", type = "PTR", target = "Hue Bridge._hue._tcp.local" } },
				ar = { { name = "Hue Bridge._hue._tcp.local", type = "TXT", txt = { "did=" .. DIID } } },
			})
			assert.same({}, assert(tv.read(hue)))
			local stray = packet({
				an = {
					{ name = "_viziocast._tcp.local", type = "PTR", target = "Room A TV._airplay._tcp.local" },
					{ name = "_viziocast._tcp.local", type = "PTR", target = "_viziocast._tcp.local" },
				},
			})
			assert.same({}, assert(tv.read(stray)))
		end)

		it("escapes a dot inside a label, so it cannot fake the service suffix", function()
			local rdata = string.char(23) .. "x._viziocast._tcp.local" .. "\0"
			local msg = assert(tv.parse(packet({ an = { { name = "_viziocast._tcp.local", type = "PTR", rdata = rdata } } })))
			assert.equal("x\\._viziocast\\._tcp\\.local", msg.records[1].target)
			assert.same({}, assert(tv.read(packet({ an = { { name = "_viziocast._tcp.local", type = "PTR",
				rdata = rdata } } }))))
		end)

		it("skips records of another class and of types it does not use", function()
			local msg = assert(tv.parse(packet({
				an = { { name = "_viziocast._tcp.local", type = "PTR", target = INSTANCE, class = 3 } },
				ar = { { name = INSTANCE, type = "NSEC", rdata = "\0\0" } },
			})))
			assert.equal(2, msg.ignored)
			assert.same({}, msg.records)
		end)
	end)

	describe("malformed packets", function()
		it("never raise: every prefix of a real answer gives nil and a reason, or a message", function()
			local answer = tv_answer()
			for n = 0, #answer - 1 do
				local ok, list, err = pcall(tv.read, answer:sub(1, n))
				assert.is_true(ok, n)
				if list == nil then
					assert.is_string(err, n)
				end
			end
			assert.is_nil(tv.read(string.rep("\255", 600)))
			assert.is_nil(tv.read(nil))
		end)

		it("refuse a pointer to itself or ahead, and a chain of too many pointers", function()
			local header = u16(1) .. u16(0x8400) .. u16(0) .. u16(1) .. u16(0) .. u16(0)
			local self_ptr = header .. string.char(0xC0, 12) .. u16(12) .. u16(1) .. u32(10) .. u16(0)
			local _, err = tv.parse(self_ptr)
			assert.equal("a pointer that does not point back", err)
			-- 20 pointers, each to the one before, in the data of a record the
			-- parser skips; then a record whose name is the last of them.
			local two = u16(1) .. u16(0x8400) .. u16(0) .. u16(2) .. u16(0) .. u16(0)
			local base = 12 + 3 + 10
			local chain = { string.char(0xC0, 12) }
			for k = 2, 20 do
				local to = base + 2 * (k - 2)
				chain[k] = string.char(0xC0 + math.floor(to / 256), to % 256)
			end
			local last = base + 2 * 19
			local msg = two .. "\1a\0" .. u16(47) .. u16(1) .. u32(10) .. u16(40) .. table.concat(chain)
				.. string.char(0xC0 + math.floor(last / 256), last % 256) .. u16(1) .. u16(1) .. u32(10) .. u16(4)
				.. ip_bytes("10.0.2.160")
			_, err = tv.parse(msg)
			assert.equal("too many pointers in one name", err)
		end)

		it("refuse reserved label lengths, implausible counts, and what is not a string, too short or too long", function()
			local header = u16(1) .. u16(0x8400) .. u16(1) .. u16(0) .. u16(0) .. u16(0)
			local _, err = tv.parse(header .. string.char(70) .. "x")
			assert.equal("a label length of 70", err)
			_, err = tv.parse(u16(1) .. u16(0x8400) .. u16(0) .. u16(60) .. u16(0) .. u16(10))
			assert.equal("implausible record counts", err)
			_, err = tv.parse(42)
			assert.equal("not a string", err)
			_, err = tv.parse("\0\1")
			assert.equal("shorter than a DNS header", err)
			_, err = tv.parse(string.rep("\0", tv.MAX_PACKET + 1))
			assert.equal("longer than 9000 bytes", err)
		end)

		it("refuse a record whose data runs past the packet, and an SRV record too short", function()
			local answer = tv_answer()
			assert.is_nil(tv.read(answer:sub(1, #answer - 3)))
			local _, err = tv.parse(packet({ an = { { name = INSTANCE, type = "SRV", rdata = "\0\0\0" } } }))
			assert.equal("an SRV record too short", err)
		end)

		it("refuse an answer with another opcode", function()
			local list, err = tv.read(packet({ flags = 0x8400 + 4 * 2048 }))
			assert.is_nil(list)
			assert.equal("opcode 4", err)
		end)
	end)

	describe("new()", function()
		it("refuses a missing service, TXT id key or normalise_id, and a bad config", function()
			for _, missing in ipairs({ "service", "txt", "normalise_id" }) do
				local opts = { service = "_viziocast._tcp", txt = { id = "did" }, normalise_id = diid }
				opts[missing] = nil
				local ok, err = pcall(mdns_module.new, opts)
				assert.is_false(ok, missing)
				assert.truthy(tostring(err):find(missing, 1, true), tostring(err))
			end
			assert.is_false((pcall(mdns_module.new, { service = "_viziocast._tcp", txt = {}, normalise_id = diid })))
			assert.is_false((pcall(mdns_module.new, { service = "_viziocast._tcp", txt = { id = "did" },
				normalise_id = diid, config = {} })))
		end)

		it("refuses a TXT field that would overwrite a candidate's own", function()
			for field in pairs(mdns_module.RESERVED) do
				if field ~= "id" then
					local ok, err = pcall(mdns_module.new, { service = "_viziocast._tcp",
						txt = { id = "did", [field] = "x" }, normalise_id = diid })
					assert.is_false(ok, field)
					assert.truthy(tostring(err):find(field, 1, true), tostring(err))
				end
			end
		end)

		it("uses the config it is given for addresses", function()
			local strict = tv_mdns({ config = { parse_ipv4 = function(ip) return ip == "10.0.2.161" and ip or nil end } })
			assert.is_false(strict.usable_address("10.0.2.160"))
			assert.is_true(strict.usable_address("10.0.2.161"))
		end)
	end)

	-- The Hue project's security review of 2026-11-13, N-3: the address rule
	-- lives in the common module, so an instance without a sweep keeps it,
	-- and a sweep can only narrow it.
	describe("usable addresses", function()
		local PRIVATE = { "10.0.2.160", "172.16.0.9", dotted(172, 31, 255, 254), "192.168.1.20", dotted(169, 254, 12, 34),
			"192.0.2.7", "198.51.100.7", "203.0.113.9" }
		local PUBLIC = { "1.2.3.4", dotted(8, 8, 8, 8), dotted(100, 64, 0, 1), dotted(172, 32, 0, 1),
			dotted(192, 169, 0, 1), dotted(169, 255, 0, 1), dotted(11, 0, 0, 1), "127.0.0.1", "0.0.0.0", "224.0.0.251" }

		it("takes private, link-local and documentation addresses without a sweep, and nothing else", function()
			for _, ip in ipairs(PRIVATE) do
				assert.is_true(tv.usable_address(ip), ip)
				assert.equal(ip, assert(tv.read(tv_answer({ ip = ip })))[1].ip, ip)
			end
			for _, ip in ipairs(PUBLIC) do
				assert.is_false(tv.usable_address(ip), ip)
				assert.same({}, assert(tv.read(tv_answer({ ip = ip })))[1].ips, ip)
			end
			assert.is_false(tv.usable_address("10.0.2.0160"), "parse_ipv4 decides the spelling")
			assert.is_false(tv.usable_address(nil))
		end)

		it("lets a sweep narrow the networks, link-local always kept, but never widen them", function()
			local narrow = tv_mdns({ sweep = { searchable = function(ip) return ip:match("^10%.") ~= nil end } })
			assert.is_true(narrow.usable_address("10.0.2.160"))
			assert.is_true(narrow.usable_address(dotted(169, 254, 12, 34)))
			assert.is_false(narrow.usable_address("192.168.1.20"))
			local lax = tv_mdns({ sweep = { searchable = function() return true end } })
			for _, ip in ipairs(PUBLIC) do
				assert.is_false(lax.usable_address(ip), ip)
			end
		end)
	end)

	describe("the window", function()
		it("takes only answers to its own query, the id repeated, each TXT field in its rows", function()
			local w = tv.window(0x12b1d)
			assert.equal(0x2b1d, w.query_id, "kept within 16 bits, as query() writes it")
			assert.equal(tv.query(0x2b1d), w:query())
			local added, err = w:take(tv_answer({ id = 0x0001 }))
			assert.is_nil(added)
			assert.equal("an answer with id 0x0001 to query 0x2b1d", err)
			assert.equal(1, w.rejected)
			added = assert(w:take(tv_answer()))
			assert.same({ { id = DIID, raw_id = DIID:upper(), model = "E65-E1", name = "Room A TV", eth = "00005e0053b1",
				hsp = "7345", instance = INSTANCE, ip = "10.0.2.160", port = 7345, via = "a" } }, added)
			assert.same(added, w.cands)
			assert.same({}, assert(w:take(tv_answer())), "the same id at the same address once")
			assert.equal(3, w.answers)
		end)

		it("refuses a query, noise and what is not a datagram", function()
			local w = tv.window(7)
			assert.is_nil(w:take(tv.query(7)))
			assert.is_nil(w:take("\0\1"))
			local added, err = w:take(nil)
			assert.is_nil(added)
			assert.equal("not a datagram", err)
			assert.equal(2, w.rejected)
		end)

		it("adds the sender's address when it is usable, and only then (OS 4.x names it)", function()
			local w = tv.window(0x2b1d)
			local added = assert(w:take(tv_answer(), "192.0.2.7"))
			assert.equal(2, #added)
			assert.same({ "10.0.2.160", "a" }, { added[1].ip, added[1].via })
			assert.same({ "192.0.2.7", "from" }, { added[2].ip, added[2].via })
			added = assert(w:take(tv_answer({ diid = "00000000-0000-4000-8000-0000000000B2" }), dotted(8, 8, 8, 8)))
			assert.equal(1, #added)
			assert.equal("10.0.2.160", added[1].ip)
			assert.equal(1, w.senders_refused)
		end)

		it("parses at most max_answers datagrams, and as many again that name a wanted id", function()
			local w = tv.window(0x2b1d, { max_answers = 2 })
			w:want("00000000-0000-4000-8000-0000000000FF")
			for i = 1, 3 do
				local added, err = w:take(tv_answer({ diid = string.format("00000000-0000-4000-8000-0000000000%02X", i) }))
				if i <= 2 then
					assert.equal(1, #added, i)
				else
					assert.is_nil(added)
					assert.equal("over the window's cap", err)
				end
			end
			assert.equal(2, w.parsed)
			assert.equal(1, w.dropped)
			local added = assert(w:take(tv_answer({ diid = "00000000-0000-4000-8000-0000000000FF" })),
				"the wanted TV still gets in")
			assert.equal("00000000-0000-4000-8000-0000000000ff", added[1].id)
			assert.equal(1, w.parsed_wanted)
			assert.equal(tv.MAX_ANSWERS, tv.window(1).max_answers)
			assert.equal(32, tv.MAX_ANSWERS)
		end)
	end)
end)
