-- vz/queue.lua: the waiting line of the client's single-flight queue
-- (docs/smartcast-client-design.md §1.2): coalescing by key in place, key
-- presses never coalescing and capped at 32, everything else in order.
local queue = require("vz.queue")

local function names(q)
	local out = {}
	for i, job in ipairs(q:list()) do
		out[i] = job.name
	end
	return out
end

describe("vz.queue", function()
	it("keeps jobs without a key in order and pops them first in, first out", function()
		local q = queue.new()
		assert.same({}, q:push({ name = "a" }))
		q:push({ name = "b" })
		q:push({ name = "c" })
		assert.equal(3, q:size())
		assert.equal("a", q:pop().name)
		assert.equal("b", q:pop().name)
		assert.equal("c", q:pop().name)
		assert.is_nil(q:pop())
		assert.equal(0, q:size())
	end)

	it("never coalesces two reads (no key), even identical ones", function()
		local q = queue.new()
		local desc = { path = "/state/device/power_mode" }
		q:push({ name = "r1", desc = desc })
		q:push({ name = "r2", desc = desc })
		assert.same({ "r1", "r2" }, names(q))
	end)

	it("replaces a waiting job of the same key in its place and hands the old one back as superseded", function()
		local q = queue.new()
		local first = { name = "vol10", key = "volume" }
		q:push(first)
		q:push({ name = "read" })
		local removed = q:push({ name = "vol20", key = "volume" })
		assert.equal(1, #removed)
		assert.equal(first, removed[1].job)
		assert.equal("superseded", removed[1].reason)
		assert.same({ "vol20", "read" }, names(q))
		removed = q:push({ name = "vol30", key = "volume" })
		assert.equal("vol20", removed[1].job.name)
		assert.same({ "vol30", "read" }, names(q))
	end)

	it("does not coalesce different keys", function()
		local q = queue.new()
		q:push({ name = "vol", key = "volume" })
		q:push({ name = "in", key = "input" })
		q:push({ name = "menu", key = "menu:picture_settings/picture_mode" })
		assert.same({ "vol", "in", "menu" }, names(q))
	end)

	it("never coalesces key presses, even when they carry a key", function()
		local q = queue.new()
		q:push({ name = "p1", press = true })
		q:push({ name = "p2", press = true, key = "volume" })
		local removed = q:push({ name = "v", key = "volume" })
		assert.same({}, removed)
		assert.same({ "p1", "p2", "v" }, names(q))
		assert.is_true(q:has_key("volume"))
		assert.equal(2, q:presses())
	end)

	it("holds at most 32 presses and drops the oldest past that", function()
		local q = queue.new()
		assert.equal(32, queue.MAX_PRESSES)
		q:push({ name = "read" })
		for i = 1, 32 do
			assert.same({}, q:push({ name = "p" .. i, press = true }))
		end
		local removed = q:push({ name = "p33", press = true })
		assert.equal(1, #removed)
		assert.equal("p1", removed[1].job.name)
		assert.equal("dropped", removed[1].reason)
		assert.equal(32, q:presses())
		assert.equal(33, q:size())
		local order = names(q)
		assert.equal("read", order[1])
		assert.equal("p2", order[2])
		assert.equal("p33", order[33])
	end)

	it("takes a smaller cap and drops several when needed", function()
		local q = queue.new({ max_presses = 2 })
		q:push({ name = "p1", press = true })
		q:push({ name = "p2", press = true })
		local removed = q:push({ name = "p3", press = true })
		assert.equal("p1", removed[1].job.name)
		assert.same({ "p2", "p3" }, names(q))
		assert.equal(1, queue.new({ max_presses = 0 }).max_presses)
	end)

	it("answers has_key for waiting keyed jobs only", function()
		local q = queue.new()
		assert.is_false(q:has_key(nil))
		assert.is_false(q:has_key("input"))
		q:push({ name = "in", key = "input" })
		assert.is_true(q:has_key("input"))
		q:pop()
		assert.is_false(q:has_key("input"))
	end)

	it("clears and hands back everything it held, in order", function()
		local q = queue.new()
		q:push({ name = "a" })
		q:push({ name = "b", press = true })
		local held = q:clear()
		assert.equal("a", held[1].name)
		assert.equal("b", held[2].name)
		assert.equal(0, q:size())
	end)

	it("refuses a push that is not a table", function()
		local q = queue.new()
		assert.has_error(function() q:push(nil) end)
	end)
end)
