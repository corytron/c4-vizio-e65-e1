-- The SmartCast client: the driver's only door to the TV's HTTPS API
-- (docs/smartcast-client-design.md §1 and §2.2, issue #2). It holds one
-- request in flight per TV, queues the rest (vz/queue.lua: coalescing by
-- key, at most 32 key presses), puts a deadline on every transfer, turns
-- answers into results through vz.proto.classify, writes with the
-- write-then-verify primitive (set), and reports two things on its own: the
-- TV's reachability and the loss of the pairing token.
--
-- Rules it keeps (contract §1; R = docs/research/01-smartcast-api.md, ET =
-- docs/edge-cases-tv.md, EC = docs/edge-cases-control4.md):
--   - One request in flight (§1.2, R§1.7, ET T2): a TV wedges under bursts
--     (R§11.8), so nothing here ever starts a second transfer while one is
--     open, a set's steps included.
--   - SUCCESS is not proof (§1.3, ET T4): set() reads the item, writes it,
--     reads it back, and retries once, for absolute writes only, when the
--     read-back disagrees or the write answered a hashval kind. Steps and
--     toggles (opts.absolute = false) never retry; key presses (keys())
--     never retry and never coalesce.
--   - The address is read on every request (ctx.host(), ctx.port()), so an
--     address follow (ET §1) takes effect with the next transfer.
--   - TLS: peer and host verification off (§1.7, R§1.2): the TV's
--     certificate is signed by a private VIZIO CA it never sends and names
--     the platform, not the set.
--   - Never logs the token, a request body (pairing bodies carry the PIN)
--     or a response body (pairing answers carry the token).
--
-- DriverWorks calls, each through ctx so specs run on tests/helpers/fake_c4.lua
-- (SDK = ~/c4-tools/reference/docs-driverworks-api/source/includes/):
--   C4:url() returns a transfer object [SDK 35_url/_0-Header];
--   :SetOptions(t) [35_url/_13-SetOptions] with the option names of
--     [35_url/_12-SetOption]: fail_on_error = false (a 403's JSON body and a
--     404's HTML must reach classify), timeout and connect_timeout (seconds),
--     ssl_verify_peer = false, ssl_verify_host = false;
--   :OnHeaders(fn) [35_url/_9-OnHeaders]: returning true aborts the transfer;
--   :OnDone(fn(transfer, responses, errCode, errMsg)) [35_url/_8-OnDone]:
--     once per transfer, errCode 0 on success, -1 when a callback aborted it;
--     with no OnBodyChunk the body is aggregated into response.body
--     [35_url/_6-OnBody];
--   :Get(url, headers) [35_url/_5-Get], :Put(url, data, headers)
--     [35_url/_11-Put, OS 3.0 and later];
--   :Cancel() [35_url/_2-Cancel];
--   C4:SetTimer(ms, fn) with :Cancel() [SDK 34_timer/_1-SetTimer; ms > 0];
--   C4:GetTime() [SDK 34_timer/_2-GetTime].
-- Hardware facts carried over from the owner's Hue driver (its
-- docs/design.md, OS 3.4.2), each relied on here:
--   - Cancel() does not end an active transfer; it dies when its next
--     callback returns true or at its own total timeout. So a transfer this
--     client gave up on answers true from OnHeaders, and curl's own timeout
--     runs TRANSFER_GRACE_S past ours as a backstop.
--   - A transfer started inside OnHeaders or OnBodyChunk fails at once
--     (curl error 2); from OnDone or a timer it is safe. This client starts
--     transfers only from the caller's stack, OnDone or a timer.
--   - C4:JsonEncode writes Lua arrays as JSON objects even with
--     encodeArrays = true, and a KEYLIST must be a JSON array, so a PUT
--     sends vz.proto's own encoding (desc.json) or, for a descriptor
--     without one, client.json_encode below; C4:JsonEncode is never used.
--   - curl's code 28 is a timeout (seen on OS 3.4.2) [assumed for every
--     other code: curl's documentation].
--
-- API (contract §2.2):
--   local client = require("vz.client").new(ctx)
--   ctx.host(), ctx.port()  functions, read on every request (port nil:
--                           DEFAULT_PORT, R§1.1); a string or number is
--                           taken as a fixed value
--   ctx.token()             the pairing token, nil when unpaired
--   ctx.url_factory()       default function() return C4:url() end
--   ctx.timer               { set_timer = function(ms, fn) -> handle with :Cancel() }
--                           (called with a dot), default C4:SetTimer
--   ctx.now_ms()            default C4:GetTime()
--   ctx.log                 common.log's shape (debug/info/warn/error)
--   ctx.timeout_ms          per transfer, default 5000
--   ctx.proto               default require("vz.proto")
--   ctx.json_decode         handed to proto.classify (nil: its default,
--                           C4:JsonDecode)
--   ctx.max_presses         default vz.queue.MAX_PRESSES (32)
--
--   client:request(desc, done)  one descriptor through the queue
--   client:set(builder, read_desc, opts, done)  write-then-verify (see set)
--   client:keys(list, done)     key presses: proto.key_command(list)
--   client:busy(), client:cancel_all(), client:stop()
--   client:reachable()          nil (no verdict yet), true or false
--   client:paired()             a token is set and the TV has not refused it
--   client:auth_lost()          a token is set and the TV refused it
--   client.on_auth_lost(fn(result))         setter (dot or colon call)
--   client.on_reachability(fn(up, detail))  setter (dot or colon call)
--
-- done(result) is called exactly once per call, always from a timer or a
-- transfer callback (never inside request/set/keys/cancel_all), never after
-- stop(). A done that raises is logged and the queue goes on. result is
-- proto.classify's table (ok, kind, status, detail, items, item, uri) plus
-- code (HTTP status) and ms (latency), or one of the client's own kinds:
--   timeout       no answer within timeout_ms (our deadline) or curl's 28
--   unreachable   the transfer failed without an HTTP answer (refused,
--                 reset, unresolvable, could not start)
--   no_host       ctx.host() gave nothing; nothing was sent
--   unpaired      an auth = true request with no token; nothing was sent
--   refused       the request could not be built (a descriptor without a
--                 path, a body that cannot be encoded, the forbidden key
--                 (4,17) refused by proto.key_command); nothing was sent
--   http_error    a redirect (3xx), refused and not followed: the TV never
--                 redirects, and curl could carry the AUTH header along
--   superseded    a newer request with the same coalescing key replaced it
--   dropped       more than 32 key presses waited; this was the oldest
--   cancelled     cancel_all()
--   unconfirmed   set(): the write was answered but no read-back agreed
--   error         an internal error, logged
-- A response body over MAX_BODY_BYTES is refused as kind bad_json.

local queue_mod = require("vz.queue")

local client = {}

client.DEFAULT_PORT = 7345          -- the API's port on firmware 4.0 and later (R§1.1)
client.DEFAULT_TIMEOUT_MS = 5000    -- per transfer (contract §2.2)
client.CONNECT_TIMEOUT_S = 3        -- ET T6: the official app's 2 s plus a margin
client.TRANSFER_GRACE_S = 1         -- curl's own total timeout runs this far past ours (see the header)
client.MAX_BODY_BYTES = 262144      -- the TV's largest answers (menus, deviceinfo) are a few KB
client.MAX_ATTEMPTS = 2             -- set(): one write and at most one retry (§1.3, ET T3/T4)
client.SETTLE_MS = 0                -- set(): default pause between the write and its read-back
client.DEFER_MS = 1                 -- the timer that keeps done() off the caller's stack
client.CURL_TIMEOUT = 28            -- curl's "operation timed out"
client.JSON_MAX_DEPTH = 16          -- request bodies are two or three levels deep

-- PUT answers that send set() back to a fresh read and one more write
-- (contract §1.3/§2.2: "a hashval kind"). ET T3 also names
-- INVALID_PARAMETER for the same race (kind "invalid"); the contract keeps
-- to hashval, and adding invalid = true here is the whole change.
client.RETRY_KINDS = { hashval = true }

-- PUT outcomes after which the write may have run although no answer came
-- (ET T5: a timed-out PUT may have landed), so set() reads back anyway.
client.MAYBE_SENT = { timeout = true, unreachable = true }

-- JSON encoding ---------------------------------------------------------

local ESCAPES = {
	['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
	["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function escape_char(c)
	return ESCAPES[c] or string.format("\\u%04x", c:byte())
end

local function json_string(s)
	return '"' .. (s:gsub('[%c"\\]', escape_char)) .. '"'
end

-- Integers are written with %.0f, not %d: Lua 5.1's %d goes through a C
-- long, 32 bits on a 32-bit controller, and a HASHVAL can pass 2^31.
local function json_number(n)
	if n ~= n or n == math.huge or n == -math.huge then
		error("cannot encode a number that is not finite")
	end
	if n == math.floor(n) and math.abs(n) < 2 ^ 53 then
		return string.format("%.0f", n)
	end
	return string.format("%.14g", n)
end

-- A table whose keys are exactly 1..n (n > 0) is a JSON array.
local function array_length(t)
	local n = 0
	for k in pairs(t) do
		if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then
			return nil
		end
		n = n + 1
	end
	if n == 0 then
		return nil
	end
	for i = 1, n do
		if t[i] == nil then
			return nil
		end
	end
	return n
end

local encode_value -- below

local function encode_table(t, depth)
	if depth > client.JSON_MAX_DEPTH then
		error("cannot encode a table nested more than " .. client.JSON_MAX_DEPTH .. " deep")
	end
	local parts = {}
	local n = array_length(t)
	if n then
		for i = 1, n do
			parts[i] = encode_value(t[i], depth + 1)
		end
		return "[" .. table.concat(parts, ",") .. "]"
	end
	local keys = {}
	for k in pairs(t) do
		local tk = type(k)
		if tk ~= "string" and tk ~= "number" then
			error("cannot encode a key of type " .. tk)
		end
		keys[#keys + 1] = { name = tostring(k), key = k }
	end
	table.sort(keys, function(a, b) return a.name < b.name end)
	for i, entry in ipairs(keys) do
		parts[i] = json_string(entry.name) .. ":" .. encode_value(t[entry.key], depth + 1)
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

encode_value = function(v, depth)
	local tv = type(v)
	if tv == "string" then
		return json_string(v)
	elseif tv == "number" then
		return json_number(v)
	elseif tv == "boolean" then
		return tostring(v)
	elseif tv == "table" then
		return encode_table(v, depth)
	end
	error("cannot encode a value of type " .. tv)
end

-- JSON text of `value` (a string, number, boolean or table of those). Lua
-- arrays become JSON arrays, other tables objects with their keys sorted
-- (so a body is the same text every time). Raises on anything else, on a
-- number that is not finite and past JSON_MAX_DEPTH (a cycle).
function client.json_encode(value)
	return encode_value(value, 1)
end

-- The instance ----------------------------------------------------------

local methods = {}
methods.__index = methods

local function as_function(v, default)
	if type(v) == "function" then
		return v
	end
	if v == nil then
		return default
	end
	return function() return v end
end

local default_timer = {
	set_timer = function(ms, fn) return C4:SetTimer(ms, fn) end,
}

local function default_url_factory()
	return C4:url()
end

local function default_now()
	return C4:GetTime()
end

local function none()
	return nil
end

-- A setter for a listener, callable as client.on_x(fn) or client:on_x(fn).
local function setter(self, name)
	return function(a, b)
		local fn = a
		if a == self then
			fn = b
		end
		self._handlers[name] = fn
	end
end

local function notify(self, name, ...)
	if self._stopped then
		return
	end
	local fn = self._handlers[name]
	if type(fn) == "function" then
		local ok, err = pcall(fn, ...)
		if not ok then
			self._log.error("vizio client: %s listener failed: %s", name, tostring(err))
		end
	end
end

-- A timer this client owns: stop() cancels every one still pending, and a
-- callback that fires after stop() does nothing.
local function after(self, ms, fn)
	local handle
	handle = self._timer.set_timer(ms, function()
		if handle then
			self._timers[handle] = nil
		end
		if self._stopped then
			return
		end
		fn()
	end)
	if handle then
		self._timers[handle] = true
	end
	return handle
end

local function cancel_timer(self, handle)
	if handle then
		self._timers[handle] = nil
		pcall(handle.Cancel, handle)
	end
end

-- Calls cb(result) from a timer, never on the caller's stack.
local function later(self, cb, result)
	after(self, client.DEFER_MS, function() cb(result) end)
end

local function set_reachable(self, up, detail)
	if self._reachable == up then
		return
	end
	self._reachable = up
	if up then
		self._log.info("vizio client: the TV answers again")
	else
		self._log.warn("vizio client: the TV does not answer (%s)", tostring(detail))
	end
	notify(self, "reachability", up, detail)
end

-- A refused token is reported once per token value: a new pairing (a new
-- token) arms it again, and an answered keyed request on the refused token
-- (a TV that took it back after all) clears it.
local function check_auth(self, desc, token, result)
	if not desc.auth or token == nil then
		return
	end
	if result.kind == "requires_pairing" then
		if self._lost_token ~= token then
			self._lost_token = token
			self._log.warn("vizio client: the TV refused the stored token (REQUIRES_PAIRING); pair again")
			notify(self, "auth_lost", result)
		end
	elseif result.ok and self._lost_token == token then
		self._lost_token = nil
	end
end

local function classify(self, response)
	local body = response.body
	if body == nil then
		body = ""
	elseif type(body) ~= "string" then
		body = tostring(body)
	end
	if #body > client.MAX_BODY_BYTES then
		return { ok = false, kind = "bad_json", code = response.code,
			detail = string.format("response of %d bytes refused (over %d)", #body, client.MAX_BODY_BYTES) }
	end
	local ok, result = pcall(self._proto.classify, response.code, body, self._decode)
	if not ok or type(result) ~= "table" then
		return { ok = false, kind = "bad_json", code = response.code, detail = "classify: " .. tostring(result) }
	end
	if result.code == nil then
		result.code = response.code
	end
	return result
end

-- The end of a transfer (OnDone, or a timer when OnDone came inside Get/Put).
local function transfer_done(self, desc, x, token, responses, err_code, err_msg)
	if x.done then
		return
	end
	local result
	err_code = tonumber(err_code) or 0
	if x.refused then
		result = { ok = false, kind = "http_error", code = x.refused,
			detail = string.format("redirect refused (HTTP %d)", x.refused) }
		set_reachable(self, true)
	elseif err_code ~= 0 then
		local kind = err_code == client.CURL_TIMEOUT and "timeout" or "unreachable"
		result = { ok = false, kind = kind, err_code = err_code,
			detail = string.format("transfer failed (%d): %s", err_code, tostring(err_msg)) }
		set_reachable(self, false, kind)
	else
		local response = type(responses) == "table" and responses[#responses] or nil
		if type(response) ~= "table" or type(response.code) ~= "number" then
			result = { ok = false, kind = "unreachable", detail = "no response" }
			set_reachable(self, false, "no response")
		else
			result = classify(self, response)
			set_reachable(self, true)
		end
	end
	result.ms = self._now() - x.started_ms
	check_auth(self, desc, token, result)
	self._log.debug("vizio client: %s %s -> %s %s (%d ms)", x.method, tostring(desc.path), tostring(result.code or "-"),
		tostring(result.kind), result.ms)
	x.finish(result)
end

local function transfer_options(self)
	local timeout_s = math.ceil(self._timeout_ms / 1000) + client.TRANSFER_GRACE_S
	return {
		fail_on_error = false,
		timeout = timeout_s,
		connect_timeout = math.min(client.CONNECT_TIMEOUT_S, timeout_s),
		ssl_verify_peer = false,
		ssl_verify_host = false,
	}
end

-- Sends one descriptor for `job` and calls cb(result) exactly once, always
-- later (a transfer callback or a timer). The transfer record is job.xfer
-- while it is open, so kill() can abandon it.
local function send(self, job, desc, cb)
	if type(desc) ~= "table" or type(desc.path) ~= "string" or desc.path:sub(1, 1) ~= "/" then
		return later(self, cb, { ok = false, kind = "refused", detail = "request descriptor without a path" })
	end
	local method = desc.method or "GET"
	if method ~= "GET" and method ~= "PUT" then
		return later(self, cb, { ok = false, kind = "refused", detail = "method " .. tostring(method) })
	end
	local host = self._host()
	if (type(host) ~= "string" and type(host) ~= "number") or host == "" then
		return later(self, cb, { ok = false, kind = "no_host", detail = "no TV address" })
	end
	local port = self._port() or client.DEFAULT_PORT
	local token
	if desc.auth then
		token = self._token()
		if token == nil or token == "" then
			return later(self, cb, { ok = false, kind = "unpaired", detail = "no pairing token" })
		end
	end
	local proto = self._proto
	local data
	if method == "PUT" then
		data = ""
		if type(desc.json) == "string" then
			-- vz.proto's own encoding of the body: the arrays the TV expects
			-- and the explicit nulls desc.body cannot hold (app launch's MESSAGE).
			data = desc.json
		elseif desc.body ~= nil then
			local encoded, text = pcall(client.json_encode, desc.body)
			if not encoded then
				return later(self, cb, { ok = false, kind = "refused", detail = "body: " .. tostring(text) })
			end
			data = text
		end
	end
	local built_url, url = pcall(proto.url, host, port, desc.path)
	local built_headers, headers = pcall(proto.headers, desc, token)
	if not built_url or not built_headers then
		return later(self, cb, { ok = false, kind = "refused",
			detail = "proto: " .. tostring(built_url and headers or url) })
	end

	local x = { done = false, method = method, started_ms = self._now() }
	x.finish = function(result)
		if x.done then
			return
		end
		x.done = true
		cancel_timer(self, x.deadline)
		if job.xfer == x then
			job.xfer = nil
		end
		if self._stopped then
			return
		end
		cb(result)
	end

	local started, err = pcall(function()
		local t = self._url_factory()
		x.transfer = t
		job.xfer = x
		t:SetOptions(transfer_options(self))
		t:OnHeaders(function(_, response)
			if x.done then
				return true -- given up on: let Director end it now (see the header)
			end
			local code = type(response) == "table" and tonumber(response.code) or nil
			if code and code >= 300 and code <= 399 then
				x.refused = code
				return true
			end
			return false
		end)
		t:OnDone(function(_, responses, err_code, err_msg)
			if x.done then
				return
			end
			if x.starting then
				-- Inside Get/Put itself: come back from a timer, so done()
				-- never runs inside request().
				after(self, client.DEFER_MS, function()
					transfer_done(self, desc, x, token, responses, err_code, err_msg)
				end)
				return
			end
			transfer_done(self, desc, x, token, responses, err_code, err_msg)
		end)
		x.deadline = after(self, self._timeout_ms, function()
			x.deadline = nil
			if x.done then
				return
			end
			pcall(t.Cancel, t)
			set_reachable(self, false, "timeout")
			self._log.debug("vizio client: %s %s: no answer within %d ms", method, tostring(desc.path), self._timeout_ms)
			x.finish({ ok = false, kind = "timeout", ms = self._now() - x.started_ms,
				detail = string.format("no answer within %d ms", self._timeout_ms) })
		end)
		x.starting = true
		if method == "PUT" then
			t:Put(url, data, headers)
		else
			t:Get(url, headers)
		end
		x.starting = false
	end)
	if not started then
		x.starting = false
		x.done = true
		cancel_timer(self, x.deadline)
		if job.xfer == x then
			job.xfer = nil
		end
		if x.transfer then
			pcall(x.transfer.Cancel, x.transfer)
		end
		self._log.warn("vizio client: %s %s could not start: %s", method, tostring(desc.path), tostring(err))
		return later(self, cb, { ok = false, kind = "unreachable", detail = "could not start: " .. tostring(err) })
	end
end

-- Abandons whatever `job` has open: its transfer and its step timer.
local function kill(self, job)
	local x = job.xfer
	if x and not x.done then
		x.done = true
		cancel_timer(self, x.deadline)
		if x.transfer then
			pcall(x.transfer.Cancel, x.transfer)
		end
	end
	job.xfer = nil
	if job.step_timer then
		cancel_timer(self, job.step_timer)
		job.step_timer = nil
	end
end

local pump -- below

local function deliver(self, job, result)
	if self._stopped or type(job.done) ~= "function" then
		return
	end
	local ok, err = pcall(job.done, result)
	if not ok then
		self._log.error("vizio client: a request's callback failed: %s", tostring(err))
	end
end

-- Ends `job` with `result`: once, whatever calls it again later. Deferred
-- (from a timer) when asked or when called while the queue is being pumped,
-- which may be on the caller's own stack.
local function complete(self, job, result, deferred)
	if job.state == "done" then
		return
	end
	job.state = "done"
	kill(self, job)
	if self._current == job then
		self._current = nil
	end
	if not self._stopped and job.done then
		if deferred or self._pumping then
			after(self, client.DEFER_MS, function() deliver(self, job, result) end)
		else
			deliver(self, job, result)
		end
	end
	pump(self)
end

-- set(): the write-then-verify steps ---------------------------------------

local function guarded(fn, ...)
	local ok, value = pcall(fn, ...)
	if ok then
		return value
	end
	return nil
end

-- A shallow copy of `r` with `extra` on top, without nested results.
local function result_of(job, r, extra)
	local out = {}
	for k, v in pairs(r or {}) do
		if k ~= "put" and k ~= "verify" then
			out[k] = v
		end
	end
	for k, v in pairs(extra or {}) do
		out[k] = v
	end
	out.attempts = job.attempt
	out.put = job.put
	return out
end

local function expects(self, job, value, r)
	local fn = job.opts.expect
	if type(fn) ~= "function" then
		return false
	end
	local ok, met = pcall(fn, value, r)
	if not ok then
		self._log.warn("vizio client: set: expect failed: %s", tostring(met))
		return false
	end
	return met and true or false
end

-- Absolute: opts.absolute when given, else the built descriptor's
-- idempotent flag (vz.proto sets it on the absolute writes and the discrete
-- power keys, contract §1.3), else true.
local function absolute(job)
	if job.opts.absolute ~= nil then
		return job.opts.absolute and true or false
	end
	if job.idempotent ~= nil then
		return job.idempotent and true or false
	end
	return true
end

local function can_retry(job)
	return absolute(job) and job.attempt < client.MAX_ATTEMPTS
end

-- A newer job with the same key waits: this one's remaining steps would
-- only fight it (latest wins, EC R7).
local function superseded(self, job)
	return job.key ~= nil and self._queue:has_key(job.key)
end

local set_read_done, set_put_done, set_verify, set_verify_done -- below

-- One attempt: a fresh read of the item, unless `pre` is one already.
local function set_attempt(self, job, pre)
	job.attempt = job.attempt + 1
	if pre then
		return set_read_done(self, job, pre)
	end
	send(self, job, job.read_desc, function(r) set_read_done(self, job, r) end)
end

set_read_done = function(self, job, r)
	if job.state == "done" then
		return
	end
	if not r.ok then
		return complete(self, job, result_of(job, r, { stage = "read" }))
	end
	local value = guarded(self._proto.value_of, r)
	if expects(self, job, value, r) then
		return complete(self, job, result_of(job, r, { ok = true, kind = "ok", stage = "read", confirmed = true,
			skipped = job.puts == 0, value = value }))
	end
	if superseded(self, job) then
		return complete(self, job, result_of(job, nil, { ok = false, kind = "superseded", stage = "read", value = value }))
	end
	local built, desc = pcall(job.builder, guarded(self._proto.hashval_of, r))
	if not built or type(desc) ~= "table" then
		return complete(self, job, result_of(job, nil, { ok = false, kind = "refused", stage = "put",
			detail = "builder: " .. tostring(desc) }))
	end
	job.puts = job.puts + 1
	job.idempotent = desc.idempotent
	send(self, job, desc, function(pr) set_put_done(self, job, pr) end)
end

set_put_done = function(self, job, pr)
	if job.state == "done" then
		return
	end
	job.put = pr
	if client.RETRY_KINDS[pr.kind] and can_retry(job) then
		if superseded(self, job) then
			return complete(self, job, result_of(job, pr, { stage = "put", kind = "superseded", ok = false }))
		end
		self._log.info("vizio client: set: the write answered %s; one retry after a fresh read", tostring(pr.kind))
		return set_attempt(self, job, nil)
	end
	if not pr.ok and not client.MAYBE_SENT[pr.kind] then
		return complete(self, job, result_of(job, pr, { stage = "put" }))
	end
	if type(job.opts.expect) ~= "function" then
		-- Nothing to verify against: the write's own answer is the result.
		return complete(self, job, result_of(job, pr, { stage = "put" }))
	end
	local settle = tonumber(job.opts.settle_ms) or client.SETTLE_MS
	if settle > 0 then
		job.step_timer = after(self, settle, function()
			job.step_timer = nil
			set_verify(self, job)
		end)
		return
	end
	set_verify(self, job)
end

set_verify = function(self, job)
	if job.state == "done" then
		return
	end
	if superseded(self, job) then
		return complete(self, job, result_of(job, nil, { ok = false, kind = "superseded", stage = "verify" }))
	end
	send(self, job, job.read_desc, function(vr) set_verify_done(self, job, vr) end)
end

set_verify_done = function(self, job, vr)
	if job.state == "done" then
		return
	end
	if not vr.ok then
		return complete(self, job, result_of(job, nil, { ok = false, kind = "unconfirmed", stage = "verify",
			confirmed = false, code = vr.code, detail = "read-back failed: " .. tostring(vr.kind), verify = vr }))
	end
	local value = guarded(self._proto.value_of, vr)
	if expects(self, job, value, vr) then
		return complete(self, job, result_of(job, vr, { ok = true, kind = "ok", stage = "verify", confirmed = true,
			value = value, hashval = guarded(self._proto.hashval_of, vr) }))
	end
	if can_retry(job) then
		if superseded(self, job) then
			return complete(self, job, result_of(job, nil, { ok = false, kind = "superseded", stage = "verify",
				value = value }))
		end
		self._log.info("vizio client: set: the read-back disagrees (%s); one retry", tostring(value))
		-- The read-back is the fresh read: its HASHVAL is the item's current one.
		return set_attempt(self, job, vr)
	end
	complete(self, job, result_of(job, vr, { ok = false, kind = "unconfirmed", stage = "verify", confirmed = false,
		value = value, detail = "the read-back disagrees" }))
end

-- The queue ---------------------------------------------------------------

local function run(self, job)
	if job.kind == "set" then
		return set_attempt(self, job, nil)
	end
	send(self, job, job.desc, function(result) complete(self, job, result) end)
end

-- Starts the next job when none is in flight. Loops rather than recursing
-- when a job ends while it is being started.
pump = function(self)
	if self._pumping then
		self._pump_again = true
		return
	end
	self._pumping = true
	repeat
		self._pump_again = false
		if not self._stopped and self._current == nil then
			local job = self._queue:pop()
			if job then
				self._current = job
				job.state = "running"
				local ok, err = pcall(run, self, job)
				if not ok then
					self._log.error("vizio client: %s", tostring(err))
					complete(self, job, { ok = false, kind = "error", detail = tostring(err) }, true)
				end
			end
		end
	until not self._pump_again
	self._pumping = false
end

local function push(self, job)
	if self._stopped then
		self._log.debug("vizio client: stopped; request ignored")
		return false
	end
	job.state = "queued"
	local removed = self._queue:push(job)
	for _, r in ipairs(removed) do
		if r.reason == "dropped" then
			self._log.warn("vizio client: more than %d key presses waiting; the oldest was dropped",
				self._queue.max_presses)
			complete(self, r.job, { ok = false, kind = "dropped", detail = "too many key presses waiting" }, true)
		else
			self._log.debug("vizio client: a waiting %s request was replaced by a newer one", tostring(r.job.key))
			complete(self, r.job, { ok = false, kind = "superseded", detail = "replaced by a newer request" }, true)
		end
	end
	pump(self)
	return true
end

-- Public methods -----------------------------------------------------------

-- Queues one request descriptor (vz.proto's). A descriptor with a key
-- replaces a waiting one with the same key. Returns false after stop().
function methods:request(desc, done)
	return push(self, { kind = "request", key = type(desc) == "table" and desc.key or nil, desc = desc,
		done = done })
end

-- The write-then-verify primitive (contract §1.3, §2.2; ET T3, T4, T5):
--   1. read `read_desc` (the item's fresh value and HASHVAL);
--      opts.expect(value, result) already true: done, nothing written
--      (result.skipped);
--   2. PUT builder(hashval) (builder returns a vz.proto descriptor);
--   3. after opts.settle_ms (default SETTLE_MS), read `read_desc` again;
--      expect true: done, ok and confirmed.
-- One retry, only for an absolute write: opts.absolute when given, else
-- the built descriptor's idempotent flag (vz.proto sets it on the absolute
-- writes and the discrete power keys), else true. It follows a PUT that
-- answered a RETRY_KINDS kind (a fresh read, then the PUT again) or a
-- read-back that disagreed (the read-back's HASHVAL, then the PUT again). A PUT
-- refused otherwise (invalid, failure, not_found, blocked, ...) ends it; a
-- PUT that timed out may have run (ET T5), so it is read back like an
-- answered one. Without opts.expect nothing is verified: the PUT's answer
-- is the result. Before each step a newer waiting request with the same key
-- ends it as "superseded" (latest wins, EC R7).
-- opts.key: the coalescing key; default builder(nil).key.
-- result: the deciding answer's fields plus stage ("read", "put" or
-- "verify"), attempts, confirmed, skipped, value (the value read last), put
-- (the last PUT's result) and, when confirmed by a read-back, hashval.
function methods:set(builder, read_desc, opts, done)
	if type(opts) == "function" and done == nil then
		opts, done = nil, opts
	end
	opts = opts or {}
	local key = opts.key
	if key == nil and type(builder) == "function" then
		local ok, probe = pcall(builder, nil)
		if ok and type(probe) == "table" then
			key = probe.key
		end
	end
	return push(self, { kind = "set", key = key, builder = builder, read_desc = read_desc, opts = opts,
		done = done, attempt = 0, puts = 0 })
end

-- Queues key presses: proto.key_command(list), which refuses the forbidden
-- (4,17) (contract §1.5); a refused list ends as kind "refused" and sends
-- nothing. Presses never coalesce and are never retried; past 32 waiting,
-- the oldest are dropped.
function methods:keys(list, done)
	if self._stopped then
		return false
	end
	local ok, desc = pcall(self._proto.key_command, list)
	if not ok or type(desc) ~= "table" then
		self._log.warn("vizio client: key command refused: %s", tostring(desc))
		local job = { kind = "keys", press = true, done = done, state = "queued" }
		complete(self, job, { ok = false, kind = "refused", detail = tostring(desc) }, true)
		return false
	end
	return push(self, { kind = "keys", press = true, desc = desc, done = done })
end

-- True while a request is in flight or waiting.
function methods:busy()
	return self._current ~= nil or self._queue:size() > 0
end

-- Number of requests waiting (not counting the one in flight).
function methods:queued()
	return self._queue:size()
end

-- Ends every request, the one in flight included, with kind "cancelled"
-- (each done still called once, from a timer). The client stays usable.
function methods:cancel_all()
	if self._stopped then
		return
	end
	local waiting = self._queue:clear()
	if self._current then
		complete(self, self._current, { ok = false, kind = "cancelled", detail = "cancelled" }, true)
	end
	for _, job in ipairs(waiting) do
		complete(self, job, { ok = false, kind = "cancelled", detail = "cancelled" }, true)
	end
end

-- Cancels every transfer and timer for good; no callback of any kind runs
-- afterwards, and later requests are ignored.
function methods:stop()
	if self._stopped then
		return
	end
	self._stopped = true
	for _, job in ipairs(self._queue:clear()) do
		job.state = "done"
	end
	local current = self._current
	self._current = nil
	if current then
		current.state = "done"
		kill(self, current)
	end
	for handle in pairs(self._timers) do
		pcall(handle.Cancel, handle)
	end
	self._timers = {}
end

function methods:reachable()
	return self._reachable
end

function methods:paired()
	local token = self._token()
	return token ~= nil and token ~= "" and token ~= self._lost_token
end

function methods:auth_lost()
	local token = self._token()
	return token ~= nil and token ~= "" and token == self._lost_token
end

function client.new(ctx)
	ctx = ctx or {}
	local self = setmetatable({}, methods)
	self._proto = ctx.proto or require("vz.proto")
	self._log = ctx.log or require("common.log")
	self._timer = ctx.timer or default_timer
	self._url_factory = ctx.url_factory or default_url_factory
	self._now = ctx.now_ms or default_now
	self._decode = ctx.json_decode
	self._host = as_function(ctx.host, none)
	self._port = as_function(ctx.port, none)
	self._token = as_function(ctx.token, none)
	local timeout = tonumber(ctx.timeout_ms)
	self._timeout_ms = (timeout and timeout > 0) and timeout or client.DEFAULT_TIMEOUT_MS
	self._queue = queue_mod.new({ max_presses = ctx.max_presses })
	self._timers = {}
	self._handlers = {}
	self._reachable = nil
	self._lost_token = nil
	self._current = nil
	self._stopped = false
	self._pumping = false
	self.on_auth_lost = setter(self, "auth_lost")
	self.on_reachability = setter(self, "reachability")
	return self
end

return client
