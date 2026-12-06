-- The waiting line of the SmartCast client's single-flight queue
-- (docs/smartcast-client-design.md §1.2 and §2.2, issue #2). Pure: no I/O,
-- no timers, no C4 calls. vz/client.lua holds the one job in flight and
-- pops the next from here; nothing in flight is ever in this line, so a
-- push can never replace or drop it.
--
-- A job is any table; the queue reads two of its fields:
--   key    the coalescing key (proto descriptors carry it: "volume",
--          "input", "menu:<path>", "app"), or nil for none
--   press  true for a key press (client:keys), which never coalesces
--
-- The rules (contract §1.2; docs/edge-cases-control4.md R7; R§1.7):
--   - A job with a key replaces the waiting job of the same key, in that
--     job's place in the line, so a slider that keeps moving is not pushed
--     back behind everything queued after its first level. The newest
--     value wins; the replaced job is handed back as "superseded".
--   - A key press never coalesces (press wins over key). At most
--     MAX_PRESSES (32) presses wait at once; past that the oldest waiting
--     presses are handed back as "dropped" (the client logs them and ends
--     them).
--   - Every other job (the reads: no key) is appended.

local queue = {}

-- The most key presses waiting at once (contract §1.2).
queue.MAX_PRESSES = 32

local methods = {}
methods.__index = methods

-- opts.max_presses overrides MAX_PRESSES (a positive integer).
function queue.new(opts)
	opts = opts or {}
	local max = tonumber(opts.max_presses) or queue.MAX_PRESSES
	if max < 1 then
		max = 1
	end
	return setmetatable({ items = {}, max_presses = math.floor(max) }, methods)
end

-- Number of presses waiting.
function methods:presses()
	local n = 0
	for _, item in ipairs(self.items) do
		if item.press then
			n = n + 1
		end
	end
	return n
end

-- Removes the oldest waiting press and returns it (nil when none waits).
local function drop_oldest_press(self)
	for i, item in ipairs(self.items) do
		if item.press then
			table.remove(self.items, i)
			return item
		end
	end
	return nil
end

-- Adds `job` and returns the jobs it pushed out, in order, as a list of
-- { job = <removed job>, reason = "superseded" | "dropped" } (empty when
-- none was).
function methods:push(job)
	assert(type(job) == "table", "queue:push needs a job table")
	local removed = {}
	if job.press then
		self.items[#self.items + 1] = job
		local excess = self:presses() - self.max_presses
		while excess > 0 do
			local old = drop_oldest_press(self)
			removed[#removed + 1] = { job = old, reason = "dropped" }
			excess = excess - 1
		end
		return removed
	end
	if job.key ~= nil then
		for i, item in ipairs(self.items) do
			if not item.press and item.key == job.key then
				self.items[i] = job
				removed[1] = { job = item, reason = "superseded" }
				return removed
			end
		end
	end
	self.items[#self.items + 1] = job
	return removed
end

-- The next job, taken out of the line, or nil when the line is empty.
function methods:pop()
	return table.remove(self.items, 1)
end

-- True when a job with coalescing key `key` waits (never for a nil key, and
-- never for a press, which has no coalescing key).
function methods:has_key(key)
	if key == nil then
		return false
	end
	for _, item in ipairs(self.items) do
		if not item.press and item.key == key then
			return true
		end
	end
	return false
end

-- Number of jobs waiting.
function methods:size()
	return #self.items
end

-- Empties the line and returns what it held, in order.
function methods:clear()
	local items = self.items
	self.items = {}
	return items
end

-- A copy of the line, in order (for specs and diagnostics).
function methods:list()
	local out = {}
	for i, item in ipairs(self.items) do
		out[i] = item
	end
	return out
end

return queue
