#!/usr/bin/env bash
# tvsim (#38, docs/gpu-tools-design.md section 3, docs/tvsim-model.md): a Monte Carlo of the
# driver's power sequence, state poll and proxy notifications on the host's shared GPU, its
# counterexamples replayed against the real Lua. VM-only: it needs ~/projects/gpu-toolkit
# (gpu_toolkit.tvsim) and prints "skip" and succeeds without it; nothing shipped and no CI job
# depends on it (CI replays the committed fixture, tests/spec/tvsim_replay_spec.lua).
#
# What it does:
#   1. runs N timelines (default 10^6) of the model (python -m gpu_toolkit.tvsim; the toolkit's
#      gpu.acquire() picks the GPU, or the CPU when the card is busy), which prints the count of
#      each invariant's violations and keeps a few counterexamples and passing timelines per
#      invariant, with its hand-written ones, as cases (build/tvsim/cases.lua);
#   2. replays every kept case against the real driver (lua5.1 tests/helpers/tvsim_run.lua: the
#      fake runtime, a modelled TV and proxy) and sorts them: agree, REAL BUG (the real Lua breaks
#      the invariant too) or MODEL ERROR (it does not: the model is wrong and must be fixed);
#   3. with --write-fixture, writes tests/fixtures/tvsim_cases.lua from the cases both agree on:
#      the passing ones, and the real bugs (pending in the spec, with --issue's number).
#
# Usage: tools/tvsim.sh [--trials N] [--seed S] [--examples K] [--lossy P] [--issue N]
#                       [--write-fixture] [--trace NAME|N]
#   --trials N        timelines to run (default 1000000)
#   --seed S          the model's seed (default 1); a trial replays exactly from (seed, id)
#   --examples K      counterexamples and passing timelines kept per invariant (default 3)
#   --lossy P         share of timelines with windows of lost answers (default 0.15)
#   --issue N         the issue a new real bug's fixture case names (default 38)
#   --write-fixture   write tests/fixtures/tvsim_cases.lua
#   --trace NAME|N    print that case's event list and the driver's log in the replay
#
# Exit 0 when every kept case agrees between the model and the real driver and every real bug
# found is one the fixture already holds (pending); 1 on a model error, a new real bug, or a
# failure of either half; 2 on a usage error.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
# luarocks' per-user path (dkjson) is set only in interactive shells.
if [[ -z "${LUA_PATH:-}" ]] && command -v luarocks >/dev/null 2>&1; then
	eval "$(luarocks path --bin)"
fi

TOOLKIT="${GPU_TOOLKIT:-$HOME/projects/gpu-toolkit}"
PYTHON="$TOOLKIT/.venv/bin/python"
FIXTURE="tests/fixtures/tvsim_cases.lua"

trials=1000000
seed=1
examples=3
lossy=0.15
issue=38
write=no
trace=""

usage() {
	echo "usage: tools/tvsim.sh [--trials N] [--seed S] [--examples K] [--lossy P] [--issue N] [--write-fixture] [--trace NAME|N]" >&2
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--trials | --seed | --examples | --lossy | --issue | --trace)
			if [[ $# -lt 2 ]]; then
				usage
				exit 2
			fi
			case "$1" in
				--trials) trials="$2" ;;
				--seed) seed="$2" ;;
				--examples) examples="$2" ;;
				--lossy) lossy="$2" ;;
				--issue) issue="$2" ;;
				--trace) trace="$2" ;;
			esac
			shift 2
			;;
		--write-fixture)
			write=yes
			shift
			;;
		-h | --help)
			usage
			exit 0
			;;
		*)
			usage
			exit 2
			;;
	esac
done
for n in "$trials" "$seed" "$examples" "$issue"; do
	if ! [[ "$n" =~ ^[0-9]+$ ]]; then
		echo "tvsim.sh: not a whole number: $n" >&2
		exit 2
	fi
done

if [[ ! -x "$PYTHON" || ! -f "$TOOLKIT/gpu_toolkit/tvsim.py" ]]; then
	echo "skip tvsim (no $TOOLKIT with gpu_toolkit.tvsim)"
	exit 0
fi
if ! command -v lua5.1 >/dev/null 2>&1; then
	echo "skip tvsim (lua5.1 not installed)"
	exit 0
fi

WORK="$ROOT/build/tvsim"
mkdir -p "$WORK"
CASES="$WORK/cases.lua"

echo "tvsim: $trials timelines, seed $seed (python -m gpu_toolkit.tvsim)"
(cd "$TOOLKIT" && "$PYTHON" -m gpu_toolkit.tvsim --trials "$trials" --seed "$seed" --examples "$examples" \
	--lossy "$lossy" --lua "$CASES")

args=("$CASES" --issue "$issue")
if [[ -f "$FIXTURE" ]]; then
	args+=(--known "$FIXTURE")
fi
if [[ "$write" == yes ]]; then
	args+=(--write "$FIXTURE")
fi
if [[ -n "$trace" ]]; then
	args+=(--trace "$trace")
fi
echo "tvsim: the kept timelines against the real driver (tests/helpers/tvsim_run.lua)"
lua5.1 tests/helpers/tvsim_run.lua "${args[@]}"
