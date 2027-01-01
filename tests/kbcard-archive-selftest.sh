#!/usr/bin/env bash
# kbcard-archive-selftest.sh — `kbcard archive` and `kbcard delete`: the dry runs, the refusals, and what
# `archive` does with each answer of its safety gate. No network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

# A board in the operator's shell must not be reached from here.
kb_stub_scrub_env

echo "== cmd_archive / cmd_delete — arg guards + dry-run + non-TTY --hard refusal =="
# These paths are network-free: a NUMERIC --task short-circuits resolve_task (no
# search call), --dry-run returns before any API call, and the non-TTY --hard
# guard refuses before the soft-delete — so no kb_api call is ever reached here.

rc=0; cmd_archive >/dev/null 2>&1 || rc=$?
eq "archive without --task → rc 2" "2" "$rc"
rc=0; cmd_delete  >/dev/null 2>&1 || rc=$?
eq "delete without --task → rc 2"  "2" "$rc"
rc=0; cmd_delete --task 42 --bogus >/dev/null 2>&1 || rc=$?
eq "delete unknown arg → rc 2"     "2" "$rc"

out="$(cmd_archive --task 42 --dry-run 2>/dev/null)"
eq "archive --dry-run prints the archive PATCH" "true" "$(has '"_action":"archive"' "$out")"

out="$(cmd_delete --task 42 --dry-run 2>/dev/null)"
eq "delete --dry-run prints the soft PATCH"           "true"  "$(has '"_action":"delete"' "$out")"
eq "delete --dry-run (no --hard) omits force-delete"  "false" "$(has 'force-delete' "$out")"

out="$(cmd_delete --task 42 --hard --dry-run 2>/dev/null)"
eq "delete --hard --dry-run includes force-delete"    "true"  "$(has 'force-delete.json' "$out")"

# ---------------------------------------------------------------------------
echo "== _kbc_archive_decision — null/absent .data fails closed before the board fetch =="
# A 2xx whose .data is JSON null (trashed / permission-limited / edge card) yields
# the literal "null" at rc 0 — the fetch `||` guard never fires. The bash guard must
# short-circuit to a noprimitive token BEFORE fetch_board_cards / the shim run, so a
# null card can never reach the shim as a source-less `{}` that would false-`ok`.
# RED-when-reverted: without the guard the literal "null" card falls through to the
# board fetch (sentinel set) → the unsafe path this guard closes.
_saved_fbc="$(declare -f fetch_board_cards || true)"
_FBC_SENTINEL="$(mktemp)"; : > "$_FBC_SENTINEL"
kb_api() { printf '{"data":null}'; }
fetch_board_cards() { echo REACHED > "$_FBC_SENTINEL"; printf '[]'; }
_dec="$(_kbc_archive_decision 42)"
eq "null .data → noprimitive token"        "noprimitive" "${_dec%%$'\t'*}"
eq "null .data → board fetch NOT reached"   ""            "$(cat "$_FBC_SENTINEL")"
unset -f kb_api fetch_board_cards
rm -f "$_FBC_SENTINEL"; unset _FBC_SENTINEL _dec

echo "== _kbc_archive_decision — a card body carrying two JSON texts fails closed before the board fetch =="
# The card and the board share one stdin stream into the gate's jq, so a second card text would be
# read as the first BOARD text. Refused where the null card is, before anything is fetched.
_FBC_SENTINEL="$(mktemp)"; : > "$_FBC_SENTINEL"
KB_API="https://kanban.test/api/v3" KB_TOKEN="stub-token" KB_BOARD_ID=42
kb_api() { printf '{"data":{"id":42}}{"data":{"id":43}}'; }
fetch_board_cards() { echo REACHED > "$_FBC_SENTINEL"; printf '[]'; }
python3() { echo REACHED-SHIM > "$_FBC_SENTINEL"; }
_dec="$(_kbc_archive_decision 42)" || true
eq "two card texts → noprimitive token"        "noprimitive" "${_dec%%$'\t'*}"
eq "…naming why"                               "true" "$(has 'more than one JSON text' "$_dec")"
eq "…with neither the board fetch nor the shim reached" "" "$(cat "$_FBC_SENTINEL")"
unset -f kb_api fetch_board_cards python3
unset KB_API KB_TOKEN KB_BOARD_ID
rm -f "$_FBC_SENTINEL"; unset _FBC_SENTINEL _dec

echo "== _kbc_archive_decision — a card over MAX_ARG_STRLEN still reaches the gate =="
# Linux caps ONE argv string at MAX_ARG_STRLEN (32 pages = 131072 B) whatever ARG_MAX is, and a
# card grows past that by accreting comments. The card must reach jq on stdin: carried as an
# argument, exec fails E2BIG, the shim reads an empty stdin, and a card that is merely LONG is
# refused as unverifiable — or, under --force, archived with no decision at all.
# `python3` is stubbed with a projection so the assertion reads what the shim WOULD have read,
# without depending on the framework primitive being resolvable on this host.
_BIG_CARD_FILE="$(mktemp)"
jq -nc '{data: {id: 42, name: "probe", description: ("x" * 140000)}}' > "$_BIG_CARD_FILE"
eq "fixture: the card body is over MAX_ARG_STRLEN (witness: the cap is actually crossed)" "true" \
   "$([[ "$(wc -c < "$_BIG_CARD_FILE")" -gt 131072 ]] && echo true || echo false)"
KB_API="https://kanban.test/api/v3" KB_TOKEN="stub-token" KB_BOARD_ID=42
kb_api() { cat "$_BIG_CARD_FILE"; }
fetch_board_cards() { printf '[{"id":7},{"id":8}]'; }
python3() { jq -c '{id: .card.id, dlen: (.card.description | length), surviving: (.surviving_cards | length)}'; printf '\tstub'; }
_BIG_ERR_FILE="$(mktemp)"
_dec="$(_kbc_archive_decision 42 2>"$_BIG_ERR_FILE")" || true
eq "a >131072 B card reaches the gate whole, beside the board" \
   '{"id":42,"dlen":140000,"surviving":2}' "${_dec%%$'\n'*}"
eq "…and jq never fails on its argument list" "false" \
   "$(has 'Argument list too long' "$(cat "$_BIG_ERR_FILE")")"
unset -f kb_api fetch_board_cards python3
unset KB_API KB_TOKEN KB_BOARD_ID
[[ -n "$_saved_fbc" ]] && eval "$_saved_fbc"
rm -f "$_BIG_CARD_FILE" "$_BIG_ERR_FILE"; unset _saved_fbc _BIG_CARD_FILE _BIG_ERR_FILE _dec

# ---------------------------------------------------------------------------
echo "== cmd_archive — may_archive gate wiring (roundtable #39) =="
# The gate DECISION (fetch card + board, run the shim over the framework primitive)
# is a separate seam _kbc_archive_decision; here we stub THAT to canned tokens and
# assert cmd_archive's wiring: block → refuse + NO PATCH, --force → PATCH + audited
# override line, ok → PATCH, noprimitive → fail-loud refuse. Network-free: a numeric
# --task short-circuits resolve_task, and kb_api is stubbed to record the PATCH.
# RED-when-reverted: delete the gate call and the block/noprimitive refusals archive.
# kb_api records the PATCH body to a FILE (a $()-subshell side effect on a global
# would not survive the command-substitution boundary the stderr capture needs).
KB_LOG_FILE="$(mktemp)"; export KB_LOG_FILE
_PATCH_FILE="$(mktemp)"; _ERR_FILE="$(mktemp)"
trap 'rm -f "$KB_LOG_FILE" "$_PATCH_FILE" "$_ERR_FILE"' EXIT
kb_api() { case "$2" in */tasks/*) printf '%s' "$3" > "$_PATCH_FILE" ;; esac; printf '{"data":{"id":42}}'; }
_reset() { : > "$_PATCH_FILE"; : > "$KB_LOG_FILE"; }
# run <args...> — cmd_archive outside a command substitution, so that rc is this shell's; sets
# rc/err/patched/logtxt. The `||` suspends errexit, so a gate that cannot run is tested below in a
# process of its own.
run() { rc=0; cmd_archive "$@" >/dev/null 2>"$_ERR_FILE" || rc=$?;
        err="$(cat "$_ERR_FILE")"; patched="$(cat "$_PATCH_FILE")"; logtxt="$(cat "$KB_LOG_FILE")"; }

# blocked, no --force → refuse (rc 1), NO archive PATCH sent, drift-vocab line.
_kbc_archive_decision() { printf 'blocked\tsource live (pr o/r#5) and no surviving twin — archive blocked'; }
_reset; run --task 42
eq "blocked → rc 1"                         "1"    "$rc"
eq "blocked → no archive PATCH sent"        ""     "$patched"
eq "blocked → '⚠ archive withheld' line"    "true" "$(has '⚠ archive withheld: card #42' "$err")"
eq "blocked → names --force override"        "true" "$(has 'pass --force to override' "$err")"

# blocked + --force → archive PATCH IS sent + audited FORCED line on stderr + log.
_reset; run --task 42 --force
eq "force → archive PATCH sent"             "true" "$(has '"_action":"archive"' "$patched")"
eq "force → audited FORCED line on stderr"  "true" "$(has '⚠ archive FORCED past live-source gate: card #42' "$err")"
eq "force → override written to durable log" "true" "$(has 'ARCHIVE-FORCE task=42' "$logtxt")"

# ok (gate cleared) → archive PATCH sent, no withheld/forced noise.
_kbc_archive_decision() { printf 'ok\tall backing sources terminal or twin-covered'; }
_reset; run --task 42
eq "ok → archive PATCH sent"                "true"  "$(has '"_action":"archive"' "$patched")"
eq "ok → no FORCED audit line"              "false" "$(has 'FORCED past live-source gate' "$err")"
eq "ok → clean run, no override in log"     "false" "$(has 'ARCHIVE-FORCE' "$logtxt")"

# noprimitive (gate unverifiable) → fail LOUD refuse, NO PATCH; --force still archives.
_kbc_archive_decision() { printf 'noprimitive\tmay_archive primitive not found'; }
_reset; run --task 42
eq "noprimitive → rc 1 (fail-loud refuse)" "1"     "$rc"
eq "noprimitive → no archive PATCH sent"   ""      "$patched"
eq "noprimitive → says cannot verify"      "true"  "$(has 'cannot verify archive safety' "$err")"
_reset; run --task 42 --force
eq "noprimitive + --force → archive PATCH sent"  "true" "$(has '"_action":"archive"' "$patched")"
eq "noprimitive + --force → audited override"    "true" "$(has 'ARCHIVE-FORCE task=42' "$logtxt")"

# gate-infra failure (e.g. python3 absent → the decision fetch exits non-zero). Under
# --force the escape hatch must NOT be blocked by the very gate infra it bypasses: the
# archive PATCH still goes AND the audited override line is STILL written (never a
# silent forced archive). RED-when-reverted: without `|| decision=""` the set -e
# assignment aborts cmd_archive so --force fails to archive at all.
_kbc_archive_decision() { return 127; }
_reset; run --task 42 --force
eq "force + gate-infra failure → archive PATCH sent" "true" "$(has '"_action":"archive"' "$patched")"
eq "force + gate-infra failure → audited override"   "true" "$(has 'ARCHIVE-FORCE task=42' "$logtxt")"
eq "force + gate-infra failure → FORCED line names it" "true" "$(has 'infra could not run' "$err")"
# Without --force the fault must end the program, which errexit does; `run` suspends errexit, so this
# one is a process of its own.
_gate_child='set -euo pipefail; source "'"$BIN"'";
  kb_api() { case "$1" in PATCH) printf "%s" "$3" > "$_PATCH_FILE" ;; esac; printf "{\"data\":{\"id\":42}}"; }
  _kbc_archive_decision() { return 127; }
  cmd_archive "$@"'
gate_child() { _reset; rc=0; _PATCH_FILE="$_PATCH_FILE" KBCARD_LOG_FILE="$KB_LOG_FILE" bash -c "$_gate_child" _ "$@" >/dev/null 2>&1 || rc=$?; }
gate_child --task 42
eq "non-force + gate-infra failure → non-zero exit" "true" "$([[ "$rc" -ne 0 ]] && echo true || echo false)"
eq "non-force + gate-infra failure → no archive PATCH" "" "$(cat "$_PATCH_FILE")"
gate_child --task 42 --force
eq "control: the same process with --force sends the PATCH" "true" \
   "$(has '"_action":"archive"' "$(cat "$_PATCH_FILE")")"

# --dry-run must not ask the gate. The stand-in leaves a mark, because its failure could be ignored.
_kbc_archive_decision() { echo asked > "$_ERR_FILE"; return 99; }
: > "$_ERR_FILE"
out="$(cmd_archive --task 42 --dry-run 2>/dev/null)"
eq "dry-run still prints the archive PATCH" "true" "$(has '"_action":"archive"' "$out")"
eq "dry-run does not ask the gate" "" "$(cat "$_ERR_FILE")"
unset -f _kbc_archive_decision kb_api _reset run gate_child
rm -f "$KB_LOG_FILE" "$_PATCH_FILE" "$_ERR_FILE" 2>/dev/null || true
unset KB_LOG_FILE _PATCH_FILE _ERR_FILE; trap - EXIT

# THE safety guard: --hard without --yes in a non-interactive shell refuses UP
# FRONT (rc 2, before any soft-delete) — never leaves the card half-trashed.
# </dev/null forces a non-TTY fd 0 so the check is deterministic in any CI shell.
rc=0; err="$(cmd_delete --task 42 --hard </dev/null 2>&1)" || rc=$?
eq "non-TTY --hard without --yes → rc 2"      "2"    "$rc"
eq "non-TTY --hard refusal names --yes"       "true" "$(has '--yes' "$err")"

_summary "kbcard-archive-selftest"
