-- tvsim's timelines replayed against the real driver (#38,
-- docs/gpu-tools-design.md section 3, docs/tvsim-model.md). The GPU's Monte
-- Carlo model (gpu_toolkit.tvsim, VM-side only) ran millions of timelines of
-- power, poll and proxy; tests/fixtures/tvsim_cases.lua keeps the ones that
-- matter: hand-written timelines and passing trials that exercise each of the
-- six invariants (expect = "pass"), the counterexamples of earlier runs, now
-- fixed, as regressions ("fixed #N", expect = "pass"), and the model's
-- counterexamples that the real driver reproduces (expect = "fail": real
-- bugs, pending here with their issue until fixed, and known limitations,
-- with limit giving the reason, pending for good).
-- tests/helpers/tvsim_replay.lua runs each one through
-- driver.lua and every vz.* module under the fake runtime, with the TV and
-- the Control4 proxy modelled as the hardware notes of 2026-12-06 describe
-- them, and checks:
--   I1  no ON notification for a TV that has not read on for 2 s
--   I2  no mute or input change reported inside a power window
--   I3  15 s after a start, the proxy's variables hold the TV's real values
--   I4  Power-On Failed never fires for a TV that has been on for 2 s
--   I5  never two power keys of one kind within 10 s for one command
--   I6  one Wake-on-LAN burst per ON, never to a TV that answers
-- The GPU is not needed here: CI runs the committed timelines on the CPU.
-- tools/tvsim.sh regenerates the fixture.

local replay = require("helpers.tvsim_replay")
local fixture = require("fixtures.tvsim_cases")

local INVARIANTS = { "I1", "I2", "I3", "I4", "I5", "I6" }

local function broken(r)
	local out = {}
	for _, name in ipairs(INVARIANTS) do
		if (r.violations[name] or 0) > 0 then
			out[#out + 1] = name .. " (" .. tostring(r.first[name]):gsub("^%s+", "") .. ")"
		end
	end
	return out
end

describe("tvsim's timelines against the real driver (#38)", function()
	it("holds hand-written and passing timelines for every invariant", function()
		local passing = {}
		for _, c in ipairs(fixture.cases) do
			if c.expect == "pass" then
				for name in tostring(c.name):gmatch("I%d") do
					passing[name] = true
				end
			end
		end
		for _, name in ipairs(INVARIANTS) do
			assert.is_true(passing[name] == true, "no passing timeline named for " .. name)
		end
	end)

	for _, c in ipairs(fixture.cases) do
		if c.expect == "pass" then
			it("keeps every invariant: " .. c.name, function()
				local r = replay.run(c)
				assert.same({}, broken(r))
			end)
		elseif c.limit then
			-- A known limitation (gpu_toolkit.tvsim KNOWN_LIMITS): real, left as
			-- documented, with its reason; pending for good.
			it("reproduces a known limitation (#" .. tostring(c.issue) .. "): " .. c.name, function()
				local r = replay.run(c)
				local now = broken(r)
				assert.is_true(#now > 0, "this known limitation no longer breaks an invariant; "
					.. "drop it from KNOWN_LIMITS and regenerate the fixture with tools/tvsim.sh --write-fixture")
				pending("known limitation, issue #" .. tostring(c.issue) .. ": " .. tostring(c.limit) .. " ("
					.. table.concat(now, "; ") .. ")")
			end)
		else
			it("reproduces a real bug (#" .. tostring(c.issue) .. "): " .. c.name, function()
				local r = replay.run(c)
				local now = broken(r)
				assert.is_true(#now > 0, "this timeline no longer breaks an invariant: the bug looks fixed; "
					.. "regenerate the fixture with tools/tvsim.sh --write-fixture")
				pending("real bug, issue #" .. tostring(c.issue) .. ": " .. table.concat(now, "; "))
			end)
		end
	end
end)
