-- vz/pairing.lua: pairing on a click (docs/v1-design.md D4, D5, D21, §4;
-- docs/edge-cases-tv.md §5; docs/edge-cases-control4.md §5): the address
-- checked first, one start, the PIN window, one pair, the token stored only
-- while its attempt is open and proved by one keyed read, every error
-- terminal, one cancel per attempt left open (at its end, at destroy, at the
-- next late init), and never the PIN or the token in a log. Runs on
-- tests/helpers/fake_c4.lua (timers, the clock, url transfers for the
-- straight cancels) with the real vz.store and vz.proto, a stub client whose
-- answers are TV-shaped JSON classified by vz.proto, and a stub address;
-- placeholders only.
local fake = require("helpers.fake_c4")
local json = require("dkjson")
local proto = require("vz.proto")
local store_mod = require("vz.store")
local pairing_mod = require("vz.pairing")

local TOKEN = "Zx-TEST-TOKEN-NOT-REAL"
local PIN = "0427"
local TV_A = { ip = "10.0.2.160", port = 7345, serial = "VIZTEST0000000A",
	diid = "00000000-0000-4000-8000-0000000000b1", model = "E65-E1", cast_name = "Room A TV" }

local function decode(text)
	return json.decode(text)
end

-- A client result as vz.client hands it on: proto.classify of a TV answer.
local function tv(result, item, code)
	return proto.classify(code or 200, json.encode({ STATUS = { RESULT = result, DETAIL = result }, ITEM = item }),
		decode)
end

local function started(req)
	return tv("SUCCESS", { PAIRING_REQ_TOKEN = req or 4242, CHALLENGE_TYPE = 1 })
end

local function paired_answer(token)
	return tv("SUCCESS", { AUTH_TOKEN = token or TOKEN })
end

local function transport(kind)
	return { ok = false, kind = kind, detail = kind }
end

local function recording_log()
	local log = { lines = {} }
	for _, level in ipairs({ "debug", "info", "warn", "error" }) do
		log[level] = function(fmt, ...)
			local ok, msg = pcall(string.format, fmt, ...)
			log.lines[#log.lines + 1] = level .. ": " .. (ok and msg or tostring(fmt))
		end
	end
	return log
end

local function stub_client()
	local c = { requests = {} }
	function c:request(desc, done) self.requests[#self.requests + 1] = { desc = desc, done = done } end
	return c
end

local function stub_address()
	local a = { gen = 1, targets = {} }
	function a:pair_target(done) self.targets[#self.targets + 1] = done end
	function a:generation() return self.gen end
	return a
end

-- Answers the oldest open request; returns it.
local function answer(client, result)
	for _, r in ipairs(client.requests) do
		if not r.answered then
			r.answered = true
			r.done(result)
			return r
		end
	end
	error("no open request")
end

local function open_paths(client)
	local out = {}
	for _, r in ipairs(client.requests) do
		if not r.answered then
			out[#out + 1] = r.desc.path
		end
	end
	return out
end

local function setup(opts)
	opts = opts or {}
	local c4 = fake.install_c4()
	local log = recording_log()
	local st = store_mod.new({ log = log, uuid = function() return "00000000-0000-4000-8000-0123456789ab" end })
	st:load()
	if opts.identity then
		st:set_identity(opts.identity)
	end
	local t = { c4 = c4, store = st, client = stub_client(), address = stub_address(), said = {}, states = {},
		paired_items = {}, log = log }
	t.p = pairing_mod.new({
		client = t.client,
		store = st,
		address = t.address,
		log = log,
		last_action = function(text) t.said[#t.said + 1] = text end,
		on_change = function(state) t.states[#t.states + 1] = state end,
		on_paired = function(item) t.paired_items[#t.paired_items + 1] = item end,
		auth_lost = opts.auth_lost,
	})
	return t
end

-- Pair TV up to the PIN on the screen.
local function to_pin(t)
	assert.is_true((t.p:start()))
	t.address.targets[#t.address.targets](TV_A.ip, 7345, TV_A)
	answer(t.client, started())
	assert.equal("waiting", t.p:state().state)
end

local function last_said(t)
	return t.said[#t.said]
end

local function never_logged(t, secret)
	for _, line in ipairs(t.log.lines) do
		assert.is_nil(line:find(secret, 1, true), line)
	end
	for _, text in ipairs(t.said) do
		assert.is_nil(text:find(secret, 1, true), text)
	end
end

local function straight_cancels(c4)
	local out = {}
	for _, x in ipairs(c4.transfers) do
		if x.method == "PUT" and x.url:find("/pairing/cancel", 1, true) then
			out[#out + 1] = x
		end
	end
	return out
end

describe("vz.pairing", function()
	it("pairs: the check, one start, the PIN, one pair, the token stored and proved (ET §5)", function()
		local t = setup({ identity = TV_A })
		assert.equal("unpaired", t.p:state().state)
		assert.equal("Not paired", t.p:state().text)
		assert.is_true((t.p:start()))
		assert.equal("starting", t.p:state().state)
		assert.equal(0, #t.client.requests) -- the address is checked first
		t.address.targets[1](TV_A.ip, 7345, TV_A)
		local start = t.client.requests[1].desc
		assert.equal("/pairing/start", start.path)
		assert.is_false(start.auth)
		assert.equal("c4vz-15-0123456789ab", start.body.DEVICE_ID)
		assert.equal("Control4", start.body.DEVICE_NAME)
		answer(t.client, started(4242))
		local st = t.p:state()
		assert.equal("waiting", st.state)
		assert.equal("PIN on screen, run Enter PIN", st.text)
		assert.equal(90, st.left_s)
		assert.equal(4242, t.store:attempt().req_token)
		assert.equal("10.0.2.160", t.store:attempt().host)
		assert.is_true((t.p:enter_pin(" " .. PIN .. " ")))
		local pair = t.client.requests[2].desc
		assert.equal("/pairing/pair", pair.path)
		assert.equal(PIN, pair.body.RESPONSE_VALUE)
		assert.equal(4242, pair.body.PAIRING_REQ_TOKEN)
		assert.equal("checking", t.p:state().state)
		answer(t.client, paired_answer())
		assert.equal(TOKEN, t.store:token())
		assert.is_true(t.c4.persist_encrypted["vz.token"])
		assert.is_nil(t.store:attempt())
		-- One keyed read proves it.
		local proof = t.client.requests[3].desc
		assert.equal(proto.current_input().path, proof.path)
		assert.is_true(proof.auth)
		answer(t.client, tv("SUCCESS", nil))
		st = t.p:state()
		assert.equal("paired", st.state)
		assert.equal("Paired", st.text)
		assert.equal(math.floor(t.c4.now_ms / 1000), st.at)
		assert.equal("Paired with Room A TV", last_said(t))
		assert.equal("VIZTEST0000000A", t.paired_items[1].serial)
		never_logged(t, PIN)
		never_logged(t, TOKEN)
	end)

	it("refuses a second Pair TV while one is open (PR5)", function()
		local t = setup()
		to_pin(t)
		local ok, text = t.p:start()
		assert.is_false(ok)
		assert.truthy(text:find("Already waiting", 1, true))
		assert.equal(1, #t.address.targets)
	end)

	it("checks the PIN before sending it and keeps the attempt open (PR9)", function()
		local t = setup()
		to_pin(t)
		for _, bad in ipairs({ "123", "12345", "12a4", "", nil }) do
			local ok = t.p:enter_pin(bad)
			assert.is_false(ok)
		end
		assert.equal(1, #t.client.requests)
		assert.equal("waiting", t.p:state().state)
	end)

	it("asks for Pair TV first when no PIN is waiting (EC C2)", function()
		local t = setup()
		local ok, text = t.p:enter_pin(PIN)
		assert.is_false(ok)
		assert.truthy(text:find("run Pair TV first", 1, true))
		assert.equal(0, #t.client.requests)
	end)

	it("cancels once when the PIN window runs out (PR1)", function()
		local t = setup()
		to_pin(t)
		t.c4.advance(pairing_mod.PIN_WINDOW_S * 1000)
		assert.same({ "/pairing/cancel" }, open_paths(t.client))
		local cancel = t.client.requests[2].desc
		assert.equal(4242, cancel.body.PAIRING_REQ_TOKEN)
		assert.equal("c4vz-15-0123456789ab", cancel.body.DEVICE_ID)
		assert.equal("unpaired", t.p:state().state)
		assert.truthy(t.p:state().why:find("PIN not entered in time", 1, true))
		assert.is_nil(t.store:attempt())
	end)

	local pin_failures = {
		{ "PAIRING_DENIED", "Wrong PIN" },
		{ "CHALLENGE_INCORRECT", "Wrong PIN" },
		{ "MAX_CHALLENGES_EXCEEDED", "Too many wrong PINs" },
		{ "FAILURE", "refused the PIN" },
	}
	for _, case in ipairs(pin_failures) do
		it("ends the attempt with one cancel on " .. case[1] .. " (PR2, PR3)", function()
			local t = setup()
			to_pin(t)
			t.p:enter_pin(PIN)
			answer(t.client, tv(case[1]))
			assert.same({ "/pairing/cancel" }, open_paths(t.client))
			assert.equal("unpaired", t.p:state().state)
			assert.truthy(last_said(t):find(case[2], 1, true))
			assert.is_nil(t.store:token())
			-- Terminal: no PIN is taken again on this attempt.
			assert.is_false((t.p:enter_pin(PIN)))
		end)
	end

	it("ends the attempt with one cancel when the PIN gets no answer", function()
		local t = setup()
		to_pin(t)
		t.p:enter_pin(PIN)
		answer(t.client, transport("timeout"))
		assert.same({ "/pairing/cancel" }, open_paths(t.client))
		assert.truthy(last_said(t):find("No answer to the PIN", 1, true))
	end)

	it("keeps the attempt open after a wrong PIN only when RETRY_PIN_ON_DENIED", function()
		local saved = pairing_mod.RETRY_PIN_ON_DENIED
		pairing_mod.RETRY_PIN_ON_DENIED = true
		local t = setup()
		to_pin(t)
		t.p:enter_pin(PIN)
		answer(t.client, tv("PAIRING_DENIED"))
		pairing_mod.RETRY_PIN_ON_DENIED = saved
		assert.equal("waiting", t.p:state().state)
		assert.same({}, open_paths(t.client))
		assert.is_true((t.p:enter_pin(PIN)))
	end)

	local start_failures = {
		{ tv("TOO_MANY_PAIRED_DEVICES"), "too many paired apps" },
		{ tv("FAILURE"), "did not accept the pairing request" },
		{ tv("MAX_CHALLENGES_EXCEEDED"), "Too many wrong PINs" },
		{ transport("timeout"), "switch it on" },
		{ transport("unreachable"), "switch it on" },
		{ tv("SUCCESS", { CHALLENGE_TYPE = 1 }), "without a pairing request" },
	}
	for _, case in ipairs(start_failures) do
		it("ends the attempt when the start answers " .. tostring(case[1].kind) .. " (" .. case[2] .. ")", function()
			local t = setup()
			t.p:start()
			t.address.targets[1](TV_A.ip, 7345, TV_A)
			answer(t.client, case[1])
			assert.equal("unpaired", t.p:state().state)
			assert.truthy(last_said(t):find(case[2], 1, true), last_said(t))
			assert.same({}, open_paths(t.client)) -- nothing to cancel, no retry
		end)
	end

	it("reports BLOCKED when it holds no attempt of its own (PR4)", function()
		local t = setup()
		t.p:start()
		t.address.targets[1](TV_A.ip, 7345, TV_A)
		answer(t.client, tv("BLOCKED"))
		assert.truthy(last_said(t):find("already pairing with another app", 1, true))
		assert.same({}, open_paths(t.client))
	end)

	it("on BLOCKED cancels its own stale attempt once, then starts once more (PR4)", function()
		local t = setup()
		t.store:set_attempt({ device_id = "c4vz-15-0123456789ab", req_token = 77, challenge_type = 1,
			host = "10.0.2.160", port = 7345 })
		t.p:start()
		t.address.targets[1](TV_A.ip, 7345, TV_A)
		answer(t.client, tv("BLOCKED"))
		assert.same({ "/pairing/cancel", "/pairing/start" }, open_paths(t.client))
		assert.equal(77, t.client.requests[2].desc.body.PAIRING_REQ_TOKEN)
		answer(t.client, tv("SUCCESS"))
		answer(t.client, tv("BLOCKED"))
		assert.equal("unpaired", t.p:state().state)
		assert.same({}, open_paths(t.client)) -- no loop
	end)

	it("ends the attempt when the address check refuses, sending nothing", function()
		local t = setup()
		t.p:start()
		t.address.targets[1](nil, nil, nil, "No answer from the TV at 10.0.2.160: switch it on")
		assert.equal("unpaired", t.p:state().state)
		assert.equal("No answer from the TV at 10.0.2.160: switch it on", t.p:state().why)
		assert.equal(0, #t.client.requests)
	end)

	it("Cancel Pairing: one cancel while waiting; nothing to cancel when idle", function()
		local t = setup()
		assert.is_false((t.p:cancel()))
		to_pin(t)
		assert.is_true((t.p:cancel()))
		assert.same({ "/pairing/cancel" }, open_paths(t.client))
		assert.equal("Pairing cancelled", last_said(t))
		assert.is_nil(t.store:attempt())
		assert.is_false((t.p:enter_pin(PIN)))
	end)

	it("Cancel Pairing during the start cancels the PIN the start brings up", function()
		local t = setup()
		t.p:start()
		t.address.targets[1](TV_A.ip, 7345, TV_A)
		assert.is_true((t.p:cancel()))
		answer(t.client, started(99))
		assert.same({ "/pairing/cancel" }, open_paths(t.client))
		assert.equal(99, t.client.requests[2].desc.body.PAIRING_REQ_TOKEN)
		assert.equal("unpaired", t.p:state().state)
	end)

	it("Cancel Pairing is refused while the PIN is with the TV", function()
		local t = setup()
		to_pin(t)
		t.p:enter_pin(PIN)
		local ok, text = t.p:cancel()
		assert.is_false(ok)
		assert.truthy(text:find("its answer decides", 1, true))
	end)

	it("Forget Pairing deletes the token and cancels an open PIN (EC C4)", function()
		local t = setup({ identity = TV_A })
		t.store:set_token(TOKEN, TV_A, 1)
		assert.equal("paired", t.p:state().state)
		to_pin(t)
		local ok, text = t.p:forget()
		assert.is_true(ok)
		assert.truthy(text:find("Mobile Devices", 1, true))
		assert.is_nil(t.store:token())
		assert.same({ "/pairing/cancel" }, open_paths(t.client))
		assert.equal("unpaired", t.p:state().state)
	end)

	it("never stores a token that arrives after Forget Pairing (Hue N-9)", function()
		local t = setup({ identity = TV_A })
		to_pin(t)
		t.p:enter_pin(PIN)
		t.p:forget()
		answer(t.client, paired_answer())
		assert.is_nil(t.store:token())
		assert.is_nil(t.c4.persist["vz.token"])
		assert.same({}, open_paths(t.client))
	end)

	it("drops a token the proof read refuses", function()
		local t = setup({ identity = TV_A })
		to_pin(t)
		t.p:enter_pin(PIN)
		answer(t.client, paired_answer())
		answer(t.client, tv("REQUIRES_PAIRING", nil, 403))
		assert.is_nil(t.store:token())
		assert.equal("unpaired", t.p:state().state)
		assert.truthy(last_said(t):find("refused the pairing it had just made", 1, true))
	end)

	it("keeps a token whose proof read only went unanswered", function()
		local t = setup({ identity = TV_A })
		to_pin(t)
		t.p:enter_pin(PIN)
		answer(t.client, paired_answer())
		answer(t.client, transport("timeout"))
		assert.equal(TOKEN, t.store:token())
		assert.equal("paired", t.p:state().state)
		assert.truthy(last_said(t):find("did not answer the first keyed read", 1, true))
	end)

	it("refuses a token that cannot travel as a header", function()
		local t = setup({ identity = TV_A })
		to_pin(t)
		t.p:enter_pin(PIN)
		answer(t.client, paired_answer("two words"))
		assert.is_nil(t.store:token())
		assert.equal("unpaired", t.p:state().state)
	end)

	it("ends the attempt when the address changes before the PIN, cancelling at the old one", function()
		local t = setup()
		to_pin(t)
		t.address.gen = 2
		local ok = t.p:enter_pin(PIN)
		assert.is_false(ok)
		local cancels = straight_cancels(t.c4)
		assert.equal(1, #cancels)
		assert.equal("https://10.0.2.160:7345/pairing/cancel", cancels[1].url)
		assert.is_false(cancels[1].options.ssl_verify_peer)
		assert.is_nil(cancels[1].headers.AUTH)
		assert.equal(1, #t.client.requests)
		assert.truthy(last_said(t):find("TV Address changed", 1, true))
	end)

	it("sends one cancel at destroy for the attempt it leaves open, and none at the next late init (D5)", function()
		local t = setup()
		to_pin(t)
		t.p:destroyed()
		local cancels = straight_cancels(t.c4)
		assert.equal(1, #cancels)
		local body = json.decode(cancels[1].data)
		assert.equal(4242, body.PAIRING_REQ_TOKEN)
		assert.is_nil(t.store:attempt())
		assert.is_nil(t.c4.persist["vz.pairing_attempt"])
		-- The PIN window's timer is gone with it.
		t.c4.advance(pairing_mod.PIN_WINDOW_S * 1000)
		assert.equal(1, #t.client.requests)
		assert.is_false((t.p:start()))
		-- The next run: nothing left to cancel.
		local next_run = setup()
		next_run.c4.persist = t.c4.persist
		assert.is_false(next_run.p:late_init())
	end)

	it("sends nothing at destroy when no attempt is open", function()
		local t = setup()
		t.p:destroyed()
		assert.equal(0, #straight_cancels(t.c4))
	end)

	it("cancels at late init an attempt a run left open without a destroy (PR13)", function()
		local t = setup()
		t.store:set_attempt({ device_id = "c4vz-15-0123456789ab", req_token = 31, challenge_type = 1,
			host = "10.0.2.161", port = 7345 })
		assert.is_true(t.p:late_init())
		local cancels = straight_cancels(t.c4)
		assert.equal(1, #cancels)
		assert.equal("https://10.0.2.161:7345/pairing/cancel", cancels[1].url)
		assert.equal(31, json.decode(cancels[1].data).PAIRING_REQ_TOKEN)
		assert.is_nil(t.store:attempt())
		assert.is_false(t.p:late_init())
	end)

	it("shows a lost pairing until the TV takes the token again (PR11)", function()
		local refused = true
		local t = setup({ identity = TV_A, auth_lost = function() return refused end })
		t.p:lost() -- not paired: nothing to lose
		assert.equal("unpaired", t.p:state().state)
		t.store:set_token(TOKEN, TV_A, 1)
		t.p:lost()
		assert.equal("lost", t.p:state().state)
		assert.equal("Pairing lost", t.p:state().text)
		assert.equal(TOKEN, t.store:token()) -- kept
		refused = false
		assert.equal("paired", t.p:state().state)
		refused = true
		t.p:recovered()
		assert.equal("paired", t.p:state().state)
	end)

	it("tells every change of state", function()
		local t = setup()
		to_pin(t)
		local kinds = {}
		for _, s in ipairs(t.states) do
			kinds[#kinds + 1] = s.state
		end
		assert.same({ "starting", "waiting" }, kinds)
	end)
end)
