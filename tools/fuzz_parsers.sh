#!/usr/bin/env bash
# Fuzz the driver's network parsers with the GPU toolkit (#37,
# docs/gpu-tools-design.md section 2). VM-only: CI never runs it; CI replays
# the committed corpus (tests/fixtures/fuzz_corpus.lua) in
# tests/spec/fuzz_corpus_spec.lua.
#
# The toolkit's vzfuzz (~/projects/gpu-toolkit/gpu_toolkit/vzfuzz.py) makes
# the inputs on the shared RTX 4080 (on the CPU when the card is busy):
# mDNS answers in the TV's shape and the TV's JSON replies (seeds from
# tools/fakevizio/model.py), mutated as bytes and, for JSON, as decoded
# trees. Every input goes through tests/fuzz/run_parsers.lua, one lua5.1
# process per core: src/common/mdns.lua and vz/mdns.lua (read, the window,
# hints), vz/proto.lua (classify and every parse_*), vz.inputs and the
# identity check (tests/fuzz/harness.lua says what is checked). Findings (an
# error that escaped a parser, a hang, an error a parser's own pcall caught,
# an answer outside a parser's contract) are written to build/fuzz/ with
# their minimised input and stack.
#
# Usage: tools/fuzz_parsers.sh [--count N] [--seed S] [--family mdns|json|all]
#                              [--rounds R] [--write-fixture] [--select-count N]
#   --count N        inputs per family (default 200000)
#   --seed S         the run's seed (default 1); a seed gives the same inputs
#                    on the GPU and the CPU, whatever JOBS
#   --family F       one family, or all (default)
#   --rounds R       byte-mutation rounds at most per input (default 4)
#   --write-fixture  also rewrite tests/fixtures/fuzz_corpus.lua: inputs
#                    picked by the lines of src/ they run, shrunk, under 200 kB
#                    (needs --family all)
#   --select-count N inputs a family searched for the fixture (default 20000)
# JOBS (environment) caps the processes (default: nproc, fewer when the shared
# machine is short of memory).
#
# Prints "skip fuzz_parsers (...)" and exits 0 when the toolkit or lua5.1 is
# not there. Exit 1 when a parser broke, 2 on a usage error, else 0.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLKIT="${GPU_TOOLKIT:-$HOME/projects/gpu-toolkit}"
PY="$TOOLKIT/.venv/bin/python"

count=200000
seed=1
family=all
rounds=4
select_count=20000
fixture=()
while [[ $# -gt 0 ]]; do
	case "$1" in
		--count) count="${2:?}"; shift 2 ;;
		--seed) seed="${2:?}"; shift 2 ;;
		--family) family="${2:?}"; shift 2 ;;
		--rounds) rounds="${2:?}"; shift 2 ;;
		--select-count) select_count="${2:?}"; shift 2 ;;
		--write-fixture) fixture=(--write-fixture "$ROOT/tests/fixtures/fuzz_corpus.lua"); shift ;;
		-h | --help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
		*) echo "fuzz_parsers.sh: unknown argument: $1" >&2; exit 2 ;;
	esac
done
for n in "$count" "$seed" "$rounds" "$select_count"; do
	if ! [[ "$n" =~ ^[0-9]+$ ]]; then
		echo "fuzz_parsers.sh: not a whole number: $n" >&2
		exit 2
	fi
done
case "$family" in
	mdns | json | all) ;;
	*) echo "fuzz_parsers.sh: --family is mdns, json or all" >&2; exit 2 ;;
esac
if [[ ${#fixture[@]} -gt 0 && "$family" != all ]]; then
	echo "fuzz_parsers.sh: --write-fixture needs --family all" >&2
	exit 2
fi

if [[ ! -x "$PY" || ! -f "$TOOLKIT/gpu_toolkit/vzfuzz.py" ]]; then
	echo "skip fuzz_parsers (no GPU toolkit at $TOOLKIT)"
	exit 0
fi
if ! command -v lua5.1 > /dev/null; then
	echo "skip fuzz_parsers (lua5.1 not installed)"
	exit 0
fi
# dkjson (the specs' JSON library) for the harness, as busted finds it.
if command -v luarocks > /dev/null; then
	eval "$(luarocks path --bin)"
fi

mkdir -p "$ROOT/build/fuzz"
cd "$TOOLKIT"
exec "$PY" -m gpu_toolkit.vzfuzz --repo "$ROOT" --family "$family" --count "$count" --seed "$seed" \
	--rounds "$rounds" --select-count "$select_count" --run-lua --failures "$ROOT/build/fuzz" "${fixture[@]}"
