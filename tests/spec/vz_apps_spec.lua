-- vz.apps: the shipped app catalogue of docs/smartcast-client-design.md
-- section 2.1 (rule §1.8: shipped, never fetched), its lookup of what
-- /app/current reports, and the launch guard against URL MESSAGEs
-- (docs/research/01-smartcast-api.md section 7, "Risks").

describe("vz.apps", function()
	local apps

	setup(function()
		apps = require("vz.apps")
	end)

	local function class(ns)
		return ns == 4 and 2 or ns
	end

	it("loads without touching C4 (nothing fetched, nothing called)", function()
		-- busted gives each spec file its own environment: the module sees _G.
		local saved_c4, saved_mod = rawget(_G, "C4"), package.loaded["vz.apps"]
		rawset(_G, "C4", setmetatable({}, { __index = function(_, k) error("C4." .. tostring(k) .. " read at load") end }))
		package.loaded["vz.apps"] = nil
		local ok, err = pcall(require, "vz.apps")
		rawset(_G, "C4", saved_c4)
		package.loaded["vz.apps"] = saved_mod
		assert.is_true(ok, err)
	end)

	it("is an ordered list of { name, name_space, app_id, message }", function()
		assert.is_true(#apps >= 40)
		for i, a in ipairs(apps) do
			local where = "entry " .. i
			assert.is_string(a.name, where)
			assert.is_number(a.name_space, a.name)
			assert.equal(math.floor(a.name_space), a.name_space, a.name)
			assert.is_string(a.app_id, a.name)
			assert.matches("^[%w%-_%.]+$", a.app_id, 1, a.name)
			assert.is_true(a.message == nil or (type(a.message) == "string" and a.message ~= ""), a.name)
			assert.are_not.equal(8, a.name_space, a.name)
		end
		assert.equal("Netflix", apps[1].name)
	end)

	it("has the apps the contract names", function()
		for _, name in ipairs({ "Netflix", "YouTube", "Prime Video", "Disney+", "Hulu", "HBO Max", "Max", "Plex",
			"Pluto TV", "WatchFree+", "Haystack", "Vudu", "Tubi", "Crackle", "iHeart" }) do
			assert.is_table(apps.by_name(name), name)
		end
	end)

	it("gives the payloads the hardware session tests first (Netflix, YouTube, Prime Video)", function()
		local function payload(name)
			local a = apps.by_name(name)
			return { a.name_space, a.app_id, a.message }
		end
		assert.same({ 3, "1" }, payload("Netflix"))
		assert.same({ 5, "1" }, payload("YouTube"))
		assert.same({ 2, "4" }, payload("Prime Video"))
	end)

	it("never gives two apps one name, alias or payload", function()
		local names, payloads = {}, {}
		local function claim(t, key, who)
			assert.is_nil(t[key], who .. " collides with " .. tostring(t[key]))
			t[key] = who
		end
		local function norm(s)
			return (string.gsub(string.gsub(string.lower(s), "%+", "plus"), "[^%w]", ""))
		end
		local function payload_key(ns, id, msg)
			return class(ns) .. "|" .. id .. "|" .. (msg or "")
		end
		for _, a in ipairs(apps) do
			claim(names, norm(a.name), a.name)
			for _, alias in ipairs(a.aliases or {}) do
				claim(names, norm(alias), a.name)
			end
			claim(payloads, payload_key(a.name_space, a.app_id, a.message), a.name)
			for _, alt in ipairs(a.alt or {}) do
				claim(payloads, payload_key(alt.name_space, alt.app_id, alt.message), a.name)
			end
		end
		assert.is_nil(names[norm(apps.HOME.name)])
	end)

	describe("lookup", function()
		it("names an app from the payload /app/current reports, and gives its entry", function()
			local name, entry = apps.lookup(3, "1", nil)
			assert.equal("Netflix", name)
			assert.equal(apps.by_name("Netflix"), entry)
			assert.equal("Fandango at Home",
				(apps.lookup(2, "31", "https://my.vudu.com/castReceiver/index.html?launch-source=app-icon")))
		end)

		it("takes one table with the payload's fields", function()
			assert.equal("YouTube", (apps.lookup({ name_space = 5, app_id = "1" })))
		end)

		it("treats NAME_SPACE 2 and 4 as one", function()
			assert.equal("Disney+", (apps.lookup(4, "75")))
			assert.equal("Disney+", (apps.lookup(2, "75")))
		end)

		it("recognises the alternative payloads sources report", function()
			assert.equal("Prime Video", (apps.lookup(3, "3")))
			assert.equal("CBS News", (apps.lookup(2, "432")))
			assert.equal("XUMO", (apps.lookup(4, "62", apps.by_name("XUMO").message)))
		end)

		it("matches on NAME_SPACE and APP_ID alone when the MESSAGE differs", function()
			assert.equal("Pluto TV", (apps.lookup(0, "E6F74C01", '{"CAST_NAMESPACE":"urn:x-cast:tv.pluto"}')))
			assert.equal("Hulu", (apps.lookup(2, "3", "anything")))
		end)

		it("names SmartCast Home whatever its MESSAGE", function()
			assert.equal("SmartCast Home", (apps.lookup(4, "1", nil)))
			assert.equal("SmartCast Home", (apps.lookup(4, "1", '{"app":"home","bundle":"bundles/home"}')))
			assert.equal("SmartCast Home", (apps.lookup(4, "1", "http://127.0.0.1:12345/scfs/sctv/main.html")))
			local _, entry = apps.lookup(2, "1")
			assert.equal(apps.HOME, entry)
		end)

		it("takes a numeric APP_ID or NAME_SPACE as the TV might send them", function()
			assert.equal("Disney+", (apps.lookup("2", 75)))
		end)

		it("answers nil for an input reported as an app, an unknown payload and nonsense", function()
			assert.is_nil(apps.lookup(8, "hdmi1"))
			assert.is_nil(apps.lookup(2, "99999"))
			assert.is_nil(apps.lookup(0, "00000000"))
			assert.is_nil(apps.lookup(nil, "1"))
			assert.is_nil(apps.lookup(3, nil))
			assert.is_nil(apps.lookup(3, ""))
			assert.is_nil(apps.lookup(3, 0 / 0))
		end)
	end)

	describe("by_name", function()
		it("ignores case, spaces and punctuation, and reads + as plus", function()
			assert.equal("Disney+", apps.by_name("disney plus").name)
			assert.equal("Disney+", apps.by_name("DISNEY+").name)
			assert.equal("Paramount+", apps.by_name("Paramount Plus").name)
			assert.equal("YouTube TV", apps.by_name("youtubetv").name)
		end)

		it("finds an app by an alias", function()
			assert.equal("HBO Max", apps.by_name("Max").name)
			assert.equal("Fandango at Home", apps.by_name("Vudu").name)
			assert.equal(apps.HOME, apps.by_name("Home"))
			assert.equal(apps.HOME, apps.by_name("SmartCast Home"))
		end)

		it("answers nil for an unknown name or a non-string", function()
			assert.is_nil(apps.by_name("Not An App"))
			assert.is_nil(apps.by_name(""))
			assert.is_nil(apps.by_name(nil))
			assert.is_nil(apps.by_name(3))
		end)
	end)

	describe("launchable", function()
		it("accepts every catalogue payload, main and alternative", function()
			for _, a in ipairs(apps) do
				assert.is_true(apps.launchable(a), a.name)
				for _, alt in ipairs(a.alt or {}) do
					assert.is_true(apps.launchable(alt), a.name .. " (alt)")
				end
			end
		end)

		it("accepts any app with no MESSAGE", function()
			assert.is_true(apps.launchable({ name_space = 2, app_id = "99999" }))
			assert.is_true(apps.launchable(apps.HOME))
		end)

		it("refuses a MESSAGE the catalogue does not ship, such as a URL for the browser engine", function()
			local ok, reason = apps.launchable({ name_space = 4, app_id = "3001", message = "https://example.com/page" })
			assert.is_false(ok)
			assert.matches("catalogue", reason)
			assert.is_false((apps.launchable({ name_space = 4, app_id = "17", message = "http://example.com/" })))
			-- the URL launch also worked with APP_ID 3 (R§7): Hulu's id
			assert.is_false((apps.launchable({ name_space = 4, app_id = "3", message = "http://example.com/" })))
			-- a catalogue MESSAGE under another app's id
			local vudu = apps.by_name("Vudu")
			assert.is_false((apps.launchable({ name_space = 2, app_id = "3", message = vudu.message })))
			assert.is_false((apps.launchable({ name_space = 0, app_id = "E6F74C01", message = '{"CAST_MESSAGE":{}}' })))
			assert.is_false((apps.launchable({ name_space = 2, app_id = "4", message = 7 })))
		end)

		it("takes SmartCast Home only with a MESSAGE seen on a platform, or none", function()
			for _, m in ipairs(apps.HOME.messages) do
				assert.is_true(apps.launchable({ name_space = 4, app_id = "1", message = m }))
			end
			assert.is_false((apps.launchable({ name_space = 4, app_id = "1", message = "http://127.0.0.1:12345/other" })))
		end)

		it("refuses an input, a bad NAME_SPACE or APP_ID, and a non-table", function()
			local ok, reason = apps.launchable({ name_space = 8, app_id = "hdmi1" })
			assert.is_false(ok)
			assert.matches("input", reason)
			assert.is_false((apps.launchable({ name_space = 2.5, app_id = "4" })))
			assert.is_false((apps.launchable({ name_space = 300, app_id = "4" })))
			assert.is_false((apps.launchable({ name_space = 2, app_id = "../x" })))
			assert.is_false((apps.launchable({ name_space = 2, app_id = "" })))
			assert.is_false((apps.launchable({ name_space = 2, app_id = string.rep("1", 65) })))
			assert.is_false((apps.launchable("Netflix")))
		end)
	end)
end)
