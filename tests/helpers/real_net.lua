-- The end-to-end transport (docs/v1-design.md §7, W7): the fake runtime's
-- network calls (tests/helpers/fake_c4.lua) carried over real loopback to
-- the fake TV, tools/fakevizio.py. Lua 5.1 has no sockets and the project
-- takes no socket rock, so:
--   - every C4:url transfer the runtime starts is run by curl through
--     io.popen (curl is what Director's C4LuaUrl wraps: its errCodes are
--     curl's, the client's header notes 28 seen on OS 3.4.2), its answer
--     handed back through the transfer's own callbacks (t:respond, t:fail);
--   - every UDP datagram (the mDNS query of vz.discovery) goes out through a
--     small Python helper this module writes into its private directory,
--     which sends it from an ephemeral port on 127.0.0.1 and returns every
--     datagram that comes back within a short wait.
-- The end-to-end harness (tools/e2e_tv.sh, tests/e2e/) runs with it; busted
-- specs never do.
--
-- Ported from corytron/c4-awolvision-driver@e6b117d tests/helpers/real_net.lua
-- (the owner's own Apache-2.0 code): its shape (a transport object, the
-- runtime's clock moved event by event with run_until and wait, a private
-- 0700 directory, curl kept off the command line for anything secret) and
-- its base64 codec. That driver speaks raw TCP through a socket bridge in
-- its fake; this one speaks HTTPS through C4:url, so curl is the transport
-- itself and there is no bridge process.
--
--   local real_net = require("helpers.real_net")
--   local T = real_net.new(opts)
--     opts.ready        the fake's ready file (its READY line as JSON; default
--                       the environment's E2E_READY, which tools/e2e_tv.sh sets)
--     opts.c4           the runtime whose transfers and clock it serves
--                       (default: the global C4 at each call)
--     opts.trace        function(line): one line per transfer, datagram and
--                       control call (never a header, a body or a token)
--     opts.max_wait_s   caps curl's connect and total time in real seconds
--                       (a silent TV costs that much real time per request;
--                       the runtime sees a curl 28 then, as at its own
--                       connect_timeout)
--     opts.follow_clock false: leave the TV's clock alone (below)
--     opts.pass_from    true: ReceivedFromNetwork gets the sender's address
--                       (OS 4.x); default nil, as OS 3.x (the house: 3.4.3)
--     opts.routes       false: route nothing at start; default the TV label
--   T.label, T.api_port, T.mdns_port, T.control_url, T.ca   from the ready file
--
-- Routes (nothing reaches a socket that is not the fake on 127.0.0.1):
--   T:route(host, kind, alias)  kind "fake" (default): host's API port (the
--                     fake's current one) and, with alias (default true),
--                     host's 7345 (real_net.API_PORT) go to the fake's
--                     listener; any other port of the host is refused (curl
--                     7, as a closed port). "refused": every port refused.
--                     "silent": every transfer fails with curl 28 after its
--                     connect_timeout in fake time, and no real time (a host
--                     that is not on the network). A host never routed is
--                     silent too, and listed in T.unrouted.
--   At start the label real_net.LABEL (10.0.2.160, the placeholder TV, which
--   tools/e2e_tv.sh gives the fake as its mDNS A record) is routed "fake",
--   and UDP to 224.0.0.251:5353 goes to the fake's mDNS port.
--   T:route_udp(host, port, target_port)  another UDP route (nil: none)
--
-- The fake's control API (tools/fakevizio/control.py lists the routes):
--   T:control(method, path, body, query, allow_error) -> the decoded answer;
--     raises when it is not {"ok": true}, unless allow_error
--   T:get(path, query), T:post(path, body), T:patch(path, body), T:delete(path, query)
--   T:state(), T:pairing(), T:log(n), T:keys(n), T:violations(), T:stats(),
--   T:fault(kind, params), T:clear_faults(), T:reset() (after T:quiet(): no
--   request in flight at the fake), T:refresh(),
--   T:move(port, bind)  (POST /move, then the new API port is routed)
--
-- The runtime:
--   T:run_until(pred, max_ms)  moves the runtime's clock from event to event
--                     (the next timer due, the next answer due), serving
--                     every transfer the runtime started on the way, until
--                     pred() holds (true) or max_ms of fake time passed (false)
--   T:wait(ms)        run_until(never, ms)
--   T:pump()          serves what is waiting now, without moving the clock
--   T:net(get_target) a ctx.net for vz.discovery ({ create, connect, send,
--                     disconnect }); get_target() returns the object whose
--                     :status_changed(binding, port, status) and
--                     :received(binding, port, data, from) hear it
--   T:use(c4)         serve this runtime from now on (a new world): what
--                     was still due to the one before is dropped, as its
--                     controller would be gone, and T.max_open starts again
--   T:attach(env, fake)  a loaded driver (it calls T:use(env.C4)): its
--                     C4:CreateNetworkConnection, NetConnect, NetDisconnect
--                     and SendToNetwork carried as
--                     above, OnConnectionStatusChanged and
--                     ReceivedFromNetwork (fake.network_receive) called back;
--                     C4:SendWOL and C4:GetControllerNetworkAddress added as
--                     recorders when the fake runtime has none (T.wol lists
--                     the MACs sent)
--   T:udp_send(host, port, data) -> replies { { ms, from, port, data } }, routed
--   T.max_open[host]  the most transfers the runtime had open to host at once
--                     (contract rule 2: one in flight per TV), counted from
--                     the runtime's side; T.served lists every transfer
--                     { method, path, host, port, code, err, ms, at }
--   T:close()         removes the private directory
--
-- Time. HTTP runs at real time: a transfer is run by curl when the runtime
-- starts it (synchronously, so the fake's own /stats max_in_flight sees at
-- most what this process sends at once: one), and its answer is delivered at
-- the start time plus curl's measured total time, so the runtime's timers
-- that fall due meanwhile (the client's deadline) fire first, as on a
-- controller. Between transfers the runtime's clock jumps to its next event,
-- so a poll of minutes takes seconds. The TV's own clock (PIN expiry, boot
-- delay, a late input) follows the runtime's: before each transfer the
-- fake is moved on (POST /advance) by what the runtime ran ahead of real
-- time since this transport met it (follow_clock).
--
-- What C4:url does that is [assumed] here, beyond the SDK
-- (API 35_url/_12-SetOption: fail_on_error true, timeout 300 s,
-- connect_timeout 5 s, ssl_verify_peer and ssl_verify_host true by default):
-- fail_on_error with an HTTP status of 400 or more ends the transfer with
-- curl's 22 and no responses; ssl_verify_peer true checks against the
-- system's CA bundle (curl's default), which the TV's private CA is not in
-- (curl 60); ssl_verify_host true with ssl_verify_peer false fails with
-- curl 60 on the name, as libcurl checks the name on its own (curl's
-- command line cannot ask for that combination, so it is decided here).
--
-- Safety: headers (the AUTH token among them) and bodies go to curl in files
-- of a private directory (mktemp -d, mode 0700; files written under umask
-- 077), never on a command line, and are removed after each transfer. The
-- control URL must be http://127.0.0.1:<port>; every TCP connect goes to
-- the fake's listener (curl --connect-to), every datagram to 127.0.0.1.

local json = require("dkjson")

local real_net = {}

real_net.LABEL = "10.0.2.160"        -- the placeholder TV (docs/scaffold-design.md §2)
real_net.API_PORT = 7345             -- the TV's API port (vz.client DEFAULT_PORT)
real_net.MDNS_GROUP = "224.0.0.251"
real_net.MDNS_PORT = 5353
real_net.UDP_WAIT_MS = 250           -- real ms a datagram's answers are awaited
real_net.UDP_IDLE_MS = 40            -- and how long after the last one
real_net.CLOCK_SLACK_MS = 20         -- the TV's clock is moved on past this drift
real_net.CONTROL_MAX_TIME_S = 20     -- one control call
real_net.DEFAULTS = {                -- API 35_url/_12-SetOption
	fail_on_error = true,
	timeout = 300,
	connect_timeout = 5,
	ssl_verify_peer = true,
	ssl_verify_host = true,
}

local T = {}
T.__index = T

-- One shell word.
local function q(s)
	return "'" .. (tostring(s):gsub("'", "'\\''")) .. "'"
end

local function slurp(path)
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local data = f:read("*a")
	f:close()
	return data
end

local function spit(path, data)
	local f = assert(io.open(path, "wb"))
	f:write(data)
	f:close()
end

-- Base64 (RFC 4648), for the datagrams the Python helper carries.
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_INDEX = {}
for i = 1, #B64 do
	B64_INDEX[B64:byte(i)] = i - 1
end

function real_net.b64encode(data)
	local out = {}
	for i = 1, #data, 3 do
		local a, b, c = data:byte(i, i + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		local d1, d2 = math.floor(n / 262144) % 64, math.floor(n / 4096) % 64
		local d3, d4 = math.floor(n / 64) % 64, n % 64
		out[#out + 1] = B64:sub(d1 + 1, d1 + 1) .. B64:sub(d2 + 1, d2 + 1)
			.. (b and B64:sub(d3 + 1, d3 + 1) or "=") .. (c and B64:sub(d4 + 1, d4 + 1) or "=")
	end
	return table.concat(out)
end

function real_net.b64decode(text)
	text = tostring(text or ""):gsub("[^%w%+/=]", "")
	local out = {}
	for i = 1, #text, 4 do
		local n, pad = 0, 0
		for j = 0, 3 do
			local ch = text:byte(i + j)
			local v = ch and B64_INDEX[ch]
			if v == nil then
				pad = pad + 1
				v = 0
			end
			n = n * 64 + v
		end
		local bytes = string.char(math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
		out[#out + 1] = bytes:sub(1, 3 - pad)
	end
	return table.concat(out)
end

-- Real milliseconds since the epoch (GNU date; Lua 5.1 has no finer clock).
function real_net.real_ms()
	local p = assert(io.popen("date +%s%3N"))
	local text = p:read("*l")
	p:close()
	return assert(tonumber(text), "real_net: date +%s%3N gave no number")
end

-- "https://host:port/path?query" -> { scheme, host, port, path }, or nil.
function real_net.parse_url(url)
	local scheme, rest = tostring(url):match("^(%a[%w+.-]*)://(.*)$")
	if not scheme then
		return nil
	end
	scheme = scheme:lower()
	local authority, path = rest:match("^([^/?#]*)(.*)$")
	local host, port = authority:match("^([^:@]+):(%d+)$")
	if not host then
		host = authority:match("^([^:@]+)$")
	end
	if not host or host == "" then
		return nil
	end
	port = tonumber(port) or (scheme == "https" and 443 or 80)
	if path == "" then
		path = "/"
	end
	return { scheme = scheme, host = host:lower(), port = port, path = path }
end

-- The UDP helper: one datagram out from an ephemeral port of 127.0.0.1,
-- every datagram back until the wait ends, as JSON on stdout.
local UDP_HELPER = [[
import base64, json, socket, sys, time
host, port, wait_ms, idle_ms, path = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
if host != "127.0.0.1":
    sys.exit("real_net udp: loopback only, not %r" % host)
with open(path, "rb") as handle:
    data = handle.read()
sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.bind(("127.0.0.1", 0))
t0 = time.monotonic()
sock.sendto(data, (host, port))
replies = []
end = t0 + wait_ms / 1000.0
while True:
    left = end - time.monotonic()
    if left <= 0:
        break
    sock.settimeout(left)
    try:
        got, addr = sock.recvfrom(65535)
    except (TimeoutError, OSError):
        break
    now = time.monotonic()
    replies.append({"ms": int(round((now - t0) * 1000)), "from": addr[0], "port": addr[1],
                    "data_b64": base64.b64encode(got).decode("ascii")})
    end = min(end, now + idle_ms / 1000.0)
sock.close()
print(json.dumps({"replies": replies}))
]]

local function read_ready(path)
	assert(path and path ~= "", "real_net: no ready file (set E2E_READY, or pass opts.ready; tools/e2e_tv.sh does)")
	local text = slurp(path)
	assert(text, "real_net: no fake running: " .. path .. " not found (start one with tools/fakevizio.py)")
	local info = json.decode(text)
	assert(type(info) == "table", "real_net: " .. path .. " is not JSON")
	assert(type(info.control_url) == "string" and info.control_url:match("^http://127%.0%.0%.1:%d+$"),
		"real_net: the control API is on http://127.0.0.1:<port> only")
	assert(tonumber(info.api_port), "real_net: the ready file names no api_port")
	return info
end

function real_net.new(opts)
	opts = opts or {}
	local info = read_ready(opts.ready or os.getenv("E2E_READY"))
	local self = setmetatable({
		label = real_net.LABEL,
		control_url = info.control_url,
		api_port = tonumber(info.api_port),
		api_host = "127.0.0.1",
		mdns_port = tonumber(info.mdns_port),
		ca = info.ca,
		c4 = opts.c4,
		trace = opts.trace,
		max_wait_s = tonumber(opts.max_wait_s),
		follow_clock = opts.follow_clock ~= false,
		pass_from = opts.pass_from and true or false,
		routes = {},
		udp_routes = {},
		events = {},       -- { at, seq, fn }, by at then seq
		seen = setmetatable({}, { __mode = "k" }),   -- runtime -> transfers served
		open = {},         -- host -> transfers open now (runtime's view)
		max_open = {},
		served = {},
		unrouted = {},
		udp_unrouted = {},
		udp_sent = {},
		wol = {},
		seq = 0,
	}, T)
	local p = assert(io.popen("mktemp -d \"${TMPDIR:-/tmp}/c4e2e-net.XXXXXX\""))
	self.dir = p:read("*l")
	p:close()
	assert(self.dir and self.dir ~= "" and not self.dir:find("[%s']"), "real_net.new: mktemp -d failed")
	self.udp_helper = self.dir .. "/udp.py"
	spit(self.udp_helper, UDP_HELPER)
	if opts.routes ~= false then
		self:route(real_net.LABEL, "fake", true)
		if self.mdns_port then
			self:route_udp(real_net.MDNS_GROUP, real_net.MDNS_PORT, self.mdns_port)
		end
	end
	return self
end

function T:say(fmt, ...)
	if self.trace then
		self.trace(string.format(fmt, ...))
	end
end

function T:close()
	if self.dir then
		os.execute("rm -rf " .. q(self.dir))
		self.dir = nil
	end
end

function T:next_id()
	self.seq = self.seq + 1
	return self.seq
end

-- The control API ------------------------------------------------------------

local function encode_query(query)
	if not query then
		return ""
	end
	local parts = {}
	for k, v in pairs(query) do
		parts[#parts + 1] = tostring(k) .. "=" .. tostring(v):gsub("[^%w%-%._~]", function(c)
			return string.format("%%%02X", c:byte())
		end)
	end
	table.sort(parts)
	return #parts > 0 and ("?" .. table.concat(parts, "&")) or ""
end

function T:control(method, path, body, query, allow_error)
	assert(self.dir, "real_net: the transport is closed")
	local id = self:next_id()
	local args = { "curl -q -s -S --noproxy '*' --max-time", tostring(real_net.CONTROL_MAX_TIME_S), "-X", method }
	local req
	if method ~= "GET" then
		req = string.format("%s/ctl%d.json", self.dir, id)
		-- dkjson writes an empty table as [], and the control API takes objects only.
		spit(req, (body == nil or next(body) == nil) and "{}" or json.encode(body))
		args[#args + 1] = "-H 'Content-Type: application/json' --data-binary @" .. q(req)
	end
	local url = self.control_url .. path .. encode_query(query)
	args[#args + 1] = "-w " .. q("\n%{http_code}") .. " " .. q(url) .. " 2>&1"
	local p = assert(io.popen(table.concat(args, " ")))
	local out = p:read("*a")
	p:close()
	if req then
		os.remove(req)
	end
	local text, code = out:match("^(.*)\n(%d%d%d)$")
	local answer = text and json.decode(text) or nil
	self:say("control %s %s -> %s", method, path, tostring(code))
	if type(answer) ~= "table" or (answer.ok ~= true and not allow_error) then
		local why = type(answer) == "table" and answer.error or ((text or out) .. " (HTTP " .. tostring(code) .. ")")
		error("real_net: " .. method .. " " .. path .. " failed: " .. tostring(why), 2)
	end
	return answer
end

function T:get(path, query) return self:control("GET", path, nil, query) end
function T:post(path, body) return self:control("POST", path, body or {}) end
function T:patch(path, body) return self:control("PATCH", path, body or {}) end
function T:delete(path, query) return self:control("DELETE", path, {}, query) end

function T:state() return self:get("/state").state end
function T:pairing() return self:get("/pairing").pairing end
function T:log(n) return self:get("/log", { n = n or 500 }).entries end
function T:keys(n) return self:get("/keys", { n = n or 500 }).keys end
function T:violations() return self:get("/violations").violations end
function T:stats() return self:get("/stats").stats end

function T:fault(kind, params)
	local body = { kind = kind }
	for k, v in pairs(params or {}) do
		body[k] = v
	end
	return self:post("/faults", body).fault
end

function T:clear_faults()
	return self:delete("/faults").cleared
end

-- The fake's current API port and address (after a move by anyone).
function T:refresh()
	local health = self:get("/health")
	self.api_port = tonumber(health.api_port) or self.api_port
	local host = tostring(health.api_url or ""):match("^https://([%d%.]+):%d+$")
	if host then
		self.api_host = host
	end
	return self.api_port
end

-- Waits (real time, at most max_ms) until the fake has no request in
-- flight: one curl gave up on (its max-time before a latency fault ended)
-- is still held there, and would count in the next check's max_in_flight.
function T:quiet(max_ms)
	local t0 = real_net.real_ms()
	while true do
		if (tonumber(self:stats().in_flight) or 0) == 0 then
			return true
		end
		if real_net.real_ms() - t0 > (max_ms or 5000) then
			return false
		end
		os.execute("sleep 0.05")
	end
end

-- The fake as its arguments made it (state, pairings, faults, log, keys,
-- violations, stats), once no request is in flight there; its port stays
-- where a move left it. The TV's clock is taken afresh at the next transfer.
function T:reset()
	self:quiet()
	self:post("/reset", {})
	self.clock_c4 = nil
	return self:refresh()
end

-- The TV's API at another port (and address): the old one refuses.
function T:move(port, bind)
	local answer = self:post("/move", { port = port or 0, bind = bind })
	self:refresh()
	return tonumber(answer.port)
end

-- Routes -----------------------------------------------------------------------

function T:route(host, kind, alias)
	kind = kind or "fake"
	assert(kind == "fake" or kind == "refused" or kind == "silent", "real_net: a route is fake, refused or silent")
	self.routes[host] = { kind = kind, alias = alias ~= false }
end

function T:route_udp(host, port, target_port)
	self.udp_routes[host .. ":" .. tostring(port)] = target_port and tonumber(target_port) or nil
end

-- The runtime and its clock ------------------------------------------------------

function T:runtime()
	local c4 = self.c4 or rawget(_G, "C4")
	assert(type(c4) == "table" and c4.now_ms and c4.advance, "real_net: no fake runtime (C4 with now_ms, advance)")
	return c4
end

function T:use(c4)
	self.c4 = c4
	self.events = {}
	self.open = {}
	self.max_open = {}
	self.wol = {}
	return self
end

-- The TV's clock follows the runtime's: the runtime's time since this
-- transport met it, against the real time since then plus what the TV was
-- already moved on.
function T:sync_tv()
	if not self.follow_clock then
		return
	end
	local c4 = self:runtime()
	if self.clock_c4 ~= c4 then
		self.clock_c4 = c4
		self.clock_rt0 = c4.now_ms
		self.clock_real0 = real_net.real_ms()
		self.clock_moved = 0
		return
	end
	local want = c4.now_ms - self.clock_rt0
	local have = real_net.real_ms() - self.clock_real0 + self.clock_moved
	local drift = want - have
	if drift >= real_net.CLOCK_SLACK_MS then
		self:post("/advance", { seconds = drift / 1000 })
		self.clock_moved = self.clock_moved + drift
	end
end

-- An event of the transport at runtime time `at`.
function T:schedule(at, fn)
	self.seq = self.seq + 1
	local ev = { at = at, seq = self.seq, fn = fn }
	local i = #self.events
	while i >= 1 and (self.events[i].at > at) do
		i = i - 1
	end
	table.insert(self.events, i + 1, ev)
end

local function next_timer_due(c4)
	local due
	for _, timer in ipairs(c4.timers or {}) do
		if timer.active and (due == nil or timer.due < due) then
			due = timer.due
		end
	end
	return due
end

-- Serves the transfers the runtime started since the last look and delivers
-- the events due now, until nothing more happens at this time.
function T:pump()
	local c4 = self:runtime()
	for _ = 1, 10000 do
		local did = self:serve_new(c4)
		local ev = self.events[1]
		if ev and ev.at <= c4.now_ms then
			table.remove(self.events, 1)
			ev.fn()
			did = true
		end
		if not did then
			return
		end
	end
	error("real_net: 10000 steps at one instant; a loop between the driver and the transport?")
end

function T:run_until(pred, max_ms)
	local c4 = self:runtime()
	local deadline = c4.now_ms + (max_ms or 10000)
	while true do
		self:pump()
		if pred() then
			return true
		end
		if c4.now_ms >= deadline then
			return false
		end
		local target = deadline
		if self.events[1] and self.events[1].at < target then
			target = self.events[1].at
		end
		local due = next_timer_due(c4)
		if due and due < target then
			target = due
		end
		c4.advance(math.max(0, target - c4.now_ms))
	end
end

function T:wait(ms)
	return self:run_until(function() return false end, ms)
end

-- Transfers ----------------------------------------------------------------------

function T:serve_new(c4)
	local list = c4.transfers or {}
	local done = self.seen[c4] or 0
	if done >= #list then
		return false
	end
	for i = done + 1, #list do
		self.seen[c4] = i
		self:serve(c4, list[i])
	end
	return true
end

local function options_of(t)
	local o = {}
	for k, v in pairs(real_net.DEFAULTS) do
		o[k] = v
	end
	for k, v in pairs(t.options or {}) do
		o[k] = v
	end
	return o
end

local function falsy(v)
	return v == false or v == 0 or v == "0" or v == "false"
end

function T:note_open(t, host)
	local open = self.open[host] or {}
	self.open[host] = open
	local n = 0
	for other in pairs(open) do
		if other.finished then
			open[other] = nil
		else
			n = n + 1
		end
	end
	open[t] = true
	n = n + 1
	if n > (self.max_open[host] or 0) then
		self.max_open[host] = n
	end
end

function T:note_closed(t, host)
	if self.open[host] then
		self.open[host][t] = nil
	end
end

-- Hands one outcome to the transfer at `at`.
function T:deliver_at(at, t, host, outcome, record)
	self:schedule(at, function()
		self:note_closed(t, host)
		record.delivered_ms = at
		if outcome.err then
			t:fail(outcome.err, outcome.msg)
		else
			t:respond(outcome.code, outcome.body, outcome.headers)
		end
	end)
end

function T:serve(c4, t)
	local start = c4.now_ms
	local u = real_net.parse_url(t.url)
	local o = options_of(t)
	local host = u and u.host or tostring(t.url)
	local record = { method = t.method, host = host, port = u and u.port, path = u and u.path, at = start }
	self.served[#self.served + 1] = record
	self:note_open(t, host)
	local function fail(after_ms, err, msg)
		record.err, record.ms = err, after_ms
		self:say("C4:url %s %s -> curl %d (%s)", tostring(t.method), tostring(t.url), err, msg)
		self:deliver_at(start + math.max(1, after_ms), t, host, { err = err, msg = msg }, record)
	end
	local connect_ms = math.floor((tonumber(o.connect_timeout) or 5) * 1000)
	if not u then
		return fail(1, 3, "URL using bad/illegal format or missing URL")
	end
	local route = self.routes[u.host]
	if not route or route.kind == "silent" then
		if not route then
			self.unrouted[#self.unrouted + 1] = u.host .. ":" .. u.port
		end
		return fail(connect_ms, 28, string.format("Connection timed out after %d milliseconds", connect_ms))
	end
	local to_fake = route.kind == "fake" and (u.port == self.api_port or (route.alias and u.port == real_net.API_PORT))
	if not to_fake then
		return fail(1, 7, string.format("Failed to connect to %s port %d after 0 ms: Couldn't connect to server",
			u.host, u.port))
	end
	if u.scheme == "https" and falsy(o.ssl_verify_peer) and not falsy(o.ssl_verify_host) then
		return fail(5, 60, string.format("SSL: no alternative certificate subject name matches target host name '%s'",
			u.host))
	end
	self:sync_tv()
	local r = self:curl(t, u, o)
	record.code, record.err, record.ms = r.code, r.err, r.ms
	if r.err then
		self:say("C4:url %s %s -> curl %d (%s, %d ms)", t.method, t.url, r.err, tostring(r.msg), r.ms)
	else
		self:say("C4:url %s %s -> %d (%d ms)", t.method, t.url, r.code, r.ms)
	end
	if not r.err and r.code >= 400 and not falsy(o.fail_on_error) then
		r = { err = 22, msg = "The requested URL returned error: " .. r.code, ms = r.ms }
		record.err = 22
	end
	self:deliver_at(start + math.max(1, r.ms), t, host, r, record)
end

-- One curl config value: a double-quoted string with curl's escapes.
local function config_value(text)
	text = tostring(text)
	assert(not text:find("[\r\n]"), "real_net: a header with a line break")
	return '"' .. text:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

local function parse_headers(text)
	local block
	for b in (tostring(text or "") .. "\r\n\r\n"):gmatch("(.-)\r\n\r\n") do
		if b:match("^HTTP/") then
			block = b
		end
	end
	local headers = {}
	for line in (block or ""):gmatch("[^\r\n]+") do
		local name, value = line:match("^([^:%s]+):%s*(.-)%s*$")
		if name then
			headers[name] = headers[name] and (headers[name] .. ", " .. value) or value
		end
	end
	return headers
end

-- Runs one transfer through curl, synchronously; { code, headers, body, ms }
-- or { err, msg, ms }.
function T:curl(t, u, o)
	local id = self:next_id()
	local base = string.format("%s/x%d", self.dir, id)
	local cfg, input, hdr, out = base .. ".cfg", base .. ".in", base .. ".hdr", base .. ".out"
	local lines = {}
	local names = {}
	for name in pairs(t.headers or {}) do
		names[#names + 1] = tostring(name)
	end
	table.sort(names)
	for _, name in ipairs(names) do
		lines[#lines + 1] = "header = " .. config_value(name .. ": " .. tostring(t.headers[name]))
	end
	assert(os.execute("umask 077 && : > " .. q(cfg)) == 0, "real_net: cannot create a curl config")
	spit(cfg, table.concat(lines, "\n") .. "\n")
	local connect_s = tonumber(o.connect_timeout) or 5
	local total_s = tonumber(o.timeout) or 300
	if self.max_wait_s then
		connect_s = math.min(connect_s, self.max_wait_s)
		total_s = math.min(total_s, self.max_wait_s)
	end
	local args = {
		"curl -q -s -S --noproxy '*' -K", q(cfg),
		"-X", q(t.method or "GET"),
		"--connect-to", q(string.format("%s:%d:%s:%d", u.host, u.port, self.api_host, self.api_port)),
		"--connect-timeout", tostring(connect_s),
		"--max-time", tostring(total_s),
		"-D", q(hdr), "-o", q(out), "-w", q("%{json}"),
	}
	if u.scheme == "https" and falsy(o.ssl_verify_peer) then
		args[#args + 1] = "-k"
	end
	if t.data ~= nil and t.method ~= "GET" then
		os.execute("umask 077 && : > " .. q(input))
		spit(input, tostring(t.data))
		args[#args + 1] = "--data-binary @" .. q(input)
	end
	args[#args + 1] = q(t.url) .. " 2>/dev/null"
	local p = assert(io.popen(table.concat(args, " ")))
	local meta_text = p:read("*a")
	p:close()
	local headers_text = slurp(hdr)
	local body = slurp(out) or ""
	for _, f in ipairs({ cfg, input, hdr, out }) do
		os.remove(f)
	end
	local meta = json.decode(meta_text or "")
	assert(type(meta) == "table", "real_net: curl gave no -w JSON: " .. tostring(meta_text))
	local ms = math.floor((tonumber(meta.time_total) or 0) * 1000 + 0.5)
	local exit = tonumber(meta.exitcode) or 0
	if exit ~= 0 then
		return { err = exit, msg = tostring(meta.errormsg or ("curl error " .. exit)), ms = ms }
	end
	return { code = tonumber(meta.http_code) or 0, headers = parse_headers(headers_text), body = body, ms = ms }
end

-- UDP ----------------------------------------------------------------------------

-- One datagram to host:port through its route; the replies, in order, with
-- their real latency, and whether it was routed (an unrouted datagram goes
-- nowhere, as one to a host that is not there).
function T:udp_send(host, port, data)
	local target = self.udp_routes[tostring(host) .. ":" .. tostring(port)]
	self.udp_sent[#self.udp_sent + 1] = { host = host, port = port, bytes = #tostring(data), routed = target ~= nil }
	if not target then
		self.udp_unrouted[#self.udp_unrouted + 1] = tostring(host) .. ":" .. tostring(port)
		self:say("UDP %s:%s (%d bytes) -> not routed", tostring(host), tostring(port), #tostring(data))
		return {}, false
	end
	local input = string.format("%s/u%d.in", self.dir, self:next_id())
	spit(input, tostring(data))
	local cmd = table.concat({ "python3 -I", q(self.udp_helper), "127.0.0.1", tostring(target),
		tostring(real_net.UDP_WAIT_MS), tostring(real_net.UDP_IDLE_MS), q(input) }, " ")
	local p = assert(io.popen(cmd))
	local text = p:read("*a")
	p:close()
	os.remove(input)
	local answer = json.decode(text or "")
	assert(type(answer) == "table" and type(answer.replies) == "table", "real_net: the UDP helper failed: "
		.. tostring(text))
	local out = {}
	for _, r in ipairs(answer.replies) do
		out[#out + 1] = { ms = tonumber(r.ms) or 0, from = r.from, port = r.port, data = real_net.b64decode(r.data_b64) }
	end
	self:say("UDP %s:%s (%d bytes) -> %d answer(s)", tostring(host), tostring(port), #tostring(data), #out)
	return out, true
end

-- The network connections of one runtime (C4:CreateNetworkConnection and
-- the rest), as Director keeps them: binding -> { address, open = { port = kind } }.
-- on_status(binding, port, status) and on_receive(binding, port, data, from)
-- are called back from the run loop.
function T:connections(on_status, on_receive)
	local conns = {}
	local api = {}
	function api.create(binding, address)
		conns[binding] = { address = address, open = {} }
	end
	function api.connect(binding, port, kind)
		local c = conns[binding]
		if not c then
			self:say("NetConnect(%s, %s) on a binding with no address: nothing connects", tostring(binding),
				tostring(port))
			return
		end
		c.open[port] = kind or "TCP"
		local now = self:runtime().now_ms
		self:schedule(now + 1, function()
			if c.open[port] then
				on_status(binding, port, "ONLINE")
			end
		end)
	end
	function api.disconnect(binding, port)
		local c = conns[binding]
		if c and c.open[port] then
			c.open[port] = nil
			local now = self:runtime().now_ms
			self:schedule(now + 1, function() on_status(binding, port, "OFFLINE") end)
		end
	end
	function api.send(binding, port, data)
		local c = conns[binding]
		if not c or not c.open[port] then
			return
		end
		local now = self:runtime().now_ms
		local replies = self:udp_send(c.address, port, data)
		for _, r in ipairs(replies) do
			local from = self.pass_from and self.label or nil
			self:schedule(now + math.max(1, r.ms), function()
				if c.open[port] then
					on_receive(binding, port, r.data, from)
				end
			end)
		end
	end
	return api
end

function T:net(get_target)
	return self:connections(function(binding, port, status)
		local target = get_target()
		if target and target.status_changed then
			target:status_changed(binding, port, status)
		end
	end, function(binding, port, data, from)
		local target = get_target()
		if target and target.received then
			target:received(binding, port, data, from)
		end
	end)
end

function T:attach(env, fake)
	local c4 = env.C4
	self:use(c4)
	self.env = env
	local api = self:connections(function(binding, port, status)
		if type(env.OnConnectionStatusChanged) == "function" then
			fake.as(env, env.OnConnectionStatusChanged, binding, port, status)
		end
	end, function(binding, port, data, from)
		fake.network_receive(env, binding, port, data, from)
	end)
	local create, connect, disconnect, send = c4.CreateNetworkConnection, c4.NetConnect, c4.NetDisconnect,
		c4.SendToNetwork
	c4.CreateNetworkConnection = function(me, binding, address, kind)
		create(me, binding, address, kind)
		api.create(binding, address)
	end
	c4.NetConnect = function(me, binding, port, kind, suppress)
		connect(me, binding, port, kind, suppress)
		api.connect(binding, port, kind)
	end
	c4.NetDisconnect = function(me, binding, port)
		disconnect(me, binding, port)
		api.disconnect(binding, port)
	end
	c4.SendToNetwork = function(me, binding, port, data)
		send(me, binding, port, data)
		api.send(binding, port, data)
	end
	-- Recorders for the calls the fake runtime lacks (API
	-- 32_serial_network_device/_22-SendWOL: C4:SendWOL(mac, port), nothing
	-- returned; _5-GetControllerNetworkAddress: the controller's address).
	if c4.SendWOL == nil then
		c4.SendWOL = function(_, mac, port)
			c4.calls[#c4.calls + 1] = { name = "SendWOL", args = { mac, port } }
			self.wol[#self.wol + 1] = tostring(mac)
		end
	end
	if c4.GetControllerNetworkAddress == nil then
		c4.GetControllerNetworkAddress = function()
			c4.calls[#c4.calls + 1] = { name = "GetControllerNetworkAddress", args = {} }
			return "10.0.2.10"
		end
	end
	return self
end

return real_net
