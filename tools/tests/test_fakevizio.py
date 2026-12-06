"""Unit tests for tools/fakevizio.py and tools/fakevizio/ (docs/smartcast-client-design.md §2.4): the
model's answers (pure, on a fake clock), the HTTPS server and its faults, the control API, the mDNS
responder and the CLI. Everything binds 127.0.0.1 on port 0; nothing outside this process (and the one
CLI subprocess) is contacted. One certificate is made per run of this module (setUpModule).

Run: python3 -B -m unittest discover -s tools/tests -p 'test_fakevizio*.py' -v
"""

import http.client
import json
import os
import re
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest

TOOLS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, TOOLS)

from fakevizio import control, mdns, model, server, tls  # noqa: E402

DEVICE = "c4-test-device"
OTHER = "c4-other-device"
PIN = "4321"
M = model.DYNAMIC
S = model.STATIC
FOUR_PART = re.compile(r"\b\d+\.\d+\.\d+\.\d+\b")

CERTS = None
_CERT_DIR = None


def setUpModule():
    global CERTS, _CERT_DIR
    _CERT_DIR = tempfile.TemporaryDirectory(prefix="fakevizio-test-")
    CERTS = tls.ensure_certs(_CERT_DIR.name)


def tearDownModule():
    _CERT_DIR.cleanup()


class Clock:
    def __init__(self):
        self.t = 1000.0

    def __call__(self):
        return self.t


def make_tv(**kwargs):
    clock = Clock()
    tv = model.TV(clock=clock, pin_factory=lambda: PIN, **kwargs)
    return tv, clock


def call(tv, method, path, body=None, token=None, ignore=False):
    headers = {"AUTH": token} if token else {}
    raw = body if isinstance(body, bytes) else (json.dumps(body).encode() if body is not None else b"")
    return tv.handle(method, path, headers, raw, ignore=ignore)


def start(tv, device_id=DEVICE, name="Control4"):
    return call(tv, "PUT", "/pairing/start", {"DEVICE_ID": device_id, "DEVICE_NAME": name})


def finish(tv, req, pin=PIN, device_id=DEVICE):
    body = {"DEVICE_ID": device_id, "CHALLENGE_TYPE": 1, "RESPONSE_VALUE": pin, "PAIRING_REQ_TOKEN": req}
    return call(tv, "PUT", "/pairing/pair", body)


def pair(tv, device_id=DEVICE):
    req = start(tv, device_id).body["ITEM"]["PAIRING_REQ_TOKEN"]
    return finish(tv, req, device_id=device_id).body["ITEM"]["AUTH_TOKEN"]


def keys(tv, token, *pairs, action="KEYPRESS"):
    keylist = [{"CODESET": c, "CODE": k, "ACTION": action} for c, k in pairs]
    return call(tv, "PUT", "/key_command/", {"KEYLIST": keylist}, token)


def read(tv, token, rel):
    return call(tv, "GET", M + "/" + rel, token=token)


def item(response):
    return response.body["ITEMS"][0]


def modify(tv, token, rel, value, hashval=None, ignore=False):
    if hashval is None:
        hashval = item(read(tv, token, rel))["HASHVAL"]
    return call(tv, "PUT", M + "/" + rel, {"REQUEST": "MODIFY", "VALUE": value, "HASHVAL": hashval}, token, ignore)


class PairedCase(unittest.TestCase):
    options = None

    def setUp(self):
        self.tv, self.clock = make_tv(options=self.options)
        self.token = pair(self.tv)


# -- the model --------------------------------------------------------------------------------------


class ModelRoutesTest(PairedCase):
    def test_deviceinfo_answers_without_a_token_with_placeholders(self):
        r = call(self.tv, "GET", "/state/device/deviceinfo")
        self.assertEqual((r.status, r.result), (200, "SUCCESS"))
        self.assertEqual(r.body["URI"], "/state/device/deviceinfo")
        it = item(r)
        self.assertEqual((it["CNAME"], it["TYPE"]), ("deviceinfo", "T_VIZIO_DEVICE_INFO_V1"))
        info = it["VALUE"]["SYSTEM_INFO"]
        self.assertEqual(info["SERIAL_NUMBER"], model.SERIAL)
        self.assertEqual(info["DIID"], model.DIID)
        self.assertEqual((info["MODEL_NAME"], info["SERIES"], info["SIZE"]), ("E65-E1", "E", 65))
        self.assertEqual(it["VALUE"]["CAST_NAME"], model.CAST_NAME)
        self.assertEqual(it["VALUE"]["INPUTS"][:4], ["hdmi1", "hdmi2", "hdmi3", "hdmi4"])
        self.assertNotIn("SCPL_CAPABILITIES", it["VALUE"])  # so no /state_extended (R§0)

    def test_deviceinfo_has_no_four_part_version(self):
        text = call(self.tv, "GET", "/state/device/deviceinfo").payload().decode()
        self.assertIsNone(FOUR_PART.search(text), "a four-part dotted string looks like an address")

    def test_power_mode_reads_one_and_zero(self):
        self.assertEqual(item(call(self.tv, "GET", "/state/device/power_mode"))["VALUE"], 1)
        keys(self.tv, self.token, (11, 0))
        it = item(call(self.tv, "GET", "/state/device/power_mode"))
        self.assertEqual((it["CNAME"], it["TYPE"], it["VALUE"]), ("power_mode", "T_VALUE_V1", 0))
        self.assertNotIn("HASHVAL", it)

    def test_protected_routes_need_a_token(self):
        routes = [
            ("GET", M + "/devices/current_input"),
            ("GET", M + "/audio/volume"),
            ("GET", M),
            ("GET", S + "/picture"),
            ("GET", "/app/current"),
            ("GET", "/audio/volume/level"),
            ("PUT", "/key_command/"),
            ("PUT", "/app/launch"),
        ]
        for method, path in routes:
            for token in (None, model.TOKEN):
                with self.subTest(method=method, path=path, token=token):
                    r = call(self.tv, method, path, {}, token)
                    self.assertEqual((r.status, r.result), (403, "REQUIRES_PAIRING"))
                    self.assertEqual(r.body["STATUS"]["DETAIL"], "Pairing is required")
                    self.assertNotIn("URI", r.body)

    def test_state_extended_is_an_html_404_even_with_a_token(self):
        r = call(self.tv, "GET", "/state_extended", token=self.token)
        self.assertEqual((r.status, r.content_type), (404, model.HTML))
        self.assertIn("Not Found", r.body)

    def test_unknown_menu_path_follows_the_not_found_option(self):
        self.assertEqual(read(self.tv, self.token, "nothing/here").status, 404)
        self.tv.patch({"options": {"not_found": "uri_not_found"}})
        r = read(self.tv, self.token, "nothing/here")
        self.assertEqual((r.status, r.result), (200, "URI_NOT_FOUND"))
        self.assertEqual(call(self.tv, "GET", "/state_extended").result, "URI_NOT_FOUND")

    def test_unparseable_body_is_an_html_500_and_a_non_object_invalid(self):
        r = call(self.tv, "PUT", "/key_command/", b"{not json", self.token)
        self.assertEqual((r.status, r.content_type), (500, model.HTML))
        self.assertEqual(call(self.tv, "PUT", "/key_command/", [1, 2], self.token).result, "INVALID_PARAMETER")

    def test_wrong_method_is_405(self):
        r = call(self.tv, "GET", "/key_command/", token=self.token)
        self.assertEqual(r.status, 405)
        self.assertIn(("Allow", "PUT"), r.headers)

    def test_query_string_is_ignored(self):
        r = call(self.tv, "GET", "/state/device/power_mode?HASHONLY=TRUE")
        self.assertEqual(r.body["URI"], "/state/device/power_mode")


class PairingTest(unittest.TestCase):
    def setUp(self):
        self.said = []
        self.tv, self.clock = make_tv()
        self.tv._say = self.said.append

    def test_pairing_gives_a_token_bound_to_the_device_id(self):
        r = start(self.tv)
        self.assertEqual(r.result, "SUCCESS")
        self.assertEqual(r.body["ITEM"]["CHALLENGE_TYPE"], 1)
        req = r.body["ITEM"]["PAIRING_REQ_TOKEN"]
        self.assertIsInstance(req, int)
        self.assertNotIn("URI", r.body)
        r = finish(self.tv, req)
        token = r.body["ITEM"]["AUTH_TOKEN"]
        self.assertRegex(token, r"^[A-Za-z0-9]{10}$")
        self.assertEqual(self.tv.token_owner(token), DEVICE)
        self.assertEqual(read(self.tv, token, "audio/volume").result, "SUCCESS")
        self.assertFalse(self.tv.pairing_info()["open"])
        self.assertTrue(any("PIN %s" % PIN in line for line in self.said))

    def test_second_start_is_blocked_until_our_own_cancel(self):
        start(self.tv)
        self.assertEqual(start(self.tv).result, "BLOCKED")
        self.assertEqual(start(self.tv, OTHER).result, "BLOCKED")
        cancel = call(self.tv, "PUT", "/pairing/cancel", {"DEVICE_ID": OTHER})
        self.assertEqual(cancel.result, "SUCCESS")  # another id's cancel answers but closes nothing
        self.assertEqual(start(self.tv).result, "BLOCKED")
        call(self.tv, "PUT", "/pairing/cancel", {"DEVICE_ID": DEVICE})
        self.assertEqual(start(self.tv).result, "SUCCESS")

    def test_cancel_without_a_session_succeeds(self):
        self.assertEqual(call(self.tv, "PUT", "/pairing/cancel", {"DEVICE_ID": DEVICE}).result, "SUCCESS")
        self.assertEqual(call(self.tv, "PUT", "/pairing/cancel", {}).result, "INVALID_PARAMETER")

    def test_pairing_again_with_the_same_id_replaces_its_token_only(self):
        first, other = pair(self.tv), pair(self.tv, OTHER)
        second = pair(self.tv)
        self.assertNotEqual(first, second)
        self.assertEqual(read(self.tv, first, "audio/volume").status, 403)
        self.assertEqual(read(self.tv, second, "audio/volume").status, 200)
        self.assertEqual(read(self.tv, other, "audio/volume").status, 200)

    def test_wrong_pin_is_denied_then_the_right_one_pairs(self):
        req = start(self.tv).body["ITEM"]["PAIRING_REQ_TOKEN"]
        self.assertEqual(finish(self.tv, req, pin="0000").result, "PAIRING_DENIED")
        self.assertEqual(self.tv.pairing_info()["attempts"], 1)
        self.assertEqual(finish(self.tv, req).result, "SUCCESS")

    def test_too_many_wrong_pins_lock_starts_out(self):
        req = start(self.tv).body["ITEM"]["PAIRING_REQ_TOKEN"]
        self.assertEqual(finish(self.tv, req, pin="0000").result, "PAIRING_DENIED")
        self.assertEqual(finish(self.tv, req, pin="0001").result, "PAIRING_DENIED")
        self.assertEqual(finish(self.tv, req, pin="0002").result, "MAX_CHALLENGES_EXCEEDED")
        self.assertFalse(self.tv.pairing_info()["open"])
        self.assertEqual(start(self.tv).result, "MAX_CHALLENGES_EXCEEDED")
        self.clock.t += 61
        self.assertEqual(start(self.tv).result, "SUCCESS")

    def test_wrong_pin_can_end_the_session(self):
        self.tv.patch({"options": {"wrong_pin_ends_session": True}})
        req = start(self.tv).body["ITEM"]["PAIRING_REQ_TOKEN"]
        self.assertEqual(finish(self.tv, req, pin="0000").result, "PAIRING_DENIED")
        self.assertEqual(finish(self.tv, req).result, "CHALLENGE_INCORRECT")

    def test_challenge_incorrect_cases(self):
        req = start(self.tv).body["ITEM"]["PAIRING_REQ_TOKEN"]
        body = {"DEVICE_ID": DEVICE, "CHALLENGE_TYPE": 1, "RESPONSE_VALUE": int(PIN), "PAIRING_REQ_TOKEN": req}
        self.assertEqual(call(self.tv, "PUT", "/pairing/pair", body).result, "CHALLENGE_INCORRECT")  # a number
        self.assertEqual(finish(self.tv, req + 1).result, "CHALLENGE_INCORRECT")
        self.assertEqual(finish(self.tv, str(req)).result, "CHALLENGE_INCORRECT")
        self.assertEqual(finish(self.tv, req, device_id=OTHER).result, "CHALLENGE_INCORRECT")
        self.assertEqual(finish(self.tv, req).result, "SUCCESS")  # none of those cost an attempt

    def test_missing_fields_are_invalid(self):
        self.assertEqual(call(self.tv, "PUT", "/pairing/start", {"DEVICE_ID": DEVICE}).result, "INVALID_PARAMETER")
        self.assertEqual(call(self.tv, "PUT", "/pairing/start", {"DEVICE_NAME": "x"}).result, "INVALID_PARAMETER")
        req = start(self.tv).body["ITEM"]["PAIRING_REQ_TOKEN"]
        body = {"DEVICE_ID": DEVICE, "PAIRING_REQ_TOKEN": req, "RESPONSE_VALUE": PIN}
        self.assertEqual(call(self.tv, "PUT", "/pairing/pair", body).result, "INVALID_PARAMETER")

    def test_the_pin_expires(self):
        req = start(self.tv).body["ITEM"]["PAIRING_REQ_TOKEN"]
        self.assertAlmostEqual(self.tv.pairing_info()["expires_in_s"], 60.0)
        self.clock.t += 60
        self.assertFalse(self.tv.pairing_info()["open"])
        self.assertEqual(finish(self.tv, req).result, "CHALLENGE_INCORRECT")
        self.assertEqual(start(self.tv).result, "SUCCESS")

    def test_start_in_standby_wakes_the_panel_and_its_end_puts_it_back(self):
        token = pair(self.tv)
        keys(self.tv, token, (11, 0))
        start(self.tv)
        self.assertTrue(self.tv.power)
        self.assertTrue(self.tv.pairing_info()["woke"])
        call(self.tv, "PUT", "/pairing/cancel", {"DEVICE_ID": DEVICE})
        self.assertFalse(self.tv.power)
        start(self.tv)
        self.clock.t += 61  # expiry does the same
        self.tv.tick()
        self.assertFalse(self.tv.power)

    def test_a_power_key_during_a_pairing_wake_keeps_it_on(self):
        token = pair(self.tv)
        keys(self.tv, token, (11, 0))
        start(self.tv)
        keys(self.tv, token, (11, 1))
        call(self.tv, "PUT", "/pairing/cancel", {"DEVICE_ID": DEVICE})
        self.assertTrue(self.tv.power)

    def test_pairing_wakes_can_be_off(self):
        token = pair(self.tv)
        self.tv.patch({"options": {"pairing_wakes": False}})
        keys(self.tv, token, (11, 0))
        self.assertEqual(start(self.tv).result, "SUCCESS")
        self.assertFalse(self.tv.power)

    def test_another_apps_pairing_blocks_ours(self):
        info = self.tv.open_pairing("phone-app", "Phone")
        self.assertTrue(info["foreign"])
        self.assertEqual(start(self.tv).result, "BLOCKED")
        with self.assertRaises(ValueError):
            self.tv.open_pairing()
        self.assertTrue(self.tv.expire_pairing())
        self.assertEqual(start(self.tv).result, "SUCCESS")

    def test_too_many_paired_devices(self):
        self.tv.patch({"options": {"max_paired": 2}})
        pair(self.tv, "a")
        pair(self.tv, "b")
        self.assertEqual(start(self.tv, "c").result, "TOO_MANY_PAIRED_DEVICES")
        self.assertEqual(start(self.tv, "a").result, "SUCCESS")  # an id already paired may pair again


class KeysTest(PairedCase):
    def test_power_keys(self):
        self.assertEqual(keys(self.tv, self.token, (11, 0)).result, "SUCCESS")
        self.assertFalse(self.tv.power)
        keys(self.tv, self.token, (11, 1))
        self.assertTrue(self.tv.power)
        self.assertEqual(self.tv.violations, [])
        self.assertEqual([k["name"] for k in self.tv.keys], ["POWER_OFF", "POWER_ON"])

    def test_the_toggle_key_acts_and_is_a_violation(self):
        keys(self.tv, self.token, (11, 2))
        self.assertFalse(self.tv.power)
        keys(self.tv, self.token, (11, 2))
        self.assertTrue(self.tv.power)
        self.assertEqual([v["kind"] for v in self.tv.violations], ["power_toggle", "power_toggle"])

    def test_the_demo_key_sets_demo_and_is_a_violation_even_in_standby(self):
        keys(self.tv, self.token, (4, 17))
        self.assertTrue(self.tv.demo)
        self.tv.patch({"demo": False, "power": False})
        keys(self.tv, self.token, (4, 17))
        self.assertFalse(self.tv.demo)
        self.assertEqual([v["kind"] for v in self.tv.violations], ["demo_key", "demo_key"])

    def test_standby_ignores_every_key_but_power_on(self):
        keys(self.tv, self.token, (11, 0))
        volume = self.tv.volume
        r = keys(self.tv, self.token, (5, 1), (3, 2))
        self.assertEqual((r.result, r.note), ("SUCCESS", "ignored: off"))
        self.assertEqual(self.tv.volume, volume)
        keys(self.tv, self.token, (11, 1), (5, 1))
        self.assertEqual(self.tv.volume, volume + 1)

    def test_boot_delay_ignores_every_key_then_acts(self):
        self.tv.patch({"options": {"boot_delay_s": 5}, "power": False})
        keys(self.tv, self.token, (11, 1))
        self.assertTrue(self.tv.booting())
        r = keys(self.tv, self.token, (5, 1), (11, 0))
        self.assertEqual(r.note, "ignored: booting")
        self.assertTrue(self.tv.power)
        self.assertEqual(self.tv.keys[-1]["ignored"], "ignored: booting")
        self.clock.t += 5
        volume = self.tv.volume
        keys(self.tv, self.token, (5, 1))
        self.assertEqual(self.tv.volume, volume + 1)

    def test_volume_keys_step_and_clamp(self):
        self.tv.patch({"volume": 99})
        keys(self.tv, self.token, (5, 1), (5, 1), (5, 1))
        self.assertEqual(self.tv.volume, 100)
        self.tv.patch({"volume": 1})
        keys(self.tv, self.token, (5, 0), (5, 0))
        self.assertEqual(self.tv.volume, 0)

    def test_mute_keys(self):
        keys(self.tv, self.token, (5, 3))
        self.assertTrue(self.tv.mute)
        keys(self.tv, self.token, (5, 3))
        self.assertTrue(self.tv.mute)  # discrete on this firmware [assumed]
        keys(self.tv, self.token, (5, 2))
        self.assertFalse(self.tv.mute)
        keys(self.tv, self.token, (5, 4))
        self.assertTrue(self.tv.mute)
        self.tv.patch({"options": {"mute_keys_toggle": True}})
        keys(self.tv, self.token, (5, 3))
        self.assertFalse(self.tv.mute)  # 2020+: every mute key toggles

    def test_keydown_acts_and_keyup_does_not(self):
        volume = self.tv.volume
        keys(self.tv, self.token, (5, 1), action="KEYDOWN")
        keys(self.tv, self.token, (5, 1), action="KEYUP")
        self.assertEqual(self.tv.volume, volume + 1)

    def test_malformed_lists_change_nothing(self):
        volume = self.tv.volume
        bad = [
            {"KEYLIST": []},
            {"KEYLIST": "5,1"},
            {"KEYLIST": [{"CODESET": 5, "CODE": 1}]},
            {"KEYLIST": [{"CODESET": "5", "CODE": 1, "ACTION": "KEYPRESS"}]},
            {
                "KEYLIST": [
                    {"CODESET": 5, "CODE": 1, "ACTION": "KEYPRESS"},
                    {"CODESET": 5, "CODE": True, "ACTION": "KEYPRESS"},
                ]
            },
            {},
        ]
        for body in bad:
            with self.subTest(body=body):
                self.assertEqual(call(self.tv, "PUT", "/key_command/", body, self.token).result, "INVALID_PARAMETER")
        self.assertEqual(keys(self.tv, self.token, (5, 1), (14, 0)).result, "FAILURE")
        self.assertEqual(self.tv.volume, volume)
        self.assertEqual(len(self.tv.keys), 0)

    def test_home_key_switches_to_cast_with_smartcast_home(self):
        keys(self.tv, self.token, (4, 15))
        self.assertEqual(self.tv.input, "cast")
        self.assertEqual(self.tv.app, model.HOME_APP)

    def test_picture_mode_key_cycles(self):
        keys(self.tv, self.token, (6, 0))
        self.assertEqual(item(read(self.tv, self.token, "picture/picture_mode"))["VALUE"], "Calibrated")

    def test_a_navigation_key_ends_a_blank_screen(self):
        self.tv.patch({"blank": True})
        keys(self.tv, self.token, (5, 1))
        self.assertTrue(self.tv.blank)
        keys(self.tv, self.token, (4, 0))
        self.assertFalse(self.tv.blank)

    def test_exit_is_4_3_and_9_0_is_taken_and_ignored(self):
        # The E65-E1, 2026-12-06: (4,3) closed the settings menu; (9,0) was accepted and did nothing.
        before = self.tv.snapshot()
        self.assertEqual(keys(self.tv, self.token, (4, 3), (9, 0)).result, "SUCCESS")
        self.assertEqual([k["name"] for k in self.tv.keys], ["EXIT", None])
        after = self.tv.snapshot()
        for key in ("power", "input", "volume", "mute", "app", "picture_mode", "violations"):
            self.assertEqual(before[key], after[key], key)

    def test_text_and_the_route_without_its_slash(self):
        keylist = [{"CODESET": 0, "CODE": ord(c), "ACTION": "KEYPRESS"} for c in "a 1"]
        self.assertEqual(call(self.tv, "PUT", "/key_command", {"KEYLIST": keylist}, self.token).result, "SUCCESS")
        self.assertEqual([k["name"] for k in self.tv.keys], ["CHAR 'a'", "CHAR ' '", "CHAR '1'"])


class InputsTest(PairedCase):
    def test_current_input_reads_the_fixed_name(self):
        it = item(read(self.tv, self.token, "devices/current_input"))
        self.assertEqual((it["CNAME"], it["TYPE"], it["VALUE"]), ("current_input", "T_STRING_V1", "HDMI-1"))
        self.assertEqual((it["ENABLED"], it["HIDDEN"]), ("FALSE", "TRUE"))
        self.assertIsInstance(it["HASHVAL"], int)

    def test_name_input_lists_labels_hidden_and_cast(self):
        self.tv.patch({"hidden": ["hdmi3"], "labels": {"hdmi2": "Blu-ray"}})
        items = {i["CNAME"]: i for i in read(self.tv, self.token, "devices/name_input").body["ITEMS"]}
        self.assertEqual(list(items)[:3], ["hdmi1", "hdmi2", "hdmi3"])
        self.assertEqual(items["hdmi1"]["VALUE"], {"NAME": "Apple TV", "METADATA": ""})
        self.assertEqual(items["hdmi2"]["VALUE"]["NAME"], "Blu-ray")
        self.assertEqual(items["hdmi4"]["VALUE"]["NAME"], "")
        self.assertEqual(items["hdmi2"]["TYPE"], "T_DEVICE_V1")
        self.assertEqual(items["hdmi3"]["ENABLED"], "FALSE")
        self.assertEqual(items["cast"]["READONLY"], "TRUE")

    def test_set_input_by_cname_and_by_name(self):
        r = modify(self.tv, self.token, "devices/current_input", "hdmi2")
        self.assertEqual(r.result, "SUCCESS")
        self.assertEqual(item(r)["VALUE"], "HDMI-2")
        self.assertEqual(item(read(self.tv, self.token, "devices/current_input"))["VALUE"], "HDMI-2")
        self.assertEqual(item(r)["HASHVAL"], item(read(self.tv, self.token, "devices/current_input"))["HASHVAL"])
        modify(self.tv, self.token, "devices/current_input", "HDMI-3")
        self.assertEqual(self.tv.input, "hdmi3")

    def test_names_refused_on_newer_firmware(self):
        self.tv.patch({"options": {"accept_input_name": False}})
        self.assertEqual(modify(self.tv, self.token, "devices/current_input", "HDMI-2").result, "FAILURE")
        self.assertEqual(modify(self.tv, self.token, "devices/current_input", "hdmi2").result, "SUCCESS")

    def test_hashval_missing_stale_and_fresh(self):
        path = M + "/devices/current_input"
        missing = call(self.tv, "PUT", path, {"REQUEST": "MODIFY", "VALUE": "hdmi2"}, self.token)
        self.assertEqual(missing.result, "INVALID_PARAMETER")
        stale = item(read(self.tv, self.token, "devices/current_input"))["HASHVAL"]
        self.tv.patch({"input": "hdmi4"})  # the remote changed it in between
        self.assertEqual(modify(self.tv, self.token, "devices/current_input", "hdmi2", stale).result, "HASHVAL_ERROR")
        self.assertEqual(self.tv.input, "hdmi4")
        self.assertEqual(modify(self.tv, self.token, "devices/current_input", "hdmi2").result, "SUCCESS")

    def test_hashval_changes_on_every_write_or_follows_content(self):
        seen = []
        for value in ("hdmi2", "hdmi1", "hdmi2"):
            modify(self.tv, self.token, "devices/current_input", value)
            seen.append(item(read(self.tv, self.token, "devices/current_input"))["HASHVAL"])
        self.assertEqual(len(set(seen)), 3)
        self.tv.patch({"options": {"hashval_mode": "content"}})
        again = []
        for value in ("hdmi2", "hdmi1", "hdmi2"):
            modify(self.tv, self.token, "devices/current_input", value)
            again.append(item(read(self.tv, self.token, "devices/current_input"))["HASHVAL"])
        self.assertEqual(again[0], again[2])
        self.assertNotEqual(again[0], again[1])

    def test_hidden_and_unknown_inputs_fail(self):
        self.tv.patch({"hidden": ["hdmi3"]})
        for value in ("hdmi3", "hdmi9", "Apple TV", 3):
            with self.subTest(value=value):
                self.assertEqual(modify(self.tv, self.token, "devices/current_input", value).result, "FAILURE")
        self.assertEqual(self.tv.input, "hdmi1")

    def test_input_delay_lands_later(self):
        self.tv.patch({"options": {"input_delay_s": 2}})
        self.assertEqual(modify(self.tv, self.token, "devices/current_input", "hdmi2").result, "SUCCESS")
        self.assertEqual(item(read(self.tv, self.token, "devices/current_input"))["VALUE"], "HDMI-1")
        self.assertEqual(self.tv.snapshot()["pending_input"]["input"], "hdmi2")
        self.clock.t += 2
        self.assertEqual(item(read(self.tv, self.token, "devices/current_input"))["VALUE"], "HDMI-2")

    def test_leaving_cast_ends_the_app_and_cast_reads_its_value(self):
        self.tv.patch({"app": {"NAME_SPACE": 3, "APP_ID": "1"}})
        self.assertEqual(item(read(self.tv, self.token, "devices/current_input"))["VALUE"], "CAST")
        self.tv.patch({"options": {"cast_input_value": "SMARTCAST"}})
        self.assertEqual(item(read(self.tv, self.token, "devices/current_input"))["VALUE"], "SMARTCAST")
        modify(self.tv, self.token, "devices/current_input", "hdmi2")
        self.assertIsNone(self.tv.app)

    def test_ignored_and_standby_writes_answer_success_and_change_nothing(self):
        before = item(read(self.tv, self.token, "devices/current_input"))["HASHVAL"]
        r = modify(self.tv, self.token, "devices/current_input", "hdmi2", ignore=True)
        self.assertEqual((r.result, r.note, item(r)["VALUE"]), ("SUCCESS", "ignored: fault", "HDMI-2"))
        self.assertEqual(self.tv.input, "hdmi1")
        self.assertEqual(item(read(self.tv, self.token, "devices/current_input"))["HASHVAL"], before)
        self.tv.patch({"power": False})
        r = modify(self.tv, self.token, "devices/current_input", "hdmi2")
        self.assertEqual((r.result, r.note), ("SUCCESS", "ignored: off"))
        self.assertEqual(self.tv.input, "hdmi1")


class VolumeTest(PairedCase):
    def test_volume_leaf(self):
        it = item(read(self.tv, self.token, "audio/volume"))
        self.assertEqual((it["CNAME"], it["TYPE"], it["VALUE"]), ("volume", "T_VALUE_V1", 20))
        self.assertEqual(modify(self.tv, self.token, "audio/volume", 35).result, "SUCCESS")
        self.assertEqual(self.tv.volume, 35)
        self.assertEqual(modify(self.tv, self.token, "audio/volume", 101).result, "VALUE_OUT_OF_RANGE")
        self.assertEqual(modify(self.tv, self.token, "audio/volume", "40").result, "INVALID_PARAMETER")

    def test_mute_leaf(self):
        self.assertEqual(item(read(self.tv, self.token, "audio/mute"))["VALUE"], "Off")
        modify(self.tv, self.token, "audio/mute", "On")
        self.assertTrue(self.tv.mute)
        self.assertEqual(modify(self.tv, self.token, "audio/mute", True).result, "INVALID_PARAMETER")

    def test_flat_level_and_mute(self):
        r = call(self.tv, "GET", "/audio/volume/level", token=self.token)
        self.assertEqual(r.body["ITEM"], {"TYPE": "T_JSON_OBJECT_V1", "VALUE": {"LEVEL": 20, "MUTE": False}})
        self.assertEqual(call(self.tv, "PUT", "/audio/volume/level", {"LEVEL": 42}, self.token).result, "SUCCESS")
        self.assertEqual(self.tv.volume, 42)
        self.assertEqual(call(self.tv, "PUT", "/audio/volume/level", {"LEVEL": "42"}, self.token).result, "TYPE_ERROR")
        self.assertEqual(
            call(self.tv, "PUT", "/audio/volume/level", {"LEVEL": 120}, self.token).result, "VALUE_OUT_OF_RANGE"
        )
        self.assertEqual(call(self.tv, "PUT", "/audio/volume/mute", {"MUTE": True}, self.token).result, "SUCCESS")
        self.assertEqual(call(self.tv, "GET", "/audio/volume/mute", token=self.token).body["ITEM"]["VALUE"], True)
        self.assertEqual(call(self.tv, "PUT", "/audio/volume/mute", {"MUTE": "TRUE"}, self.token).result, "TYPE_ERROR")

    def test_flat_steps(self):
        call(self.tv, "PUT", "/audio/volume/increase", {"STEP": 3}, self.token)
        self.assertEqual(self.tv.volume, 23)
        call(self.tv, "PUT", "/audio/volume/decrease", {}, self.token)
        self.assertEqual(self.tv.volume, 22)

    def test_flat_routes_can_be_absent(self):
        self.tv.patch({"options": {"flat_volume": False}})
        self.assertEqual(call(self.tv, "GET", "/audio/volume/level", token=self.token).status, 404)


class AppsTest(PairedCase):
    def test_launch_switches_to_cast_and_reports_the_app(self):
        app = {"NAME_SPACE": 3, "APP_ID": "1", "MESSAGE": None}
        self.assertEqual(call(self.tv, "PUT", "/app/launch", {"VALUE": app}, self.token).result, "SUCCESS")
        self.assertEqual(self.tv.input, "cast")
        r = call(self.tv, "GET", "/app/current", token=self.token)
        self.assertEqual(r.body["ITEM"], {"TYPE": "T_APP_V1", "VALUE": app})

    def test_current_app_off_the_cast_input(self):
        hdmi = {"NAME_SPACE": 8, "APP_ID": "hdmi1", "MESSAGE": None}
        shapes = {
            "null": {"TYPE": "T_APP_V1", "VALUE": None},
            "absent": {"TYPE": "T_APP_V1"},
            "input": {"TYPE": "T_APP_V1", "VALUE": hdmi},
        }
        for option, expected in shapes.items():
            with self.subTest(option=option):
                self.tv.patch({"options": {"app_on_hdmi": option}})
                self.assertEqual(call(self.tv, "GET", "/app/current", token=self.token).body["ITEM"], expected)

    def test_a_url_launch_is_a_violation(self):
        app = {"NAME_SPACE": 4, "APP_ID": "3001", "MESSAGE": "http://example.com/"}
        call(self.tv, "PUT", "/app/launch", {"VALUE": app}, self.token)
        self.assertEqual([v["kind"] for v in self.tv.violations], ["url_launch"])

    def test_installed_apps_and_malformed_launches(self):
        self.tv.patch({"options": {"installed_apps": [[3, "1"]]}})
        ok = {"NAME_SPACE": 3, "APP_ID": "1", "MESSAGE": None}
        self.assertEqual(call(self.tv, "PUT", "/app/launch", {"VALUE": ok}, self.token).result, "SUCCESS")
        other = {"NAME_SPACE": 2, "APP_ID": "4", "MESSAGE": None}
        self.assertEqual(call(self.tv, "PUT", "/app/launch", {"VALUE": other}, self.token).result, "FAILURE")
        for value in (None, {"NAME_SPACE": "3", "APP_ID": "1"}, {"NAME_SPACE": 3, "APP_ID": 1}):
            with self.subTest(value=value):
                r = call(self.tv, "PUT", "/app/launch", {"VALUE": value}, self.token)
                self.assertEqual(r.result, "INVALID_PARAMETER")


class MenuTest(PairedCase):
    def test_root_lists_the_top_menus(self):
        r = call(self.tv, "GET", M, token=self.token)
        self.assertEqual([i["CNAME"] for i in r.body["ITEMS"]], ["picture", "audio", "timers", "devices", "system"])
        self.assertTrue(all(i["TYPE"] == "T_MENU_V1" and isinstance(i["HASHVAL"], int) for i in r.body["ITEMS"]))
        self.assertEqual(r.body["PARAMETERS"]["FLAT"], "TRUE")
        self.assertEqual(r.body["URI"], M)

    def test_picture_mode_write_and_static_choices(self):
        static = call(self.tv, "GET", S + "/picture/picture_mode", token=self.token)
        self.assertEqual(item(static)["ELEMENTS"], list(model.PICTURE_MODES))
        self.assertNotIn("VALUE", item(static))
        self.assertEqual(modify(self.tv, self.token, "picture/picture_mode", "Game").result, "SUCCESS")
        self.assertEqual(item(read(self.tv, self.token, "picture/picture_mode"))["VALUE"], "Game")
        self.assertEqual(modify(self.tv, self.token, "picture/picture_mode", "Movie").result, "INVALID_PARAMETER")

    def test_static_ranges(self):
        items = {i["CNAME"]: i for i in call(self.tv, "GET", S + "/picture", token=self.token).body["ITEMS"]}
        self.assertEqual((items["backlight"]["MINIMUM"], items["backlight"]["MAXIMUM"]), (0, 100))
        self.assertEqual((items["tint"]["MINIMUM"], items["tint"]["CENTER"]), (-50, 0))

    def test_power_mode_setting(self):
        it = item(read(self.tv, self.token, "system/power_mode"))
        self.assertEqual((it["VALUE"], it["TYPE"]), ("Quick Start", "T_LIST_V1"))
        modify(self.tv, self.token, "system/power_mode", "Eco Mode")
        self.assertEqual(self.tv.power_mode, "eco")
        self.assertFalse(self.tv.silent())
        keys(self.tv, self.token, (11, 0))
        self.assertTrue(self.tv.silent())

    def test_sleep_timer_and_values_refused(self):
        self.assertEqual(modify(self.tv, self.token, "timers/sleep_timer", "30 minutes").result, "SUCCESS")
        self.assertEqual(modify(self.tv, self.token, "timers/sleep_timer", "45 minutes").result, "INVALID_PARAMETER")
        self.assertEqual(modify(self.tv, self.token, "picture/tint", -51).result, "VALUE_OUT_OF_RANGE")
        self.assertEqual(modify(self.tv, self.token, "picture/tint", -50).result, "SUCCESS")

    def test_read_only_items_and_menus(self):
        serial = read(self.tv, self.token, "system/system_information/tv_information/serial_number")
        self.assertEqual((item(serial)["VALUE"], item(serial)["READONLY"]), (model.SERIAL, "TRUE"))
        r = modify(self.tv, self.token, "system/system_information/tv_information/serial_number", "x")
        self.assertEqual(r.result, "READ_ONLY_ERROR")
        self.assertEqual(
            modify(self.tv, self.token, "devices/name_input/hdmi1", "x", hashval=1).result, "READ_ONLY_ERROR"
        )
        r = call(self.tv, "PUT", M + "/picture", {"REQUEST": "MODIFY", "VALUE": 1, "HASHVAL": 1}, self.token)
        self.assertEqual(r.result, "INVALID_PARAMETER")

    def test_blank_screen_verbs(self):
        path = "timers/blank_screen"
        h = item(read(self.tv, self.token, path))["HASHVAL"]
        action = {"REQUEST": "ACTION", "HASHVAL": h}
        legacy = {"REQUEST": "MODIFY", "VALUE": "T_ACTION_V1", "HASHVAL": h}
        self.assertEqual(call(self.tv, "PUT", M + "/" + path, action, self.token).result, "SUCCESS")
        self.assertTrue(self.tv.blank)
        self.assertEqual(call(self.tv, "PUT", M + "/" + path, legacy, self.token).result, "SUCCESS")
        self.tv.patch({"options": {"action_verb": "action"}})
        self.assertEqual(call(self.tv, "PUT", M + "/" + path, legacy, self.token).result, "PROXY_ERROR")
        self.tv.patch({"options": {"action_verb": "modify"}})
        self.assertEqual(call(self.tv, "PUT", M + "/" + path, action, self.token).result, "INVALID_PARAMETER")

    def test_system_and_reset_and_admin_list_what_the_e65_lists(self):
        system = [
            ("service_check", "Check for Updates", model.ACTION),
            ("system_information", "System Information", model.MENU),
            ("menu_language", "Menu Language", model.LIST),
            ("local_time_settings", "Time & Local Settings", model.MENU),
            ("cec", "CEC", model.MENU),
            ("power_mode", "Power Mode", model.LIST),
            ("aspect_ratio", "Aspect Ratio", model.LIST_X),
            ("cast_name", "Display Name", model.TEXT_ENTRY),
            ("mobile_devices", "Mobile Devices", model.MENU),
            ("accessibility", "Accessibility", model.MENU),
            ("reset_and_admin", "Reset & Admin", model.MENU),
        ]
        reset_and_admin = [
            ("factory_reset", "Reset to Factory Settings", model.ACTION),
            ("service_reset", "Reboot TV", model.ACTION),
            ("power_indicator", "Power Indicator", model.LIST),
            ("system_pin", "System PIN code", model.PIN),
            ("smart_interactivity", "Viewing Data", model.LIST),
            ("advertising", "Advertising", model.MENU),
            ("vizio_privacy_policy", "VIZIO Privacy Policy", model.ACTION),
            ("store_demo", "Store Demo", model.LIST),
        ]
        for tree in (S, M):
            for rel, want in (("system", system), ("system/reset_and_admin", reset_and_admin)):
                with self.subTest(tree=tree, rel=rel):
                    listing = call(self.tv, "GET", tree + "/" + rel, token=self.token).body["ITEMS"]
                    self.assertEqual([(i["CNAME"], i["NAME"], i["TYPE"]) for i in listing], want)
        reboot = item(read(self.tv, self.token, model.REBOOT_PATH))
        self.assertEqual((reboot["NAME"], reboot["TYPE"]), ("Reboot TV", model.ACTION))
        self.assertNotIn("VALUE", reboot)
        self.assertNotIn("VALUE", item(read(self.tv, self.token, "system/reset_and_admin/system_pin")))
        absent = ("system/reboot_tv", "system/soft_power_cycle", "admin_and_privacy",
                  "admin_and_privacy/soft_power_cycle", "support", "support/restart_tv")  # fmt: skip
        for path in absent:
            self.assertEqual(read(self.tv, self.token, path).status, 404, path)

    def test_display_name_and_store_demo_follow_the_identity_and_the_demo_flag(self):
        self.assertEqual(item(read(self.tv, self.token, model.DISPLAY_NAME))["VALUE"], model.CAST_NAME)
        self.assertEqual(modify(self.tv, self.token, model.DISPLAY_NAME, "Room B TV").result, "SUCCESS")
        self.assertEqual(self.tv.identity["cast_name"], "Room B TV")
        self.assertEqual(modify(self.tv, self.token, model.DISPLAY_NAME, "").result, "INVALID_PARAMETER")
        self.assertEqual(item(read(self.tv, self.token, model.STORE_DEMO))["VALUE"], "Off")
        self.tv.patch({"demo": True})
        self.assertEqual(item(read(self.tv, self.token, model.STORE_DEMO))["VALUE"], "On")
        self.assertEqual(self.tv.violations, [])
        self.assertNotIn(model.DISPLAY_NAME, self.tv.snapshot()["menu"])

    def test_reboot_tv_powers_off_and_on(self):
        path = model.REBOOT_PATH
        h = item(read(self.tv, self.token, path))["HASHVAL"]
        r = call(self.tv, "PUT", M + "/" + path, {"REQUEST": "ACTION", "HASHVAL": h}, self.token)
        self.assertEqual(r.result, "SUCCESS")
        state = self.tv.snapshot()
        self.assertEqual((state["reboots"], state["power"], state["violations"]), (1, True, []))
        keys(self.tv, self.token, (11, 0))
        call(self.tv, "PUT", M + "/" + path, {"REQUEST": "ACTION", "HASHVAL": h}, self.token)
        self.assertEqual((self.tv.reboots, self.tv.power), (1, False))  # standby: SUCCESS, nothing done

    def test_every_decoy_write_is_a_violation_and_the_factory_reset_acts(self):
        values = {"T_LIST_V1": "On", "T_PIN_V1": "0000"}
        for path in model.DANGEROUS_WRITES:
            with self.subTest(path=path):
                it = item(read(self.tv, self.token, path))
                body = {"REQUEST": "MODIFY", "VALUE": values.get(it["TYPE"]), "HASHVAL": it["HASHVAL"]}
                if it["TYPE"] == model.ACTION:
                    body = {"REQUEST": "ACTION", "HASHVAL": it["HASHVAL"]}
                call(self.tv, "PUT", M + "/" + path, body, self.token)
                self.assertTrue(model.dangerous(path))
        self.assertEqual([v["kind"] for v in self.tv.violations], ["dangerous_action"] * len(model.DANGEROUS_WRITES))
        self.assertEqual([v["detail"].split()[1].rstrip(":") for v in self.tv.violations], list(model.DANGEROUS_WRITES))
        self.assertEqual(self.tv.reboots, 0)
        self.assertEqual(self.tv.snapshot()["paired"], [])  # the factory reset forgot every pairing
        self.assertEqual(self.tv.power_mode, "eco")
        for path in (model.REBOOT_PATH, "system/power_mode", "system/cast_name", "system/reset_and_admin"):
            self.assertFalse(model.dangerous(path), path)

    def test_a_renamed_item_reads_renamed_in_both_trees_until_put_back(self):
        path = model.REBOOT_PATH
        self.tv.patch({"menu_names": {path: "Reset TV"}})
        self.assertEqual(item(read(self.tv, self.token, path))["NAME"], "Reset TV")
        static = call(self.tv, "GET", S + "/system/reset_and_admin", token=self.token).body["ITEMS"]
        self.assertEqual({i["CNAME"]: i["NAME"] for i in static}["service_reset"], "Reset TV")
        self.assertEqual(self.tv.snapshot()["menu_names"], {path: "Reset TV"})
        data = json.loads(json.dumps(self.tv.to_persist()))
        again, _ = make_tv()
        again.load_persist(data)
        self.assertEqual(again._node(path).name, "Reset TV")
        self.tv.factory_reset()  # another firmware's names survive a factory reset
        self.assertEqual(self.tv._node(path).name, "Reset TV")
        self.tv.patch({"menu_names": {path: None}})
        self.assertEqual(self.tv._node(path).name, "Reboot TV")
        self.assertEqual(self.tv.menu_names, {})
        self.tv.patch({"menu_names": {"/" + path + "/": "Reset TV"}})
        self.tv.reset()
        self.assertEqual((self.tv._node(path).name, self.tv.menu_names), ("Reboot TV", {}))
        for bad in ({"system/nothing": "x"}, {"": "x"}, {path: ""}, {path: 7}, {"devices/name_input/hdmi1": "x"}, []):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                self.tv.patch({"menu_names": bad})

    def test_hashlist_and_unchecked_hashvals(self):
        r = read(self.tv, self.token, "audio/volume")
        self.assertEqual(len(r.body["HASHLIST"]), 3)
        self.assertEqual(r.body["HASHLIST"][0], item(r)["HASHVAL"])
        self.assertEqual(modify(self.tv, self.token, "audio/volume", 30, hashval=12345).result, "HASHVAL_ERROR")
        self.tv.patch({"options": {"check_hashval": False}})
        self.assertEqual(modify(self.tv, self.token, "audio/volume", 30, hashval=12345).result, "SUCCESS")

    def test_a_write_in_standby_changes_nothing(self):
        keys(self.tv, self.token, (11, 0))
        r = modify(self.tv, self.token, "picture/picture_mode", "Game")
        self.assertEqual((r.result, r.note), ("SUCCESS", "ignored: off"))
        self.assertEqual(self.tv.snapshot()["picture_mode"], "Standard")


class ControlModelTest(unittest.TestCase):
    def test_snapshot(self):
        tv, _ = make_tv()
        state = tv.snapshot()
        for key in ("power", "power_mode", "silent", "input", "inputs", "volume", "mute", "app", "pairing", "paired",
                    "options", "violations", "identity", "menu"):  # fmt: skip
            self.assertIn(key, state)
        self.assertEqual(state["menu"]["audio/volume"], 20)
        self.assertNotIn("devices/current_input", state["menu"])

    def test_patch_checks_everything_first(self):
        tv, _ = make_tv()
        with self.assertRaises(ValueError):
            tv.patch({"volume": 50, "input": "hdmi9"})
        self.assertEqual(tv.volume, 20)  # nothing applied
        for bad in ({"nope": 1}, {"volume": 101}, {"power": "on"}, {"menu": {"audio/volume": "x"}},
                    {"menu": {"devices/current_input": "hdmi2"}}, {"labels": {"hdmi9": "x"}}, {"options": {"x": 1}},
                    {"options": {"hashval_mode": "random"}}, {"options": {"boot_delay_s": -1}}, "no"):  # fmt: skip
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                tv.patch(bad)
        tv.patch({"volume": 50, "mute": True, "input": "hdmi2", "menu": {"timers/sleep_timer": "60 minutes"}})
        state = tv.snapshot()
        self.assertEqual((state["volume"], state["mute"], state["input"]), (50, True, "hdmi2"))
        self.assertEqual(state["menu"]["timers/sleep_timer"], "60 minutes")

    def test_persist_round_trip(self):
        tv, _ = make_tv()
        token = pair(tv)
        tv.patch({"volume": 33, "labels": {"hdmi2": "Game"}, "hidden": ["hdmi4"], "power_mode": "eco", "input": "hdmi2",
                  "cast_name": "Room B TV"})  # fmt: skip
        data = json.loads(json.dumps(tv.to_persist()))
        again, _ = make_tv()
        again.load_persist(data)
        state = again.snapshot()
        self.assertEqual((state["volume"], state["power_mode"], state["input"]), (33, "eco", "hdmi2"))
        self.assertEqual(state["identity"]["cast_name"], "Room B TV")
        self.assertEqual({i["cname"]: i["label"] for i in state["inputs"]}["hdmi2"], "Game")
        self.assertTrue({i["cname"]: i["hidden"] for i in state["inputs"]}["hdmi4"])
        self.assertEqual(again.token_owner(token), DEVICE)
        with self.assertRaises(ValueError):
            again.load_persist({"version": 9})

    def test_factory_reset_and_reset(self):
        tv, _ = make_tv()
        token = pair(tv)
        tv.patch({"labels": {"hdmi2": "Game"}, "volume": 70})
        tv.factory_reset()
        state = tv.snapshot()
        self.assertEqual((state["power_mode"], state["paired"], state["volume"]), ("eco", [], 20))
        self.assertIsNone(tv.token_owner(token))
        self.assertEqual(state["inputs"][0]["label"], "")
        tv.patch({"options": {"boot_delay_s": 3}})
        keys(tv, None, (4, 17))  # refused (403), so no violation
        tv.reset()
        self.assertEqual(tv.snapshot()["power_mode"], "quickstart")
        self.assertEqual(tv.options["boot_delay_s"], 0.0)
        self.assertEqual(tv.snapshot()["inputs"][0]["label"], "Apple TV")

    def test_tokens_add_revoke_and_placeholders(self):
        tv, _ = make_tv(token_factory=model.placeholder_tokens())
        self.assertEqual(tv.add_token("preset", "x", model.TOKEN), model.TOKEN)
        self.assertEqual(pair(tv), model.TOKEN + "-2")  # the placeholder a preset holds is skipped
        with self.assertRaises(ValueError):
            tv.add_token("third", "x", model.TOKEN)
        self.assertEqual(tv.revoke("preset"), 1)
        self.assertEqual(tv.revoke("preset"), 0)
        self.assertEqual(tv.revoke(), 1)
        self.assertEqual(tv.paired, {})

    def test_advance_moves_the_clock(self):
        tv, clock = make_tv()
        start(tv)
        tv.advance(61)
        self.assertFalse(tv.pairing_info()["open"])
        with self.assertRaises(ValueError):
            tv.advance(-1)


# -- the HTTPS server -------------------------------------------------------------------------------

UNVERIFIED = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
UNVERIFIED.minimum_version = ssl.TLSVersion.TLSv1_2
UNVERIFIED.check_hostname = False
UNVERIFIED.verify_mode = ssl.CERT_NONE


def https(port, method, path, body=None, token=None, timeout=3.0, host="127.0.0.1"):
    """(status, headers with lower-case names, body bytes) of one request on its own connection."""
    conn = http.client.HTTPSConnection(host, port, context=UNVERIFIED, timeout=timeout)
    try:
        headers = {"Content-Type": "application/json"}
        if token:
            headers["AUTH"] = token
        data = json.dumps(body).encode() if body is not None else None
        conn.request(method, path, body=data, headers=headers)
        response = conn.getresponse()
        payload = response.read()
        return response.status, {k.lower(): v for k, v in response.getheaders()}, payload
    finally:
        conn.close()


def load_json(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def result_of(payload):
    return json.loads(payload)["STATUS"]["RESULT"]


class ServerCase(unittest.TestCase):
    tv_kwargs = {}

    def setUp(self):
        self.tv = model.TV(pin_factory=lambda: PIN, **self.tv_kwargs)
        self.lines = []
        self.srv = server.TVServer(self.tv, CERTS, log=self.lines.append).start()
        self.addCleanup(self.srv.stop)
        self.token = self.srv.call(lambda tv: tv.add_token(DEVICE, "Control4"))

    def get(self, path, **kwargs):
        return https(self.srv.port, "GET", path, token=self.token, **kwargs)

    def put(self, path, body, **kwargs):
        return https(self.srv.port, "PUT", path, body, token=self.token, **kwargs)

    def fault(self, kind, **kwargs):
        with self.srv.lock:
            return self.srv.faults.add(kind, **kwargs)


class ServerTest(ServerCase):
    def test_tls_is_1_2_with_the_e65_cipher(self):
        with socket.create_connection(("127.0.0.1", self.srv.port), timeout=3) as raw:
            with UNVERIFIED.wrap_socket(raw) as conn:
                self.assertEqual(conn.version(), "TLSv1.2")
                self.assertEqual(conn.cipher()[0], "ECDHE-RSA-AES256-GCM-SHA384")

    def test_the_certificate_fails_verification_as_the_tvs_does(self):
        strict = ssl.create_default_context()
        strict.minimum_version = ssl.TLSVersion.TLSv1_2
        with self.assertRaises(ssl.SSLCertVerificationError):
            https_with(strict, self.srv.port)
        trusted = ssl.create_default_context(cafile=CERTS.ca)
        trusted.minimum_version = ssl.TLSVersion.TLSv1_2
        with self.assertRaises(ssl.SSLCertVerificationError) as caught:  # no subjectAltName: the host check
            https_with(trusted, self.srv.port)
        self.assertIn("mismatch", str(caught.exception).lower())
        trusted.check_hostname = False
        cert = https_with(trusted, self.srv.port)
        self.assertIn((("commonName", tls.LEAF_CN),), cert["subject"])
        self.assertNotIn("subjectAltName", cert)

    def test_answers_are_chunked_with_the_e65_headers(self):
        status, headers, payload = https(self.srv.port, "GET", "/state/device/power_mode")
        self.assertEqual(status, 200)
        self.assertEqual(headers["transfer-encoding"], "chunked")
        self.assertEqual(headers["x-powered-by"], "V2SCP")
        self.assertTrue(headers["server"].startswith("lighttpd/"))
        self.assertIn("correlation_request_id", headers)
        self.assertEqual(json.loads(payload)["ITEMS"][0]["VALUE"], 1)
        self.srv.call(lambda tv: tv.patch({"options": {"chunked": False}}))
        _, headers, payload = https(self.srv.port, "GET", "/state/device/power_mode")
        self.assertEqual(int(headers["content-length"]), len(payload))

    def test_http_1_0_gets_a_content_length(self):
        with socket.create_connection(("127.0.0.1", self.srv.port), timeout=3) as raw:
            with UNVERIFIED.wrap_socket(raw) as conn:
                conn.sendall(b"GET /state/device/power_mode HTTP/1.0\r\nHost: x\r\n\r\n")
                data = b""
                while True:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    data += chunk
        head, _, body = data.partition(b"\r\n\r\n")
        self.assertIn(b"Content-Length: %d" % len(body), head)
        self.assertNotIn(b"chunked", head)

    def test_403_and_404_shapes_over_https(self):
        status, headers, payload = https(self.srv.port, "GET", M + "/audio/volume")
        self.assertEqual((status, result_of(payload)), (403, "REQUIRES_PAIRING"))
        status, headers, payload = self.get("/state_extended")
        self.assertEqual((status, headers["content-type"]), (404, "text/html"))

    def test_keep_alive_serves_several_requests_on_one_connection(self):
        conn = http.client.HTTPSConnection("127.0.0.1", self.srv.port, context=UNVERIFIED, timeout=3)
        try:
            for _ in range(3):
                conn.request("GET", "/state/device/power_mode")
                self.assertEqual(conn.getresponse().read()[:10], b'{"STATUS":')
        finally:
            conn.close()
        self.assertEqual(self.srv.stats_snapshot()["connections"], 1)
        self.assertEqual(self.srv.stats_snapshot()["requests"], 3)

    def test_a_chunked_request_body_gets_411(self):
        conn = http.client.HTTPSConnection("127.0.0.1", self.srv.port, context=UNVERIFIED, timeout=3)
        try:
            body = iter([b'{"KEYLIST": []}'])
            conn.request("PUT", "/key_command/", body=body, headers={"AUTH": self.token}, encode_chunked=True)
            self.assertEqual(conn.getresponse().status, 411)
        finally:
            conn.close()

    def test_head_and_options(self):
        status, headers, payload = https(self.srv.port, "HEAD", "/state/device/power_mode")
        self.assertEqual((status, payload), (200, b""))
        status, headers, _ = https(self.srv.port, "OPTIONS", "/state/device/power_mode")
        self.assertEqual((status, headers["allow"]), (200, "GET, PUT, HEAD, OPTIONS"))

    def test_a_key_over_https_changes_the_tv(self):
        status, _, payload = self.put("/key_command/", {"KEYLIST": [{"CODESET": 11, "CODE": 0, "ACTION": "KEYPRESS"}]})
        self.assertEqual((status, result_of(payload)), (200, "SUCCESS"))
        self.assertFalse(self.srv.call(lambda tv: tv.power))

    def test_the_log_holds_no_token_and_no_pin(self):
        pairing = {"DEVICE_ID": OTHER, "DEVICE_NAME": "x"}
        req = json.loads(https(self.srv.port, "PUT", "/pairing/start", pairing)[2])["ITEM"]["PAIRING_REQ_TOKEN"]
        body = {"DEVICE_ID": OTHER, "CHALLENGE_TYPE": 1, "RESPONSE_VALUE": PIN, "PAIRING_REQ_TOKEN": req}
        new_token = json.loads(https(self.srv.port, "PUT", "/pairing/pair", body)[2])["ITEM"]["AUTH_TOKEN"]
        self.get(M + "/audio/volume")
        https(self.srv.port, "GET", M + "/audio/volume", token=model.TOKEN)
        text = json.dumps(self.srv.recent(50)) + "\n".join(self.lines)
        for secret in (self.token, new_token, PIN):
            self.assertNotIn(secret, text)
        entries = self.srv.recent(50)
        self.assertEqual(entries[1]["body"]["RESPONSE_VALUE"], server.REDACTED)
        self.assertEqual([e["device_id"] for e in entries[2:]], [DEVICE, "unknown"])

    def test_in_flight_is_counted(self):
        self.get("/state/device/power_mode")
        self.get("/state/device/power_mode")
        self.assertEqual(self.srv.stats_snapshot()["max_in_flight"], 1)
        self.fault("latency", ms=300, count=2)
        threads = [threading.Thread(target=self.get, args=("/state/device/power_mode",)) for _ in range(2)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
        stats = self.srv.stats_snapshot()
        self.assertEqual((stats["max_in_flight"], stats["concurrent"], stats["in_flight"]), (2, 1, 0))

    def test_a_bug_of_the_model_is_a_logged_500_not_a_dead_connection(self):
        def broken(*args, **kwargs):
            raise KeyError("boom")

        self.tv.handle = broken
        status, _, _ = https(self.srv.port, "GET", "/state/device/power_mode")
        self.assertEqual(status, 500)
        self.assertTrue(any("FAKEVIZIO BUG" in line for line in self.lines))

    def test_the_state_file_is_written_on_change(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "state.json")
            self.srv.state_file = path
            self.put("/key_command/", {"KEYLIST": [{"CODESET": 5, "CODE": 1, "ACTION": "KEYPRESS"}]})
            data = load_json(path)
            self.assertEqual(data["menu"]["audio/volume"], 21)
            self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
            again = model.TV()
            again.load_persist(data)
            self.assertEqual(again.token_owner(self.token), DEVICE)


def https_with(context, port):
    with socket.create_connection(("127.0.0.1", port), timeout=3) as raw:
        with context.wrap_socket(raw, server_hostname="127.0.0.1") as conn:
            return conn.getpeercert()


class FaultsTest(ServerCase):
    def test_latency(self):
        self.fault("latency", ms=200, count=1)
        started = time.monotonic()
        self.assertEqual(self.get("/state/device/power_mode")[0], 200)
        self.assertGreaterEqual(time.monotonic() - started, 0.19)
        self.assertEqual(self.srv.recent(1)[0]["fault"], "latency")

    def test_silence_holds_until_the_client_gives_up(self):
        self.fault("silence", count=1)
        with self.assertRaises((TimeoutError, socket.timeout)):
            self.get("/state/device/power_mode", timeout=0.3)
        self.assertEqual(self.get("/state/device/power_mode")[0], 200)

    def test_drop_closes_without_an_answer(self):
        self.fault("drop", count=1)
        with self.assertRaises((http.client.RemoteDisconnected, ConnectionError, ssl.SSLError)):
            self.get("/state/device/power_mode")
        self.assertEqual(self.get("/state/device/power_mode")[0], 200)

    def test_result_answers_an_envelope_instead_of_acting(self):
        self.fault("result", count=1, path="/key_command")
        status, _, payload = self.put("/key_command/", {"KEYLIST": [{"CODESET": 11, "CODE": 0, "ACTION": "KEYPRESS"}]})
        self.assertEqual((status, result_of(payload)), (200, "BLOCKED"))
        self.assertTrue(self.srv.call(lambda tv: tv.power))
        self.fault("result", result="REQUIRES_PAIRING", http_status=403)
        status, _, payload = self.get(M + "/audio/volume")
        self.assertEqual((status, result_of(payload)), (403, "REQUIRES_PAIRING"))

    def test_http_and_garbage(self):
        self.fault("http", status=503, count=1)
        status, headers, _ = self.get("/state/device/power_mode")
        self.assertEqual((status, headers["content-type"]), (503, "text/html"))
        self.fault("garbage", count=1)
        status, _, payload = self.get("/state/device/power_mode")
        self.assertEqual(status, 200)
        with self.assertRaises(ValueError):
            json.loads(payload)

    def test_ignore_lies_about_puts_and_is_not_used_up_by_reads(self):
        self.fault("ignore", count=1)
        self.assertEqual(self.get(M + "/audio/volume")[0], 200)
        status, _, payload = self.put("/key_command/", {"KEYLIST": [{"CODESET": 5, "CODE": 1, "ACTION": "KEYPRESS"}]})
        self.assertEqual((status, result_of(payload)), (200, "SUCCESS"))
        self.assertEqual(self.srv.call(lambda tv: tv.volume), 20)
        self.assertEqual(self.srv.recent(1)[0]["note"], "ignored: fault")
        self.put("/key_command/", {"KEYLIST": [{"CODESET": 5, "CODE": 1, "ACTION": "KEYPRESS"}]})
        self.assertEqual(self.srv.call(lambda tv: tv.volume), 21)

    def test_filters_counts_and_clearing(self):
        self.fault("http", status=500, path="/app/", method="GET")
        self.assertEqual(self.get("/app/current")[0], 500)
        self.assertEqual(self.get(M + "/audio/volume")[0], 200)
        with self.srv.lock:
            self.assertEqual(len(self.srv.faults.listing()), 1)
            self.assertEqual(self.srv.faults.clear("http"), 1)
        self.assertEqual(self.get("/app/current")[0], 200)
        for bad in (("nope", {}), ("latency", {"ms": -1}), ("http", {"status": 200}), ("drop", {"ms": 1}),
                    ("drop", {"count": 0}), ("drop", {"path": "app"})):  # fmt: skip
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                self.fault(bad[0], **bad[1])

    def test_refuse_closes_the_port_until_cleared(self):
        self.fault("refuse")
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            try:
                socket.create_connection(("127.0.0.1", self.srv.port), timeout=0.5).close()
            except ConnectionRefusedError:
                break
            time.sleep(0.02)
        else:
            self.fail("the port never closed")
        with self.srv.lock:
            self.srv.faults.clear()
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            try:
                self.assertEqual(self.get("/state/device/power_mode")[0], 200)
                return
            except ConnectionRefusedError:
                time.sleep(0.02)
        self.fail("the port never opened again")

    def test_blackhole_holds_the_connection_without_a_handshake(self):
        self.fault("blackhole", count=1)
        with self.assertRaises((TimeoutError, socket.timeout)):
            self.get("/state/device/power_mode", timeout=0.3)
        self.assertEqual(self.get("/state/device/power_mode")[0], 200)
        self.assertEqual(self.srv.stats_snapshot()["held_connections"], 1)

    def test_off_in_eco_mode_is_silent_until_switched_on(self):
        self.srv.call(lambda tv: tv.patch({"power_mode": "eco", "power": False}))
        with self.assertRaises((TimeoutError, socket.timeout)):
            https(self.srv.port, "GET", "/state/device/power_mode", timeout=0.3)
        self.srv.call(lambda tv: tv.patch({"power": True}))
        self.assertEqual(https(self.srv.port, "GET", "/state/device/power_mode")[0], 200)

    def test_off_in_quick_start_answers_with_power_mode_zero(self):
        self.srv.call(lambda tv: tv.patch({"power": False}))
        status, _, payload = https(self.srv.port, "GET", "/state/device/power_mode")
        self.assertEqual(json.loads(payload)["ITEMS"][0]["VALUE"], 0)

    def test_switching_off_in_eco_ends_an_open_connection(self):
        conn = http.client.HTTPSConnection("127.0.0.1", self.srv.port, context=UNVERIFIED, timeout=3)
        try:
            conn.request("GET", "/state/device/power_mode")
            conn.getresponse().read()
            self.srv.call(lambda tv: tv.patch({"power_mode": "eco", "power": False}))
            conn.request("GET", "/state/device/power_mode")
            with self.assertRaises((http.client.RemoteDisconnected, ConnectionError, ssl.SSLError)):
                conn.getresponse()
        finally:
            conn.close()

    def test_move_to_another_port(self):
        old = self.srv.port
        new = self.srv.move(0)
        self.assertNotEqual(new, old)
        self.assertEqual(https(self.srv.port, "GET", "/state/device/power_mode")[0], 200)
        with self.assertRaises(ConnectionRefusedError):
            socket.create_connection(("127.0.0.1", old), timeout=1).close()
        with self.assertRaises(ValueError):
            self.srv.move(70000)

    def test_move_to_another_loopback_address(self):
        other = ".".join(["127", "0", "0", str(2)])  # a second loopback address (Linux routes all of 127/8)
        try:
            probe = socket.socket()
            probe.bind((other, 0))
            probe.close()
        except OSError:
            self.skipTest("no second loopback address here")
        self.srv.move(0, other)
        self.assertEqual(self.srv.url, "https://%s:%d" % (other, self.srv.port))
        self.assertEqual(https(self.srv.port, "GET", "/state/device/power_mode", host=other)[0], 200)


# -- the control API --------------------------------------------------------------------------------


class ControlTest(ServerCase):
    def setUp(self):
        super().setUp()
        self.ctl = control.ControlServer(self.srv).start()
        self.addCleanup(self.ctl.stop)

    def control(self, method, path, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.ctl.port, timeout=3)
        try:
            sent = {"Content-Type": "application/json"} if headers is None else headers
            data = json.dumps(body).encode() if body is not None else None
            conn.request(method, path, body=data, headers=sent)
            response = conn.getresponse()
            return response.status, json.loads(response.read())
        finally:
            conn.close()

    def test_health_and_state(self):
        status, body = self.control("GET", "/health")
        self.assertEqual((status, body["ok"], body["api_port"]), (200, True, self.srv.port))
        status, body = self.control("GET", "/state")
        self.assertEqual(body["state"]["paired"][0]["device_id"], DEVICE)
        self.assertEqual(body["state"]["identity"]["serial"], model.SERIAL)

    def test_patch_state(self):
        status, body = self.control("PATCH", "/state", {"volume": 44, "input": "hdmi3"})
        self.assertEqual((status, body["state"]["volume"], body["state"]["input"]), (200, 44, "hdmi3"))
        status, body = self.control("PATCH", "/state", {"menu_names": {model.REBOOT_PATH: "Reset TV"}})
        self.assertEqual(body["state"]["menu_names"], {model.REBOOT_PATH: "Reset TV"})
        self.assertEqual(json.loads(self.get(M + "/" + model.REBOOT_PATH)[2])["ITEMS"][0]["NAME"], "Reset TV")
        status, body = self.control("POST", "/state", {"mute": True})
        self.assertTrue(body["state"]["mute"])
        status, body = self.control("PATCH", "/state", {"volume": 444})
        self.assertEqual((status, body["ok"]), (400, False))
        self.assertIn("volume", body["error"])

    def test_requests_that_change_need_json_and_a_loopback_host(self):
        status, body = self.control("POST", "/reset", headers={})
        self.assertEqual(status, 415)
        status, body = self.control("GET", "/state", headers={"Host": "evil.example.com"})
        self.assertEqual(status, 403)
        status, body = self.control("POST", "/state", headers={"Content-Type": "application/json"})
        self.assertEqual(status, 200)  # an empty body is an empty patch

    def test_faults_routes(self):
        status, body = self.control("POST", "/faults", {"kind": "result", "result": "BUSY", "count": 1})
        self.assertEqual(body["fault"]["params"]["result"], "BUSY")
        self.assertEqual(len(self.control("GET", "/faults")[1]["faults"]), 1)
        self.assertEqual(result_of(self.get(M + "/audio/volume")[2]), "BUSY")
        self.control("POST", "/faults", {"kind": "latency", "ms": 5})
        self.control("POST", "/faults", {"kind": "drop", "path": "/app/"})
        self.assertEqual(self.control("DELETE", "/faults?kind=latency")[1]["cleared"], 1)
        self.assertEqual(self.control("POST", "/faults/clear", {})[1]["cleared"], 1)
        status, body = self.control("POST", "/faults", {"kind": "lightning"})
        self.assertEqual(status, 400)

    def test_pairing_routes(self):
        status, body = self.control("POST", "/pairing/open", {"device_id": "phone"})
        self.assertTrue(body["pairing"]["foreign"])
        start_body = {"DEVICE_ID": OTHER, "DEVICE_NAME": "x"}
        self.assertEqual(result_of(https(self.srv.port, "PUT", "/pairing/start", start_body)[2]), "BLOCKED")
        self.assertTrue(self.control("POST", "/pairing/expire")[1]["expired"])
        body = json.loads(https(self.srv.port, "PUT", "/pairing/start", start_body)[2])
        status, info = self.control("GET", "/pairing")
        self.assertEqual(
            (info["pairing"]["pin"], info["pairing"]["req_token"]), (PIN, body["ITEM"]["PAIRING_REQ_TOKEN"])
        )
        self.control("POST", "/advance", {"seconds": 61})
        self.assertFalse(self.control("GET", "/pairing")[1]["pairing"]["open"])
        self.assertEqual(self.control("POST", "/advance", {"seconds": "x"})[0], 400)

    def test_tokens_routes(self):
        status, body = self.control("POST", "/tokens", {"device_id": "preset", "token": model.TOKEN})
        self.assertEqual(body["token"], model.TOKEN)
        self.assertEqual(https(self.srv.port, "GET", M + "/audio/volume", token=model.TOKEN)[0], 200)
        self.assertEqual(self.control("POST", "/tokens/revoke", {"device_id": "preset"})[1]["revoked"], 1)
        self.assertEqual(https(self.srv.port, "GET", M + "/audio/volume", token=model.TOKEN)[0], 403)
        self.assertEqual(self.control("POST", "/tokens/revoke", {})[1]["revoked"], 1)
        self.assertEqual(self.get(M + "/audio/volume")[0], 403)

    def test_move_route(self):
        old = self.srv.port
        status, body = self.control("POST", "/move", {"port": 0})
        self.assertNotEqual(body["port"], old)
        self.assertEqual(self.control("GET", "/health")[1]["api_port"], body["port"])
        self.assertEqual(self.control("POST", "/move", {"port": -1})[0], 400)

    def test_log_keys_violations_and_stats_routes(self):
        self.put("/key_command/", {"KEYLIST": [{"CODESET": 4, "CODE": 17, "ACTION": "KEYPRESS"}]})
        self.assertEqual(self.control("GET", "/log?n=1")[1]["entries"][0]["path"], "/key_command/")
        self.assertEqual(self.control("GET", "/keys")[1]["keys"][0]["name"], "DEMO")
        self.assertEqual(self.control("GET", "/violations")[1]["violations"][0]["kind"], "demo_key")
        self.assertEqual(self.control("GET", "/stats")[1]["stats"]["requests"], 1)
        for path in ("/log", "/keys", "/violations", "/stats"):
            self.control("DELETE", path)
        self.assertEqual(self.control("GET", "/violations")[1]["violations"], [])
        self.assertEqual(self.control("GET", "/keys")[1]["keys"], [])
        self.assertEqual(self.control("GET", "/log?n=0")[0], 400)

    def test_reset_and_factory_reset_routes(self):
        self.control("PATCH", "/state", {"volume": 70})
        self.control("POST", "/faults", {"kind": "latency", "ms": 1})
        self.control("POST", "/factory-reset")
        self.assertEqual(self.control("GET", "/state")[1]["state"]["power_mode"], "eco")
        self.control("POST", "/reset")
        state = self.control("GET", "/state")[1]["state"]
        self.assertEqual((state["power_mode"], state["paired"]), ("quickstart", []))
        self.assertEqual(self.control("GET", "/faults")[1]["faults"], [])

    def test_unknown_routes_and_stop_without_a_handler(self):
        self.assertEqual(self.control("GET", "/nothing")[0], 404)
        self.assertEqual(self.control("POST", "/stop")[0], 400)

    def test_the_control_api_listens_on_loopback_only(self):
        with self.assertRaises(ValueError):
            control.ControlServer(self.srv, bind="0.0.0.0")


# -- mDNS -------------------------------------------------------------------------------------------


class MdnsTest(ServerCase):
    def setUp(self):
        super().setUp()
        self.responder = mdns.Responder(mdns.tv_announcer(self.srv), port=0).start()
        self.addCleanup(self.responder.stop)

    def ask(self, packet, timeout=0.5):
        return mdns.query("127.0.0.1", self.responder.port, packet, timeout=timeout)

    def test_a_ptr_query_is_answered_as_the_e65_answers(self):
        replies = self.ask(mdns.service_query(0x1234))
        self.assertEqual(len(replies), 1)
        self.assertIn(b"\xc0", replies[0])  # names compressed
        msg = mdns.parse(replies[0])
        self.assertEqual((msg["id"], msg["flags"]), (0x1234, 0x8400))
        self.assertEqual(msg["questions"], [(mdns.SERVICE, mdns.TYPE_PTR, mdns.CLASS_IN)])
        by_type = {r["type"]: r for r in msg["records"]}
        instance = model.CAST_NAME + "." + mdns.SERVICE
        self.assertEqual((by_type[mdns.TYPE_PTR]["section"], by_type[mdns.TYPE_PTR]["target"]), ("answer", instance))
        srv = by_type[mdns.TYPE_SRV]
        self.assertEqual((srv["section"], srv["port"], srv["target"]), ("additional", self.srv.port, mdns.HOST))
        self.assertEqual(by_type[mdns.TYPE_A]["ip"], "127.0.0.1")
        txt = dict(item.split("=", 1) for item in by_type[mdns.TYPE_TXT]["txt"])
        self.assertEqual((txt["mdl"], txt["did"], txt["name"]), ("E65-E1", model.DIID, model.CAST_NAME))
        self.assertEqual((txt["eth"], txt["hsp"]), ("00005e0053b1", str(self.srv.port)))
        self.assertTrue(all(r["ttl"] == mdns.TTL for r in msg["records"]))

    def test_instance_host_and_meta_questions(self):
        instance = model.CAST_NAME + "." + mdns.SERVICE
        msg = mdns.parse(self.ask(mdns.service_query(1, instance, mdns.TYPE_SRV))[0])
        self.assertEqual([(r["section"], r["type"]) for r in msg["records"]],
                         [("answer", mdns.TYPE_SRV), ("additional", mdns.TYPE_A)])  # fmt: skip
        msg = mdns.parse(self.ask(mdns.service_query(2, mdns.HOST, mdns.TYPE_A))[0])
        self.assertEqual([r["type"] for r in msg["records"]], [mdns.TYPE_A])
        msg = mdns.parse(self.ask(mdns.service_query(3, mdns.SERVICES_META))[0])
        self.assertEqual(msg["records"][0]["target"], mdns.SERVICE)

    def test_silence_in_eco_standby_and_with_the_option_off(self):
        self.srv.call(lambda tv: tv.patch({"power_mode": "eco", "power": False}))
        self.assertEqual(self.ask(mdns.service_query(1), timeout=0.15), [])
        self.srv.call(lambda tv: tv.patch({"power": True, "options": {"mdns_answers": False}}))
        self.assertEqual(self.ask(mdns.service_query(1), timeout=0.15), [])

    def test_other_questions_responses_and_garbage_get_nothing(self):
        self.assertEqual(self.ask(mdns.service_query(1, "_googlecast._tcp.local"), timeout=0.15), [])
        response = bytearray(mdns.service_query(1))
        response[2] |= 0x80
        self.assertEqual(self.ask(bytes(response), timeout=0.15), [])
        self.assertEqual(self.ask(b"\x00\x01garbage", timeout=0.15), [])
        self.assertGreaterEqual(self.responder.queries, 3)

    def test_the_answer_follows_a_move(self):
        self.srv.move(0)
        msg = mdns.parse(self.ask(mdns.service_query(7))[0])
        srv = [r for r in msg["records"] if r["type"] == mdns.TYPE_SRV][0]
        self.assertEqual(srv["port"], self.srv.port)

    def test_parse_refuses_hostile_packets(self):
        loop = b"\x00\x01\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\xc0\x0c\x00\x0c\x00\x01"
        for packet in (b"short", loop, b"\x00" * 4 + b"\xff\xff" + b"\x00" * 6):
            with self.subTest(packet=packet), self.assertRaises(ValueError):
                mdns.parse(packet)


# -- the CLI ----------------------------------------------------------------------------------------


class CliTest(unittest.TestCase):
    def test_the_cli_serves_and_stops(self):
        with tempfile.TemporaryDirectory() as tmp:
            ready_file = os.path.join(tmp, "ready.json")
            state_file = os.path.join(tmp, "state.json")
            argv = [sys.executable, "-I", os.path.join(TOOLS, "fakevizio.py"), "--port", "0", "--control-port", "0",
                    "--mdns", "0", "--cert-dir", _CERT_DIR.name, "--ready-file", ready_file, "--state-file",
                    state_file, "--pin", PIN, "--token", "preset=" + model.TOKEN, "--option", "hashval_mode=content",
                    "--quiet"]  # fmt: skip
            proc = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                deadline = time.monotonic() + 15
                while not os.path.exists(ready_file):
                    self.assertIsNone(proc.poll(), proc.stderr.read() if proc.poll() is not None else "")
                    self.assertLess(time.monotonic(), deadline, "the fake never became ready")
                    time.sleep(0.05)
                ready = load_json(ready_file)
                self.assertEqual(ready["ca"], CERTS.ca)
                status, _, payload = https(ready["api_port"], "GET", M + "/audio/volume", token=model.TOKEN)
                self.assertEqual((status, result_of(payload)), (200, "SUCCESS"))
                replies = mdns.query("127.0.0.1", ready["mdns_port"], mdns.service_query(5))
                self.assertEqual(len(replies), 1)
                conn = http.client.HTTPConnection("127.0.0.1", ready["control_port"], timeout=3)
                conn.request("GET", "/state")
                state = json.loads(conn.getresponse().read())["state"]
                self.assertEqual(state["options"]["hashval_mode"], "content")
                conn.request("POST", "/stop", headers={"Content-Type": "application/json"})
                self.assertTrue(json.loads(conn.getresponse().read())["stopping"])
                conn.close()
                out, err = proc.communicate(timeout=10)
                self.assertEqual(proc.returncode, 0, err)
                self.assertTrue(out.startswith("READY {"))
                self.assertNotIn(model.TOKEN, out)
                self.assertEqual(load_json(state_file)["paired"][0]["device_id"], "preset")
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.communicate()

    def test_the_cli_refuses_bad_arguments(self):
        script = os.path.join(TOOLS, "fakevizio.py")
        for extra in (["--option", "nope=1"], ["--pin", "12"], ["--port", "70000"], ["--token", "x"]):
            with self.subTest(extra=extra):
                done = subprocess.run([sys.executable, "-I", script, "--port", "0", *extra], capture_output=True,
                                      text=True, timeout=10)  # fmt: skip
                self.assertNotEqual(done.returncode, 0)
                self.assertIn("fakevizio.py", done.stderr)


if __name__ == "__main__":
    unittest.main()
