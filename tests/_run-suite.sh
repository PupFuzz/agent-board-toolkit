#!/usr/bin/env bash
# _run-suite.sh — run the tests/*-selftest.sh suite, whole or one shard of it, printing failures and skips.
#
#   tests/_run-suite.sh [--shard <i>/<n>] [--jobs <j>] [--ran-file <file>] [--tests-dir <dir>]
#   tests/_run-suite.sh --list [--shard <i>/<n>] [--tests-dir <dir>]
#   tests/_run-suite.sh --verify-ran [--tests-dir <dir>]   < lines of "<shard> <selftest>..."
#
# Every selftest runs once, with a HOME of its own and its TMPDIR inside that HOME. It passes only
# if it exits 0 AND leaves nothing in that HOME but the TMPDIR. A selftest that wrote to HOME is
# reported as a LEAK even when it also failed. A line of a passing selftest that starts with "skip",
# in any case, is printed under its name: that part of it did not run here.
#
# The run ends with the time of every selftest that finished, slowest first: wall seconds, and the CPU seconds of
# the programs it ran. Compare CPU seconds between runs: other work on the host changes them less.
# The times never decide the result.
#
# The shards are computed from the files on disk, so a new selftest needs no registration.
# --verify-ran compares what the shards say they ran with the files on disk.
#
# Exit: 0 all passed, 1 a failure, a leak or a coverage gap, 2 usage.
set -euo pipefail

SELF="$(readlink -f "${BASH_SOURCE[0]}")"
TESTS="$(dirname "$SELF")"

usage() { printf 'run-suite: %s\n' "$1" >&2; exit 2; }

# Seconds on a GitHub-hosted runner, for balance only: a missing or stale row costs time, not coverage.
DEFAULT_SECONDS=3
measured_seconds() {
    cat <<'ROWS'
kbcard-patch-selftest 36
kbcard-ref-pair-selftest 26
board-card-start-selftest 23
release-pr-body-review-selftest 23
board-session-close-selftest 22
promote-source-qualify-selftest 22
read-outcome-collapse-selftest 22
release-tag-check-selftest 22
release-pr-body-revert-selftest 18
dependabot-reconcile-selftest 15
kbcard-text-selftest 15
next-dl-selftest 15
changelog-card-entry-selftest 14
ci-matrix-parity-selftest 14
release-artifacts-selftest 14
dl-a1-register-field-selftest 13
kbcard-help-selftest 13
release-pr-body-selftest 12
agent-dispatch-card-start-selftest 11
by-ref-source-claim-selftest 11
board-hooks-check-selftest 10
kbcard-move-selftest 10
tool-version-stamp-selftest 10
xtrace-token-selftest 10
kbcard-board-selftest 9
kbcard-field-selftest 9
promote-refusal-detail-selftest 9
card-completeness-selftest 8
kbcard-column-selftest 8
ci-gate-selftest 7
kb-board-lib-selftest 7
board-snapshot-selftest 6
dl-collision-gate-selftest 6
install-board-hooks-capability-selftest 6
locale-range-guard-selftest 6
promote-completeness-gate-selftest 6
promote-revert-selftest 6
promote-stage-guard-selftest 6
adopt-to-dl-selftest 5
gitignore-secret-family-selftest 5
kbcard-twin-selftest 5
promote-move-readback-selftest 5
promote-program-withhold-selftest 5
board-stats-selftest 4
decision-log-selftest 4
gh-code-search-selftest 4
kbcard-selftest 4
kbcard-text-file-selftest 4
kbcard-unreadable-answer-selftest 4
promote-token-role-selftest 4
run-coverage-check-selftest 4
ROWS
}

on_disk() {
    local f
    for f in "$TESTS"/*-selftest.sh; do
        [[ -e "$f" ]] || continue
        basename "$f" .sh
    done | LC_ALL=C sort
}

# plan <n> — "<shard> <selftest>" for every selftest on disk, longest first, each given to the shard
# with the least work so far.
plan() {
    awk -v other="$DEFAULT_SECONDS" 'NR == FNR { s[$1] = $2; next } { print ($1 in s ? s[$1] : other), $1 }' \
        <(measured_seconds) <(on_disk) \
        | LC_ALL=C sort -k1,1nr -k2,2 \
        | awk -v n="$1" '{ b = 1; for (i = 2; i <= n; i++) if (load[i] + 0 < load[b] + 0) b = i
                           load[b] += $1; print b, $2 }'
}

# spent <EPOCHREALTIME at the start> <name> — "<wall> <cpu> <name>", in seconds; cpu is that of this
# process's finished children.
# EPOCHREALTIME has the locale's decimal separator: without it, the value is in microseconds.
spent() {
    awk -v us="$((${EPOCHREALTIME/[![:digit:]]/} - ${1/[![:digit:]]/}))" -v hz="$(getconf CLK_TCK)" -v name="$2" \
        '{ printf "%.1f %.1f %s\n", us / 1e6, ($16 + $17) / hz, name }' "/proc/$$/stat"
}

# probe <results-dir> <script> — run one selftest and record "<rc> <left in HOME>", and its times.
# The verdict file is written last, so a probe that dies leaves none and is reported as a failure.
probe() {
    local results="$1" script="$2" name home left rc=0 started="${EPOCHREALTIME:-}"
    name="$(basename "$script" .sh)"
    home="$(mktemp -d "$results/home.XXXXXX")"
    mkdir "$home/.tmpdir"
    env HOME="$home" TMPDIR="$home/.tmpdir" bash "$script" >"$results/$name.log" 2>&1 || rc=$?
    # In a subshell, so that no error in the timing can end the probe and fail the selftest.
    (spent "$started" "$name") >"$results/$name.time" || true
    left="$(find "$home" -mindepth 1 -maxdepth 1 ! -name .tmpdir -printf '%f,')"
    printf '%s\t%s\n' "$rc" "${left%,}" >"$results/$name.verdict"
    rm -rf "$home"
}

# report <results-dir> <selftest>... — one line each, the skip notices of any that passed, and the
# whole output of any that did not; then the times.
report() {
    local results="$1" name rc left verdict bad=0
    shift
    for name in "$@"; do
        rc=none left=''
        [[ ! -s "$results/$name.verdict" ]] || IFS=$'\t' read -r rc left <"$results/$name.verdict"
        if [[ -n "$left" ]]; then verdict="LEAK (rc $rc) wrote to HOME: $left"
        elif [[ "$rc" != 0 ]]; then verdict="FAIL (rc $rc)"
        else
            printf '  ok  %s\n' "$name"
            grep -iE '^[[:space:]]*(--[[:space:]]+)?skip(ped)?([^[:alnum:]_]|$)' "$results/$name.log" || true
            continue
        fi
        bad=$((bad + 1))
        printf '  %s  %s\n' "$name" "$verdict"
        printf -- '---- output of %s ----\n' "$name"
        cat "$results/$name.log" || true
        printf -- '---- end of %s ----\n' "$name"
    done
    printf 'run-suite: wall and CPU seconds of each selftest, slowest first:\n'
    cat "$results"/*.time | LC_ALL=C sort -k1,1nr | awk '{ printf "  time %7ss %7ss cpu  %s\n", $1, $2, $3 }'
    printf 'run-suite: %d of %d selftest(s) did not pass\n' "$bad" "$#"
    [[ "$bad" -eq 0 ]]
}

run() {
    local jobs="$1" ran_file="$2" results rc=0 name
    shift 2
    results="$(mktemp -d "${TMPDIR:-/tmp}/run-suite.XXXXXX")"
    # shellcheck disable=SC2064  # expanded now: `results` is local to this function
    trap "rm -rf '$results'" EXIT
    printf 'run-suite: running %d selftest(s), %d at a time:\n' "$#" "$jobs"
    printf '  %s\n' "$@"
    for name in "$@"; do printf '%s\0' "$TESTS/$name.sh"; done \
        | xargs -0 -n 1 -P "$jobs" bash "$SELF" --probe "$results" || rc=$?
    [[ -z "$ran_file" ]] || for name in "$@"; do
        [[ ! -s "$results/$name.verdict" ]] || printf '%s\n' "$name"
    done >"$ran_file"
    report "$results" "$@" && [[ "$rc" -eq 0 ]]
}

# complain <what> <names> — one line per name; false when there was any.
complain() {
    [[ -n "$2" ]] || return 0
    awk -v what="$1" '{ print "run-suite: " what ": " $0 }' <<<"$2"
    return 1
}

verify_ran() {
    local shard names all='' bad=0 gap
    while read -r shard names; do
        [[ -n "$names" ]] || { printf 'run-suite: shard %s ran no selftest\n' "$shard"; bad=1; }
        all+="${names// /$'\n'}"$'\n'
    done
    all="$(awk 'NF' <<<"$all" | LC_ALL=C sort)"
    gap="$(LC_ALL=C comm -23 <(on_disk) <(uniq <<<"$all"))"
    complain 'run by no shard' "$gap" || bad=1
    gap="$(uniq -d <<<"$all")"
    complain 'run by more than one shard' "$gap" || bad=1
    gap="$(LC_ALL=C comm -13 <(on_disk) <(uniq <<<"$all") | awk 'NF')"
    complain 'reported by a shard but not on disk' "$gap" || bad=1
    [[ "$bad" -eq 0 ]] || return 1
    printf 'run-suite: each of the %d selftest(s) on disk ran in exactly one shard\n' "$(on_disk | wc -l)"
}

mode=run shard=1/1 jobs=2 ran_file=''
while [[ $# -gt 0 ]]; do
    case "$1" in
        --probe) [[ $# -eq 3 ]] || usage '--probe is internal'; probe "$2" "$3"; exit ;;
        --list|--verify-ran) mode="${1#--}"; shift ;;
        --shard|--jobs|--ran-file|--tests-dir)
            [[ -n "${2:-}" ]] || usage "$1 needs a value"
            case "$1" in
                --shard) shard="$2" ;; --jobs) jobs="$2" ;;
                --ran-file) ran_file="$2" ;; --tests-dir) TESTS="$(readlink -f "$2")" ;;
            esac
            shift 2 ;;
        *) usage "unknown argument '$1'" ;;
    esac
done
[[ "$jobs" =~ ^[1-9][[:digit:]]*$ ]] || usage "--jobs takes a positive number, not '$jobs'"
[[ "$shard" =~ ^([1-9][[:digit:]]*)/([1-9][[:digit:]]*)$ && "${BASH_REMATCH[1]}" -le "${BASH_REMATCH[2]}" ]] \
    || usage "--shard takes <i>/<n> with i from 1 to n, not '$shard'"

if [[ "$mode" == verify-ran ]]; then verify_ran; exit; fi
mapfile -t selected < <(plan "${shard#*/}" | awk -v i="${shard%/*}" '$1 == i { print $2 }')
[[ "${#selected[@]}" -gt 0 ]] || { printf 'run-suite: shard %s has no selftest to run\n' "$shard" >&2; exit 1; }
if [[ "$mode" == list ]]; then printf '%s\n' "${selected[@]}"; exit; fi
run "$jobs" "$ran_file" "${selected[@]}"
