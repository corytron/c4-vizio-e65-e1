-- mDNS for VIZIO SmartCast TVs (#2, docs/smartcast-client-design.md §2.3;
-- docs/edge-cases-tv.md §1): the shared query and parser (common/mdns.lua,
-- which documents the format and the bounds) configured for
-- _viziocast._tcp.local, the one service the official app browses
-- (research §9.2). This module is that instance itself, with one helper,
-- hints(c). The pattern is the Hue driver's bridge/mdns.lua
-- (corytron/c4-hue-driver@6978ec9 src/hue_bridge/bridge/mdns.lua), for
-- this service and its TXT keys. vz/discovery.lua sends the query and hands
-- every datagram it receives to a window of this instance.
--
-- What the E65 answered (research §9.2, LIVE from the VM): instance = the
-- cast name, SRV port 7345, target viziocasttv.local, an A record with the
-- TV's address, TTL 10 s, and TXT keys among them name (the cast name), mdl
-- (the model), did (the DIID), eth and wifi (the MACs, twelve hex digits),
-- hsp (the HTTPS port, 7345), pwr (3 in standby; meaning unknown). Read
-- here: did as the id (identity.normalise_diid), mdl, name, eth, wifi, hsp
-- and pwr. Never kept: cid and ccd (identifiers of unknown meaning, private,
-- research §9.2), fver and the rest. Every TXT value is a hint: only the
-- identity check at the address decides (ET A20).
--
-- The addresses a candidate may have: private, link-local or documentation
-- networks, never the internet (common/mdns.lua usable_address).
--
-- Fields: those of a common/mdns.lua instance (GROUP, PORT, SERVICE,
-- MAX_PACKET, MAX_RECORDS, MAX_JUMPS, MAX_NAME, MAX_ANSWERS, FIELDS; query,
-- parse, candidates, read, usable_address, window) and:
--   hints(c)   what a candidate or a window row says about the TV, cleaned:
--              { diid, model, cast_name, mac_eth, mac_wifi, port, pwr,
--              instance }; port = the SRV port, else TXT hsp, when it is a
--              valid port

local common = require("common.mdns")
local identity = require("vz.identity")

local M = common.new({
	service = "_viziocast._tcp.local",
	txt = { id = "did", model = "mdl", name = "name", eth = "eth", wifi = "wifi", hsp = "hsp", pwr = "pwr" },
	normalise_id = identity.normalise_diid,
})

function M.hints(c)
	if type(c) ~= "table" then
		return {}
	end
	return {
		diid = identity.normalise_diid(c.id),
		model = identity.clean(c.model),
		cast_name = identity.clean(c.name),
		mac_eth = identity.normalise_mac(c.eth),
		mac_wifi = identity.normalise_mac(c.wifi),
		port = identity.valid_port(c.port) or identity.valid_port(c.hsp),
		pwr = identity.clean(c.pwr, 8),
		instance = identity.clean(c.instance, 128),
	}
end

return M
