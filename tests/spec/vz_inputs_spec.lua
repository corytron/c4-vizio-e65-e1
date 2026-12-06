-- vz/inputs.lua: the fixed map from the driver's input bindings to the TV's
-- inputs (docs/v1-design.md section 2), the checks before a switch (an id
-- outside the map, an input the TV lacks or hides) and the texts people
-- read. Pure: no C4 runtime needed.
local inputs = require("vz.inputs")

-- vz.proto.parse_inputs' shape for a 4-HDMI set (placeholders only).
local function tv_list()
	return {
		{ cname = "hdmi1", name = "HDMI-1", label = "Apple TV", hidden = false },
		{ cname = "hdmi2", name = "HDMI-2", label = "HDMI-2", hidden = false },
		{ cname = "hdmi3", name = "HDMI-3", label = "HDMI-3", hidden = false },
		{ cname = "hdmi4", name = "HDMI-4", label = "HDMI-4", hidden = false },
		{ cname = "comp", name = "COMP", label = "COMP", hidden = false },
		{ cname = "cast", name = "CAST", label = "CAST", hidden = false, readonly = true },
	}
end

describe("vz.inputs", function()
	describe("the map", function()
		it("maps each video binding to its cname, and an audio binding only for Component", function()
			local want = { "hdmi1", "hdmi2", "hdmi3", "hdmi4", "comp" }
			for i, cname in ipairs(want) do
				assert.equal(cname, inputs.cname_of(999 + i))
				assert.equal(999 + i, inputs.video_of(cname))
				assert.is_true(inputs.is_mapped(cname))
			end
			for id = 3000, 3003 do
				assert.is_nil(inputs.cname_of(id), id) -- HDMI carries its sound: no HDMI audio inputs
			end
			for _, cname in ipairs({ "hdmi1", "hdmi2", "hdmi3", "hdmi4" }) do
				assert.is_nil(inputs.audio_of(cname), cname)
			end
			assert.equal("comp", inputs.cname_of(3004))
			assert.equal(3004, inputs.audio_of("comp"))
			assert.same(want, inputs.ORDER)
		end)

		it("takes binding ids as numeric strings too", function()
			assert.equal("hdmi3", inputs.cname_of("1002"))
			assert.equal("comp", inputs.cname_of("3004"))
		end)

		it("maps nothing else: no default for an unknown id", function()
			for _, v in ipairs({ 999, 1005, 2000, 2999, 3005, 3101, 4000, 5001, 7000, 1000.5, "abc", true }) do
				assert.is_nil(inputs.cname_of(v), tostring(v))
			end
			assert.is_nil(inputs.cname_of(nil))
			assert.is_nil(inputs.video_of("cast"))
			assert.is_nil(inputs.audio_of(nil))
			assert.is_false(inputs.is_mapped("usb"))
		end)

		it("reads cnames in any case", function()
			assert.equal(1001, inputs.video_of("HDMI2"))
			assert.is_true(inputs.is_mapped("Comp"))
		end)
	end)

	describe("names", function()
		it("labels the mapped inputs as the back panel does, and the TV's own sources by their names", function()
			assert.equal("HDMI 1", inputs.label("hdmi1"))
			assert.equal("Component", inputs.label("comp"))
			assert.equal("SmartCast", inputs.label("cast"))
			assert.equal("SmartCast", inputs.label("SMARTCAST"))
			assert.equal("WatchFree+", inputs.label("watchfree"))
			assert.equal("tuner9", inputs.label("tuner9"))
			assert.equal("Unknown input", inputs.label(nil))
		end)

		it("lists the five inputs in order with their binding ids", function()
			local list = inputs.list()
			assert.equal(5, #list)
			assert.same({ cname = "hdmi2", label = "HDMI 2", video = 1001 }, list[2])
			assert.same({ cname = "comp", label = "Component", video = 1004, audio = 3004 }, list[5])
		end)

		it("looks an input up by binding id, cname or label", function()
			assert.equal("hdmi2", inputs.lookup(1001))
			assert.equal("comp", inputs.lookup("3004"))
			assert.is_nil(inputs.lookup("3001"))
			assert.equal("hdmi2", inputs.lookup("hdmi2"))
			assert.equal("hdmi2", inputs.lookup("HDMI 2"))
			assert.equal("hdmi2", inputs.lookup("hdmi 2"))
			assert.equal("comp", inputs.lookup("component"))
			assert.is_nil(inputs.lookup("cast"))
			assert.is_nil(inputs.lookup(42))
			assert.is_nil(inputs.lookup(nil))
		end)

		it("describes an input with the owner's own label beside the panel's name", function()
			local list = tv_list()
			assert.equal("HDMI 1 (Apple TV)", inputs.describe("hdmi1", list))
			assert.equal("HDMI 2", inputs.describe("hdmi2", list), "the TV's fixed name is no label")
			assert.equal("HDMI 3", inputs.describe("hdmi3", nil))
			assert.equal("SmartCast", inputs.describe("cast", list))
			assert.equal("HDMI 4", inputs.describe("hdmi4", { "hdmi1", "hdmi4" }))
		end)

		it("keeps every refusal text within 40 characters", function()
			for _, reason in ipairs({ "unmapped", "absent", "hidden", "something else entirely, very long" }) do
				for _, cname in ipairs({ "hdmi1", "comp", nil }) do
					local text = inputs.reason_text(reason, 31015, cname)
					assert.is_true(#text <= 40, text)
					assert.truthy(text:find("^Not switched"))
				end
			end
			assert.equal("Not switched: no input 1005", inputs.reason_text("unmapped", 1005))
			assert.equal("Not switched: TV has no HDMI 4", inputs.reason_text("absent", 1003, "hdmi4"))
			assert.equal("Not switched: HDMI 3 hidden on TV", inputs.reason_text("hidden", 1002, "hdmi3"))
		end)
	end)

	describe("check", function()
		it("refuses an id outside the map", function()
			assert.same({ nil, "unmapped" }, { inputs.check(1005, tv_list()) })
			assert.same({ nil, "unmapped" }, { inputs.check(nil, nil) })
		end)

		it("allows any mapped input while the TV's list is unknown or empty", function()
			assert.equal("hdmi4", inputs.check(1003, nil))
			assert.equal("hdmi4", inputs.check(1003, {}))
		end)

		it("refuses an input the TV's list lacks (a 3-HDMI model)", function()
			local list = tv_list()
			table.remove(list, 4)
			assert.same({ nil, "absent", "hdmi4" }, { inputs.check(1003, list) })
			assert.equal("hdmi3", inputs.check(1002, list))
		end)

		it("reads deviceinfo's list of cname strings as well", function()
			local list = { "hdmi1", "hdmi2", "hdmi3", "comp", "usb", "cast" }
			assert.equal("comp", inputs.check(1004, list))
			assert.same({ nil, "absent", "hdmi4" }, { inputs.check(1003, list) })
		end)

		it("refuses an input the TV hides, unless it marks every input hidden", function()
			local list = tv_list()
			list[3].hidden = true
			assert.same({ nil, "hidden", "hdmi3" }, { inputs.check(1002, list) })
			assert.equal("hdmi2", inputs.check(1001, list))
			for _, e in ipairs(list) do
				e.hidden = true
			end
			assert.equal("hdmi3", inputs.check(1002, list), "a flag on every input says nothing about one")
		end)

		it("matches the TV's cnames in any case", function()
			assert.equal("hdmi1", inputs.check(1000, { { cname = "HDMI1" } }))
		end)
	end)

	describe("new", function()
		it("checks against the list its source returns now", function()
			local list = tv_list()
			local obj = inputs.new({ tv_inputs = function() return list end })
			assert.equal("hdmi4", obj:check(1003))
			table.remove(list, 4)
			assert.same({ nil, "absent", "hdmi4" }, { obj:check(1003) })
			assert.equal("HDMI 1 (Apple TV)", obj:describe("hdmi1"))
		end)

		it("treats a missing or failing source as an unknown list", function()
			assert.equal("hdmi4", inputs.new():check(1003))
			local failing = inputs.new({ tv_inputs = function() error("boom") end })
			assert.is_nil(failing:tv_inputs())
			assert.equal("hdmi4", failing:check(1003))
			assert.equal("HDMI 1", failing:describe("hdmi1"))
		end)
	end)
end)
