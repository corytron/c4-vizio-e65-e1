"""The fake TV's control API: plain HTTP with JSON on 127.0.0.1 (docs/smartcast-client-design.md §2.4).

Specs and the e2e harness read and change the fake through it, as the TV's remote, its menu, its owner
or a broken network would. Every answer is a JSON object with "ok" (true, or false with "error" and HTTP
400 or 404). A request that changes anything (POST, PATCH, DELETE) must say Content-Type:
application/json, even with no body, and every request must name a loopback Host: a web page the VM's
browser opens cannot reach it (no CORS, no DNS rebinding). It listens on loopback only.

  GET    /health                  {"ok", "api_port", "api_url", "mdns_port"}
  GET    /state                   the TV (model.TV.snapshot()): power, power_mode, silent, booting_s,
                                  input, input_value, pending_input, inputs, volume, mute, app,
                                  picture_mode, menu, menu_names, pairing, paired (with tokens), options,
                                  demo, blank, keys (count), violations, identity
  PATCH  /state  (or POST)        change it (model.TV.patch): {"power": false, "power_mode": "eco",
                                  "input": "hdmi2", "volume": 30, "mute": true, "app": {...} | null,
                                  "labels": {"hdmi2": "Blu-ray"}, "hidden": ["hdmi3"], "picture_mode":
                                  "Game", "menu": {"timers/sleep_timer": "30 minutes"}, "menu_names":
                                  {"system/reset_and_admin/service_reset": "Reset TV"} (null: the set's own
                                  name), "cast_name": ..., "serial", "diid", "model", "firmware",
                                  "api_version", "demo", "blank", "options": {...}}; answers the new state
  GET    /pairing                 the session: open, pin, device_id, device_name, req_token,
                                  expires_in_s, attempts, foreign, woke, lockout_s
  POST   /pairing/open            {"device_id", "device_name"}: another app's pairing (starts get BLOCKED)
  POST   /pairing/expire          the PIN times out now
  POST   /tokens                  {"device_id", "device_name"?, "token"?}: pair without a PIN; {"token"}
  POST   /tokens/revoke           {"device_id"} or {} for all: the token(s) answer 403 from now on
  POST   /factory-reset           pairings gone, Eco Mode, labels and settings back to defaults
  POST   /reset                   the fake as its arguments made it (the state file is not read again):
                                  state, pairings, faults, log, keys, violations and stats
  POST   /advance                 {"seconds": N}: the TV's clock moves on (PIN expiry, boot, input delay)
  GET    /faults                  {"faults": [...]}
  POST   /faults                  {"kind", "count"?, "path"?, "method"?, ...params}: {"fault": {...}}
  DELETE /faults[?kind=K|?id=N]   clear all, one kind or one fault; {"cleared": n}
  POST   /faults/clear            the same with {"kind"?, "id"?} in the body
  POST   /move                    {"port": 0, "bind"?}: the TV at a new address; {"port", "api_url"}
  GET    /log[?n=50]              the last requests {"entries": [...]}; DELETE /log empties it
  GET    /keys[?n=200]            the key presses received {"keys": [...]}; DELETE /keys empties it
  GET    /violations              {"violations": [...]}; DELETE /violations empties it
  GET    /stats                   {"requests", "connections", "held_connections", "tls_failures",
                                  "max_in_flight", "concurrent", "in_flight"}; DELETE /stats resets it
  POST   /stop                    stops the fake (the CLI's on_stop)

API:
  ControlServer(tv_server, *, port=0, bind="127.0.0.1", mdns=None, on_stop=None)
    .start() .stop() .port .url
"""

import ipaddress
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

MAX_BODY = 1 << 16
LOOPBACK_HOSTS = ("localhost",)


class _Error(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


def _loopback(host):
    if host in LOOPBACK_HOSTS:
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def _int_arg(query, name, default):
    try:
        value = int(query.get(name, [default])[0])
    except (TypeError, ValueError):
        raise _Error(400, "%s is a whole number" % name) from None
    if value < 1:
        raise _Error(400, "%s is a whole number from 1" % name)
    return value


class _Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "fakevizio-control"
    sys_version = ""

    def log_message(self, format, *args):
        pass

    def do_GET(self):
        self._dispatch()

    do_POST = do_PATCH = do_DELETE = do_PUT = do_GET

    def _reply(self, status, body):
        payload = json.dumps(body, sort_keys=True).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(payload)

    def _body(self):
        length = self.headers.get("Content-Length")
        if not length:
            return {}
        try:
            n = int(length)
        except ValueError:
            raise _Error(400, "bad Content-Length") from None
        if n < 0 or n > MAX_BODY:
            raise _Error(400, "a body is at most %d bytes" % MAX_BODY)
        raw = self.rfile.read(n)
        if not raw.strip():
            return {}
        try:
            data = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, ValueError):
            raise _Error(400, "the body is not JSON") from None
        if not isinstance(data, dict):
            raise _Error(400, "the body is a JSON object")
        return data

    def _check(self):
        host = (self.headers.get("Host") or "").strip()
        name = host.rsplit(":", 1)[0].strip("[]") if host else ""
        if not _loopback(name):
            raise _Error(403, "the control API answers only a loopback Host")
        if self.command in ("POST", "PATCH", "DELETE", "PUT"):
            ctype = (self.headers.get("Content-Type") or "").split(";", 1)[0].strip().lower()
            if ctype != "application/json":
                raise _Error(415, "send Content-Type: application/json")

    def _dispatch(self):
        try:
            self._check()
            parts = urlsplit(self.path)
            query = parse_qs(parts.query)
            body = self._body() if self.command in ("POST", "PATCH", "DELETE", "PUT") else {}
            route = self.server.control.ROUTES.get((self.command, parts.path.rstrip("/") or "/"))
            if route is None:
                raise _Error(404, "no %s %s" % (self.command, parts.path))
            result = getattr(self.server.control, route)(body, query)
            self.server.control.after()
            answer = {"ok": True}
            answer.update(result or {})
            self._reply(200, answer)
        except _Error as error:
            self._reply(error.status, {"ok": False, "error": str(error)})
        except (ValueError, OSError) as error:
            self._reply(400, {"ok": False, "error": str(error)})
        except Exception as error:  # a bug of the fake: say so rather than drop the connection
            self._reply(500, {"ok": False, "error": "%s: %s" % (error.__class__.__name__, error)})


class _HTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class ControlServer:
    """The control API of one TVServer (see the module's text)."""

    ROUTES = {
        ("GET", "/health"): "health",
        ("GET", "/state"): "state",
        ("PATCH", "/state"): "patch",
        ("POST", "/state"): "patch",
        ("GET", "/pairing"): "pairing",
        ("POST", "/pairing/open"): "pairing_open",
        ("POST", "/pairing/expire"): "pairing_expire",
        ("POST", "/tokens"): "token_add",
        ("POST", "/tokens/revoke"): "token_revoke",
        ("POST", "/factory-reset"): "factory_reset",
        ("POST", "/reset"): "reset",
        ("POST", "/advance"): "advance",
        ("GET", "/faults"): "faults",
        ("POST", "/faults"): "fault_add",
        ("DELETE", "/faults"): "fault_clear",
        ("POST", "/faults/clear"): "fault_clear",
        ("POST", "/move"): "move",
        ("GET", "/log"): "log",
        ("DELETE", "/log"): "log_clear",
        ("GET", "/keys"): "keys",
        ("DELETE", "/keys"): "keys_clear",
        ("GET", "/violations"): "violations",
        ("DELETE", "/violations"): "violations_clear",
        ("GET", "/stats"): "stats",
        ("DELETE", "/stats"): "stats_clear",
        ("POST", "/stop"): "stop_request",
    }

    def __init__(self, tv_server, *, port=0, bind="127.0.0.1", mdns=None, on_stop=None):
        if not _loopback(bind):
            raise ValueError("the control API listens on loopback only, not %r" % bind)
        self.tv_server = tv_server
        self.mdns = mdns
        self.on_stop = on_stop
        self._httpd = _HTTPServer((bind, int(port)), _Handler)
        self._httpd.control = self
        self._thread = None

    @property
    def port(self):
        return self._httpd.server_address[1]

    @property
    def url(self):
        return "http://%s:%d" % (self._httpd.server_address[0], self.port)

    def start(self):
        self._thread = threading.Thread(
            target=self._httpd.serve_forever, kwargs={"poll_interval": 0.05}, name="fakevizio-control", daemon=True
        )
        self._thread.start()
        return self

    def stop(self):
        self._httpd.shutdown()
        self._httpd.server_close()
        if self._thread is not None:
            self._thread.join(timeout=5)
            self._thread = None

    def after(self):
        self.tv_server.save_state()

    def _call(self, fn):
        return self.tv_server.call(fn)

    # -- routes ------------------------------------------------------------------------------------

    def health(self, body, query):
        return {
            "api_port": self.tv_server.port,
            "api_url": self.tv_server.url,
            "mdns_port": self.mdns.port if self.mdns else None,
        }

    def state(self, body, query):
        return {"state": self._call(lambda tv: tv.snapshot())}

    def patch(self, body, query):
        def change(tv):
            tv.patch(body)
            return tv.snapshot()

        return {"state": self._call(change)}

    def pairing(self, body, query):
        return {"pairing": self._call(lambda tv: tv.pairing_info())}

    def pairing_open(self, body, query):
        device_id = body.get("device_id", "other-app")
        device_name = body.get("device_name", "Other App")
        return {"pairing": self._call(lambda tv: tv.open_pairing(device_id, device_name))}

    def pairing_expire(self, body, query):
        return {"expired": self._call(lambda tv: tv.expire_pairing())}

    def token_add(self, body, query):
        device_id = body.get("device_id")
        token = self._call(lambda tv: tv.add_token(device_id, body.get("device_name"), body.get("token")))
        return {"device_id": device_id, "token": token}

    def token_revoke(self, body, query):
        device_id = body.get("device_id")
        if device_id is not None and not isinstance(device_id, str):
            raise ValueError("device_id is a string, or leave it out to revoke every token")
        return {"revoked": self._call(lambda tv: tv.revoke(device_id))}

    def factory_reset(self, body, query):
        self._call(lambda tv: tv.factory_reset())
        return {}

    def reset(self, body, query):
        srv = self.tv_server

        def reset(tv):
            tv.reset()
            srv.faults.clear()

        self._call(reset)
        srv.clear_log()
        srv.reset_stats()
        return {}

    def advance(self, body, query):
        seconds = body.get("seconds")
        self._call(lambda tv: tv.advance(seconds))
        return {}

    def faults(self, body, query):
        with self.tv_server.lock:
            return {"faults": self.tv_server.faults.listing()}

    def fault_add(self, body, query):
        params = dict(body)
        kind = params.pop("kind", None)
        count = params.pop("count", None)
        path = params.pop("path", None)
        method = params.pop("method", None)
        with self.tv_server.lock:
            return {"fault": self.tv_server.faults.add(kind, count=count, path=path, method=method, **params)}

    def fault_clear(self, body, query):
        kind = body.get("kind", (query.get("kind") or [None])[0])
        fault_id = body.get("id", (query.get("id") or [None])[0])
        if fault_id is not None:
            try:
                fault_id = int(fault_id)
            except (TypeError, ValueError):
                raise ValueError("id is a fault's number") from None
        with self.tv_server.lock:
            return {"cleared": self.tv_server.faults.clear(kind=kind, fault_id=fault_id)}

    def move(self, body, query):
        port = body.get("port", 0)
        bind = body.get("bind")
        if bind is not None and not isinstance(bind, str):
            raise ValueError("bind is an address")
        new = self.tv_server.move(port, bind)
        return {"port": new, "api_url": self.tv_server.url}

    def log(self, body, query):
        return {"entries": self.tv_server.recent(_int_arg(query, "n", 50))}

    def log_clear(self, body, query):
        self.tv_server.clear_log()
        return {}

    def keys(self, body, query):
        n = _int_arg(query, "n", 200)
        return {"keys": self._call(lambda tv: list(tv.keys)[-n:])}

    def keys_clear(self, body, query):
        self._call(lambda tv: tv.keys.clear())
        return {}

    def violations(self, body, query):
        return {"violations": self._call(lambda tv: list(tv.violations))}

    def violations_clear(self, body, query):
        self._call(lambda tv: tv.violations.clear())
        return {}

    def stats(self, body, query):
        return {"stats": self.tv_server.stats_snapshot()}

    def stats_clear(self, body, query):
        self.tv_server.reset_stats()
        return {}

    def stop_request(self, body, query):
        if self.on_stop is None:
            raise _Error(400, "this fake has no stop handler")
        threading.Thread(target=self.on_stop, name="fakevizio-stop", daemon=True).start()
        return {"stopping": True}
