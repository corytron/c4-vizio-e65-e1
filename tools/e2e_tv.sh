#!/usr/bin/env bash
# The driver end to end against the fake TV (docs/v1-design.md §7, W7): the driver's real Lua run
# in lua5.1 with the fake runtime (tests/helpers/fake_c4.lua), its C4:url transfers carried by curl
# and its UDP (the mDNS query) by a small Python helper over real loopback
# (tests/helpers/real_net.lua) to tools/fakevizio.py. Ported from the owner's AWOL harness
# (corytron/c4-awolvision-driver@e6b117d tools/e2e_projector.sh).
# The scripts (tests/e2e/; lib.lua there is their shared helper, not a script):
#   bridge_selftest.lua   the transport itself: HTTPS through C4:url, the SetOption rules, routes,
#                         an mDNS query through the UDP helper, the TV's clock following the runtime's
#   client_e2e.lua        vz.client and vz.poller against the fake: reads, write-then-verify with
#                         HASHVALs, coalescing, keys, retries, the lost token, reachability
#   discovery_e2e.lua     vz.discovery: find_all by mDNS plus the identity check, find_paired after a move
#   driver_e2e.lua        the driver's own flows through driver.lua; SKIP until it is wired
#   menu_e2e.lua          vz.actions' menu probe: Reset & Admin > Reboot TV gated by its name, decoys never touched
# Not part of `busted tests` or CI: it needs curl, openssl and listening sockets.
# tools/check.sh --only e2e runs it.
#
# Usage: tools/e2e_tv.sh [--script FILE]... [--trace] [--keep]
#   --script  run this Lua script instead of the default ones (repeatable)
#   --trace   print every transfer, datagram and control call of the transport
#   --keep    keep the temporary directory (the fakes' logs and request logs, the scripts' output)
#
# What it does, in a private temporary directory (several runs at once do not meet: their own
# directories, every port of 127.0.0.1 the system's pick):
#   1. one fake per script (python3 -I tools/fakevizio.py, the API, control API and mDNS
#      responder all on port 0 of 127.0.0.1, the mDNS A record 10.0.2.160, placeholder tokens,
#      its certificates, ready file and request log in the directory), all started at once, each
#      ready once its ready file is written. A script adds arguments of its own in comment
#      lines of its first 60 lines (below);
#   2. the scripts, each a lua5.1 of its own beside the others (JOBS at a time), with E2E_READY
#      (its fake's ready file), E2E_TRACE and TMPDIR set; each prints PASS, FAIL and SKIP lines
#      and a summary "e2e: N passed, N failed, N skipped", printed here in the order of the
#      scripts once all have ended, then a total;
#   3. the fakes stopped (also on failure or interruption).
# Exit 0 when every check passed (skips included), 1 when one failed, 2 when the run could not
# start (a tool or file missing, a bad setting, a fake not starting).
#
# A script's settings, comment lines of its first 60 lines (`-- e2e:fake ARGS`): arguments of
# tools/fakevizio.py for its fake, the lines adding up in order: --power on|off,
# --power-mode quickstart|eco, --pin NNNN, --boot-delay S, --option KEY=VALUE, --model M,
# --firmware V, --serial S, --token DEVICE_ID=TOKEN. Words are separated by white space and hold
# no quotes. The harness's own (--port, --bind, --control-port, --mdns, --mdns-address,
# --cert-dir, --ready-file, --log-file, --state-file, --placeholder-tokens, --quiet) are refused.
# A setting the shell cannot make sense of exits 2 before any fake starts, naming the script.
#
# Environment:
#   JOBS   how many scripts run at once (default: nproc)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
# luarocks' per-user path (dkjson) is set only in interactive shells.
if [[ -z "${LUA_PATH:-}" ]] && command -v luarocks >/dev/null 2>&1; then
	eval "$(luarocks path --bin)"
fi

# The fake's mDNS A record: the placeholder TV address, which real_net routes to the fake.
TV_LABEL="10.0.2.160"

SCRIPTS=()
TRACE=""
KEEP=""
while [[ $# -gt 0 ]]; do
	case "$1" in
	--script)
		[[ $# -ge 2 ]] || {
			echo "e2e: --script needs a file" >&2
			exit 2
		}
		SCRIPTS+=("$2")
		shift 2
		;;
	--trace)
		TRACE=1
		shift
		;;
	--keep)
		KEEP=1
		shift
		;;
	-h | --help)
		sed -n '2,/^set -euo/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'
		exit 0
		;;
	*)
		echo "e2e: unknown argument $1 (see --help)" >&2
		exit 2
		;;
	esac
done

if [[ ${#SCRIPTS[@]} -eq 0 ]]; then
	SCRIPTS=(tests/e2e/bridge_selftest.lua)
	for path in tests/e2e/*_e2e.lua; do
		[[ -f "$path" ]] && SCRIPTS+=("$path")
	done
fi

for file in "${SCRIPTS[@]}"; do
	if [[ ! -f "$file" ]]; then
		echo "e2e: $file is missing" >&2
		exit 2
	fi
done

# The settings of each script (see the header), read before anything starts; a bad one is a
# usage error. FAKE_ARGS[i] holds the words of its fake's extra arguments.
FAKE_ARGS=()
setting_lines() {
	head -n 60 "$1" | sed -n -E 's/^-- e2e:fake[[:space:]]+(.*[^[:space:]])[[:space:]]*$/\1/p'
}
fail_setting() {
	echo "e2e: $1: $2" >&2
	exit 2
}
for i in "${!SCRIPTS[@]}"; do
	args=""
	while IFS= read -r line; do
		[[ -n "$line" ]] && args+="${args:+ }$line"
	done < <(setting_lines "${SCRIPTS[$i]}")
	words=()
	[[ -z "$args" ]] || read -r -a words <<<"$args"
	for ((w = 0; w < ${#words[@]}; w++)); do
		word="${words[$w]}"
		case "$word" in
		--power | --power-mode | --pin | --boot-delay | --option | --model | --firmware | --serial | --token)
			[[ $((w + 1)) -lt ${#words[@]} ]] || fail_setting "${SCRIPTS[$i]}" "'-- e2e:fake' ends after $word"
			w=$((w + 1))
			value="${words[$w]}"
			[[ "$value" =~ ^[A-Za-z0-9_.,=:+/@-]+$ ]] ||
				fail_setting "${SCRIPTS[$i]}" "'$value' after $word is not a plain word"
			case "$word" in
			--power) [[ "$value" =~ ^(on|off)$ ]] || fail_setting "${SCRIPTS[$i]}" "--power is on or off, not $value" ;;
			--power-mode)
				[[ "$value" =~ ^(quickstart|eco)$ ]] ||
					fail_setting "${SCRIPTS[$i]}" "--power-mode is quickstart or eco, not $value"
				;;
			--pin) [[ "$value" =~ ^[0-9]{4}$ ]] || fail_setting "${SCRIPTS[$i]}" "--pin is four digits, not $value" ;;
			--boot-delay)
				[[ "$value" =~ ^[0-9]+([.][0-9]+)?$ ]] ||
					fail_setting "${SCRIPTS[$i]}" "--boot-delay is seconds, not $value"
				;;
			--option | --token)
				[[ "$value" == ?*=* ]] || fail_setting "${SCRIPTS[$i]}" "$word takes KEY=VALUE, not $value"
				;;
			esac
			;;
		*)
			fail_setting "${SCRIPTS[$i]}" "'-- e2e:fake' may carry --power, --power-mode, --pin, --boot-delay, --option, --model, --firmware, --serial and --token, not '$word'"
			;;
		esac
	done
	FAKE_ARGS[i]="$args"
done

for tool in curl lua5.1 python3 openssl; do
	if ! command -v "$tool" >/dev/null 2>&1; then
		echo "e2e: $tool is not installed" >&2
		exit 2
	fi
done
for file in tools/fakevizio.py tests/helpers/real_net.lua tests/helpers/fake_c4.lua tests/e2e/lib.lua; do
	if [[ ! -f "$file" ]]; then
		echo "e2e: $file is missing" >&2
		exit 2
	fi
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/c4e2e-tv.XXXXXX")"
case "$WORK" in
*[[:space:]]* | *\'*)
	echo "e2e: the temporary directory $WORK holds white space or a quote; set TMPDIR to a plain path" >&2
	rm -rf "$WORK"
	exit 2
	;;
esac
FAKE_PIDS=()

# shellcheck disable=SC2317,SC2329 # run by the EXIT trap
cleanup() {
	local pid
	for pid in "${FAKE_PIDS[@]}"; do
		kill "$pid" 2>/dev/null || true
		wait "$pid" 2>/dev/null || true
	done
	if [[ -n "$KEEP" ]]; then
		echo "e2e: kept $WORK"
	else
		rm -rf "$WORK"
	fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# 1. The fakes, one per script.
for i in "${!SCRIPTS[@]}"; do
	words=()
	[[ -z "${FAKE_ARGS[$i]}" ]] || read -r -a words <<<"${FAKE_ARGS[$i]}"
	mkdir -m 700 "$WORK/fake-$i"
	TMPDIR="$WORK/fake-$i" python3 -I tools/fakevizio.py --port 0 --bind 127.0.0.1 --control-port 0 \
		--mdns 0 --mdns-address "$TV_LABEL" --placeholder-tokens --quiet \
		--cert-dir "$WORK/fake-$i/certs" --ready-file "$WORK/fake-$i/ready.json" \
		--log-file "$WORK/fake-$i/requests.jsonl" "${words[@]}" >"$WORK/fake-$i/fake.log" 2>&1 &
	FAKE_PIDS[i]=$!
done
for i in "${!SCRIPTS[@]}"; do
	started=""
	for _ in $(seq 1 100); do
		if [[ -s "$WORK/fake-$i/ready.json" ]]; then
			started=1
			break
		fi
		if ! kill -0 "${FAKE_PIDS[$i]}" 2>/dev/null; then
			echo "e2e: the fake for ${SCRIPTS[$i]} exited at start:" >&2
			cat "$WORK/fake-$i/fake.log" >&2
			exit 2
		fi
		sleep 0.2
	done
	if [[ -z "$started" ]]; then
		echo "e2e: the fake for ${SCRIPTS[$i]} did not start within 20 s:" >&2
		cat "$WORK/fake-$i/fake.log" >&2
		exit 2
	fi
done

# 2. The scripts, each a lua5.1 of its own, JOBS at a time.
run_script() {
	local i="$1"
	set +e
	E2E_READY="$WORK/fake-$i/ready.json" \
		E2E_TRACE="$TRACE" \
		TMPDIR="$WORK" \
		lua5.1 "${SCRIPTS[$i]}" >"$WORK/out-$i.txt" 2>&1
	echo "$?" >"$WORK/exit-$i"
}

JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
[[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || JOBS=1
pids=()
for i in "${!SCRIPTS[@]}"; do
	while [[ "$(jobs -rp | wc -l)" -gt "$((JOBS + ${#FAKE_PIDS[@]} - 1))" ]]; do
		wait -n 2>/dev/null || true
	done
	run_script "$i" &
	pids+=("$!")
done
for pid in "${pids[@]}"; do
	wait "$pid" 2>/dev/null || true
done

status=0
total_pass=0
total_fail=0
total_skip=0
for i in "${!SCRIPTS[@]}"; do
	echo "e2e: ${SCRIPTS[$i]}"
	cat "$WORK/out-$i.txt"
	code="$(cat "$WORK/exit-$i" 2>/dev/null || echo 2)"
	summary="$(grep -E '^e2e: [0-9]+ passed, [0-9]+ failed, [0-9]+ skipped$' "$WORK/out-$i.txt" | tail -n 1 || true)"
	if [[ -z "$summary" ]]; then
		echo "e2e: ${SCRIPTS[$i]} ended without its summary (exit $code)"
		status=1
		continue
	fi
	read -r p f k <<<"$(sed -E 's/^e2e: ([0-9]+) passed, ([0-9]+) failed, ([0-9]+) skipped$/\1 \2 \3/' <<<"$summary")"
	total_pass=$((total_pass + p))
	total_fail=$((total_fail + f))
	total_skip=$((total_skip + k))
	if [[ "$code" -ne 0 || "$f" -ne 0 ]]; then
		status=1
	fi
done
if [[ ${#SCRIPTS[@]} -gt 1 ]]; then
	echo "e2e total: $total_pass passed, $total_fail failed, $total_skip skipped"
fi

# 3. The fakes stopped (the trap kills them on any other way out).
for i in "${!SCRIPTS[@]}"; do
	kill -TERM "${FAKE_PIDS[$i]}" 2>/dev/null || true
done
for i in "${!SCRIPTS[@]}"; do
	for _ in $(seq 1 50); do
		if ! kill -0 "${FAKE_PIDS[$i]}" 2>/dev/null; then
			break
		fi
		sleep 0.1
	done
done
if [[ "$status" -ne 0 ]]; then
	for i in "${!SCRIPTS[@]}"; do
		echo "e2e: the last lines of the fake for ${SCRIPTS[$i]}:"
		tail -n 20 "$WORK/fake-$i/fake.log" || true
	done
	if [[ -z "$KEEP" ]]; then
		echo "e2e: run again with --keep to keep the fakes' logs and request logs"
	fi
fi
exit "$status"
