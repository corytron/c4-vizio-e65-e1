-- common/devloop.lua's pure-Lua SHA-256 and HMAC-SHA256 (devloop.lua_sha256,
-- devloop.lua_hmac_sha256: what checks the dev loop's signatures when C4:HMAC
-- is missing or fails its self-test) against tests/fixtures/hmac_vectors.lua.
-- The fixture's digests come from the GPU (gpu_toolkit.hmacvec in
-- ~/projects/gpu-toolkit), recomputed with Python's hashlib and hmac;
-- tools/hmac_vectors.sh --write-fixture regenerates it, and on the VM checks
-- 20 000 more vectors the same way under lua5.1 and luajit
-- (docs/gpu-tools-design.md section 1, #36). This spec needs no GPU: it reads
-- the committed file. devloop_spec.lua pins the RFC 4231 and FIPS 180 vectors.

local fixture = require("fixtures.hmac_vectors")

local KEY_CLASSES = { 0, 1, 31, 32, 63, 64, 65, 200 }

describe("devloop's pure-Lua SHA-256 and HMAC-SHA256 against the GPU's vectors", function()
	local devloop, pool, saved_module, saved_state

	setup(function()
		-- A fresh module with no dev key, the other specs' instance kept aside.
		saved_module = package.loaded["common.devloop"]
		saved_state = rawget(_G, "__DEVLOOP")
		package.loaded["common.devloop"] = nil
		rawset(_G, "__DEVLOOP", nil)
		devloop = require("common.devloop")
		pool = (fixture.pool:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
	end)

	teardown(function()
		package.loaded["common.devloop"] = saved_module
		rawset(_G, "__DEVLOOP", saved_state)
	end)

	local function key_of(v) return pool:sub(v[1] + 1, v[1] + v[2]) end
	local function msg_of(v) return pool:sub(v[3] + 1, v[3] + v[4]) end

	-- Every vector whose `field` (5: sha256, 6: hmac_sha256) differs from fn(key,
	-- message), named by its index, lengths and offsets.
	local function failing(field, fn)
		local out = {}
		for n, v in ipairs(fixture.vectors) do
			if fn(key_of(v), msg_of(v)) ~= v[field] then
				out[#out + 1] = string.format("vector %d: key %d bytes at %d, message %d bytes at %d",
					n, v[2], v[1], v[4], v[3])
			end
		end
		return out
	end

	it("covers every message length to 4 blocks, longer messages and every key class", function()
		assert.is_true(#fixture.vectors >= 500, "vectors: " .. #fixture.vectors)
		assert.equal(0, #fixture.pool % 2)
		local msg_lengths, key_lengths, longest = {}, {}, 0
		local random_short, random_long = false, false
		for n, v in ipairs(fixture.vectors) do
			assert.is_true(v[1] + v[2] <= #pool and v[3] + v[4] <= #pool, "vector " .. n .. " within the pool")
			assert.is_truthy(v[5]:match("^" .. string.rep("%x", 64) .. "$") and v[5] == v[5]:lower(), "vector " .. n)
			assert.is_truthy(v[6]:match("^" .. string.rep("%x", 64) .. "$") and v[6] == v[6]:lower(), "vector " .. n)
			msg_lengths[v[4]] = true
			key_lengths[v[2]] = true
			if v[4] > longest then longest = v[4] end
		end
		for length = 0, 256 do
			assert.is_true(msg_lengths[length] == true, "a message of " .. length .. " bytes")
		end
		assert.is_true(longest > 256, "a message over 4 blocks")
		local classes = {}
		for _, length in ipairs(KEY_CLASSES) do
			classes[length] = true
			assert.is_true(key_lengths[length] == true, "a key of " .. length .. " bytes")
		end
		for length in pairs(key_lengths) do
			if not classes[length] then
				if length > 64 then random_long = true else random_short = true end
			end
		end
		assert.is_true(random_short and random_long, "random key lengths on both sides of the 64-byte block")
	end)

	it("hashes every message as SHA-256 does", function()
		assert.same({}, failing(5, function(_, msg) return devloop.lua_sha256(msg) end))
	end)

	it("MACs every key and message as HMAC-SHA256 does", function()
		assert.same({}, failing(6, function(key, msg) return devloop.lua_hmac_sha256(key, msg) end))
	end)
end)
