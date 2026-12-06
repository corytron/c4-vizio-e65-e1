#!/usr/bin/env python3
"""Post to this repository's GitHub Discussions through `gh api graphql`.

Ported from corytron/c4-appletv-companion@8d4845c tools/gh-discussion.py.

  gh-discussion.py --category "Show and tell" --title "2026-12-02 — Subject" --body-file report.md [--pin]
  gh-discussion.py --comment 12 --body-file reply.md
  gh-discussion.py --check --category General --title "…" --body-file draft.md

The first form creates a discussion and prints its URL. --pin asks GitHub to
pin it; the GraphQL API has no pinDiscussion mutation as of 2026-10-27, so the
result says to pin it from the discussion's menu in the browser (the attempt
stays in case GitHub adds the mutation). The second form appends the body as
a comment to discussion number 12 and prints the comment's URL. --check runs
every check (repository, category, title, body) and prints what would be
posted, without posting anything.

A body or title is refused when it holds private data, the kinds that
.gitleaks.toml keeps out of the repository (docs/scaffold-design.md, section 2):
  - an address in the house's own subnet: anything starting with its prefix
    (written only in HOUSE_SUBNET_RE below), and such an address with
    zero-padded or hexadecimal octets or in the three-part short form;
  - any other IPv4 address that is neither a documented placeholder nor a
    textbook example: what passes is the TV 10.0.2.160 (a second one
    10.0.2.161), the controller 10.0.2.10, the documentation networks of
    RFC 5737 (192.0.2.x, which holds the VM 192.0.2.7 and the Windows VM
    192.0.2.8, 198.51.100.x and 203.0.113.x), 0.x.x.x (also four-part version
    numbers), loopback, 224.x.x.x and above (multicast groups, netmasks,
    broadcast) and the textbook 1.2.3.4. Stricter than .gitleaks.toml, which
    lets the manuals' examples through: 192.168.x.x and 10.10.10.10 are
    refused, being LAN addresses a tester's real ones may be;
  - a MAC address, written with colons or hyphens, outside the documentation
    range 00:00:5e:00:53:xx of RFC 7042 (the placeholder MAC is
    00:00:5E:00:53:B1), other than the all-zero and the broadcast address: a
    device's addresses name it for good;
  - an e-mail address, unless it is in a documentation domain (example.com,
    .net or .org, or the reserved .example, .invalid, .test and .localhost), a
    GitHub noreply address, git@github.com or the noreply sender of a commit
    trailer;
  - a password written after the word that names it and a colon or an
    equals sign ("password: ..."), unless it is the placeholder
    TEST-PASSWORD-NOT-REAL, a word for no value (none, empty, off, ...), a
    placeholder or variable (<...>, $NAME, %NAME%, {...}) or a masked value;
  - a VIZIO identity or pairing token: a UUID after DIID or IFA, unless it is
    the placeholder 00000000-0000-4000-8000-0000000000B1 (or a sibling
    ...00xx, or the all-zero UUID); a value after SERIAL_NUMBER, unless it is
    the placeholder VIZTEST0000000A (or a sibling), all zeros or a word with
    no digit; a value after AUTH_TOKEN or the AUTH header, unless it is the
    placeholder Zx-TEST-TOKEN-NOT-REAL or a word of prose in lower case; and,
    for a serial number or a token, unless it is a word for no value, a
    placeholder or variable, or a masked value.
A reason names the kind and the line, never the data. A body is also refused
over GitHub's limit of 65,536 characters. Replace the data with the
placeholders or trim the text and run again. A title that one of the
repository's latest 100 discussions already carries is refused as well, so a
retry after a server error cannot post twice (GitHub has answered "Something
went wrong" after creating the discussion all the same);
--allow-duplicate-title posts anyway.

The repository is the one `gh repo view` resolves from the current directory,
or --repo owner/name. Standard library only; needs `gh` logged in with the
repo scope (`gh auth status`). Serial on purpose: one post at a time.

Exit codes: 0 success, 1 error (gh failed, unknown category, bad arguments),
2 body or title refused (private data, too long, or a title already used).
"""

import argparse
import json
import re
import subprocess
import sys

EXIT_OK, EXIT_ERROR, EXIT_REFUSED = 0, 1, 2
BODY_LIMIT = 65536

# ---------------------------------------------------------------------------
# Private data (docs/scaffold-design.md, section 2): never posted. The same rules as
# tools/deploy.py's (tools/tests/test_deploy.py holds them to it).
# ---------------------------------------------------------------------------

# The house's own subnet, in every spelling: the prefix itself (also with an "x" for its last
# octet), zero-padded or hexadecimal octets, and the three-part short form (10.0. and a last number
# from 256 to 511). Nothing in it passes. (Spelled out here, an address of that form would itself be
# a finding.)
HOUSE_SUBNET_RE = re.compile(
    r"(?<![0-9.])10\.0\.1\."
    r"|\b0{0,2}10\.0{1,3}\.0{0,2}1\.(?:[0-9]{1,3}|0x[0-9a-f]{1,2})\b"
    r"|\b0x0a\.0x0{1,2}\.0x0?1\.0x[0-9a-f]{1,2}\b"
    r"|\b10\.0\.(?:2(?:5[6-9]|[6-9][0-9])|[34][0-9]{2}|5(?:0[0-9]|1[01]))\b",
    re.IGNORECASE,
)
# A dotted IPv4 address: four numbers of one to three digits, not part of a longer dotted number and
# not followed by "-" and a digit, the build suffix of a firmware version (11.0.120.1-1).
IPV4_RE = re.compile(r"(?<![0-9])(?<![0-9]\.)([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})(?![.-]?[0-9])")
# A line that names a firmware or a version, where a dotted quad outside the private ranges is a
# version number (4.0.23.2), as .gitleaks.toml's ip-address rule reads it.
VERSION_LINE_RE = re.compile(r"(?i)firmware|\bfw\b|version")
# The placeholders of the TVs and the controller (the VM and the Windows VM are in TEST-NET-1), and
# the textbook 1.2.3.4.
PASSING_ADDRESSES = frozenset(
    tuple(int(octet) for octet in address.split("."))
    for address in ("10.0.2.160", "10.0.2.161", "10.0.2.10", "1.2.3.4")
)
DOCUMENTATION_NETWORKS = frozenset(((192, 0, 2), (198, 51, 100), (203, 0, 113)))  # RFC 5737, TEST-NET-1 to 3
# Six pairs of hex digits joined by one separator, colons or hyphens throughout.
MAC_RE = re.compile(r"(?<![0-9A-Fa-f])[0-9A-Fa-f]{2}([:-])[0-9A-Fa-f]{2}(?:\1[0-9A-Fa-f]{2}){4}(?![0-9A-Fa-f])")
# RFC 7042's documentation range 00:00:5e:00:53:00 to 00:00:5e:00:53:ff (the placeholder MAC
# 00:00:5E:00:53:B1 among them), the all-zero address and the broadcast address name no device.
PASSING_HARDWARE = re.compile(r"00005e0053[0-9a-f]{2}|0{12}|f{12}")
EMAIL_RE = re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b")
DOCUMENTATION_DOMAINS = ("example.com", "example.net", "example.org")  # RFC 2606, also their subdomains
RESERVED_TOP_LEVEL = ("example", "invalid", "test", "localhost")  # RFC 2606 and RFC 6761
NOREPLY_DOMAIN = "users.noreply.github.com"  # GitHub's per-user noreply addresses
# Senders that name no person, as (mailbox, domain): a git remote, GitHub's noreply and the noreply
# of the commit trailers.
PASSING_MAILBOXES = (("git", "github.com"), ("noreply", "github.com"), ("noreply", "anthropic.com"))
# A value that names nothing: a word for no value, a placeholder or a variable (<...>, ${...}, $NAME,
# %NAME%, {...}), or a masked value (asterisks, dots, bullets, an ellipsis).
NO_VALUE = (
    r"(?i:none|empty|blank|unset|off|no|null|nil|n/a|-+|\(none\)|\(empty\)|\(blank\))"
    r"|[<${%].*"
    r"|[*.•…·]+"
)
# A password written after the word that names it and a colon or an equals sign ("password: x",
# "passphrase=x"), quoted or not.
SECRET_RE = re.compile(r"(?i)\bpass(?:word|wd|phrase)\b[ \t]{0,3}[:=][ \t]{0,3}[\"'`]?([^\s\"'`,;|)\]]+)")
# What a password may be and still name none: the placeholder (also with a suffix, "-2") or a value
# that names nothing.
PASSING_SECRET = re.compile(r"TEST-PASSWORD-NOT-REAL(?:-[0-9A-Z]+)?|" + NO_VALUE)
# The TV's identity and its pairing token (docs/scaffold-design.md, section 2), after the word that
# names it and a colon or an equals sign, as the TV's JSON ("KEY": "value"), a log line (key: value)
# or a request's header has it: a UUID after DIID or IFA (the device and advertising ids the TV
# reports, which name the set for good), a value after SERIAL_NUMBER (also "serial number"), and a
# value after AUTH_TOKEN or after the AUTH header the TV's API reads it from, which lets anyone on
# the network control the TV until it is unpaired.
VIZIO_IDENTITY_RE = re.compile(
    r"(?i)(?:\b(?:diid|ifa)\b[\"'`]?[ \t]{0,3}[:=][ \t]{0,3}[\"'`]?"
    r"([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(?![0-9a-f])"
    r"|\bserial[ _-]?number\b[\"'`]?[ \t]{0,3}[:=][ \t]{0,3}[\"'`]?([^\s\"'`,;|)\]]+)"
    r"|\bauth(?:[ _-]?token)?\b[\"'`]?[ \t]{0,3}[:=][ \t]{0,3}[\"'`]?([^\s\"'`,;|)\]]+))"
)
# The identity placeholders: the UUID 00000000-0000-4000-8000-0000000000B1 (and its siblings
# 00000000-0000-4000-8000-0000000000xx) and the all-zero UUID; the serial number VIZTEST0000000A
# (and its siblings), an all-zero value or a word with no digit; the token Zx-TEST-TOKEN-NOT-REAL
# (also with a suffix) or a word of prose in lower case; and, for a serial number or a token, a value
# that names nothing.
PASSING_UUID = re.compile(r"(?i:0{8}-0{4}-40{3}-80{3}-0{10}[0-9a-f]{2}|0{8}-0{4}-0{4}-0{4}-0{12})")
PASSING_SERIAL = re.compile(r"VIZTEST[0-9A-F]{8}|[0-]+|[A-Za-z-]+|" + NO_VALUE)
PASSING_TOKEN = re.compile(r"Zx-TEST-TOKEN-NOT-REAL(?:-[0-9A-Z]+)?|[a-z][a-z_-]*|" + NO_VALUE)


def ipv4_passes(match):
    """Whether the IPv4 rule lets an address through: a placeholder or 1.2.3.4, an address of a
    documentation network, one that is never a host on someone's network (0.x.x.x, which also holds
    four-part version numbers; loopback; 224.x.x.x and above: multicast groups, netmasks, broadcast),
    or no address at all (a number over 255); and, on a line that names a firmware or a version, a
    dotted quad outside the private and link-local ranges, which is a version number there. An address
    in the house subnet is left to that rule, which names it."""
    octets = tuple(int(number) for number in match.groups())
    if max(octets) > 255 or octets[:3] == (10, 0, 1):
        return True
    if octets in PASSING_ADDRESSES or octets[:3] in DOCUMENTATION_NETWORKS:
        return True
    if octets[0] in (0, 127) or octets[0] >= 224:
        return True
    return not is_private(octets) and VERSION_LINE_RE.search(line_of(match)) is not None


def is_private(octets):
    """Whether an address is in a range a LAN uses: 10/8, 172.16/12, 192.168/16, 100.64/10 (carrier
    grade) or 169.254/16 (link-local)."""
    first, second = octets[0], octets[1]
    return (
        first == 10
        or (first == 172 and 16 <= second <= 31)
        or (first == 192 and second == 168)
        or (first == 100 and 64 <= second <= 127)
        or (first == 169 and second == 254)
    )


def line_of(match):
    """The whole line of the text a match was found in."""
    text = match.string
    start = text.rfind("\n", 0, match.start()) + 1
    end = text.find("\n", match.end())
    return text[start:] if end < 0 else text[start:end]


def mac_passes(match):
    return PASSING_HARDWARE.fullmatch(re.sub(r"[:-]", "", match.group(0)).lower()) is not None


def email_passes(match):
    mailbox, _at, domain = match.group(0).lower().rpartition("@")
    if (mailbox, domain) in PASSING_MAILBOXES or domain == NOREPLY_DOMAIN:
        return True
    if any(domain == name or domain.endswith("." + name) for name in DOCUMENTATION_DOMAINS):
        return True
    return domain.rpartition(".")[2] in RESERVED_TOP_LEVEL


def secret_passes(match):
    return PASSING_SECRET.fullmatch(match.group(1)) is not None


def vizio_identity_passes(match):
    uuid, serial, token = match.groups()
    if uuid is not None:
        return PASSING_UUID.fullmatch(uuid) is not None
    if serial is not None:
        return PASSING_SERIAL.fullmatch(serial) is not None
    return PASSING_TOKEN.fullmatch(token) is not None


def never_passes(match):
    return False


# (pattern, what it is, whether a match passes). Every other match refuses the post.
PRIVATE_PATTERNS = (
    (HOUSE_SUBNET_RE, "an address in the house's own subnet", never_passes),
    (IPV4_RE, "an IPv4 address that is neither a documented placeholder nor a textbook example", ipv4_passes),
    (MAC_RE, "a MAC address outside the documentation range 00:00:5e:00:53:xx", mac_passes),
    (EMAIL_RE, "an e-mail address outside the documentation domains", email_passes),
    (
        SECRET_RE,
        "a password after the word that names it (the placeholder is TEST-PASSWORD-NOT-REAL)",
        secret_passes,
    ),
    (
        VIZIO_IDENTITY_RE,
        "a VIZIO identity (DIID, IFA, SERIAL_NUMBER) or auth token (AUTH_TOKEN, AUTH) that is not the placeholder",
        vizio_identity_passes,
    ),
)

REPO_QUERY = """
query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    id
    discussionCategories(first: 25) { nodes { id name slug } }
  }
}
"""

CREATE_MUTATION = """
mutation($repositoryId: ID!, $categoryId: ID!, $title: String!, $body: String!) {
  createDiscussion(input: {repositoryId: $repositoryId, categoryId: $categoryId, title: $title, body: $body}) {
    discussion { id number url }
  }
}
"""

PIN_MUTATION = """
mutation($discussionId: ID!) {
  pinDiscussion(input: {discussionId: $discussionId}) { discussion { number } }
}
"""

TITLES_QUERY = """
query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    discussions(first: 100, orderBy: {field: CREATED_AT, direction: DESC}) { nodes { number title url } }
  }
}
"""

DISCUSSION_QUERY = """
query($owner: String!, $name: String!, $number: Int!) {
  repository(owner: $owner, name: $name) {
    discussion(number: $number) { id url title }
  }
}
"""

COMMENT_MUTATION = """
mutation($discussionId: ID!, $body: String!) {
  addDiscussionComment(input: {discussionId: $discussionId, body: $body}) { comment { url } }
}
"""


class GhError(Exception):
    """A user-facing error: printed to stderr, exit 1."""


# ---------------------------------------------------------------------------
# Talking to gh
# ---------------------------------------------------------------------------


def run_gh(args, stdin=None):
    try:
        return subprocess.run(["gh"] + args, input=stdin, capture_output=True, text=True)
    except FileNotFoundError:
        raise GhError("gh is not installed or not on PATH") from None


def graphql(query, variables):
    """Run one GraphQL document with variables; return its `data` or raise."""
    payload = json.dumps({"query": query, "variables": variables})
    proc = run_gh(["api", "graphql", "--input", "-"], stdin=payload)
    data = None
    if proc.stdout.strip():
        try:
            data = json.loads(proc.stdout)
        except ValueError:
            data = None
    if isinstance(data, dict) and data.get("errors"):
        messages = "; ".join(str(e.get("message", e)) for e in data["errors"])
        raise GhError("GraphQL: " + messages)
    if proc.returncode != 0:
        detail = proc.stderr.strip() or proc.stdout.strip() or "exit %d" % proc.returncode
        raise GhError("gh api graphql failed: " + detail)
    if not isinstance(data, dict) or "data" not in data:
        raise GhError("gh api graphql returned no data: " + proc.stdout[:200])
    return data["data"]


def resolve_repo(spec):
    """owner, name from --repo or from the checkout gh sees."""
    if spec:
        parts = spec.split("/")
        if len(parts) != 2 or not all(parts):
            raise GhError("--repo wants owner/name, got %r" % spec)
        return parts[0], parts[1]
    proc = run_gh(["repo", "view", "--json", "owner,name"])
    if proc.returncode != 0:
        raise GhError("gh repo view failed (run it inside the repository or pass --repo): " + proc.stderr.strip())
    info = json.loads(proc.stdout)
    return info["owner"]["login"], info["name"]


def repo_and_categories(owner, name):
    repo = graphql(REPO_QUERY, {"owner": owner, "name": name})["repository"]
    if repo is None:
        raise GhError("repository %s/%s not found or not readable" % (owner, name))
    return repo["id"], repo["discussionCategories"]["nodes"]


def existing_with_title(owner, name, title):
    """The latest discussions whose title equals `title`."""
    nodes = graphql(TITLES_QUERY, {"owner": owner, "name": name})["repository"]["discussions"]["nodes"]
    return [d for d in nodes if d["title"].strip() == title.strip()]


def pick_category(categories, wanted):
    key = wanted.strip().lower()
    for cat in categories:
        if key in (cat["name"].lower(), cat["slug"].lower()):
            return cat
    names = ", ".join(c["name"] for c in categories)
    raise GhError("no discussion category %r; the repository has: %s" % (wanted, names))


# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------


def refusals(text, what):
    """Reasons to refuse `text`, one per kind of private data it holds, each naming the first
    offending line (never the data itself, so the reason can be quoted anywhere)."""
    found = []
    for pattern, meaning, passes in PRIVATE_PATTERNS:
        for match in pattern.finditer(text):
            if not passes(match):
                line = text.count("\n", 0, match.start()) + 1
                found.append("%s holds %s (line %d)" % (what, meaning, line))
                break
    return found


def read_body(path):
    if path == "-":
        body = sys.stdin.read()
    else:
        with open(path, encoding="utf-8") as handle:
            body = handle.read()
    if not body.strip():
        raise GhError("the body is empty")
    return body


def check_text(body, title):
    problems = refusals(body, "the body")
    if title is not None:
        problems += refusals(title, "the title")
    if len(body) > BODY_LIMIT:
        problems.append("the body is %d characters; GitHub allows %d (trim it)" % (len(body), BODY_LIMIT))
    return problems


# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------


def create(args, body):
    owner, name = resolve_repo(args.repo)
    repo_id, categories = repo_and_categories(owner, name)
    category = pick_category(categories, args.category)
    same = existing_with_title(owner, name, args.title)
    if same and not args.allow_duplicate_title:
        print(
            "refused: a discussion with this title exists: %s (--allow-duplicate-title posts anyway)" % same[0]["url"],
            file=sys.stderr,
        )
        return EXIT_REFUSED
    if args.check:
        print(
            "OK: would post to %s in %s/%s: %r (%d characters%s)"
            % (category["name"], owner, name, args.title, len(body), ", then pin it" if args.pin else "")
        )
        return EXIT_OK
    result = graphql(
        CREATE_MUTATION,
        {
            "repositoryId": repo_id,
            "categoryId": category["id"],
            "title": args.title,
            "body": body,
        },
    )
    discussion = result["createDiscussion"]["discussion"]
    print(discussion["url"])
    if args.pin:
        try:
            graphql(PIN_MUTATION, {"discussionId": discussion["id"]})
            print("pinned", file=sys.stderr)
        except GhError as err:
            if "pinDiscussion" in str(err):
                print(
                    "not pinned: GitHub's API has no pinDiscussion mutation; pin it from the "
                    "discussion's menu in the browser",
                    file=sys.stderr,
                )
            else:
                print("not pinned: %s" % err, file=sys.stderr)
    return EXIT_OK


def comment(args, body):
    owner, name = resolve_repo(args.repo)
    repo = graphql(DISCUSSION_QUERY, {"owner": owner, "name": name, "number": args.comment})["repository"]
    discussion = repo and repo.get("discussion")
    if not discussion:
        raise GhError("no discussion #%d in %s/%s" % (args.comment, owner, name))
    if args.check:
        print(
            "OK: would comment on #%d %r in %s/%s (%d characters)"
            % (args.comment, discussion["title"], owner, name, len(body))
        )
        return EXIT_OK
    result = graphql(COMMENT_MUTATION, {"discussionId": discussion["id"], "body": body})
    print(result["addDiscussionComment"]["comment"]["url"])
    return EXIT_OK


def parse_args(argv):
    parser = argparse.ArgumentParser(
        prog="gh-discussion.py",
        description="Create a GitHub discussion, or comment on one, through gh api graphql.",
        epilog=__doc__.split("\n\n", 1)[1],
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "--category", help="category name or slug (Announcements, General, Ideas, Polls, Q&A, Show and tell)"
    )
    parser.add_argument("--title", help="the discussion's title, YYYY-MM-DD — subject")
    parser.add_argument(
        "--body-file", required=True, metavar="PATH", help="Markdown file holding the body; - reads standard input"
    )
    parser.add_argument("--pin", action="store_true", help="ask GitHub to pin the new discussion (see below)")
    parser.add_argument(
        "--allow-duplicate-title", action="store_true", help="post even if a discussion with the same title exists"
    )
    parser.add_argument(
        "--comment", type=int, metavar="NUMBER", help="append the body as a comment to this discussion instead"
    )
    parser.add_argument("--repo", metavar="OWNER/NAME", help="the repository (default: the one gh resolves here)")
    parser.add_argument(
        "--check", action="store_true", help="run the checks and print what would be posted; post nothing"
    )
    args = parser.parse_args(argv)
    if args.comment is not None:
        if args.category or args.title or args.pin or args.allow_duplicate_title:
            parser.error("--comment takes only --body-file (and --repo, --check)")
    else:
        if not args.category or not args.title:
            parser.error("--category and --title are required to create a discussion")
    return args


def main(argv):
    args = parse_args(argv)
    try:
        body = read_body(args.body_file)
        problems = check_text(body, args.title)
        if problems:
            for problem in problems:
                print("refused: " + problem, file=sys.stderr)
            return EXIT_REFUSED
        if args.comment is not None:
            return comment(args, body)
        return create(args, body)
    except GhError as err:
        print("error: %s" % err, file=sys.stderr)
        return EXIT_ERROR
    except (OSError, KeyError, ValueError) as err:
        print("error: %s" % err, file=sys.stderr)
        return EXIT_ERROR


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
