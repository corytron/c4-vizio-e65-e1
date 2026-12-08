-- The parser fuzz runner (#37, docs/gpu-tools-design.md section 2): reads a
-- file of inputs written by the GPU toolkit's vzfuzz
-- (~/projects/gpu-toolkit/gpu_toolkit/vzfuzz.py) and runs each through
-- tests/fuzz/harness.lua. tools/fuzz_parsers.sh drives it through the
-- toolkit, one process per core; it is never part of busted.
--
--   lua5.1 tests/fuzz/run_parsers.lua MODE FAMILY FILE [MAX_RUNS]
--
-- FAMILY is mdns or json; FILE holds [u32 BE length][u8 mode][u16 BE code]
-- [data] records (harness.lua). Output, one line each, fields separated by
-- tabs, text fields escaped (\t, \n, \\):
--   run       every input once. "FAIL <index> <status> <instr> <err> <trace>"
--             for each finding (the first 200), then "OUTCOME <count>
--             <outcome>" for every outcome seen, then "SUMMARY" and
--             key=value pairs: n, ok, accepted, refused, raised, hang, slow,
--             internal, invariant, notes (inputs with a note), max_instr,
--             cpu_s; "NOTE <index> <text>" for the first 20 notes.
--   select    coverage-guided picks for the corpus: an input whose lines or
--             line pairs of src/ (or whose outcome) no earlier input of this
--             run gave is minimised (ddmin, at most MAX_RUNS tries, default
--             300) keeping its outcome and those new features, and printed
--             as "PICK <index> <mode> <code> <hex> <outcome> <new>" followed
--             by "FEAT <feature ids, space separated>" of the minimised
--             input. A finding is printed as in run.
--   minimise  every input is a finding to shrink: ddmin keeping its status
--             and its error (digits folded), at most MAX_RUNS tries (default
--             2000); "MIN <index> <status> <mode> <code> <hex> <err>
--             <trace>", or "NOFIND <index>" when the input is no finding here.
-- Exit 0 when the run itself worked (findings are output, not an exit
-- status), 2 on a usage error.

local script = arg and arg[0] or "tests/fuzz/run_parsers.lua"
local root = script:match("^(.*)/tests/fuzz/[^/]*$") or "."
package.path = table.concat({
	root .. "/src/?.lua",
	root .. "/src/vizio_e65_e1/?.lua",
	root .. "/tests/?.lua",
	package.path,
}, ";")
if not pcall(require, "dkjson") then
	local home = os.getenv("HOME") or ""
	package.path = package.path .. ";" .. home .. "/.luarocks/share/lua/5.1/?.lua"
end

local harness = require("fuzz.harness")

local mode, family, path, max_runs = arg[1], arg[2], arg[3], tonumber(arg[4])
if not (mode == "run" or mode == "select" or mode == "minimise") or not (family == "mdns" or family == "json")
	or not path then
	io.stderr:write("usage: lua5.1 tests/fuzz/run_parsers.lua run|select|minimise mdns|json FILE [MAX_RUNS]\n")
	os.exit(2)
end

local function esc(s)
	return (tostring(s or ""):gsub("\\", "\\\\"):gsub("\t", "\\t"):gsub("\n", "\\n"):gsub("\r", "\\r"))
end

local function line(...)
	local parts = { ... }
	for i = 1, select("#", ...) do
		parts[i] = tostring(parts[i])
	end
	io.write(table.concat(parts, "\t"), "\n")
end

local h = harness.new()
local t0 = os.clock()
local counts = { n = 0, ok = 0, accepted = 0, refused = 0, raised = 0, hang = 0, slow = 0, internal = 0,
	invariant = 0, notes = 0, max_instr = 0 }
local outcomes = {}
local shown, noted = 0, 0

local function report(index, v)
	if shown < 200 then
		shown = shown + 1
		line("FAIL", index, v.status, v.instr, esc(v.err), esc(v.trace))
	end
end

local function tally(v, index)
	counts.n = counts.n + 1
	if v.notes[1] then
		counts.notes = counts.notes + 1
		if noted < 20 then
			noted = noted + 1
			line("NOTE", index, esc(v.notes[1]))
		end
	end
	counts[v.status] = counts[v.status] + 1
	if v.instr > counts.max_instr then
		counts.max_instr = v.instr
	end
	if v.status == "ok" then
		if v.accepted then
			counts.accepted = counts.accepted + 1
		else
			counts.refused = counts.refused + 1
		end
		outcomes[v.outcome] = (outcomes[v.outcome] or 0) + 1
	end
end

local function with_data(rec, data)
	return { mode = rec.mode, code = rec.code, data = data }
end

local function sorted_ids(set)
	local list = {}
	for f in pairs(set) do
		list[#list + 1] = string.format("%.0f", f)
	end
	table.sort(list)
	return list
end

if mode == "run" then
	for index, rec in harness.read_records(path) do
		local v = h:run(family, rec)
		tally(v, index)
		if v.status ~= "ok" then
			report(index, v)
		end
	end
elseif mode == "select" then
	local seen, seen_outcome = {}, {}
	local hash = function(text)
		local x = 0
		for i = 1, #text do
			x = (x * 31 + text:byte(i)) % 1000003
		end
		return x
	end
	for index, rec in harness.read_records(path) do
		local features = {}
		local v = h:run(family, rec, features)
		tally(v, index)
		if v.status ~= "ok" then
			report(index, v)
		else
			local new = {}
			for f in pairs(features) do
				if not seen[f] then
					new[#new + 1] = f
				end
			end
			local outcome = v.outcome
			if #new > 0 or not seen_outcome[outcome] then
				local data = harness.minimise(rec.data, function(cand)
					local got = {}
					local c = h:run(family, with_data(rec, cand), got)
					if c.status ~= "ok" or c.outcome ~= outcome then
						return false
					end
					for _, f in ipairs(new) do
						if not got[f] then
							return false
						end
					end
					return true
				end, max_runs or 300)
				local mine = {}
				h:run(family, with_data(rec, data), mine)
				for f in pairs(mine) do
					seen[f] = true
				end
				seen_outcome[outcome] = true
				-- The outcome is a feature of its own, so the merge keeps one input per outcome.
				mine[-hash(outcome) - 1] = true
				line("PICK", index, rec.mode, rec.code, harness.hex(data), esc(outcome), #new)
				line("FEAT", table.concat(sorted_ids(mine), " "))
			end
		end
	end
else
	for index, rec in harness.read_records(path) do
		local v = h:run(family, rec)
		tally(v, index)
		if v.status == "ok" then
			line("NOFIND", index)
		else
			local want_status, want_err = v.status, harness.norm(v.err)
			local data = harness.minimise(rec.data, function(cand)
				local c = h:run(family, with_data(rec, cand))
				return c.status == want_status and harness.norm(c.err) == want_err
			end, max_runs or 2000)
			local m = h:run(family, with_data(rec, data))
			line("MIN", index, m.status, rec.mode, rec.code, harness.hex(data), esc(m.err), esc(m.trace))
		end
	end
end

for outcome, n in pairs(outcomes) do
	line("OUTCOME", n, esc(outcome))
end
local summary = { "SUMMARY" }
for _, k in ipairs({ "n", "ok", "accepted", "refused", "raised", "hang", "slow", "internal", "invariant",
	"notes", "max_instr" }) do
	summary[#summary + 1] = k .. "=" .. counts[k]
end
summary[#summary + 1] = string.format("cpu_s=%.3f", os.clock() - t0)
line(unpack(summary))
