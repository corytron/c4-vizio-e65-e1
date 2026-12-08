-- Checks SHA-256 and HMAC-SHA256 vectors against the driver's pure-Lua
-- fallback, devloop.lua_sha256 and devloop.lua_hmac_sha256
-- (src/common/devloop.lua), which checks the dev loop's signatures when
-- C4:HMAC is missing or fails its self-test. The vectors are the JSON lines of
-- gpu_toolkit.hmacvec (~/projects/gpu-toolkit: the GPU computes the digests,
-- Python's hashlib and hmac recompute a sample of every run;
-- docs/gpu-tools-design.md section 1, #36). tools/hmac_vectors.sh runs this
-- script under lua5.1 and luajit; it is not a spec.
--
--   lua5.1 tests/vectors/hmac_check.lua [--shard K/N] VECTORS.jsonl
--   lua5.1 tests/vectors/hmac_check.lua --write-fixture FILE [--source TEXT] VECTORS.jsonl
--
-- --shard K/N checks only the lines K + 1, K + 1 + N, K + 1 + 2N, ... (K from
-- 0), so N processes share one file. The output is one summary line,
--   hmac_check: <interpreter>: <N> vectors, <M> mismatched
-- and, per kind (sha256, hmac_sha256) that mismatched, its smallest failing
-- vector (fewest key and message bytes) in full:
--   MISMATCH <kind> <key bytes + message bytes> i=<i> key_len=<n> msg_len=<n>
--     key=<hex> msg=<hex> want=<hex> got=<hex>        (all on one line)
-- Exit 0 when every vector agrees, 1 on a mismatch, 2 on bad arguments or input.
--
-- --write-fixture checks the vectors too, then writes them as the Lua fixture
-- tests/spec/hmac_vectors_spec.lua reads: vectors made with --pool, whose keys
-- and messages are slices of one pool, stored once as hex, and per vector
-- { key_off, key_len, msg_off, msg_len, sha256, hmac_sha256 }. The expected
-- digests are always the toolkit's, so a mismatch here fails that spec too.

local root = (arg and arg[0] or ""):match("^(.-)tests[/\\]vectors[/\\]hmac_check%.lua$") or ""
package.path = root .. "src/?.lua;" .. package.path

local devloop = require("common.devloop")

local jit_lib = rawget(_G, "jit")
local INTERPRETER = jit_lib and jit_lib.version or _VERSION

local function fail_usage(message)
	io.stderr:write("hmac_check: ", message, "\n")
	os.exit(2)
end

local shard, shards, fixture_path, source, input = 0, 1, nil, nil, nil
do
	local i = 1
	while arg[i] do
		local a = arg[i]
		if a == "--shard" then
			local k, n = (arg[i + 1] or ""):match("^(%d+)/(%d+)$")
			shard, shards = tonumber(k), tonumber(n)
			if not shard or shards < 1 or shard >= shards then fail_usage("--shard takes K/N with 0 <= K < N") end
			i = i + 2
		elseif a == "--write-fixture" then
			fixture_path = arg[i + 1] or fail_usage("--write-fixture takes a file")
			i = i + 2
		elseif a == "--source" then
			source = arg[i + 1] or fail_usage("--source takes a text")
			i = i + 2
		elseif a:sub(1, 2) == "--" or input then
			fail_usage("unknown argument: " .. a)
		else
			input = a
			i = i + 1
		end
	end
	if not input then
		fail_usage("usage: hmac_check.lua [--shard K/N] [--write-fixture FILE [--source TEXT]] VECTORS.jsonl")
	end
	if fixture_path and shards > 1 then fail_usage("--write-fixture needs every line: no --shard") end
end

local function from_hex(text)
	return (text:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
end

-- The fields of one line of hmacvec's output (its own compact JSON: no
-- spaces, no escapes, hex strings and whole numbers only).
local function hex_field(line, name)
	local value = line:match('"' .. name .. '":"(%x*)"')
	if value and #value % 2 == 0 then return value:lower() end
	return nil
end

local function number_field(line, name)
	return tonumber(line:match('"' .. name .. '":(%d+)'))
end

local file = io.open(input, "r")
if not file then fail_usage("cannot read " .. input) end

local checked, mismatched = 0, 0
local smallest = {} -- kind -> { size, line }
local records = {}  -- with --write-fixture: every vector, in order

local function note_mismatch(kind, i, key, msg, want, got)
	mismatched = mismatched + 1
	local size = #key / 2 + #msg / 2
	if not smallest[kind] or size < smallest[kind].size then
		smallest[kind] = { size = size, line = string.format(
			"MISMATCH %s %d i=%d key_len=%d msg_len=%d key=%s msg=%s want=%s got=%s",
			kind, size, i, #key / 2, #msg / 2, key, msg, want, got) }
	end
end

local line_number = 0
for line in file:lines() do
	line_number = line_number + 1
	if (line_number - 1) % shards == shard and line:find("%S") then
		local i = number_field(line, "i")
		local key, msg = hex_field(line, "key"), hex_field(line, "msg")
		local sha, mac = hex_field(line, "sha256"), hex_field(line, "hmac_sha256")
		if not (i and key and msg and sha and mac and #sha == 64 and #mac == 64) then
			fail_usage(string.format("%s:%d: not a vector of gpu_toolkit.hmacvec", input, line_number))
		end
		local key_bytes, msg_bytes = from_hex(key), from_hex(msg)
		local got_sha = devloop.lua_sha256(msg_bytes)
		if got_sha ~= sha then note_mismatch("sha256", i, key, msg, sha, got_sha) end
		local got_mac = devloop.lua_hmac_sha256(key_bytes, msg_bytes)
		if got_mac ~= mac then note_mismatch("hmac_sha256", i, key, msg, mac, got_mac) end
		checked = checked + 1
		if fixture_path then
			local key_off, msg_off = number_field(line, "key_off"), number_field(line, "msg_off")
			if not (key_off and msg_off) then
				fail_usage(string.format("%s:%d: --write-fixture needs vectors made with --pool", input, line_number))
			end
			records[#records + 1] = { key_off, #key / 2, msg_off, #msg / 2, sha, mac, key = key, msg = msg }
		end
	end
end
file:close()

-- The fixture -------------------------------------------------------------------

-- The pool, as far as the slices cover it (a byte no slice covers is 00, and
-- no vector reads it): byte offset -> its two hex digits.
local function rebuild_pool()
	local bytes, size = {}, 0
	local function place(off, hex, n)
		for j = 0, #hex / 2 - 1 do
			local pair, at = hex:sub(2 * j + 1, 2 * j + 2), off + j
			if bytes[at] and bytes[at] ~= pair then
				fail_usage(string.format("vector %d disagrees with another on pool byte %d", n, at))
			end
			bytes[at] = pair
		end
		if off + #hex / 2 > size then size = off + #hex / 2 end
	end
	for n, r in ipairs(records) do
		place(r[1], r.key, n)
		place(r[3], r.msg, n)
	end
	local hex = {}
	for at = 0, size - 1 do hex[#hex + 1] = bytes[at] or "00" end
	return table.concat(hex)
end

local function write_fixture()
	local pool = rebuild_pool()
	local out = {
		"-- SHA-256 and HMAC-SHA256 vectors for common/devloop.lua's pure-Lua fallback",
		"-- (tests/spec/hmac_vectors_spec.lua). Generated by tools/hmac_vectors.sh",
		"-- --write-fixture: the GPU computed the digests (gpu_toolkit.hmacvec in",
		"-- ~/projects/gpu-toolkit) and Python's hashlib and hmac recomputed them.",
		"-- Do not edit; regenerate (docs/gpu-tools-design.md section 1, #36).",
		"--",
		"-- Every key and message is a slice of the pool: each vector is",
		"-- { key_off, key_len, msg_off, msg_len, sha256(msg), hmac_sha256(key, msg) },",
		"-- offsets from 0. Messages cover every length from 0 to 256 bytes (4 blocks)",
		"-- and longer ones; keys 0, 1, 31, 32, 63, 64, 65 and 200 bytes and random lengths.",
		"return {",
		string.format("\tsource = %q,", source or "gpu_toolkit.hmacvec"),
		"\tpool = table.concat({",
	}
	for at = 1, #pool, 64 do
		out[#out + 1] = string.format('\t\t"%s",', pool:sub(at, at + 63))
	end
	out[#out + 1] = "\t}),"
	out[#out + 1] = "\tvectors = {"
	for _, r in ipairs(records) do
		out[#out + 1] = string.format("\t\t{ %d, %d, %d, %d,", r[1], r[2], r[3], r[4])
		out[#out + 1] = string.format('\t\t\t"%s",', r[5])
		out[#out + 1] = string.format('\t\t\t"%s" },', r[6])
	end
	out[#out + 1] = "\t},"
	out[#out + 1] = "}"
	local tmp = fixture_path .. ".tmp"
	local fh = io.open(tmp, "w") or fail_usage("cannot write " .. tmp)
	fh:write(table.concat(out, "\n"), "\n")
	fh:close()
	local ok, err = os.rename(tmp, fixture_path)
	if not ok then fail_usage("cannot write " .. fixture_path .. ": " .. tostring(err)) end
	print(string.format("hmac_check: wrote %s: %d vectors, a pool of %d bytes", fixture_path, #records, #pool / 2))
end

if fixture_path then write_fixture() end

print(string.format("hmac_check: %s: %d vectors, %d mismatched", INTERPRETER, checked, mismatched))
for _, kind in ipairs({ "sha256", "hmac_sha256" }) do
	if smallest[kind] then print(smallest[kind].line) end
end
os.exit(mismatched == 0 and 0 or 1)
