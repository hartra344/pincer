#!/usr/bin/env bash
# Runs the unit tests and every PincerChecks mode side by side, each live mode against its own
# fresh mock gateway. CI runs it after `swift build --build-tests`; locally, build first too.
#
#   scripts/run-checks.sh [extra swift flags…]
#
# Env: CHECKS_LOG_DIR (default: a temp folder), CHECKS_PORT_BASE (default 18801; uses 6 ports).
# CHECKS_SHARD picks a subset for CI's parallel jobs: `unit` (the unit tests, then the solo perf tests;
# needs `swift build --build-tests`), `checks` (every PincerChecks mode, then the solo perf smoke; needs
# only the PincerChecks product) or `all` (the default: both).
# CHECKS_PROGRESS_INTERVAL defaults to 30s; fractional intervals are for the owned harness only.
set -uo pipefail
cd "$(dirname "$0")/.."

SWIFT_FLAGS=("$@")
LOGS="${CHECKS_LOG_DIR:-$(mktemp -d)}"
PORT_BASE="${CHECKS_PORT_BASE:-18801}"
SHARD="${CHECKS_SHARD:-all}"
case "$SHARD" in all|unit|checks) ;; *) echo "CHECKS_SHARD must be all, unit or checks, not $SHARD"; exit 1 ;; esac
runs() { [ "$SHARD" = all ] || [ "$SHARD" = "$1" ]; }
mkdir -p "$LOGS"
export PINCER_KEYCHAIN=memory

BIN="$(swift build --show-bin-path ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"})" || exit 1
CHECKS="$BIN/PincerChecks"
if runs checks; then
    [ -x "$CHECKS" ] || { echo "No $CHECKS: build first (swift build --build-tests)"; exit 1; }
    [ -d mock-gateway/node_modules ] || { echo "Run npm ci in mock-gateway first"; exit 1; }
fi

mocks=()
mock_names=()
mock_ports=()
progress_pid=""
stop_progress() {
    if [ -n "$progress_pid" ]; then
        kill "$progress_pid" 2>/dev/null || true
        wait "$progress_pid" 2>/dev/null || true
        progress_pid=""
    fi
}
cleanup() {
    stop_progress
    for pid in ${mocks[@]+"${mocks[@]}"}; do kill "$pid" 2>/dev/null; done
    # Reap them too: a mock still shutting down after we exit races whoever cleans up its log directory.
    for pid in ${mocks[@]+"${mocks[@]}"}; do wait "$pid" 2>/dev/null; done
}
trap cleanup EXIT

# name, port, env… → a mock on that port, logging to $LOGS/mock-name.log
start_mock() {
    local name=$1 port=$2
    shift 2
    if nc -z 127.0.0.1 "$port" 2>/dev/null; then
        echo "Port $port is already in use; set CHECKS_PORT_BASE to another range"
        exit 1
    fi
    env PORT="$port" "$@" node mock-gateway/server.mjs > "$LOGS/mock-$name.log" 2>&1 &
    mocks+=($!)
    mock_names+=("$name")
    mock_ports+=("$port")
}

# Waits up to 30s for every mock to listen, polling every 0.05s. Fails with the mock's log as soon
# as one exits or times out.
wait_for_mocks() {
    local i name port deadline=$((SECONDS + 30))
    for i in "${!mocks[@]}"; do
        name=${mock_names[$i]} port=${mock_ports[$i]}
        until nc -z 127.0.0.1 "$port" 2>/dev/null; do
            if ! kill -0 "${mocks[$i]}" 2>/dev/null; then
                echo "Mock $name (port $port) exited before listening:"
                cat "$LOGS/mock-$name.log"
                exit 1
            fi
            if [ "$SECONDS" -ge "$deadline" ]; then
                echo "Mock $name (port $port) didn't start within 30s:"
                cat "$LOGS/mock-$name.log"
                exit 1
            fi
            sleep 0.05
        done
    done
}

# Mocks start just before the checks: some of their seeded data expires minutes after launch.
if runs checks; then
    start_mock core $((PORT_BASE))
    start_mock extras $((PORT_BASE + 1)) MOCK_LONG_CHAT=400
    start_mock no-usage $((PORT_BASE + 2)) MOCK_NO_USAGE=1
    start_mock no-reply-to $((PORT_BASE + 3)) MOCK_NO_REPLY_TO=1
    start_mock reconnect $((PORT_BASE + 4))
    start_mock no-session-reactions $((PORT_BASE + 5)) MOCK_NO_REACTIONS=1
    wait_for_mocks
fi

names=()
pids=()
# name, command… → runs in the background, logging to $LOGS/name.log and its duration to name.seconds
lane() {
    local name=$1
    shift
    # A reused log directory must not identify an older invocation as this lane's completion.
    rm -f "$LOGS/$name.seconds"
    (
        start=$(date +%s)
        "$@"
        code=$?
        echo $(($(date +%s) - start)) > "$LOGS/$name.seconds"
        exit $code
    ) > "$LOGS/$name.log" 2>&1 &
    names+=("$name")
    pids+=($!)
}

# command… → runs `swift test`, failing an exit 0 unless every Swift Testing run it started printed its
# final summary: something that stops the main run loop can end the runner mid-suite (#920).
complete_swift_test() {
    local out code started finished
    out=$(mktemp)
    "$@" 2>&1 | tee "$out"
    code=${PIPESTATUS[0]}
    started=$(grep -c 'Test run started\.' "$out")
    finished=$(grep -cE 'Test run with [0-9]+ tests? .*(passed|failed) after' "$out")
    rm -f "$out"
    if [ "$code" -eq 0 ] && { [ "$started" -eq 0 ] || [ "$finished" -lt "$started" ]; }; then
        echo "✗ swift test exited 0 but only $finished of $started test runs finished (#920)"
        return 1
    fi
    [ "$code" -eq 0 ] || [ "$finished" -ge "$started" ] || echo "✗ swift test exited $code before its test run finished"
    return "$code"
}
# The guard must reject a run that stops after its start line and accept a finished one.
if complete_swift_test printf '◇ Test run started.\n' > /dev/null ||
    ! complete_swift_test printf '◇ Test run started.\n✔ Test run with 2 tests in 1 suite passed after 0.1 seconds.\n' > /dev/null; then
    echo "complete_swift_test is broken"
    exit 1
fi
# …and fail a helper abort outright: it is never retried, even when a second attempt would pass.
abort_once=$(mktemp -u)
if complete_swift_test sh -c "if [ -e '$abort_once' ]; then printf '◇ Test run started.\\n✔ Test run with 1 test in 1 suite passed after 0.1 seconds.\\n'; else : > '$abort_once'; printf '◇ Test run started.\\nerror: unexpected signal code 6\\n'; exit 1; fi" > /dev/null; then
    rm -f "$abort_once"
    echo "complete_swift_test accepts a helper abort"
    exit 1
fi
rm -f "$abort_once"

# Node makes a pipe it writes to non-blocking (O_NONBLOCK lives on the shared open file, not the fd), so
# while the progress helper shared our stdout, printing a big lane log could fail with EAGAIN ("echo:
# write error: Resource temporarily unavailable") and drop the log or fail CI (#1010). The helper gets
# its own pipe, and stdout is put back to blocking before each lane's log is printed.
# scripts/test_checks_pending_progress.py checks the helper never writes to our stdout.
start_progress() {
    node scripts/checks-pending-progress.mjs "$@" > >(cat) &
    progress_pid=$!
}
blocking_stdout() {
    perl -MFcntl -e 'my $f = fcntl(STDOUT, F_GETFL, 0) // exit 0;
        exit 0 unless $f & O_NONBLOCK; fcntl(STDOUT, F_SETFL, $f & ~O_NONBLOCK) or exit 1'
}

url() { echo "ws://127.0.0.1:$(($PORT_BASE + $1))"; }
fast=(env PINCER_DEMO_DELAY_SCALE=0.2)
# Only the plain run does the offline suite (including Shortcuts & Siri); mode runs use their own suites.
# All of these share the CPU, so none enforces the perf smoke budgets (their timings are just
# reported); a separate run enforces them afterwards, alone.
# Swift Testing otherwise starts every test at once; on a few-core runner the timeout-bounded
# tests then starve each other (#920). Override with PINCER_TEST_WIDTH.
if runs unit; then
    lane unit-tests complete_swift_test swift test --skip-build --parallel \
        --experimental-maximum-parallelization-width "${PINCER_TEST_WIDTH:-4}" ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
fi
if runs checks; then
    lane self-checks "$CHECKS" --skip-perf-budgets
    lane demo-core "${fast[@]}" "$CHECKS" --skip-perf-budgets --demo-core
    lane demo-extras "${fast[@]}" "$CHECKS" --skip-perf-budgets --demo-extras
    lane live-core "${fast[@]}" "$CHECKS" --skip-perf-budgets --live-core "$(url 0)" dev-token
    lane live-extras "${fast[@]}" "$CHECKS" --skip-perf-budgets --live-extras "$(url 1)" dev-token
    lane live-no-usage "$CHECKS" --skip-perf-budgets --live-no-usage "$(url 2)" dev-token
    lane live-no-reply-to "$CHECKS" --skip-perf-budgets --live-no-reply-to "$(url 3)" dev-token
    lane live-reconnect "$CHECKS" --skip-perf-budgets --live-reconnect "$(url 4)" dev-token
    lane live-no-session-reactions "$CHECKS" --skip-perf-budgets --live-no-session-reactions "$(url 5)" dev-token
fi

status=0
summary=()
# Waits for lanes from index $1 on, then prints their logs and adds them to the summary.
report() {
    local i name result seconds
    local progress_lanes=()
    for ((i = $1; i < ${#pids[@]}; i++)); do
        progress_lanes+=("${names[$i]}=${pids[$i]}")
    done
    # The solo performance lanes must keep the CPU to themselves.
    if [ "$1" -eq 0 ]; then
        start_progress "$LOGS" "${CHECKS_PROGRESS_INTERVAL:-30}" "${progress_lanes[@]}"
    fi
    for ((i = $1; i < ${#pids[@]}; i++)); do
        name=${names[$i]}
        if wait "${pids[$i]}"; then result=passed; else result=FAILED; status=1; fi
        blocking_stdout
        seconds=$(cat "$LOGS/$name.seconds" 2>/dev/null || echo "?")
        echo "::group::$name ($result)"
        cat "$LOGS/$name.log"
        echo "::endgroup::"
        summary+=("$(printf '%-18s %-7s %4ss  %s' "$name" "$result" "$seconds" "$(tail -n 1 "$LOGS/$name.log")")")
    done
    stop_progress
}
report 0
# The perf smoke budgets are wall-clock, so they only mean something with the CPU to themselves.
# Likewise the unit tests' perf budgets: the parallel lane above only holds them to a generous
# ceiling (`PerfBudget` in Tests/PincerKitTests/Support.swift); this solo run enforces them.
# On CI (CI=true) the wall-clock *ratios* are only reported, even here, since shared runners are too
# noisy for them; the counter checks and absolute ceilings still apply. PINCER_WALL_CLOCK_CHECKS=1 opts in.
if runs checks; then
    lane perf-smoke "$CHECKS" --perf-smoke
    report $((${#pids[@]} - 1))
fi
if runs unit; then
    lane perf-tests complete_swift_test env PINCER_STRICT_PERF=1 swift test --skip-build ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} \
        --filter 'manyRunsAndEventsStayFast|largeFlatInputBuildsQuickly|slicingStaysWithinBudget|StreamingProbe|TranscriptPrefetchProbe/probe'
    report $((${#pids[@]} - 1))
fi

echo
grep -H "✗\|timed out" "$LOGS"/*.log || true
echo
echo "Lane               Result  Time   Last line"
printf '%s\n' "${summary[@]}"
echo "Logs: $LOGS"
exit $status
