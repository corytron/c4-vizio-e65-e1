-- vz/store.lua: what the driver keeps across restarts (docs/v1-design.md D4,
-- D5; docs/edge-cases-control4.md §2.1, §5 and §8): the token encrypted and
-- bound to the TV that issued it, the DEVICE_ID drawn once, the identity,
-- address and open-pairing records, memory as the truth after load, nothing
-- deleted by a failed read, and no secret in a summary. Runs against
-- tests/helpers/fake_c4.lua's persistence (it records the encrypted flag);
-- placeholders only.
local fake = require("helpers.fake_c4")
local store_mod = require("vz.store")

local TOKEN = "Zx-TEST-TOKEN-NOT-REAL"
local SERIAL = "VIZTEST0000000A"
local DIID = "00000000-0000-4000-8000-0000000000B1"
local TV = { serial = SERIAL, diid = DIID, model = "E65-E1", port = 7345, mac_eth = "00:00:5E:00:53:B1",
	cast_name = "Room A TV" }

local function count(c4, name, key)
	local n = 0
	for _, call in ipairs(c4.calls) do
		if call.name == name and (key == nil or call.args[1] == key) then
			n = n + 1
		end
	end
	return n
end

describe("vz.store", function()
	local c4
	local log = require("common.log")
	local sink = log.sink

	before_each(function()
		c4 = fake.install_c4()
		log.sink = function() end
	end)

	after_each(function()
		log.sink = sink
	end)

	it("starts empty: no token, no identity, an empty address record", function()
		local s = store_mod.new()
		assert.same({}, s:load())
		assert.is_nil(s:token())
		assert.is_false(s:paired())
		assert.equal("none", s:token_state())
		assert.is_nil(s:identity())
		assert.is_nil(s:attempt())
		local rec = s:address()
		assert.is_false(rec.ever)
		assert.same({}, rec.follows)
	end)

	it("keeps the token encrypted and its TV in a plain record (D4)", function()
		local s = store_mod.new()
		s:load()
		assert.is_true(s:set_identity(TV))
		assert.is_true(s:set_token(TOKEN, TV, 1764892800, "Control4"))
		assert.equal(TOKEN, c4.persist["vz.token"])
		assert.is_true(c4.persist_encrypted["vz.token"])
		assert.is_nil(c4.persist_encrypted["vz.pairing"])
		assert.equal(SERIAL, c4.persist["vz.pairing"].serial)
		assert.equal(TOKEN, s:token())
		assert.is_true(s:paired())
		assert.equal(1764892800, s:pairing().at)
		assert.equal("Control4", s:pairing().name)
	end)

	it("hands the token out only for the TV that issued it (T96)", function()
		local s = store_mod.new()
		s:load()
		s:set_identity(TV)
		s:set_token(TOKEN, TV, 1764892800, "Control4")
		-- Another TV is now the stored one (Use This Address): the token stays, unused.
		s:set_identity({ serial = "VIZTEST0000000B", diid = DIID, model = "M55-E0" })
		assert.is_nil(s:token())
		assert.equal("other_tv", s:token_state())
		assert.equal(TOKEN, c4.persist["vz.token"])
		-- The same serial with another DIID is another TV too (a reset).
		s:set_identity({ serial = SERIAL, diid = "00000000-0000-4000-8000-0000000000B2" })
		assert.equal("other_tv", s:token_state())
		-- Back to the TV that issued it.
		s:set_identity(TV)
		assert.equal(TOKEN, s:token())
		s:clear_identity()
		assert.equal("no_identity", s:token_state())
		assert.is_nil(s:token())
	end)

	it("refuses a token that cannot travel as a header, or one without a TV", function()
		local s = store_mod.new()
		s:load()
		for _, bad in ipairs({ "", "two words", "line\nbreak", string.rep("a", 257), 1234, false }) do
			local ok, why = s:set_token(bad, TV, 1)
			assert.is_nil(ok)
			assert.equal("not a usable token", why)
		end
		local ok, why = s:set_token(TOKEN, { model = "E65-E1" }, 1)
		assert.is_nil(ok)
		assert.equal("no TV identity for the token", why)
		assert.is_nil(c4.persist["vz.token"])
	end)

	it("reads back what an earlier run stored", function()
		local s = store_mod.new()
		s:load()
		s:set_identity(TV)
		s:set_token(TOKEN, TV, 1764892800, "Control4")
		s:set_address({ ever = true, follows = { 100, 200 }, found_by = "mDNS", known = "10.0.2.160",
			written = "10.0.2.160" })
		local again = store_mod.new()
		assert.same({}, again:load())
		assert.equal(TOKEN, again:token())
		assert.equal(SERIAL, again:identity().serial)
		assert.equal("00:00:5E:00:53:B1", again:identity().mac_eth)
		local rec = again:address()
		assert.is_true(rec.ever)
		assert.same({ 100, 200 }, rec.follows)
		assert.equal("10.0.2.160", rec.known)
	end)

	it("reports a token that is not usable and never deletes it (EC L15, T4)", function()
		c4.persist["vz.token"] = 42 -- what a value that did not decrypt might look like
		c4.persist["vz.identity"] = { model = "no serial" }
		local s = store_mod.new()
		local problems = s:load()
		assert.is_true(#problems >= 2)
		assert.is_nil(s:token())
		assert.is_nil(s:identity())
		assert.equal(42, c4.persist["vz.token"])
		assert.equal(0, count(c4, "PersistDeleteValue"))
	end)

	it("reports a token stored without the TV it belongs to", function()
		c4.persist["vz.token"] = TOKEN
		local problems = store_mod.new():load()
		local found = false
		for _, p in ipairs(problems) do
			found = found or p:find("without the TV", 1, true) ~= nil
		end
		assert.is_true(found)
	end)

	it("deletes the token and its pairing on Forget Pairing (EC C4)", function()
		local s = store_mod.new()
		s:load()
		s:set_identity(TV)
		s:set_token(TOKEN, TV, 1)
		assert.is_true(s:clear_token())
		assert.is_nil(c4.persist["vz.token"])
		assert.is_nil(c4.persist["vz.pairing"])
		assert.is_nil(s:token())
		assert.equal(SERIAL, s:identity().serial) -- the identity stays
	end)

	it("draws the DEVICE_ID once from C4:UUID and keeps it (ET PR10)", function()
		local uuids = 0
		local s = store_mod.new({ uuid = function()
			uuids = uuids + 1
			return "1A2B3C4D-5E6F-4A1B-8C2D-0123456789AB"
		end })
		s:load()
		local id = s:device_id()
		assert.equal("c4vz-15-0123456789ab", id)
		assert.equal(id, s:device_id())
		assert.equal(1, uuids)
		assert.equal(id, c4.persist["vz.device_id"])
		local again = store_mod.new({ uuid = function() error("must not be asked") end })
		again:load()
		assert.equal(id, again:device_id())
	end)

	it("falls back to math.random and the clock where C4:UUID is missing", function()
		local s = store_mod.new({ uuid = function() return nil end })
		s:load()
		local id = s:device_id()
		assert.truthy(id:match("^c4vz%-15%-%x%x%x%x%x%x%x%x%x%x%x%x$"))
		c4.persist["vz.device_id"] = nil
		c4.device_id = 16
		local other = store_mod.new({ uuid = function() return nil end })
		other:load()
		assert.are_not.equal(id, other:device_id())
	end)

	it("builds DEVICE_IDs only from a device id and enough hex", function()
		assert.equal("c4vz-9020-abcdef012345", store_mod.make_device_id(9020, "ABCDEF012345FFFF"))
		assert.is_nil(store_mod.make_device_id(9020, "abc"))
		assert.equal("c4vz-0-abcdef012345", store_mod.make_device_id(nil, "abcdef012345"))
	end)

	it("normalises the identity and writes it only when it changes", function()
		local s = store_mod.new()
		s:load()
		assert.is_true(s:set_identity({ serial = " " .. SERIAL .. " ", diid = DIID:upper(), mac_wifi = "00005E0053B2",
			port = "7345" }))
		local rec = s:identity()
		assert.equal(SERIAL, rec.serial)
		assert.equal(DIID:lower(), rec.diid)
		assert.equal("00:00:5E:00:53:B2", rec.mac_wifi)
		assert.equal(7345, rec.port)
		local writes = count(c4, "PersistSetValue", "vz.identity")
		assert.is_false(s:set_identity(rec))
		assert.equal(writes, count(c4, "PersistSetValue", "vz.identity"))
		local ok, why = s:set_identity({ model = "no serial" })
		assert.is_nil(ok)
		assert.equal("no serial number", why)
	end)

	it("keeps the fields of a newer record it does not know (EC T5)", function()
		c4.persist["vz.address"] = { v = 7, ever = true, known = "10.0.2.160", future = "kept" }
		local s = store_mod.new()
		s:load()
		s:set_address({ ever = true, known = "10.0.2.161", found_by = "typed" })
		assert.equal("kept", c4.persist["vz.address"].future)
		assert.equal(7, c4.persist["vz.address"].v)
		assert.equal("10.0.2.161", c4.persist["vz.address"].known)
	end)

	it("drops what fails its check in the address record and keeps the rest", function()
		local s = store_mod.new()
		s:load()
		s:set_address({ ever = "yes", pending = "line\nbreak", follows = { 5, "x", 1 / 0, 7 }, found_by = "typed" })
		local rec = s:address()
		assert.is_false(rec.ever)
		assert.is_nil(rec.pending)
		assert.same({ 5, 7 }, rec.follows)
		assert.equal("typed", rec.found_by)
	end)

	it("keeps the open pairing until it is cleared", function()
		local s = store_mod.new()
		s:load()
		assert.is_nil((s:set_attempt({ host = "10.0.2.160" })))
		assert.is_true(s:set_attempt({ device_id = "c4vz-15-0123456789ab", req_token = 4242, challenge_type = 1,
			host = "10.0.2.160", port = 7345, at = 1764892800 }))
		local again = store_mod.new()
		again:load()
		assert.equal(4242, again:attempt().req_token)
		assert.is_true(again:clear_attempt())
		assert.is_nil(c4.persist["vz.pairing_attempt"])
		assert.is_false(again:clear_attempt())
	end)

	it("answers from memory after load (EC T7)", function()
		local s = store_mod.new()
		s:load()
		local reads = count(c4, "PersistGetValue")
		s:set_identity(TV)
		s:set_token(TOKEN, TV, 1)
		for _ = 1, 3 do
			assert.equal(TOKEN, s:token())
			assert.equal(SERIAL, s:identity().serial)
		end
		assert.equal(reads, count(c4, "PersistGetValue"))
	end)

	it("catches a storage call that raises", function()
		local s = store_mod.new({
			get = function() error("database gone") end,
			set = function() error("database gone") end,
			delete = function() error("database gone") end,
			log = { debug = function() end, info = function() end, warn = function() end, error = function() end },
		})
		local problems = s:load()
		assert.is_true(#problems > 0)
		local ok, why = s:set_identity(TV)
		assert.is_nil(ok)
		assert.equal("persist failed", why)
		assert.is_nil(s:identity())
	end)

	it("never puts the token or a whole serial in its summary", function()
		local s = store_mod.new()
		s:load()
		s:set_identity(TV)
		s:set_token(TOKEN, TV, 1764892800)
		s:set_attempt({ device_id = "c4vz-15-0123456789ab", req_token = 7, host = "10.0.2.160", port = 7345 })
		local line = s:summary()
		assert.is_nil(line:find(TOKEN, 1, true))
		assert.is_nil(line:find(SERIAL, 1, true))
		assert.truthy(line:find("000A", 1, true))
		assert.truthy(line:find("paired on", 1, true))
	end)

	it("takes the token out of a log line", function()
		local s = store_mod.new()
		s:load()
		s:set_identity(TV)
		s:set_token(TOKEN, TV, 1)
		local redact = s:redactor()
		assert.equal("sent [redacted] twice: [redacted]", redact("sent " .. TOKEN .. " twice: " .. TOKEN))
		assert.equal('{"AUTH_TOKEN":"[redacted]"}', s:redact('{"AUTH_TOKEN":"Zx-TEST-TOKEN-NOT-REAL-OTHER"}'))
		assert.equal("AUTH: [redacted]", s:redact("AUTH: Zx-TEST-TOKEN-NOT-REAL-2"))
		assert.equal("serial …000A at 10.0.2.160", s:redact("serial …000A at 10.0.2.160"))
	end)
end)
