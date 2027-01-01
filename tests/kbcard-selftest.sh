#!/usr/bin/env bash
# kbcard-selftest.sh — deterministic, network-free unit checks for kbcard's pure
# mapping logic: stage_name (the KB_STAGE_* reverse lookup), _kbc_user_name (the
# KB_USER_* one) and _kbc_annotate_card (show's stage/column/assignee population). The rule under test is omit-don't-null (card
# #4387): a `"stage": null` emitted for a card that IS in a stage reads as "no
# stage" and caused a false "auto-move is broken" escalation. Sources the bin
# (main-guarded) and asserts on its pure functions. Matches the toolkit's
# selftest-CI convention (no bats/shunit2; a runnable script CI invokes).
#
# After them come archive and delete, and the fields that `create-card`, `move`, `patch` and `list`
# send and print. Every other command group has a kbcard-*-selftest.sh of its own.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

# annot <task-json> <jq-expr>: run the annotator and project one value out.
annot() { _kbc_annotate_card "$1" | jq -c "$2"; }

# ---------------------------------------------------------------------------
echo "== stage_name — KB_STAGE_* reverse lookup =="
export KB_STAGE_BACKLOG=48
export KB_STAGE_SHIPPED_TO_DEV=51

eq "known id resolves to its column name"      "backlog"        "$(stage_name 48)"
eq "multi-word suffix keeps its underscores"   "shipped_to_dev" "$(stage_name 51)"

rc=0; out="$(stage_name 999)" || rc=$?
eq "unknown id → rc 1"        "1" "$rc"
eq "unknown id → no output"   ""  "$out"

export KB_STAGE_EMPTY=""
rc=0; stage_name "" >/dev/null || rc=$?
eq "empty id never matches (even an empty-valued var)" "1" "$rc"
unset KB_STAGE_EMPTY

# A board's OWN taxonomy resolves too — the lookup is any KB_STAGE_*, not a
# fixed list of names.
export KB_STAGE_TESTING=77
eq "non-alias KB_STAGE_ var resolves" "testing" "$(stage_name 77)"
unset KB_STAGE_TESTING

# ---------------------------------------------------------------------------
echo "== _kbc_annotate_card — show's stage/column population (omit, don't null) =="

# THE defect (card #4387): show must map the real stage id into `stage` — parity
# with list — and resolve `column` from the board env.
eq "stage populated from workflow_stage_id"  "48"          "$(annot '{"id":1,"workflow_stage_id":48}' '.stage')"
eq "column resolved from KB_STAGE_* env"     '"backlog"'   "$(annot '{"id":1,"workflow_stage_id":48}' '.column')"

# Unknown stage id ⇒ NO column key — not null (null reads as "no stage").
eq "unknown stage id still populates stage"  "999"   "$(annot '{"id":1,"workflow_stage_id":999}' '.stage')"
eq "unknown stage id ⇒ column key OMITTED"   "false" "$(annot '{"id":1,"workflow_stage_id":999}' 'has("column")')"

# A serializer that itself emits null stage/column (the shape the peer hit) is
# corrected: stage overwritten with the real id, an unresolvable column DELETED.
eq "serializer null stage overwritten with the real id" "48" \
   "$(annot '{"id":1,"workflow_stage_id":48,"stage":null,"column":null}' '.stage')"
eq "serializer null column resolved when the env maps it" '"backlog"' \
   "$(annot '{"id":1,"workflow_stage_id":48,"stage":null,"column":null}' '.column')"
eq "serializer null column DELETED when unresolvable" "false" \
   "$(annot '{"id":1,"workflow_stage_id":999,"stage":null,"column":null}' 'has("column")')"

# No workflow_stage_id at all ⇒ neither key is fabricated.
eq "no workflow_stage_id ⇒ no stage key"  "false" "$(annot '{"id":1}' 'has("stage")')"
eq "no workflow_stage_id ⇒ no column key" "false" "$(annot '{"id":1}' 'has("column")')"

# Everything else in the task passes through untouched.
eq "other fields pass through" '"card"' "$(annot '{"id":1,"workflow_stage_id":48,"name":"card"}' '.name')"

# --- assignee: the SAME omit-don't-null rule, over the KB_USER_* map (card#9169) ---
# An emitted `"assignee": null` on a card that IS assigned reads as "nobody is working this",
# which is the exact claim the field exists to make readable — the #4387 defect, one field over.
export KB_USER_KANBAN_SOLO=7 KB_USER_SOLA_PM=9
eq "known id resolves to its seat name"          "kanban_solo" "$(_kbc_user_name 7)"
eq "a second seat resolves to ITS name"          "sola_pm"     "$(_kbc_user_name 9)"
rc=0; out="$(_kbc_user_name 555)" || rc=$?
eq "an unmapped id → rc 1"                       "1"  "$rc"
eq "an unmapped id → no output (never a guess)"  ""   "$out"
# A `000` placeholder from a copied board-env template maps NOTHING, in both directions: the
# write side refuses it by name and the render side must not mint a seat called after it.
export KB_USER_NOT_SET_YET=000
rc=0; _kbc_user_name 000 >/dev/null || rc=$?
eq "a 000 placeholder maps no id"                "1"  "$rc"
eq "…and is not in the render map"               '{"7":"kanban_solo","9":"sola_pm"}' "$(_kbc_user_map)"
unset KB_USER_NOT_SET_YET
# The round-trip property the hyphen fold rests on: what a render PRINTS is a name --assign
# accepts back, so the underscored spelling is usable rather than merely deterministic.
eq "the rendered name resolves back to the same id" "7" "$(_kbc_user_id "$(_kbc_user_name 7)")"
eq "…and so does the hyphenated spelling"           "7" "$(_kbc_user_id kanban-solo)"

eq "assignee resolved from KB_USER_* env"    '"kanban_solo"' "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":7}' '.assignee')"
# The RAW id is what a reader falls back to, so an unmapped assignee costs a NAME, not an
# answer: the key is omitted and assigned_user_id is still on the card.
eq "an UNMAPPED assignee ⇒ assignee key OMITTED"  "false" "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":555}' 'has("assignee")')"
eq "…and the raw id still rides the card"        "555"   "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":555}' '.assigned_user_id')"
eq "an UNASSIGNED card ⇒ no assignee key"        "false" "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":null}' 'has("assignee")')"
eq "a card with no such field ⇒ no assignee key" "false" "$(annot '{"id":1,"workflow_stage_id":48}' 'has("assignee")')"
# A serializer that emits its own null assignee is CORRECTED the same way `column` is.
eq "serializer null assignee resolved when the env maps it" '"sola_pm"' \
   "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":9,"assignee":null}' '.assignee')"
eq "serializer null assignee DELETED when unresolvable"     "false" \
   "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":555,"assignee":null}' 'has("assignee")')"
unset KB_USER_KANBAN_SOLO KB_USER_SOLA_PM

unset KB_STAGE_BACKLOG KB_STAGE_SHIPPED_TO_DEV

echo "== _kbc_write_echo: payload rides only when the serializer sent the key (card #4390) =="
# It takes the RESPONSE as an argument (card#6426) rather than reading stdin, because it now
# owns the refusal for a 2xx body no card can be read out of — and a refusal needs the verb and
# the subject the caller typed, which stdin cannot carry.
we() { _kbc_write_echo patch "on task 1" "$@"; }
r="$(we '{"data":{"id":1,"name":"x","workflow_stage_id":5}}')"
eq "absent payload key → omitted"  "false" "$(jq 'has("payload")' <<<"$r")"
r="$(we '{"data":{"id":1,"name":"x","workflow_stage_id":5,"payload":{"dl_number":"DL-0001"}}}')"
eq "real payload → included"       '{"dl_number":"DL-0001"}' "$(jq -c '.payload' <<<"$r")"
r="$(we '{"data":{"id":1,"name":"x","workflow_stage_id":5,"payload":null}}')"
eq "server-sent null → passed through (the server SAID null)" "true" "$(jq 'has("payload")' <<<"$r")"
r="$(we '{"data":{"id":1,"name":"x","workflow_stage_id":5,"description":"abcdef"}}' 'description: (.description // "" | .[0:3])')"
eq "extra-fields arg composes (patch echo)" '"abc"' "$(jq -c '.description' <<<"$r")"
# The refusal it now owns, at the unit level: a body no card can be read out of prints nothing
# and returns 1 — never a plausible-looking projection of nothing.
rc=0; r="$(we '<html>502</html>' 2>/dev/null)" || rc=$?
e="$(we '<html>502</html>' 2>&1 >/dev/null || true)"
eq "a body that is not JSON → rc 3 (UNVERIFIED WRITE)" "3" "$rc"
eq "…and nothing on stdout"                  ""  "$r"
eq "…refuses in kbcard's words, naming the verb" "true" "$(has 'kbcard: patch on task 1' "$e")"
eq "…and names it an UNVERIFIED WRITE"       "true" "$(has 'UNVERIFIED WRITE' "$e")"
eq "…and does NOT claim the body could not be parsed" "false" "$(has 'could not be parsed' "$e")"
unset -f we; unset e


# ---------------------------------------------------------------------------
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
# run <args...> — cmd_archive at TOP LEVEL (no $() around it) so rc + the file side
# effects are the parent's; sets rc/err/patched/logtxt for the assertions.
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
# Non-force stays FAIL-CLOSED: a gate-infra failure aborts before any PATCH (the
# non-force assignment intentionally has no `|| …`, so set -e refuses).
_reset; run --task 42
eq "non-force + gate-infra failure → no archive PATCH" "" "$patched"

# --dry-run stays offline: prints the PATCH, never calls the gate (a stub that would
# fatal proves the gate is not reached under --dry-run).
_kbc_archive_decision() { echo "GATE MUST NOT RUN UNDER DRY-RUN" >&2; return 99; }
out="$(cmd_archive --task 42 --dry-run 2>/dev/null)"
eq "dry-run still prints the archive PATCH" "true" "$(has '"_action":"archive"' "$out")"
unset -f _kbc_archive_decision kb_api _reset run
rm -f "$KB_LOG_FILE" "$_PATCH_FILE" "$_ERR_FILE" 2>/dev/null || true
unset KB_LOG_FILE _PATCH_FILE _ERR_FILE; trap - EXIT

# THE safety guard: --hard without --yes in a non-interactive shell refuses UP
# FRONT (rc 2, before any soft-delete) — never leaves the card half-trashed.
# </dev/null forces a non-TTY fd 0 so the check is deterministic in any CI shell.
rc=0; err="$(cmd_delete --task 42 --hard </dev/null 2>&1)" || rc=$?
eq "non-TTY --hard without --yes → rc 2"      "2"    "$rc"
eq "non-TTY --hard refusal names --yes"       "true" "$(has '--yes' "$err")"

# ---------------------------------------------------------------------------
echo "== cmd_move — decline (→ wont_do) clears correlation stamps in the same PATCH =="
# Moving a card to wont_do CLEARS payload.dl_number/pr_number/pr_url (explicit JSON nulls,
# which the kanban v3 per-key payload merge deletes) so a stale/recycled stamp can't later
# resurrect the declined card in a release-promote scan. --keep-refs opts out; every other
# target column leaves the payload untouched. Network-free: a numeric --task short-circuits
# resolve_task, and kb_api records the request body ($3) to a file (a command-substitution
# subshell side effect on a global would not survive back to the parent).
_MOVE_BODY="$(mktemp)"; _MOVE_ERR="$(mktemp)"
trap 'rm -f "$_MOVE_BODY" "$_MOVE_ERR"' EXIT
kb_api() { printf '%s' "$3" > "$_MOVE_BODY"; printf '{"data":{"id":99,"name":"x","workflow_stage_id":60}}'; }
export KB_BOARD_ID=12 KB_STAGE_WONT_DO=60 KB_STAGE_IN_REVIEW=50
# mv_body <args...> — run cmd_move, return the request body it sent; err in $_MOVE_ERR.
mv_body() { : > "$_MOVE_BODY"; cmd_move "$@" >/dev/null 2>"$_MOVE_ERR"; cat "$_MOVE_BODY"; }

# Decline: the three correlation keys are PRESENT and null ([has,value]=[true,null]) — an
# explicit null (the API delete form), NOT an omitted key. RED-when-reverted: drop the clear
# and the payload key is absent, so [false,null] reds instead of reading like a real null.
b="$(mv_body --task 99 --column wont_do)"
eq "wont_do move → stage set to wont_do"            "60" "$(jq -c '.workflow_stage_id' <<<"$b")"
eq "wont_do move → dl_number present + null"        '[true,null]' "$(jq -c '[(.payload|has("dl_number")), .payload.dl_number]' <<<"$b")"
eq "wont_do move → pr_number present + null"        '[true,null]' "$(jq -c '[(.payload|has("pr_number")), .payload.pr_number]' <<<"$b")"
eq "wont_do move → pr_url present + null"           '[true,null]' "$(jq -c '[(.payload|has("pr_url")), .payload.pr_url]' <<<"$b")"
eq "wont_do move → prints what it cleared"          "true" "$(has 'cleared correlation stamps' "$(cat "$_MOVE_ERR")")"

# --keep-refs opts out: the payload key is entirely ABSENT (no clear), and the notice says so.
b="$(mv_body --task 99 --column wont_do --keep-refs)"
eq "wont_do --keep-refs → no payload clear"         "false" "$(jq 'has("payload")' <<<"$b")"
eq "wont_do --keep-refs → still sets the stage"     "60"    "$(jq -c '.workflow_stage_id' <<<"$b")"
eq "wont_do --keep-refs → prints the retained note" "true"  "$(has 'retained' "$(cat "$_MOVE_ERR")")"

# A NON-wont_do move is byte-unchanged: no payload key, no clear/keep notice on stderr.
b="$(mv_body --task 99 --column in_review)"
eq "non-wont_do move → no payload key (unchanged)"  "false" "$(jq 'has("payload")' <<<"$b")"
eq "non-wont_do move → stage set"                   "50"    "$(jq -c '.workflow_stage_id' <<<"$b")"
eq "non-wont_do move → no clear/keep notice"        "false" "$(has 'correlation stamps' "$(cat "$_MOVE_ERR")")"

echo "== cmd_patch — the SECOND decline call-site clears the same stamps (canon #7 sibling) =="
# patch --column wont_do declines too; the clear is shared via _kbc_decline_nulls so the
# hygiene invariant has ONE owner. An explicit ref flag passed IN THIS CALL wins over the
# null (merge order: right-hand precedence). RED-when-reverted: dropping the cmd_patch
# decline block leaves the payload key absent → [false,null] reds.
pt_body() { : > "$_MOVE_BODY"; cmd_patch "$@" >/dev/null 2>"$_MOVE_ERR"; cat "$_MOVE_BODY"; }
b="$(pt_body --task 99 --column wont_do)"
eq "wont_do patch → stage set to wont_do"           "60" "$(jq -c '.workflow_stage_id' <<<"$b")"
eq "wont_do patch → dl_number present + null"       '[true,null]' "$(jq -c '[(.payload|has("dl_number")), .payload.dl_number]' <<<"$b")"
eq "wont_do patch → pr_url present + null"          '[true,null]' "$(jq -c '[(.payload|has("pr_url")), .payload.pr_url]' <<<"$b")"
eq "wont_do patch → prints what it cleared"         "true" "$(has 'cleared correlation stamps' "$(cat "$_MOVE_ERR")")"

# The notice claims a write, so a decline REFUSED before any request (--pr beside the decline's
# null pr_url leaves a bare number) must not print it. RED-when-reverted: the notice emitted at
# the decline merge, above the guards, prints on this refused call.
: > "$_MOVE_BODY"; rc=0; cmd_patch --task 99 --column wont_do --pr 179 >/dev/null 2>"$_MOVE_ERR" || rc=$?
eq "wont_do patch refused → rc 2"                   "2" "$rc"
eq "wont_do patch refused → nothing sent"           "" "$(cat "$_MOVE_BODY")"
eq "wont_do patch refused → no cleared notice"      "false" "$(has 'cleared correlation stamps' "$(cat "$_MOVE_ERR")")"

# Explicit flag beats hygiene: --dl in the SAME declining call keeps its value; the other
# two keys still clear.
b="$(pt_body --task 99 --column wont_do --dl DL-7)"
eq "wont_do patch + --dl → explicit dl wins"        '"DL-0007"' "$(jq -c '.payload.dl_number' <<<"$b")"
eq "wont_do patch + --dl → pr_number still null"    '[true,null]' "$(jq -c '[(.payload|has("pr_number")), .payload.pr_number]' <<<"$b")"

b="$(pt_body --task 99 --column wont_do --keep-refs)"
eq "wont_do patch --keep-refs → no payload key"     "false" "$(jq 'has("payload")' <<<"$b")"
eq "wont_do patch --keep-refs → retained notice"    "true"  "$(has 'retained' "$(cat "$_MOVE_ERR")")"

b="$(pt_body --task 99 --column in_review)"
eq "non-wont_do patch → no payload key"             "false" "$(jq 'has("payload")' <<<"$b")"

unset -f kb_api mv_body pt_body
unset KB_BOARD_ID KB_STAGE_WONT_DO KB_STAGE_IN_REVIEW
rm -f "$_MOVE_BODY" "$_MOVE_ERR"; unset _MOVE_BODY _MOVE_ERR; trap - EXIT

# ---------------------------------------------------------------------------
echo "== cmd_create_card --triaged — born-triaged tag (card #4617) =="
# Network-free: stub the POST to echo the request body ($3) and the write-echo to
# pass it through, so we assert on the tags the create body WOULD send. Defined
# AFTER the real-_kbc_write_echo block above so those checks use the real fn.
# Capture the real projection first — the echo-parity pair near the end restores it.
eval "_kbc_write_echo_orig() $(declare -f _kbc_write_echo | tail -n +2)"
kb_api() { printf '%s' "$3"; }
_kbc_write_echo() { printf '%s' "$3"; }   # $3 is the response (see its new signature)
export KB_BOARD_ID=12 KB_STAGE_BACKLOG=48
# These sourced-function legs load no board env, so the filing bar and the title rules would refuse
# cmd_create_card below; they test other flags. The bars' own legs run as a process in
# kbcard-text-selftest.sh, where kb_board_keys_unset clears these exports before each board env is sourced.
export KB_MINT_BAR=off KB_TITLE_BAR=off
# The twin check reads whole boards, which these legs have no API for; its legs run as a process
# in tests/kbcard-twin-selftest.sh.
_kbc_twin_check() { :; }

# has_tag <body-json> <tag> → membership of the created card's flat .tags array.
has_tag() { jq -e --arg t "$2" '((.tags // []) | index($t)) != null' <<<"$1" >/dev/null && echo true || echo false; }

# Native-type board: --triaged adds `triaged`; the native id is used, no type: tag.
export KB_TYPE_TASK=21; unset KB_TYPING_MODE 2>/dev/null || true
b="$(cmd_create_card --type task --name x --triaged 2>/dev/null)"
eq "native + --triaged → triaged tag present" "true"  "$(has_tag "$b" triaged)"
eq "native + --triaged → native card_type_id" "21"    "$(jq -c '.card_type_id' <<<"$b")"
eq "native + --triaged → no type: tag"        "false" "$(has_tag "$b" 'type:task')"

# Negative control: WITHOUT --triaged, no triaged tag (proves the flag is load-bearing).
b="$(cmd_create_card --type task --name x 2>/dev/null)"
eq "native, no flag → triaged tag ABSENT"     "false" "$(has_tag "$b" triaged)"

# Tag-typing board: --triaged rides alongside the type:<alias> fallback tag.
unset KB_TYPE_TASK; export KB_TYPING_MODE=tags
b="$(cmd_create_card --type task --name x --triaged 2>/dev/null)"
eq "tag-mode + --triaged → triaged tag present"   "true" "$(has_tag "$b" triaged)"
eq "tag-mode + --triaged → type:task tag present" "true" "$(has_tag "$b" 'type:task')"

# The roundtable use-case: caller passes its PM policy tag, the toolkit adds triaged.
b="$(cmd_create_card --type task --name x --tags backlog:pm --triaged 2>/dev/null)"
eq "--tags + --triaged → caller tag kept"    "true" "$(has_tag "$b" 'backlog:pm')"
eq "--tags + --triaged → triaged appended"   "true" "$(has_tag "$b" triaged)"
unset KB_TYPING_MODE KB_TYPE_TASK KB_BOARD_ID KB_STAGE_BACKLOG

# ---------------------------------------------------------------------------
echo "== swimlane resolution + list projection (card-4637) =="
# Swimlanes are keyed by id in the env (KB_SWIMLANE_<id>=<name>) — the INVERSE of
# KB_STAGE_<name>=<id> — because swimlane names are freeform (hyphens/spaces) and
# can't be env-var suffixes. Scrub any the operator's shell exported first.
# shellcheck disable=SC2086
unset ${!KB_SWIMLANE_@} 2>/dev/null || true
export KB_SWIMLANE_1=device
export KB_SWIMLANE_2=backend

# _kbc_swimlane_map — {id:name} object from the env; keys are strings, empty-valued vars skipped.
eq "swimlane map resolves both lanes"   '{"1":"device","2":"backend"}' "$(_kbc_swimlane_map)"
export KB_SWIMLANE_3=""
eq "empty-valued swimlane var skipped"  '{"1":"device","2":"backend"}' "$(_kbc_swimlane_map)"
unset KB_SWIMLANE_3

# _kbc_swimlane_is_laneless_ref — the ONE owner of which refs mean "no lane", shared by
# the two write paths and the list filter. `0` counts because lane ids are positive, so
# it never named a real lane; a lane NAME never does, which is why a lane literally named
# `none` must be addressed by id.
lanelessq() { if _kbc_swimlane_is_laneless_ref "$1"; then echo yes; else echo no; fi; }
eq "'none' is a laneless ref"        "yes" "$(lanelessq none)"
eq "'0' is a laneless ref"           "yes" "$(lanelessq 0)"
eq "a lane name is NOT laneless"     "no"  "$(lanelessq device)"
eq "a real lane id is NOT laneless"  "no"  "$(lanelessq 2)"

# swimlane_id — name→id, numeric passthrough, unmapped name errors LOUD (rc 2) —
# so a typo'd --swimlane never silently lists nothing (parity with stage_id).
eq "name resolves to its id"     "2"    "$(swimlane_id backend)"
eq "numeric id passes through"   "9"    "$(swimlane_id 9)"
rc=0; err="$(swimlane_id nope 2>&1)" || rc=$?
eq "unmapped name → rc 2"        "2"    "$rc"
eq "unmapped name names itself"  "true" "$(has 'nope' "$err")"

# card-4713: the unresolved-name error must ENUMERATE the board's defined swimlanes
# (id→name, sorted) so it can't be misread as "the board has no such swimlane" — the
# false board-fact this fix prevents. RED-when-reverted: drop the enumeration and this
# fails. Mirrors the board-not-found error's "boards found on this box: …" style.
eq "unresolved name enumerates the defined swimlanes" "true" \
   "$(has 'defined swimlanes: 1=device, 2=backend' "$err")"

# The empty case (a board with NO swimlanes declared) gets a DISTINCT honest line, not
# an empty "defined swimlanes:" list that would read the same as the enumerated case.
# shellcheck disable=SC2086
unset ${!KB_SWIMLANE_@}
err="$(swimlane_id whatever 2>&1)" || true
eq "no-swimlane board → distinct honest empty-case line" "true"  "$(has 'defines no swimlanes' "$err")"
eq "no-swimlane board → NOT an empty enumerated list"    "false" "$(has 'defined swimlanes:' "$err")"
export KB_SWIMLANE_1=device
export KB_SWIMLANE_2=backend

# _kbc_list_project — synthetic cards (board 12 has NO swimlanes, so it must be
# unit-tested). Projection surfaces swimlane_id + the resolved name (null when the
# card has no lane or the env doesn't map it); the filter is a client-side select.
CARDS='[{"id":1,"name":"a","workflow_stage_id":48,"card_type_id":7,"swimlane_id":1,"payload":{}},
        {"id":2,"name":"b","workflow_stage_id":48,"card_type_id":7,"swimlane_id":2,"payload":{}},
        {"id":3,"name":"c","workflow_stage_id":49,"card_type_id":7,"payload":{}}]'
proj() { printf '%s' "$CARDS" | _kbc_list_project "$1" "$2" "$3" "$4"; }

eq "projection surfaces swimlane_id"     "1"        "$(proj '' '' '' '' | jq -c '.[0].swimlane_id')"
eq "projection resolves swimlane name"   '"device"' "$(proj '' '' '' '' | jq -c '.[0].swimlane')"
eq "no-lane card → swimlane_id null"     "null"     "$(proj '' '' '' '' | jq -c '.[2].swimlane_id')"
eq "no-lane card → swimlane name null"   "null"     "$(proj '' '' '' '' | jq -c '.[2].swimlane')"

eq "--swimlane 2 → only card 2"          "[2]"      "$(proj '' '' '' 2  | jq -c 'map(.id)')"
eq "--swimlane 1 + stage 48 → card 1"    "[1]"      "$(proj 48 '' '' 1  | jq -c 'map(.id)')"
eq "no swimlane filter → all 3 rows"     "3"        "$(proj '' '' '' '' | jq 'length')"

# card-5766: the LANELESS filter. Its value is the projection's own key for a card with
# no lane, `(null | tostring)` == "null" — deliberately distinct from the filter-absent
# value "". The pair below is the whole point: collapsing "laneless" into "absent" (the
# naive reuse of the WRITE-side none→JSON-null rule) returns the WHOLE BOARD while
# looking correct, so the length assertion is what reds on it — the id list alone would
# not, since the laneless card is a member of the whole board either way.
eq "--swimlane none → only the laneless card" "[3]" "$(proj '' '' '' null | jq -c 'map(.id)')"
eq "--swimlane none is NOT the whole board"   "1"   "$(proj '' '' '' null | jq 'length')"
eq "--swimlane none + stage 49 → card 3"      "[3]" "$(proj 49 '' '' null | jq -c 'map(.id)')"
# A laned card must never fall into the laneless bucket, and an EXPLICIT swimlane_id:null
# must land in it exactly like an absent key (the API may spell "no lane" either way).
eq "a laned card never matches laneless" "[]" \
   "$(printf '%s' '[{"id":9,"swimlane_id":2,"payload":{}}]' | _kbc_list_project '' '' '' null | jq -c 'map(.id)')"
eq "explicit swimlane_id:null is laneless" "[8]" \
   "$(printf '%s' '[{"id":8,"swimlane_id":null,"payload":{}}]' | _kbc_list_project '' '' '' null | jq -c 'map(.id)')"

# Robustness: the API's swimlane_id JSON type can't be verified on a board without
# lanes, so the filter keys on the STRINGIFIED id — a STRING-typed swimlane_id must
# still match (a numeric == would silently drop it). Positive control for the type
# assumption we can't otherwise check.
eq "string-typed swimlane_id still filters" "[7]" \
   "$(printf '%s' '[{"id":7,"swimlane_id":"2","payload":{}}]' | _kbc_list_project '' '' '' 2 | jq -c 'map(.id)')"

# Integration (faithful): cmd_list must FAIL LOUD on a typo'd --swimlane, never
# silently list every card with the filter dropped. The guarantee rides on set -e +
# swimlane_id's rc 2 (parity with --column/stage_id) — but any IN-PROCESS capture
# ($()/||) suspends errexit for the code under test and masks it, so cmd_list must
# run at the TOP LEVEL of a fresh subprocess (as the real binary does); the capture
# then crosses a process boundary the outer ||/$() cannot reach into. Fetch is mocked
# so the subprocess is network-free.
_lane_child='set -euo pipefail; source "'"$BIN"'";
  fetch_board_cards() { printf "%s" "[{\"id\":1,\"swimlane_id\":1,\"payload\":{}},{\"id\":2,\"payload\":{}}]"; }
  export KB_API=x KB_TOKEN=y KB_BOARD_ID=12 KB_SWIMLANE_1=device;
  cmd_list --swimlane "$1"'
out="$(bash -c "$_lane_child" _ device 2>/dev/null)" || true
eq "valid --swimlane lists that lane"           "[1]" "$(jq -c 'map(.id)' <<<"$out")"
rc=0; out="$(bash -c "$_lane_child" _ bogus 2>/dev/null)" || rc=$?
eq "typo'd --swimlane → rc 2 (loud, no drop)"   "2"   "$rc"
eq "typo'd --swimlane prints NO cards"          ""    "$out"

# card-5766 end-to-end through the real arg parse: the mock board is one laned card (1)
# + one laneless card (2), so the whole-board regression is [1,2] and the correct answer
# is [2] — this is the assertion that separates them. `none` must also never reach
# swimlane_id(), which would reject it rc 2 as an undefined lane name (the pre-fix
# behaviour), so a nonzero rc here is itself a failure.
rc=0; out="$(bash -c "$_lane_child" _ none 2>/dev/null)" || rc=$?
eq "--swimlane none → rc 0 (not an unknown lane)" "0"   "$rc"
eq "--swimlane none lists ONLY the laneless card" "[2]" "$(jq -c 'map(.id)' <<<"$out")"
rc=0; out="$(bash -c "$_lane_child" _ 0 2>/dev/null)" || rc=$?
eq "--swimlane 0 → rc 0"                          "0"   "$rc"
eq "--swimlane 0 is the same laneless filter"     "[2]" "$(jq -c 'map(.id)' <<<"$out")"
unset KB_SWIMLANE_1 KB_SWIMLANE_2

# ---------------------------------------------------------------------------
echo "== _kbc_list_project — the PROJECTED FIELD SET is the filterable surface =="
# A consumer can only filter list OUTPUT on a key the projection emits, and a grep over
# a field it drops returns 0 indistinguishably from an empty board — a live consumer
# concluded "745 cards, 0 dependabot cards" while the `id:<sid>` provenance tag was on
# the card the whole time (`show` returned it). The key set is asserted as an EQUALITY,
# not a contains: a key silently dropped IS the defect, and a contains-check cannot see
# it. RED-when-reverted, stated as a PROPERTY and not as a figure: reverting the projection
# to its old key set reds every leg below that reads a projected key. The figure that
# sentence used to carry was a count of the legs in this block, i.e. a restatement of this
# block with a maintenance schedule — add one leg and it is wrong, with nothing to red. To
# RE-DERIVE it, delete the `external_id:` and `tags:` lines from `_kbc_list_project` in
# `bin/kbcard` and run this file; the reds it prints are the answer. (Do that the safe way
# — see `kbcard-contract-selftest.sh`'s header on why the interactive shape orphans a
# mutant on an agent seat.)
PCARDS='[{"id":1,"name":"a","workflow_stage_id":48,"card_type_id":7,"external_id":990,
          "tags":["id:dep:acme#200","triaged"],"payload":{"dl_number":"DL-0007","pr_number":12}},
         {"id":2,"name":"b","workflow_stage_id":48,"payload":{}}]'
pproj() { printf '%s' "$PCARDS" | _kbc_list_project '' '' '' ''; }
PROJ="$(pproj)"

# ⛔ THE KEY SET IS DELIBERATELY NOT TYPED HERE, AND THAT IS THE WHOLE POINT (card#9173).
# This leg used to carry a literal list of the twelve keys under the name "row key set is
# EXACTLY the documented projection" — while reading no document at all. A check that
# hand-types the contract it claims to compare against the documentation cannot fail in
# the direction it was written for; it is canon #9's decoration. Worse, the literal was
# the FOURTH copy of one list — `bin/kbcard`'s object literal (the authority), the in-bin
# help, README, and this test — and README's copy was already wrong by two keys
# (`assigned_user_id`, `assignee`, live since card#9169) with nothing anywhere to notice.
#
# ⭐ SO THE SET NOW HAS ONE OWNER AND NO COPY LIVES HERE. `tests/kbcard-contract-selftest.sh`
# reads the emitted key sequence out of a LIVE projection and requires both prose surfaces
# to publish exactly it, in order — so a key added to the projection reds there until both
# documents name it. What stays here is the property that file cannot see, because it holds
# one fixture and this one holds a SPARSE row: that the shape is identical on EVERY row
# regardless of what the source card carried, which is what omit-don't-null (card#4387)
# actually claims. A key added to one row and not another reds here and nowhere else.
eq "every row emits the SAME key set (omit-don't-null: the shape does not vary with the source)" "1" \
   "$(jq '[.[] | keys] | unique | length' <<<"$PROJ")"
eq "  …over more than one row (witness: the comparison had more than one row to compare)" "true" \
   "$([[ "$(jq 'length' <<<"$PROJ")" -gt 1 ]] && echo true || echo false)"

# ⭐ TAGS AND EXTERNAL_ID, EACH ROW AGAINST ITS OWN SOURCE — not "verbatim" alone. Row 2
# below is the SPARSE card, and it does NOT carry its tags or external_id verbatim — it
# has none to carry. "Rides every row verbatim", checked only on row 0, was true of row 0
# and untested on row 2; the honest property spanning every row is conditional on the
# source (verbatim when present, the omit-don't-null default when absent), not a single
# constant. Checked against the primitive itself — the source card, matched by id — the
# same discipline as the stage_name reuse leg below.
LP_BAD_TAGS=""
LP_BAD_EXT=""
while IFS=$'\t' read -r _id _want_tags _want_ext; do
    [[ -n "$_id" ]] || continue
    _got_tags="$(jq -c --arg id "$_id" '.[] | select((.id|tostring) == $id) | .tags' <<<"$PROJ")"
    _got_ext="$(jq -c --arg id "$_id" '.[] | select((.id|tostring) == $id) | .external_id' <<<"$PROJ")"
    [[ "$_got_tags" == "$_want_tags" ]] || LP_BAD_TAGS+="id=$_id got=$_got_tags want=$_want_tags; "
    [[ "$_got_ext" == "$_want_ext" ]]  || LP_BAD_EXT+="id=$_id got=$_got_ext want=$_want_ext; "
done < <(jq -r '.[] | [(.id|tostring), ((.tags // []) | tojson), ((.external_id // null) | tojson)] | @tsv' <<<"$PCARDS")
eq "a row's tags equal its source's tags — verbatim when present, [] when absent — every row" \
   "" "$LP_BAD_TAGS"
eq "a row's external_id equals its source's external_id — verbatim when present, null when absent — every row" \
   "" "$LP_BAD_EXT"
# ⭐ THE WITNESS THE WIDENING OWED AND DID NOT PAY. Both loops compare each row to its OWN
# source, so they are satisfied by ANY fixture — including one with no sparse card in it at
# all. The two legs they replaced (`a card with no tags projects []`, `…external_id projects
# null`) compared against a hardcoded `[]`/`null`, so they ALSO pinned that this fixture
# still contains a card carrying neither. Retiring them dropped that pin silently: measured,
# giving row `id:2` a `tags` and an `external_id` reds nothing at all here, while it reded
# two legs before the widening. Without this witness the omit-don't-null property rests on
# an unasserted fixture shape, and the next person to fill in row 2 — the assignment pair is
# the obvious next addition to this block — takes it away with the suite green.
eq "  …over a fixture that still contains a card carrying NEITHER (witness: the defaults are exercised)" "true" \
   "$(jq 'any(.[]; (has("tags") | not) and (has("external_id") | not))' <<<"$PCARDS")"

# The measured consumer query itself: a PREFIX grep over the output for a provenance
# namespace. Exactly what answered 0 before, so it is asserted end-to-end and not as
# "the key exists" — the tag namespace is queried by prefix, not by exact value.
eq "a downstream prefix grep for the provenance tag finds the card" "1" \
   "$(pproj | grep -c 'id:dep:')"
# The assignment pair (card#9169): the board's own id ALWAYS, and the seat name only where
# this install's KB_USER_* vars map it. `list` is the read a second seat uses to find out that
# a card in backlog is already being worked, so a row that dropped the id would answer that
# question with silence — which is the state the whole card exists to remove.
export KB_USER_KANBAN_SOLO=7
eq "a mapped assignee projects BOTH the id and the seat name" '[7,"kanban_solo"]' \
   "$(printf '%s' '[{"id":4,"payload":{},"assigned_user_id":7}]' \
      | _kbc_list_project '' '' '' '' | jq -c '[.[0].assigned_user_id, .[0].assignee]')"
eq "an UNMAPPED assignee keeps the raw id and renders name null" '[555,null]' \
   "$(printf '%s' '[{"id":5,"payload":{},"assigned_user_id":555}]' \
      | _kbc_list_project '' '' '' '' | jq -c '[.[0].assigned_user_id, .[0].assignee]')"
eq "an UNASSIGNED card projects the pair as null,null" '[null,null]' \
   "$(printf '%s' '[{"id":6,"payload":{}}]' \
      | _kbc_list_project '' '' '' '' | jq -c '[.[0].assigned_user_id, .[0].assignee]')"
unset KB_USER_KANBAN_SOLO
# …and with NO seats declared at all the id still rides every row: the name is the ornament,
# the id is the answer.
eq "no KB_USER_* declared ⇒ id still projected, name null" '[7,null]' \
   "$(printf '%s' '[{"id":7,"payload":{},"assigned_user_id":7}]' \
      | _kbc_list_project '' '' '' '' | jq -c '[.[0].assigned_user_id, .[0].assignee]')"

# description stays OUT by design — unbounded free text on every row of a whole-board
# read. This assertion is the bound; `show` is where a description is read.
eq "description is NOT projected, even when the card carries one" "false" \
   "$(printf '%s' '[{"id":3,"description":"x","payload":{}}]' \
      | _kbc_list_project '' '' '' '' | jq -c '.[0] | has("description")')"

# card#10847: card order within a column IS the priority order, key (position ASC, id ASC),
# top = lowest (operator ruling, rt#552). So every row carries `position`, and the ARRAY ORDER
# is that key within each stage, stages ascending by id. The fixture arrives in an order that
# is none of those keys — not by id, not by position, stages interleaved — and carries a
# position TIE (ids 30 and 12 at 2048) that only the id half of the key can break, plus a
# FRACTIONAL position (the API's float) that must sort numerically, not as text.
ORD_CARDS='[{"id":30,"workflow_stage_id":49,"position":2048,"payload":{}},
            {"id":5, "workflow_stage_id":48,"position":3072,"payload":{}},
            {"id":12,"workflow_stage_id":49,"position":2048,"payload":{}},
            {"id":40,"workflow_stage_id":48,"position":1024,"payload":{}},
            {"id":7, "workflow_stage_id":49,"position":512.5,"payload":{}},
            {"id":3, "workflow_stage_id":49,"position":10000,"payload":{}}]'
ord() { printf '%s' "$ORD_CARDS" | _kbc_list_project "$1" '' '' ''; }
eq "every row projects its source card's position" "true" \
   "$(jq -n --argjson src "$ORD_CARDS" --argjson got "$(ord '')" \
        '($src | map({key: (.id|tostring), value: .position}) | from_entries) as $want
         | ($got | length) == ($src | length)
           and all($got[]; has("position") and .position == $want[.id|tostring])')"
eq "rows are ordered by stage, then (position ASC, id ASC) — the tie at 2048 broken by id" \
   "[40,5,7,12,30,3]" "$(ord '' | jq -c 'map(.id)')"
eq "a --column read keeps (position, id) order within that one stage" \
   "[7,12,30,3]" "$(ord 49 | jq -c 'map(.id)')"
# The key is (position, id) and NOT id alone: a fixture sorted by id would pass the tie leg
# above by accident, so this pair pins that a lower id with a HIGHER position sorts after.
eq "  …position outranks id (id 3 at 10000 sorts after id 30 at 2048)" "true" \
   "$(ord 49 | jq '(map(.id) | index(3)) > (map(.id) | index(30))')"
# Position is ONE ranking per stage across every swimlane (kanban-board DL-284: its reorder
# route places a card against the whole stage), so the key deliberately carries no swimlane_id.
# Two lanes with INTERLEAVED positions plus one laneless card: a lane-partitioned key emits
# each lane whole, laneless (null) first — [6,1,2,3,4,5] — while the stage-wide ranking
# interleaves all three by position.
LANE_CARDS='[{"id":1,"workflow_stage_id":49,"swimlane_id":10,"position":1024,"payload":{}},
             {"id":2,"workflow_stage_id":49,"swimlane_id":10,"position":3072,"payload":{}},
             {"id":3,"workflow_stage_id":49,"swimlane_id":10,"position":5120,"payload":{}},
             {"id":4,"workflow_stage_id":49,"swimlane_id":20,"position":2048,"payload":{}},
             {"id":5,"workflow_stage_id":49,"swimlane_id":20,"position":4096,"payload":{}},
             {"id":6,"workflow_stage_id":49,"position":2560,"payload":{}}]'
eq "swimlaned column: rows follow the STAGE-WIDE ranking, not a per-lane grouping (DL-284)" \
   "[1,4,6,2,5,3]" \
   "$(printf '%s' "$LANE_CARDS" | _kbc_list_project 49 '' '' '' | jq -c 'map(.id)')"
eq "  …and within one lane the relative order still matches the board" \
   "[1,2,3]" \
   "$(printf '%s' "$LANE_CARDS" | _kbc_list_project 49 '' '' '' | jq -c 'map(select(.swimlane_id == 10) | .id)')"

# ---------------------------------------------------------------------------
echo "== cmd_list — a FILTERED read reports its denominator on stderr =="
# A filtered [] is indistinguishable from an empty board at the call site: the caller
# sees the numerator and never the population. The line goes to STDERR so stdout stays
# exactly the array every existing consumer parses. Run through the REAL arg parse in a
# fresh subprocess (mocked fetch, network-free) — the stream split is a property of the
# whole verb, not of the projection.
_mktmp_scratch
_diag_board='[{"id":1,"workflow_stage_id":48,"payload":{}},
              {"id":2,"workflow_stage_id":49,"payload":{}},
              {"id":3,"workflow_stage_id":49,"payload":{}}]'
_diag_child='set -euo pipefail; source "'"$BIN"'";
  fetch_board_cards() { printf "%s" "$DIAG_BOARD"; }
  export KB_API=x KB_TOKEN=y KB_BOARD_ID=12 KB_STAGE_BACKLOG=48 KB_STAGE_HELD=49 KB_STAGE_WONT_DO=99;
  cmd_list "$@"'
export DIAG_BOARD="$_diag_board"
diag() { bash -c "$_diag_child" _ "$@" >"$TMP/diag.out" 2>"$TMP/diag.err"; }

diag --column backlog
eq "filtered stdout is still just the array"  "[1]" "$(jq -c 'map(.id)' <"$TMP/diag.out")"
# …and byte-identically so. The assertion above cannot carry this alone: jq EMITS its
# value before erroring on trailing garbage, so a diagnostic line leaking onto stdout
# after the array leaves it green. The FILTERED run is the one that can leak (it is the
# only one that prints a diagnostic at all), so it needs its own byte comparison — the
# unfiltered `cmp` below can never observe this class.
printf '%s' "$_diag_board" | _kbc_list_project 48 '' '' '' >"$TMP/diagf.want"
eq "filtered stdout is byte-identical to the projection output (no leak onto stdout)" "true" \
   "$(cmp -s "$TMP/diag.out" "$TMP/diagf.want" && echo true || echo false)"
eq "filtered run names matched-of-total"      "true" \
   "$(has 'kbcard: list --column backlog: 1 of 3 board cards matched' "$(cat "$TMP/diag.err")")"

# The 0-of-N case is the whole point: an empty answer that names its population is a
# different statement from an empty answer that does not.
diag --column wont_do
eq "an empty filtered result is still []"     "[]" "$(jq -c '.' <"$TMP/diag.out")"
eq "…and still reports the population it came out of" "true" \
   "$(has 'kbcard: list --column wont_do: 0 of 3 board cards matched' "$(cat "$TMP/diag.err")")"

# Every active flag is echoed AS TYPED, so a caller running several list reads can tell
# the lines apart.
diag --column held --type bug
eq "both active filters are named in the line" "true" \
   "$(has 'kbcard: list --column held --type bug: 0 of 3 board cards matched' "$(cat "$TMP/diag.err")")"

# UNFILTERED: nothing on stderr — the array's own length IS the denominator, and a line
# printed here would be noise on the most common invocation.
diag
eq "an unfiltered read prints NOTHING on stderr" "" "$(cat "$TMP/diag.err")"
eq "…and still lists the whole board"            "3" "$(jq 'length' <"$TMP/diag.out")"
# Byte-identity of stdout with the projection's own output, trailing newline included:
# the diagnostic capture reprints what used to stream straight through, and a doubled or
# missing final newline is invisible to every command-substitution assertion above.
printf '%s' "$_diag_board" | _kbc_list_project '' '' '' '' >"$TMP/diag.want"
eq "stdout is byte-identical to the projection output" "true" \
   "$(cmp -s "$TMP/diag.out" "$TMP/diag.want" && echo true || echo false)"
unset DIAG_BOARD

# ---------------------------------------------------------------------------
echo "== _kbc_build_payload — shared create/patch payload assembly (card-4511, dedup D2) =="
# Single home for the payload-merge jq + version_target guard + DL-canon + pr
# appends that create-card and patch both need. RED-when-reverted: these pin the
# exact merged object, so a helper that diverged from either original (dropped a
# field, lost pr_number/issue_number's numeric typing, skipped the DL canon) FAILS here.
unset KB_CF_VERSION_TARGET 2>/dev/null || true
export KB_CF_VERSION_TARGET=99   # board HAS the version_target custom field

# Full flag set: DL canonicalized (DL-93→DL-0093), pr_number coerced to a JSON
# NUMBER, pr_url a string, version_target written (board has the CF).
eq "full flag set → exact merged payload" \
   '{"dl_number":"DL-0093","pr_number":178,"pr_url":"https://github.com/o/r/pull/0","version_target":"v0.9.2"}' \
   "$(_kbc_build_payload DL-93 178 https://github.com/o/r/pull/0 v0.9.2 | jq -Sc .)"

# origin (trailing 7th arg, create-only) rides the same assembler and is sent as a string.
eq "origin arg included, sent as a string" \
   '{"dl_number":"DL-0001","origin":"preemptive"}' \
   "$(_kbc_build_payload 1 '' '' '' '' '' preemptive | jq -Sc .)"

# issue_number / issue_url mirror pr_number / pr_url — issue_number NUMERIC-coerced (a JSON
# number, not "300"), issue_url a string, both INDEPENDENT of the pr_* pair. RED-when-reverted:
# drop issue_number from the assembler's numeric keys and issue_number becomes a string.
eq "issue_number coerced to a JSON number + issue_url string" \
   '{"issue_number":300,"issue_url":"https://github.com/o/r/issues/300"}' \
   "$(_kbc_build_payload '' '' '' '' 300 https://github.com/o/r/issues/300 | jq -Sc .)"
# Co-stamping: --issue + --pr in one call yield BOTH pairs, independently (like dl/pr coexist).
eq "issue + pr co-stamp — both number-typed keys present, independent" \
   '{"issue_number":300,"pr_number":305}' \
   "$(_kbc_build_payload '' 305 '' '' 300 '' | jq -Sc .)"
# An omitted --issue leaves issue_number ABSENT (not null) — the untriaged/serializer omit rule.
eq "no --issue → issue_number key ABSENT (not null)" "false" \
   "$(_kbc_build_payload '' '' '' '' '' '' | jq 'has("issue_number")')"

# No flags → empty object (create's length-gate / patch's !={} both key on this).
eq "no flags → {}" "{}" "$(_kbc_build_payload '' '' '' '')"

# Version guard: a board WITHOUT the CF drops version_target + warns (never 422s).
unset KB_CF_VERSION_TARGET
rc=0; out="$(_kbc_build_payload '' '' '' v1.2.3 2>/dev/null)" || rc=$?
eq "version w/o CF → rc 0"            "0"    "$rc"
eq "version w/o CF → empty payload"   "{}"   "$out"
err="$(_kbc_build_payload '' '' '' v1.2.3 2>&1 >/dev/null)"
eq "version w/o CF → warns on stderr" "true" "$(has 'version_target field' "$err")"
# The '000' sentinel is treated as absent too.
export KB_CF_VERSION_TARGET=000
eq "version_target=000 sentinel → dropped" "{}" "$(_kbc_build_payload '' '' '' v1.2.3 2>/dev/null)"
unset KB_CF_VERSION_TARGET

# Malformed --dl fails LOUD (rc 2) before any output — never a plausible-wrong DL.
rc=0; out="$(_kbc_build_payload not-a-dl '' '' '' 2>/dev/null)" || rc=$?
eq "malformed --dl → rc 2"       "2" "$rc"
eq "malformed --dl → no payload" ""  "$out"

# Integration: create-card and patch, given the SAME dl/pr/pr_url/version, must send
# byte-identical payload — the whole point of sharing one assembler. Stub the
# API to echo the request body; assert the flat .payload objects match.
kb_api() { printf '%s' "$3"; }
_kbc_write_echo() { printf '%s' "$3"; }   # $3 is the response (see its new signature)
export KB_BOARD_ID=12 KB_STAGE_BACKLOG=48 KB_TYPE_TASK=21 KB_CF_VERSION_TARGET=99
unset KB_TYPING_MODE 2>/dev/null || true
cpay="$(cmd_create_card --type task --name x --dl DL-7 --pr 42 --pr-url https://github.com/o/r/pull/42 --version v1.0.0 2>/dev/null | jq -Sc '.payload')"
ppay="$(cmd_patch --task 99 --dl DL-7 --pr 42 --pr-url https://github.com/o/r/pull/42 --version v1.0.0 2>/dev/null | jq -Sc '.payload')"
eq "create + patch send identical payload" "$cpay" "$ppay"
eq "and it is the expected object" \
   '{"dl_number":"DL-0007","pr_number":42,"pr_url":"https://github.com/o/r/pull/42","version_target":"v1.0.0"}' "$cpay"

# --issue / --issue-url wired through create-card AND patch: issue_number number-typed, and a
# card co-stamped with --issue + --pr carries BOTH lifecycle pairs, independently.
ci="$(cmd_create_card --type task --name x --issue 300 --issue-url https://github.com/o/r/issues/300 2>/dev/null | jq -Sc '.payload')"
eq "create-card --issue → number-typed issue_number + issue_url" \
   '{"issue_number":300,"issue_url":"https://github.com/o/r/issues/300"}' "$ci"
pi="$(cmd_patch --task 99 --issue 300 --issue-url https://github.com/o/r/issues/300 2>/dev/null | jq -Sc '.payload')"
eq "patch --issue sends the identical issue payload" "$ci" "$pi"
co="$(cmd_create_card --type task --name x --issue 300 --pr 305 --pr-url https://github.com/o/r/pull/305 2>/dev/null | jq -Sc '.payload')"
eq "create-card --issue + --pr co-stamp both keys, independent" \
   '{"issue_number":300,"pr_number":305,"pr_url":"https://github.com/o/r/pull/305"}' "$co"

# card-4714: patch --swimlane writes the card's TOP-LEVEL swimlane_id (not a payload
# key), resolving a name through the SAME swimlane_id() helper `list` uses. A numeric
# --task short-circuits resolve_task (no search call) and kb_api is stubbed to echo the
# request body, so this is network-free. Assert on the flat .swimlane_id.
export KB_SWIMLANE_1=device KB_SWIMLANE_2=backend
sp() { cmd_patch --task 99 "$@" 2>/dev/null | jq -c '.'; }
eq "patch --swimlane by name → resolved id"        "2"    "$(sp --swimlane backend | jq -c '.swimlane_id')"
eq "patch --swimlane by numeric id → passthrough"  "5"    "$(sp --swimlane 5 | jq -c '.swimlane_id')"
# none/0 unassign: the key must be PRESENT and null (an EXPLICIT null clears the column
# per the API's per-key merge) — assert `[has, value]` so an absent key (setter reverted)
# reds instead of reading the same as a genuine null.
eq "patch --swimlane none → key present + null (unassign)" '[true,null]' \
   "$(sp --swimlane none | jq -c '[has("swimlane_id"), .swimlane_id]')"
eq "patch --swimlane 0 → key present + null (unassign)"    '[true,null]' \
   "$(sp --swimlane 0 | jq -c '[has("swimlane_id"), .swimlane_id]')"
# swimlane_id is a top-level column, NOT a payload key — must not leak into task.payload.
eq "patch --swimlane sets a top-level column, not payload" "false" \
   "$(sp --swimlane backend | jq '(.payload // {}) | has("swimlane_id")')"
# Negative control: no --swimlane leaves the key ABSENT (proves the flag is load-bearing).
eq "patch without --swimlane → swimlane_id key ABSENT" "false" "$(sp --dl DL-1 | jq 'has("swimlane_id")')"
# A typo'd name fails LOUD (rc 2, explicit `|| return 2`) — never a silent wrong write.
# Call cmd_patch directly (not the `sp` pipe wrapper, which would mask it with jq's rc).
rc=0; cmd_patch --task 99 --swimlane bogus >/dev/null 2>&1 || rc=$?
eq "patch --swimlane typo → rc 2 (loud, no write)" "2" "$rc"

# The write echo SURFACES swimlane_id ONLY when --swimlane was set (parity with it
# always showing workflow_stage_id) — so a --swimlane patch confirms the resulting lane
# and other patches keep their echo shape. The REAL _kbc_write_echo (captured above,
# restored here — not a copy) + a kb_api returning the server's {data:…} envelope.
kb_api() { printf '%s' '{"data":{"id":99,"name":"x","workflow_stage_id":5,"swimlane_id":2}}'; }
eval "_kbc_write_echo() $(declare -f _kbc_write_echo_orig | tail -n +2)"
eq "patch --swimlane echo surfaces swimlane_id"      "true"  "$(cmd_patch --task 99 --swimlane backend 2>/dev/null | jq 'has("swimlane_id")')"
eq "patch WITHOUT --swimlane echo omits swimlane_id" "false" "$(cmd_patch --task 99 --dl DL-1 2>/dev/null | jq 'has("swimlane_id")')"
unset -f sp

# ---------------------------------------------------------------------------
echo "== cmd_create_card --swimlane — birth a card ON a lane (card#5671, roundtable #205) =="
# The gap: create-card rejected --swimlane (rc 2, `unknown arg`) while patch and list both
# advertised it two lines away in the same usage block, so minting onto a lane took
# create-then-patch — leaving a laneless window any lane-keyed reader can observe.
# The create POST honours swimlane_id at birth (measured on a swimlaned board, roundtable
# #205), so the flag rides the create body directly; no create+patch composition.
# Network-free: kb_api echoes the request body ($3); the write-echo passes it through.
# _CC_POSTED records whether kb_api was reached AT ALL — the fail-before-write assertion
# below is about a POST that must never happen, which a body assertion alone cannot show.
_CC_POSTED="$(mktemp)"; trap 'rm -f "$_CC_POSTED"' EXIT
kb_api() { printf 'yes' > "$_CC_POSTED"; printf '%s' "$3"; }
_kbc_write_echo() { printf '%s' "$3"; }   # $3 is the response (see its new signature)
export KB_BOARD_ID=12 KB_STAGE_BACKLOG=48 KB_TYPE_TASK=21
cc() { : > "$_CC_POSTED"; cmd_create_card --type task --name x "$@" 2>/dev/null | jq -c '.'; }

eq "create --swimlane by name → resolved id"       "2" "$(cc --swimlane backend | jq -c '.swimlane_id')"
eq "create --swimlane by numeric id → passthrough" "5" "$(cc --swimlane 5       | jq -c '.swimlane_id')"
# none/0 birth the card explicitly laneless: the key must be PRESENT and null, so an
# absent key (flag silently dropped) reds instead of reading the same as a genuine null.
eq "create --swimlane none → key present + null" '[true,null]' \
   "$(cc --swimlane none | jq -c '[has("swimlane_id"), .swimlane_id]')"
eq "create --swimlane 0 → key present + null"    '[true,null]' \
   "$(cc --swimlane 0    | jq -c '[has("swimlane_id"), .swimlane_id]')"
# swimlane_id is a top-level column, NOT a payload key — must not leak into task.payload.
eq "create --swimlane sets a top-level column, not payload" "false" \
   "$(cc --swimlane backend | jq '(.payload // {}) | has("swimlane_id")')"
# Negative control: without the flag the key is ABSENT (proves the flag is load-bearing,
# and that an ordinary create's body is byte-unchanged by this feature).
eq "create without --swimlane → key ABSENT" "false" "$(cc | jq 'has("swimlane_id")')"

# A typo'd lane must fail rc 2 with NO POST AT ALL. Accepting the flag and then birthing
# the card laneless (or in a wrong lane) is strictly worse than the old rc-2 rejection —
# a wrong card exists and something has to notice it. Assert the write never happened.
: > "$_CC_POSTED"
rc=0; cmd_create_card --type task --name x --swimlane bogus >/dev/null 2>&1 || rc=$?
eq "create --swimlane typo → rc 2"              "2"  "$rc"
eq "create --swimlane typo → NO card POSTed"    ""   "$(cat "$_CC_POSTED")"
# Positive control for that assertion: the same probe records a POST on the happy path,
# so the empty result above is a measurement, not a stub that never writes.
: > "$_CC_POSTED"; cmd_create_card --type task --name x --swimlane backend >/dev/null 2>&1
eq "control: a valid create DOES reach the POST" "yes" "$(cat "$_CC_POSTED")"
# An explicitly-empty value is a caller bug (an unexpanded var), not "use the default".
rc=0; cmd_create_card --type task --name x --swimlane "" >/dev/null 2>&1 || rc=$?
eq "create --swimlane \"\" → rc 2" "2" "$rc"

# ONE owner for the none/0→null rule (canon #5): create-card and patch must map the SAME
# ref to the SAME swimlane_id. RED-when-reverted: re-inline a second none/0 branch in
# either command and any divergence — notably `0` writing 0 instead of null — reds here.
for ref in backend 5 none 0; do
    eq "create/patch agree on --swimlane $ref" \
       "$(cmd_patch --task 99 --swimlane "$ref" 2>/dev/null | jq -c '.swimlane_id')" \
       "$(cc --swimlane "$ref" | jq -c '.swimlane_id')"
done

# The write echo surfaces swimlane_id ONLY when the flag was passed — same rule as patch,
# so the caller sees the lane the server recorded. Uses the REAL projection over a server
# {data:…} envelope (captured before the patch block; restored here, not re-implemented).
kb_api() { printf '%s' '{"data":{"id":77,"name":"x","workflow_stage_id":48,"swimlane_id":2}}'; }
eval "_kbc_write_echo() $(declare -f _kbc_write_echo_orig | tail -n +2)"
eq "create --swimlane echo surfaces swimlane_id"      "true" \
   "$(cmd_create_card --type task --name x --swimlane backend 2>/dev/null | jq 'has("swimlane_id")')"
eq "create WITHOUT --swimlane echo omits swimlane_id" "false" \
   "$(cmd_create_card --type task --name x 2>/dev/null | jq 'has("swimlane_id")')"

rm -f "$_CC_POSTED"; unset _CC_POSTED; trap - EXIT
unset KB_BOARD_ID KB_STAGE_BACKLOG KB_TYPE_TASK
unset KB_SWIMLANE_1 KB_SWIMLANE_2
unset -f cc _kbc_write_echo_orig

# ---------------------------------------------------------------------------
echo "== patch's corrective setters — the five write-once-at-birth fields (card#5776) =="
# THE CLASS: --name/--tags/--type/--external-id/--origin were settable only by create-card,
# so a card minted wrong stayed wrong. The shipped consequence was a card name stamped once
# from a PR title that Dependabot then RETARGETED — the card asserted a version the merged
# diff never landed, with no supported way to retitle it.
#
# Network-free: a numeric --task short-circuits resolve_task; kb_api dispatches on the METHOD
# so the tag read-merge-write has a GET to read (patch must re-send the whole list — the API
# replaces `tags` wholesale) while the PATCH echoes its request body back to be asserted on.
# The request log is what makes "no write happened" a measurement rather than an assumption.
_REQ_LOG="$(mktemp)"
trap 'rm -f "$_REQ_LOG"' EXIT
_CUR_TAGS='[]'
kb_api() {
    printf '%s\n' "$1" >> "$_REQ_LOG"
    case "$1" in
        GET) printf '{"data":{"id":99,"tags":%s}}' "$_CUR_TAGS" ;;
        *)   printf '%s' "$3" ;;
    esac
}
_kbc_write_echo() { printf '%s' "$3"; }   # $3 is the response (see its new signature)
export KB_BOARD_ID=12 KB_STAGE_BACKLOG=48 KB_STAGE_IN_REVIEW=50
# pb <args…> — run cmd_patch on a fresh request log, return the PATCH request body.
pb() { : > "$_REQ_LOG"; cmd_patch --task 99 "$@" 2>/dev/null; }
# reqs — the methods this call issued, in order (e.g. "GET PATCH").
reqs() { tr '\n' ' ' < "$_REQ_LOG" | sed 's/ $//'; }

echo "-- --name: the member with the shipped consequence (card#5385) --"
eq "--name writes the new title"      '"retitled"' "$(pb --name retitled | jq -c '.name')"
eq "--name needs no tag read"         "PATCH"      "$(reqs)"
# Negative control: the key is ABSENT without the flag, so the assertion above is the flag's
# doing and not a field this body always carries.
eq "no --name → name key ABSENT"      "false"      "$(pb --dl DL-7 | jq 'has("name")')"

echo "-- --external-id: numeric, fail-loud, and no half-write --"
eq "--external-id writes a JSON number" "4242"     "$(pb --external-id 4242 | jq -c '.external_id')"
eq "no --external-id → key ABSENT"      "false"    "$(pb --dl DL-7 | jq 'has("external_id")')"
: > "$_REQ_LOG"
rc=0; err="$(cmd_patch --task 99 --external-id abc 2>&1 >/dev/null)" || rc=$?
eq "--external-id non-numeric → rc 2"          "2"    "$rc"
eq "--external-id non-numeric names the flag"  "true" "$(has '--external-id must be numeric' "$err")"
eq "--external-id non-numeric → NO request"    ""     "$(reqs)"
# Positive control for that empty result: the same probe DOES record a PATCH when the value
# is valid, so "no request" is a measurement and not a stub that never writes.
eq "control: a valid --external-id reaches the PATCH" "PATCH" "$(pb --external-id 4242 >/dev/null; reqs)"

echo "-- --type: re-type the card, and never leave it reading as two types --"
export KB_TYPE_TASK=21; unset KB_TYPING_MODE 2>/dev/null || true
_CUR_TAGS='["type:bug","keep"]'
b="$(pb --type task)"
eq "native board → card_type_id written"        "21"          "$(jq -c '.card_type_id' <<<"$b")"
eq "native board → stale type: tag dropped"     '["keep"]'    "$(jq -c '.tags' <<<"$b")"
eq "--type reads the current tags first"        "GET PATCH"   "$(reqs)"
# The mixed-board hazard this strip exists for: `list --type bug` resolves an alias with no
# native id through the `type:` TAG clause, so a card retyped to a native type while keeping
# `type:bug` would still answer as a bug. RED-when-reverted: drop the strip and the tags
# assertion above becomes ["type:bug","keep"].
unset KB_TYPE_TASK; export KB_TYPING_MODE=tags
b="$(pb --type task)"
eq "tag board → no card_type_id"                "false"                 "$(jq 'has("card_type_id")' <<<"$b")"
eq "tag board → type: tag swapped, not added"   '["keep","type:task"]'  "$(jq -c '.tags' <<<"$b")"
unset KB_TYPING_MODE; export KB_TYPE_TASK=21
rc=0; err="$(cmd_patch --task 99 --type 'not an alias' 2>&1 >/dev/null)" || rc=$?
eq "--type with a space → rc 2"                 "2"    "$rc"
eq "--type with a space names the flag"         "true" "$(has "--type 'not an alias'" "$err")"
eq "no --type → card_type_id key ABSENT"        "false" "$(pb --dl DL-7 | jq 'has("card_type_id")')"

echo "-- --tags: replaces the list wholesale, and composes with --triaged --"
_CUR_TAGS='["dropped"]'
eq "--tags replaces the whole list"     '["a","b"]'          "$(pb --tags a,b | jq -c '.tags')"
eq "--tags reads the current tags first" "GET PATCH"         "$(reqs)"
eq "--tags + --triaged appends triaged" '["a","b","triaged"]' "$(pb --tags a,b --triaged | jq -c '.tags')"
eq "no tag flag → tags key ABSENT"      "false"              "$(pb --dl DL-7 | jq 'has("tags")')"

echo "-- --tags / --type carry forward the tags --tags may not send (card#12348) --"
# THE DEFECT. --tags replaced the list without reading it, so a card's bridge stamps
# (`created-by:<agent>`, `idem:<agent>:<key>`) were deleted — and _kbc_tag_guard refuses
# those prefixes in --tags / --add-tags, so no caller could ever put them back. The card lost
# its dedupe key, and the bridge's next mint with that key made a duplicate (board 3, card#12347).
# The carried set is every stored member matching a `refused_prefixes` entry of the rule file.
# pbe <args…> — pb, with the call's stderr in $_pbe_err.
pbe() { : > "$_REQ_LOG"; local _e; _e="$(mktemp)"; cmd_patch --task 99 "$@" 2>"$_e"; _pbe_err="$(cat "$_e")"; rm -f "$_e"; }
_CUR_TAGS='["old","created-by:x","idem:x:k"]'
b="$(pbe --tags a,b)"
eq "⭐ --tags on a stamped card keeps both stamps, after the given list" \
   '["a","b","created-by:x","idem:x:k"]' "$(jq -c '.tags' <<<"$b")"
eq "…and reads the card to find them"   "GET PATCH"          "$(reqs)"
pbe --tags a,b >/dev/null
eq "…and names what it carried on stderr" "true" \
   "$(has "carries forward the card's created-by:x, idem:x:k" "$_pbe_err")"
b="$(pbe --tags a,b --triaged)"
eq "--tags + --triaged on a stamped card → given, stamps, triaged" \
   '["a","b","created-by:x","idem:x:k","triaged"]' "$(jq -c '.tags' <<<"$b")"
b="$(pbe --type task)"
eq "--type on a stamped card keeps both stamps" '["old","created-by:x","idem:x:k"]' "$(jq -c '.tags' <<<"$b")"
pbe --type task >/dev/null
eq "…and --type alone (nothing replaced) prints no carry line" "false" "$(has "carries forward the card's" "$_pbe_err")"
b="$(pbe --tags a --type task)"
eq "--tags + --type on a stamped card keeps both stamps" '["a","created-by:x","idem:x:k"]' "$(jq -c '.tags' <<<"$b")"
# Derived from the rule file, so a prefix added there is carried and asserted without an edit here.
_rp_tags="$(jq -c '[.tags.refused_prefixes[].prefix + "v"]' "$KBC_TEXT_RULES")"
eq "the prefix derivation carries real data (positive control)" "true" "$(jq 'length > 0' <<<"$_rp_tags")"
_CUR_TAGS="$(jq -c '["old"] + .' <<<"$_rp_tags")"
eq "every refused_prefixes member the card holds is carried" \
   "$(jq -c '["a"] + .' <<<"$_rp_tags")" "$(pbe --tags a | jq -c '.tags')"
_CUR_TAGS='["old","created-by:x","idem:x:k"]'
: > "$_REQ_LOG"
rc=0; err="$(cmd_patch --task 99 --tags a,idem:x:k2 2>&1 >/dev/null)" || rc=$?
eq "--tags naming idem: is still refused → rc 2"  "2"    "$rc"
eq "…in the guard's words"                        "true" "$(has "'idem:x:k2' is a data tag" "$err")"
eq "…with NO request"                             ""     "$(reqs)"
b="$(pbe --remove-tags idem:x:k)"
eq "--remove-tags idem:x:k still removes it"      '{"remove_tags":["idem:x:k"]}' "$(jq -c '{remove_tags}' <<<"$b")"
eq "…with no read and no tags key"                "PATCH false" "$(reqs) $(jq 'has("tags")' <<<"$b")"
_CUR_TAGS='["old","keep"]'
b="$(pbe --tags a,b)"
eq "a card with no stamp tags gets the list exactly as given" '["a","b"]' "$(jq -c '.tags' <<<"$b")"
pbe --tags a,b >/dev/null
eq "…and no carry line"                           "false" "$(has "carries forward the card's" "$_pbe_err")"
# card#12353. A stored member is matched the way _kbc_tag_guard matches a sent one — after the
# leading-blank trim — so a ` idem:x:k` (writable only through the UI or the raw API), which
# --tags can neither send nor, untrimmed, carry, is kept; the STORED value is what is written.
_CUR_TAGS='["old"," idem:x:k"]'
eq "a stored stamp with a leading blank is carried, stored value unchanged" \
   '["a"," idem:x:k"]' "$(pbe --tags a | jq -c '.tags')"
# The carry line prints STORED tag text to the terminal, so it goes through c0_header
# (card#12311's rule): an ESC there could erase the lines above it. The fixture's ESC is a JSON
# escape, never a raw byte in this file.
_CUR_TAGS='["old","idem:x:k\u001b[2K"]'
pbe --tags a >/dev/null
eq "an ESC in a carried stamp prints escaped on the carry line" "true" \
   "$(has "carries forward the card's idem:x:k?[2K — tags" "$_pbe_err")"
eq "…the raw ESC byte is ABSENT from stderr" "0" \
   "$(printf '%s' "$_pbe_err" | /usr/bin/grep -c -e "$(printf '\033')" || true)"
eq "…and the WRITTEN tag keeps the stored ESC (only the display is filtered)" \
   '["a","idem:x:k\u001b[2K"]' "$(pbe --tags a | jq -c '.tags')"
_CUR_TAGS='["dropped"]'
unset -f pbe; unset _rp_tags _pbe_err

echo "-- --add-tags / --remove-tags: the SERVER's delta keys, no read, no whole list (card#10924) --"
# The board applies add_tags / remove_tags to the list as STORED, under a lock (kanban card#10923).
# A read here would be the racy read-merge-write the keys replace, so the request log must be a
# lone PATCH and the body must carry no `tags` — the board 422s `tags` beside a delta key.
_CUR_TAGS='["held"]'
b="$(pb --add-tags a,b)"
eq "--add-tags sends add_tags, split on commas"   '{"add_tags":["a","b"]}'   "$(jq -c '{add_tags}' <<<"$b")"
eq "--add-tags issues no read"                     "PATCH"                    "$(reqs)"
eq "--add-tags sends no tags key"                  "false"                    "$(jq 'has("tags") or has("remove_tags")' <<<"$b")"
b="$(pb --remove-tags c)"
eq "--remove-tags sends remove_tags"               '{"remove_tags":["c"]}'    "$(jq -c '{remove_tags}' <<<"$b")"
eq "--remove-tags issues no read"                  "PATCH"                    "$(reqs)"
eq "--remove-tags sends no tags key"               "false"                    "$(jq 'has("tags") or has("add_tags")' <<<"$b")"
eq "both flags → both keys, one PATCH" \
   '{"add_tags":["a"],"remove_tags":["c","d"]}' "$(pb --add-tags a --remove-tags c,d | jq -c '{add_tags,remove_tags}')"
eq "…and still no read"                            "PATCH"                    "$(reqs)"
# --triaged only ever adds, so beside a delta it rides add_tags rather than forcing the read.
b="$(pb --add-tags x --triaged)"
eq "--add-tags + --triaged → triaged rides add_tags" '["x","triaged"]'        "$(jq -c '.add_tags' <<<"$b")"
eq "…with no read and no tags key"                 "PATCH false"              "$(reqs) $(jq 'has("tags")' <<<"$b")"
eq "--remove-tags + --triaged → triaged is an add" '{"add_tags":["triaged"],"remove_tags":["c"]}' \
   "$(pb --remove-tags c --triaged | jq -c '{add_tags,remove_tags}')"
# Either flag beside a whole-list writer is refused offline, naming the flag the caller passed.
for _df in --add-tags --remove-tags; do
    for _other in "--tags y" "--type task"; do
        : > "$_REQ_LOG"
        rc=0; err="$(cmd_patch --task 99 "$_df" x $_other 2>&1 >/dev/null)" || rc=$?
        eq "$_df + ${_other%% *} → rc 2"               "2"    "$rc"
        eq "$_df + ${_other%% *} → names both flags"   "true" "$(has "$_df and ${_other%% *} are mutually exclusive" "$err")"
        eq "$_df + ${_other%% *} → NO request"         ""     "$(reqs)"
    done
done
unset _df _other
_CUR_TAGS='[]'

echo "-- --triaged keeps the card's existing tag ORDER (it no longer sorts) --"
# `unique` re-sorted every tag a card carried on an unrelated --triaged patch. First-seen
# order is what create-card writes, so both writers now agree.
_CUR_TAGS='["zeta","alpha"]'
eq "--triaged appends without re-sorting" '["zeta","alpha","triaged"]' "$(pb --triaged | jq -c '.tags')"
_CUR_TAGS='["alpha","triaged"]'
eq "--triaged is idempotent (no dupe)"    '["alpha","triaged"]'        "$(pb --triaged | jq -c '.tags')"
_CUR_TAGS='[]'

echo "-- --origin: provenance is correctable, through the same payload assembler --"
eq "--origin stamps payload.origin"  '"consumer-driven"' "$(pb --origin consumer-driven | jq -c '.payload.origin')"
eq "no --origin → payload key ABSENT" "false"            "$(pb --name x | jq 'has("payload")')"

echo "-- everything resolvable offline is resolved BEFORE any request --"
# A typo'd column must not leave a card tag-read (or worse, half-written): rc 2, no traffic.
: > "$_REQ_LOG"
rc=0; cmd_patch --task 99 --column bogus --triaged >/dev/null 2>&1 || rc=$?
eq "--column typo → rc 2"          "2" "$rc"
eq "--column typo → NO request"    ""  "$(reqs)"
eq "control: a valid --column reaches the PATCH" "50" "$(pb --column in_review | jq -c '.workflow_stage_id')"

echo "-- ONE owner assembles the task fields for BOTH writers (canon #5) --"
# The consolidation IS the fix: five fields drifted onto create-card alone because each
# command carried its own top-level field assembly, so a sixth would drift the same way.
# Stub the shared owner with a sentinel and assert both bodies carry it — re-inline the jq
# in either command and this reds, which no per-field value assertion would.
eval "_kbc_task_fields_orig() $(declare -f _kbc_task_fields | tail -n +2)"
_kbc_task_fields() { printf '{"_shared_owner":true}'; }
eq "create-card assembles via _kbc_task_fields" "true" \
   "$(cmd_create_card --type task --name x 2>/dev/null | jq '._shared_owner')"
eq "patch assembles via _kbc_task_fields"       "true" \
   "$(cmd_patch --task 99 --name y 2>/dev/null | jq '._shared_owner')"
eval "_kbc_task_fields() $(declare -f _kbc_task_fields_orig | tail -n +2)"
unset -f _kbc_task_fields_orig
# And they agree on the RESOLVED value, not just the code path: the same --type alias must
# produce the same card_type_id from both, on a native board and a tag-typed one alike.
eq "create/patch agree on --type (native)" \
   "$(cmd_create_card --type task --name x 2>/dev/null | jq -c '[.card_type_id, (.tags//[]|index("type:task"))]')" \
   "$(pb --type task | jq -c '[.card_type_id, (.tags//[]|index("type:task"))]')"
unset KB_TYPE_TASK; export KB_TYPING_MODE=tags
eq "create/patch agree on --type (tag mode)" \
   "$(cmd_create_card --type task --name x 2>/dev/null | jq -c '[.card_type_id, (.tags//[]|index("type:task"))]')" \
   "$(pb --type task | jq -c '[.card_type_id, (.tags//[]|index("type:task"))]')"

unset KB_TYPING_MODE KB_BOARD_ID KB_STAGE_BACKLOG KB_STAGE_IN_REVIEW
unset -f kb_api pb reqs
unset _CUR_TAGS
rm -f "$_REQ_LOG"; unset _REQ_LOG; trap - EXIT

# ---------------------------------------------------------------------------
echo "== --pr / --issue must name ONE POSITIVE integer — the correlation MINT site (card#7536) =="
# THE DEFECT, and why it is refused HERE rather than handled by each reader: kbcard is the
# reachable operator path that WRITES payload.pr_number / issue_number, and it accepted any
# string. A stored value carrying SEVERAL digit runs is then read two incompatible ways and
# neither reader errors — a board applying kanban's DL-251 rule (`^\D*(\d+)\D*$`) derives NO
# reference, so the card correlates to nothing while its stamp looks set, while a reader that
# strips every non-digit derives the CONCATENATION of the runs ("1.5" -> 15, "2026-08-23" ->
# 20260823): a real but DIFFERENT pull request or issue. One value, two authorities, two
# answers. The refusal is at the mint site because that is upstream of both, and because the
# value is only unambiguous at the moment it is typed.
#
# Unit legs on the shared assembler first, then both verbs as its callers, then the leg that
# makes "before any request" a measurement rather than a claim.
unset KB_CF_VERSION_TARGET 2>/dev/null || true

echo "-- the rule, on the shared assembler --"
# arg 2 is --pr, arg 5 is --issue (see _kbc_build_payload's positional contract).
for bad in 1.5 2026-08-23 "PR 12 of 34" TBD 1.0e20; do
    rc=0; out="$(_kbc_build_payload '' "$bad" '' '' '' '' 2>/dev/null)" || rc=$?
    eq "--pr '$bad' -> rc 2"       "2" "$rc"
    eq "--pr '$bad' -> no payload" ""  "$out"
    rc=0; out="$(_kbc_build_payload '' '' '' '' "$bad" '' 2>/dev/null)" || rc=$?
    eq "--issue '$bad' -> rc 2"       "2" "$rc"
    eq "--issue '$bad' -> no payload" ""  "$out"
done
# The diagnostic names the FLAG and the VALUE — a refusal that names neither leaves the caller
# guessing which of two co-stamped correlation flags it was about.
err="$(_kbc_build_payload '' 1.5 '' '' '' '' 2>&1 >/dev/null || true)"
eq "the refusal names the flag"  "true" "$(has "kbcard: --pr '1.5'" "$err")"
err="$(_kbc_build_payload '' '' '' '' 2026-08-23 '' 2>&1 >/dev/null || true)"
eq "…and names --issue when it is --issue" "true" "$(has "kbcard: --issue '2026-08-23'" "$err")"

# THE POSITIVE CONTROLS, and the reason they are not optional: every assertion above is a
# refusal, and a predicate that refused EVERYTHING would satisfy all of them. The accept set is
# the board's own accept-set NARROWED TO THE POSITIVES — one integer, optionally decorated — so
# a decorated spelling the board canonicalizes must still pass here. (`0` was a control on this
# list until the sign/zero ruling below refused it; the reasoning it carried is preserved and
# answered there.)
eq "control: a bare integer still stamps"     '{"pr_number":178}'   "$(_kbc_build_payload '' 178 '' '' '' '' | jq -Sc .)"
eq "control: a DECORATED integer still stamps" '{"pr_number":"#178"}' "$(_kbc_build_payload '' '#178' '' '' '' '' | jq -Sc .)"
eq "control: PR-085 is one decorated integer"  '{"issue_number":"PR-085"}' "$(_kbc_build_payload '' '' '' '' 'PR-085' '' | jq -Sc .)"
eq "control: a decorated value with an INTERIOR hyphen is not a sign" '{"pr_number":"PR-085"}' \
   "$(_kbc_build_payload '' 'PR-085' '' '' '' '' | jq -Sc .)"
# ⚠ SHAPE, not declared TYPE: a decorated value is not numeric, so it rides as a JSON STRING
# (above) and a `number`-typed pr_number refuses it server-side. That is a different question
# and deliberately not this predicate's — narrowing to a bare integer would refuse a spelling
# the board itself canonicalizes, on a board that declares the field `string`.
#
# ⭐ THE SIGN PIN, FLIPPED — DELIBERATELY, AND THIS IS WHERE THE RULING IS RECORDED.
#
# WHAT THIS LEG USED TO ASSERT, AND WHY IT DID. The first half of card#7536 landed the SHAPE
# rule only, and `-5` satisfies it by construction: `-` is a non-digit, so `-5` is ONE decorated
# integer under the board's own rule. That was left standing rather than narrowed on the spot
# because narrowing it REFUSES a value the approved rule accepts, which was a ruling nobody had
# made — and this leg existed precisely so the narrowing could not land silently. It has now
# been made, and this is its record.
#
# WHY REFUSING IS RIGHT. `-5` was accepted and STORED, and the three readers of that one stamp
# then answered three different ways with none of them erring: this tool stored `-5`; the board
# drops the sign with the rest of the decoration and indexes the card under github_pr ref "5",
# a real but DIFFERENT pull request (MEASURED on the vendored 1:1 mirror of the server's rule,
# `canonicalize('github_pr', '-5') === '5'`, not inferred); and the reconciler's own ADMISSION
# test, `is_numeric && (float) > 0` — which DL-309 deliberately did NOT widen — declines the
# value outright, so the card is invisible to it. Stored, mis-correlated and invisible at once.
# GitHub numbers pull requests and issues from 1, so refusing costs no legitimate caller, and it
# collapses the three answers into one at the MINT site, which is the cheapest place to fix it
# and the only point at which the value is still unambiguous.
#
# ZERO GOES WITH IT, as its own explicit ruling and not a side effect of the sign. `0` was
# accepted and stamped too (this block's own former positive control asserted it, on the
# reasoning that kbcard's pre-PR placeholder is `.../pull/0`) — but that placeholder is a URL
# and rides on `--pr-url`, which this predicate does not cover and which is untouched; nothing
# in the toolkit passes `--pr 0`. There is no pull request or issue 0 to correlate to, the board
# indexes ref "0" and the same `> 0` admission test declines it, and `--dl` — the third
# correlation key — has refused a token resolving to 0 in its own words since it was written.
# The three keys now agree.
#
# The accept set is still NON-EMPTY and still DECORATED (the four controls above), so the
# refusals below are not satisfiable by a predicate that refuses everything.
for neg in -5 ' -5' -0 '-178'; do
    rc=0; out="$(_kbc_build_payload '' "$neg" '' '' '' '' 2>/dev/null)" || rc=$?
    eq "ruling: --pr '$neg' is NEGATIVE -> rc 2" "2" "$rc"
    eq "ruling: --pr '$neg' -> no payload"       ""  "$out"
    rc=0; out="$(_kbc_build_payload '' '' '' '' "$neg" '' 2>/dev/null)" || rc=$?
    eq "ruling: --issue '$neg' is NEGATIVE -> rc 2" "2" "$rc"
done
err="$(_kbc_build_payload '' -5 '' '' '' '' 2>&1 >/dev/null || true)"
eq "the sign refusal names the flag and the value" "true" "$(has "kbcard: --pr '-5'" "$err")"
eq "…and says NEGATIVE, not \"not one integer\""   "true" "$(has "is NEGATIVE" "$err")"
# ZERO, in every spelling that names it — bare, padded, and decorated. `#0` and `PR-000` are the
# legs a bare `-eq 0` arithmetic test would miss: they ride as JSON strings, never as numbers.
for z in 0 00 '#0' 'PR-000' 'issue-0'; do
    rc=0; out="$(_kbc_build_payload '' "$z" '' '' '' '' 2>/dev/null)" || rc=$?
    eq "ruling: --pr '$z' names ZERO -> rc 2" "2" "$rc"
    eq "ruling: --pr '$z' -> no payload"      ""  "$out"
    rc=0; out="$(_kbc_build_payload '' '' '' '' "$z" '' 2>/dev/null)" || rc=$?
    eq "ruling: --issue '$z' names ZERO -> rc 2" "2" "$rc"
done
err="$(_kbc_build_payload '' 'PR-000' '' '' '' '' 2>&1 >/dev/null || true)"
eq "the zero refusal names the flag and the value" "true" "$(has "kbcard: --pr 'PR-000'" "$err")"
eq "…and points at --pr-url for the placeholder"   "true" "$(has "--pr-url" "$err")"
# ⭐ THE SCOPE LEG. The narrowing is the SIGN and ZERO — nothing else moved, and #304's
# deliberate non-decisions stay non-decided: a decorated value is still accepted (no bare-integer
# requirement), and `--pr-url` / `--issue-url` still take any string, including the `.../pull/0`
# placeholder the zero rule above would otherwise read as a refusal.
eq "scope: --pr-url is untouched, placeholder and all" \
   '{"pr_url":"https://github.com/o/r/pull/0"}' \
   "$(_kbc_build_payload '' '' 'https://github.com/o/r/pull/0' '' '' '' | jq -Sc .)"
eq "scope: --issue-url is untouched too" \
   '{"issue_url":"https://github.com/o/r/issues/0"}' \
   "$(_kbc_build_payload '' '' '' '' '' 'https://github.com/o/r/issues/0' | jq -Sc .)"
# ⭐ THE SIBLING AXIS, ASSERTED RATHER THAN ARGUED. The other two flags that carry an integer
# correlation key were audited for this same hole and have none — their predicates are ANCHORED
# canonical-decimal (`kb_is_uint`) and anchored DL (`kb_dl_num`), so neither ever admitted a
# sign, and `kb_dl_num` already refused 0. These legs pin that, so a future widening of either
# predicate to a decoration-tolerant one cannot re-open the hole unnoticed.
rc=0; _kbc_require_ext_id -5 >/dev/null 2>&1 || rc=$?
eq "sibling: --external-id -5 was ALREADY refused" "2" "$rc"
rc=0; kb_dl_canon -5 >/dev/null 2>&1 || rc=$?
eq "sibling: --dl -5 was ALREADY refused"          "2" "$rc"
rc=0; kb_dl_canon 0 >/dev/null 2>&1 || rc=$?
eq "sibling: --dl 0 was ALREADY refused"           "2" "$rc"

echo "-- both verbs refuse it, and the refusal costs NO request --"
_REF_LOG="$(mktemp)"
trap 'rm -f "$_REF_LOG"' EXIT
# GET answers the card read (writing one half of a pr / issue number–URL pair reads the card's other
# half before writing — card#9837, card#9846) with a card whose pr_url names PR 178, so a valid
# --pr 178 alone is neither a divergence nor a bare pr_number (DL-429); every other method echoes
# its request body. The log is what turns "no request" into a measurement.
kb_api() {
    printf '%s\n' "$1" >> "$_REF_LOG"
    case "$1" in
        GET) printf '{"data":{"id":99,"payload":{"pr_url":"https://github.com/acme/widget/pull/178"}}}' ;;
        *) printf '%s' "$3" ;;
    esac
}
_kbc_write_echo() { printf '%s' "$3"; }   # $3 is the response (see its new signature)
export KB_BOARD_ID=12 KB_STAGE_BACKLOG=48 KB_TYPE_TASK=21
unset KB_TYPING_MODE 2>/dev/null || true
rreqs() { tr '\n' ' ' < "$_REF_LOG" | sed 's/ $//'; }

: > "$_REF_LOG"
rc=0; cmd_patch --task 99 --pr 1.5 >/dev/null 2>&1 || rc=$?
eq "patch --pr 1.5 -> rc 2"       "2" "$rc"
eq "patch --pr 1.5 -> NO request" ""  "$(rreqs)"
: > "$_REF_LOG"
rc=0; cmd_create_card --type task --name x --issue 2026-08-23 >/dev/null 2>&1 || rc=$?
eq "create-card --issue 2026-08-23 -> rc 2"        "2" "$rc"
eq "create-card --issue 2026-08-23 -> NO card POSTed" "" "$(rreqs)"
# Positive controls for those two empty results: the same probes DO reach the wire on a valid
# value, so the empties measure the refusal and not a stub that never writes.
: > "$_REF_LOG"; cmd_patch --task 99 --pr 178 >/dev/null 2>&1
eq "control: a valid --pr reaches the PATCH (after the pair read)" "GET PATCH" "$(rreqs)"
: > "$_REF_LOG"; cmd_create_card --type task --name x --issue 300 >/dev/null 2>&1
eq "control: a valid --issue reaches the POST"    "POST"  "$(rreqs)"

# ⭐ THE ORDERING LEG: --assign makes patch read the card before the PATCH, so the refusal must
# land before that read, i.e. the assembler must sit with the no-network preflight.
: > "$_REF_LOG"
rc=0; cmd_patch --task 99 --assign 7 --pr 1.5 >/dev/null 2>&1 || rc=$?
eq "patch --task 99 --assign 7 --pr 1.5 -> rc 2"            "2" "$rc"
eq "…and NOT EVEN the --assign read was issued"             ""  "$(rreqs)"
: > "$_REF_LOG"; cmd_patch --task 99 --assign 7 --pr 178 >/dev/null 2>&1
eq "control: the same call DOES read twice, then PATCH, on a valid --pr" "GET GET PATCH" "$(rreqs)"
# The SIGN and ZERO arms ride the same assembler at the same point, and "rc 2 before any
# request" is measured for them too rather than inherited by argument: they are new arms of an
# existing guard, and a guard's ORDER is the property a later edit is most likely to move.
: > "$_REF_LOG"
rc=0; cmd_patch --task 99 --assign 7 --pr -5 >/dev/null 2>&1 || rc=$?
eq "patch --task 99 --assign 7 --pr -5 -> rc 2"             "2" "$rc"
eq "…and the sign refusal issued no read either"            ""  "$(rreqs)"
: > "$_REF_LOG"
rc=0; cmd_create_card --type task --name x --issue 0 >/dev/null 2>&1 || rc=$?
eq "create-card --issue 0 -> rc 2"                          "2" "$rc"
eq "create-card --issue 0 -> NO card POSTed"                ""  "$(rreqs)"
# --dl rides the same assembler and inherits the same ordering.
: > "$_REF_LOG"
rc=0; cmd_patch --task 99 --assign 7 --dl not-a-dl >/dev/null 2>&1 || rc=$?
eq "patch --task 99 --assign 7 --dl not-a-dl -> rc 2" "2" "$rc"
eq "…and issues no request either"                   ""  "$(rreqs)"

unset -f kb_api rreqs
unset KB_BOARD_ID KB_STAGE_BACKLOG KB_TYPE_TASK
rm -f "$_REF_LOG"; unset _REF_LOG; trap - EXIT

# ---------------------------------------------------------------------------
echo "== value-taking flags reject an EMPTY value (card#5146) =="
# An option that consumes "$2" and is then dispatched with `[[ -n "$var" ]]` reads an
# explicitly-empty value as an ABSENT flag. `kbcard patch --dl "$DL"` with DL unset
# therefore stamped NOTHING and still exited 0 — a card silently left without the
# correlation ref it was told to carry, which never promotes at release. The guard makes
# the flag's PRESENCE the dispatch signal. RED-when-reverted: drop kb_require_value from
# the --dl arm and the first two assertions flip (rc 0, body `{}`).
# Echo the request body back and pass the write echo through (the block above restored the
# REAL _kbc_write_echo, which expects a server {data:…} envelope this stub does not send).
kb_api() { printf '%s' "$3"; }   # $3 is the request body
_kbc_write_echo() { printf '%s' "$3"; }   # $3 is the response (see its new signature)

rc=0; err="$(cmd_patch --task 99 --dl "" 2>&1 >/dev/null)" || rc=$?
eq "patch --dl \"\" → rc 2"                        "2"    "$rc"
eq "patch --dl \"\" names the flag"                "true" "$(case "$err" in *'--dl requires a non-empty value'*) echo true ;; *) echo false ;; esac)"
# The negative control that makes the above attributable: a REAL value still stamps.
eq "patch --dl DL-7 still stamps (control)"        "DL-0007" \
   "$(cmd_patch --task 99 --dl DL-7 2>/dev/null | jq -r '.payload.dl_number')"

# The whole class, not the one reported instance — and "the whole class" is now DERIVED from
# the bin rather than typed here (card#6645). A hand list cannot red when kbcard grows a flag,
# so this block's totality claim narrowed silently with every release; `expect_value_flags`
# compares the guard call sites in `bin/kbcard` against the two lists below and reds in both
# directions. The split is the claim, stated honestly: DRIVEN_HERE is what this block actually
# exercises with an empty value, GUARDED_NOT_DRIVEN is the rest of the guarded population —
# they share ONE owner (`kb_require_value`), so driving every flag in DRIVEN_HERE and
# GUARDED_NOT_DRIVEN through their several verbs would re-assert one primitive once per flag.
# What the gate buys is that a flag joining neither list cannot go unnoticed — it is the review
# moment a hand list never got.
DRIVEN_HERE=(--dl --pr --pr-url --issue --issue-url --version --column --swimlane --description
             --name --tags --add-tags --remove-tags --type --external-id --origin --task --assign
             --block-reason --clear --partial --component --risk)
GUARDED_NOT_DRIVEN=(--board            # the global pre-verb flag; driven empty as a PROCESS in
                                       # kb-positional-guard-selftest.sh, the only file with a
                                       # resolvable kbcard config
                    --content          # driven empty in kbcard-comment-selftest.sh
                    --link-id --on     # driven empty in kbcard-board-selftest.sh
                    --ids --placement --before-task --after-task --up --down --within-tag
                                       # driven empty in kbcard-column-selftest.sh (--task is
                                       # DRIVEN_HERE via patch, and again there)
                    --to-board --card-type
                                       # driven empty in kbcard-board-selftest.sh
                    --options          # driven empty in kbcard-field-selftest.sh
                    --content-file --description-file --name-file --block-reason-file
                    --field --from --to --relation --key --label
                    --not-duplicate-of)  # driven empty in kbcard-twin-selftest.sh
expect_value_flags "$BIN" "${DRIVEN_HERE[@]}" "${GUARDED_NOT_DRIVEN[@]}"
for f in --dl --pr --pr-url --issue --issue-url --version --column --swimlane --description \
         --name --tags --add-tags --remove-tags --type --external-id --origin --assign --block-reason --clear --partial \
         --component --risk; do
    rc=0; err="$(cmd_patch --task 99 "$f" "" 2>&1 >/dev/null)" || rc=$?
    eq "patch $f \"\" → rc 2"                      "2"    "$rc"
    eq "patch $f \"\" names the flag"              "true" "$(case "$err" in *"$f requires a non-empty value"*) echo true ;; *) echo false ;; esac)"
done

# A trailing flag with no argument at all names the flag rather than leaking `set -u`.
rc=0; err="$(cmd_patch --task 99 --dl 2>&1 >/dev/null)" || rc=$?
eq "patch trailing --dl → rc 2"                    "2"    "$rc"
eq "patch trailing --dl does not leak set -u"      "false" "$(case "$err" in *'unbound variable'*) echo true ;; *) echo false ;; esac)"

# --task itself is a REQUIRED flag and was already guarded by its own -z check; assert the
# empty case still fails loud so the new guard didn't displace it into a different verdict.
rc=0; cmd_patch --task "" --dl DL-7 >/dev/null 2>&1 || rc=$?
eq "patch --task \"\" → rc 2"                      "2"    "$rc"

unset KB_BOARD_ID KB_STAGE_BACKLOG KB_TYPE_TASK KB_CF_VERSION_TARGET

_summary "kbcard-selftest"
