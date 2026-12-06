"""The fake TV's mDNS answer for _viziocast._tcp.local, on a unicast UDP port (docs/smartcast-client-design.md
§2.4), for specs of discovery on the VM. It never sends to the multicast group and never queries anyone.

What the E65 announced when asked (R§9.2, seen live): the PTR _viziocast._tcp.local -> "<cast name>.
_viziocast._tcp.local", SRV port 7345 target viziocasttv.local, TXT keys, the host's A record, every TTL
10 s. The fake answers a query sent to its port as a responder answers a legacy unicast query (RFC 6762
§6.7), the shape the drivers' mdns.lua reads: the query id repeated with its questions, flags 0x8400,
the PTR in the answer section and the instance's SRV, TXT and A in the additional section, names after
the first compressed by pointers, TTL 10, no cache-flush bit. Questions answered: PTR or ANY for
_viziocast._tcp.local and for _services._dns-sd._udp.local (RFC 6763 §9); SRV, TXT or ANY for the
instance; A or ANY for the host. Anything else, a response, a packet that does not parse, or the TV off
in Eco Mode (or its option mdns_answers off) gets no answer.

TXT (the E65's keys and order, R§9.2, with placeholders): cid, ccd (32 hex digits each), did (the DIID),
eth and wifi (the placeholder MACs as twelve hex digits), fver (the firmware), dt=0, pwr=3 (its meaning is
unknown, R§3: constant here), oobe=0, uli=0, tos=1, name (the cast name), mdl (the model), soc=SG,
hp=7346, hsp (the API port), wp=8005, wsp=8006, ver=4.

API:
  build_answer(query_bytes, announcement) -> bytes | None     pure; announcement as tv_announcer gives
  service_query(query_id, service=SERVICE, qtype=TYPE_PTR) -> bytes
  parse(data) -> {"id", "flags", "questions": [(name, type, class)], "records": [{"section", "name",
      "type", "class", "ttl", "ip" | "target" | "priority", "weight", "port", "target" | "txt"}]}
      (raises ValueError on a malformed packet; names are dotted strings)
  tv_announcer(tv_server, address=None) -> fn() -> announcement | None
  Responder(announce, *, bind="127.0.0.1", port=0, log=None): .start() .stop() .port .queries .answers
  query(host, port, packet, timeout=1.0) -> [bytes]   one datagram out, every datagram back until timeout
"""

import select
import socket
import struct
import threading

SERVICE = "_viziocast._tcp.local"
SERVICES_META = "_services._dns-sd._udp.local"
HOST = "viziocasttv.local"
TTL = 10
TYPE_A, TYPE_PTR, TYPE_TXT, TYPE_SRV, TYPE_ANY = 1, 12, 16, 33, 255
CLASS_IN = 1
FLAGS_ANSWER = 0x8400
MAX_PACKET = 9000
MAX_JUMPS = 16
MAX_QUESTIONS = 16
CID = "000000000000000000000000000000c1"  # placeholders for the E65's unknown identifiers (R§9.2)
CCD = "000000000000000000000000000000cc"


def _labels(name):
    return [part for part in name.split(".") if part]


def _key(labels):
    return tuple(label.lower() for label in labels)


class _Writer:
    def __init__(self):
        self.buf = bytearray()
        self._names = {}

    def name(self, labels):
        labels = list(labels)
        for i in range(len(labels)):
            key = _key(labels[i:])
            if key in self._names:
                self.buf += struct.pack("!H", 0xC000 | self._names[key])
                return
            if len(self.buf) <= 0x3FFF:
                self._names[key] = len(self.buf)
            raw = labels[i].encode("utf-8")
            if not 1 <= len(raw) <= 63:
                raise ValueError("a DNS label is 1 to 63 bytes: %r" % labels[i])
            self.buf.append(len(raw))
            self.buf += raw
        self.buf.append(0)

    def record(self, labels, rtype, rdata_writer):
        self.name(labels)
        self.buf += struct.pack("!HHI", rtype, CLASS_IN, TTL)
        at = len(self.buf)
        self.buf += b"\0\0"
        rdata_writer()
        struct.pack_into("!H", self.buf, at, len(self.buf) - at - 2)


def _read_name(data, at):
    labels, jumps, end = [], 0, None
    while True:
        if at >= len(data):
            raise ValueError("a name runs past the packet")
        length = data[at]
        if length & 0xC0 == 0xC0:
            if at + 1 >= len(data):
                raise ValueError("a pointer runs past the packet")
            target = ((length & 0x3F) << 8) | data[at + 1]
            if target >= at:
                raise ValueError("a pointer that does not point back")
            jumps += 1
            if jumps > MAX_JUMPS:
                raise ValueError("too many pointers")
            if end is None:
                end = at + 2
            at = target
            continue
        if length & 0xC0:
            raise ValueError("a label type DNS does not use")
        at += 1
        if length == 0:
            break
        if at + length > len(data):
            raise ValueError("a label runs past the packet")
        labels.append(data[at : at + length].decode("utf-8", "replace"))
        at += length
        if sum(len(label) + 1 for label in labels) > 255:
            raise ValueError("a name over 255 bytes")
    return labels, (end if end is not None else at)


def parse(data):
    """A DNS message (see the module's text); ValueError when it does not parse."""
    data = bytes(data)
    if len(data) < 12 or len(data) > MAX_PACKET:
        raise ValueError("not a DNS message (%d bytes)" % len(data))
    qid, flags, qd, an, ns, ar = struct.unpack("!HHHHHH", data[:12])
    if qd > MAX_QUESTIONS:
        raise ValueError("too many questions")
    at = 12
    questions = []
    for _ in range(qd):
        labels, at = _read_name(data, at)
        if at + 4 > len(data):
            raise ValueError("a question runs past the packet")
        qtype, qclass = struct.unpack("!HH", data[at : at + 4])
        at += 4
        questions.append((".".join(labels), qtype, qclass))
    records = []
    for section, count in (("answer", an), ("authority", ns), ("additional", ar)):
        for _ in range(count):
            labels, at = _read_name(data, at)
            if at + 10 > len(data):
                raise ValueError("a record runs past the packet")
            rtype, rclass, ttl, rdlen = struct.unpack("!HHIH", data[at : at + 10])
            at += 10
            if at + rdlen > len(data):
                raise ValueError("a record's data runs past the packet")
            rec = {"section": section, "name": ".".join(labels), "type": rtype, "class": rclass, "ttl": ttl}
            rdata = data[at : at + rdlen]
            if rtype == TYPE_A and rdlen == 4:
                rec["ip"] = socket.inet_ntoa(rdata)
            elif rtype == TYPE_PTR:
                rec["target"] = ".".join(_read_name(data, at)[0])
            elif rtype == TYPE_SRV and rdlen >= 7:
                rec["priority"], rec["weight"], rec["port"] = struct.unpack("!HHH", rdata[:6])
                rec["target"] = ".".join(_read_name(data, at + 6)[0])
            elif rtype == TYPE_TXT:
                txt, i = [], 0
                while i < len(rdata):
                    n = rdata[i]
                    txt.append(rdata[i + 1 : i + 1 + n].decode("utf-8", "replace"))
                    i += 1 + n
                rec["txt"] = txt
            records.append(rec)
            at += rdlen
    return {"id": qid, "flags": flags, "questions": questions, "records": records}


def service_query(query_id, service=SERVICE, qtype=TYPE_PTR):
    """One question, class IN, unicast-response bit clear: what the drivers send (mdns.lua query)."""
    w = _Writer()
    w.buf += struct.pack("!HHHHHH", query_id & 0xFFFF, 0, 1, 0, 0, 0)
    w.name(_labels(service))
    w.buf += struct.pack("!HH", qtype, CLASS_IN)
    return bytes(w.buf)


def build_answer(query_bytes, announcement):
    """The answer to one query, or None (see the module's text). announcement: {"instance" (the cast
    name), "port", "address" (dotted IPv4), "txt" (["key=value", ...])}, or None for silence."""
    if announcement is None:
        return None
    try:
        msg = parse(query_bytes)
    except ValueError:
        return None
    if msg["flags"] & 0x8000 or not msg["questions"]:
        return None
    service = _labels(SERVICE)
    instance = [announcement["instance"]] + service
    host = _labels(HOST)
    wanted_answers, wanted_extra = [], []

    def want(section, rec):
        if rec not in wanted_answers and rec not in section:
            section.append(rec)

    for name, qtype, _qclass in msg["questions"]:
        key = _key(_labels(name))
        if key == _key(service) and qtype in (TYPE_PTR, TYPE_ANY):
            want(wanted_answers, "ptr")
            for rec in ("srv", "txt", "a"):
                want(wanted_extra, rec)
        elif key == _key(_labels(SERVICES_META)) and qtype in (TYPE_PTR, TYPE_ANY):
            want(wanted_answers, "meta")
        elif key == _key(instance) and qtype in (TYPE_SRV, TYPE_TXT, TYPE_ANY):
            if qtype in (TYPE_SRV, TYPE_ANY):
                want(wanted_answers, "srv")
            if qtype in (TYPE_TXT, TYPE_ANY):
                want(wanted_answers, "txt")
            want(wanted_extra, "a")
        elif key == _key(host) and qtype in (TYPE_A, TYPE_ANY):
            want(wanted_answers, "a")
    if not wanted_answers:
        return None
    wanted_extra = [rec for rec in wanted_extra if rec not in wanted_answers]
    w = _Writer()
    w.buf += struct.pack(
        "!HHHHHH", msg["id"], FLAGS_ANSWER, len(msg["questions"]), len(wanted_answers), 0, len(wanted_extra)
    )
    for name, qtype, qclass in msg["questions"]:
        w.name(_labels(name))
        w.buf += struct.pack("!HH", qtype, qclass)

    def write(rec):
        if rec == "ptr":
            w.record(service, TYPE_PTR, lambda: w.name(instance))
        elif rec == "meta":
            w.record(_labels(SERVICES_META), TYPE_PTR, lambda: w.name(service))
        elif rec == "srv":

            def srv():
                w.buf += struct.pack("!HHH", 0, 0, announcement["port"])
                w.name(host)

            w.record(instance, TYPE_SRV, srv)
        elif rec == "txt":

            def txt():
                for item in announcement["txt"]:
                    raw = item.encode("utf-8")[:255]
                    w.buf.append(len(raw))
                    w.buf += raw

            w.record(instance, TYPE_TXT, txt)
        elif rec == "a":
            w.record(host, TYPE_A, lambda: w.buf.extend(socket.inet_aton(announcement["address"])))

    for rec in wanted_answers + wanted_extra:
        write(rec)
    return bytes(w.buf)


def _hex_mac(mac):
    return mac.replace(":", "").replace("-", "").lower()


def tv_announcer(tv_server, address=None):
    """The announcement of a TVServer's TV, read under its lock at each query; None while it is silent."""
    from . import model

    def announce():
        with tv_server.lock:
            tv = tv_server.tv
            if tv.silent() or not tv.options["mdns_answers"]:
                return None
            ident = dict(tv.identity)
            port = tv_server.port
            host = address or tv_server.host
        txt = [
            "cid=" + CID,
            "ccd=" + CCD,
            "did=" + ident["diid"],
            "eth=" + _hex_mac(model.MAC_ETH),
            "wifi=" + _hex_mac(model.MAC_WIFI),
            "fver=" + ident["firmware"],
            "dt=0",
            "pwr=3",
            "oobe=0",
            "uli=0",
            "tos=1",
            "name=" + ident["cast_name"],
            "mdl=" + ident["model"],
            "soc=SG",
            "hp=7346",
            "hsp=%d" % port,
            "wp=8005",
            "wsp=8006",
            "ver=4",
        ]
        return {"instance": ident["cast_name"], "port": port, "address": host, "txt": txt}

    return announce


class Responder:
    """The UDP responder (see the module's text)."""

    def __init__(self, announce, *, bind="127.0.0.1", port=0, log=None):
        self.announce = announce
        self.log = log
        self.queries = 0
        self.answers = 0
        self._sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self._sock.bind((bind, int(port)))
        self._stop = threading.Event()
        self._thread = None

    @property
    def port(self):
        return self._sock.getsockname()[1]

    def start(self):
        self._thread = threading.Thread(target=self._serve, name="fakevizio-mdns", daemon=True)
        self._thread.start()
        return self

    def stop(self):
        self._stop.set()
        if self._thread is not None:
            self._thread.join(timeout=5)
            self._thread = None
        self._sock.close()

    def _serve(self):
        while not self._stop.is_set():
            try:
                readable, _, _ = select.select([self._sock], [], [], 0.05)
                if not readable:
                    continue
                data, source = self._sock.recvfrom(MAX_PACKET + 1)
            except OSError:
                continue
            self.queries += 1
            packet = build_answer(data, self.announce())
            if packet is None:
                continue
            try:
                self._sock.sendto(packet, source)
                self.answers += 1
            except OSError as error:
                if self.log:
                    self.log("mdns: cannot answer %s:%d: %s" % (source[0], source[1], error))


def query(host, port, packet, timeout=1.0):
    """Send one datagram to host:port from an ephemeral port; every datagram back until timeout."""
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.bind(("127.0.0.1" if host.startswith("127.") else "0.0.0.0", 0))
        sock.sendto(packet, (host, int(port)))
        out = []
        sock.settimeout(timeout)
        while True:
            try:
                data, _ = sock.recvfrom(MAX_PACKET + 1)
            except (TimeoutError, OSError):
                return out
            out.append(data)
            sock.settimeout(0.05)
    finally:
        sock.close()
