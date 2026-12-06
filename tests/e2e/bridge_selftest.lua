-- The transport itself (level 1 of the end-to-end harness, docs/v1-design.md
-- §7, W7): before any driver code is trusted to it, tests/helpers/real_net.lua
-- must carry the fake runtime's C4:url transfers and UDP datagrams to the fake
-- TV and back the way Director would. Run by tools/e2e_tv.sh (never by busted
-- or CI): loopback only.
--
-- Checks: an HTTPS GET of deviceinfo through C4:url (verification off, as the
-- contract's §1.7 sets it) reaching the fake's listener at the placeholder
-- address 10.0.2.160:7345; the SetOption defaults of API 35_url/_12-SetOption
-- (verification on fails, fail_on_error turns a 403 into curl 22, and off
-- hands the 403's JSON over); a PUT with its body and the AUTH header; the
-- routes (a closed port refused, a host that is not routed silent in fake
-- time only); an mDNS query through the UDP helper, and through the ctx.net
-- that vz.discovery takes, answered as the E65 answers it; the TV's clock
-- following the runtime's; and, last, /violations empty.
--
-- The fake: the defaults of tools/e2e_tv.sh (on, Quick Start), PIN 4321.
-- e2e:fake --pin 4321

package.path = "tests/?.lua;src/?.lua;src/vizio_smartcast/?.lua;" .. package.path

local lib = require("e2e.lib")
local fake = require("helpers.fake_c4")
local json = require("dkjson")

local check, expect, eq = lib.check, lib.expect, lib.eq
local LABEL = lib.LABEL

lib.quiet_log()
local T = lib.tv()
local c4 = fake.install_c4()
T:use(c4)

-- One transfer through the fake runtime's C4:url: the outcome once OnDone ran.
local function transfer(method, url, opts)
	opts = opts or {}
	local outcome
	local t = C4:url()
	if opts.options then
		t:SetOptions(opts.options)
	end
	t:OnDone(function(_, responses, err_code, err_msg)
		outcome = { responses = responses, err = err_code, msg = err_msg, at = c4.now_ms }
	end)
	local started = c4.now_ms
	if method == "PUT" then
		t:Put(url, opts.data or "", opts.headers or {})
	else
		t:Get(url, opts.headers or {})
	end
	local done = T:run_until(function() return outcome ~= nil end, opts.max_ms or 30000)
	expect(done, "no OnDone for ", method, " ", url)
	outcome.elapsed = outcome.at - started
	local last = outcome.responses and outcome.responses[#outcome.responses]
	outcome.code = last and last.code
	outcome.body = last and last.body
	outcome.headers = last and last.headers
	return outcome
end

local OFF = { fail_on_error = false, ssl_verify_peer = false, ssl_verify_host = false, timeout = 6,
	connect_timeout = 3 }

local function url(path, port)
	return string.format("https://%s:%d%s", LABEL, port or 7345, path)
end

check("an HTTPS GET of deviceinfo through C4:url reaches the fake at 10.0.2.160:7345", function()
	T:reset()
	local o = transfer("GET", url("/state/device/deviceinfo"), { options = OFF })
	eq(o.err, 0, "errCode")
	eq(o.code, 200, "HTTP status")
	local doc = json.decode(o.body or "")
	expect(type(doc) == "table" and doc.STATUS and doc.STATUS.RESULT == "SUCCESS", "not a SUCCESS: ",
		tostring(o.body):sub(1, 200))
	local info = doc.ITEMS[1].VALUE.SYSTEM_INFO
	eq(info.SERIAL_NUMBER, "VIZTEST0000000A", "serial")
	expect(o.headers and o.headers["x-powered-by"] == "V2SCP", "the TV's headers did not come through")
	expect(o.elapsed >= 1, "the answer came at the start instant")
	local log = T:log(10)
	eq(#log, 1, "requests the fake logged")
	eq(log[1].path, "/state/device/deviceinfo", "path logged")
	eq(log[1].device_id, nil, "an AUTH on an unauthenticated read")
end)

check("vz.proto reads the answer the transport hands back (classify, parse_device_info)", function()
	local proto = require("vz.proto")
	local o = transfer("GET", url("/state/device/deviceinfo"), { options = OFF })
	local result = proto.classify(o.code, o.body, function(text) return json.decode(text) end)
	expect(result.ok, "classify: ", tostring(result.kind))
	local info = proto.parse_device_info(result)
	eq(info.model, "E65-E1", "model")
	eq(info.diid, "00000000-0000-4000-8000-0000000000B1", "DIID")
end)

check("verification left on fails as on a controller (curl 60): the TV's CA is in no bundle", function()
	local o = transfer("GET", url("/state/device/deviceinfo"), { options = { timeout = 6, connect_timeout = 3 } })
	eq(o.err, 60, "errCode")
	local host_only = transfer("GET", url("/state/device/deviceinfo"),
		{ options = { ssl_verify_peer = false, timeout = 6, connect_timeout = 3 } })
	eq(host_only.err, 60, "errCode with only the peer check off")
end)

check("fail_on_error left on turns a 403 into curl 22; off hands over the REQUIRES_PAIRING body", function()
	local path = "/menu_native/dynamic/tv_settings/devices/current_input"
	local on = transfer("GET", url(path), { options = { ssl_verify_peer = false, ssl_verify_host = false } })
	eq(on.err, 22, "errCode with fail_on_error on")
	eq(#on.responses, 0, "responses with fail_on_error on")
	local off = transfer("GET", url(path), { options = OFF })
	eq(off.err, 0, "errCode with fail_on_error off")
	eq(off.code, 403, "HTTP status")
	expect(tostring(off.body):find("REQUIRES_PAIRING", 1, true), "no REQUIRES_PAIRING in ", tostring(off.body))
end)

check("a PUT carries its body and the AUTH header (a key press the fake logs as the paired device)", function()
	T:reset()
	T:post("/tokens", { device_id = lib.DEVICE_ID, device_name = "Control4 e2e", token = lib.TOKEN })
	local body = '{"KEYLIST":[{"CODESET":3,"CODE":8,"ACTION":"KEYPRESS"}]}'
	local o = transfer("PUT", url("/key_command/"), { options = OFF, data = body,
		headers = { ["Content-Type"] = "application/json", AUTH = lib.TOKEN } })
	eq(o.err, 0, "errCode")
	eq(o.code, 200, "HTTP status")
	local keys = T:keys()
	eq(#keys, 1, "keys the fake received")
	local entry = T:log(1)[1]
	eq(entry.method, "PUT", "method logged")
	eq(entry.device_id, lib.DEVICE_ID, "the AUTH header's owner")
	expect(not tostring(json.encode(entry)):find(lib.TOKEN, 1, true), "the token reached the fake's log")
end)

check("routes: a closed port is refused (curl 7), an unrouted host is silent in fake time only", function()
	local o = transfer("GET", url("/state/device/deviceinfo", 7346), { options = OFF })
	eq(o.err, 7, "errCode on a closed port")
	local before = #T.unrouted
	local real0 = require("helpers.real_net").real_ms()
	local s = transfer("GET", "https://10.0.2.161:7345/state/device/deviceinfo", { options = OFF })
	local real_ms = require("helpers.real_net").real_ms() - real0
	eq(s.err, 28, "errCode for a host not on the network")
	expect(s.elapsed >= 3000, "the connect timeout took ", s.elapsed, " fake ms, not 3000")
	expect(real_ms < 2000, "the silent host cost ", real_ms, " real ms")
	eq(#T.unrouted, before + 1, "unrouted hosts listed")
end)

check("a transfer that waits past its own timeout is ended by the fake's latency, in real time", function()
	T:fault("latency", { ms = 1500, count = 1 })
	local o = transfer("GET", url("/state/device/power_mode"), { options = { fail_on_error = false,
		ssl_verify_peer = false, ssl_verify_host = false, timeout = 1, connect_timeout = 1 } })
	eq(o.err, 28, "errCode")
	expect(o.elapsed >= 900 and o.elapsed < 1500, "ended after ", o.elapsed, " ms")
	T:clear_faults()
end)

check("an mDNS query through the UDP helper is answered as the E65 answers it", function()
	local vzmdns = require("vz.mdns")
	local replies, routed = T:udp_send("224.0.0.251", 5353, vzmdns.query(4242))
	expect(routed, "224.0.0.251:5353 is not routed")
	eq(#replies, 1, "answers")
	local found, msg = vzmdns.read(replies[1].data)
	expect(found, "the answer does not read: ", tostring(msg))
	eq(#found, 1, "instances")
	local h = vzmdns.hints(found[1])
	eq(found[1].ip, LABEL, "the A record")
	eq(h.port, T.api_port, "the SRV port")
	eq(h.diid, "00000000-0000-4000-8000-0000000000b1", "TXT did (normalised)")
	eq(h.model, "E65-E1", "TXT mdl")
	eq(h.mac_eth, "00:00:5E:00:53:B1", "TXT eth")
end)

check("the ctx.net of vz.discovery: ONLINE after connect, the answer through received, none after disconnect",
	function()
		local vzmdns = require("vz.mdns")
		local heard = { status = {}, data = {} }
		local target = {}
		function target:status_changed(binding, port, status)
			heard.status[#heard.status + 1] = { binding, port, status }
		end
		function target:received(binding, port, data, from)
			heard.data[#heard.data + 1] = { binding, port, data, from }
		end
		local net = T:net(function() return target end)
		net.create(6008, "224.0.0.251")
		net.connect(6008, 5353, "UDP")
		T:run_until(function() return #heard.status > 0 end, 100)
		eq(heard.status[1] and heard.status[1][3], "ONLINE", "status after connect")
		net.send(6008, 5353, vzmdns.query(7))
		T:run_until(function() return #heard.data > 0 end, 1000)
		eq(#heard.data, 1, "datagrams received")
		eq(heard.data[1][2], 5353, "the port ReceivedFromNetwork names")
		eq(heard.data[1][4], nil, "a sender address (OS 3.x passes none)")
		net.send(6008, 5353, vzmdns.query(8))
		net.disconnect(6008, 5353)
		T:wait(1000)
		eq(#heard.data, 1, "datagrams received after the disconnect")
	end)

check("the TV's clock follows the runtime's (a PIN expires after 60 s of fake time)", function()
	T:reset()
	local proto = require("vz.proto")
	local desc = proto.pair_start(lib.DEVICE_ID, "Control4 e2e")
	local o = transfer("PUT", url(desc.path), { options = OFF, data = desc.json or json.encode(desc.body),
		headers = proto.headers(desc, nil) })
	eq(o.code, 200, "pairing start")
	local p = T:pairing()
	expect(p.open, "no pairing open")
	local first = p.expires_in_s
	T:wait(30000)
	transfer("GET", url("/state/device/power_mode"), { options = OFF })
	local later = T:pairing()
	expect(later.open, "the PIN expired after 30 s")
	local spent = first - later.expires_in_s
	expect(spent >= 29 and spent <= 33, "the TV's clock moved ", spent, " s for 30 s of the runtime's")
	T:wait(31000)
	transfer("GET", url("/state/device/power_mode"), { options = OFF })
	expect(not T:pairing().open, "the PIN still shows after 61 s")
	local p2 = T:pairing()
	eq(p2.pin, nil, "PIN still readable")
end)

check("the transport kept one transfer open at a time to the TV here", function()
	eq(T.max_open[LABEL], 1, "most transfers open at once to " .. LABEL)
	local stats = T:stats()
	eq(stats.max_in_flight, 1, "the fake's max_in_flight")
end)

lib.finish(T)
