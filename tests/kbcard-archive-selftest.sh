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
# No request is made here: a numeric --task is not looked up, --dry-run returns first, and --hard
# without a terminal is refused before the delete.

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
# A 2xx can carry a null .data (a trashed card). Passed on, it would look to the gate like a card
# without sources, which may be archived.
_saved_fbc="$(declare -f fetch_board_cards || true)"
_FBC_SENTINEL="$(mktemp)"; : > "$_FBC_SENTINEL"
# Without the three, an unset variable would end the call before the stand-in could record it.
KB_API="https://kanban.test/api/v3" KB_TOKEN="stub-token" KB_BOARD_ID=42
kb_api() { printf '{"data":null}'; }
fetch_board_cards() { echo REACHED > "$_FBC_SENTINEL"; printf '[]'; }
_dec="$(_kbc_archive_decision 42)"
eq "null .data → noprimitive token"        "noprimitive" "${_dec%%$'\t'*}"
eq "null .data → board fetch NOT reached"   ""            "$(cat "$_FBC_SENTINEL")"
unset -f kb_api fetch_board_cards
unset KB_API KB_TOKEN KB_BOARD_ID
rm -f "$_FBC_SENTINEL"; unset _FBC_SENTINEL _dec

echo "== _kbc_archive_decision — a card body carrying two JSON texts fails closed before the board fetch =="
# The card and the board share the gate's stdin, so a second card text would be read as the board.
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
# Linux caps one argument at 131072 bytes, and a card grows past that by its comments. As an argument it
# would be refused as unverifiable, or archived without a decision under --force. `python3` is a
# projection here: it shows what the gate would have read, without the framework module.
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
# Only what cmd_archive does with the decision is tested here; the decision itself is replaced. The
# PATCH is recorded in a file, because a variable set in a command substitution is lost.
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

_kbc_archive_decision() { printf 'blocked\tsource live (pr o/r#5) and no surviving twin — archive blocked'; }
_reset; run --task 42
eq "blocked → rc 1"                         "1"    "$rc"
eq "blocked → no archive PATCH sent"        ""     "$patched"
eq "blocked → '⚠ archive withheld' line"    "true" "$(has '⚠ archive withheld: card #42' "$err")"
eq "blocked → names --force override"        "true" "$(has 'pass --force to override' "$err")"

_reset; run --task 42 --force
eq "force → archive PATCH sent"             "true" "$(has '"_action":"archive"' "$patched")"
eq "force → audited FORCED line on stderr"  "true" "$(has '⚠ archive FORCED past live-source gate: card #42' "$err")"
eq "force → override written to durable log" "true" "$(has 'ARCHIVE-FORCE task=42' "$logtxt")"

# The reason names the card's source, whose repository is read from a URL stored on the card.
_kbc_archive_decision() { printf 'blocked\tsource live (pr o/r\033[1A\033[2K#5) and no surviving twin'; }
_reset; run --task 42
eq "a control character in the reason → rc 1, printed as ?" "1|0|true" \
   "$rc|$(_ctl_count "$err")|$(has 'card #42 — source live (pr o/r?[1A?[2K#5) and no surviving twin' "$err")"
_reset; run --task 42 --force
eq "…and with --force, as ? on stderr and in the log" "0|0|true" \
   "$(_ctl_count "$err")|$(_ctl_count "$logtxt")|$(has 'o/r?[1A?[2K#5' "$logtxt")"

_kbc_archive_decision() { printf 'noprimitive\tsource of o/r\033[2K#5 unreadable'; }
_reset; run --task 42
eq "…and when the gate could not run" "1|0|true" "$rc|$(_ctl_count "$err")|$(has 'o/r?[2K#5' "$err")"

_kbc_archive_decision() { printf 'ok\tall backing sources terminal or twin-covered'; }
_reset; run --task 42
eq "ok → archive PATCH sent"                "true"  "$(has '"_action":"archive"' "$patched")"
eq "ok → no FORCED audit line"              "false" "$(has 'FORCED past live-source gate' "$err")"
eq "ok → clean run, no override in log"     "false" "$(has 'ARCHIVE-FORCE' "$logtxt")"

_kbc_archive_decision() { printf 'noprimitive\tmay_archive primitive not found'; }
_reset; run --task 42
eq "noprimitive → rc 1 (fail-loud refuse)" "1"     "$rc"
eq "noprimitive → no archive PATCH sent"   ""      "$patched"
eq "noprimitive → says cannot verify"      "true"  "$(has 'cannot verify archive safety' "$err")"
_reset; run --task 42 --force
eq "noprimitive + --force → archive PATCH sent"  "true" "$(has '"_action":"archive"' "$patched")"
eq "noprimitive + --force → audited override"    "true" "$(has 'ARCHIVE-FORCE task=42' "$logtxt")"

# --force must not be blocked by the gate that it bypasses, and must still write the audited line.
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

# Refused before the delete, or the card would be left half deleted. </dev/null: never a terminal.
rc=0; err="$(cmd_delete --task 42 --hard </dev/null 2>&1)" || rc=$?
eq "non-TTY --hard without --yes → rc 2"      "2"    "$rc"
eq "non-TTY --hard refusal names --yes"       "true" "$(has '--yes' "$err")"

_summary "kbcard-archive-selftest"
