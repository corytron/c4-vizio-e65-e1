-- vz/discovery.lua (#2, docs/smartcast-client-design.md §2.3;
-- docs/edge-cases-tv.md §1, cited ET): find_all (mDNS, a few seconds),
-- find_paired (mDNS, then the last address on its other ports; never a
-- sweep), find_subnet (the clicked sweep of TCP 7345, at most hourly) and
-- check (one address). Ported from corytron/c4-hue-driver@6978ec9
-- tests/spec/discovery_spec.lua, adapted to this module.
--
-- The module runs on the fake runtime (tests/helpers/fake_c4.lua): its
-- network bindings, timers on the fake clock (c4.advance), persistence, and
-- fake.network_receive for the datagrams, with the module's own default
-- adapters. This spec adds the LAN: an mDNS responder per TV that answers
-- each query on binding 6008 in the shape the E65 answered the VM
-- (docs/research/01-smartcast-api.md §9.2), "ONLINE" 4 ms after NetConnect;
-- a fake C4:CreateTCPClient (the fake runtime has none) and a fake identity
-- check (ctx.identify; one spec runs the default, identity.http_identify,
-- over the fake C4:url with a stub vz.proto). Placeholders only (contract
-- §1.9): TVs 10.0.2.160 and 10.0.2.161, more hosts of 10.0.2.x and 10.0.3.x,
-- controller 10.0.2.10, serials VIZTEST0000000A to C, DIIDs
-- 00000000-0000-4000-8000-0000000000B1 to B3, MACs 00:00:5E:00:53:xx.

local fake = require("helpers.fake_c4")
local json = require("dkjson")
local log = require("common.log")

local BINDING, GROUP, PORT = 6008, "224.0.0.251", 5353
local CONTROLLER = "10.0.2.10"
local TV_IP, OTHER_IP, MOVED = "10.0.2.160", "10.0.2.161", "10.0.2.170"
local SERIAL_A, SERIAL_B = "VIZTEST0000000A", "VIZTEST0000000B"
local DIID_A, DIID_B = "00000000-0000-4000-8000-0000000000B1", "00000000-0000-4000-8000-0000000000B2"

local discovery, c4, env, d, lan, lines

local function dotted(...) return table.concat({ ... }, ".") end

-- DNS answers (RFC 1035 §4.1.4 compression) -----------------------------------------

local function u16(n) return string.char(math.floor(n / 256) % 256, n % 256) end
local function u32(n) return u16(math.floor(n / 65536)) .. u16(n % 65536) end
local function ip_bytes(ip)
	local a, b, c, e = ip:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
	return string.char(tonumber(a), tonumber(b), tonumber(c), tonumber(e))
end

local function packet(id, records)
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
	put(u16(id) .. u16(0x8400) .. u16(1) .. u16(1) .. u16(0) .. u16(#records - 1))
	name("_viziocast._tcp.local")
	put(u16(12) .. u16(1))
	local types = { A = 1, PTR = 12, TXT = 16, AAAA = 28, SRV = 33 }
	for i, rec in ipairs(records) do
		name(rec.name)
		put(u16(types[rec.type]) .. u16(i == 1 and 1 or 0x8001) .. u32(10))
		local slot = #pieces + 1
		put("\0\0")
		local start = len
		if rec.type == "PTR" then name(rec.target)
		elseif rec.type == "SRV" then put(u16(0) .. u16(0) .. u16(rec.port)); name(rec.target)
		elseif rec.type == "TXT" then for _, item in ipairs(rec.txt) do put(string.char(#item) .. item) end
		elseif rec.type == "A" then put(ip_bytes(rec.ip))
		elseif rec.type == "AAAA" then put(string.rep("\0", 15) .. "\1") end
		pieces[slot] = u16(len - start)
	end
	return table.concat(pieces)
end

-- r: { name (cast name), diid (TXT did, or false for none), model, ips (A
-- records), port (SRV, default 7345), eth, wifi }
local function answer(r, query_id)
	local instance = (r.name or "Room A TV") .. "._viziocast._tcp.local"
	local host = (r.host or "viziocasttv") .. ".local"
	local txt = { "name=" .. (r.name or "Room A TV"), "mdl=" .. (r.model or "E65-E1"), "pwr=3", "hsp=7345",
		"cid=" .. string.rep("0", 32) }
	if r.diid ~= false then txt[#txt + 1] = "did=" .. (r.diid or DIID_A) end
	if r.eth then txt[#txt + 1] = "eth=" .. r.eth end
	if r.wifi then txt[#txt + 1] = "wifi=" .. r.wifi end
	local records = {
		{ name = "_viziocast._tcp.local", type = "PTR", target = instance },
		{ name = instance, type = "SRV", port = r.port or 7345, target = host },
		{ name = instance, type = "TXT", txt = txt },
		{ name = host, type = "AAAA" },
	}
	for _, ip in ipairs(r.ips or {}) do records[#records + 1] = { name = host, type = "A", ip = ip } end
	return packet(query_id, records)
end

-- The LAN ---------------------------------------------------------------------------------

-- lan.mdns: responders (see answer) plus from (the sender, OS 4.x), garbage, qid
-- lan.tv[ip]: the TV that answers deviceinfo there { serial, diid, model, cast_name, port }
-- lan.not_tv[ip]: answers HTTPS, not as a TV; lan.hang[ip]: accepts, never answers
-- lan.refuse[ip]: refuses TCP; any other address is silent
local function new_lan()
	return { mdns = {}, tv = {}, not_tv = {}, hang = {}, refuse = {}, online = true, controller = CONTROLLER,
		identifies = {}, cancels = 0, queries = {}, tcp = { connects = {}, ports = {}, live = 0, max_live = 0 } }
end

local function install_network()
	local real_connect, real_send = c4.NetConnect, c4.SendToNetwork
	c4.NetConnect = function(self, binding, port, kind, suppress)
		real_connect(self, binding, port, kind, suppress)
		if lan.connect_raises then error("NetConnect refused", 0) end
		if lan.online then
			c4:SetTimer(4, function() env.OnConnectionStatusChanged(binding, port, "ONLINE") end)
		end
	end
	c4.SendToNetwork = function(self, binding, port, data)
		if lan.send_raises then error("no route", 0) end
		real_send(self, binding, port, data)
		lan.queries[#lan.queries + 1] = { at = c4.now_ms, data = data }
		local qid = data:byte(1) * 256 + data:byte(2)
		for _, r in ipairs(lan.mdns) do
			c4:SetTimer(1, function()
				local bytes = r.garbage and "\0\1garbage" or answer(r, r.qid or qid)
				fake.network_receive(env, binding, port, bytes, r.from)
			end)
		end
	end
end

local function install_tcp()
	local t = lan.tcp
	c4.CreateTCPClient = function()
		local cl = { cb = {}, state = "new" }
		function cl:OnConnect(fn) self.cb.connect = fn; return self end
		function cl:OnError(fn) self.cb.error = fn; return self end
		function cl:Connect(host, port)
			self.host, self.state = host, "pending"
			t.connects[#t.connects + 1] = host
			t.ports[port] = (t.ports[port] or 0) + 1
			t.live = t.live + 1
			t.max_live = math.max(t.max_live, t.live)
			local open = lan.tv[host] or lan.not_tv[host] or lan.hang[host]
			if open or lan.refuse[host] then
				c4:SetTimer(open and 5 or 3, function()
					if self.state ~= "pending" then return end
					if open then
						self.state = "open"
						self.cb.connect(self)
					else
						self.state = "closed"
						t.live = t.live - 1
						self.cb.error(self, 111, "Connection refused")
					end
				end)
			end
			return self
		end
		function cl:Close()
			if self.state == "pending" or self.state == "open" then
				local pending = self.state == "pending"
				self.state = "closed"
				t.live = t.live - 1
				if pending then c4:SetTimer(1, function() self.cb.error(self, 125, "Operation canceled") end) end
			end
			return self
		end
		return cl
	end
end

local function fake_identify(ip, port, done)
	lan.identifies[#lan.identifies + 1] = { ip = ip, port = port, at = c4.now_ms }
	local handle = { Cancel = function() lan.cancels = lan.cancels + 1 end }
	local tv = lan.tv[ip]
	if lan.hang[ip] then
		return handle
	elseif tv and (tv.port or 7345) == port then
		c4:SetTimer(50, function()
			done({ ip = ip, port = port, serial = tv.serial, diid = tv.diid, model = tv.model or "E65-E1",
				cast_name = tv.cast_name, firmware = "11.0.0-test", api_version = "2.3.0-test" })
		end)
	elseif lan.not_tv[ip] or tv then
		c4:SetTimer(40, function() done(nil, "HTTP 404, not_found", "not_tv") end)
	else
		c4:SetTimer(60, function() done(nil, "no answer (7: Couldn't connect to server)", "unreachable") end)
	end
	return handle
end

local saved = {}
local CONSTANTS = { "JOB_CAP_MS", "IDENTIFY_WAIT_MS", "IDENTITY_MAX", "IDENTITY_CAP_MS", "SWEEP_INTERVAL_MS" }

local function load(ctx_extra)
	for _, m in ipairs({ "vz.discovery", "vz.mdns", "vz.identity", "common.mdns" }) do package.loaded[m] = nil end
	discovery = require("vz.discovery")
	for _, name in ipairs(CONSTANTS) do saved[name] = saved[name] or discovery[name] end
	local ctx = { log = log, controller_ip = function() return lan.controller end, identify = fake_identify }
	for k, v in pairs(ctx_extra or {}) do ctx[k] = v end
	if ctx.identify == false then ctx.identify = nil end
	d = discovery.new(ctx)
	env.OnConnectionStatusChanged = function(binding, port, status)
		if not d:status_changed(binding, port, status) then lan.other_status = (lan.other_status or 0) + 1 end
	end
	env.ReceivedFromNetwork = function(binding, port, data, from)
		if not d:received(binding, port, data, from) then lan.other_data = (lan.other_data or 0) + 1 end
	end
	return d
end

local function setup(ctx_extra)
	lines = {}
	log.sink = function(line) lines[#lines + 1] = line end
	log.set_debug(true)
	c4, env = fake.install_c4()
	lan = new_lan()
	install_network()
	install_tcp()
	load(ctx_extra)
end

local function calls(name)
	local out = {}
	for _, args in ipairs(c4.calls_to(name)) do
		if args[1] == BINDING then out[#out + 1] = args end
	end
	return out
end

local function tv(ip, serial, diid, extra)
	local t = { serial = serial or SERIAL_A, diid = diid == nil and DIID_A or diid, cast_name = "Room A TV" }
	for k, v in pairs(extra or {}) do t[k] = v end
	lan.tv[ip] = t
	return t
end

local function responder(ips, extra)
	local r = { ips = ips }
	for k, v in pairs(extra or {}) do r[k] = v end
	lan.mdns[#lan.mdns + 1] = r
	return r
end

-- Calls `fn(done)`, runs the clock, returns every answer (each a list of values).
local function run(fn, ms)
	local answers = {}
	fn(function(...) answers[#answers + 1] = { ... } end)
	c4.advance(ms or 400000)
	return answers
end

local function identified()
	local out = {}
	for _, i in ipairs(lan.identifies) do out[#out + 1] = i.ip .. ":" .. i.port end
	return out
end

-- Nothing left behind: the binding disconnected after its last connect,
-- every TCP client closed, no timer armed, the TV's binding never touched.
local function assert_clean()
	local connects = calls("NetConnect")
	if #connects > 0 then
		local last_connect, last_disconnect = 0, 0
		for i, call in ipairs(c4.calls) do
			if call.name == "NetConnect" and call.args[1] == BINDING then last_connect = i end
			if call.name == "NetDisconnect" and call.args[1] == BINDING then last_disconnect = i end
		end
		assert.is_true(last_disconnect > last_connect, "disconnected after the last connect")
	end
	assert.same({}, c4.calls_to("SetBindingAddress"), "never cleared, never moved")
	assert.equal(0, lan.tcp.live, "every TCP client closed")
	assert.equal(0, #c4.active_timers(), "no timer left")
	assert.is_false(d:busy())
end

local function logged(pattern)
	for _, line in ipairs(lines) do
		if line:find(pattern, 1, true) then return line end
	end
	return nil
end

describe("vz/discovery.lua", function()
	after_each(function()
		for name, value in pairs(saved) do discovery[name] = value end
		saved = {}
		log.set_debug(false)
		log.sink = print
	end)

	describe("find_all", function()
		before_each(function() setup() end)

		it("finds the TV by mDNS in a few seconds on binding 6008, checks it once, and leaves nothing open", function()
			tv(TV_IP)
			responder({ TV_IP }, { eth = "00005e0053b1", wifi = "00005e0053b2" })
			local t0 = c4.now_ms
			local answers = run(function(done) d:find_all(done) end)
			assert.equal(1, #answers)
			local list, detail = answers[1][1], answers[1][2]
			assert.same({ { ip = TV_IP, port = 7345, serial = SERIAL_A, diid = DIID_A:lower(), model = "E65-E1",
				cast_name = "Room A TV", firmware = "11.0.0-test", api_version = "2.3.0-test",
				mac_eth = "00:00:5E:00:53:B1", mac_wifi = "00:00:5E:00:53:B2", how = "mdns" } }, list)
			assert.equal("1 VIZIO TV found by mDNS", detail.text)
			assert.same({}, detail.unresolved)
			assert.is_true(detail.ms < 4000, "a few seconds: " .. detail.ms)
			assert.same({ { BINDING, GROUP } }, calls("CreateNetworkConnection"))
			assert.same({ { BINDING, PORT, "UDP" } }, calls("NetConnect"))
			local sent = calls("SendToNetwork")
			assert.equal(2, #sent, "the query and its repeat")
			assert.equal(sent[1][3], sent[2][3])
			assert.equal(t0 + 4, lan.queries[1].at, "sent on ONLINE")
			assert.equal(1000, lan.queries[2].at - lan.queries[1].at)
			assert.same({ TV_IP .. ":7345" }, identified(), "one identity check for the two answers")
			assert.is_nil(logged(SERIAL_A), "never a whole serial in the log")
			assert.is_nil(logged(DIID_A:lower()), "never a whole DIID in the log")
			assert_clean()
		end)

		it("lists every TV once, sorted by cast name, and drops an answer that fails the identity check", function()
			tv(TV_IP, SERIAL_A, DIID_A, { cast_name = "Room A TV" })
			tv(OTHER_IP, SERIAL_B, DIID_B, { cast_name = "Den TV", model = "E55-E2" })
			responder({ TV_IP })
			responder({ OTHER_IP }, { name = "Den TV", diid = DIID_B, host = "den" })
			responder({ "10.0.2.162" }, { name = "Kitchen TV", diid = "00000000-0000-4000-8000-0000000000B3",
				host = "kitchen" })
			lan.not_tv["10.0.2.162"] = true
			local answers = run(function(done) d:find_all(done) end)
			local list, detail = answers[1][1], answers[1][2]
			assert.equal(2, #list)
			assert.same({ "Den TV", SERIAL_B, OTHER_IP, "E55-E2" }, { list[1].cast_name, list[1].serial, list[1].ip,
				list[1].model })
			assert.same({ "Room A TV", SERIAL_A, TV_IP }, { list[2].cast_name, list[2].serial, list[2].ip })
			assert.same({ { ip = "10.0.2.162", why = "port 7345: HTTP 404, not_found" } }, detail.dropped)
			assert.same({ { instance = "Kitchen TV._viziocast._tcp.local", ip = "10.0.2.162",
				why = "port 7345: HTTP 404, not_found" } }, detail.unresolved, "a VIZIO answer nobody resolved (ET A10)")
			assert.equal("2 VIZIO TVs found by mDNS", detail.text)
			assert_clean()
		end)

		it("lists the TV that answers at an address, not the one a stale record names, and keeps that record unresolved",
			function()
				tv(TV_IP, SERIAL_B, DIID_B, { cast_name = "Room B TV" })
				responder({ TV_IP }, { eth = "00005e0053b1" }) -- TV A's old record, now TV B's address
				local answers = run(function(done) d:find_all(done) end)
				local list, detail = answers[1][1], answers[1][2]
				assert.equal(1, #list)
				assert.equal(SERIAL_B, list[1].serial)
				assert.is_nil(list[1].mac_eth, "a record of another DIID adds nothing (ET A20)")
				assert.equal("Room B TV", list[1].cast_name)
				assert.same({ { instance = "Room A TV._viziocast._tcp.local", ip = TV_IP,
					why = "another TV answers at its address" } }, detail.unresolved)
				assert_clean()
			end)

		it("checks the announced port, then 7345, and 9000 only last (never first)", function()
			tv(TV_IP, SERIAL_A, DIID_A, { port = 9000 })
			responder({ TV_IP }, { port = 9000 })
			local list = run(function(done) d:find_all(done) end)[1][1]
			assert.same({ TV_IP .. ":7345", TV_IP .. ":9000" }, identified())
			assert.equal(9000, list[1].port)
			lan.identifies = {}
			tv(TV_IP)
			lan.mdns = {}
			responder({ TV_IP }, { port = 8443 })
			list = run(function(done) d:find_all(done) end)[1][1]
			assert.same({ TV_IP .. ":8443", TV_IP .. ":7345" }, identified())
			assert.equal(7345, list[1].port)
			assert_clean()
		end)

		it("answers an empty list after about 3 s when nothing answers", function()
			local answers = run(function(done) d:find_all(done) end)
			assert.same({}, answers[1][1])
			assert.equal("no VIZIO TV answered", answers[1][2].text)
			assert.same({}, answers[1][2].unresolved)
			assert.same({}, lan.identifies)
			assert_clean()
		end)

		it("sends the query after 1.5 s when Director reports no ONLINE", function()
			lan.online = false
			tv(TV_IP)
			responder({ TV_IP })
			local t0 = c4.now_ms
			local list = run(function(done) d:find_all(done) end)[1][1]
			assert.equal(discovery.ONLINE_WAIT_MS, lan.queries[1].at - t0)
			assert.equal(1, #list)
			assert_clean()
		end)

		it("takes a second call while one runs into the same search", function()
			tv(TV_IP)
			responder({ TV_IP })
			local a, b = {}, {}
			d:find_all(function(list) a[#a + 1] = list end)
			c4.advance(2000)
			d:find_all(function(list) b[#b + 1] = list end, DIID_A)
			c4.advance(60000)
			assert.equal(1, #a)
			assert.equal(1, #b)
			assert.same(a[1], b[1])
			assert.equal(1, #calls("NetConnect"))
			assert_clean()
		end)

		it("creates the binding once per run of the Lua, connects it again per search, creates it after a reload", function()
			tv(TV_IP)
			responder({ TV_IP })
			run(function(done) d:find_all(done) end)
			run(function(done) d:find_all(done) end)
			assert.equal(1, #calls("CreateNetworkConnection"))
			assert.equal(2, #calls("NetConnect"))
			load() -- a Director restart or a driver update: the module's Lua runs again
			assert.equal(1, #run(function(done) d:find_all(done) end)[1][1])
			assert.equal(2, #calls("CreateNetworkConnection"))
			assert_clean()
		end)

		it("ignores answers outside a search, and passes other bindings on", function()
			assert.is_true(d:received(BINDING, PORT, answer({ ips = { TV_IP } }, 1)))
			assert.is_true(d:status_changed(BINDING, PORT, "OFFLINE"))
			assert.is_true(d:received(BINDING, PORT, nil))
			assert.is_false(d:received(6001, 7345, "HTTP/1.1 200 OK\r\n"))
			assert.is_false(d:status_changed(6001, 7345, "ONLINE"))
			assert.is_false(d:status_changed("6009", PORT, "ONLINE"))
			assert.is_true(d:owns("6008"))
			assert.equal(2, d.late)
			assert.equal(0, #c4.active_timers())
		end)

		it("counts a malformed answer, never raises, and keeps the good ones", function()
			tv(TV_IP)
			responder({ TV_IP }, { garbage = true })
			responder({ TV_IP })
			local answers = run(function(done) d:find_all(done) end)
			assert.equal(1, #answers[1][1])
			assert.equal(2, answers[1][2].mdns.rejected, "the garbage, once per query")
			assert_clean()
		end)

		it("drops an answer to another query, and never checks an address on the internet", function()
			tv(TV_IP)
			responder({ TV_IP }, { qid = 1 })
			responder({ dotted(8, 8, 8, 8) }, { name = "Far TV", diid = DIID_B, host = "far", from = dotted(8, 8, 8, 8) })
			local answers = run(function(done) d:find_all(done) end)
			assert.same({}, answers[1][1])
			assert.same({}, lan.identifies)
			assert.equal(2, answers[1][2].mdns.rejected, "the other query's answer, twice")
			assert_clean()
		end)

		it("on OS 4.x also checks the sender's address: a record with no A, or a stale A", function()
			tv(MOVED)
			responder({}, { from = MOVED })
			local list = run(function(done) d:find_all(done) end)[1][1]
			assert.equal(MOVED, list[1].ip)
			lan.mdns = {}
			lan.identifies = {}
			responder({ TV_IP }, { from = MOVED }) -- the A record is the old address
			list = run(function(done) d:find_all(done) end)[1][1]
			assert.equal(1, #list)
			assert.equal(MOVED, list[1].ip)
			assert.same({ TV_IP .. ":7345", MOVED .. ":7345" }, identified())
			assert_clean()
		end)

		it("ends with an error, and nothing open, when the connection cannot be opened or the query sent", function()
			lan.connect_raises = true
			local answers = run(function(done) d:find_all(done) end)
			assert.same({}, answers[1][1])
			assert.truthy(answers[1][2].text:find("could not open the mDNS connection", 1, true))
			lan.connect_raises = false
			lan.send_raises = true
			answers = run(function(done) d:find_all(done) end)
			assert.truthy(answers[1][2].text:find("could not send the mDNS query", 1, true))
			assert.equal(0, #c4.active_timers())
			assert.is_false(d:busy())
		end)

		it("takes the stored TV's answer after a flood of others, past the 32-answer cap, and checks it first", function()
			for i = 1, 40 do
				responder({ "10.0.3." .. i }, { name = "TV " .. i, host = "tv" .. i,
					diid = string.format("00000000-0000-4000-8000-0000000000%02X", i) })
			end
			tv(MOVED)
			responder({ MOVED })
			discovery.IDENTITY_MAX = 3
			local answers = run(function(done) d:find_all(done, { serial = SERIAL_A, diid = DIID_A }) end)
			assert.equal(MOVED .. ":7345", identified()[1], "the wanted DIID's address first")
			assert.equal(1, #answers[1][1])
			local detail = answers[1][2]
			assert.equal(30, detail.unchecked, "32 parsed others and the wanted one, three checked")
			assert.truthy(#detail.unresolved >= 30, "every unchecked answer is unresolved")
			assert_clean()
		end)

		it("gives up on an identity check after IDENTIFY_WAIT_MS, cancels it, and goes on", function()
			lan.hang["10.0.2.162"] = true
			responder({ "10.0.2.162" }, { name = "Hung TV", host = "hung", diid = DIID_B })
			tv(TV_IP)
			responder({ TV_IP })
			local answers = run(function(done) d:find_all(done) end)
			assert.equal(1, #answers[1][1])
			assert.equal(1, lan.cancels)
			assert.equal("port 7345: no answer within 12 s", answers[1][2].dropped[1].why)
			assert_clean()
		end)

		it("runs the default identity check over C4:url with no key, through vz.proto", function()
			local proto = {
				device_info = function() return { method = "GET", path = "/state/device/deviceinfo", auth = false } end,
				headers = function() return { ["Content-Type"] = "application/json" } end,
				url = function(host, port, path) return "https://" .. host .. ":" .. port .. path end,
				classify = function(code, body)
					local v = json.decode(body)
					return { ok = code == 200, kind = code == 200 and "ok" or "not_found", items = v and v.ITEMS or {} }
				end,
				parse_device_info = function(result)
					local v = result.items[1].VALUE
					return { serial = v.S, diid = v.D, model = v.M, cast_name = v.C }
				end,
			}
			load({ identify = false, proto = proto })
			responder({ TV_IP })
			local answers = {}
			d:find_all(function(...) answers[#answers + 1] = { ... } end)
			c4.advance(3100)
			local t = assert(c4.last_transfer())
			assert.equal("https://10.0.2.160:7345/state/device/deviceinfo", t.url)
			assert.is_nil(t.headers.AUTH)
			assert.is_false(t.options.ssl_verify_peer)
			t:respond(200, json.encode({ ITEMS = { { VALUE = { S = SERIAL_A, D = DIID_A, M = "E65-E1", C = "Room A TV" } } } }))
			c4.advance(1000)
			assert.equal(1, #answers)
			assert.equal(SERIAL_A, answers[1][1][1].serial)
			assert_clean()
		end)
	end)

	describe("find_paired", function()
		local STORED

		before_each(function()
			setup()
			STORED = { serial = SERIAL_A, diid = DIID_A, port = 7345 }
		end)

		it("finds the stored TV at its new address by mDNS, without a single TCP connect", function()
			tv(MOVED)
			responder({ MOVED })
			local answers = run(function(done) d:find_paired(STORED, TV_IP, done) end)
			local item, how, detail = answers[1][1], answers[1][2], answers[1][3]
			assert.equal(MOVED, item.ip)
			assert.equal("mdns", how)
			assert.equal("found by mDNS", detail.text)
			assert.same({ MOVED .. ":7345" }, identified(), "found at the first address: the last one is not needed")
			assert.same({}, lan.tcp.connects)
			assert_clean()
		end)

		it("checks the answers naming its DIID first, then those naming none, then the rest, then the last address",
			function()
				tv(OTHER_IP, SERIAL_B, DIID_B)
				responder({ OTHER_IP }, { name = "Room B TV", host = "b", diid = DIID_B })
				responder({ "10.0.2.162" }, { name = "Nameless", host = "n", diid = false })
				responder({ "10.0.2.163" }, { name = "Stale", host = "s" })
				lan.not_tv["10.0.2.162"] = true
				lan.not_tv["10.0.2.163"] = true
				local answers = run(function(done) d:find_paired(STORED, TV_IP, done) end)
				assert.same({ nil, "not_found" }, { answers[1][1], answers[1][2] })
				assert.same({ "10.0.2.163:7345", "10.0.2.162:7345", OTHER_IP .. ":7345", TV_IP .. ":7345" }, identified())
				local detail = answers[1][3]
				assert.equal("not found (no answer checked out)", detail.text)
				assert.equal(1, #detail.items, "the other TV it saw, for identity.decide")
				assert.equal(SERIAL_B, detail.items[1].serial)
				assert.same({}, lan.tcp.connects, "never a sweep without a click (ET A3, A5)")
				assert_clean()
			end)

		it("never returns another TV, even one answering where a record of its DIID points", function()
			tv(MOVED, SERIAL_B, DIID_B)
			responder({ MOVED }) -- names DIID A
			local answers = run(function(done) d:find_paired(STORED, nil, done) end)
			assert.is_nil(answers[1][1])
			assert.equal("not_found", answers[1][2])
			assert.equal(SERIAL_B, answers[1][3].items[1].serial)
			assert_clean()
		end)

		it("finds the TV at its last address on another port, with no mDNS answer (ET A11)", function()
			tv(TV_IP, SERIAL_A, DIID_A, { port = 7345 })
			local answers = run(function(done) d:find_paired({ serial = SERIAL_A, diid = DIID_A, port = 9000 }, TV_IP,
				done) end)
			assert.equal("address", answers[1][2])
			assert.equal(7345, answers[1][1].port)
			assert.equal("found at its last address", answers[1][3].text)
			assert.same({ TV_IP .. ":7345" }, identified(), "7345 first, before the stored 9000")
			lan.identifies = {}
			tv(TV_IP, SERIAL_A, DIID_A, { port = 9000 })
			answers = run(function(done) d:find_paired({ serial = SERIAL_A, diid = DIID_A, port = 9000 }, TV_IP, done) end)
			assert.equal(9000, answers[1][1].port)
			assert.same({ TV_IP .. ":7345", TV_IP .. ":9000" }, identified())
			assert_clean()
		end)

		it("matches the serial alone when asked by serial, and both when asked by record", function()
			tv(MOVED, SERIAL_A, "00000000-0000-4000-8000-0000000000B3")
			responder({ MOVED }, { diid = "00000000-0000-4000-8000-0000000000B3" })
			local answers = run(function(done) d:find_paired(SERIAL_A, nil, done) end)
			assert.equal(MOVED, answers[1][1].ip)
			answers = run(function(done) d:find_paired(STORED, nil, done) end)
			assert.is_nil(answers[1][1], "another DIID: left to identity.decide's offer")
			assert.equal(1, #answers[1][3].items)
			assert_clean()
		end)

		it("never checks a last address on the internet", function()
			local answers = run(function(done) d:find_paired(STORED, dotted(8, 8, 8, 8), done) end)
			assert.equal("not found (no mDNS answer)", answers[1][3].text)
			assert.same({}, lan.identifies)
			assert_clean()
		end)

		it("refuses a want without a serial, sending nothing", function()
			local answers = run(function(done) d:find_paired({ diid = DIID_A }, TV_IP, done) end)
			assert.same({ nil, "error" }, { answers[1][1], answers[1][2] })
			assert.same({}, calls("NetConnect"))
		end)

		it("takes a second call for the same TV into the running search; another TV cancels it", function()
			tv(MOVED)
			responder({ MOVED })
			local a, b, c = {}, {}, {}
			d:find_paired(STORED, nil, function(...) a[#a + 1] = { ... } end)
			d:find_paired(STORED, nil, function(...) b[#b + 1] = { ... } end)
			d:find_paired({ serial = SERIAL_B, diid = DIID_B }, nil, function(...) c[#c + 1] = { ... } end)
			c4.advance(60000)
			assert.equal("cancelled", a[1][2])
			assert.equal("cancelled", b[1][2])
			assert.equal("not_found", c[1][2])
			assert_clean()
		end)
	end)

	describe("check", function()
		before_each(function() setup() end)

		it("checks one address on the stored port's list, 7345 before 9000", function()
			tv(TV_IP, SERIAL_A, DIID_A, { port = 9000 })
			local answers = run(function(done) d:check(TV_IP, 9000, done) end)
			assert.equal(SERIAL_A, answers[1][1].serial)
			assert.equal(9000, answers[1][1].port)
			assert.same({ TV_IP .. ":7345", TV_IP .. ":9000" }, identified())
			assert_clean()
		end)

		it("says not_tv when something answered, unreachable when nothing did", function()
			lan.not_tv[TV_IP] = true
			local answers = run(function(done) d:check(TV_IP, nil, done) end)
			assert.same({ nil, "port 7345: HTTP 404, not_found", "not_tv" }, answers[1])
			answers = run(function(done) d:check(OTHER_IP, { 7345, 7345, "x" }, done) end)
			assert.same({ nil, "port 7345: no answer (7: Couldn't connect to server)", "unreachable" }, answers[1])
			answers = run(function(done) d:check("", 7345, done) end)
			assert.same({ nil, "no address or port to check", "unreachable" }, answers[1])
			assert_clean()
		end)

		it("shares one check of an address between two callers", function()
			tv(TV_IP)
			local a = run(function(done)
				d:check(TV_IP, 7345, done)
				d:check(TV_IP, 7345, done)
			end)
			assert.equal(2, #a)
			assert.equal(1, #lan.identifies)
			assert_clean()
		end)

		it("takes an answer without a serial as no TV's", function()
			load({ identify = function(_, _, done) c4:SetTimer(5, function() done({ model = "E65-E1" }) end) end })
			local answers = run(function(done) d:check(TV_IP, 7345, done) end)
			assert.same({ nil, "port 7345: an answer without a serial number", "not_tv" }, answers[1])
		end)
	end)

	describe("find_subnet", function()
		before_each(function() setup() end)

		it("sweeps the controller's /24 on TCP 7345 only, at most 4 at once, and lists the TVs that check out", function()
			tv(TV_IP)
			lan.not_tv["10.0.2.30"] = true
			lan.refuse["10.0.2.31"] = true
			local t0 = c4.now_ms
			local answers = run(function(done) d:find_subnet(done) end)
			local list, detail = answers[1][1], answers[1][2]
			assert.equal(1, #list)
			assert.same({ TV_IP, "sweep", SERIAL_A }, { list[1].ip, list[1].how, list[1].serial })
			assert.equal(253, #lan.tcp.connects, "the /24 but the controller itself")
			assert.same({ [7345] = 253 }, lan.tcp.ports, "never another port")
			assert.equal(CONTROLLER:gsub("%.10$", ".11"), lan.tcp.connects[1], "outward from the controller")
			assert.is_true(lan.tcp.max_live <= discovery.SWEEP_IN_FLIGHT)
			assert.equal("searched 10.0.2.x: 1 VIZIO TV (of 2 address(es) that accept port 7345)", detail.text)
			assert.equal(t0, c4.persist[discovery.STORE_LAST_SWEEP], "recorded before it ran")
			assert.equal(1, #detail.dropped)
			assert_clean()
		end)

		it("covers the given address's /24 first, then the controller's", function()
			assert.same({ "10.0.3", "10.0.2" }, d:subnet_nets("10.0.3.40"))
			assert.equal("Search every address of 10.0.3.x and 10.0.2.x (about 4 minutes)",
				discovery.subnet_label(d:subnet_nets("10.0.3.40")))
			assert.equal("Search every address of 10.0.2.x (about 2 minutes)", discovery.subnet_label(d:subnet_nets()))
			assert.is_nil(discovery.subnet_label({}))
			local plan = discovery.sweep_plan({ "10.0.3.40", CONTROLLER }, { CONTROLLER }, 2)
			assert.same({ "10.0.3.40", "10.0.3.41", "10.0.3.39" }, { plan.hosts[1], plan.hosts[2], plan.hosts[3] })
			assert.equal(254 + 253, #plan.hosts)
		end)

		it("runs at most once an hour, clicked or not, and remembers it across a restart", function()
			run(function(done) d:find_subnet(done) end)
			local answers = run(function(done) d:find_subnet(done) end, 1000)
			assert.same({}, answers[1][1])
			assert.is_true(answers[1][2].limited)
			assert.truthy(answers[1][2].text:find("at most once an hour", 1, true))
			assert.is_true(answers[1][2].next_sweep_ms > c4.now_ms)
			load() -- a Director restart
			answers = run(function(done) d:find_subnet(done) end, 1000)
			assert.is_true(answers[1][2].limited, "the persisted time holds")
			c4.advance(discovery.SWEEP_INTERVAL_MS)
			lan.tcp.connects = {}
			answers = run(function(done) d:find_subnet(done) end)
			assert.is_nil(answers[1][2].limited)
			assert.equal(253, #lan.tcp.connects)
			assert_clean()
		end)

		it("refuses a network that could be on the internet, and a search with nothing to search", function()
			lan.controller = nil
			local answers = run(function(done) d:find_subnet(done, dotted(8, 8, 8, 8)) end)
			assert.same({}, answers[1][1])
			assert.equal("no network to search: " .. dotted(8, 8, 8, 8) .. " is not a private network; no controller address",
				answers[1][2].text)
			assert.same({}, lan.tcp.connects)
			assert.same({ false, "not a private network" }, { discovery.searchable(dotted(8, 8, 8, 8)) })
			assert.is_true(discovery.searchable("192.168.1.20"))
			assert.is_true(discovery.searchable("172.31.0.1"))
			assert.is_false((discovery.searchable(dotted(172, 32, 0, 1))))
		end)

		it("says so on a controller without C4:CreateTCPClient", function()
			c4.CreateTCPClient = nil
			local answers = run(function(done) d:find_subnet(done) end)
			assert.equal("the search of 10.0.2.x failed: no C4:CreateTCPClient on this controller", answers[1][2].text)
			assert_clean()
		end)

		it("checks at most IDENTITY_MAX addresses that accepted", function()
			discovery.IDENTITY_MAX = 1
			tv(TV_IP)
			tv(OTHER_IP, SERIAL_B, DIID_B)
			local answers = run(function(done) d:find_subnet(done) end)
			assert.equal(1, #answers[1][1])
			assert.equal(1, answers[1][2].unchecked)
			assert_clean()
		end)
	end)

	describe("stop", function()
		before_each(function() setup() end)

		it("inside the mDNS window: no answer afterwards, the binding disconnected, no timer left", function()
			tv(TV_IP)
			responder({ TV_IP })
			local answers = {}
			d:find_all(function(...) answers[#answers + 1] = { ... } end)
			c4.advance(500)
			d:stop()
			c4.advance(60000)
			assert.same({}, answers)
			assert_clean()
			d:find_all(function(...) answers[#answers + 1] = { ... } end)
			c4.advance(60000)
			assert.same({}, answers, "the instance does nothing more")
		end)

		it("inside an identity check and a sweep: every client closed, every check cancelled, no answer", function()
			lan.hang[TV_IP] = true
			responder({ TV_IP })
			local answers = {}
			d:find_all(function(...) answers[#answers + 1] = { ... } end)
			d:find_subnet(function(...) answers[#answers + 1] = { ... } end)
			c4.advance(3500)
			assert.is_true(lan.tcp.live > 0)
			d:stop()
			c4.advance(400000)
			assert.same({}, answers)
			assert.is_true(lan.cancels >= 1)
			assert_clean()
		end)
	end)

	it("keeps the search ladder of ET A3: 5 s, 60 s, 2, 5 and 10 min, then every 15 min", function()
		setup()
		assert.same({ 5000, 60000, 120000, 300000, 600000, 900000, 900000 }, { discovery.ladder_ms(1),
			discovery.ladder_ms(2), discovery.ladder_ms(3), discovery.ladder_ms(4), discovery.ladder_ms(5),
			discovery.ladder_ms(6), discovery.ladder_ms(40) })
		assert.equal(5000, discovery.ladder_ms(nil))
		assert.equal(30000, discovery.ON_SEARCH_AGAIN_MS)
	end)
end)
