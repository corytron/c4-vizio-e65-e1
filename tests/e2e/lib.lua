-- What every end-to-end script of tests/e2e/ shares (tools/e2e_tv.sh runs
-- them; this file is a helper, not a script): the PASS / FAIL / SKIP lines
-- and the summary line the shell reads, expectations, a quiet log, and the
-- transport to the script's own fake TV (tests/helpers/real_net.lua). The
-- output format is the owner's AWOL harness's
-- (corytron/c4-awolvision-driver@e6b117d tests/e2e/projector_e2e.lua):
-- "PASS <name>", "FAIL <name>: <why>", "SKIP <name>: <why>", then
-- "e2e: N passed, N failed, N skipped".
--
--   local lib = require("e2e.lib")
--   lib.check(name, fn)        runs fn under pcall: PASS, or FAIL with the error
--   lib.skip(name, why)        SKIP with the reason
--   lib.expect(cond, ...)      raises the concatenated message unless cond
--   lib.eq(got, want, what)    raises "<what>: got X, want Y" unless equal
--   lib.tv(opts)               real_net.new with the environment's ready file,
--                              trace and opts (see real_net's header)
--   lib.quiet_log()            common.log silenced; returns the captured lines
--   lib.count(list, fn)        how many of list fn(item) holds for
--   lib.finish(T)              the last check of every script ("the TV saw
--                              nothing the contract forbids": /violations
--                              empty), then the summary; exits 1 on a failure
--
-- Environment (tools/e2e_tv.sh): E2E_READY the fake's ready file, E2E_TRACE
-- non-empty to print every transfer, datagram and control call.

package.path = "tests/?.lua;src/?.lua;src/vizio_smartcast/?.lua;" .. package.path

local real_net = require("helpers.real_net")

local lib = {}

lib.counts = { pass = 0, fail = 0, skip = 0 }
lib.TOKEN = "Zx-TEST-TOKEN-NOT-REAL"   -- the placeholder token (docs/scaffold-design.md §2)
lib.DEVICE_ID = "c4-e2e"               -- the device id the scripts pair as
lib.LABEL = real_net.LABEL

function lib.trace()
	if (os.getenv("E2E_TRACE") or "") ~= "" then
		return function(line) print("  " .. line) end
	end
	return nil
end

function lib.expect(cond, ...)
	if not cond then
		local parts = {}
		for i = 1, select("#", ...) do
			parts[#parts + 1] = tostring((select(i, ...)))
		end
		error(table.concat(parts, ""), 2)
	end
	return cond
end

function lib.eq(got, want, what)
	if got ~= want then
		error(string.format("%s: got %s, want %s", what or "value", tostring(got), tostring(want)), 2)
	end
end

function lib.count(list, fn)
	local n = 0
	for _, item in ipairs(list or {}) do
		if fn(item) then
			n = n + 1
		end
	end
	return n
end

function lib.check(name, fn)
	local ok, err = pcall(fn)
	if ok then
		lib.counts.pass = lib.counts.pass + 1
		print("PASS " .. name)
	else
		lib.counts.fail = lib.counts.fail + 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
	return ok
end

function lib.skip(name, why)
	lib.counts.skip = lib.counts.skip + 1
	print("SKIP " .. name .. ": " .. tostring(why))
end

function lib.tv(opts)
	opts = opts or {}
	if opts.trace == nil then
		opts.trace = lib.trace()
	end
	return real_net.new(opts)
end

-- common.log into a list instead of print; the list is returned (and kept
-- as lib.log_lines), so a check can look for what must never be logged.
function lib.quiet_log()
	local log = require("common.log")
	local lines = {}
	log.sink = function(line) lines[#lines + 1] = tostring(line) end
	log.set_debug(true)
	lib.log_lines = lines
	return lines
end

function lib.summary()
	print(string.format("e2e: %d passed, %d failed, %d skipped", lib.counts.pass, lib.counts.fail, lib.counts.skip))
	os.exit(lib.counts.fail > 0 and 1 or 0)
end

function lib.finish(T)
	lib.check("the TV saw nothing the contract forbids (/violations empty)", function()
		local violations = T:violations()
		lib.expect(#violations == 0, #violations, " violation(s), the first: ",
			tostring(violations[1] and (violations[1].kind or violations[1].what or violations[1][1])))
	end)
	T:close()
	lib.summary()
end

return lib
