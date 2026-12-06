-- vz.inputs: the fixed map from the driver's Control4 input bindings to the
-- TV's inputs (docs/v1-design.md section 2 "Input map"; issue #2).
--
-- SET_INPUT names a binding id on the room's path, never a TV input name
-- (PP 28_tv_proxy_commands/_55 SETINPUT.md), so the driver keeps one table,
-- keyed by binding id, that never changes in an update (R02 section 7.2;
-- connections cannot be removed or redefined, FUND
-- 14_updating_released_drivers/_2-DRIVERUPDATECONSIDERATIONS.md):
--   video 1000 -> hdmi1      video 1003 -> hdmi4
--   video 1001 -> hdmi2      video 1004 / audio 3004 -> comp
--   video 1002 -> hdmi3      (HDMI carries its sound: no HDMI audio inputs)
-- The video and audio ids of one port are one input (R02 section 7.2, AWOL
-- A6): switch once and answer with the id that was asked for.
--
-- The TV is addressed by CNAME ("hdmi1"), which every firmware accepts (R01
-- section 5); the TV's own fixed names ("HDMI-1") and the owner's labels
-- ("BLU-RAY") are shown beside it and never matched on (ET I1, I3). Inputs
-- the TV reports that carry no external signal (cast, usb, airplay,
-- watchfree: ET I7) have no binding and get no INPUT_CHANGED.
--
-- Checks before a switch (contract section 2, ET I4, EC4 R13 and R14):
--   unmapped  a binding id outside the table (a typo in programming, a
--             mini-app id before apps exist): refused, never a default;
--   absent    the TV's own input list is known and lacks the input (a
--             3-HDMI model): refused;
--   hidden    the TV's list marks that input hidden: refused, unless every
--             listed input is marked hidden, which says nothing about any
--             one of them (the flag's meaning on the E65 is ET V18's to
--             settle, so a firmware that flags them all is not taken at
--             its word).
-- An unknown list (nil) refuses nothing: the TV's own answer decides.
--
-- Guidelines (docs/c4-av-guidelines.md): T6 (a fixed table from binding id
-- to TV input), T39 (inputs 1000-1004 and 3004 in their ranges), T40/T41
-- (a video input per physical input, named as the back panel names it, and
-- an audio input only where the sound travels apart: Component), T49 (static bindings
-- only), T71 (programming text in Control4's words: "HDMI 2", not hdmi2).
--
-- Pure: no C4 call, no state beyond the constant tables. inputs.new(ctx)
-- binds the checks to a function that returns the TV's current list.
--
-- API:
--   inputs.VIDEO, inputs.AUDIO     binding id -> cname (read-only)
--   inputs.ORDER                   the five cnames in back-panel order
--   inputs.cname_of(binding)       cname or nil (a number or a numeric string)
--   inputs.video_of(cname)         1000..1004 or nil
--   inputs.audio_of(cname)         3004 for comp, else nil
--   inputs.is_mapped(cname)        true for the five mapped inputs
--   inputs.label(cname)            "HDMI 2", "Component", "SmartCast", ...
--   inputs.list()                  { { cname, label, video, audio }, ... }
--   inputs.lookup(v)               cname for a binding id, a cname or a label
--   inputs.check(binding, tv_list) cname, nil | nil, reason, detail
--   inputs.describe(cname, tv_list) "HDMI 2 (Apple TV)" or "HDMI 2"
--   inputs.reason_text(reason, binding, cname)  a Last Action text (<= 40)
--   local obj = inputs.new({ tv_inputs = function() return list end })
--   obj:check(binding), obj:describe(cname), obj:tv_inputs()
-- tv_list is either vz.proto.parse_inputs' list ({ cname, name, label,
-- hidden, ... }) or deviceinfo's INPUTS (a list of cname strings).

local inputs = {}

inputs.ORDER = { "hdmi1", "hdmi2", "hdmi3", "hdmi4", "comp" }

-- The connection names of driver.xml (contract section 2): Control4's words
-- for the back panel (T71).
local LABELS = {
	hdmi1 = "HDMI 1",
	hdmi2 = "HDMI 2",
	hdmi3 = "HDMI 3",
	hdmi4 = "HDMI 4",
	comp = "Component",
	-- The TV's own sources that have no binding (ET I5, I7).
	cast = "SmartCast",
	smartcast = "SmartCast",
	usb = "USB",
	airplay = "AirPlay",
	watchfree = "WatchFree+",
}

inputs.FIRST_VIDEO = 1000
inputs.FIRST_AUDIO = 3000

-- Audio inputs: only Component has one (its analog L/R, 3004). An HDMI
-- input carries its sound with the picture, so the HDMI inputs are video
-- connections only, as in Snap One's sample TV driver (XML
-- 15_common_xml/_34-connections.md; owner, 2026-12-06).
local AUDIO_INPUTS = { comp = inputs.FIRST_AUDIO + 4 }

inputs.VIDEO = {}
inputs.AUDIO = {}
local VIDEO_OF = {}
local AUDIO_OF = {}
for i, cname in ipairs(inputs.ORDER) do
	local video = inputs.FIRST_VIDEO + i - 1
	local audio = AUDIO_INPUTS[cname]
	inputs.VIDEO[video] = cname
	VIDEO_OF[cname] = video
	if audio then
		inputs.AUDIO[audio] = cname
		AUDIO_OF[cname] = audio
	end
end

-- A binding id as a whole number, or nil.
local function binding_id(v)
	local n = tonumber(v)
	if n == nil or n ~= n or n ~= math.floor(n) then
		return nil
	end
	return n
end

local function lower(v)
	if type(v) ~= "string" then
		return nil
	end
	return string.lower(v)
end

function inputs.cname_of(binding)
	local id = binding_id(binding)
	if id == nil then
		return nil
	end
	return inputs.VIDEO[id] or inputs.AUDIO[id]
end

function inputs.video_of(cname)
	return VIDEO_OF[lower(cname) or ""]
end

function inputs.audio_of(cname)
	return AUDIO_OF[lower(cname) or ""]
end

function inputs.is_mapped(cname)
	return VIDEO_OF[lower(cname) or ""] ~= nil
end

-- The name a person reads: the back panel's for the mapped inputs, the
-- TV's own source names for the rest, else the cname as the TV sent it.
function inputs.label(cname)
	local c = lower(cname)
	if c == nil then
		return "Unknown input"
	end
	return LABELS[c] or cname
end

function inputs.list()
	local out = {}
	for i, cname in ipairs(inputs.ORDER) do
		out[i] = { cname = cname, label = LABELS[cname], video = VIDEO_OF[cname], audio = AUDIO_OF[cname] }
	end
	return out
end

-- The cname for a binding id (1001, "3001"), a cname ("hdmi2", any case) or
-- a label ("HDMI 2", any case, spaces optional), for programming lists; nil
-- for anything else.
function inputs.lookup(v)
	local by_binding = inputs.cname_of(v)
	if by_binding then
		return by_binding
	end
	local c = lower(v)
	if c == nil then
		return nil
	end
	if VIDEO_OF[c] then
		return c
	end
	local squashed = string.gsub(c, "%s+", "")
	for _, cname in ipairs(inputs.ORDER) do
		if string.gsub(string.lower(LABELS[cname]), "%s+", "") == squashed then
			return cname
		end
	end
	return nil
end

-- The entry for `cname` in a TV list, and whether every table entry of the
-- list is marked hidden. Entries are tables (parse_inputs) or strings
-- (deviceinfo INPUTS).
local function find(tv_list, cname)
	local entry, tables, hidden = nil, 0, 0
	for _, e in ipairs(tv_list) do
		local c
		if type(e) == "table" then
			tables = tables + 1
			if e.hidden == true then
				hidden = hidden + 1
			end
			c = lower(e.cname)
		else
			c = lower(e)
		end
		if c == cname and entry == nil then
			entry = e
		end
	end
	return entry, tables > 0 and hidden == tables
end

-- cname when the binding may be switched to; else nil, a reason
-- ("unmapped", "absent", "hidden") and the cname when one is known.
function inputs.check(binding, tv_list)
	local cname = inputs.cname_of(binding)
	if cname == nil then
		return nil, "unmapped"
	end
	if type(tv_list) ~= "table" or tv_list[1] == nil then
		return cname
	end
	local entry, all_hidden = find(tv_list, cname)
	if entry == nil then
		return nil, "absent", cname
	end
	if type(entry) == "table" and entry.hidden == true and not all_hidden then
		return nil, "hidden", cname
	end
	return cname
end

-- "HDMI 2 (Apple TV)" when the TV's list gives the input a label of its
-- own, else the label alone. The TV's fixed names ("HDMI-2") are not
-- labels.
function inputs.describe(cname, tv_list)
	local text = inputs.label(cname)
	local c = lower(cname)
	if c == nil or type(tv_list) ~= "table" then
		return text
	end
	local entry = find(tv_list, c)
	if type(entry) ~= "table" then
		return text
	end
	local own = entry.label
	if type(own) ~= "string" or own == "" or own == entry.name or lower(own) == c
		or lower(own) == lower(text) then
		return text
	end
	return text .. " (" .. own .. ")"
end

local MAX_TEXT = 40

local function cut(text)
	if #text > MAX_TEXT then
		return string.sub(text, 1, MAX_TEXT)
	end
	return text
end

-- The Last Action text for a refused switch (Composer cuts rows at about 40
-- characters, R02 section 13.1).
function inputs.reason_text(reason, binding, cname)
	if reason == "unmapped" then
		return cut("Not switched: no input " .. tostring(binding))
	elseif reason == "absent" then
		return cut("Not switched: TV has no " .. inputs.label(cname))
	elseif reason == "hidden" then
		return cut("Not switched: " .. inputs.label(cname) .. " hidden on TV")
	end
	return cut("Not switched: " .. tostring(reason))
end

-- Bound to the TV's current list --------------------------------------------

local Inputs = {}
Inputs.__index = Inputs

function inputs.new(ctx)
	ctx = ctx or {}
	return setmetatable({ _tv_inputs = ctx.tv_inputs }, Inputs)
end

-- The TV's list, or nil when unknown or the source fails.
function Inputs:tv_inputs()
	local fn = self._tv_inputs
	if type(fn) ~= "function" then
		return nil
	end
	local ok, list = pcall(fn)
	if ok and type(list) == "table" then
		return list
	end
	return nil
end

function Inputs:check(binding)
	return inputs.check(binding, self:tv_inputs())
end

function Inputs:describe(cname)
	return inputs.describe(cname, self:tv_inputs())
end

return inputs
