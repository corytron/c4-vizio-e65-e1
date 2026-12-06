-- vz.apps: the SmartCast app catalogue the driver ships
-- (docs/smartcast-client-design.md section 2.1, rule §1.8).
--
-- The TV has no route that lists its apps (docs/research/01-smartcast-api.md
-- section 7, R§7), and VIZIO's own catalogue lives on the internet, which the
-- driver never reaches (contract §1.8; fetching it broke Home Assistant twice,
-- R§11.6). So the facts are shipped here: for each app, the three values
-- PUT /app/launch takes, NAME_SPACE, APP_ID and MESSAGE.
--
-- Which apps: six catalogues read for R§7 were compared (two snapshots of
-- VIZIO's own launch file, as bundled by vizaio and kept by kbrown/VizioApps,
-- and the lists of pyvizio, openHAB, jsammarco/VizioControl and
-- tv-owner-settings), taking each app's payload for every chipset ("*", the
-- only one the E65's Sigma chip matches). An app is here when at least three
-- of them give the same payload, plus Haystack News and WatchFree+, which the
-- contract names and two agree on. NAME_SPACE 2 and 4 count as one (they are
-- interchangeable, R§7); the value here is the one VIZIO's catalogue uses
-- today. `alt` lists other payloads a source reports for the same app (a
-- MediaTek-only id, an id from a newer catalogue): lookup recognises them, and
-- launch uses the main one. Which of these the 2017 E65 can run is unknown
-- until the hardware session (R§13 step 12). Names are the apps' own; the
-- table is facts, written for this project, no source's code or data file.
--
-- SmartCast Home (NAME_SPACE 4, APP_ID "1") is apps.HOME, not in the list:
-- its MESSAGE differs by platform (R§7), so lookup matches it whatever the
-- MESSAGE, and the driver goes home with the HOME key (4,15) rather than a
-- launch whose MESSAGE it would have to guess.
--
-- Safety (R§7 "Risks", R§11.24): a MESSAGE that is a URL makes the TV load
-- that page in its browser engine, which reaches the TV's internal APIs. So
-- apps.launchable() accepts a MESSAGE only when it is exactly one this file
-- ships for that app; any other app may be launched with no MESSAGE at all.
-- vz.proto.launch_app refuses whatever launchable() refuses.
--
-- Pure: no C4 call, no state beyond the constant tables built at load. The
-- module is the ordered list itself (apps[1], #apps, ipairs(apps)) with its
-- functions as fields. Entries: { name, name_space, app_id, message|nil,
-- aliases = {...}|nil, alt = { {name_space, app_id, message}, ... }|nil };
-- treat them as read-only.

local apps = {}

-- Cast receiver payloads (NAME_SPACE 0: the TV starts a Google Cast receiver
-- app and hands it this message), and the URL payloads VIZIO's catalogue
-- gives. Kept whole: the TV compares nothing, but launchable() does.
local PLUTO_CAST = '{"CAST_NAMESPACE":"urn:x-cast:tv.pluto",'
	.. '"CAST_MESSAGE":{"command":"initializePlayback","channel":"","episode":"","time":0}}'
local XUMO_CAST = '{"CAST_NAMESPACE":"urn:x-cast:com.google.cast.media",'
	.. '"CAST_MESSAGE":{"type":"LOAD","media":{},"autoplay":true,"currentTime":0,"customData":{}}}'
local VUDU_URL = "https://my.vudu.com/castReceiver/index.html?launch-source=app-icon"
local ASIANCRUSH_URL = "https://html5.asiancrush.com/?ua=viziosmartcast"
local ASIANCRUSH_URL_NEW = "https://blueprint.matchpoint.tv/asiancrush/"
-- The TV's own local web server (loopback, on the TV itself).
local WATCHFREE_PLUS_URL = "http://127.0.0.1:12345/scfs/sctv/main.html#/watchfreeplus"

local function app(name, name_space, app_id, message, extra)
	local entry = { name = name, name_space = name_space, app_id = app_id, message = message }
	if extra then
		entry.aliases = extra.aliases
		entry.alt = extra.alt
	end
	apps[#apps + 1] = entry
end

-- The apps every source has, first; then the rest in alphabetical order.
app("Netflix", 3, "1")
app("YouTube", 5, "1")
app("Prime Video", 2, "4", nil, {
	aliases = { "Amazon Prime Video" },
	-- some MediaTek sets run Prime Video as a native app (R§7)
	alt = { { name_space = 3, app_id = "3" } },
})
app("Disney+", 2, "75")
app("Hulu", 2, "3")
app("HBO Max", 2, "128", nil, { aliases = { "Max" } })
app("Apple TV+", 3, "4", nil, { aliases = { "Apple TV" } })
app("Paramount+", 2, "37", nil, { aliases = { "CBS All Access" } })
app("Peacock", 2, "88")
app("YouTube TV", 5, "3")
app("Plex", 2, "9")
app("Pluto TV", 0, "E6F74C01", PLUTO_CAST)
app("Tubi", 2, "61")
app("Fandango at Home", 2, "31", VUDU_URL, { aliases = { "Vudu" } })
app("WatchFree+", 2, "3014", WATCHFREE_PLUS_URL)
app("WatchFree+ On Demand", 2, "145", nil, { aliases = { "WatchFree+ AVOD" } })
app("Haystack News", 2, "60", nil, { aliases = { "Haystack" } })
app("Crackle", 2, "5")
app("iHeartRadio", 2, "6", nil, { aliases = { "iHeart" } })
app("Pandora", 2, "58")
app("Sling TV", 2, "150", nil, { aliases = { "Sling" } })
app("Starz", 2, "151")
app("XUMO", 0, "36E1EA1F", XUMO_CAST, {
	alt = { { name_space = 4, app_id = "62", message = XUMO_CAST } },
})

app("Acorn TV", 2, "74")
app("Adventure 2 Learning", 2, "83")
app("Amazon Music", 2, "156")
app("AsianCrush", 2, "27", ASIANCRUSH_URL, {
	alt = { { name_space = 2, app_id = "273", message = ASIANCRUSH_URL_NEW } },
})
app("Blackdove", 2, "66")
app("CBS News", 2, "42", nil, { alt = { { name_space = 2, app_id = "432" } } })
app("ConTV", 2, "18")
app("Curiosity Stream", 2, "12")
app("Dark Matter TV", 2, "81")
app("DAZN", 2, "34")
app("Dove Channel", 2, "16", nil, { alt = { { name_space = 2, app_id = "341" } } })
app("FilmRise", 2, "24")
app("Flixfling", 2, "36")
app("Free Games by Play.Works", 2, "104")
app("HappyKids.tv", 2, "85")
app("Local Now", 2, "79")
app("Love Destination", 2, "57")
app("MagellanTV", 2, "67")
app("Movies Anywhere", 2, "38")
app("NBC", 2, "10")
app("Newsy", 2, "15")
app("Party Tyme Karaoke", 2, "70")
app("PBS Kids", 2, "117")
app("Redbox", 2, "41")
app("Row8", 2, "102")
app("Sesame Street", 2, "68")
app("Toon Goggles", 2, "21")

-- SmartCast Home: NAME_SPACE 4, APP_ID "1". The MESSAGE seen differs by
-- platform: none (openHAB), the SCTV page on 2018-2019 sets (pyvizio), the
-- Conjure bundle on 2021+ sets (vizaio's capture); which one the E65 shows is
-- on the hardware checklist (R§13 step 8).
apps.HOME = {
	name = "SmartCast Home",
	name_space = 4,
	app_id = "1",
	aliases = { "Home" },
	messages = {
		'{"app":"home","bundle":"bundles/home"}',
		"http://127.0.0.1:12345/scfs/sctv/main.html",
	},
}

-- NAME_SPACE values with a meaning of their own (R§7).
apps.NS_CAST = 0 -- a Google Cast receiver app; APP_ID is its Cast app id
apps.NS_INPUT = 8 -- not an app: some firmware reports a physical input this way

-- Normalised forms --------------------------------------------------------

local function ns_class(ns)
	ns = tonumber(ns)
	if ns == 4 then
		return 2
	end
	return ns
end

local function id_string(app_id)
	if type(app_id) == "number" then
		if app_id ~= app_id or app_id == math.huge or app_id == -math.huge then
			return nil
		end
		return string.format("%.0f", app_id)
	end
	if type(app_id) == "string" and app_id ~= "" then
		return app_id
	end
	return nil
end

local function message_string(message)
	if type(message) == "string" and message ~= "" then
		return message
	end
	return nil
end

local function name_key(name)
	local s = string.lower(name)
	s = string.gsub(s, "%+", "plus")
	s = string.gsub(s, "&", "and")
	s = string.gsub(s, "[^%w]", "")
	return s
end

-- Indexes built once ----------------------------------------------------------

local by_name = {} -- name_key -> entry
local exact = {} -- "class|id|message" -> entry (message "" for none)
local by_id = {} -- "class|id" -> list of entries

local function payload_key(ns, app_id, message)
	return tostring(ns_class(ns)) .. "|" .. app_id .. "|" .. (message or "")
end

local function index_payload(entry, ns, app_id, message)
	exact[payload_key(ns, app_id, message)] = entry
	local id_key = tostring(ns_class(ns)) .. "|" .. app_id
	local list = by_id[id_key]
	if not list then
		list = {}
		by_id[id_key] = list
	end
	if list[#list] ~= entry then
		list[#list + 1] = entry
	end
end

for _, entry in ipairs(apps) do
	by_name[name_key(entry.name)] = entry
	for _, alias in ipairs(entry.aliases or {}) do
		by_name[name_key(alias)] = entry
	end
	index_payload(entry, entry.name_space, entry.app_id, entry.message)
	for _, a in ipairs(entry.alt or {}) do
		index_payload(entry, a.name_space, a.app_id, a.message)
	end
end
by_name[name_key(apps.HOME.name)] = apps.HOME
for _, alias in ipairs(apps.HOME.aliases) do
	by_name[name_key(alias)] = apps.HOME
end

local function is_home(ns, app_id)
	return ns_class(ns) == 2 and app_id == apps.HOME.app_id
end

-- Public functions ------------------------------------------------------------

-- The app's name and entry for a payload the TV reports (/app/current), or
-- nil. Takes (name_space, app_id, message) or one table with those fields.
-- Matching: SmartCast Home whatever its MESSAGE; then the exact payload (with
-- NAME_SPACE 2 and 4 as one, the main or an `alt` payload); then NAME_SPACE
-- and APP_ID alone, when only one app has them (a Cast app's MESSAGE carries
-- its own state, and VIZIO has changed some MESSAGEs over time). An input
-- reported as an app (NAME_SPACE 8) is no app: nil.
function apps.lookup(name_space, app_id, message)
	if type(name_space) == "table" then
		local t = name_space
		name_space, app_id, message = t.name_space, t.app_id, t.message
	end
	name_space = tonumber(name_space)
	app_id = id_string(app_id)
	if name_space == nil or app_id == nil or name_space == apps.NS_INPUT then
		return nil
	end
	if is_home(name_space, app_id) then
		return apps.HOME.name, apps.HOME
	end
	local entry = exact[payload_key(name_space, app_id, message_string(message))]
	if not entry then
		local list = by_id[tostring(ns_class(name_space)) .. "|" .. app_id]
		if list and #list == 1 then
			entry = list[1]
		end
	end
	if entry then
		return entry.name, entry
	end
	return nil
end

-- The entry for an app name or alias, or nil. Case, spaces and punctuation
-- are ignored, and "+" reads as "plus" ("disney plus" finds Disney+).
function apps.by_name(name)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	return by_name[name_key(name)]
end

-- Whether a payload may be sent to /app/launch: true, or false and the
-- reason. NAME_SPACE must be a whole number 0..255 and APP_ID a short token
-- of letters, digits, "-", "_" or "."; a MESSAGE is accepted only when it is
-- exactly one this file ships for that NAME_SPACE and APP_ID (see the header).
function apps.launchable(t)
	if type(t) ~= "table" then
		return false, "app must be a table"
	end
	local ns = tonumber(t.name_space)
	if ns == nil or ns ~= math.floor(ns) or ns < 0 or ns > 255 then
		return false, "name_space must be a whole number 0..255"
	end
	local app_id = id_string(t.app_id)
	if app_id == nil or #app_id > 64 or not string.find(app_id, "^[%w%-_%.]+$") then
		return false, "app_id must be a short token"
	end
	if ns == apps.NS_INPUT then
		return false, "name_space 8 is an input, not an app"
	end
	local message = t.message
	if message == nil then
		return true
	end
	if type(message) ~= "string" then
		return false, "message must be a string or nil"
	end
	if is_home(ns, app_id) then
		for _, m in ipairs(apps.HOME.messages) do
			if m == message then
				return true
			end
		end
		return false, "not a known SmartCast Home message"
	end
	if exact[payload_key(ns, app_id, message_string(message))] then
		return true
	end
	return false, "message is not the catalogue's for this app"
end

return apps
