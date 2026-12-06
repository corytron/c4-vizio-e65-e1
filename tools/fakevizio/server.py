"""The fake TV over real HTTPS, with faults and a request log (docs/smartcast-client-design.md §2.4).

One TVServer serves one model.TV on one port with the leaf of fakevizio/tls.py (TLS 1.2 only, as the
E65). Answers carry the E65's headers (R§1.3): Server lighttpd (a fake build tag), x-powered-by V2SCP,
CORRELATION_REQUEST_ID, Allow, Vary and Access-Control-Allow-Origin, in chunked transfer encoding unless
the TV's option chunked is off or the request is HTTP/1.0. A request body sent chunked gets 411 Length
Required, as lighttpd 1.4.35 answers [assumed from that version]. Connections stay open between
requests (HTTP/1.1 keep-alive) until the client closes them or KEEPALIVE_S passes. Requests are served
concurrently, as lighttpd does; stats count the most ever in flight at once (the driver keeps one, the
contract's rule 2), so the e2e harness can assert it.

While the TV is off in Eco Mode (TV.silent()) it is off the network: a new connection is accepted and
held without a TLS handshake until the client gives up (the client's connect or handshake timeout), and
a request on a connection opened before ends it with no answer.

Faults (FAULT_KINDS), each until cleared or for `count` requests (connections for blackhole), and only
for one `method` and for paths starting with `path` when given:
  latency    `ms` (1000) before the answer, added to any other fault
  silence    the request is read and never answered; held until the client goes, the fault is cleared or
             `hold_s` (300) passes
  drop       the request is read and the connection closed with no answer
  result     a JSON envelope with STATUS.RESULT `result` ("BLOCKED"), DETAIL `detail`, HTTP `http_status`
             (200) instead of acting: BLOCKED, BUSY, ABORTED, FAILURE, HASHVAL_ERROR, REQUIRES_PAIRING, ...
  http       an HTML error page with HTTP `status` (500), as a parser crash or an overloaded set (R§1.3)
  garbage    HTTP 200 with a body cut in the middle of the JSON
  ignore     SUCCESS, but the command is not applied (R§11 gotcha 8: the TV that stops obeying). With no
             path or method given it matches only PUTs outside /pairing/ and is not used up by reads
  blackhole  a new connection is accepted and held without a TLS handshake (unplugged, off the network)
  refuse     the port is closed (connection refused) for `seconds` or until cleared
An address change is TVServer.move(port, bind): the listener closes (the old port refuses) and opens
on the new port (0: any free one) and, when given, a new bind address.

Every request is logged (TVServer.entries, newest last, and log_file as JSON lines): time, client,
method, path, status, RESULT, the paired device id the AUTH token belongs to ("unknown" for a token the
TV does not know), the fault, the model's note and the request body with RESPONSE_VALUE and AUTH_TOKEN
replaced by <redacted>. The AUTH header never reaches a log.

API:
  TVServer(tv, certs, *, bind="127.0.0.1", port=0, log=print, log_file=None, state_file=None)
    .start() .stop() .move(port=0, bind=None) .url .port .bind .call(fn) (fn(tv) under the lock)
    .faults.add(kind, count=None, path=None, method=None, **params) .faults.clear(kind=None, fault_id=None)
    .faults.listing() .recent(n) .clear_log() .stats_snapshot() .reset_stats() .save_state()
"""

import collections
import json
import os
import select
import socket
import ssl
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler

from . import model, tls

KEEPALIVE_S = 30.0
HANDSHAKE_S = 10.0
HOLD_MAX_S = 300.0
MAX_REQUEST_BYTES = 1 << 20
LOG_MAX = 5000
SERVER_HEADER = "lighttpd/1.4.35-devel-fakevizio"
ALLOW = "GET, PUT, HEAD, OPTIONS"
REDACTED = "<redacted>"
REDACT_KEYS = frozenset({"RESPONSE_VALUE", "AUTH_TOKEN", "AUTH", "TOKEN"})
FAULT_KINDS = ("latency", "silence", "drop", "result", "http", "garbage", "ignore", "blackhole", "refuse")
REQUEST_TERMINAL = ("silence", "drop", "result", "http", "garbage", "ignore")
FAULT_PARAMS = {
    "latency": {"ms": 1000},
    "silence": {"hold_s": HOLD_MAX_S},
    "drop": {},
    "result": {"result": "BLOCKED", "detail": None, "http_status": 200},
    "http": {"status": 500},
    "garbage": {},
    "ignore": {},
    "blackhole": {},
    "refuse": {"seconds": None},
}


def redact(value):
    if isinstance(value, dict):
        return {k: (REDACTED if str(k).upper() in REDACT_KEYS else redact(v)) for k, v in value.items()}
    if isinstance(value, list):
        return [redact(v) for v in value]
    return value


def body_for_log(raw):
    if not raw:
        return None
    try:
        return redact(json.loads(raw.decode("utf-8")))
    except (UnicodeDecodeError, ValueError):
        return "<%d bytes, not JSON>" % len(raw)


def _number(value, name, minimum=0.0):
    if not isinstance(value, (int, float)) or isinstance(value, bool) or value < minimum:
        raise ValueError("%s is a number from %s" % (name, minimum))
    return float(value)


class Faults:
    """The faults of one server; every method is called under the server's lock."""

    def __init__(self):
        self.items = []
        self._next = 1

    def add(self, kind, count=None, path=None, method=None, **params):
        if kind not in FAULT_KINDS:
            raise ValueError("no fault %r (have %s)" % (kind, ", ".join(FAULT_KINDS)))
        if count is not None and (not isinstance(count, int) or isinstance(count, bool) or count < 1):
            raise ValueError("count is a whole number from 1")
        if path is not None and (not isinstance(path, str) or not path.startswith("/")):
            raise ValueError("path is a prefix starting with /, not %r" % (path,))
        if method is not None and (not isinstance(method, str) or not method):
            raise ValueError("method is an HTTP method")
        allowed = FAULT_PARAMS[kind]
        unknown = sorted(set(params) - set(allowed))
        if unknown:
            takes = ", ".join(allowed) or "no parameter"
            raise ValueError("fault %s takes %s, not %s" % (kind, takes, ", ".join(unknown)))
        merged = dict(allowed)
        merged.update(params)
        if kind == "latency":
            merged["ms"] = _number(merged["ms"], "ms")
        elif kind == "silence":
            merged["hold_s"] = _number(merged["hold_s"], "hold_s")
        elif kind == "result":
            if not isinstance(merged["result"], str) or not merged["result"]:
                raise ValueError("result is a STATUS.RESULT such as BLOCKED")
            if merged["detail"] is not None and not isinstance(merged["detail"], str):
                raise ValueError("detail is a string")
            if not isinstance(merged["http_status"], int) or not 100 <= merged["http_status"] <= 599:
                raise ValueError("http_status is an HTTP status")
        elif kind == "http":
            code = merged["status"]
            if not isinstance(code, int) or isinstance(code, bool) or not 400 <= code <= 599:
                raise ValueError("status is an HTTP error status (400 to 599)")
        elif kind == "refuse" and merged["seconds"] is not None:
            merged["seconds"] = _number(merged["seconds"], "seconds")
        until = None
        if kind == "refuse" and merged["seconds"] is not None:
            until = time.monotonic() + merged["seconds"]
        fault = {
            "id": self._next,
            "kind": kind,
            "count": count,
            "path": path,
            "method": method.upper() if method else None,
            "params": merged,
            "cleared": False,
            "until": until,
        }
        self._next += 1
        self.items.append(fault)
        return self._public(fault)

    @staticmethod
    def _public(fault):
        return {k: v for k, v in fault.items() if k not in ("cleared", "until")}

    def clear(self, kind=None, fault_id=None):
        """Clear every fault, those of one kind, or one by id; the number cleared."""
        keep, gone = [], []
        for fault in self.items:
            match = (kind is None or fault["kind"] == kind) and (fault_id is None or fault["id"] == fault_id)
            (gone if match else keep).append(fault)
        for fault in gone:
            fault["cleared"] = True
        self.items = keep
        return len(gone)

    def listing(self):
        self._expire()
        return [self._public(f) for f in self.items]

    def _expire(self):
        now = time.monotonic()
        for fault in list(self.items):
            if fault["until"] is not None and now >= fault["until"]:
                self.items.remove(fault)
                fault["cleared"] = True

    def _use(self, fault):
        if fault["count"] is not None:
            fault["count"] -= 1
            if fault["count"] <= 0:
                self.items.remove(fault)

    def refusing(self):
        self._expire()
        return any(f["kind"] == "refuse" for f in self.items)

    def take_blackhole(self):
        for fault in self.items:
            if fault["kind"] == "blackhole":
                self._use(fault)
                return True
        return False

    def for_request(self, method, path):
        """(latency ms, the terminal fault or None) for one request; uses up their counts."""

        def matches(fault):
            if fault["method"] and fault["method"] != method:
                return False
            if fault["path"] is not None and not path.startswith(fault["path"]):
                return False
            if fault["kind"] == "ignore" and fault["method"] is None and fault["path"] is None:
                return method == "PUT" and not path.startswith("/pairing/")
            return True

        latency, terminal = 0.0, None
        for fault in list(self.items):
            if fault["kind"] not in REQUEST_TERMINAL and fault["kind"] != "latency":
                continue
            if not matches(fault):
                continue
            if fault["kind"] == "latency":
                latency += fault["params"]["ms"]
                self._use(fault)
            elif terminal is None:
                terminal = fault
                self._use(fault)
        return latency, terminal


class _Abort(Exception):
    """End the connection now, with no (more) answer."""


class _Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = KEEPALIVE_S

    def log_message(self, format, *args):
        pass  # every request is logged by _serve

    def version_string(self):
        return SERVER_HEADER

    def handle(self):
        try:
            super().handle()
        except _Abort:
            self.close_connection = True
        except (ssl.SSLError, ConnectionError, TimeoutError, OSError):
            self.close_connection = True

    def finish(self):
        try:
            super().finish()
        except (ConnectionError, ssl.SSLError, OSError):
            pass

    def do_GET(self):
        self._serve()

    do_PUT = do_POST = do_DELETE = do_PATCH = do_HEAD = do_OPTIONS = do_GET

    def _client_gone(self):
        sock = self.connection
        try:
            readable, _, _ = select.select([sock], [], [], 0)
        except (OSError, ValueError):
            return True
        if not readable:
            return False
        try:
            sock.setblocking(False)
            return sock.recv(1) == b""
        except ssl.SSLWantReadError:
            return False
        except (ssl.SSLError, OSError):
            return True
        finally:
            try:
                sock.settimeout(self.timeout)
            except OSError:
                pass

    def _send(self, response, head):
        payload = response.payload()
        self.send_response(response.status)
        self.send_header("Content-Type", response.content_type)
        if response.content_type == model.JSON:
            self.send_header("CORRELATION_REQUEST_ID", str(uuid.uuid4()))
            self.send_header("Allow", ALLOW)
            self.send_header("Vary", "Accept")
            if response.status == 200:
                self.send_header("x-powered-by", "V2SCP")
                self.send_header("Access-Control-Allow-Origin", "*")
        for name, value in response.headers:
            self.send_header(name, value)
        with self.server.lock:
            chunked = self.server.tv.options["chunked"]
        chunked = chunked and self.request_version == "HTTP/1.1" and not head
        if chunked:
            self.send_header("Transfer-Encoding", "chunked")
        else:
            self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if head:
            return
        if chunked:
            if payload:
                self.wfile.write(b"%x\r\n%s\r\n" % (len(payload), payload))
            self.wfile.write(b"0\r\n\r\n")
        else:
            self.wfile.write(payload)
        self.wfile.flush()

    def _read_body(self):
        """The request body, or a Response refusing it."""
        if self.headers.get("Transfer-Encoding", "").strip().lower() == "chunked":
            self.close_connection = True
            return None, model.Response(411, model.html("411 Length Required"), model.HTML)
        length = self.headers.get("Content-Length")
        if not length:
            return b"", None
        try:
            n = int(length)
        except ValueError:
            n = -1
        if n < 0 or n > MAX_REQUEST_BYTES:
            self.close_connection = True
            return None, model.Response(413 if n > 0 else 400, model.html("Bad Request"), model.HTML)
        return self.rfile.read(n), None

    def _serve(self):
        srv = self.server
        started = time.monotonic()
        method = self.command
        path = self.path.split("?", 1)[0]
        raw, refused = self._read_body()
        headers = dict(self.headers.items())
        auth = self.headers.get("AUTH")
        if refused is not None:
            self._send(refused, head=False)
            srv.record(self, method, path, refused, started, raw, None, None)
            return
        if method == "OPTIONS":
            reply = model.Response(200, "", model.HTML, headers=(("Allow", ALLOW),))
            self._send(reply, head=False)
            srv.record(self, method, path, reply, started, raw, None, None)
            return
        with srv.lock:
            if srv.tv.silent():
                srv.record(self, method, path, None, started, raw, "silent (off, Eco Mode)", None)
                raise _Abort()
            latency, terminal = srv.faults.for_request(method, path)
            who = (srv.tv.token_owner(auth) or "unknown") if auth else None
        kind = terminal["kind"] if terminal else None
        fault = kind or ("latency" if latency else None)
        srv.enter()
        counted = True
        response = None
        try:
            if latency:
                time.sleep(latency / 1000.0)
            if kind == "silence":
                srv.leave()  # the client's timeout ends its request; this one no longer counts
                counted = False
                self._hold(terminal)
            if kind in ("silence", "drop"):
                raise _Abort()
            if kind == "result":
                params = terminal["params"]
                body = {"STATUS": model.status(params["result"], params["detail"]), "URI": path}
                response = model.Response(params["http_status"], body)
            elif kind == "http":
                status = terminal["params"]["status"]
                response = model.Response(status, model.html("%d Error" % status), model.HTML)
            elif kind == "garbage":
                response = model.Response(200, '{"STATUS": {"RESULT": "SUCC', model.JSON)
            else:
                try:
                    with srv.lock:
                        response = srv.tv.handle(method, path, headers, raw, ignore=kind == "ignore")
                except Exception as error:  # a bug of the fake, not TV behaviour: say so loudly
                    srv._say("FAKEVIZIO BUG on %s %s: %s: %s" % (method, path, error.__class__.__name__, error))
                    response = model.Response(500, model.html("500 fakevizio bug"), model.HTML, note="fakevizio bug")
            self._send(response, head=method == "HEAD")
        except _Abort:
            srv.record(self, method, path, None, started, raw, fault, who)
            raise
        finally:
            if counted:
                srv.leave()
        srv.record(self, method, path, response, started, raw, fault, who)
        srv.save_state()

    def _hold(self, fault):
        deadline = time.monotonic() + fault["params"]["hold_s"]
        srv = self.server
        while time.monotonic() < deadline and not srv.stopping.is_set():
            with srv.lock:
                if fault["cleared"]:
                    break
            if self._client_gone():
                break
            time.sleep(0.02)


class TVServer:
    """One fake TV on one port (see the module's text)."""

    def __init__(self, tv, certs, *, bind="127.0.0.1", port=0, log=print, log_file=None, state_file=None):
        self.tv = tv
        self.certs = certs
        self.bind = bind
        self.port = int(port)
        self.log = log
        self.log_file = log_file
        self.state_file = state_file
        self.lock = threading.RLock()  # the model's, the faults', the stats'
        self.faults = Faults()
        self.entries = collections.deque(maxlen=LOG_MAX)
        self.stopping = threading.Event()
        self.context = tls.server_context(certs)
        self._listen_lock = threading.Lock()
        self._listener = None
        self._thread = None
        self._workers = set()
        self._conns = set()
        self._track = threading.Lock()
        self._log_lock = threading.Lock()
        self._saved = None
        self._in_flight = 0
        self.reset_stats()

    # -- running -----------------------------------------------------------------------------------

    @property
    def host(self):
        return "127.0.0.1" if self.bind in ("0.0.0.0", "") else self.bind

    @property
    def url(self):
        return "https://%s:%d" % (self.host, self.port)

    def start(self):
        with self._listen_lock:
            self._open()
        self._thread = threading.Thread(target=self._accept_loop, name="fakevizio", daemon=True)
        self._thread.start()
        return self

    def stop(self):
        self.stopping.set()
        if self._thread is not None:
            self._thread.join(timeout=5)
            self._thread = None
        with self._listen_lock:
            self._close_listener()
        self._close_connections()
        with self._track:
            workers = list(self._workers)
        for worker in workers:
            worker.join(timeout=2)

    def move(self, port=0, bind=None):
        """The TV at another port (and address): the old one refuses from now on. The new port."""
        if not isinstance(port, int) or isinstance(port, bool) or not 0 <= port <= 65535:
            raise ValueError("port is 0 (any free one) to 65535")
        with self._listen_lock:
            old = (self.bind, self.port)
            self._close_listener()
            self._close_connections()
            if bind:
                self.bind = bind
            self.port = port
            try:
                self._open()
            except OSError:
                self.bind, self.port = old
                self._open()
                raise
        self._say("moved: now %s (was %s:%d)" % (self.url, old[0], old[1]))
        return self.port

    def call(self, fn):
        with self.lock:
            return fn(self.tv)

    def _open(self):
        if self._listener is not None:
            return
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            sock.bind((self.bind, self.port))
            sock.listen(16)
        except OSError:
            sock.close()
            raise
        self.port = sock.getsockname()[1]
        self._listener = sock

    def _close_listener(self):
        sock, self._listener = self._listener, None
        if sock is not None:
            sock.close()

    def _close_connections(self):
        with self._track:
            conns = list(self._conns)
        for conn in conns:
            try:
                conn.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass

    def _accept_loop(self):
        while not self.stopping.is_set():
            with self.lock:
                refusing = self.faults.refusing()
            with self._listen_lock:
                if refusing:
                    if self._listener is not None:
                        self._close_listener()
                        self._say("port %d closed (refuse fault)" % self.port)
                    listener = None
                else:
                    if self._listener is None:
                        try:
                            self._open()
                            self._say("port %d open" % self.port)
                        except OSError as error:
                            self._say("cannot listen on %d again: %s" % (self.port, error))
                    listener = self._listener
            if listener is None:
                self.stopping.wait(0.05)
                continue
            try:
                readable, _, _ = select.select([listener], [], [], 0.05)
                if not readable:
                    continue
                raw, addr = listener.accept()
            except (OSError, ValueError):
                continue
            worker = threading.Thread(target=self._connection, args=(raw, addr), daemon=True)
            with self._track:
                self._workers.add(worker)
            worker.start()

    def _connection(self, raw, addr):
        try:
            with self._track:
                self._conns.add(raw)
            with self.lock:
                self.stats["connections"] += 1
                silent = self.tv.silent()
                hole = not silent and self.faults.take_blackhole()
            if silent or hole:
                self._hold_raw(raw, addr, "silent (off, Eco Mode)" if silent else "blackhole")
                return
            raw.settimeout(HANDSHAKE_S)
            try:
                conn = self.context.wrap_socket(raw, server_side=True)
            except (ssl.SSLError, OSError) as error:
                with self.lock:
                    self.stats["tls_failures"] += 1
                self._record_conn(addr, "TLS handshake failed: %s" % (getattr(error, "reason", None) or error))
                return
            with self._track:
                self._conns.discard(raw)
                self._conns.add(conn)
            try:
                if not self.stopping.is_set():
                    _Handler(conn, addr, self)
            finally:
                with self._track:
                    self._conns.discard(conn)
                try:
                    conn.close()
                except OSError:
                    pass
        finally:
            with self._track:
                self._conns.discard(raw)
                self._workers.discard(threading.current_thread())
            try:
                raw.close()
            except OSError:
                pass

    def _hold_raw(self, raw, addr, why):
        """Accept and say nothing (no handshake) until the client gives up."""
        with self.lock:
            self.stats["held_connections"] += 1
        self._record_conn(addr, why)
        deadline = time.monotonic() + HOLD_MAX_S
        raw.setblocking(False)
        while time.monotonic() < deadline and not self.stopping.is_set():
            try:
                readable, _, _ = select.select([raw], [], [], 0.05)
            except (OSError, ValueError):
                return
            if not readable:
                continue
            try:
                if raw.recv(4096) == b"":
                    return
            except BlockingIOError:
                continue
            except OSError:
                return

    # -- stats -------------------------------------------------------------------------------------

    def reset_stats(self):
        with self.lock:
            self.stats = {
                "requests": 0,
                "connections": 0,
                "held_connections": 0,
                "tls_failures": 0,
                "max_in_flight": 0,
                "concurrent": 0,
            }

    def stats_snapshot(self):
        with self.lock:
            return dict(self.stats, in_flight=self._in_flight)

    def enter(self):
        with self.lock:
            self._in_flight += 1
            self.stats["requests"] += 1
            self.stats["max_in_flight"] = max(self.stats["max_in_flight"], self._in_flight)
            if self._in_flight > 1:
                self.stats["concurrent"] += 1

    def leave(self):
        """A request no longer in flight."""
        with self.lock:
            self._in_flight = max(0, self._in_flight - 1)

    # -- the log -----------------------------------------------------------------------------------

    def _say(self, text):
        if self.log:
            self.log("%s %s" % (_stamp(), text))

    def _write(self, entry, line):
        with self._log_lock:
            self.entries.append(entry)
            if self.log_file:
                with open(self.log_file, "a", encoding="utf-8") as handle:
                    handle.write(json.dumps(entry, sort_keys=True) + "\n")
        self._say(line)

    def _record_conn(self, addr, note):
        entry = {
            "t": _stamp(),
            "client": addr[0],
            "method": "TCP",
            "path": None,
            "status": None,
            "result": None,
            "device_id": None,
            "fault": None,
            "note": note,
            "ms": 0,
            "body": None,
        }
        self._write(entry, "%s TCP %s" % (addr[0], note))

    def record(self, handler, method, path, response, started, raw, fault, who):
        ms = int(round((time.monotonic() - started) * 1000))
        entry = {
            "t": _stamp(),
            "client": handler.client_address[0],
            "method": method,
            "path": path,
            "status": response.status if response is not None else None,
            "result": response.result if response is not None else None,
            "device_id": who,
            "fault": fault,
            "note": response.note if response is not None else None,
            "ms": ms,
            "body": body_for_log(raw),
        }
        parts = [handler.client_address[0], method, path, str(entry["status"] or "-")]
        if entry["result"]:
            parts.append(entry["result"])
        parts.append("%dms" % ms)
        if who:
            parts.append("device=%s" % who)
        if entry["body"] is not None:
            parts.append(json.dumps(entry["body"], separators=(",", ":"), sort_keys=True))
        if fault:
            parts.append("[fault %s]" % fault)
        if entry["note"]:
            parts.append("(%s)" % entry["note"])
        self._write(entry, " ".join(parts))

    def recent(self, n=50):
        with self._log_lock:
            return list(self.entries)[-max(1, int(n)) :]

    def clear_log(self):
        with self._log_lock:
            self.entries.clear()

    # -- the state file ----------------------------------------------------------------------------

    def save_state(self):
        """Write the TV's lasting state to state_file when it changed (atomic, mode 0600)."""
        if not self.state_file:
            return
        with self.lock:
            text = json.dumps(self.tv.to_persist(), indent=2, sort_keys=True)
            if text == self._saved:
                return
            tmp = "%s.tmp.%d" % (self.state_file, os.getpid())
            fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                handle.write(text + "\n")
            os.replace(tmp, self.state_file)
            self._saved = text


def _stamp():
    now = time.time()
    return time.strftime("%H:%M:%S", time.localtime(now)) + ".%03d" % int((now % 1) * 1000)
