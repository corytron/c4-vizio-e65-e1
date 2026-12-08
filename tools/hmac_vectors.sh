#!/usr/bin/env bash
# The driver's pure-Lua SHA-256 and HMAC-SHA256 (devloop.lua_sha256 and devloop.lua_hmac_sha256,
# src/common/devloop.lua: what checks the dev loop's signatures when C4:HMAC is missing or fails
# its self-test) against vectors the GPU computes in bulk, gpu_toolkit.hmacvec of
# ~/projects/gpu-toolkit (docs/gpu-tools-design.md section 1, #36). VM-only: CI never runs it;
# tests/spec/hmac_vectors_spec.lua checks the committed fixture there, on the CPU.
#
# Usage: tools/hmac_vectors.sh [--count N] [--seed S] [--write-fixture] [--keep]
#   --count N        vectors to generate and check (default 20000)
#   --seed S         the generator's seed (default 36), the fixture's too
#   --write-fixture  also regenerate tests/fixtures/hmac_vectors.lua: 600 vectors whose keys and
#                    messages are slices of one 4096-byte pool (every message length from 0 to
#                    256 bytes, 75 messages of 257 to 1024, every key class), under 200 kB
#   --keep           keep the working directory under build/ (the vectors, each process's log)
#
# What it does:
#   1. gpu_toolkit.hmacvec writes the vectors as JSON lines into a private directory under
#      build/ (the GPU computes every digest when the shared card has room, the CPU otherwise;
#      hashlib and hmac recompute 2000 of them every run, and it writes nothing when they
#      disagree);
#   2. tests/vectors/hmac_check.lua checks every vector under each interpreter, the file split
#      round-robin into one share per process, JOBS processes at once;
#   3. one line per interpreter: "ok", or "FAIL" with the number of mismatches and the smallest
#      failing vector of each kind (sha256, hmac_sha256) in full, the minimal case to report.
#
# Environment:
#   GPU_TOOLKIT  the toolkit's checkout (default ~/projects/gpu-toolkit); without it, its .venv
#                or gpu_toolkit/hmacvec.py the script prints "skip ..." and exits 0
#   LUA          the interpreters to check under, separated by spaces (default: lua5.1 and
#                luajit, those installed; the controller runs drivers under LuaJIT)
#   JOBS         Lua processes at once (default: nproc)
#
# Exit 0 when every vector agrees (or on skip), 1 on a mismatch, a failed cross-check or a
# fixture over 200 kB, 2 when the run could not start.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

FIXTURE=tests/fixtures/hmac_vectors.lua
FIXTURE_ARGS=(--count 600 --pool 4096 --long-max 1024)
FIXTURE_MAX_BYTES=204800
CHECKER=tests/vectors/hmac_check.lua

usage() {
	echo "usage: tools/hmac_vectors.sh [--count N] [--seed S] [--write-fixture] [--keep]" >&2
}

count=20000
seed=36
write_fixture=no
keep=no
while [[ $# -gt 0 ]]; do
	case "$1" in
		--count | --seed)
			if [[ $# -lt 2 || ! "$2" =~ ^[0-9]+$ ]]; then
				echo "hmac_vectors: $1 takes a whole number" >&2
				usage
				exit 2
			fi
			if [[ "$1" == --count ]]; then count="$2"; else seed="$2"; fi
			shift 2
			;;
		--write-fixture)
			write_fixture=yes
			shift
			;;
		--keep)
			keep=yes
			shift
			;;
		-h | --help)
			usage
			exit 0
			;;
		*)
			echo "hmac_vectors: unknown argument: $1" >&2
			usage
			exit 2
			;;
	esac
done

toolkit="${GPU_TOOLKIT:-$HOME/projects/gpu-toolkit}"
python="$toolkit/.venv/bin/python"
if [[ ! -x "$python" || ! -f "$toolkit/gpu_toolkit/hmacvec.py" ]]; then
	echo "skip hmac_vectors: no GPU toolkit ($toolkit with .venv and gpu_toolkit/hmacvec.py)"
	exit 0
fi

luas=()
if [[ -n "${LUA:-}" ]]; then
	read -r -a luas <<<"$LUA"
else
	for lua in lua5.1 luajit; do
		if command -v "$lua" >/dev/null 2>&1; then
			luas+=("$lua")
		fi
	done
fi
if [[ ${#luas[@]} -eq 0 ]]; then
	echo "hmac_vectors: no Lua interpreter (lua5.1 or luajit, or LUA)" >&2
	exit 2
fi
for lua in "${luas[@]}"; do
	if ! command -v "$lua" >/dev/null 2>&1; then
		echo "hmac_vectors: $lua is not installed" >&2
		exit 2
	fi
done

if [[ -n "${JOBS:-}" ]]; then
	if [[ ! "$JOBS" =~ ^[1-9][0-9]*$ ]]; then
		echo "hmac_vectors: JOBS must be a whole number from 1, not '$JOBS'" >&2
		exit 2
	fi
	max_jobs="$JOBS"
else
	max_jobs="$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1)"
fi

# Large files stay off the shared /tmp: the vectors go under build/ (ignored by git).
mkdir -p build
work="$(mktemp -d "$ROOT/build/hmac-vectors.XXXXXX")"
failed=no
finish() {
	if [[ "$keep" == yes || "$failed" == yes ]]; then
		echo "hmac_vectors: kept $work"
	else
		rm -rf "$work"
	fi
}
trap finish EXIT

# gpu_toolkit.hmacvec with these arguments into the file $1; runs from the toolkit's checkout,
# where its package is (the toolkit is not installed into its venv).
generate() {
	local out="$1"
	shift
	(cd "$toolkit" && "$python" -m gpu_toolkit.hmacvec "$@" --out "$out")
}

# Seconds since $1 (an $EPOCHREALTIME), to a tenth.
since() {
	awk -v a="$1" -v b="$EPOCHREALTIME" 'BEGIN { printf "%.1f", b - a }'
}

# Check every line of the vector file $1 under each interpreter; prints one result line each
# and returns 1 when one of them mismatched or could not run.
check_file() {
	local file="$1" lines shares rc=0 lua name k running=0 start
	lines="$(wc -l <"$file")"
	shares=$(((lines + 199) / 200))
	if [[ "$shares" -gt "$max_jobs" ]]; then shares="$max_jobs"; fi
	if [[ "$shares" -lt 1 ]]; then shares=1; fi
	start="$EPOCHREALTIME"
	for lua in "${luas[@]}"; do
		name="${lua##*/}"
		for ((k = 0; k < shares; k++)); do
			if [[ "$running" -ge "$max_jobs" ]]; then
				wait -n || true
				running=$((running - 1))
			fi
			(
				status=0
				"$lua" "$CHECKER" --shard "$k/$shares" "$file" >"$work/$name.$k.log" 2>&1 || status=$?
				echo "$status" >"$work/$name.$k.rc"
			) &
			running=$((running + 1))
		done
	done
	wait
	local elapsed checked mismatched status log
	elapsed="$(since "$start")"
	for lua in "${luas[@]}"; do
		name="${lua##*/}"
		checked=0
		mismatched=0
		for ((k = 0; k < shares; k++)); do
			log="$work/$name.$k.log"
			status="$(cat "$work/$name.$k.rc" 2>/dev/null || echo none)"
			if [[ "$status" != 0 && "$status" != 1 ]]; then
				echo "FAIL $name: share $k/$shares could not run (exit $status):"
				sed 's/^/  /' "$log"
				rc=1
				continue
			fi
			read -r c m < <(awk '/^hmac_check: .* vectors, .* mismatched$/ { print $(NF - 3), $(NF - 1) }' "$log")
			checked=$((checked + ${c:-0}))
			mismatched=$((mismatched + ${m:-0}))
		done
		if [[ "$checked" -ne "$lines" ]]; then
			echo "FAIL $name: checked $checked of $lines vectors"
			rc=1
		elif [[ "$mismatched" -gt 0 ]]; then
			echo "FAIL $name: $mismatched mismatch(es) in $lines vectors; the smallest failing vector of each kind:"
			# MISMATCH <kind> <size> ...: per kind, the line with the fewest key and message bytes.
			cat "$work/$name".*.log | grep '^MISMATCH ' | sort -k2,2 -k3,3n | awk '$2 != seen { seen = $2; print "  " $0 }'
			rc=1
		else
			echo "ok $name: $lines vectors, sha256 and hmac_sha256 agree ($shares processes each; ${elapsed} s for ${luas[*]})"
		fi
	done
	rm -f "$work"/*.log "$work"/*.rc
	return "$rc"
}

start="$EPOCHREALTIME"
if ! generate "$work/vectors.jsonl" --count "$count" --seed "$seed"; then
	echo "FAIL hmac_vectors: gpu_toolkit.hmacvec failed (a cross-check with hashlib/hmac, or the run itself)"
	failed=yes
	exit 1
fi
echo "hmac_vectors: $count vectors generated in $(since "$start") s; checking under ${luas[*]}"
if ! check_file "$work/vectors.jsonl"; then
	failed=yes
fi

if [[ "$write_fixture" == yes ]]; then
	if ! generate "$work/fixture.jsonl" "${FIXTURE_ARGS[@]}" --seed "$seed"; then
		echo "FAIL hmac_vectors: gpu_toolkit.hmacvec failed on the fixture's vectors"
		failed=yes
		exit 1
	fi
	mkdir -p "$(dirname "$FIXTURE")"
	status=0
	"${luas[0]}" "$CHECKER" --write-fixture "$FIXTURE" \
		--source "gpu_toolkit.hmacvec ${FIXTURE_ARGS[*]} --seed $seed" "$work/fixture.jsonl" || status=$?
	if [[ "$status" -ne 0 ]]; then
		echo "FAIL hmac_vectors: the fixture's vectors (exit $status; a mismatch is written all the same)"
		failed=yes
	fi
	size="$(wc -c <"$FIXTURE")"
	if [[ "$size" -ge "$FIXTURE_MAX_BYTES" ]]; then
		echo "FAIL hmac_vectors: $FIXTURE is $size bytes, over $FIXTURE_MAX_BYTES"
		failed=yes
	else
		echo "hmac_vectors: $FIXTURE is $size bytes"
	fi
fi

if [[ "$failed" == yes ]]; then
	exit 1
fi
