#!/usr/bin/env bash
# suite-home-containment-selftest.sh — `tests/_run-suite.sh` must catch a selftest that writes to
# HOME (card#7245: one overwrote the operator's live host config and its bearer token).
#
# The measurement itself is `_run-suite.sh`: it gives every selftest a HOME of its own, on every run,
# and fails one that leaves anything there. A clean verdict is worth nothing from an instrument that
# cannot say anything else, so this file runs that same script over planted fixtures.
#
# The write is observed, not searched for: `grep '$HOME/'` finds neither of the two selftests that
# once logged to the operator's HOME, because the path was built inside the bin they sourced.
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
_mktmp_scratch

RC=0 OUT=""
# suite_over <name> [run-suite args] — run the suite whose one selftest is stdin.
suite_over() {
    local dir="$TMP/$1"
    mkdir -p "$dir"; cat >"$dir/$1-selftest.sh"; shift
    RC=0; OUT="$(bash "$HERE/_run-suite.sh" --tests-dir "$dir" "$@" 2>&1)" || RC=$?
}

echo "== a selftest that writes to HOME fails the suite, and what it wrote is named =="
suite_over leaks <<'FIXTURE'
printf 'fabricated\n' >> "$HOME/.kbcard-failures.log"
printf 'export KBCARD_API="https://kanban.test/api/v3"\n' > "$HOME/.kanban-host.env"
FIXTURE
eq "a write to HOME fails the suite" "1" "$RC"
eq "…as a LEAK naming the selftest" "true" "$(has 'leaks-selftest  LEAK' "$OUT")"
eq "…naming the first file" "true" "$(has '.kbcard-failures.log' "$OUT")"
eq "…and the second" "true" "$(has '.kanban-host.env' "$OUT")"

suite_over both <<'FIXTURE'
printf 'fabricated\n' >> "$HOME/.kbcard-failures.log"
exit 3
FIXTURE
eq "a selftest that leaks and aborts is a LEAK, not only a failure" "1 true" \
   "$RC $(has 'both-selftest  LEAK (rc 3)' "$OUT")"

echo "== an aborted selftest is a failure, never a clean result =="
suite_over aborts <<'FIXTURE'
echo "the reason it stopped"
exit 3
FIXTURE
eq "a non-zero exit fails the suite, with its status" "1 true" "$RC $(has 'aborts-selftest  FAIL (rc 3)' "$OUT")"
eq "…and its output is printed" "true" "$(has 'the reason it stopped' "$OUT")"
suite_over killed <<'FIXTURE'
kill -9 "$PPID"; sleep 1
FIXTURE
eq "a selftest whose verdict was never recorded fails the suite" "1 true" \
   "$RC $(has 'killed-selftest  FAIL (rc none)' "$OUT")"

echo "== a selftest that keeps to its scratch passes, quietly =="
suite_over clean <<'FIXTURE'
echo "chatter"
d="$(mktemp -d)"; printf 'fabricated\n' >> "$d/.kbcard-failures.log"
FIXTURE
eq "writing under TMPDIR passes" "0" "$RC"
eq "…and is listed as run" "true" "$(has 'ok ' "$OUT")"
eq "…without its output" "false" "$(has 'chatter' "$OUT")"

echo "== what a passing selftest skipped is printed, and nothing else of its output =="
suite_over skips <<'FIXTURE'
echo "  skip (git not on PATH)"
printf '  SKIP  no such locale\n' >&2
printf '  --   SKIPPED the unreadable arm\n'
echo "  ok   a skipped card is counted"
echo "== skipping is not a notice in a heading =="
FIXTURE
eq "it still passes" "0" "$RC"
eq "…with each notice printed" "true true true" \
   "$(has 'skip (git not on PATH)' "$OUT") $(has 'SKIP  no such locale' "$OUT") $(has 'SKIPPED the unreadable arm' "$OUT")"
eq "…and no other line that mentions skipping" "false false" \
   "$(has 'a skipped card' "$OUT") $(has 'not a notice' "$OUT")"

echo "== the time of every selftest is printed, slowest first, and never decides the result =="
# timed_rows — "<wall> <cpu> <name>" of each time row of the last run, in its order.
timed_rows() { awk '$1 == "time" { print $2 + 0, $3 + 0, $5 }' <<<"$OUT"; }
mkdir -p "$TMP/timed"
printf 'exit 3\n' >"$TMP/timed/a-quick-selftest.sh"
suite_over timed <<'FIXTURE'
sleep 0.5
FIXTURE
eq "a passing and a failing selftest both have a row, slowest first" "timed-selftest a-quick-selftest" \
   "$(timed_rows | awk '{ print $3 }' | paste -sd' ')"
eq "…the wall time includes waiting, the CPU time does not" "true" \
   "$(timed_rows | awk 'NR == 1 { print ($1 >= 0.5 && $2 < 0.5 ? "true" : "false: " $0) }')"
eq "…and the failure still fails the suite, with its status" "1 true" \
   "$RC $(has 'a-quick-selftest  FAIL (rc 3)' "$OUT")"
# A directory in the place of the time file makes recording it fail.
suite_over untimed <<'FIXTURE'
mkdir "$HOME/../untimed-selftest.time"
FIXTURE
eq "a pass whose time cannot be recorded is still a pass, without a row" "0 true " \
   "$RC $(has 'ok  untimed-selftest' "$OUT") $(timed_rows)"
suite_over untimed <<'FIXTURE'
mkdir "$HOME/../untimed-selftest.time"
exit 3
FIXTURE
eq "a failure whose time cannot be recorded is still that failure" "1 true" \
   "$RC $(has 'untimed-selftest  FAIL (rc 3)' "$OUT")"

# bash before 5.0 has no EPOCHREALTIME.
printf 'unset EPOCHREALTIME\n' >"$TMP/no-clock.bash"
BASH_ENV="$TMP/no-clock.bash" suite_over noclock <<<'true'
eq "without a clock a pass is still a pass, without a row" "0 true " \
   "$RC $(has 'ok  noclock-selftest' "$OUT") $(timed_rows)"

echo "== a run that measured nothing is not a pass =="
mkdir -p "$TMP/empty"
RC=0; OUT="$(bash "$HERE/_run-suite.sh" --tests-dir "$TMP/empty" 2>&1)" || RC=$?
eq "a directory with no selftest fails" "1 true" "$RC $(has 'has no selftest to run' "$OUT")"
suite_over clean --shard 2/2 <<<'true'
eq "a shard with no selftest fails" "1 true" "$RC $(has 'has no selftest to run' "$OUT")"

_summary "suite-home-containment-selftest"
