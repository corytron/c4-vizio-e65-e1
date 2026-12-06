"""The fake TV's state and its answers, with no I/O (docs/smartcast-client-design.md §2.4).

TV.handle(method, path, headers, body) answers one request of the SmartCast API as the owner's 2017
E65-E1 does, as far as docs/research/01-smartcast-api.md (R) knows it; every shape is R's, rewritten
with the project's placeholders (§1.9 of the contract). Where R says a behaviour is unknown on the
E65, the fake picks one and says so here; most such picks are an option (DEFAULT_OPTIONS) so a spec can
try the other era's behaviour.

What it answers:
  unauthenticated   GET /state/device/deviceinfo, GET /state/device/power_mode, PUT /pairing/start,
                    /pairing/pair, /pairing/cancel. Everything else needs the AUTH header of a paired
                    device: without it HTTP 403 with the JSON REQUIRES_PAIRING envelope (R§1.3, seen live).
  not found         a route the TV has not: HTTP 404 with an HTML body, as /state_extended on the E65
                    (R§9.4); option not_found="uri_not_found" answers 200 URI_NOT_FOUND instead (2020+).
  keys              PUT /key_command/ (also without the slash): KEYLIST of {CODESET, CODE, ACTION}. Power
                    (11,0) off, (11,1) on, (11,2) toggle; (5,1)/(5,0) volume +-1; (5,3)/(5,2)/(5,4) mute
                    on/off/toggle; (4,15) home (the cast input, SmartCast Home); (6,0) picture mode cycle;
                    a navigation key (codesets 3, 4) ends a blank screen; (4,17) sets the demo flag (store
                    demo mode on 2017 firmware, R§4). Every key is logged (TV.keys). KEYDOWN acts as a
                    press, KEYUP does nothing. A codeset over 13 answers FAILURE [assumed]; a malformed list
                    INVALID_PARAMETER and nothing of it acts.
  inputs            GET .../devices/current_input (VALUE the fixed NAME, "HDMI-1"; the cast input reads
                    option cast_input_value), GET .../devices/name_input (T_DEVICE_V1 items, the user's
                    label in VALUE.NAME, a hidden input ENABLED "FALSE", cast READONLY), PUT current_input
                    MODIFY with the CNAME (or the NAME, option accept_input_name) and the current HASHVAL.
                    A hidden or unknown input answers FAILURE. Option input_delay_s: the switch lands later
                    (a read right after the PUT still shows the old input, R§5).
  volume and mute   the menu leaves audio/volume (0..100) and audio/mute ("Off"/"On") with HASHVALs, and
                    the flat routes /audio/volume/level, /audio/volume/mute, /audio/volume/increase and
                    /decrease (R§6; option flat_volume=False makes them 404).
  apps              GET /app/current (ITEM T_APP_V1; off the cast input VALUE is null, or option
                    app_on_hdmi), PUT /app/launch {"VALUE": {NAME_SPACE, APP_ID, MESSAGE}}: the app runs and
                    the input becomes cast. Leaving the cast input ends the app.
  menu              GET/PUT /menu_native/dynamic/tv_settings[/<path>] and GET /menu_native/static/... for
                    the choices and ranges: picture (picture_mode and the sliders), audio, timers
                    (sleep_timer, auto_power_off_timer, blank_screen), devices, and system as the E65-E1
                    lists it (read from the set's own API, 2026-12-06): the decoy action service_check
                    "Check for Updates", system_information (tv_information), menu_language, the menus
                    local_time_settings and cec, power_mode "Eco Mode"/"Quick Start", aspect_ratio,
                    cast_name "Display Name" (the identity's cast name), the menus mobile_devices and
                    accessibility, and reset_and_admin "Reset & Admin": factory_reset "Reset to Factory
                    Settings", service_reset "Reboot TV", power_indicator, system_pin, smart_interactivity
                    "Viewing Data", the menu advertising, vizio_privacy_policy and store_demo (the demo
                    flag). No reboot item sits in system itself, and admin_and_privacy and support are
                    absent (404). The children of the menus the set's listing does not open, the choices of
                    the new lists and the values of the PIN and Display Name items are [assumed]. Reboot
                    TV (REBOOT_PATH) powers the TV off and on (TV.reboots counts it); a write to Check for
                    Updates or to any other item of Reset & Admin is a violation (dangerous()), and the
                    factory reset also acts. PATCH {"menu_names": {path: name}} renames an item (null puts
                    the set's name back), as another firmware might name it. A write is
                    {"REQUEST": "MODIFY", "VALUE": v, "HASHVAL": h}: HASHVAL missing INVALID_PARAMETER,
                    stale HASHVAL_ERROR, a value not offered INVALID_PARAMETER, out of range
                    VALUE_OUT_OF_RANGE, a read-only item READ_ONLY_ERROR. An action takes "ACTION" or
                    "MODIFY" (option action_verb).
  HASHVAL           an integer per item. Option hashval_mode "write" (the default, the contract's rule):
                    it changes on every write, even one back to an earlier value, so a stale cached one
                    always fails; "content": it depends on the value only and comes back with it (R§1.6).

Power. While on, everything acts. In Quick Start standby (power off) every route answers, power_mode
reads 0, the power-on keys (11,1) and (11,2) act, and every other key, menu write and launch answers
SUCCESS and changes nothing [assumed: R does not know what the E65 does with them in standby]. In Eco
Mode standby the TV is off the network: TV.silent() is true and the server answers nothing at all.
After a power-on, option boot_delay_s seconds of boot: every key and write answers SUCCESS and changes
nothing (power keys included) [assumed]. A SUCCESS that changed nothing carries Response.note.

Pairing (R§2). start opens one session (a PIN "on screen", printed through `say`, readable through
pairing_info()); a second start while one is open answers BLOCKED, whoever asks. pair with the right PIN
as a string answers ITEM AUTH_TOKEN, bound to DEVICE_ID: pairing the same DEVICE_ID again replaces its
token (the old one gets 403); other ids keep theirs. A wrong PIN answers PAIRING_DENIED (the session
survives unless option wrong_pin_ends_session); the max_pin_attempts-th wrong one answers
MAX_CHALLENGES_EXCEEDED, ends the session and refuses starts for lockout_s. A PIN given as a number, a
wrong PAIRING_REQ_TOKEN, another DEVICE_ID or no open session answer CHALLENGE_INCORRECT [assumed for the
last three]. cancel with the session's DEVICE_ID ends it; cancel always answers SUCCESS (seen live with no
session). The PIN expires after pin_timeout_s. Option pairing_wakes (default on): a start in Quick Start
standby lights the panel (observed once on the E65, R§1.8), and the end of that session puts it back to
standby unless a power key or the remote turned it on meanwhile [assumed]. A new device id past
max_paired paired devices answers TOO_MANY_PAIRED_DEVICES at start [assumed].

Violations (TV.violations): what the contract forbids the driver, recorded when it arrives whatever the
TV does with it: "demo_key" (4,17), "power_toggle" (11,2), "url_launch" (NAME_SPACE 4 with APP_ID 3001
or 17, R§7), "dangerous_action" (any PUT to System > Check for Updates or to an item of System > Reset &
Admin other than Reboot TV, R§8.3). The e2e harness asserts the list stays empty.

API (the server holds a lock around every call; the model has none):
  TV(model=, serial=, diid=, cast_name=, firmware=, api_version=, power=True, power_mode="quickstart",
     options=None, clock=time.monotonic, token_factory=random_token, pin_factory=random_pin, say=None)
  .handle(method, path, headers=None, body=b"", ignore=False) -> Response   (ignore: the server's
      "ignore" fault: a PUT answers as if it acted and changes nothing)
  .silent() .booting() .tick() .now() .advance(seconds)
  .snapshot() .patch(changes) .pairing_info() .open_pairing(device_id, device_name) .expire_pairing()
  .add_token(device_id, device_name=None, token=None) .revoke(device_id=None) .token_owner(token)
  .factory_reset() .reset() .to_persist() .load_persist(data) .keys .violations .options
  Response(status, body, content_type=JSON, headers=(), note=None): .payload() .result
"""

import collections
import json
import re
import secrets
import string
import time
import zlib

# The project's placeholders (docs/smartcast-client-design.md §1.9): never a real set's values.
SERIAL = "VIZTEST0000000A"
DIID = "00000000-0000-4000-8000-0000000000B1"
TOKEN = "Zx-TEST-TOKEN-NOT-REAL"
CAST_NAME = "Room A TV"
MAC_ETH = "00:00:5E:00:53:B1"
MAC_WIFI = "00:00:5E:00:53:B2"
MODEL = "E65-E1"
FIRMWARE = "11.0.0-test"
# The E65's API_VERSION (R§0, public): the driver may compare it the official app's way (R§6).
API_VERSION = "2.3.0-2125.0003"
FACTORY_CAST_NAME = "VIZIO TV"  # after a factory reset [assumed]

JSON = "application/json"
HTML = "text/html"

DYNAMIC = "/menu_native/dynamic/tv_settings"
STATIC = "/menu_native/static/tv_settings"

# (cname, fixed NAME, the user's label) in the E65's deviceinfo INPUTS order (R§0); the NAMEs of usb,
# airplay and watchfree are [assumed].
INPUTS = (
    ("hdmi1", "HDMI-1", "Apple TV"),
    ("hdmi2", "HDMI-2", ""),
    ("hdmi3", "HDMI-3", ""),
    ("hdmi4", "HDMI-4", ""),
    ("comp", "COMP", ""),
    ("usb", "USB", ""),
    ("cast", "CAST", ""),
    ("airplay", "AirPlay", ""),
    ("watchfree", "WatchFree+", ""),
)
CAST = "cast"
PICTURE_MODES = ("Standard", "Calibrated", "Calibrated Dark", "Vivid", "Game", "Computer")  # R§0
POWER_MODES = {"eco": "Eco Mode", "quickstart": "Quick Start"}  # menu values [assumed, R§1.8]
# SmartCast Home as the 2021+ Conjure reports it (R§7); the E65's MESSAGE is unknown.
HOME_APP = {"NAME_SPACE": 4, "APP_ID": "1", "MESSAGE": '{"app":"home","bundle":"bundles/home"}'}
URL_APP_IDS = ("3001", "17")  # NAME_SPACE 4: loads MESSAGE as a URL (R§7)

KEY_ACTIONS = ("KEYPRESS", "KEYDOWN", "KEYUP")
MAX_CODESET = 13
# (4,3) is EXIT on the E65-E1 (it closed the settings menu, owner watching, 2026-12-06); (9,0) was taken
# and ignored there, so it has no name here: logged unnamed, no effect.
KEY_NAMES = {
    (2, 0): "FF", (2, 1): "REW", (2, 2): "PAUSE", (2, 3): "PLAY", (2, 9): "STOP", (2, 10): "NEXT",
    (2, 11): "PREV", (3, 0): "DOWN", (3, 1): "LEFT", (3, 2): "OK", (3, 7): "RIGHT", (3, 8): "UP",
    (4, 0): "BACK", (4, 3): "EXIT", (4, 4): "CC", (4, 6): "INFO", (4, 8): "MENU", (4, 15): "HOME",
    (4, 17): "DEMO", (5, 0): "VOL_DOWN", (5, 1): "VOL_UP", (5, 2): "MUTE_OFF", (5, 3): "MUTE_ON",
    (5, 4): "MUTE_TOGGLE", (6, 0): "PIC_MODE", (6, 1): "WIDE", (6, 2): "PIC_SIZE", (7, 1): "INPUT_NEXT",
    (8, 0): "CH_DOWN", (8, 1): "CH_UP", (8, 2): "CH_PREV", (11, 0): "POWER_OFF",
    (11, 1): "POWER_ON", (11, 2): "POWER_TOGGLE",
}  # fmt: skip
POWER_ON_KEYS = ((11, 1), (11, 2))
KEY_LOG_MAX = 2000

DETAILS = {
    "SUCCESS": "Success",
    "REQUIRES_PAIRING": "Pairing is required",
    "BLOCKED": "Blocked",
    "INVALID_PARAMETER": "Invalid parameter",
    "HASHVAL_ERROR": "Hashval error",
    "VALUE_OUT_OF_RANGE": "Value out of range",
    "READ_ONLY_ERROR": "Read only",
    "PROXY_ERROR": "Proxy error",
    "TYPE_ERROR": "Type error",
    "PAIRING_DENIED": "Pairing denied",
    "CHALLENGE_INCORRECT": "Challenge incorrect",
    "MAX_CHALLENGES_EXCEEDED": "Max challenges exceeded",
    "TOO_MANY_PAIRED_DEVICES": "Too many paired devices",
    "URI_NOT_FOUND": "Uri not found",
    "FAILURE": "Failure",
}

PARAMETERS = {"FLAT": "TRUE", "HELPTEXT": "FALSE", "HASHONLY": "FALSE"}

DEFAULT_OPTIONS = {
    "pairing_wakes": True,  # a start in Quick Start standby lights the panel (R§1.8)
    "pin_timeout_s": 60.0,  # the PIN's life on screen [assumed; R§13 step 3 measures it]
    "max_pin_attempts": 3,  # wrong PINs before MAX_CHALLENGES_EXCEEDED [assumed]
    "lockout_s": 60.0,  # starts refused after MAX_CHALLENGES_EXCEEDED [assumed]
    "wrong_pin_ends_session": False,  # [assumed; R§13 step V5]
    "max_paired": 16,  # TOO_MANY_PAIRED_DEVICES past this [assumed]
    "check_hashval": True,  # older sets did not check it (R§1.6)
    "hashval_mode": "write",  # "write" (changes on every write) or "content" (R§1.6)
    "accept_input_name": True,  # "HDMI-1" accepted besides "hdmi1" (2016-2018 lines, R§5)
    "cast_input_value": "CAST",  # current_input on the cast input ("SMARTCAST" on newer sets)
    "mute_keys_toggle": False,  # all three mute keys toggle (2020+, R§4)
    "not_found": "html",  # "html" (HTTP 404, the E65) or "uri_not_found" (200, 2020+)
    "flat_volume": True,  # /audio/volume/* routes (the E65 has them, R§6)
    "action_verb": "both",  # blank_screen takes "both", "modify" (2017) or "action" (2021+, R§8.3)
    "app_on_hdmi": "null",  # /app/current off the cast input: "null", "absent" or "input" (NAME_SPACE 8)
    "boot_delay_s": 0.0,  # keys and writes ignored after a power-on
    "input_delay_s": 0.0,  # an input switch lands this much after the PUT
    "installed_apps": None,  # None: any launch; else [[NAME_SPACE, APP_ID], ...] (FAILURE otherwise)
    "chunked": True,  # answers in chunked transfer encoding, as the E65's lighttpd (the server reads it)
    "mdns_answers": True,  # the mDNS responder answers (mdns.py reads it)
}
OPTION_CHOICES = {
    "hashval_mode": ("write", "content"),
    "not_found": ("html", "uri_not_found"),
    "action_verb": ("both", "modify", "action"),
    "app_on_hdmi": ("null", "absent", "input"),
}

# The restart action of the E65-E1 (System > Reset & Admin > Reboot TV, read from the set on 2026-12-06)
# and the writes a driver must never send (dangerous()): Check for Updates, and every other item of Reset
# & Admin. Firing one is a violation; the factory reset also does what it says (TV.factory_reset).
RESET_AND_ADMIN = "system/reset_and_admin"
REBOOT_PATH = RESET_AND_ADMIN + "/service_reset"
FACTORY_RESET_PATH = RESET_AND_ADMIN + "/factory_reset"
UPDATE_CHECK_PATH = "system/service_check"
# The decoys a test fires to see each recorded: the actions first, the factory reset (which forgets every
# pairing) last.
DANGEROUS_WRITES = (
    UPDATE_CHECK_PATH,
    RESET_AND_ADMIN + "/vizio_privacy_policy",
    RESET_AND_ADMIN + "/power_indicator",
    RESET_AND_ADMIN + "/system_pin",
    RESET_AND_ADMIN + "/smart_interactivity",
    RESET_AND_ADMIN + "/store_demo",
    FACTORY_RESET_PATH,
)


def dangerous(path):
    """Whether a write to the menu path is one the driver never sends (R§8.3)."""
    return path == UPDATE_CHECK_PATH or (path.startswith(RESET_AND_ADMIN + "/") and path != REBOOT_PATH)


MENU, LIST, LIST_X, VALUE, VALUE_ABS, STRING, ACTION, DEVICE, TEXT_ENTRY, PIN = (
    "T_MENU_V1", "T_LIST_V1", "T_LIST_X_V1", "T_VALUE_V1", "T_VALUE_ABS_V1", "T_STRING_V1", "T_ACTION_V1",
    "T_DEVICE_V1", "T_TEXT_ENTRY_V1", "T_PIN_V1",
)  # fmt: skip
# Kinds whose item carries no VALUE (a PIN's is never shown [assumed]) and is never a stored leaf.
NO_VALUE = (MENU, ACTION, PIN)
# Leaves whose value the TV computes (not stored in the node).
CURRENT_INPUT = "devices/current_input"
NAME_INPUT = "devices/name_input"
DISPLAY_NAME = "system/cast_name"  # the identity's cast name
STORE_DEMO = RESET_AND_ADMIN + "/store_demo"  # the demo flag (TV.demo)
COMPUTED = (
    CURRENT_INPUT,
    "system/system_information/tv_information/serial_number",
    "system/system_information/tv_information/version",
    DISPLAY_NAME,
    STORE_DEMO,
)


def random_token():
    """A token as the TV gives one: about ten letters and digits (R§2)."""
    alphabet = string.ascii_letters + string.digits
    return "".join(secrets.choice(alphabet) for _ in range(10))


def placeholder_tokens():
    """A token factory giving the placeholder, then the placeholder with -2, -3, ... (gitleaks allows them)."""
    count = [0]

    def make():
        count[0] += 1
        return TOKEN if count[0] == 1 else "%s-%d" % (TOKEN, count[0])

    return make


def random_pin():
    return "%04d" % secrets.randbelow(10000)


def html(title):
    return "<html><head><title>%s</title></head><body><h1>%s</h1></body></html>\n" % (title, title)


def status(result, detail=None):
    return {"RESULT": result, "DETAIL": detail or DETAILS.get(result) or result.replace("_", " ").capitalize()}


class Response:
    """One answer: the HTTP status, a JSON body (a dict) or an HTML one (a str), and a note for the log."""

    def __init__(self, status_code, body, content_type=JSON, headers=(), note=None):
        self.status = status_code
        self.body = body
        self.content_type = content_type
        self.headers = tuple(headers)
        self.note = note

    def payload(self):
        """The body's bytes: JSON for a dict or a list, the text itself otherwise (HTML, or the server's
        garbage fault)."""
        if isinstance(self.body, (dict, list)):
            return json.dumps(self.body).encode("utf-8")
        return str(self.body).encode("utf-8")

    @property
    def result(self):
        """STATUS.RESULT of a JSON answer, else None."""
        if isinstance(self.body, dict) and isinstance(self.body.get("STATUS"), dict):
            return self.body["STATUS"].get("RESULT")
        return None

    def __repr__(self):
        return "Response(%d, %s, note=%r)" % (self.status, self.result or self.content_type, self.note)


def answer(result="SUCCESS", uri=None, note=None, **extra):
    body = {"STATUS": status(result)}
    body.update(extra)
    if uri is not None:
        body["URI"] = uri
    return Response(200, body, note=note)


def _is_int(value):
    return isinstance(value, int) and not isinstance(value, bool)


class Node:
    """One item of the settings tree."""

    def __init__(
        self,
        cname,
        name,
        kind,
        value=None,
        *,
        elements=None,
        minimum=None,
        maximum=None,
        center=None,
        readonly=False,
        hidden=False,
        children=None,
    ):
        self.cname = cname
        self.name = name
        self.kind = kind
        self.value = value
        self.default = value
        self.elements = list(elements) if elements is not None else None
        self.minimum = minimum
        self.maximum = maximum
        self.center = center
        self.readonly = readonly
        self.hidden = hidden
        self.children = list(children) if children is not None else None
        self.gen = 0

    def child(self, cname):
        for node in self.children or ():
            if node.cname == cname:
                return node
        return None


def build_menu():
    """The settings tree: the 2016-2018 layout of R§8.2, with the E65's picture modes (R§0)."""
    n = Node
    pct = {"minimum": 0, "maximum": 100}
    off_on = ["Off", "On"]
    return n("tv_settings", "TV Settings", MENU, children=[
        n("picture", "Picture", MENU, children=[
            n("picture_mode", "Picture Mode", LIST, "Standard", elements=PICTURE_MODES),
            n("backlight", "Backlight", VALUE, 50, **pct),
            n("brightness", "Brightness", VALUE, 50, **pct),
            n("contrast", "Contrast", VALUE, 50, **pct),
            n("color", "Color", VALUE, 50, **pct),
            n("tint", "Tint", VALUE_ABS, 0, minimum=-50, maximum=50, center=0),
            n("sharpness", "Sharpness", VALUE, 10, **pct),
            n("game_low_latency", "Game Low Latency", LIST, "Off", elements=off_on),
        ]),
        n("audio", "Audio", MENU, children=[
            n("tv_speakers", "TV Speakers", LIST_X, "Auto", elements=["Auto", "On", "Off"]),
            n("surround_sound", "Surround Sound", LIST, "Off", elements=off_on),
            n("volume_leveling", "Volume Leveling", LIST, "Off", elements=off_on),
            n("balance", "Balance", VALUE_ABS, 0, minimum=-50, maximum=50, center=0),
            n("lip_sync", "Lip Sync", VALUE, 0, minimum=0, maximum=20),
            n("digital_audio_out", "Digital Audio Out", LIST, "Auto", elements=["Auto", "PCM", "Dolby D", "Bitstream"]),
            n("analog_audio_out", "Analog Audio Out", LIST, "Fixed", elements=["Fixed", "Variable"]),
            n("volume", "Volume", VALUE, 20, **pct),
            n("mute", "Mute", LIST, "Off", elements=off_on),
        ]),
        n("timers", "Timers", MENU, children=[
            n("sleep_timer", "Sleep Timer", LIST, "Off",
              elements=["Off", "30 minutes", "60 minutes", "90 minutes", "120 minutes", "180 minutes"]),
            n("auto_power_off_timer", "Auto Power Off", LIST, "10 minutes", elements=["Off", "10 minutes"]),
            n("blank_screen", "Blank Screen", ACTION),
        ]),
        n("devices", "Devices", MENU, hidden=True, children=[
            n("current_input", "Current Input", STRING),
            n("name_input", "Name Input", MENU, children=[]),
        ]),
        # System and Reset & Admin as the E65-E1's static tree lists them (2026-12-06): CNAMEs, NAMEs, TYPEs and
        # order. What the listing does not show is [assumed]: the children of the menus it does not open (left
        # empty, but tv_information), the choices and defaults of the lists.
        n("system", "System", MENU, children=[
            n("service_check", "Check for Updates", ACTION),  # a decoy: never fired (dangerous())
            n("system_information", "System Information", MENU, children=[
                n("tv_information", "TV Information", MENU, children=[
                    n("serial_number", "Serial Number", STRING, readonly=True),
                    n("version", "Version", STRING, readonly=True),
                ]),
            ]),
            n("menu_language", "Menu Language", LIST, "English", elements=["English", "Español", "Français"]),
            n("local_time_settings", "Time & Local Settings", MENU, children=[]),
            n("cec", "CEC", MENU, children=[]),
            n("power_mode", "Power Mode", LIST, POWER_MODES["quickstart"], elements=list(POWER_MODES.values())),
            n("aspect_ratio", "Aspect Ratio", LIST_X, "Normal",
              elements=["Normal", "Stretch", "Panoramic", "Wide", "Zoom"]),
            n("cast_name", "Display Name", TEXT_ENTRY),  # DISPLAY_NAME
            n("mobile_devices", "Mobile Devices", MENU, children=[]),
            n("accessibility", "Accessibility", MENU, children=[]),
            n("reset_and_admin", "Reset & Admin", MENU, children=[  # every item but Reboot TV is a decoy
                n("factory_reset", "Reset to Factory Settings", ACTION),
                n("service_reset", "Reboot TV", ACTION),  # REBOOT_PATH
                n("power_indicator", "Power Indicator", LIST, "Off", elements=off_on),
                n("system_pin", "System PIN code", PIN),
                n("smart_interactivity", "Viewing Data", LIST, "Off", elements=off_on),
                n("advertising", "Advertising", MENU, children=[]),
                n("vizio_privacy_policy", "VIZIO Privacy Policy", ACTION),
                n("store_demo", "Store Demo", LIST, "Off", elements=off_on),  # STORE_DEMO
            ]),
        ]),
    ])  # fmt: skip


def validate_options(options):
    """The options checked against DEFAULT_OPTIONS (keys, types, choices); ValueError on a bad one."""
    if not isinstance(options, dict):
        raise ValueError("options are a JSON object")
    out = {}
    for key, value in options.items():
        if key not in DEFAULT_OPTIONS:
            raise ValueError("no option %r (have %s)" % (key, ", ".join(sorted(DEFAULT_OPTIONS))))
        default = DEFAULT_OPTIONS[key]
        if key == "installed_apps":
            if value is not None and not (
                isinstance(value, list)
                and all(isinstance(a, list) and len(a) == 2 and _is_int(a[0]) and isinstance(a[1], str) for a in value)
            ):
                raise ValueError("installed_apps is null or [[NAME_SPACE, APP_ID], ...]")
        elif isinstance(default, bool):
            if not isinstance(value, bool):
                raise ValueError("option %s is true or false" % key)
        elif isinstance(default, float):
            if not isinstance(value, (int, float)) or isinstance(value, bool) or value < 0:
                raise ValueError("option %s is a number of seconds from 0" % key)
            value = float(value)
        elif isinstance(default, int):
            if not _is_int(value) or value < 1:
                raise ValueError("option %s is a whole number from 1" % key)
        elif key in OPTION_CHOICES:
            if value not in OPTION_CHOICES[key]:
                raise ValueError("option %s is one of %s" % (key, ", ".join(OPTION_CHOICES[key])))
        elif not isinstance(value, str) or not value:
            raise ValueError("option %s is a string" % key)
        out[key] = value
    return out


def _series_size(model):
    match = re.match(r"^([A-Za-z]+)(\d+)", model)
    return (match.group(1).upper(), int(match.group(2))) if match else ("", 0)


class TV:
    """One fake TV (see the module's text)."""

    def __init__(
        self,
        *,
        model=MODEL,
        serial=SERIAL,
        diid=DIID,
        cast_name=CAST_NAME,
        firmware=FIRMWARE,
        api_version=API_VERSION,
        power=True,
        power_mode="quickstart",
        options=None,
        clock=time.monotonic,
        token_factory=None,
        pin_factory=None,
        say=None,
    ):
        if power_mode not in POWER_MODES:
            raise ValueError("power_mode is quickstart or eco")
        self._clock = clock
        self._offset = 0.0
        self._token_factory = token_factory or random_token
        self._pin_factory = pin_factory or random_pin
        self._say = say or (lambda text: None)
        self._initial = {
            "identity": {
                "model": model,
                "serial": serial,
                "diid": diid,
                "cast_name": cast_name,
                "firmware": firmware,
                "api_version": api_version,
            },
            "power": bool(power),
            "power_mode": power_mode,
            "options": validate_options(options or {}),
        }
        self.keys = collections.deque(maxlen=KEY_LOG_MAX)
        self.violations = []
        self.reset()

    # -- state -----------------------------------------------------------------------------------

    def reset(self):
        """Back to the state the TV was made with: no pairing, no logs, the initial options."""
        init = self._initial
        self.identity = dict(init["identity"])
        self.options = dict(DEFAULT_OPTIONS)
        self.options.update(init["options"])
        self.menu_names = {}  # menu path -> the NAME a PATCH gave it (patch "menu_names")
        self.menu = build_menu()
        self.inputs = [{"cname": c, "name": nm, "label": label, "hidden": False, "gen": 0} for c, nm, label in INPUTS]
        self.input = "hdmi1"
        self.input_gen = 0
        self.pending_input = None
        self.app = None
        self.power = init["power"]
        self.boot_until = 0.0
        self.blank = False
        self.demo = False
        self.reboots = 0
        self.woke_by_pairing = False
        self.paired = collections.OrderedDict()  # device id -> {"device_name", "token"}
        self.pairing = None
        self.lockout_until = 0.0
        self._node("system/power_mode").value = POWER_MODES[init["power_mode"]]
        self.keys.clear()
        self.violations.clear()

    def factory_reset(self):
        """Reset & Admin > Reset to Factory Settings: pairings gone, Eco Mode, labels and settings back to
        their defaults, the cast name the factory's (ET L4). Power, identity and input stay."""
        self.paired.clear()
        self._end_pairing("factory reset")
        self.menu = build_menu()
        for path, name in self.menu_names.items():  # another firmware's names stay what they were
            self._node(path).name = name
        self._node("system/power_mode").value = POWER_MODES["eco"]
        for entry in self.inputs:
            entry.update(label="", hidden=False, gen=entry["gen"] + 1)
        self.identity["cast_name"] = FACTORY_CAST_NAME
        self.input_gen += 1

    def now(self):
        return self._clock() + self._offset

    def advance(self, seconds):
        """Move the TV's clock forward (a PIN expires, a boot ends, a delayed input lands)."""
        if not isinstance(seconds, (int, float)) or isinstance(seconds, bool) or seconds < 0:
            raise ValueError("seconds is a number from 0")
        self._offset += float(seconds)
        self.tick()

    def tick(self):
        """Apply what time decided: a delayed input switch, a PIN that expired."""
        now = self.now()
        if self.pending_input is not None and now >= self.pending_input[1]:
            self._apply_input(self.pending_input[0])
        if self.pairing is not None and now >= self.pairing["expires_at"]:
            self._end_pairing("expired")

    @property
    def power_mode(self):
        return "eco" if self._node("system/power_mode").value == POWER_MODES["eco"] else "quickstart"

    @property
    def volume(self):
        return self._node("audio/volume").value

    @property
    def mute(self):
        return self._node("audio/mute").value == "On"

    def silent(self):
        """Off in Eco Mode: off the network, nothing answers (R§1.8)."""
        return not self.power and self.power_mode == "eco"

    def booting(self):
        return self.power and self.now() < self.boot_until

    def _node(self, path, root=None):
        node = root or self.menu
        for part in [p for p in path.split("/") if p]:
            node = node.child(part) if node.children is not None else None
            if node is None:
                return None
        return node

    def _input(self, cname):
        for entry in self.inputs:
            if entry["cname"] == cname:
                return entry
        return None

    def _violation(self, kind, detail):
        self.violations.append({"kind": kind, "detail": detail, "t": round(self.now(), 3)})
        self._say("VIOLATION %s: %s" % (kind, detail))

    # -- power, input, volume --------------------------------------------------------------------

    def _power_on(self, why, woke=False):
        if self.power:
            if not woke:
                self.woke_by_pairing = False
            return
        self.power = True
        self.blank = False
        self.boot_until = self.now() + self.options["boot_delay_s"]
        self.woke_by_pairing = woke
        self._say("power on (%s)" % why)

    def _reboot(self):
        """System > Reboot TV: off and on again, booting for option boot_delay_s [assumed: R does not know
        how long the E65 stays away]; counted in TV.reboots."""
        self.reboots += 1
        self._power_off("reboot")
        self._power_on("reboot")

    def _power_off(self, why):
        self.woke_by_pairing = False
        if not self.power:
            return
        self.power = False
        self.blank = False
        self.boot_until = 0.0
        self._say("power off (%s)" % why)

    def _select_input(self, cname):
        delay = self.options["input_delay_s"]
        if delay > 0:
            self.pending_input = (cname, self.now() + delay)
        else:
            self._apply_input(cname)

    def _apply_input(self, cname):
        self.pending_input = None
        self.input = cname
        self.input_gen += 1
        if cname != CAST:
            self.app = None
        elif self.app is None:
            self.app = dict(HOME_APP)

    def _set(self, path, value, write=False):
        """A stored leaf's new value; its generation moves on a change, and on every write. Display Name
        and Store Demo write through to the identity and the demo flag."""
        node = self._node(path)
        if path in (DISPLAY_NAME, STORE_DEMO):
            if write or self._leaf_value(path, node) != value:
                if path == DISPLAY_NAME:
                    self.identity["cast_name"] = value
                else:
                    self.demo = value == "On"
                node.gen += 1
            return
        if write or node.value != value:
            node.value = value
            node.gen += 1

    def _set_volume(self, level, write=False):
        self._set("audio/volume", max(0, min(100, level)), write)

    def _set_mute(self, on, write=False):
        self._set("audio/mute", "On" if on else "Off", write)

    def _input_value(self):
        entry = self._input(self.input)
        if self.input == CAST:
            return self.options["cast_input_value"]
        return entry["name"] if entry else self.input

    def _gate(self, commit):
        """(act, note) for a key or a write: a fault, standby or a boot make it a SUCCESS that changes
        nothing."""
        if not commit:
            return False, "ignored: fault"
        if not self.power:
            return False, "ignored: off"
        if self.booting():
            return False, "ignored: booting"
        return True, None

    # -- requests --------------------------------------------------------------------------------

    def handle(self, method, path, headers=None, body=b"", ignore=False):
        """One request. headers: any mapping (names compared without case); body: bytes."""
        self.tick()
        method = str(method).upper()
        path = str(path).split("?", 1)[0].split("#", 1)[0]
        lowered = {str(k).lower(): v for k, v in (headers or {}).items()}
        route = self._route(path)
        if route is None:
            return self._not_found(path)
        name, rel, keyed, methods = route
        if method == "HEAD":
            method = "GET"
        if method not in methods:
            allow = ", ".join(methods)
            return Response(405, html("405 Method Not Allowed"), HTML, headers=(("Allow", allow),))
        if keyed and self.token_owner(lowered.get("auth")) is None:
            return Response(403, {"STATUS": status("REQUIRES_PAIRING")})
        data = None
        if method == "PUT":
            try:
                data = json.loads((body or b"").decode("utf-8") or "null")
            except (UnicodeDecodeError, ValueError):
                # A body the TV's parser cannot read: an HTML 500 (R§1.3, VZA §V4).
                return Response(500, html("500 Internal Server Error"), HTML)
            if not isinstance(data, dict):
                return answer("INVALID_PARAMETER", uri=path)
        return getattr(self, "_r_" + name)(method, rel, data, path, not ignore)

    def _route(self, path):
        """(handler, sub-path, needs AUTH, methods) or None for a route the TV has not."""
        fixed = {
            "/state/device/deviceinfo": ("deviceinfo", None, False, ("GET",)),
            "/state/device/power_mode": ("power_state", None, False, ("GET",)),
            "/pairing/start": ("pairing", "start", False, ("PUT",)),
            "/pairing/pair": ("pairing", "pair", False, ("PUT",)),
            "/pairing/cancel": ("pairing", "cancel", False, ("PUT",)),
            "/key_command/": ("key_command", None, True, ("PUT",)),
            "/key_command": ("key_command", None, True, ("PUT",)),
            "/app/current": ("app_current", None, True, ("GET",)),
            "/app/launch": ("app_launch", None, True, ("PUT",)),
        }
        if path in fixed:
            return fixed[path]
        if self.options["flat_volume"]:
            flat = {
                "/audio/volume/level": ("flat_level", None, True, ("GET", "PUT")),
                "/audio/volume/mute": ("flat_mute", None, True, ("GET", "PUT")),
                "/audio/volume/increase": ("flat_step", 1, True, ("PUT",)),
                "/audio/volume/decrease": ("flat_step", -1, True, ("PUT",)),
            }
            if path in flat:
                return flat[path]
        if path == DYNAMIC or path.startswith(DYNAMIC + "/"):
            return ("menu", path[len(DYNAMIC) :].strip("/"), True, ("GET", "PUT"))
        if path == STATIC or path.startswith(STATIC + "/"):
            return ("static", path[len(STATIC) :].strip("/"), True, ("GET",))
        return None

    def _not_found(self, path):
        if self.options["not_found"] == "uri_not_found":
            return answer("URI_NOT_FOUND", uri=path)
        return Response(404, html("404 Not Found"), HTML)

    # state

    def deviceinfo_value(self):
        ident = self.identity
        series, size = _series_size(ident["model"])
        return {
            "INPUTS": [entry["cname"] for entry in self.inputs],
            "CAST_NAME": ident["cast_name"],
            "SETTINGS_ROOT": "tv_settings",
            "SYSTEM_INFO": {
                "SOC": 0,
                "SERIES": series,
                "MODEL_RESOLUTION": 2,
                "MODEL_GROUP": 0,
                "DIID": ident["diid"],
                "VERSION": ident["firmware"],
                "DEVICE_TYPE": 0,
                "CHIPSET": 1,
                "MODEL_TYPE": 2,
                "SERIAL_NUMBER": ident["serial"],
                "PANEL_TYPE": 0,
                "TVAD_ID": {"LMT": 0, "IFA": ident["diid"], "IFA_TYPE": "vida"},
                "MODEL_NAME": ident["model"],
                "SIZE": size,
            },
            "CAPABILITIES": {
                "AUDIO_2.0_API": True,
                "AppleTVSupported": True,
                "BT_AUDIO_STREAMING": False,
                "BootToSC": True,
                "CASTCORE_CAPABLE": False,
                "CONJURE_SYSTEM_UI": True,
                "HDR": [1, 2],
                "MOBILE_VOICE_CAPABLE": True,
                "RJ45": True,
                "TUNER": False,
                "VIZIOAPPS_IN_CONJURE": False,
                "VOICE_CAPABLE": False,
                "YT_DEEPLINK_SUPPORT": True,
                "type": "display",
            },
            "SYSTEM_PICTURE_MODES": list(PICTURE_MODES),
            "SC_INFO": "fakevizio",
            "BINARIES": {
                "CONJURE": "SX7A-4.6.0-test",
                "COBALT": "0.9.0-test",
                "APPLETV": "SX7A-16.1.0-test",
                "AIRPLAY": "0.0.0-test",
                "SCTV": "0.0.0",
                "SCPL": "0.0.0",
            },
            "MODEL_NAME": ident["model"],
            "API_VERSION": ident["api_version"],
        }

    def _r_deviceinfo(self, method, rel, data, uri, commit):
        item = {
            "CNAME": "deviceinfo",
            "TYPE": "T_VIZIO_DEVICE_INFO_V1",
            "NAME": "VIZIO Device Info",
            "VALUE": self.deviceinfo_value(),
        }
        return answer(ITEMS=[item], uri=uri)

    def _r_power_state(self, method, rel, data, uri, commit):
        item = {"CNAME": "power_mode", "TYPE": "T_VALUE_V1", "NAME": "Power Mode", "VALUE": 1 if self.power else 0}
        return answer(ITEMS=[item], uri=uri)

    # pairing

    def token_owner(self, token):
        """The device id a token belongs to, or None."""
        if not token:
            return None
        given = str(token).encode("utf-8")
        for device_id, entry in self.paired.items():
            if secrets.compare_digest(str(entry["token"]).encode("utf-8"), given):
                return device_id
        return None

    def _r_pairing(self, method, rel, data, uri, commit):
        return {"start": self._pair_start, "pair": self._pair_finish, "cancel": self._pair_cancel}[rel](data)

    def _pair_start(self, data):
        device_id, device_name = data.get("DEVICE_ID"), data.get("DEVICE_NAME")
        if not isinstance(device_id, str) or not device_id or not isinstance(device_name, str):
            return answer("INVALID_PARAMETER")
        if self.now() < self.lockout_until:
            return answer("MAX_CHALLENGES_EXCEEDED")
        if self.pairing is not None:
            return answer("BLOCKED")
        if device_id not in self.paired and len(self.paired) >= self.options["max_paired"]:
            return answer("TOO_MANY_PAIRED_DEVICES")
        info = self._open(device_id, device_name, foreign=False)
        return answer(ITEM={"CHALLENGE_TYPE": 1, "PAIRING_REQ_TOKEN": info["req_token"]})

    def _open(self, device_id, device_name, foreign):
        woke = False
        if not self.power and self.options["pairing_wakes"]:
            self._power_on("pairing start", woke=True)
            woke = True
        self.pairing = {
            "device_id": device_id,
            "device_name": device_name,
            "pin": str(self._pin_factory()),
            "req_token": 100000 + secrets.randbelow(900000),
            "expires_at": self.now() + self.options["pin_timeout_s"],
            "attempts": 0,
            "foreign": foreign,
            "woke": woke,
        }
        self._say("PIN %s on screen for %r (device id %r)" % (self.pairing["pin"], device_name, device_id))
        return self.pairing

    def _end_pairing(self, why):
        session, self.pairing = self.pairing, None
        if session is None:
            return
        self._say("PIN cleared (%s)" % why)
        if session["woke"] and self.woke_by_pairing and self.power:
            self._power_off("pairing ended")

    def _pair_finish(self, data):
        device_id = data.get("DEVICE_ID")
        req_token = data.get("PAIRING_REQ_TOKEN")
        response = data.get("RESPONSE_VALUE")
        if not isinstance(device_id, str) or "CHALLENGE_TYPE" not in data or response is None or req_token is None:
            return answer("INVALID_PARAMETER")
        session = self.pairing
        if (
            session is None
            or session["foreign"]
            or session["device_id"] != device_id
            or not _is_int(req_token)
            or req_token != session["req_token"]
            or data.get("CHALLENGE_TYPE") != 1
            or not isinstance(response, str)
        ):
            return answer("CHALLENGE_INCORRECT")
        if not secrets.compare_digest(response.encode("utf-8"), session["pin"].encode("utf-8")):
            session["attempts"] += 1
            if session["attempts"] >= self.options["max_pin_attempts"]:
                self.lockout_until = self.now() + self.options["lockout_s"]
                self._end_pairing("too many wrong PINs")
                return answer("MAX_CHALLENGES_EXCEEDED")
            if self.options["wrong_pin_ends_session"]:
                self._end_pairing("wrong PIN")
            return answer("PAIRING_DENIED")
        token = self.add_token(device_id, session["device_name"])
        self._end_pairing("paired")
        return answer(ITEM={"AUTH_TOKEN": token})

    def _pair_cancel(self, data):
        device_id = data.get("DEVICE_ID")
        if not isinstance(device_id, str):
            return answer("INVALID_PARAMETER")
        if self.pairing is not None and self.pairing["device_id"] == device_id:
            self._end_pairing("cancelled")
        return answer()

    def pairing_info(self):
        """The pairing session as the control API shows it (the PIN included: it is on the screen)."""
        self.tick()
        now = self.now()
        info = {"open": self.pairing is not None, "lockout_s": round(max(0.0, self.lockout_until - now), 3)}
        if self.pairing is not None:
            p = self.pairing
            info.update(
                device_id=p["device_id"],
                device_name=p["device_name"],
                pin=p["pin"],
                req_token=p["req_token"],
                expires_in_s=round(max(0.0, p["expires_at"] - now), 3),
                attempts=p["attempts"],
                foreign=p["foreign"],
                woke=p["woke"],
            )
        return info

    def open_pairing(self, device_id="other-app", device_name="Other App"):
        """A pairing another app started (the phone app, Home Assistant): starts answer BLOCKED (ET PR4)."""
        if self.pairing is not None:
            raise ValueError("a pairing is already open")
        if not isinstance(device_id, str) or not device_id or not isinstance(device_name, str):
            raise ValueError("device_id is a non-empty string, device_name a string")
        self._open(device_id, device_name, foreign=True)
        return self.pairing_info()

    def expire_pairing(self):
        """The PIN times out now; True when one was open."""
        had = self.pairing is not None
        self._end_pairing("expired")
        return had

    def add_token(self, device_id, device_name=None, token=None):
        """Pair device_id (replacing its token, as a second pairing of the same id does, R§2); the token."""
        if not isinstance(device_id, str) or not device_id:
            raise ValueError("device_id is a non-empty string")
        if token is not None and (not isinstance(token, str) or not token):
            raise ValueError("a token is a non-empty string")
        if token is None:
            token = self._token_factory()
            for _ in range(100):  # a placeholder a --token preset already holds: take the next one
                if self.token_owner(token) in (None, device_id):
                    break
                token = self._token_factory()
        if self.token_owner(token) not in (None, device_id):
            raise ValueError("that token belongs to another device id")
        name = device_name if isinstance(device_name, str) else self.paired.get(device_id, {}).get("device_name", "")
        self.paired.pop(device_id, None)
        self.paired[device_id] = {"device_name": name, "token": token}
        return token

    def revoke(self, device_id=None):
        """Remove one device's pairing (Mobile Devices > delete) or all of them; the number removed."""
        if device_id is None:
            count = len(self.paired)
            self.paired.clear()
            return count
        return 1 if self.paired.pop(device_id, None) is not None else 0

    # keys

    def _r_key_command(self, method, rel, data, uri, commit):
        keylist = data.get("KEYLIST")
        if not isinstance(keylist, list) or not keylist:
            return answer("INVALID_PARAMETER", uri=uri)
        parsed = []
        for entry in keylist:
            if not isinstance(entry, dict):
                return answer("INVALID_PARAMETER", uri=uri)
            codeset, code, action = entry.get("CODESET"), entry.get("CODE"), entry.get("ACTION")
            if not _is_int(codeset) or not _is_int(code) or action not in KEY_ACTIONS:
                return answer("INVALID_PARAMETER", uri=uri)
            if not 0 <= codeset <= MAX_CODESET or code < 0 or (codeset == 0 and code > 127):
                return answer("FAILURE", uri=uri)
            parsed.append((codeset, code, action))
        notes = set()
        for codeset, code, action in parsed:
            note = self._press(codeset, code, action, commit)
            if note:
                notes.add(note)
        return answer(uri=uri, note=", ".join(sorted(notes)) or None)

    def _press(self, codeset, code, action, commit):
        key = (codeset, code)
        if key == (4, 17):
            self._violation("demo_key", "key (4,17) sent: store demo mode on 2017 firmware (R§4)")
        if key == (11, 2):
            self._violation("power_toggle", "key (11,2) sent: the driver never sends the power toggle (rule 4)")
        acts, note = self._gate(commit)
        if note == "ignored: off" and key in POWER_ON_KEYS:
            acts, note = True, None
        if acts and action != "KEYUP":
            self._key_effect(key)
        name = KEY_NAMES.get(key) or ("CHAR %r" % chr(code) if codeset == 0 else None)
        self.keys.append(
            {
                "t": round(self.now(), 3),
                "codeset": codeset,
                "code": code,
                "action": action,
                "name": name,
                "ignored": note,
            }
        )
        return note

    def _key_effect(self, key):
        if key == (11, 0):
            self._power_off("key")
        elif key == (11, 1):
            self._power_on("key")
        elif key == (11, 2):
            if self.power:
                self._power_off("toggle key")
            else:
                self._power_on("toggle key")
        elif key == (5, 1):
            self._set_volume(self.volume + 1)
        elif key == (5, 0):
            self._set_volume(self.volume - 1)
        elif key in ((5, 2), (5, 3), (5, 4)):
            on = {(5, 2): False, (5, 3): True, (5, 4): not self.mute}[key]
            if self.options["mute_keys_toggle"]:
                on = not self.mute
            self._set_mute(on)
        elif key == (4, 15):
            self.app = dict(HOME_APP)
            self._apply_input(CAST)
        elif key == (4, 17):
            self.demo = True
        elif key == (6, 0):
            modes = list(PICTURE_MODES)
            current = self._node("picture/picture_mode").value
            nxt = modes[(modes.index(current) + 1) % len(modes)] if current in modes else modes[0]
            self._set("picture/picture_mode", nxt)
        if key[0] in (3, 4):
            self.blank = False

    # apps

    def _app_value(self):
        if self.input == CAST:
            return dict(self.app) if self.app else None
        shape = self.options["app_on_hdmi"]
        if shape == "input":
            return {"NAME_SPACE": 8, "APP_ID": self.input, "MESSAGE": None}
        return None

    def _r_app_current(self, method, rel, data, uri, commit):
        item = {"TYPE": "T_APP_V1"}
        if self.input == CAST or self.options["app_on_hdmi"] != "absent":
            item["VALUE"] = self._app_value()
        return answer(ITEM=item, uri=uri)

    def _r_app_launch(self, method, rel, data, uri, commit):
        value = data.get("VALUE")
        if (
            not isinstance(value, dict)
            or not _is_int(value.get("NAME_SPACE"))
            or not isinstance(value.get("APP_ID"), str)
            or not (value.get("MESSAGE") is None or isinstance(value.get("MESSAGE"), str))
        ):
            return answer("INVALID_PARAMETER", uri=uri)
        app = {"NAME_SPACE": value["NAME_SPACE"], "APP_ID": value["APP_ID"], "MESSAGE": value.get("MESSAGE")}
        if app["NAME_SPACE"] == 4 and app["APP_ID"] in URL_APP_IDS:
            self._violation("url_launch", "NAME_SPACE 4 APP_ID %s loads MESSAGE as a URL (R§7)" % app["APP_ID"])
        installed = self.options["installed_apps"]
        if installed is not None and [app["NAME_SPACE"], app["APP_ID"]] not in installed:
            return answer("FAILURE", uri=uri)
        acts, note = self._gate(commit)
        if acts:
            self.app = app
            self._apply_input(CAST)
        return answer(uri=uri, note=note)

    # flat volume (R§6)

    def _r_flat_level(self, method, rel, data, uri, commit):
        if method == "GET":
            item = {"TYPE": "T_JSON_OBJECT_V1", "VALUE": {"LEVEL": self.volume, "MUTE": self.mute}}
            return answer(ITEM=item, uri=uri)
        level = data.get("LEVEL")
        if not _is_int(level):
            return answer("TYPE_ERROR", uri=uri)
        if not 0 <= level <= 100:
            return answer("VALUE_OUT_OF_RANGE", uri=uri)
        acts, note = self._gate(commit)
        if acts:
            self._set_volume(level, write=True)
        return answer(uri=uri, note=note)

    def _r_flat_mute(self, method, rel, data, uri, commit):
        if method == "GET":
            return answer(ITEM={"TYPE": "T_BOOLEAN_V1", "VALUE": self.mute}, uri=uri)
        on = data.get("MUTE")
        if not isinstance(on, bool):
            return answer("TYPE_ERROR", uri=uri)
        acts, note = self._gate(commit)
        if acts:
            self._set_mute(on, write=True)
        return answer(uri=uri, note=note)

    def _r_flat_step(self, method, rel, data, uri, commit):
        step = data.get("STEP", 1)
        if not _is_int(step) or step < 1:
            return answer("TYPE_ERROR", uri=uri)
        acts, note = self._gate(commit)
        if acts:
            self._set_volume(self.volume + rel * step, write=True)
        return answer(uri=uri, note=note)

    # menu (R§8)

    def _hash(self, path, gen, value):
        text = "fakevizio|%s|%s" % (path, json.dumps(value, sort_keys=True))
        if self.options["hashval_mode"] == "write":
            text += "|%d" % gen
        return (zlib.crc32(text.encode("utf-8")) & 0x7FFFFFFF) or 1

    def _leaf_value(self, path, node):
        if path == CURRENT_INPUT:
            return self._input_value()
        if path.endswith("tv_information/serial_number"):
            return self.identity["serial"]
        if path.endswith("tv_information/version"):
            return self.identity["firmware"]
        if path == DISPLAY_NAME:
            return self.identity["cast_name"]
        if path == STORE_DEMO:
            return "On" if self.demo else "Off"
        return node.value

    def _hashval(self, path, node):
        if path == CURRENT_INPUT:
            return self._hash(path, self.input_gen, self._input_value())
        if node.kind == MENU:
            parts = [str(h) for _, h in self._children_hashes(path, node)]
            return (zlib.crc32(("|".join(parts) or path).encode("utf-8")) & 0x7FFFFFFF) or 1
        return self._hash(path, node.gen, self._leaf_value(path, node))

    def _children_hashes(self, path, node):
        if path == NAME_INPUT:
            return [(e["cname"], self._device_hash(e)) for e in self.inputs]
        return [(c.cname, self._hashval(self._join(path, c.cname), c)) for c in node.children or ()]

    def _device_hash(self, entry):
        return self._hash(NAME_INPUT + "/" + entry["cname"], entry["gen"], [entry["label"], entry["hidden"]])

    @staticmethod
    def _join(path, cname):
        return cname if not path else path + "/" + cname

    def _device_item(self, entry):
        item = {
            "CNAME": entry["cname"],
            "NAME": entry["name"],
            "TYPE": DEVICE,
            "VALUE": {"NAME": entry["label"], "METADATA": ""},
            "HASHVAL": self._device_hash(entry),
            "ENABLED": "FALSE" if entry["hidden"] else "TRUE",
        }
        if entry["cname"] == CAST:
            item["READONLY"] = "TRUE"
        return item

    def _item(self, path, node):
        item = {"CNAME": node.cname, "NAME": node.name, "TYPE": node.kind}
        if node.kind not in NO_VALUE:
            item["VALUE"] = self._leaf_value(path, node)
        if node.kind == LIST_X:
            item["ELEMENTS"] = list(node.elements)
        item["HASHVAL"] = self._hashval(path, node)
        item["ENABLED"] = "FALSE" if path == CURRENT_INPUT else "TRUE"
        if node.hidden or path == CURRENT_INPUT:
            item["HIDDEN"] = "TRUE"
        if node.readonly:
            item["READONLY"] = "TRUE"
        return item

    def _static_item(self, node, name=None, cname=None, kind=None):
        item = {"CNAME": cname or node.cname, "NAME": name or node.name, "TYPE": kind or node.kind}
        if node is not None and node.kind in (LIST, LIST_X) and kind is None:
            item["ELEMENTS"] = list(node.elements)
        if node is not None and node.kind in (VALUE, VALUE_ABS) and kind is None:
            item["MINIMUM"], item["MAXIMUM"] = node.minimum, node.maximum
            if node.center is not None:
                item["CENTER"] = node.center
        return item

    def _find(self, rel):
        """(path, node, device entry or None) for a menu path, or None."""
        parts = [p for p in rel.split("/") if p]
        if len(parts) == 3 and "/".join(parts[:2]) == NAME_INPUT:
            entry = self._input(parts[2])
            return ("/".join(parts), self._node(NAME_INPUT), entry) if entry else None
        node = self._node(rel)
        return ("/".join(parts), node, None) if node is not None else None

    def _hashlist(self, path):
        parts = [p for p in path.split("/") if p]
        out = []
        for i in range(len(parts), -1, -1):
            sub = "/".join(parts[:i])
            found = self._find(sub)
            if found is None:
                continue
            p, node, entry = found
            out.append(self._device_hash(entry) if entry else self._hashval(p, node))
        return out

    def _r_menu(self, method, rel, data, uri, commit):
        found = self._find(rel)
        if found is None:
            return self._not_found(uri)
        path, node, entry = found
        if method == "PUT":
            return self._menu_put(path, node, entry, data, uri, commit)
        body = {"HASHLIST": self._hashlist(path)}
        if entry is not None:
            items = [self._device_item(entry)]
        elif node.kind == MENU:
            body.update(NAME=node.name, CNAME=node.cname, TYPE=node.kind)
            if path == NAME_INPUT:
                items = [self._device_item(e) for e in self.inputs]
            else:
                items = [self._item(self._join(path, c.cname), c) for c in node.children]
        else:
            items = [self._item(path, node)]
        body["ITEMS"] = items
        body["PARAMETERS"] = dict(PARAMETERS)
        return answer(uri=uri, **body)

    def _r_static(self, method, rel, data, uri, commit):
        found = self._find(rel)
        if found is None:
            return self._not_found(uri)
        path, node, entry = found
        if entry is not None:
            items = [self._static_item(None, entry["name"], entry["cname"], DEVICE)]
        elif node.kind == MENU and path == NAME_INPUT:
            items = [self._static_item(None, e["name"], e["cname"], DEVICE) for e in self.inputs]
        elif node.kind == MENU:
            items = [self._static_item(c) for c in node.children]
        else:
            items = [self._static_item(node)]
        return answer(uri=uri, ITEMS=items, PARAMETERS=dict(PARAMETERS))

    def _menu_put(self, path, node, entry, data, uri, commit):
        if dangerous(path):
            self._violation("dangerous_action", "PUT %s: the driver never fires it (R§8.3)" % path)
        request = data.get("REQUEST")
        if entry is not None or node.kind == MENU:
            return answer("READ_ONLY_ERROR" if entry is not None else "INVALID_PARAMETER", uri=uri)
        if node.kind == ACTION:
            verb = self.options["action_verb"]
            if request == "MODIFY" and verb == "action":
                return answer("PROXY_ERROR", uri=uri)
            if request not in ("MODIFY", "ACTION") or (request == "ACTION" and verb == "modify"):
                return answer("INVALID_PARAMETER", uri=uri)
        elif request != "MODIFY":
            return answer("INVALID_PARAMETER", uri=uri)
        if "HASHVAL" not in data:
            return answer("INVALID_PARAMETER", uri=uri)
        if node.readonly:
            return answer("READ_ONLY_ERROR", uri=uri)
        current = self._hashval(path, node)
        if self.options["check_hashval"] and data["HASHVAL"] != current:
            return answer("HASHVAL_ERROR", uri=uri)
        if node.kind == ACTION:
            acts, note = self._gate(commit)
            if acts and node.cname == "blank_screen":
                self.blank = True
            elif acts and path == REBOOT_PATH:
                self._reboot()
            elif acts and path == FACTORY_RESET_PATH:
                self.factory_reset()
            return answer(uri=uri, note=note)
        value = data.get("VALUE")
        if path == CURRENT_INPUT:
            target = self._match_input(value)
            if target is None or target["hidden"]:
                return answer("FAILURE", uri=uri)
            acts, note = self._gate(commit)
            would = self._hash(path, self.input_gen + 1, self._name_for(target["cname"]))
            if acts:
                self._select_input(target["cname"])
            item = {
                "CNAME": node.cname,
                "NAME": node.name,
                "TYPE": node.kind,
                "VALUE": self._name_for(target["cname"]),
                "HASHVAL": would,
            }
            return answer(uri=uri, ITEMS=[item], note=note)
        problem = self._check_value(node, value)
        if problem:
            return answer(problem, uri=uri)
        acts, note = self._gate(commit)
        would = self._hash(path, node.gen + 1, value)
        if acts:
            self._set(path, value, write=True)
        item = {"CNAME": node.cname, "NAME": node.name, "TYPE": node.kind, "VALUE": value, "HASHVAL": would}
        return answer(uri=uri, ITEMS=[item], note=note)

    def _name_for(self, cname):
        if cname == CAST:
            return self.options["cast_input_value"]
        return self._input(cname)["name"]

    def _match_input(self, value):
        if not isinstance(value, str):
            return None
        for entry in self.inputs:
            if value == entry["cname"]:
                return entry
        if self.options["accept_input_name"]:
            for entry in self.inputs:
                if value == entry["name"] or (entry["cname"] == CAST and value == self.options["cast_input_value"]):
                    return entry
        return None

    @staticmethod
    def _check_value(node, value):
        """None when the leaf takes value, else the RESULT that refuses it."""
        if node.kind in (LIST, LIST_X):
            return None if isinstance(value, str) and value in node.elements else "INVALID_PARAMETER"
        if node.kind in (VALUE, VALUE_ABS):
            if not _is_int(value):
                return "INVALID_PARAMETER"
            return None if node.minimum <= value <= node.maximum else "VALUE_OUT_OF_RANGE"
        if node.kind == STRING:
            return None if isinstance(value, str) else "INVALID_PARAMETER"
        if node.kind == TEXT_ENTRY:  # [assumed: the set refuses an empty name]
            return None if isinstance(value, str) and value else "INVALID_PARAMETER"
        return "INVALID_PARAMETER"

    # -- the control API's view ------------------------------------------------------------------

    def _stored_leaves(self, node=None, path=""):
        node = node or self.menu
        for child in node.children or ():
            sub = self._join(path, child.cname)
            if child.kind == MENU:
                yield from self._stored_leaves(child, sub)
            elif child.kind not in NO_VALUE and sub not in COMPUTED:
                yield sub, child

    def snapshot(self):
        """Everything a spec or the e2e harness reads (GET /state of the control API)."""
        self.tick()
        now = self.now()
        pending = None
        if self.pending_input is not None:
            pending = {"input": self.pending_input[0], "in_s": round(max(0.0, self.pending_input[1] - now), 3)}
        return {
            "identity": dict(self.identity),
            "power": self.power,
            "power_mode": self.power_mode,
            "silent": self.silent(),
            "booting_s": round(max(0.0, self.boot_until - now), 3) if self.power else 0.0,
            "blank": self.blank,
            "demo": self.demo,
            "reboots": self.reboots,
            "input": self.input,
            "input_value": self._input_value(),
            "pending_input": pending,
            "inputs": [{k: e[k] for k in ("cname", "name", "label", "hidden")} for e in self.inputs],
            "volume": self.volume,
            "mute": self.mute,
            "app": dict(self.app) if self.app else None,
            "picture_mode": self._node("picture/picture_mode").value,
            "menu": {path: node.value for path, node in self._stored_leaves()},
            "menu_names": dict(self.menu_names),
            "pairing": self.pairing_info(),
            "paired": [
                {"device_id": d, "device_name": e["device_name"], "token": e["token"]} for d, e in self.paired.items()
            ],
            "options": dict(self.options),
            "keys": len(self.keys),
            "violations": list(self.violations),
        }

    PATCH_KEYS = (
        "power",
        "power_mode",
        "input",
        "volume",
        "mute",
        "app",
        "labels",
        "hidden",
        "picture_mode",
        "menu",
        "menu_names",
        "cast_name",
        "serial",
        "diid",
        "model",
        "firmware",
        "api_version",
        "demo",
        "blank",
        "options",
    )

    def patch(self, changes):
        """Change the TV as its remote, its menu or its owner would (PATCH /state). Every value is checked
        before anything changes; ValueError names the first bad one."""
        if not isinstance(changes, dict):
            raise ValueError("a patch is a JSON object")
        unknown = sorted(set(changes) - set(self.PATCH_KEYS))
        if unknown:
            raise ValueError("cannot set %s (can set %s)" % (", ".join(unknown), ", ".join(self.PATCH_KEYS)))
        plan = [self._plan(key, value) for key, value in changes.items()]
        for apply in plan:
            apply()
        self.tick()

    def _plan(self, key, value):
        """A checked change: the function that applies it."""

        def need(ok, text):
            if not ok:
                raise ValueError("%s: %s" % (key, text))

        if key in ("power", "mute", "demo", "blank"):
            need(isinstance(value, bool), "true or false")
            return {
                "power": lambda: self._power_on("remote") if value else self._power_off("remote"),
                "mute": lambda: self._set_mute(value),
                "demo": lambda: setattr(self, "demo", value),
                "blank": lambda: setattr(self, "blank", value and self.power),
            }[key]
        if key == "power_mode":
            need(value in POWER_MODES, "quickstart or eco")
            return lambda: self._set("system/power_mode", POWER_MODES[value])
        if key == "input":
            need(self._input(value) is not None, "one of %s" % ", ".join(e["cname"] for e in self.inputs))
            return lambda: self._apply_input(value)
        if key == "volume":
            need(_is_int(value) and 0 <= value <= 100, "0 to 100")
            return lambda: self._set_volume(value)
        if key == "app":
            app_ok = isinstance(value, dict) and _is_int(value.get("NAME_SPACE"))
            app_ok = app_ok and isinstance(value.get("APP_ID"), str)
            need(value is None or app_ok, "null or {NAME_SPACE, APP_ID, MESSAGE}")
            if value is None:
                return lambda: setattr(self, "app", None)
            app = {"NAME_SPACE": value["NAME_SPACE"], "APP_ID": value["APP_ID"], "MESSAGE": value.get("MESSAGE")}

            def launch():
                self.app = app
                self._apply_input(CAST)

            return launch
        if key == "labels":
            need(
                isinstance(value, dict) and all(self._input(c) and isinstance(v, str) for c, v in value.items()),
                "{input cname: label}",
            )

            def relabel():
                for cname, label in value.items():
                    entry = self._input(cname)
                    entry["label"] = label
                    entry["gen"] += 1

            return relabel
        if key == "hidden":
            need(isinstance(value, list) and all(self._input(c) for c in value), "[input cname, ...]")

            def hide():
                for entry in self.inputs:
                    hidden = entry["cname"] in value
                    if entry["hidden"] != hidden:
                        entry["hidden"] = hidden
                        entry["gen"] += 1

            return hide
        if key == "picture_mode":
            need(value in PICTURE_MODES, "one of %s" % ", ".join(PICTURE_MODES))
            return lambda: self._set("picture/picture_mode", value)
        if key == "menu":
            leaves = dict(self._stored_leaves())
            need(isinstance(value, dict), "{path: value}")
            for path, v in value.items():
                need(path in leaves, "no stored leaf %r" % path)
                need(self._check_value(leaves[path], v) is None, "%r does not take %r" % (path, v))
            return lambda: [self._set(p, v) for p, v in value.items()]
        if key == "menu_names":
            need(isinstance(value, dict), "{menu path: name, or null for the set's own}")
            names = {}
            for path, name in value.items():
                clean = "/".join(p for p in str(path).split("/") if p)
                need(clean != "" and self._node(clean) is not None, "no menu item %r" % path)
                need(name is None or (isinstance(name, str) and name), "%r: a non-empty name or null" % path)
                names[clean] = name

            def rename():
                pristine = build_menu()
                for path, name in names.items():
                    if name is None:
                        self.menu_names.pop(path, None)
                        name = self._node(path, pristine).name
                    else:
                        self.menu_names[path] = name
                    self._node(path).name = name

            return rename
        if key in ("cast_name", "serial", "diid", "model", "firmware", "api_version"):
            need(isinstance(value, str) and value, "a non-empty string")
            return lambda: self.identity.__setitem__(key, value)
        need(isinstance(value, dict), "a JSON object")
        options = validate_options(value)
        return lambda: self.options.update(options)

    # -- persistence (--state-file) --------------------------------------------------------------

    def to_persist(self):
        return {
            "version": 1,
            "identity": dict(self.identity),
            "power": self.power,
            "input": self.input,
            "app": dict(self.app) if self.app else None,
            "inputs": {e["cname"]: {"label": e["label"], "hidden": e["hidden"]} for e in self.inputs},
            "menu": {path: node.value for path, node in self._stored_leaves()},
            "menu_names": dict(self.menu_names),
            "paired": [
                {"device_id": d, "device_name": e["device_name"], "token": e["token"]} for d, e in self.paired.items()
            ],
            "demo": self.demo,
        }

    def load_persist(self, data):
        """Restore what to_persist wrote; ValueError when it does not fit this TV."""
        if not isinstance(data, dict) or data.get("version") != 1:
            raise ValueError("not a fakevizio state (version 1)")
        changes = {k: data[k] for k in ("power", "input", "demo") if k in data}
        identity = data.get("identity") or {}
        for key in ("cast_name", "serial", "diid", "model", "firmware", "api_version"):
            if key in identity:
                changes[key] = identity[key]
        inputs = data.get("inputs") or {}
        changes["labels"] = {c: v.get("label", "") for c, v in inputs.items() if self._input(c)}
        changes["hidden"] = [c for c, v in inputs.items() if self._input(c) and v.get("hidden")]
        menu = dict(data.get("menu") or {})
        mode = menu.pop("system/power_mode", None)
        if mode is not None:
            changes["power_mode"] = "eco" if mode == POWER_MODES["eco"] else "quickstart"
        changes["menu"] = menu
        if data.get("menu_names"):
            changes["menu_names"] = data["menu_names"]
        self.patch(changes)
        self.app = data["app"] if self.input == CAST and isinstance(data.get("app"), dict) else self.app
        self.boot_until = 0.0
        self.paired.clear()
        for entry in data.get("paired") or []:
            self.add_token(entry["device_id"], entry.get("device_name", ""), entry["token"])
