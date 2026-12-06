-- Pairing with the TV (#2, docs/v1-design.md D4, D5, D21, §4's Pair TV,
-- Enter PIN, Cancel Pairing and Forget Pairing; docs/edge-cases-tv.md §5,
-- cited ET; docs/edge-cases-control4.md §2.2 L2, L6 and §5, cited EC;
-- docs/research/01-smartcast-api.md §2, cited R§2): the PIN flow on a click,
-- every error terminal for its attempt, the token stored encrypted only
-- while its attempt is open, and the one cancel this driver owes a TV it
-- left showing a PIN.
--
--   local p = require("vz.pairing").new(ctx)
--   p:start()          Pair TV: -> true | false, text
--   p:enter_pin(pin)   Enter PIN (the action's parameter, 4 digits; never a
--                      property, never stored, never logged): -> true |
--                      false, text
--   p:cancel()         Cancel Pairing: -> true | false, text
--   p:forget()         Forget Pairing: -> true, text
--   p:state()          -> { state, text, paired, left_s, at, why }
--                      state "unpaired" | "starting" | "waiting" |
--                      "checking" | "paired" | "lost"; text the Pairing row
--                      (v1 §3: "Paired", "Not paired", "PIN on screen, run
--                      Enter PIN", "Pairing lost", and while a request runs
--                      "Pairing: asking the TV" / "Pairing: checking the
--                      PIN"); left_s the PIN window's seconds left; at the
--                      epoch seconds of the pairing; why the last failure
--   p:lost()           vz.client's on_auth_lost, once vz.address's recheck
--                      says the identity is unchanged (ET PR11): the token is
--                      kept, the row reads "Pairing lost"
--   p:recovered()      a keyed request answered again on the same token
--   p:late_init()      OnDriverLateInit: one cancel for an attempt an earlier
--                      run left open without a destroy (ET PR13)
--   p:destroyed()      OnDriverDestroyed: one cancel for the attempt this
--                      run leaves open (D5, owner Q14), timers cancelled
--
-- ctx (everything but client, store and address has a default):
--   client          vz/client.lua: request(desc, done); host() and port()
--                   are vz.address's, so a pairing request goes only to the
--                   address the identity check just passed
--   store           vz/store.lua: device_id(), set_token(), clear_token(),
--                   paired(), pairing(), attempt(), set_attempt(),
--                   clear_attempt()
--   address         vz/address.lua: pair_target(done), generation()
--   proto           default vz/proto.lua (pair_start, pair_finish,
--                   pair_cancel, parse_pairing, current_input, url, headers)
--   timer(ms, fn)   one-shot, a handle with :Cancel(); default C4:SetTimer
--                   (API 34_timer/_1-SetTimer.md)
--   now_ms()        default C4:GetTime() (API 34_timer/_2-GetTime.md)
--   url_factory()   default C4:url() (API 35_url/_0-Header.md), only for
--                   the cancels sent at destroy and late init, outside the
--                   client's queue
--   log, last_action(text), on_change(state), on_paired(item)
--   auth_lost()     optional: vz.client's auth_lost(), so a refusal the TV
--                   took back ends "Pairing lost" by itself
--   device_name     default DEVICE_NAME
--
-- The flow (ET §5, R§2): Pair TV checks the address first
-- (address:pair_target: an unkeyed deviceinfo read that must answer as the
-- stored TV, or as a TV when none is stored), then sends one PUT
-- /pairing/start with this device's DEVICE_ID (vz/store.lua, drawn once,
-- ET PR10) and DEVICE_NAME; the TV shows a PIN and answers a request token.
-- The open attempt is persisted (vz.pairing_attempt: the request token,
-- the address) so a later run can cancel it. Enter PIN sends one PUT
-- /pairing/pair; the token that comes back is stored (encrypted, bound to
-- the serial and DIID the check read, vz/store.lua) only while its attempt
-- is still open (the Hue driver's N-9: a token that arrives after Forget
-- Pairing or a destroy is never stored), then one keyed read proves it.
-- /pairing/start lit the E65's screen from standby (R§1.8, live), so no
-- power-on is asked for first.
--
-- Terminal errors (ET §5: no error is retried by itself; the official app
-- never retries and cancels before pairing again):
--   start  BLOCKED (PR4: one cancel of this driver's own stale attempt, when
--          a record of one holds its request token, then one start; else
--          reported), FAILURE (PR7), TOO_MANY_PAIRED_DEVICES (PR8),
--          MAX_CHALLENGES_EXCEEDED (PR3), no answer (PR12), anything else
--   pair   PAIRING_DENIED and its kin (PR2: cancel, Pair TV again, unless
--          RETRY_PIN_ON_DENIED, false until V5 shows a session survives a
--          wrong PIN), MAX_CHALLENGES_EXCEEDED (PR3: one cancel), no answer,
--          anything else: one cancel each
--   the PIN window: PIN_WINDOW_S (PR1's 90 s; V5 measures the TV's own),
--          then one cancel
-- A PIN that is not four digits is refused before anything is sent (PR9)
-- and the attempt stays open. A second Pair TV while one is open is refused
-- (PR5). Cancel while the PIN is with the TV is refused: its answer decides
-- (Forget Pairing undoes a pairing).
--
-- The cancels this driver sends (contract §1.6; D21: nothing else under
-- /pairing/ without a click): one per attempt it started and left open,
-- through the client while the address is the attempt's, else straight to
-- the attempt's address; at destroy (D5) straight, then the persisted record
-- is deleted, so the next late init does not cancel it again; at late init
-- only when the record is still there (a run that ended without a destroy:
-- a crash, a power cut). PR6: a cancel the TV refuses is logged once,
-- nothing more. A cancel whose request token is unknown (a start still in
-- flight at a destroy) cannot be built and is not sent.
--
-- Control4 guidelines (docs/c4-av-guidelines.md): T96 (the token stored
-- encrypted, bound to the TV the identity check read, never logged), T98
-- (pairing only on a click; the PIN through an action parameter, never a
-- property), T77 (destroyed() cancels the PIN window), and T95's written
-- departure D11 for the straight cancels (peer and host verification off
-- for the TV only: its certificate chains to a private VIZIO CA it never
-- sends).
--
-- Logs: never the PIN, the token or the request token.

local log_mod = require("common.log")

local pairing = {}

pairing.DEVICE_NAME = "Control4"      -- ET PR10: the plain "Control4"
pairing.PIN_WINDOW_S = 90             -- ET PR1 (proposal; V5 measures the TV's own timeout)
pairing.RETRY_PIN_ON_DENIED = false   -- ET PR2: V5 decides
pairing.CANCEL_TIMEOUT_S = 5          -- the straight cancels (destroy, late init)
pairing.CONNECT_TIMEOUT_S = 3

pairing.TEXT = {
	paired = "Paired",
	unpaired = "Not paired",
	waiting = "PIN on screen, run Enter PIN",
	lost = "Pairing lost",
	starting = "Pairing: asking the TV",
	checking = "Pairing: checking the PIN",
}

local P = {}
P.__index = P

local function nop() end

local function cancel_timer(handle)
	if handle ~= nil then
		pcall(function() handle:Cancel() end)
	end
end

local function default_ctx(ctx)
	local out = {}
	for k, v in pairs(ctx or {}) do
		out[k] = v
	end
	assert(out.client and out.store and out.address, "vz.pairing: ctx.client, ctx.store and ctx.address are required")
	out.proto = out.proto or require("vz.proto")
	out.log = out.log or log_mod
	out.timer = out.timer or function(ms, fn) return C4:SetTimer(ms, function() fn() end) end
	out.now_ms = out.now_ms or function() return C4:GetTime() end
	out.url_factory = out.url_factory or function() return C4:url() end
	out.last_action = out.last_action or nop
	out.device_name = out.device_name or pairing.DEVICE_NAME
	return out
end

function pairing.new(ctx)
	local p = setmetatable({}, P)
	p.ctx = default_ctx(ctx)
	p.log = p.ctx.log
	p.phase = "idle"      -- "idle" | "starting" | "waiting" | "checking" (the PIN or the proof read)
	p.attempt = nil       -- the attempt this phase belongs to
	p.timer = nil         -- the PIN window
	p.is_lost = false
	p.why = nil
	p.dead = false        -- destroyed
	return p
end

-- Plumbing --------------------------------------------------------------------------

function P:_now()
	local ok, ms = pcall(self.ctx.now_ms)
	return ok and tonumber(ms) or 0
end

function P:_say(text)
	self.log.info("pairing: %s", text)
	pcall(self.ctx.last_action, text)
end

function P:_changed()
	if self.ctx.on_change then
		local ok, err = pcall(self.ctx.on_change, self:state())
		if not ok then
			self.log.error("pairing: on_change failed: %s", tostring(err))
		end
	end
end

function P:_disarm()
	cancel_timer(self.timer)
	self.timer = nil
end

-- The attempt ends: `text` says how (a failure is kept as why).
function P:_end(text, failed)
	self:_disarm()
	self.attempt = nil
	self.phase = "idle"
	self.why = failed and text or nil
	self:_changed()
	self:_say(text)
	return false, text
end

-- One cancel straight to host:port, outside the client (destroy, late init,
-- an attempt whose address is no longer the client's): fire and forget.
function P:_straight(host, port, desc)
	local proto = self.ctx.proto
	local ok, err = pcall(function()
		local t = self.ctx.url_factory()
		t:SetOptions({
			fail_on_error = false,
			timeout = pairing.CANCEL_TIMEOUT_S,
			connect_timeout = pairing.CONNECT_TIMEOUT_S,
			ssl_verify_peer = false,
			ssl_verify_host = false,
		})
		t:OnDone(function(_, responses, code)
			local r = type(responses) == "table" and responses[#responses] or nil
			self.log.info("pairing: the cancel at %s answered %s", tostring(host),
				tostring(code ~= 0 and ("error " .. tostring(code)) or (r and r.code) or "nothing"))
		end)
		t:Put(proto.url(host, port, desc.path), desc.json or "", proto.headers(desc, nil))
	end)
	if not ok then
		self.log.warn("pairing: the cancel at %s could not be sent: %s", tostring(host), tostring(err))
	end
end

-- The one cancel of an attempt (or of a persisted record of one).
function P:_send_cancel(a, straight)
	if not a or a.cancel_sent or not a.req_token or not a.host then
		return
	end
	a.cancel_sent = true
	local ctx = self.ctx
	local ok, desc = pcall(ctx.proto.pair_cancel, a.device_id or ctx.store:device_id(), a.req_token,
		a.challenge_type)
	if not ok then
		self.log.warn("pairing: no cancel could be built: %s", tostring(desc))
		return
	end
	local same = not straight and a.gen ~= nil and a.gen == ctx.address:generation()
	if same then
		ctx.client:request(desc, function(result)
			if not result.ok then
				-- PR6: reported once, nothing more.
				self.log.warn("pairing: the TV refused the cancel (%s); a PIN may stay on screen until it times out",
					tostring(result.kind))
			end
		end)
	else
		self:_straight(a.host, a.port, desc)
	end
	-- The persisted record goes with it, when it is this attempt's (a later
	-- attempt's record stays).
	local rec = ctx.store:attempt()
	if rec and rec.req_token == a.req_token then
		ctx.store:clear_attempt()
	end
end

-- Pair TV -----------------------------------------------------------------------------

function P:start()
	if self.dead then
		return false, "the driver is stopping"
	end
	if self.phase ~= "idle" then
		local text = self.phase == "waiting" and "Already waiting for the PIN: run Enter PIN (or Cancel Pairing)"
			or "Pairing is already under way"
		self:_say(text)
		return false, text
	end
	local a = { device_id = self.ctx.store:device_id() }
	self.attempt, self.phase, self.why = a, "starting", nil
	self:_changed()
	self:_say("Pair TV: checking the TV first")
	self.ctx.address:pair_target(function(host, port, item, why)
		if self.attempt ~= a then
			return -- forgotten, cancelled or destroyed meanwhile; nothing was asked of the TV
		end
		if not host then
			return self:_end(why or "No TV to pair with", true)
		end
		a.host, a.port, a.item, a.gen = host, port, item, self.ctx.address:generation()
		self:_send_start(a)
	end)
	return true, "Pair TV: checking the TV first"
end

function P:_send_start(a)
	local ctx = self.ctx
	local ok, desc = pcall(ctx.proto.pair_start, a.device_id, ctx.device_name)
	if not ok then
		return self:_end("Pairing failed: the request could not be built (" .. tostring(desc) .. ")", true)
	end
	ctx.client:request(desc, function(result)
		local parsed = ctx.proto.parse_pairing(result)
		if parsed and parsed.req_token then
			a.req_token, a.challenge_type = parsed.req_token, parsed.challenge_type or 1
		end
		if self.attempt ~= a then
			-- Dropped while the start was in flight: a PIN it brought up is
			-- this driver's to clear (contract §1.6).
			return self:_send_cancel(a)
		end
		self:_started(a, result)
	end)
end

local START_TEXT = {
	blocked = "The TV is already pairing with another app: close it, or switch the TV off for a while, then Pair TV",
	failure = "The TV did not accept the pairing request: if a PIN shows, let it time out, then Pair TV again",
	too_many_paired = "The TV holds too many paired apps: remove one on the TV (if its menu allows), then Pair TV",
	max_challenges = "Too many wrong PINs: wait a few minutes, then Pair TV",
	requires_pairing = "The TV refused the pairing request: Pair TV again",
}

function P:_started(a, result)
	local ctx = self.ctx
	if a.gen ~= ctx.address:generation() then
		self:_send_cancel(a, true)
		return self:_end("TV Address changed during pairing: Pair TV again", true)
	end
	if result.ok and a.req_token then
		ctx.store:set_attempt({ device_id = a.device_id, req_token = a.req_token, challenge_type = a.challenge_type,
			host = a.host, port = a.port, at = math.floor(self:_now() / 1000) })
		self.phase = "waiting"
		a.deadline_ms = self:_now() + pairing.PIN_WINDOW_S * 1000
		self:_arm_window(a, pairing.PIN_WINDOW_S * 1000)
		self:_changed()
		self:_say(string.format("PIN on the TV: run Enter PIN with it within %d s", pairing.PIN_WINDOW_S))
		return true
	end
	if result.ok then
		-- PR7: an answer without a request token cannot be finished or cancelled.
		return self:_end("The TV answered without a pairing request: cancel the PIN on the TV (or let it time out), "
			.. "then Pair TV again", true)
	end
	if result.kind == "blocked" and not a.retried then
		-- PR4: one cancel of this driver's own stale attempt at this address, then one start.
		local stale = ctx.store:attempt()
		if stale and stale.req_token and stale.host == a.host then
			a.retried = true
			stale.gen = a.gen
			self:_send_cancel(stale)
			self.log.info("pairing: BLOCKED; cancelled this driver's earlier attempt, starting once more")
			return self:_send_start(a)
		end
	end
	local kind = result.kind
	if kind == "timeout" or kind == "unreachable" or kind == "no_host" then
		return self:_end("No answer from the TV at " .. tostring(a.host)
			.. ": switch it on (in Eco mode it is off the network), then Pair TV", true)
	end
	local text = START_TEXT[kind]
		or string.format("Pairing failed: the TV answered %s: Pair TV again", tostring(result.status or kind))
	return self:_end(text, true)
end

function P:_arm_window(a, ms)
	self:_disarm()
	local handle
	handle = self.ctx.timer(math.max(1, ms), function()
		if self.timer == handle then
			self.timer = nil
		end
		if self.dead or self.attempt ~= a or self.phase ~= "waiting" then
			return
		end
		self:_send_cancel(a)
		self:_end("PIN not entered in time: Pair TV to try again", true)
	end)
	self.timer = handle
end

-- Enter PIN ----------------------------------------------------------------------------

function P:enter_pin(pin)
	if self.dead then
		return false, "the driver is stopping"
	end
	if self.phase ~= "waiting" then
		local text
		if self.phase == "checking" then
			text = "A PIN is already being checked"
		elseif self.phase == "starting" then
			text = "The TV has not shown a PIN yet: wait a moment, then Enter PIN"
		else
			text = "No PIN is waiting: run Pair TV first"
		end
		self:_say(text)
		return false, text
	end
	pin = pin == nil and "" or tostring(pin):match("^%s*(.-)%s*$")
	if not pin:match("^%d%d%d%d$") then
		-- PR9: checked here, never sent; the attempt stays open.
		local text = "The PIN is the 4 digits on the TV screen: run Enter PIN again"
		self:_say(text)
		return false, text
	end
	local a, ctx = self.attempt, self.ctx
	if a.gen ~= ctx.address:generation() then
		self:_send_cancel(a, true)
		return self:_end("TV Address changed during pairing: Pair TV again", true)
	end
	local ok, desc = pcall(ctx.proto.pair_finish, a.device_id, a.req_token, pin, a.challenge_type)
	if not ok then
		self:_send_cancel(a)
		return self:_end("Pairing failed: the PIN request could not be built: Pair TV again", true)
	end
	self:_disarm()
	self.phase = "checking"
	self:_changed()
	ctx.client:request(desc, function(result)
		if self.attempt ~= a then
			return -- Forget Pairing or a destroy closed the attempt: a token is never stored (Hue N-9)
		end
		self:_finished(a, result)
	end)
	return true, "Checking the PIN"
end

local PIN_TEXT = {
	pairing_denied = "Wrong PIN: run Pair TV again (the TV shows a new PIN)",
	max_challenges = "Too many wrong PINs: wait a few minutes, then Pair TV",
	timeout = "No answer to the PIN: Pair TV again",
	unreachable = "No answer to the PIN: Pair TV again",
	no_host = "No answer to the PIN: Pair TV again",
}

function P:_finished(a, result)
	local ctx = self.ctx
	local parsed = ctx.proto.parse_pairing(result)
	local token = parsed and parsed.token or nil
	if result.ok and token ~= nil then
		ctx.store:clear_attempt() -- the TV closed the attempt by pairing
		a.cancel_sent = true
		local ok, why = ctx.store:set_token(token, a.item, math.floor(self:_now() / 1000), ctx.device_name)
		if not ok then
			return self:_end("The TV paired, but its token could not be kept (" .. tostring(why) .. "): Pair TV again",
				true)
		end
		self.is_lost = false
		ctx.client:request(ctx.proto.current_input(), function(r)
			if self.attempt ~= a then
				return
			end
			if r.kind == "requires_pairing" then
				ctx.store:clear_token()
				return self:_end("The TV refused the pairing it had just made: Pair TV again", true)
			end
			self:_paired(a, r.ok)
		end)
		return
	end
	if result.ok then
		self:_send_cancel(a)
		return self:_end("The TV accepted the PIN but sent no usable token: Pair TV again", true)
	end
	if result.kind == "pairing_denied" and pairing.RETRY_PIN_ON_DENIED then
		self.phase = "waiting"
		self:_arm_window(a, math.max(1, (a.deadline_ms or 0) - self:_now()))
		self:_changed()
		self:_say("Wrong PIN: run Enter PIN again with the PIN on the TV")
		return
	end
	self:_send_cancel(a)
	local text = PIN_TEXT[result.kind]
		or string.format("The TV refused the PIN (%s): Pair TV again", tostring(result.status or result.kind))
	return self:_end(text, true)
end

function P:_paired(a, proven)
	local item = a.item
	self:_disarm()
	self.attempt, self.phase, self.why = nil, "idle", nil
	self:_changed()
	local label = type(item) == "table" and item.cast_name or nil
	local text = "Paired" .. (label and (" with " .. label) or "")
	if not proven then
		text = text .. "; the TV did not answer the first keyed read yet"
	end
	self:_say(text)
	if self.ctx.on_paired then
		local ok, err = pcall(self.ctx.on_paired, item)
		if not ok then
			self.log.error("pairing: on_paired failed: %s", tostring(err))
		end
	end
end

-- Cancel and Forget ------------------------------------------------------------------------

function P:cancel()
	local a = self.attempt
	if self.phase == "idle" or not a then
		local text = "No pairing to cancel"
		self:_say(text)
		return false, text
	end
	if self.phase == "checking" then
		local text = "The PIN is already with the TV; its answer decides (Forget Pairing undoes a pairing)"
		self:_say(text)
		return false, text
	end
	-- "starting": the start's answer, if it brings a request token, is
	-- cancelled when it comes (the attempt is no longer the open one).
	self:_send_cancel(a)
	self:_end("Pairing cancelled", false)
	return true, "Pairing cancelled"
end

function P:forget()
	local a = self.attempt
	if a and self.phase == "waiting" then
		self:_send_cancel(a)
	end
	self:_disarm()
	self.attempt, self.phase, self.why, self.is_lost = nil, "idle", nil, false
	local ok, why = self.ctx.store:clear_token()
	if not ok then
		self.log.warn("pairing: the token could not be deleted (%s)", tostring(why))
	end
	self:_changed()
	local text = "Pairing forgotten: nothing keyed is sent. The TV still lists this controller under Mobile Devices; "
		.. "Pair TV pairs again"
	self:_say(text)
	return true, text
end

-- The pairing lost and found again ------------------------------------------------------------

function P:lost()
	if not self.ctx.store:paired() or self.is_lost then
		return
	end
	self.is_lost = true
	self.log.warn("pairing: the TV refuses the token (the identity is unchanged): Pair TV to pair again")
	self:_changed()
end

function P:recovered()
	if self.is_lost then
		self.is_lost = false
		self:_changed()
	end
end

-- State -------------------------------------------------------------------------------------

function P:state()
	local store = self.ctx.store
	local paired = store:paired()
	local st = { paired = paired, why = self.why }
	if self.phase == "waiting" then
		st.state = "waiting"
		local a = self.attempt
		st.left_s = math.max(0, math.ceil(((a and a.deadline_ms or 0) - self:_now()) / 1000))
	elseif self.phase == "starting" then
		st.state = "starting"
	elseif self.phase == "checking" then
		st.state = "checking"
	elseif paired then
		local lost = self.is_lost
		if lost and self.ctx.auth_lost then
			local ok, still = pcall(self.ctx.auth_lost)
			lost = not ok or still == true
		end
		st.state = lost and "lost" or "paired"
		local rec = store:pairing()
		st.at = rec and rec.at or nil
	else
		st.state = "unpaired"
	end
	st.text = pairing.TEXT[st.state]
	return st
end

-- Lifecycle ----------------------------------------------------------------------------------

function P:late_init()
	local stale = self.ctx.store:attempt()
	if not stale then
		return false
	end
	self.log.info("pairing: an earlier run left a PIN open at %s: one cancel", tostring(stale.host))
	self:_send_cancel(stale, true)
	return true
end

function P:destroyed()
	if self.dead then
		return
	end
	local a = self.attempt
	if a and (self.phase == "waiting" or self.phase == "checking") then
		self:_send_cancel(a, true)
	end
	self:_disarm()
	self.attempt, self.phase, self.dead = nil, "idle", true
end

return pairing
