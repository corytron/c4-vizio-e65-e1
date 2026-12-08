-- The command line of tvsim's replay (#38, docs/tvsim-model.md): runs the
-- cases of a Lua file (a table of cases, or { cases = ... }; the shape of
-- tests/fixtures/tvsim_cases.lua) against the real driver through
-- tests/helpers/tvsim_replay.lua and sorts each case by the model's verdict
-- (case.model, from gpu_toolkit.tvsim) against the real one:
--
--   agree        both pass, or both break the same invariants
--   REAL BUG     the model's counterexample breaks the real driver too
--   known limitation  a case that carries `limit` (gpu_toolkit.tvsim's
--                KNOWN_LIMITS: a real counterexample left as documented,
--                with its reason) breaks the same invariants on both
--   MODEL ERROR  the model and the real driver disagree: the model is wrong
--                (or misses what the real driver does), fix the model
--
-- A real bug is known when the fixture given with --known holds a failing
-- case (expect = "fail", not a known limitation) for each invariant it
-- breaks.
--
--   lua5.1 tests/helpers/tvsim_run.lua FILE [--trace NAME|N] [--known FIXTURE]
--          [--write FIXTURE] [--issue N]
--
-- --write writes the fixture: every case on which both agree, the passing
-- ones as expect = "pass" and the real bugs and known limitations as
-- expect = "fail" with the issue number (the case's own, else --issue,
-- default 38) for tests/spec/tvsim_replay_spec.lua.
-- Run from the repository root (tools/tvsim.sh does), with LUA_PATH holding
-- luarocks' tree (dkjson). Exit 0 when every case agrees and every real bug
-- is known; 1 when a case could not run, a model error, or a new real bug;
-- 2 on a usage error.

package.path = "tests/?.lua;src/?.lua;src/vizio_e65_e1/?.lua;" .. package.path

local replay = require("helpers.tvsim_replay")

local file, trace_name, known_file, write_file, issue = nil, nil, nil, nil, 38
local i = 1
while arg[i] do
	local a = arg[i]
	if a == "--trace" or a == "--known" or a == "--write" or a == "--issue" then
		if not arg[i + 1] then
			io.stderr:write("tvsim_run: " .. a .. " needs a value\n")
			os.exit(2)
		end
		if a == "--trace" then
			trace_name = arg[i + 1]
		elseif a == "--known" then
			known_file = arg[i + 1]
		elseif a == "--write" then
			write_file = arg[i + 1]
		else
			issue = tonumber(arg[i + 1]) or issue
		end
		i = i + 2
	else
		file = a
		i = i + 1
	end
end
if not file then
	io.stderr:write("usage: lua5.1 tests/helpers/tvsim_run.lua FILE [--trace NAME|N] [--known FIXTURE] "
		.. "[--write FIXTURE] [--issue N]\n")
	os.exit(2)
end

local function load_cases(path)
	local chunk = assert(loadfile(path))
	local t = chunk()
	if type(t) == "table" and t.cases then
		return t.cases, t
	end
	return t, {}
end

local function list(t)
	local out = {}
	for name, v in pairs(t or {}) do
		if v == true or (type(v) == "number" and v > 0) then
			out[#out + 1] = name
		end
	end
	table.sort(out)
	return #out > 0 and table.concat(out, ",") or "-"
end

local known = {}
if known_file then
	local ok, cases = pcall(load_cases, known_file)
	if ok then
		for _, c in ipairs(cases) do
			if c.expect == "fail" and not c.limit then
				for name, v in pairs(c.model or {}) do
					if v == true then
						known[name] = true
					end
				end
			end
		end
	end
end

-- A Lua table literal, keys sorted, tabs (the fixture's format).
local function serialize(v, indent)
	indent = indent or ""
	local t = type(v)
	if t == "string" then
		return string.format("%q", v)
	elseif t == "number" or t == "boolean" then
		return tostring(v)
	elseif t ~= "table" then
		return "nil"
	end
	local n = #v
	local is_array = true
	for k in pairs(v) do
		if type(k) ~= "number" or k < 1 or k > n or k ~= math.floor(k) then
			is_array = false
		end
	end
	if is_array then
		local flat = true
		for _, x in ipairs(v) do
			if type(x) == "table" and next(x) ~= nil and type(x[1]) ~= "number" then
				flat = false
			end
		end
		local parts = {}
		for _, x in ipairs(v) do
			parts[#parts + 1] = serialize(x, indent .. "\t")
		end
		local line = "{ " .. table.concat(parts, ", ") .. (n > 0 and " }" or "}")
		if flat and #line <= 80 then
			return line
		end
		return "{\n" .. indent .. "\t" .. table.concat(parts, ",\n" .. indent .. "\t") .. ",\n" .. indent .. "}"
	end
	local keys = {}
	for k in pairs(v) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
	local parts = {}
	local simple = true
	for _, k in ipairs(keys) do
		if type(v[k]) == "table" and next(v[k]) ~= nil then
			simple = false
		end
		parts[#parts + 1] = k .. " = " .. serialize(v[k], indent .. "\t")
	end
	local line = "{ " .. table.concat(parts, ", ") .. " }"
	if simple and #keys <= 8 and #line <= 80 then
		return line
	end
	return "{\n" .. indent .. "\t" .. table.concat(parts, ",\n" .. indent .. "\t") .. ",\n" .. indent .. "}"
end

local cases, meta = load_cases(file)
local counts = { total = 0, agree = 0, real = 0, new_real = 0, limits = 0, model = 0, failed = 0 }
local keep = {}
for n, case in ipairs(cases) do
	counts.total = counts.total + 1
	local want_trace = trace_name ~= nil and (case.name == trace_name or tostring(n) == trace_name)
	local ok, r = pcall(replay.run, case, { trace = want_trace })
	if not ok then
		counts.failed = counts.failed + 1
		print(string.format("case %d %s: ERROR %s", n, tostring(case.name), tostring(r)))
	else
		local model = list(case.model)
		local real = list(r.violations)
		local verdict
		if model == real and real == "-" then
			verdict = "agree"
			counts.agree = counts.agree + 1
			case.expect = "pass"
			case.issue = nil
			case.limit = nil
			keep[#keep + 1] = case
		elseif model == real and case.limit then
			counts.limits = counts.limits + 1
			verdict = "known limitation (" .. real .. ", #" .. tostring(case.issue) .. ")"
			case.expect = "fail"
			case.issue = case.issue or issue
			case.found = r.first[(real:match("^[^,]+"))]
			keep[#keep + 1] = case
		elseif model == real then
			counts.real = counts.real + 1
			local all_known = true
			for name in real:gmatch("I%d") do
				all_known = all_known and known[name] == true
			end
			if all_known then
				verdict = "REAL BUG (" .. real .. ", known)"
			else
				verdict = "REAL BUG (" .. real .. ", NEW)"
				counts.new_real = counts.new_real + 1
			end
			case.expect = "fail"
			case.issue = case.issue or issue
			case.found = r.first[(real:match("^[^,]+"))]
			keep[#keep + 1] = case
		else
			verdict = "MODEL ERROR"
			counts.model = counts.model + 1
		end
		print(string.format("case %d %s: model %s real %s info %s: %s", n, tostring(case.name), model, real,
			list(r.info), verdict))
		local names = {}
		for name in pairs(r.first) do
			names[#names + 1] = name
		end
		table.sort(names)
		for _, name in ipairs(names) do
			print("    " .. name .. " " .. r.first[name])
		end
		if want_trace then
			for _, line in ipairs(r.trace) do
				print("  " .. line)
			end
		end
	end
end
print(string.format("replay: %d cases, %d agree, %d real bugs (%d new), %d known limitations, %d model errors, "
	.. "%d could not run", counts.total, counts.agree, counts.real, counts.new_real, counts.limits, counts.model,
	counts.failed))

if write_file then
	local out = {
		"-- tvsim's replay cases (#38, docs/tvsim-model.md), written by",
		"-- tools/tvsim.sh --write-fixture: timelines of gpu_toolkit.tvsim's model",
		"-- (hand-written ones, passing trials that exercise each invariant, and",
		"-- counterexamples) that tests/spec/tvsim_replay_spec.lua replays against the",
		"-- real driver. expect = \"pass\": the real driver keeps every invariant;",
		"-- expect = \"fail\": a real bug the model found and the real driver",
		"-- reproduces (pending in the spec until it is fixed; issue names it), or,",
		"-- with limit, a known limitation and its reason (pending for good).",
		"-- Regenerate it rather than edit it. (Generated data: a case's name may be a long line.)",
		"-- luacheck: no max line length",
		"return " .. serialize({ seed = meta.seed, trials = meta.trials, cases = keep }),
		"",
	}
	local fh = assert(io.open(write_file, "w"))
	fh:write(table.concat(out, "\n"))
	fh:close()
	print(string.format("wrote %s: %d cases", write_file, #keep))
end

local bad = counts.failed > 0 or counts.model > 0 or counts.new_real > 0
os.exit(bad and 1 or 0)
