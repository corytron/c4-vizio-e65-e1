"""The fake TV's TLS: a throwaway CA and a leaf, made with the openssl CLI (docs/smartcast-client-design.md
§2.4).

The E65 serves an RSA 2048 leaf whose CN is the platform's name, with no subjectAltName, signed by a
private VIZIO CA it never sends, over TLS 1.2 only with ECDHE-RSA-AES256-GCM-SHA384 (R§0, R§1.2). The
fake does the same with its own names: the leaf's CN is fake.vizio.test, its issuer fake-ca.vizio.test
(written next to it as ca.pem, never served). So a client that verifies the peer fails as it would on
the TV (the issuer is unknown), one that trusts ca.pem still fails on the host name (no subjectAltName),
and only a client with both checks off (contract §1.7) gets through. The keys are made fresh in a
directory of the caller's (the CLI's temporary one by default) and never committed: a private key in
the tree would be a secrets finding.

API:
  ensure_certs(directory) -> Certs(cert, key, ca)   makes them unless all three exist (mode 0600 keys)
  server_context(certs) -> ssl.SSLContext           TLS 1.2 only, the E65's cipher first
"""

import collections
import os
import shutil
import ssl
import subprocess

LEAF_CN = "fake.vizio.test"
CA_CN = "fake-ca.vizio.test"
DAYS = "3650"
# Extensions a strict verifier (Python 3.13's default VERIFY_X509_STRICT) wants, so that the only
# failures left are the ones the TV's certificate gives: an unknown issuer, and no subjectAltName.
CA_KEY_USAGE = "keyUsage=critical,keyCertSign,cRLSign"
LEAF_EXTENSIONS = (
    "basicConstraints=critical,CA:FALSE\n"
    "keyUsage=critical,digitalSignature,keyEncipherment\n"
    "extendedKeyUsage=serverAuth\n"
    "subjectKeyIdentifier=hash\n"
    "authorityKeyIdentifier=keyid\n"
)
CIPHERS = "ECDHE-RSA-AES256-GCM-SHA384:ECDHE-RSA-AES128-GCM-SHA256"  # the E65's first (R§1.2)

Certs = collections.namedtuple("Certs", "cert key ca")


def _openssl(*args, cwd):
    exe = shutil.which("openssl")
    if not exe:
        raise RuntimeError("fakevizio: the openssl CLI is needed to make the fake TV's certificate")
    done = subprocess.run([exe, *args], cwd=cwd, capture_output=True, text=True, check=False)
    if done.returncode != 0:
        raise RuntimeError("fakevizio: openssl %s failed: %s" % (args[0], done.stderr.strip()[-400:]))


def ensure_certs(directory):
    """The CA and the leaf in directory (created 0700 if missing); made only when one is missing."""
    os.makedirs(directory, mode=0o700, exist_ok=True)
    certs = Certs(*(os.path.join(directory, name) for name in ("leaf.pem", "leaf.key", "ca.pem")))
    if all(os.path.isfile(path) for path in certs):
        return certs
    old = os.umask(0o077)
    try:
        with open(os.path.join(directory, "leaf.ext"), "w", encoding="ascii") as handle:
            handle.write(LEAF_EXTENSIONS)
        _openssl(*"req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days".split(), DAYS,
                 "-subj", "/O=fakevizio/CN=" + CA_CN, "-addext", CA_KEY_USAGE, cwd=directory)  # fmt: skip
        _openssl(*"req -new -newkey rsa:2048 -nodes -keyout leaf.key -out leaf.csr".split(),
                 "-subj", "/O=fakevizio/CN=" + LEAF_CN, cwd=directory)  # fmt: skip
        _openssl(*"x509 -req -in leaf.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out leaf.pem -days".split(),
                 DAYS, "-extfile", "leaf.ext", cwd=directory)  # fmt: skip
    finally:
        os.umask(old)
    for leftover in ("leaf.csr", "leaf.ext", "ca.srl"):
        try:
            os.remove(os.path.join(directory, leftover))
        except FileNotFoundError:
            pass
    return certs


def server_context(certs):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.maximum_version = ssl.TLSVersion.TLSv1_2
    ctx.set_ciphers(CIPHERS)
    ctx.load_cert_chain(certs.cert, certs.key)
    return ctx
