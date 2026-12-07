-- vz.keys: the SmartCast remote keys the driver may send with
-- PUT /key_command/ (docs/smartcast-client-design.md section 2.1).
--
-- Each key is a (codeset, code) pair. The table is built from the key survey
-- of docs/research/01-smartcast-api.md section 4 (R§4): where the sources
-- agree a key has no flag; where they disagree, or the code is unverified on
-- 2017 firmware, the key carries `test = true`, so the driver may offer it
-- and the hardware session decides (R§13 step 17). Verified on the E65-E1
-- (firmware 11.0, owner watching, 2026-12-06): POWER_ON, POWER_OFF, VOL_*,
-- the mute keys (all three toggle there), UP, DOWN, RIGHT, OK, BACK, MENU,
-- INFO, HOME, EXIT as (4,3) and INPUT_NEXT (its input picker). Still unverified:
-- CC (no captioned source).
--
-- Two codes are never sent (keys.FORBIDDEN), and vz.proto.key_command refuses
-- them whatever the caller passes:
--   (4,17)  starts store demo mode on 2017 firmware (R§4, contract §1.5);
--   (11,2)  the power toggle: power goes only by the discrete (11,1) and
--           (11,0) (contract §1.4, pyvizio issue #163 in R§3).
-- POWER_ON and POWER_OFF are the only "absolute" keys (contract §1.3: retried
-- once when the read-back disagrees). The mute keys are not: on 2020+ sets
-- all three mute codes toggle (R§4), so a retry could undo the first press.
--
-- Pure: no C4 call, no state beyond the constant tables built at load.
--
-- Each key entry is a table with both spellings of its pair, so callers may
-- read it either way: { codeset, code, codeset = n, code = n, name = "VOL_UP",
-- test = true|nil, absolute = true|nil }. Treat entries as read-only.

local keys = {}

local by_name = {}
local by_pair = {}
local order = {}

local function pair_key(codeset, code)
	return tostring(codeset) .. ":" .. tostring(code)
end

local function def(name, codeset, code, flags)
	local entry = { codeset, code, codeset = codeset, code = code, name = name }
	if flags then
		entry.test = flags.test or nil
		entry.absolute = flags.absolute or nil
	end
	keys[name] = entry
	by_name[name] = entry
	by_pair[pair_key(codeset, code)] = entry
	order[#order + 1] = name
end

local TEST = { test = true }
local ABSOLUTE = { absolute = true }

-- Power (codeset 11): discrete on and off only.
def("POWER_ON", 11, 1, ABSOLUTE)
def("POWER_OFF", 11, 0, ABSOLUTE)

-- Audio (codeset 5).
def("VOL_UP", 5, 1)
def("VOL_DOWN", 5, 0)
def("MUTE_ON", 5, 3)
def("MUTE_OFF", 5, 2)
def("MUTE_TOGGLE", 5, 4)

-- D-pad (codeset 3).
def("UP", 3, 8)
def("DOWN", 3, 0)
def("LEFT", 3, 1)
def("RIGHT", 3, 7)
def("OK", 3, 2)

-- Navigation (codeset 4). (4,3) and (4,4) mean different things in different
-- sources; (4,17) is forbidden (see above). (4,3) is EXIT on the E65-E1: it
-- closed the open settings menu and did nothing else, while (9,0), the EXIT
-- of most sources, was accepted and ignored (hardware 2026-12-06). SmartCast
-- Home is HOME (4,15), so no separate SMARTCAST key is offered.
def("BACK", 4, 0)
def("MENU", 4, 8)
def("INFO", 4, 6)
def("HOME", 4, 15)
def("EXIT", 4, 3)
def("CC", 4, 4, TEST)

-- Transport (codeset 2): the first four agree everywhere; stop, next and
-- previous come from one key survey only.
def("PLAY", 2, 3)
def("PAUSE", 2, 2)
def("FF", 2, 0)
def("REW", 2, 1)
def("STOP", 2, 9, TEST)
def("NEXT", 2, 10, TEST)
def("PREV", 2, 11, TEST)

-- Channel (codeset 8). The E65 has no tuner, so these may act only in apps.
def("CH_UP", 8, 1)
def("CH_DOWN", 8, 0)
def("CH_PREV", 8, 2)

-- Video (codeset 6) and input (codeset 7).
def("PIC_MODE", 6, 0)
def("WIDE", 6, 1, TEST)
def("PIC_SIZE", 6, 2)
def("INPUT_NEXT", 7, 1) -- opens the E65-E1's input picker (hardware, 2026-12-06)

-- Digits as ASCII in codeset 0 (48..57), as every source that types numbers
-- does; (0,0)..(0,9) are control characters that tuner-less sets refuse (R§4).
for d = 0, 9 do
	def("DIGIT_" .. d, 0, 48 + d)
end

-- Codes never sent, each with its reason. Same double spelling as the keys.
keys.FORBIDDEN = {
	{ 4, 17, codeset = 4, code = 17, reason = "starts store demo mode on 2017 firmware" },
	{ 11, 2, codeset = 11, code = 2, reason = "power toggle; power goes only by the discrete on and off keys" },
}

local forbidden = {}
for _, f in ipairs(keys.FORBIDDEN) do
	forbidden[pair_key(f.codeset, f.code)] = f.reason
end

-- true and the reason when (codeset, code) must never be sent, else false.
function keys.is_forbidden(codeset, code)
	local reason = forbidden[pair_key(codeset, code)]
	if reason then
		return true, reason
	end
	return false
end

-- Whether (codeset, code) is an absolute key (contract §1.3): one whose
-- effect does not depend on the state it is sent in. Only the discrete power
-- keys qualify.
function keys.is_absolute(codeset, code)
	local entry = by_pair[pair_key(codeset, code)]
	return entry ~= nil and entry.absolute == true
end

-- The key entry for a name ("VOL_UP", any case), or nil.
function keys.lookup(name)
	if type(name) ~= "string" then
		return nil
	end
	return by_name[string.upper(name)]
end

-- The name of the key at (codeset, code), or nil (for logs).
function keys.name_of(codeset, code)
	local entry = by_pair[pair_key(codeset, code)]
	return entry and entry.name or nil
end

-- Every key name, in the order of the table above.
function keys.names()
	local copy = {}
	for i, name in ipairs(order) do
		copy[i] = name
	end
	return copy
end

-- ASCII control characters text entry accepts besides 32..126 (R§4):
-- backspace, tab, return, escape.
local CONTROL_OK = { [8] = true, [9] = true, [13] = true, [27] = true }

-- One character as a codeset 0 key: `c` is a one-character string or its
-- byte value. nil for anything outside printable ASCII and the four control
-- characters above (the codeset types ASCII only).
function keys.char(c)
	local b
	if type(c) == "string" then
		if #c ~= 1 then
			return nil
		end
		b = string.byte(c)
	elseif type(c) == "number" then
		b = c
	else
		return nil
	end
	if b ~= math.floor(b) or not ((b >= 32 and b <= 126) or CONTROL_OK[b]) then
		return nil
	end
	return { 0, b, codeset = 0, code = b, char = string.char(b) }
end

-- A string as a list of codeset 0 keys, in order (space is 32). nil and a
-- message naming the first character the codeset cannot type.
function keys.text(s)
	if type(s) ~= "string" then
		return nil, "text must be a string"
	end
	local list = {}
	for i = 1, #s do
		local k = keys.char(string.sub(s, i, i))
		if not k then
			return nil, string.format("character %d (byte %d) is not printable ASCII", i, string.byte(s, i))
		end
		list[i] = k
	end
	return list
end

return keys
