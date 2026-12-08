-- The parser fuzz corpus (#37, docs/gpu-tools-design.md section 2): every
-- input of tests/fixtures/fuzz_corpus.lua through tests/fuzz/harness.lua,
-- the guard that makes a raise or a hang a finding, and the shapes too big
-- for the fixture (packets at MAX_PACKET, pointer chains at MAX_JUMPS,
-- answers with huge arrays, deep nesting, a body past the identity check's
-- MAX_BODY), built here.
--
-- The corpus comes from the GPU toolkit's vzfuzz (VM-only): inputs mutated
-- from the TV's mDNS answer and its JSON replies, picked for the lines of
-- src/ they run and for their outcome, then shrunk. Each must give no
-- finding and the outcome recorded beside it. An outcome that changes on
-- purpose (a parser now reads more, or refuses differently) is refreshed
-- with tools/fuzz_parsers.sh --write-fixture on the VM. An input listed under
-- findings broke a parser: it stays pending here, with its error, until the
-- parser is fixed and the fixture regenerated.

local json = require("dkjson")
local harness = require("fuzz.harness")
local corpus = require("fixtures.fuzz_corpus")

local function data_of(entry)
	return harness.unhex(table.concat(entry.hex))
end

local function shown(data)
	return string.format("%q", #data > 300 and data:sub(1, 300) .. "..." or data)
end

describe("the parser fuzz corpus", function()
	local h = harness.new()

	for _, family in ipairs({ "mdns", "json" }) do
		describe(family, function()
			it("is there", function()
				assert.is_true(#corpus[family] > 0)
			end)

			for i, entry in ipairs(corpus[family]) do
				it(string.format("#%d gives %s", i, entry.expect), function()
					local data = data_of(entry)
					local v = h:run(family, { mode = entry.mode, code = entry.code, data = data })
					assert.equal("ok", v.status, string.format("%s on %s: %s\n%s", v.status, shown(data),
						tostring(v.err), tostring(v.trace)))
					assert.equal(entry.expect, v.outcome, "outcome changed for " .. shown(data)
						.. " (on purpose? tools/fuzz_parsers.sh --write-fixture on the VM)")
				end)
			end
		end)
	end

	describe("findings", function()
		for i, f in ipairs(corpus.findings) do
			pending(string.format("finding %d (%s, %s): %s", i, f.family, f.status, f.err))
		end
	end)
end)

describe("the fuzz harness's guard", function()
	local h = harness.new({ base = 200000, per_byte = 0 })

	before_each(function()
		harness.RUNNERS.loop = function()
			local n = 0
			while true do
				n = n + 1
			end
		end
		harness.RUNNERS.swallowed = function()
			-- A parser's own pcall around the loop cannot keep the hang.
			for _ = 1, 1000 do
				pcall(function()
					local n = 0
					while true do
						n = n + 1
					end
				end)
			end
			return "never", false
		end
		harness.RUNNERS.raises = function()
			local t = nil
			return t.field, false
		end
		harness.RUNNERS.fine = function(rec)
			return "len:" .. #rec.data, true
		end
	end)

	after_each(function()
		for _, k in ipairs({ "loop", "swallowed", "raises", "fine" }) do
			harness.RUNNERS[k] = nil
		end
	end)

	it("calls an endless loop a hang, even inside a pcall of the parser's own", function()
		assert.equal("hang", h:run("loop", { mode = 0, code = 0, data = "" }).status)
		assert.equal("hang", h:run("swallowed", { mode = 0, code = 0, data = "" }).status)
	end)

	it("calls an error that escapes a raise, with its stack", function()
		local v = h:run("raises", { mode = 0, code = 0, data = "" })
		assert.equal("raised", v.status)
		assert.matches("attempt to index", v.err)
		assert.matches("stack traceback", v.trace)
	end)

	it("passes the outcome of a clean run, and leaves no hook behind", function()
		local v = h:run("fine", { mode = 0, code = 0, data = "abc" })
		assert.same({ "ok", "len:3", true }, { v.status, v.outcome, v.accepted })
		assert.is_nil(debug.gethook())
	end)

	it("lists the lines a run takes when asked", function()
		local features = {}
		h:run("mdns", { mode = 0, code = 0, data = string.rep("\0", 12) }, features)
		assert.is_not_nil(next(features))
	end)

	it("shrinks an input to what still keeps its property", function()
		local data = harness.minimise("xxxxxxxxNEEDLExxxxxxxxxxxx", function(s)
			return s:find("NEEDLE", 1, true) ~= nil
		end)
		assert.equal("NEEDLE", data)
	end)
end)

describe("shapes too big for the fixture", function()
	local h = harness.new()

	local function u16(n)
		return string.char(math.floor(n / 256) % 256, n % 256)
	end

	local function run(family, data, mode, code)
		local v = h:run(family, { mode = mode or 0, code = code or 0, data = data })
		assert.equal("ok", v.status, tostring(v.err) .. "\n" .. tostring(v.trace))
		return v.outcome
	end

	-- One TXT record owned by the root name, padded to `size` bytes in all.
	local function packet_of(size)
		local header = u16(0x1234) .. u16(0x8400) .. u16(0) .. u16(0) .. u16(0) .. u16(1)
		local rdlen = size - #header - 11
		local strings, left = {}, rdlen
		while left > 0 do
			local n = math.min(255, left - 1)
			strings[#strings + 1] = string.char(n) .. string.rep("p", n)
			left = left - n - 1
		end
		return header .. "\0" .. u16(16) .. u16(1) .. "\0\0\0\10" .. u16(rdlen) .. table.concat(strings)
	end

	it("takes a datagram of MAX_PACKET bytes and refuses one byte more", function()
		assert.equal(9000, #packet_of(9000))
		assert.equal("cands:0:0|w:0", run("mdns", packet_of(9000), 0, 0x1234))
		assert.matches("^refused:longer than # bytes", run("mdns", packet_of(9001), 0, 0x1234))
	end)

	-- A name reached through `links` + 1 pointers: owner names of records of
	-- an unknown type, each one label and a pointer to the one before.
	local function chain(links)
		local body, offsets = { "\1x\0" .. u16(99) .. u16(1) .. "\0\0\0\10" .. u16(0) }, { 12 }
		local at = 12 + #body[1]
		for i = 1, links do
			offsets[i + 1] = at
			local rec = "\1y" .. u16(0xC000 + offsets[i]) .. u16(99) .. u16(1) .. "\0\0\0\10" .. u16(0)
			body[#body + 1] = rec
			at = at + #rec
		end
		body[#body + 1] = u16(0xC000 + offsets[links + 1]) .. u16(99) .. u16(1) .. "\0\0\0\10" .. u16(0)
		local header = u16(7) .. u16(0x8400) .. u16(0) .. u16(0) .. u16(0) .. u16(links + 2)
		return header .. table.concat(body)
	end

	it("follows MAX_JUMPS pointers in a name and refuses one more", function()
		assert.equal("cands:0:0|w:0", run("mdns", chain(15), 0, 7))
		assert.matches("^refused:too many pointers in one name", run("mdns", chain(16), 0, 7))
	end)

	local function envelope(items)
		return json.encode({ STATUS = { RESULT = "SUCCESS", DETAIL = "Success" }, ITEMS = items })
	end

	local function deviceinfo(extra)
		local value = { MODEL_NAME = "E65-E1", SYSTEM_INFO = { SERIAL_NUMBER = "VIZTEST0000000A",
			DIID = "00000000-0000-4000-8000-0000000000B1" } }
		for k, v in pairs(extra or {}) do
			value[k] = v
		end
		return envelope({ { CNAME = "deviceinfo", VALUE = value } })
	end

	it("reads a deviceinfo with 20000 inputs, and a list of 20000 items, within the budget", function()
		local many = {}
		for i = 1, 20000 do
			many[i] = "hdmi" .. i
		end
		-- Read whole by parse_device_info; past MAX_BODY for the identity check.
		assert.matches("^ok:diP|id:not_tv:an answer of", run("json", deviceinfo({ INPUTS = many }), 0, 200))
		assert.equal("ok:diP|id:item", run("json", deviceinfo({ INPUTS = { "hdmi1", "cast" } }), 0, 200))
		local items = {}
		for i = 1, 20000 do
			items[i] = { CNAME = "hdmi" .. (i % 5), NAME = "HDMI-" .. i, VALUE = { NAME = "" } }
		end
		assert.matches("^ok:", run("json", envelope(items), 1, 200))
	end)

	it("reads a value nested 150 deep as no value of the shape it wants", function()
		local deep = "1"
		for _ = 1, 150 do
			deep = "[" .. deep .. "]"
		end
		local body = '{"STATUS":{"RESULT":"SUCCESS"},"ITEMS":[{"CNAME":"volume","VALUE":' .. deep .. "}]}"
		assert.matches("^ok:", run("json", body, 0, 200))
	end)

	it("never decodes a deviceinfo past the identity check's MAX_BODY", function()
		local body = deviceinfo({ PAD = string.rep("x", 65536) })
		assert.matches("|id:not_tv:an answer of # bytes, more than #$", run("json", body, 0, 200))
	end)
end)
