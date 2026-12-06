-- vz.keys: the remote key table of docs/smartcast-client-design.md section
-- 2.1, the two codes never sent (contract §1.4, §1.5) and text entry as ASCII
-- in codeset 0 (docs/research/01-smartcast-api.md section 4).

describe("vz.keys", function()
	local keys

	setup(function()
		keys = require("vz.keys")
	end)

	-- The contract's list: name, codeset, code, and whether the sources
	-- disagree (test).
	local CONTRACT = {
		{ "POWER_ON", 11, 1 }, { "POWER_OFF", 11, 0 },
		{ "VOL_UP", 5, 1 }, { "VOL_DOWN", 5, 0 },
		{ "MUTE_ON", 5, 3 }, { "MUTE_OFF", 5, 2 }, { "MUTE_TOGGLE", 5, 4 },
		{ "UP", 3, 8 }, { "DOWN", 3, 0 }, { "LEFT", 3, 1 }, { "RIGHT", 3, 7 }, { "OK", 3, 2 },
		{ "BACK", 4, 0 }, { "MENU", 4, 8 }, { "INFO", 4, 6 }, { "HOME", 4, 15 },
		{ "SMARTCAST", 4, 3, true }, { "EXIT", 9, 0, true }, { "CC", 4, 4, true },
		{ "PLAY", 2, 3 }, { "PAUSE", 2, 2 }, { "FF", 2, 0 }, { "REW", 2, 1 },
		{ "STOP", 2, 9, true }, { "NEXT", 2, 10, true }, { "PREV", 2, 11, true },
		{ "CH_UP", 8, 1 }, { "CH_DOWN", 8, 0 }, { "CH_PREV", 8, 2 },
		{ "PIC_MODE", 6, 0 }, { "WIDE", 6, 1, true }, { "PIC_SIZE", 6, 2 },
		{ "INPUT_NEXT", 7, 1, true },
	}

	it("loads without touching C4", function()
		-- busted gives each spec file its own environment: the module sees _G.
		local saved_c4, saved_mod = rawget(_G, "C4"), package.loaded["vz.keys"]
		rawset(_G, "C4", setmetatable({}, { __index = function(_, k) error("C4." .. tostring(k) .. " read at load") end }))
		package.loaded["vz.keys"] = nil
		local ok, err = pcall(require, "vz.keys")
		rawset(_G, "C4", saved_c4)
		package.loaded["vz.keys"] = saved_mod
		assert.is_true(ok, err)
	end)

	it("has every key of the contract with its pair, and the test flag exactly where the sources disagree", function()
		for _, row in ipairs(CONTRACT) do
			local name, codeset, code, test = row[1], row[2], row[3], row[4]
			local k = keys[name]
			assert.is_table(k, name)
			assert.equal(name, k.name)
			assert.equal(codeset, k.codeset, name)
			assert.equal(code, k.code, name)
			assert.equal(codeset, k[1], name)
			assert.equal(code, k[2], name)
			assert.equal(test or nil, k.test, name)
		end
	end)

	it("marks only the discrete power keys absolute, so mute keys that toggle are never retried", function()
		for _, name in ipairs(keys.names()) do
			local k = keys[name]
			local expected = (name == "POWER_ON" or name == "POWER_OFF") or nil
			assert.equal(expected, k.absolute, name)
			assert.equal(expected == true, keys.is_absolute(k.codeset, k.code), name)
		end
		assert.is_false(keys.is_absolute(11, 2))
		assert.is_false(keys.is_absolute(nil, nil))
	end)

	it("gives the digits as ASCII 48..57 in codeset 0, never the control codes (0,0)..(0,9)", function()
		for d = 0, 9 do
			local k = keys["DIGIT_" .. d]
			assert.equal(0, k.codeset)
			assert.equal(48 + d, k.code)
		end
	end)

	it("forbids (4,17), store demo mode on 2017 firmware, and (11,2), the power toggle", function()
		assert.equal(2, #keys.FORBIDDEN)
		local seen = {}
		for _, f in ipairs(keys.FORBIDDEN) do
			assert.equal(f.codeset, f[1])
			assert.equal(f.code, f[2])
			assert.is_string(f.reason)
			seen[f.codeset .. "," .. f.code] = true
		end
		assert.is_true(seen["4,17"])
		assert.is_true(seen["11,2"])

		local bad, reason = keys.is_forbidden(4, 17)
		assert.is_true(bad)
		assert.matches("demo", reason)
		assert.is_true((keys.is_forbidden("4", "17")))
		assert.is_true((keys.is_forbidden(11, 2)))
		assert.is_false(keys.is_forbidden(4, 15))
		assert.is_false(keys.is_forbidden(nil, nil))
	end)

	it("holds no forbidden code and no two keys with one pair", function()
		local pairs_seen = {}
		for _, name in ipairs(keys.names()) do
			local k = keys[name]
			assert.is_false(keys.is_forbidden(k.codeset, k.code), name)
			local p = k.codeset .. "," .. k.code
			assert.is_nil(pairs_seen[p], name .. " shares " .. p .. " with " .. tostring(pairs_seen[p]))
			pairs_seen[p] = name
		end
	end)

	it("looks keys up by name in any case, and names them back from their pair", function()
		assert.equal(keys.VOL_UP, keys.lookup("VOL_UP"))
		assert.equal(keys.VOL_UP, keys.lookup("vol_up"))
		assert.is_nil(keys.lookup("POWER_TOGGLE"))
		assert.is_nil(keys.lookup("text"))
		assert.is_nil(keys.lookup("FORBIDDEN"))
		assert.is_nil(keys.lookup(nil))
		assert.is_nil(keys.lookup(5))
		assert.equal("HOME", keys.name_of(4, 15))
		assert.is_nil(keys.name_of(4, 17))
	end)

	it("lists the names in table order, as a copy", function()
		local names = keys.names()
		assert.equal("POWER_ON", names[1])
		assert.equal("POWER_OFF", names[2])
		names[1] = "CHANGED"
		assert.equal("POWER_ON", keys.names()[1])
		local count = 0
		for _, row in ipairs(CONTRACT) do
			for _, n in ipairs(keys.names()) do
				if n == row[1] then
					count = count + 1
				end
			end
		end
		assert.equal(#CONTRACT, count)
	end)

	describe("char", function()
		it("turns a printable character or its byte into a codeset 0 key", function()
			local a = keys.char("A")
			assert.equal(0, a.codeset)
			assert.equal(65, a.code)
			assert.equal(0, a[1])
			assert.equal(65, a[2])
			assert.equal("A", a.char)
			assert.equal(65, keys.char(65).code)
			assert.equal(32, keys.char(" ").code)
			assert.equal(126, keys.char("~").code)
			assert.equal(53, keys.char("5").code)
		end)

		it("takes backspace, tab, return and escape", function()
			assert.equal(8, keys.char("\b").code)
			assert.equal(9, keys.char("\t").code)
			assert.equal(13, keys.char("\r").code)
			assert.equal(27, keys.char(27).code)
		end)

		it("refuses what the ASCII codeset cannot type", function()
			assert.is_nil(keys.char("\n"))
			assert.is_nil(keys.char(31))
			assert.is_nil(keys.char(127))
			assert.is_nil(keys.char(200))
			assert.is_nil(keys.char(65.5))
			assert.is_nil(keys.char("ab"))
			assert.is_nil(keys.char(""))
			assert.is_nil(keys.char("\195\169")) -- "e" with an acute accent in UTF-8
			assert.is_nil(keys.char(nil))
			assert.is_nil(keys.char({}))
		end)
	end)

	describe("text", function()
		it("turns a string into its keys in order, space as 32", function()
			local list = keys.text("abc 123")
			local codes = {}
			for i, k in ipairs(list) do
				assert.equal(0, k.codeset)
				codes[i] = k.code
			end
			assert.same({ 97, 98, 99, 32, 49, 50, 51 }, codes)
			assert.same({}, keys.text(""))
		end)

		it("answers nil and names the first character it cannot type", function()
			local list, err = keys.text("Caf\195\169")
			assert.is_nil(list)
			assert.matches("character 4", err)
			list, err = keys.text(42)
			assert.is_nil(list)
			assert.is_string(err)
		end)
	end)
end)
