#!/usr/bin/env python3
"""A fake VIZIO SmartCast TV on this VM, for the driver's specs, dev-loop and e2e runs (#2).

The contract is docs/smartcast-client-design.md §2.4. The fake behaves like the owner's 2017 E65-E1 as
docs/research/01-smartcast-api.md describes it; tools/fakevizio/model.py lists every behaviour and
marks what is assumed. It only answers: it never connects to a TV or to anything else.

Usage:
  python3 -I tools/fakevizio.py [--port 7345] [--bind 127.0.0.1] [--control-port 0] [--model E65-E1]
      [--power on|off] [--power-mode quickstart|eco] [--state-file F] [--mdns PORT] [--mdns-address A]
      [--cert-dir D] [--ready-file F] [--log-file F] [--serial S] [--diid UUID] [--cast-name NAME]
      [--firmware V] [--pin NNNN] [--placeholder-tokens] [--token DEVICE_ID=TOKEN]... [--boot-delay S]
      [--option KEY=VALUE]... [--quiet]

  --port, --bind     the SmartCast API over HTTPS (TLS 1.2, a throwaway certificate whose CA is never
                     sent, as the TV's). 0 takes any free port. The control API always binds 127.0.0.1.
  --control-port     the control API (plain HTTP, JSON; tools/fakevizio/control.py lists the routes):
                     GET /state, PATCH /state, POST /faults, POST /move, GET /pairing, GET /log, ...
  --power            on (default) or off (standby) at start; --power-mode quickstart (default: answers
                     in standby, power_mode 0) or eco (off the network while off)
  --state-file       the TV's lasting state (pairings, power, input, volume, labels, settings) read at
                     start and written after every change (mode 0600)
  --mdns PORT        answer _viziocast._tcp.local queries sent to this UDP port on --bind (0: any free
                     one); --mdns-address is the A record (default: the API's address)
  --cert-dir         where the CA and leaf are made (kept); default a temporary directory, removed at exit
  --ready-file       written once everything listens: the same JSON as the READY line below
  --log-file         every request as a JSON line (no token, no PIN)
  --pin              the PIN every pairing shows (default random); --placeholder-tokens gives
                     Zx-TEST-TOKEN-NOT-REAL (then -2, -3, ...) instead of random tokens; --token pairs a
                     device id at start (repeatable)
  --boot-delay       seconds after a power-on during which keys and writes are ignored (default 0)
  --option           any option of tools/fakevizio/model.py DEFAULT_OPTIONS (VALUE is JSON when it
                     parses): --option hashval_mode=content --option not_found=uri_not_found
  --quiet            print only the READY line and violations

Once listening it prints one line, READY followed by JSON:
  {"api_url", "api_port", "bind", "control_url", "control_port", "mdns_port", "ca", "pid"}
("ca" is the CA's certificate, for a spec that wants to show verification failing on the host name).
It stops on SIGTERM, SIGINT or POST /stop to the control API, exit status 0.

Examples:
  python3 -I tools/fakevizio.py --port 0 --control-port 0 --ready-file build/fakevizio.json --pin 1234
  curl -s http://127.0.0.1:<control_port>/state
  curl -s -X POST -H 'Content-Type: application/json' -d '{"kind": "result", "result": "BLOCKED", "count": 1}' \\
      http://127.0.0.1:<control_port>/faults

Standard library and the openssl CLI only; runs under python3 -I.
"""

import argparse
import json
import os
import re
import shutil
import signal
import sys
import tempfile
import threading
import time

TOOLS = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, TOOLS)  # also under python3 -I, which leaves the script's directory out

from fakevizio import control, mdns, model, server, tls  # noqa: E402  (the package tools/fakevizio/)

DEFAULT_PORT = 7345


def _value(text):
    try:
        return json.loads(text)
    except ValueError:
        return text


def _pairs(items, what):
    out = []
    for item in items or []:
        if "=" not in item:
            raise SystemExit("fakevizio.py: %s %r is not KEY=VALUE" % (what, item))
        key, text = item.split("=", 1)
        if not key:
            raise SystemExit("fakevizio.py: %s %r has no key" % (what, item))
        out.append((key, text))
    return out


def _port(text):
    if not text.isdigit() or not 0 <= int(text) <= 65535:
        raise argparse.ArgumentTypeError("a port is 0 (any free one) to 65535")
    return int(text)


def _seconds(text):
    try:
        value = float(text)
    except ValueError:
        raise argparse.ArgumentTypeError("seconds, a number from 0") from None
    if value < 0:
        raise argparse.ArgumentTypeError("seconds, a number from 0")
    return value


def parse_args(argv=None):
    p = argparse.ArgumentParser(prog="fakevizio.py", description="A fake VIZIO SmartCast TV (see the module's text).")
    p.add_argument("--port", type=_port, default=DEFAULT_PORT)
    p.add_argument("--bind", default="127.0.0.1")
    p.add_argument("--control-port", type=_port, default=0)
    p.add_argument("--model", default=model.MODEL)
    p.add_argument("--power", choices=("on", "off"), default="on")
    p.add_argument("--power-mode", choices=tuple(model.POWER_MODES), default="quickstart")
    p.add_argument("--state-file")
    p.add_argument("--mdns", type=_port, metavar="PORT")
    p.add_argument("--mdns-address")
    p.add_argument("--cert-dir")
    p.add_argument("--ready-file")
    p.add_argument("--log-file")
    p.add_argument("--serial", default=model.SERIAL)
    p.add_argument("--diid", default=model.DIID)
    p.add_argument("--cast-name", default=model.CAST_NAME)
    p.add_argument("--firmware", default=model.FIRMWARE)
    p.add_argument("--pin")
    p.add_argument("--placeholder-tokens", action="store_true")
    p.add_argument("--token", action="append", metavar="DEVICE_ID=TOKEN")
    p.add_argument("--boot-delay", type=_seconds)
    p.add_argument("--option", action="append", metavar="KEY=VALUE")
    p.add_argument("--quiet", action="store_true")
    args = p.parse_args(argv)
    if args.pin is not None and not re.fullmatch(r"[0-9]{4}", args.pin):
        p.error("--pin is four digits")
    return args


def _write_json(path, data):
    tmp = "%s.tmp.%d" % (path, os.getpid())
    with open(tmp, "w", encoding="utf-8") as handle:
        handle.write(json.dumps(data, sort_keys=True) + "\n")
    os.replace(tmp, path)


def _stamp():
    now = time.time()
    return time.strftime("%H:%M:%S", time.localtime(now)) + ".%03d" % int((now % 1) * 1000)


def main(argv=None):
    args = parse_args(argv)
    options = {key: _value(text) for key, text in _pairs(args.option, "--option")}
    if args.boot_delay is not None:
        options["boot_delay_s"] = args.boot_delay
    try:
        options = model.validate_options(options)
    except ValueError as error:
        raise SystemExit("fakevizio.py: %s" % error) from None

    def say(text):
        if not args.quiet or "VIOLATION" in text:
            print(text, flush=True)

    tv = model.TV(
        model=args.model,
        serial=args.serial,
        diid=args.diid,
        cast_name=args.cast_name,
        firmware=args.firmware,
        power=args.power == "on",
        power_mode=args.power_mode,
        options=options,
        token_factory=model.placeholder_tokens() if args.placeholder_tokens else None,
        pin_factory=(lambda: args.pin) if args.pin else None,
        say=lambda text: say("%s %s" % (_stamp(), text)),
    )
    if args.state_file and os.path.exists(args.state_file):
        try:
            with open(args.state_file, encoding="utf-8") as handle:
                tv.load_persist(json.load(handle))
        except (OSError, ValueError, KeyError, TypeError) as error:
            raise SystemExit("fakevizio.py: cannot read %s: %s" % (args.state_file, error)) from None
    for device_id, token in _pairs(args.token, "--token"):
        try:
            tv.add_token(device_id, "preset", token)
        except ValueError as error:
            raise SystemExit("fakevizio.py: --token %s: %s" % (device_id, error)) from None

    temp_dir = None
    cert_dir = args.cert_dir
    if not cert_dir:
        temp_dir = cert_dir = tempfile.mkdtemp(prefix="fakevizio-")
    stopped = threading.Event()
    responder = control_server = srv = None
    try:
        certs = tls.ensure_certs(cert_dir)
        srv = server.TVServer(
            tv, certs, bind=args.bind, port=args.port, log=say, log_file=args.log_file, state_file=args.state_file
        ).start()
        if args.mdns is not None:
            announce = mdns.tv_announcer(srv, args.mdns_address)
            responder = mdns.Responder(announce, bind=args.bind, port=args.mdns, log=say).start()
        control_server = control.ControlServer(srv, port=args.control_port, mdns=responder, on_stop=stopped.set)
        control_server.start()
        for signum in (signal.SIGTERM, signal.SIGINT):
            signal.signal(signum, lambda *_: stopped.set())
        srv.save_state()
        ready = {
            "api_url": srv.url,
            "api_port": srv.port,
            "bind": srv.bind,
            "control_url": control_server.url,
            "control_port": control_server.port,
            "mdns_port": responder.port if responder else None,
            "ca": certs.ca,
            "pid": os.getpid(),
        }
        if args.ready_file:
            _write_json(args.ready_file, ready)
        print("READY " + json.dumps(ready, sort_keys=True), flush=True)
        while not stopped.wait(0.5):
            pass
    except (OSError, RuntimeError) as error:
        raise SystemExit("fakevizio.py: %s" % error) from None
    finally:
        for part in (control_server, responder, srv):
            if part is not None:
                part.stop()
        if temp_dir:
            shutil.rmtree(temp_dir, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
