"""The fake VIZIO SmartCast TV (docs/smartcast-client-design.md §2.4); tools/fakevizio.py is its CLI.

Modules: model (the TV's state and answers, no I/O), server (HTTPS, faults, the request log), control (the
plain-HTTP control API on 127.0.0.1), mdns (the _viziocast._tcp answer on a unicast port), tls (the
throwaway certificate, made with the openssl CLI). Standard library only; safe under python3 -I.
"""
