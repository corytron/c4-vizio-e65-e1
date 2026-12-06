-- vz/mdns.lua: the common/mdns.lua instance for _viziocast._tcp.local and
-- its hints (#2, docs/smartcast-client-design.md §2.3; docs/edge-cases-tv.md
-- §1). The answer is built by hand in the shape the E65 answered the VM
-- (docs/research/01-smartcast-api.md §9.2: instance = cast name, SRV 7345,
-- target viziocasttv.local, TXT name, mdl, did, eth, wifi, pwr, hsp, cid,
-- ccd ...), with placeholders only: TV 10.0.2.160, DIID
-- 00000000-0000-4000-8000-0000000000B1, MACs 00:00:5E:00:53:B1 and :B2,
-- cast name "Room A TV". Never copied from local/.

local mdns = require("vz.mdns")

local DIID = "00000000-0000-4000-8000-0000000000B1"
local INSTANCE = "Room A TV._viziocast._tcp.local"
local HOST = "viziocasttv.local"

local function dotted(...) return table.concat({ ... }, ".") end

local function u16(n) return string.char(math.floor(n / 256) % 256, n % 256) end
local function u32(n) return u16(math.floor(n / 65536)) .. u16(n % 65536) end

-- A DNS answer (RFC 1035 §4.1.4 compression): PTR, then SRV, TXT, A, AAAA.
local function answer(opts)
	opts = opts or {}
	local pieces, len, known = {}, 0, {}
	local function put(s) pieces[#pieces + 1] = s; len = len + #s end
	local function name(n)
		local parts = {}
		for label in n:gmatch("[^%.]+") do parts[#parts + 1] = label end
		for i = 1, #parts do
			local suffix = table.concat(parts, ".", i):lower()
			if known[suffix] then
				put(string.char(192 + math.floor(known[suffix] / 256), known[suffix] % 256))
				return
			end
			known[suffix] = len
			put(string.char(#parts[i]) .. parts[i])
		end
		put("\0")
	end
	local instance = opts.instance or INSTANCE
	local records = {
		{ name = "_viziocast._tcp.local", t = 12, target = instance, class = 1 },
		{ name = instance, t = 16, txt = opts.txt or { "name=Room A TV", "mdl=E65-E1", "did=" .. DIID,
			"eth=00005e0053b1", "wifi=00005e0053b2", "dt=0", "soc=SG", "pwr=3", "oobe=0", "uli=0", "tos=1",
			"cid=" .. string.rep("0", 32), "ccd=" .. string.rep("0", 32), "hp=7346", "hsp=7345", "wp=8005",
			"wsp=8006", "ver=4", "fver=11.0.0-test" } },
		{ name = HOST, t = 1, ip = opts.ip or "10.0.2.160" },
		{ name = HOST, t = 28 },
	}
	if opts.srv ~= false then
		table.insert(records, 2, { name = instance, t = 33, port = opts.port or 7345, target = HOST })
	end
	put(u16(opts.id or 0x1234) .. u16(0x8400) .. u16(1) .. u16(1) .. u16(0) .. u16(#records - 1))
	name("_viziocast._tcp.local")
	put(u16(12) .. u16(1))
	for _, rec in ipairs(records) do
		name(rec.name)
		put(u16(rec.t) .. u16(rec.class or 0x8001) .. u32(10))
		local slot = #pieces + 1
		put("\0\0")
		local start = len
		if rec.t == 12 then
			name(rec.target)
		elseif rec.t == 33 then
			put(u16(0) .. u16(0) .. u16(rec.port))
			name(rec.target)
		elseif rec.t == 16 then
			for _, item in ipairs(rec.txt) do put(string.char(#item) .. item) end
		elseif rec.t == 1 then
			local a, b, c, d = rec.ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
			put(string.char(tonumber(a), tonumber(b), tonumber(c), tonumber(d)))
		else
			put(string.rep("\0", 15) .. "\1")
		end
		pieces[slot] = u16(len - start)
	end
	return table.concat(pieces)
end

describe("vz/mdns.lua", function()
	it("asks for _viziocast._tcp.local, the service the official app browses", function()
		assert.equal("_viziocast._tcp.local", mdns.SERVICE)
		assert.equal(string.char(0x12, 0x34, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0) .. "\10_viziocast\4_tcp\5local\0"
			.. string.char(0, 12, 0, 1), mdns.query(0x1234))
		assert.same({ 5353, "224.0.0.251" }, { mdns.PORT, mdns.GROUP })
		assert.same({ "eth", "hsp", "model", "name", "pwr", "wifi" }, mdns.FIELDS)
	end)

	it("reads the DIID as the id (lower case), and mdl, name, eth, wifi, hsp and pwr from TXT", function()
		local c = assert(mdns.read(answer()))[1]
		assert.equal(DIID:lower(), c.id)
		assert.equal(DIID, c.raw_id)
		assert.equal("E65-E1", c.model)
		assert.equal("Room A TV", c.name)
		assert.equal("00005e0053b1", c.eth)
		assert.equal("00005e0053b2", c.wifi)
		assert.equal("7345", c.hsp)
		assert.equal("3", c.pwr)
		assert.equal(7345, c.port)
		assert.equal("10.0.2.160", c.ip)
		assert.equal(INSTANCE, c.instance)
	end)

	it("never keeps cid, ccd, the firmware or any other TXT key it does not read", function()
		local c = assert(mdns.read(answer()))[1]
		for _, key in ipairs({ "cid", "ccd", "fver", "dt", "soc", "oobe", "uli", "tos", "hp", "wp", "wsp", "ver",
			"did", "mdl" }) do
			assert.is_nil(c[key], key)
		end
		local w = mdns.window(0x1234)
		local row = assert(w:take(answer()))[1]
		assert.is_nil(row.cid)
		assert.is_nil(row.ccd)
	end)

	describe("hints", function()
		it("cleans what the TV says: the DIID, model, cast name, MACs as GetDeviceMAC writes them, the port", function()
			local c = assert(mdns.read(answer()))[1]
			assert.same({ diid = DIID:lower(), model = "E65-E1", cast_name = "Room A TV", mac_eth = "00:00:5E:00:53:B1",
				mac_wifi = "00:00:5E:00:53:B2", port = 7345, pwr = "3", instance = INSTANCE }, mdns.hints(c))
		end)

		it("takes the port from TXT hsp when there is no SRV record, and refuses a port that is not one", function()
			local c = assert(mdns.read(answer({ srv = false })))[1]
			assert.is_nil(c.port)
			assert.equal(7345, mdns.hints(c).port)
			c = assert(mdns.read(answer({ srv = false, txt = { "did=" .. DIID, "hsp=99999" } })))[1]
			assert.is_nil(mdns.hints(c).port)
			c = assert(mdns.read(answer({ port = 9000 })))[1]
			assert.equal(9000, mdns.hints(c).port, "the announced port, whatever it is: identity.ports orders them")
		end)

		it("drops a MAC that is no MAC, the all-zero one, control characters and overlong text", function()
			local long = string.rep("x", 200)
			local c = assert(mdns.read(answer({ instance = "Room\7 A TV._viziocast._tcp.local",
				txt = { "did=" .. DIID, "eth=000000000000", "wifi=zz5e0053b2", "name=Room\1 A\9TV", "mdl=" .. long } })))[1]
			local h = mdns.hints(c)
			assert.is_nil(h.mac_eth)
			assert.is_nil(h.mac_wifi)
			assert.equal("Room ATV", h.cast_name)
			assert.equal(64, #h.model)
			assert.is_nil(h.instance:find("\7", 1, true))
			assert.same({}, mdns.hints(nil))
		end)

		it("gives no DIID for a TXT id that is not one", function()
			local c = assert(mdns.read(answer({ txt = { "did=not an id", "mdl=E65-E1" } })))[1]
			assert.is_nil(c.id)
			assert.is_nil(mdns.hints(c).diid)
		end)
	end)

	it("takes private, link-local and documentation addresses only, never the internet", function()
		assert.equal("10.0.2.160", assert(mdns.read(answer()))[1].ip)
		assert.is_true(mdns.usable_address("192.0.2.7"))
		assert.is_true(mdns.usable_address(dotted(169, 254, 1, 2)))
		for _, ip in ipairs({ dotted(8, 8, 8, 8), "127.0.0.1", "224.0.0.251", "0.0.0.0" }) do
			assert.is_false(mdns.usable_address(ip), ip)
			assert.same({}, assert(mdns.read(answer({ ip = ip })))[1].ips, ip)
		end
	end)

	it("lets a window want the stored DIID in any case, past the cap", function()
		local w = mdns.window(0x1234, { max_answers = 1 })
		w:want(DIID:lower())
		assert.equal(1, #assert(w:take(answer({ txt = { "did=00000000-0000-4000-8000-0000000000B9" } }))))
		assert.is_nil(w:take(answer({ txt = { "did=00000000-0000-4000-8000-0000000000BA" } })))
		local rows = assert(w:take(answer()))
		assert.equal(DIID:lower(), rows[1].id)
		assert.equal(1, w.parsed_wanted)
	end)

	it("never raises on noise or a truncated answer", function()
		local a = answer()
		for n = 0, #a - 1 do
			assert.is_true((pcall(mdns.read, a:sub(1, n))), n)
		end
	end)
end)
