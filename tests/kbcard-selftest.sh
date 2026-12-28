#!/usr/bin/env bash
# kbcard-selftest.sh — deterministic, network-free unit checks for kbcard's pure
# mapping logic: stage_name (the KB_STAGE_* reverse lookup), _kbc_user_name (the
# KB_USER_* one) and _kbc_annotate_card (show's stage/column/assignee population). The rule under test is omit-don't-null (card
# #4387): a `"stage": null` emitted for a card that IS in a stage reads as "no
# stage" and caused a false "auto-move is broken" escalation. Sources the bin
# (main-guarded) and asserts on its pure functions. Matches the toolkit's
# selftest-CI convention (no bats/shunit2; a runnable script CI invokes).
#
# The fields `patch` writes are in kbcard-patch-selftest.sh, the stage moves in kbcard-move-selftest.sh,
# and the PR and issue number/URL pairs in kbcard-ref-pair-selftest.sh.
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
# cmd_create_card below; they test other flags. The bars' own legs run as a process near the end,
# where kb_board_keys_unset clears these exports before each board env is sourced.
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
# GET answers the external-id search with a resolvable row and the card read (writing one half of a
# pr / issue number–URL pair reads the card's other half before writing — card#9837, card#9846)
# with a card whose pr_url names PR 178, so a valid --pr 178 alone is neither a divergence nor a
# bare pr_number (DL-429); every other method echoes its request body. The log is what turns
# "no request" into a measurement.
kb_api() {
    printf '%s\n' "$1" >> "$_REF_LOG"
    case "$1 $2" in
        "GET /tasks/search.json"*) printf '{"data":[{"id":99}]}' ;;
        GET*) printf '{"data":{"id":99,"payload":{"pr_url":"https://github.com/acme/widget/pull/178"}}}' ;;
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

# ⭐ THE ORDERING LEG. `--task 99` short-circuits resolve_task, so the two "NO request" legs
# above would hold even if the payload were assembled AFTER the ref lookup. An EXTERNAL task
# ref is what distinguishes them: the refusal must land before the external-id search, i.e.
# the assembler must sit with the no-network preflight, not below resolve_task.
: > "$_REF_LOG"
rc=0; cmd_patch --task EXT-9 --pr 1.5 >/dev/null 2>&1 || rc=$?
eq "patch --task EXT-9 --pr 1.5 -> rc 2"                    "2" "$rc"
eq "…and NOT EVEN the external-id lookup was issued"        ""  "$(rreqs)"
: > "$_REF_LOG"; cmd_patch --task EXT-9 --pr 178 >/dev/null 2>&1
eq "control: the same ref DOES search, read, then PATCH, on a valid --pr" "GET GET PATCH" "$(rreqs)"
# The SIGN and ZERO arms ride the same assembler at the same point, and "rc 2 before any
# request" is measured for them too rather than inherited by argument: they are new arms of an
# existing guard, and a guard's ORDER is the property a later edit is most likely to move.
: > "$_REF_LOG"
rc=0; cmd_patch --task EXT-9 --pr -5 >/dev/null 2>&1 || rc=$?
eq "patch --task EXT-9 --pr -5 -> rc 2"                     "2" "$rc"
eq "…and the sign refusal issued no lookup either"          ""  "$(rreqs)"
: > "$_REF_LOG"
rc=0; cmd_create_card --type task --name x --issue 0 >/dev/null 2>&1 || rc=$?
eq "create-card --issue 0 -> rc 2"                          "2" "$rc"
eq "create-card --issue 0 -> NO card POSTed"                ""  "$(rreqs)"
# --dl rides the same assembler and inherits the same ordering — it was refused only AFTER the
# lookup before this moved.
: > "$_REF_LOG"
rc=0; cmd_patch --task EXT-9 --dl not-a-dl >/dev/null 2>&1 || rc=$?
eq "patch --task EXT-9 --dl not-a-dl -> rc 2"        "2" "$rc"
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
                    --content          # driven with an empty value at the comment verb, below
                    --link-id --on     # driven empty at the unlink verb, below
                    --ids --placement --before-task --after-task --up --down --within-tag
                                       # driven empty at the reorder verb, below (--task is
                                       # DRIVEN_HERE via patch, and again at reorder)
                    --to-board --card-type
                                       # driven empty at the move-board verb, below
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

# ---------------------------------------------------------------------------
echo "== comment / comments — the card audit-trail verbs (card#6051) =="
# THE GAP: posting a card comment — the routine audit trail — had no verb, so every caller
# hand-rolled the API call. The API semantics below were MEASURED against the sandbox instance
# (board 1162) before any of this was written, and each measurement is what one assertion here
# pins: the body is FLAT `{"content": …}` (the wrapped `{"comment":{…}}` form is 422), the POST
# 201s echoing the created row, the write is verified from that echoed id and never from a card
# timestamp (whether a comment moves `updated_at` is the kanban API contract's to state, DL-269),
# and there is NO comment read route at all —
# GET on the comments path is 405, POST-only, which is why `comments` projects the array the
# task detail GET already carries.
#
# WHY THIS BLOCK DRIVES THE BIN AS A PROCESS while everything above stubs `kb_api` as a shell
# function: the property under test is that success is decided on the HTTP STATUS CLASS and
# never on the response body's shape, and a stubbed `kb_api` IS the code that decides that — a
# test that replaces it cannot observe the thing it claims to check. The seam therefore sits
# BELOW the lib (a `curl` stand-in on PATH, tests/_kb-api-stub.sh), so kb_load_config, kb_api,
# the arg parse, main's dispatch and the process exit status all run for real.
#
# EVERY grep in this block is spelled `/usr/bin/grep`, for one reason that applies to all of
# them: the ambient `grep` on some hosts is a shim (an alias, a function, a wrapper on PATH) and
# a shim that colourizes, or that answers a `-c` differently, turns an assertion about kbcard's
# output into an assertion about the host's grep. The absolute path is the same grep everywhere.

# _kbc_comments_render is pure, so it is asserted on synthetic comments first — the shapes a
# faked board can produce cheaply, before the process-level checks.
eq "render: one comment is a header line + its indented content" \
   "$(printf 'comment 13 · user 2238 · 2026-08-12T23:40:36+00:00\n  hello')" \
   "$(printf '%s' '[{"id":13,"user_id":2238,"content":"hello","created_at":"2026-08-12T23:40:36+00:00"}]' | _kbc_comments_render)"
# EVERY line of a multi-line comment is indented: an unindented second line reads as the start
# of the next comment, which is the whole reason the content is not printed verbatim.
eq "render: every line of a multi-line comment is indented" \
   "$(printf 'comment 14 · user 7 · 2026-08-12T23:41:12+00:00\n  line1\n  line2')" \
   "$(printf '%s' '[{"id":14,"user_id":7,"content":"line1\nline2","created_at":"2026-08-12T23:41:12+00:00"}]' | _kbc_comments_render)"
eq "render: two comments are two blocks" "2" \
   "$(printf '%s' '[{"id":1,"user_id":7,"content":"a","created_at":"t"},{"id":2,"user_id":7,"content":"b","created_at":"t"}]' \
      | _kbc_comments_render | /usr/bin/grep -c '^comment ')"
# The author is a bare user id because that is the ONLY author field a comment row carries
# (measured) — a name would be a fabrication. A missing header field degrades to `?`, not to
# "null" — id, user_id and created_at alike.
eq "render: a row with no header fields says ? rather than null" "comment ? · user ? · ?" \
   "$(printf '%s' '[{"content":"","created_at":null}]' | _kbc_comments_render)"
# The TAB is exempt alongside the newline. It IS a C0 control, but it cannot move the cursor
# backward — it only advances to the next tab stop — so replacing it buys nothing against the
# thing this filter exists for (an ESC sequence erasing the attribution line above) while
# damaging every pasted diff, log line or indented block a comment carries.
eq "render: a TAB survives — it cannot move the cursor backward" \
   "$(printf 'comment 4 · user 7 · t\n  col1\tcol2')" \
   "$(printf '%s' '[{"id":4,"user_id":7,"content":"col1\tcol2","created_at":"t"}]' | _kbc_comments_render)"
# THE HEADER FIELDS ARE THE SAME UNTRUSTED BODY. id / user_id / created_at are interpolated into
# the very line the content filter exists to protect, so a control character there reaches the
# terminal by the shorter route — sanitizing the content and not the header would leave the hole
# open one line up. Their filter is STRICTER than the content's, and the newline case below is
# why: content can never forge a header (every content line is indented), while an unindented
# newline in a header field mints a whole extra `comment N · user M · t` block — a forged
# attribution, which is exactly what this filter exists to prevent. So no C0 control is exempt
# there, tab and newline included. Both fixtures build the control from its CODEPOINT — no raw
# control byte is typed into this file.
eq "render: an ESC in a header FIELD is neutralized, not just in the content" \
   "$(printf 'comment 5 · user 7 · t?[2K?[1Aimpostor\n  body')" \
   "$(jq -nc --arg e "$(printf '\033')" \
        '[{id:5,user_id:7,content:"body",created_at:("t" + $e + "[2K" + $e + "[1Aimpostor")}]' \
      | _kbc_comments_render)"
eq "render: a NEWLINE in a header field cannot forge a second block" \
   "$(printf 'comment 6 · user 7 · t?comment 99 · user 1 · t\n  body')" \
   "$(jq -nc '[{id:6,user_id:7,content:"body",created_at:"t\ncomment 99 · user 1 · t"}]' \
      | _kbc_comments_render)"
# …and the count assertion that says the forgery did not happen, independently of the exact
# rendering above: one comment in, ONE header line out.
eq "render: …so that fixture still renders exactly one block" "1" \
   "$(jq -nc '[{id:6,user_id:7,content:"body",created_at:"t\ncomment 99 · user 1 · t"}]' \
      | _kbc_comments_render | /usr/bin/grep -c '^comment ')"
# A TAB is exempt in the CONTENT and not in the header: the header carries an id, a user id and a
# timestamp, none of which has a legitimate tab, so the reason for the content exemption (it
# damages pasted diffs and indented blocks) simply does not apply there.
eq "render: a TAB in a header field is replaced, unlike one in the content" \
   "$(printf 'comment 7 · user 7 · a?b\n  col1\tcol2')" \
   "$(jq -nc '[{id:7,user_id:7,content:"col1\tcol2",created_at:"a\tb"}]' | _kbc_comments_render)"

# --- process-level: the real kb_api, over a faked kanban --------------------
_fresh_home
kb_stub_board_config dev 42
kb_stub_install

# The route table. Every knob is per-scenario so exactly one leg can be failed at a time.
# KB_STUB_POST_HTTP / KB_STUB_POST_BODY  — the comment POST's answer.
# KB_STUB_GET_HTTP  / KB_STUB_GET_COMMENTS — the task detail GET's answer.
# KB_STUB_GET_BODY — the detail GET's body VERBATIM, bypassing the envelope KB_STUB_GET_COMMENTS
#   fills in. Without it the GET arm can only emit well-formed JSON, so the one 2xx body that
#   breaks a reader — a proxy's HTML, a truncated read — would be unreachable on the READ side
#   while the write side already has a leg for it (KB_STUB_POST_BODY is free-form).
# NOT_FOUND_BODY is the REAL 404 body the un-suffixed comments path returns (captured from the
# sandbox, trace elided): well-formed JSON that any "did the body parse?" success test reads as
# a success, and carrying no `.data` — so a body-shape reader degrades to a SILENT empty
# success rather than to a crash. It is the fixture for the discrimination assertions below.
NOT_FOUND_BODY='{"message":"The route api/v3/tasks/505/comments could not be found.","exception":"Symfony\\Component\\HttpKernel\\Exception\\NotFoundHttpException","file":"/app/vendor/laravel/framework/src/Illuminate/Routing/AbstractRouteCollection.php","line":44,"trace":[{"function":"handleMatchedRoute"}]}'
# The 201 body the real API echoes for a created comment, verbatim in shape (measured).
KB_STUB_CREATED='{"data":{"id":13,"task_id":505,"user_id":2238,"content":"x","deleted_at":null,"created_at":"2026-08-12T23:40:36+00:00","updated_at":"2026-08-12T23:40:36+00:00"}}'
# The DEFAULT card's comments array — it CARRIES the comment the POST arm echoes (id 13),
# because `comment`'s write read-back reads this same card. Held in a variable rather than
# inline in the `${…:-…}` default: the first unescaped `}` closes a parameter expansion, so a
# JSON default written there is silently truncated mid-object (measured — it produced a body
# missing one brace, and every leg in the section read it as an unreadable 2xx).
KB_STUB_CARD_COMMENTS='[{"id":13,"task_id":505,"user_id":2238,"content":"x","deleted_at":null,"created_at":"t","updated_at":"t"}]'
export NOT_FOUND_BODY KB_STUB_CREATED KB_STUB_CARD_COMMENTS
kb_stub_route() {
    local method="$1" url="$2"
    case "$method $url" in
        "POST "*/tasks/*/comments.json)
            printf '%s\n%s' "${KB_STUB_POST_HTTP:-201}" \
                "${KB_STUB_POST_BODY:-$KB_STUB_CREATED}" ;;
        "GET "*/tasks/search.json*)
            printf '200\n{"data":[{"id":505,"name":"probe"}]}' ;;
        # The trailing `*` is load-bearing: `comment`'s write read-back asks for
        # /tasks/505.json?trashed=1, and an arm without it leaves that request UNROUTED (599),
        # which every leg below would then see as an unverified write rather than as itself.
        "GET "*/tasks/*.json*)
            if [[ -n "${KB_STUB_GET_BODY_FILE:-}" ]]; then
                printf '%s\n' "${KB_STUB_GET_HTTP:-200}"; cat "$KB_STUB_GET_BODY_FILE"
            elif [[ -n "${KB_STUB_GET_BODY:-}" ]]; then
                printf '%s\n%s' "${KB_STUB_GET_HTTP:-200}" "$KB_STUB_GET_BODY"
            else
                # The DEFAULT card carries the comment the POST arm echoes (id 13), because the
                # default is what every happy-path leg reads back through. A leg that wants an
                # empty or a different array names it, as the read-side legs below do.
                printf '%s\n{"data":{"id":505,"name":"probe","comments":%s}}' \
                    "${KB_STUB_GET_HTTP:-200}" "${KB_STUB_GET_COMMENTS:-$KB_STUB_CARD_COMMENTS}"
            fi ;;
    esac
}
export -f kb_stub_route

CPATH="/tasks/505/comments.json"

echo "-- comment: path, method, and the MEASURED flat body key --"
kbc comment --task 505 --content 'hello there'
eq "comment → rc 0"                              "0" "$rc"
eq "comment → exactly one POST to the .json comments path" "1" "$(kb_stub_count POST "$CPATH")"
eq "comment → and exactly one read-back of the card"       "1" "$(kb_stub_count GET '/tasks/505.json?trashed=1')"
eq "comment → and no other request at all"       "2" "$(kb_stub_total)"
# The body's key set is asserted as an EQUALITY, not a contains: the wrapped
# {"comment":{"content":…}} form the API refuses (422, measured) would still "contain" the
# text, and only a key-set equality can see that regression.
eq "comment → body is FLAT, exactly {content}"   '["content"]' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c 'keys')"
eq "comment → body carries the text verbatim"    '"hello there"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
# The write verification (this echoed id is the only confirmation the verb reads — never a card
# timestamp).
eq "comment → prints the CREATED comment id on stdout" "13" "$out"

echo "-- comment: --content-file reaches the body, multi-line included --"
printf 'file line 1\nfile line 2\n' > "$TMP/c.txt"
kbc comment --task 505 --content-file "$TMP/c.txt"
eq "--content-file → rc 0"                       "0" "$rc"
# INTERIOR newlines ride verbatim; the file's TRAILING newline does not — the text is carried out
# of its resolver through a command substitution, which strips every trailing newline. That is
# the documented behaviour (the bin's usage block / README say so), not an accident, so it is
# pinned here rather than left as an unremarked property of the expected string.
eq "--content-file → the file's text is the body, trailing newline TRIMMED" \
   '"file line 1\nfile line 2"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
printf 'file line 1\nfile line 2\n\n\n' > "$TMP/trail.txt"
kbc comment --task 505 --content-file "$TMP/trail.txt"
eq "--content-file → ALL trailing newlines are trimmed, not just one" \
   '"file line 1\nfile line 2"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"

echo "-- comment: a CRLF file does not put \\r on the wire --"
# Windows/Git-Bash is a documented install target (docs/INSTALL.md), so a --content-file written
# there arrives CRLF-terminated. An unnormalized \r is sent verbatim and then renders as `?` on
# EVERY line of the comment (the reader sanitizes C0 controls) — including a stray trailing one,
# because the command substitution above strips the \n and leaves the \r behind it. CR-before-LF
# is therefore normalized at the WRITE site, which owns both sources.
printf 'crlf line 1\r\ncrlf line 2\r\n' > "$TMP/crlf.txt"
kbc comment --task 505 --content-file "$TMP/crlf.txt"
eq "CRLF --content-file → rc 0"                  "0" "$rc"
eq "CRLF → the wire body has LF line breaks and no \\r at all" \
   '"crlf line 1\ncrlf line 2"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
# The same normalization from the OTHER source, because one helper owns both.
kbc comment --task 505 --content "$(printf 'inline 1\r\ninline 2')"
eq "CRLF --content → the same LF body"           '"inline 1\ninline 2"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
# A LONE \r is deliberately NOT normalized — it is not a line ending here, it is a cursor-return
# control character, and the reader's sanitizer is what owns it. Asserting it survives the write
# is what keeps the normalization narrow (a blanket \r→\n would silently rewrite content).
kbc comment --task 505 --content "$(printf 'lone\rcarriage')"
eq "a LONE \\r is left for the renderer's sanitizer, not rewritten here" \
   '"lone\rcarriage"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"

echo "-- comment: ID-OR-EXT resolves exactly as move/patch does --"
kbc comment --task EXT-9 --content x
eq "external-id ref → search first, then the POST" "1" "$(kb_stub_count_any '/tasks/search.json')"
eq "external-id ref → POSTs to the RESOLVED task id" "1" "$(kb_stub_count POST "$CPATH")"

echo "-- comment: the refusals, each with NO request at all --"
kbc comment --task 505 --content x --content-file "$TMP/c.txt"
eq "--content + --content-file → rc 2"           "2" "$rc"
eq "…names both flags"                           "true" "$(has 'mutually exclusive' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
kbc comment --task 505
eq "neither --content nor --content-file → rc 2" "2" "$rc"
# `--content` is a SUBSTRING of `--content-file`, so a plain contains-test for it is satisfied by
# a diagnostic that names only the file flag — i.e. the half that says "you may pass text inline"
# could be dropped with this leg still green (watched, by rewording the refusal to name only
# --content-file). The match is therefore delimited: `--content` must appear NOT followed by a
# flag-name character, which `--content-file` cannot satisfy.
eq "…names both flags — and --content on its OWN, not just inside --content-file" "true" \
   "$(/usr/bin/grep -Eq -- '(^|[^[:alnum:]_-])--content([^[:alnum:]_-]|$)' <<<"$err" \
      && /usr/bin/grep -qF -- '--content-file' <<<"$err" && echo true || echo false)"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
kbc comment --task 505 --content ""
eq "--content \"\" → rc 2 (the empty-value class)" "2" "$rc"
eq "…names the flag"                             "true" "$(has '--content requires a non-empty value' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
# THE ORDERING LEG, and the reason this one arm uses an EXTERNAL ref: `--task 505` is numeric,
# and resolve_task's numeric branch issues no request at all, so a "0 requests" assertion under
# a numeric ref holds no matter WHICH of the two resolutions runs first — it cannot see content
# resolution being moved after task resolution. An external ref makes task resolution cost a
# search, so 0 total requests here is the assertion that the offline refusal really did happen
# BEFORE any resolution (RED when the `text=` line is moved below the `task=` line: 1 request).
kbc comment --task EXT-9 --content-file "$TMP/nope.txt"
eq "--content-file missing → rc 2"               "2" "$rc"
eq "…names the path"                             "true" "$(has "$TMP/nope.txt" "$err")"
# The readability guard is asserted by its OWN wording, not merely by the rc: without it the
# `cat` failure arm below still refuses at rc 2 naming the same path (while leaking cat's raw
# stderr), so an rc-only assertion cannot tell the two apart and the guard could be deleted
# with the suite green. The two arms are both reachable — a directory is `-r` yet uncattable.
eq "…via the readability guard, not the cat fallback" "true" "$(has 'is not readable' "$err")"
eq "…and issues no request — NOT EVEN the external-ref lookup" "0" "$(kb_stub_total)"
: > "$TMP/empty.txt"
kbc comment --task 505 --content-file "$TMP/empty.txt"
eq "--content-file with no text → rc 2"          "2" "$rc"
eq "…says the file holds no comment text"        "true" "$(has 'holds no comment text' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
# BLANK, not merely empty: the server trims before it validates, so a whitespace-only body is a
# 422 there — i.e. a POST that was always going to be refused, arriving as rc 1 (the wire's
# verdict) instead of the rc 2 every other bad-invocation takes. The local check therefore has
# to test the TRIMMED value; testing the raw one puts this on the wire. Both sources, because
# both resolve through the one helper.
printf ' \t\n \n' > "$TMP/blank.txt"
kbc comment --task 505 --content-file "$TMP/blank.txt"
eq "--content-file of only whitespace → rc 2"    "2" "$rc"
eq "…says the file holds no comment text"        "true" "$(has 'holds no comment text' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
kbc comment --task 505 --content '   '
eq "--content of only whitespace → rc 2"         "2" "$rc"
eq "…says it holds no comment text"              "true" "$(has 'holds no comment text' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
kbc comment --task 505 --content $'\v\f'
eq "--content of only VT/FF → rc 2 (kb_is_blank's set)" "2" "$rc"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
# The other side of the trim: only the CHECK is trimmed. Content that merely BEGINS with
# whitespace is real content and must reach the wire with its indentation intact.
kbc comment --task 505 --content '  indented body'
eq "leading whitespace is content, not emptiness → rc 0" "0" "$rc"
eq "…and the body keeps it verbatim"             '"  indented body"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
kbc comment --content x
eq "comment without --task → rc 2"               "2" "$rc"
# The positive control that makes every "0 requests" above a MEASUREMENT rather than a harness
# that never writes: the same probe records a POST on the happy path.
kbc comment --task 505 --content x
eq "control: a valid comment DOES reach the POST" "1" "$(kb_stub_count POST "$CPATH")"

echo "-- comment: the echoed id is READ BACK in the card's own comments array --"
# The `comments` array the task detail carries is the only read surface a comment has (a GET on
# the comments path is 405) and it is complete rather than a first page — which is what lets an
# absence there be a real absence. A 201 echoing an id for a comment the card does not carry is
# the class this whole section is about, and it used to print that id at rc 0.
KB_STUB_GET_COMMENTS='[]' kbc comment --task 505 --content x
eq "posted id absent from the card's comments → rc 1" "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'HARD FAILURE' "$err")"
eq "…and never prints the id it could not confirm" "" "$out"
# A card that could not be re-read is UNVERIFIED, not a denial: the comment may well be there.
KB_STUB_GET_HTTP=403 kbc comment --task 505 --content x
eq "card unreadable after the POST → rc 3"       "3" "$rc"
eq "…named as an UNVERIFIED WRITE"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and prints no id"                           "" "$out"
KB_STUB_GET_BODY='<html>502</html>' kbc comment --task 505 --content x
eq "card re-read is a 2xx carrying no card → rc 3" "3" "$rc"
eq "…and leaks no raw jq parse error"            "false" "$(has 'parse error' "$err")"
# A card that has GROWN past MAX_ARG_STRLEN (131072 B for one argv string on Linux) is still a
# readable card. The witness used to hand the whole card to jq as one argument, so exec failed
# E2BIG and a comment that landed was reported as an UNVERIFIED WRITE — the answer a caller
# re-posts on. Read from a FILE: an exported variable that size would itself be an exec argument
# too large for the stub process to start.
jq -nc --argjson c "$KB_STUB_CARD_COMMENTS" '{data: {id: 505, name: "probe", comments: $c, description: ("x" * 140000)}}' \
    > "$TMP/big-card.json"
eq "fixture: the re-read card is over MAX_ARG_STRLEN (witness: the cap is actually crossed)" "true" \
   "$([[ "$(wc -c < "$TMP/big-card.json")" -gt 131072 ]] && echo true || echo false)"
KB_STUB_GET_BODY_FILE="$TMP/big-card.json" kbc comment --task 505 --content x
eq "a landed comment on a >131072 B card → rc 0, not UNVERIFIED" "0" "$rc"
eq "…prints the confirmed comment id"            "13" "$out"
eq "…and says nothing about an UNVERIFIED WRITE" "false" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and jq never fails on its argument list"    "false" "$(has 'Argument list too long' "$err")"
# The other direction through the same large card: the predicate still rules on what it read.
KB_STUB_GET_BODY_FILE="$TMP/big-card.json" KB_STUB_POST_BODY='{"data":{"id":99}}' \
    kbc comment --task 505 --content x
eq "a >131072 B card NOT carrying the posted id → rc 1 (a measurement, not rc 3)" "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'HARD FAILURE' "$err")"
# A 2xx body carrying TWO JSON texts is not one card. Selected on stdin, each text yields its own
# witness line, and `jq -e` over that stream rules on the LAST — so a second text carrying the
# posted id would confirm a comment the first says is absent. The witness must refuse it outright.
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[]}}{"data":{"id":505,"comments":[{"id":13}]}}' \
    kbc comment --task 505 --content x
eq "a re-read body carrying two JSON texts → rc 3 (not one card, so nothing was measured)" "3" "$rc"
eq "…named as an UNVERIFIED WRITE"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and prints no id"                           "" "$out"

echo "-- comment: an HTTP failure carries the status AND the error body --"
KB_STUB_POST_HTTP=422 \
KB_STUB_POST_BODY='{"message":"The content field is required.","errors":{"content":["The content field is required."]}}' \
    kbc comment --task 505 --content x
eq "422 → rc 1"                                  "1" "$rc"
eq "422 → the status is named"                   "true" "$(has "HTTP 422 on POST $CPATH" "$err")"
eq "422 → the server's error body is echoed"     "true" "$(has 'The content field is required.' "$err")"
eq "422 → nothing on stdout (no id was created)" "" "$out"

echo "-- comment: success is decided on STATUS, never on a parseable body --"
# The 404 the un-suffixed path returns is well-formed JSON with no `.data` — a body-shape
# reader answers "parsed fine, no id" and exits 0. RED-when-reverted: swap the status check
# for a body test and both assertions below flip (rc 0, and stdout empty-but-successful).
KB_STUB_POST_HTTP=404 KB_STUB_POST_BODY="$NOT_FOUND_BODY" kbc comment --task 505 --content x
eq "404 with parseable JSON → rc 1 (status, not shape)" "1" "$rc"
eq "404 → the status is named"                   "true" "$(has 'HTTP 404' "$err")"
eq "404 → nothing on stdout"                     "" "$out"
# The other half of the same class, one layer in: a 2xx that carries no comment id leaves the
# write UNVERIFIED (the echoed id is the only confirmation the verb reads), so it must fail
# loudly rather than print a plausible-looking `null`.
KB_STUB_POST_HTTP=201 KB_STUB_POST_BODY='{"data":{}}' kbc comment --task 505 --content x
eq "2xx with no comment id → rc 3 (UNVERIFIED WRITE)" "3" "$rc"
eq "…says the write is UNVERIFIED"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and never prints a bare null as an id"      "" "$out"
eq "…and does NOT go on to read a card back for an id it never got" "0" \
   "$(kb_stub_count GET '/tasks/505.json?trashed=1')"
# Same state, one step earlier: a 2xx whose body is not JSON AT ALL (a proxy's HTML error page,
# a truncated read). kb_api has already said success on the status class, so this is still "the
# write is unconfirmed" — but the id extraction is where it lands, and an unguarded `jq` there
# dies on the parse under `set -e`, exiting the SCRIPT's rc 5 with jq's raw parse error as the
# only diagnostic. The refusal must be this verb's own, at its own documented rc.
KB_STUB_POST_HTTP=200 KB_STUB_POST_BODY='<html><body>502 Bad Gateway</body></html>' \
    kbc comment --task 505 --content x
eq "2xx with a NON-JSON body → rc 3, not jq's rc 5" "3" "$rc"
eq "…says the write is UNVERIFIED"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and leaks no raw jq parse error"            "false" "$(has 'parse error' "$err")"
eq "…and never prints anything as an id"         "" "$out"

echo "-- comments: the read side projects the task detail's own array --"
KB_STUB_GET_COMMENTS='[{"id":13,"task_id":505,"user_id":2238,"content":"first","deleted_at":null,"created_at":"2026-08-12T23:40:36+00:00","updated_at":"2026-08-12T23:40:36+00:00"},{"id":14,"task_id":505,"user_id":2238,"content":"second\nline","deleted_at":null,"created_at":"2026-08-12T23:41:12+00:00","updated_at":"2026-08-12T23:41:12+00:00"}]' \
    kbc comments --task 505
eq "comments → rc 0"                             "0" "$rc"
eq "comments → one block per comment"            "2" "$(/usr/bin/grep -c '^comment ' <<<"$out")"
eq "comments → the exact rendered output"        \
   "$(printf 'comment 13 · user 2238 · 2026-08-12T23:40:36+00:00\n  first\ncomment 14 · user 2238 · 2026-08-12T23:41:12+00:00\n  second\n  line')" \
   "$out"
# No new route: the read is the task detail GET, and nothing is sent to the comments path
# (which is POST-only — a GET there is 405, measured).
eq "comments → reads the task detail, not a comments route" "1" "$(kb_stub_count_any '/tasks/505.json')"
eq "comments → never GETs the comments path"     "0" "$(kb_stub_count_any "$CPATH")"

echo "-- comments: untrusted content cannot drive the terminal --"
# Comment content is written by anyone who can comment on the card and is printed RAW to a
# terminal. An embedded ESC is a terminal COMMAND, not a character: `ESC[2K ESC[1A` erases the
# `comment <id> · user <n>` header line above it, so the content can delete its own
# attribution. Every C0 control but the newline and the tab is therefore replaced before
# printing (the tab cannot move the cursor backward, so it cannot reach that header line).
# The ESC is built from its CODEPOINT — no raw control byte is typed into this file.
ESC="$(printf '\033')"
CTRL_COMMENTS="$(jq -nc --arg e "$ESC" \
    '[{id:21,task_id:505,user_id:7,content:("before" + $e + "[2K" + $e + "[1Aimpostor"),deleted_at:null,created_at:"t","updated_at":"t"}]')"
KB_STUB_GET_COMMENTS="$CTRL_COMMENTS" kbc comments --task 505
eq "control chars → rc 0 (rendered, not refused)" "0" "$rc"
eq "control chars → each replaced, text preserved" \
   "$(printf 'comment 21 · user 7 · t\n  before?[2K?[1Aimpostor')" "$out"
# The byte-level assertion. Its positive control is the line below it: the SAME grep over the
# same fixture's raw content finds the byte, so a 0 here is an absence rather than a grep that
# never matches.
eq "control chars → the raw ESC byte is ABSENT from stdout" "0" \
   "$(printf '%s' "$out" | /usr/bin/grep -c -e "$ESC" || true)"
eq "control: that grep DOES find the ESC in the unsanitized fixture" "1" \
   "$(printf '%s' "$CTRL_COMMENTS" | jq -r '.[0].content' | /usr/bin/grep -c -e "$ESC" || true)"
# The SAME byte-level assertion for a control character arriving in a HEADER field, end to end:
# id, user_id and created_at come from the same untrusted response body and land on the very
# line the content filter protects, so an unsanitized header is the same defect by the shorter
# route. The fixture puts the ESC in created_at and a forging newline in the id.
HDR_COMMENTS="$(jq -nc --arg e "$ESC" \
    '[{id:("22" + $e + "[2K"),task_id:505,user_id:7,content:"body",deleted_at:null,created_at:"t\ncomment 99 · user 1 · t","updated_at":"t"}]')"
KB_STUB_GET_COMMENTS="$HDR_COMMENTS" kbc comments --task 505
eq "header control chars → rc 0 (rendered, not refused)" "0" "$rc"
eq "header control chars → the raw ESC byte is ABSENT from stdout" "0" \
   "$(printf '%s' "$out" | /usr/bin/grep -c -e "$ESC" || true)"
eq "control: that grep DOES find the ESC in the unsanitized header fixture" "1" \
   "$(printf '%s' "$HDR_COMMENTS" | jq -r '.[0].id' | /usr/bin/grep -c -e "$ESC" || true)"
# One comment in, ONE header line out: the newline in created_at must not mint a second block.
eq "header newline → still exactly one comment block" "1" \
   "$(printf '%s' "$out" | /usr/bin/grep -c '^comment ')"
unset ESC CTRL_COMMENTS HDR_COMMENTS

echo "-- comments: an empty array SAYS so, at rc 0 --"
KB_STUB_GET_COMMENTS='[]' kbc comments --task 505
eq "no comments → rc 0"                          "0" "$rc"
eq "no comments → an explicit line, not silence" "kbcard: card 505 has no comments" "$out"

echo "-- comments: a 404 must NOT read as 'no comments' --"
# The sharpest form of the body-shape trap: `.data.comments // []` over the 404's parseable
# body yields [] — i.e. a body-shape reader reports "this card has no comments" at rc 0 for a
# request that never reached a card. RED-when-reverted: tolerate kb_api's non-zero rc and the
# rc assertion AND the no-comments assertion below both flip.
KB_STUB_GET_HTTP=404 KB_STUB_GET_COMMENTS='[]' kbc comments --task 505
eq "404 on the detail read → rc 1"               "1" "$rc"
eq "404 → the status is named"                   "true" "$(has 'HTTP 404' "$err")"
eq "404 → does NOT claim the card has no comments" "false" "$(has 'no comments' "$out")"
kbc comments
eq "comments without --task → rc 2"              "2" "$rc"
kbc comments --task 505 --bogus
eq "comments unknown arg → rc 2"                 "2" "$rc"

echo "-- comments / show: a 2xx whose body is not JSON at all --"
# The same state the comment POST already has a leg for, on the READ side: kb_api has said
# success on the status class, and the projection then meets a body that does not parse (a
# proxy's HTML error page, a truncated read). An unguarded jq there dies under `set -e` at the
# SCRIPT's rc 5 with jq's raw parse error as the only diagnostic. Both readers must refuse in
# kbcard's own words, at kbcard's own rc — and `comments` must NOT degrade to "no comments",
# which is the same silent-empty trap the 404 leg above pins.
NONJSON_BODY='<html><body>502 Bad Gateway</body></html>'
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$NONJSON_BODY" kbc comments --task 505
eq "comments: 2xx NON-JSON body → rc 1, not jq's rc 5" "1" "$rc"
eq "…refuses in kbcard's own words, naming the verb" "true" "$(has 'kbcard: comments' "$err")"
eq "…and leaks no raw jq parse error"            "false" "$(has 'parse error' "$err")"
eq "…and never claims the card has no comments"  "false" "$(has 'no comments' "$out")"
eq "…and prints nothing on stdout"               "" "$out"
# THE WORDING IS PART OF THE CONTRACT, because this arm has more than one way in. The empty
# value it fires on also arrives from a body that parsed PERFECTLY WELL and simply is not a card
# (a 200 `[]`: `[] | .data` is a jq error, suppressed to empty), and from a jq that is missing or
# unrunnable. A diagnostic saying "its body could not be parsed" is specific AND WRONG in those
# arms — it names a fault of the server for something that may be a fault of this box. So both
# readers state only the observation that is true in every arm: nothing could be read OUT of the
# body. RED when the message reverts to the parse-specific wording.
eq "…states what is true in EVERY arm: nothing could be read out of the body" "true" \
   "$(has 'no comment list could be read out of its body' "$err")"
eq "…and does NOT claim the body could not be parsed" "false" "$(has 'could not be parsed' "$err")"
# The other way into the same arm, exercised for real: valid JSON that is not a card.
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY='[]' kbc comments --task 505
eq "comments: 2xx of VALID JSON that is not a card → rc 1" "1" "$rc"
eq "…same true-in-every-arm wording"             "true" \
   "$(has 'no comment list could be read out of its body' "$err")"
eq "…and does NOT claim the body could not be parsed" "false" "$(has 'could not be parsed' "$err")"
eq "…and never claims the card has no comments"  "false" "$(has 'no comments' "$out")"
# `show` reads the SAME detail body through the same projection and had the same hole. Its
# positive control is the line below: on a well-formed body it still prints the card at rc 0,
# so the refusal above is the non-JSON case and not `show` being broken outright.
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$NONJSON_BODY" kbc show --task 505
eq "show: 2xx NON-JSON body → rc 1, not jq's rc 5" "1" "$rc"
eq "…refuses in kbcard's own words, naming the verb" "true" "$(has 'kbcard: show' "$err")"
eq "…and leaks no raw jq parse error"            "false" "$(has 'parse error' "$err")"
eq "…and prints nothing on stdout"               "" "$out"
eq "…states what is true in EVERY arm: no card could be read out of the body" "true" \
   "$(has 'no card could be read out of its body' "$err")"
eq "…and does NOT claim the body could not be parsed" "false" "$(has 'could not be parsed' "$err")"
# `show`'s own parseable-but-not-a-card way in, and its EMPTY-body one — which was a SILENT rc 0
# (no output, no diagnostic) before this verb family landed, i.e. the second exit-code change a
# vendoring consumer has to know about, not just the jq-rc-5 one.
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY='[]' kbc show --task 505
eq "show: 2xx of VALID JSON that is not a card → rc 1" "1" "$rc"
eq "…same true-in-every-arm wording"             "true" \
   "$(has 'no card could be read out of its body' "$err")"
eq "…and prints nothing on stdout"               "" "$out"
# A single space, not the empty string: KB_STUB_GET_BODY is dispatched on `-n`, so an empty
# value selects the envelope branch instead — and a body of whitespace is the same input to
# every reader downstream (jq yields no value from it either way).
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY=' ' kbc show --task 505
eq "show: an EMPTY 2xx body → rc 1, never a silent success" "1" "$rc"
eq "…and says so rather than exiting 0 with no output" "true" \
   "$(has 'no card could be read out of its body' "$err")"
kbc show --task 505
eq "control: show on a well-formed body → rc 0"  "0" "$rc"
eq "control: …and returns the card"              "505" "$(jq -r '.id' <<<"$out")"

echo "-- comments / show: a 2xx that PARSES but carries no card object (card#10489) --"
# The parseable half of the same trap. An API or gateway error envelope answered at 2xx is valid
# JSON with no `.data`, so a reader that only asks "did it parse?" gets past it: `comments`
# defaulted the missing path to [] and said "card 505 has no comments" at rc 0, and `show`
# printed `null` at rc 0 — both an answer about a card this read never saw. Each shape below is
# one way in to that: no `.data`, a null one, one that is not an object, a `comments` that is not
# a list (jq's `//` substitutes its default for `false` as well as `null`, so a shape test on the
# far side of it never saw that value), and more than ONE JSON text, which is not one card —
# including the pairs where exactly one text IS a card (a non-card text before it, a card
# followed by non-JSON bytes). jq STREAMS, so a per-text filter answers for the card text and
# drops the other; only reading the body as a whole can refuse those.
for body in '{"message":"session expired"}' '{"data":null}' '{"data":"str"}' \
            '{"data":{"id":505,"comments":false}}' \
            '{"data":{"id":505,"comments":[]}}{"data":{"id":505,"comments":[]}}' \
            '{"message":"session expired"}{"data":{"id":505,"comments":[]}}' \
            '{"data":{"id":505,"comments":false}}{"data":{"id":505,"comments":[]}}' \
            '{"data":{"id":505,"comments":[]}}<html>502</html>'; do
    KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$body" kbc comments --task 505
    eq "comments on $body → rc 1"                 "1" "$rc"
    eq "…never claims the card has no comments"   "false" "$(has 'no comments' "$out")"
    eq "…prints nothing on stdout"                "" "$out"
    eq "…refuses in the true-in-every-arm wording" "true" \
       "$(has 'no comment list could be read out of its body' "$err")"
done
for body in '{"message":"session expired"}' '{"data":null}' '{"data":"str"}' \
            '{"data":{"id":505}}{"data":{"id":505}}' \
            '{"message":"session expired"}{"data":{"id":505}}' \
            '{"data":{"id":505}}<html>502</html>'; do
    KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$body" kbc show --task 505
    eq "show on $body → rc 1"                     "1" "$rc"
    eq "…prints nothing on stdout (no 'null')"    "" "$out"
    eq "…refuses in the true-in-every-arm wording" "true" \
       "$(has 'no card could be read out of its body' "$err")"
done
# Controls on the SAME arm: a card whose comments are null, or absent, IS a reading — the card
# was read and carries none — so the refusal above is the shape test and not `comments` refusing
# every card without a populated list.
for body in '{"data":{"id":505,"comments":null}}' '{"data":{"id":505}}'; do
    KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$body" kbc comments --task 505
    eq "control: comments on $body → rc 0"        "0" "$rc"
    eq "control: …says the card has no comments"  "kbcard: card 505 has no comments" "$out"
done
unset NONJSON_BODY

unset -f kb_stub_route
unset NOT_FOUND_BODY KB_STUB_CREATED

# ---------------------------------------------------------------------------
echo "== every projection refuses a 2xx it cannot read, in kbcard's words =="
# THE CLASS (card#6426). kb_api decides success on the HTTP STATUS CLASS alone, so a 2xx
# carrying a proxy's HTML error page or a truncated read arrives at EVERY projection in this
# file as a success. An unguarded jq there exits 5 under `set -e`, with jq's raw parse error as
# the caller's whole diagnostic — a status this tool documents nowhere, from a program the
# caller never ran. card#6051 closed three of those sites; this block is the rest of the
# population, one leg per verb, each asserting the same four things: the verb's OWN documented
# rc (never jq's 5), a refusal in kbcard's words naming the verb, no raw jq parse error on
# stderr, and nothing on stdout that could be mistaken for a value. Every leg is paired with a
# control on the SAME route with a well-formed body, so a green here is a refusal that
# discriminates and not a verb that is broken outright.
_fresh_home
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_IN_PROGRESS=49'
kb_stub_install

NONJSON='<html><body>502 Bad Gateway</body></html>'
SEARCH_BODY='{"data":[{"id":505,"name":"probe"}]}'
# `linked_tasks` rides the default card because `link`'s read-back reads it off this same body
# (the create half of the shape `unlink` already had). `linked_tasks_truncated` is the flag the
# witness reads; a card without it would make every link read-back report an unmeasured list.
CARD_BODY='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":["keep-me"],"linked_tasks":[{"id":506,"task_link_id":9,"relation_type":"blocks","direction":"outgoing"}],"linked_tasks_truncated":false,"linked_tasks_count":{"outgoing":1,"incoming":0}}}'
LINK_BODY='{"data":{"id":9,"relation_type":"blocks"}}'
FIELDS_BODY='{"data":[{"id":7,"key":"stage","label":"Stage","type":"enum","options":[{"value":"a","label":"a"}]}]}'
# The custom-field WRITE echoes ONE field object, not the board's array — two distinct shapes
# behind two distinct routes, so the read arm's fixture cannot stand in for the write arm's.
FIELD_ROW_BODY='{"data":{"id":7,"key":"stage","label":"Stage","type":"enum","options":[{"value":"a","label":"a"},{"value":"b","label":"b"}]}}'
# The board index AFTER a converge to `a,b` — what `set-options`' confirming re-read must find.
FIELDS_BODY_AFTER='{"data":[{"id":7,"key":"stage","label":"Stage","type":"enum","options":[{"value":"a","label":"a"},{"value":"b","label":"b"}]}]}'
export NONJSON SEARCH_BODY CARD_BODY LINK_BODY FIELDS_BODY FIELD_ROW_BODY FIELDS_BODY_AFTER
# One knob per ROUTE, so exactly one leg is failed at a time and every other request in the
# same run still answers normally — a run that fails every route cannot tell which projection
# refused.
kb_stub_route() {
    local method="$1" url="$2" body="${3:-}" route_n="${4:-1}"
    case "$method $url" in
        "GET "*/tasks/search.json*)  printf '%s\n%s' "${KB_STUB_SEARCH_HTTP:-200}" \
                                        "${KB_STUB_SEARCH_BODY:-$SEARCH_BODY}" ;;
        "POST "*/tasks.json)         printf '%s\n%s' "${KB_STUB_POST_HTTP:-201}" "${KB_STUB_POST_BODY:-$CARD_BODY}" ;;
        "POST "*/task_links.json)    printf '%s\n%s' "${KB_STUB_LINK_HTTP:-201}" "${KB_STUB_LINK_BODY:-$LINK_BODY}" ;;
        # The echo carries the stage the REQUEST asked for, as the real server's does
        # (`update` returns the persisted model). Without that the stage compare would red every
        # move in this section for a reason that is the FIXTURE's, not the tool's — and with a
        # fixed stage baked in, the compare could never be exercised in the disagreeing
        # direction either. KB_STUB_ECHO_STAGE forces a DIFFERENT stage, which is that direction.
        "PATCH "*/tasks/*.json)
            if [[ -n "${KB_STUB_PATCH_BODY:-}" ]]; then
                printf '%s\n%s' "${KB_STUB_PATCH_HTTP:-200}" "$KB_STUB_PATCH_BODY"
            else
                local st="${KB_STUB_ECHO_STAGE:-}"
                [[ -n "$st" ]] || st="$(jq -r '.workflow_stage_id // empty' <<<"$body" 2>/dev/null || true)"
                [[ -n "$st" ]] || st=48
                printf '%s\n%s' "${KB_STUB_PATCH_HTTP:-200}" \
                    "$(jq -c --argjson st "$st" '.data.workflow_stage_id = $st' <<<"$CARD_BODY")"
            fi ;;
        "GET "*/tasks/*.json*)       printf '%s\n%s' "${KB_STUB_GET_HTTP:-200}" "${KB_STUB_GET_BODY:-$CARD_BODY}" ;;
        # The board index is read TWICE by `set-options` — once to resolve the field, once to
        # confirm the converge — so the arm answers per read: the second one shows the board as
        # the reconcile left it, which is what a server does. KB_STUB_CF_STALE keeps it
        # UNCHANGED, i.e. a PATCH that answered 2xx and did not converge.
        "GET "*/custom_fields.json)
            if [[ -n "${KB_STUB_CF_BODY:-}" || -n "${KB_STUB_CF_STALE:-}" || "$route_n" -lt 2 ]]; then
                printf '%s\n%s' "${KB_STUB_CF_HTTP:-200}" "${KB_STUB_CF_BODY:-$FIELDS_BODY}"
            else
                printf '%s\n%s' "${KB_STUB_CF_HTTP:-200}" "$FIELDS_BODY_AFTER"
            fi ;;
        "PATCH "*/custom_fields/*)   printf '%s\n%s' "${KB_STUB_CFW_HTTP:-200}" "${KB_STUB_CFW_BODY:-$FIELD_ROW_BODY}" ;;
    esac
}
export -f kb_stub_route

# nonjson_leg <label> <expected-rc> <verb-word> <args…> — the four assertions this class needs,
# stated once. `parse error` is jq's own wording; `jq:` catches its prefix if the text changes.
nonjson_leg() {
    local label="$1" want_rc="$2" verb="$3"; shift 3
    kbc "$@"
    eq "$label → rc $want_rc, not jq's rc 5"        "$want_rc" "$rc"
    eq "$label → refuses in kbcard's words"         "true"     "$(has "kbcard: $verb" "$err")"
    eq "$label → leaks no raw jq parse error"       "false"    "$(has 'parse error' "$err")"
    eq "$label → prints nothing on stdout"          ""         "$out"
}

echo "-- the help text renders as prose, not as comment markup --"
# A bare `#` is how this header separates paragraphs (a trailing space would not survive an
# editor or a linter), and a strip that requires the space left every separator in the rendered
# help as a literal `#` line. Asserted on the ABSENCE of such a line, with the control below:
# the same run must actually produce the block, or an absence proves nothing.
kbc help all
eq "help all → rc 0" "0" "$rc"
eq "control: …and it IS the help text"    "true" "$(has 'Usage:' "$out")"
eq "no line of the rendered help is a bare comment marker" "0" \
   "$(/usr/bin/grep -c '^#' <<<"$out" || true)"

echo "-- create-card / move / patch: a write whose echo is unreadable --"
KB_STUB_POST_BODY="$NONJSON" nonjson_leg "create-card" 3 "create-card" \
    create-card --type fr --name probe
kbc create-card --type fr --name probe
eq "control: create-card on a well-formed echo → rc 0" "0" "$rc"
eq "control: …and prints the created card"       "505" "$(jq -r '.id' <<<"$out")"

KB_STUB_PATCH_BODY="$NONJSON" nonjson_leg "move" 3 "move" move --task 505 --column in_progress
kbc move --task 505 --column in_progress
eq "control: move on a well-formed echo → rc 0"  "0" "$rc"
eq "control: …and prints the moved card"         "505" "$(jq -r '.id' <<<"$out")"

KB_STUB_PATCH_BODY="$NONJSON" nonjson_leg "patch" 3 "patch" patch --task 505 --dl DL-12
kbc patch --task 505 --dl DL-12
eq "control: patch on a well-formed echo → rc 0" "0" "$rc"
eq "control: …and prints the patched card"       "505" "$(jq -r '.id' <<<"$out")"

echo "-- patch --triaged: an unreadable TAG READ must never write a tag list --"
# The sharpest instance in the file. `tags` is replaced WHOLESALE by the API, so this verb
# read-merge-writes it: a read that yields nothing and is then treated as "no tags" writes
# ["triaged"] and DESTROYS every tag the card carried. The refusal is therefore about the
# WRITE, and the load-bearing assertion is the absence of the PATCH — asserted against the
# request log, which nothing under test can truncate.
KB_STUB_GET_BODY="$NONJSON" nonjson_leg "patch --triaged (tag read)" 2 "patch" patch --task 505 --triaged
KB_STUB_GET_BODY="$NONJSON" kbc patch --task 505 --triaged
eq "…and issues NO PATCH at all (a tag wipe is worse than a refusal)" "0" "$(kb_stub_count PATCH '/tasks/505.json')"
kbc patch --task 505 --triaged
eq "control: the same patch on a readable card DOES write" "1" "$(kb_stub_count PATCH '/tasks/505.json')"
eq "control: …and the write keeps the card's existing tags" '["keep-me","triaged"]' \
   "$(kb_stub_bodies PATCH '/tasks/505.json' | jq -c '.tags')"

echo "-- patch --triaged: a 2xx that PARSES but carries no card is the same refusal --"
# The half of the tag-wipe class a tolerant parse alone does NOT close. `.data.tags // []`
# only yields empty when jq FAULTS; on a body that parses perfectly well and simply has no
# `.data` object, `//` supplies the string `[]` — non-empty, so the `[[ -n … ]]` arm passes and
# the PATCH goes out carrying only what THIS call adds. `tags` is replaced WHOLESALE, so that
# is the tag wipe the refusal exists to prevent, reached through the guard rather than around
# it. Measured on the pre-fix bin: `{"ok":true}` → rc 0, 2 requests, PATCH body `{"tags":
# ["triaged"]}`. Closed by a shape test on the READ that feeds this destructive write — the
# write path only; a read verb's acceptance is not changed by it.
#
# Each leg carries its OWN well-formed control on the same route, so a green is a refusal that
# discriminates rather than a verb that stopped writing.
shape_leg() {
    local label="$1" body="$2"
    KB_STUB_GET_BODY="$body" nonjson_leg "$label" 2 "patch" patch --task 505 --triaged
    eq "$label → the tag-read refusal, in kbcard's words" "true" \
       "$(has 'refusing to replace this card' "$err")"
    eq "$label → issues NO PATCH at all"  "0" "$(kb_stub_count PATCH '/tasks/505.json')"
    kbc patch --task 505 --triaged
    eq "$label control: a well-formed card on the same route DOES write" "1" \
       "$(kb_stub_count PATCH '/tasks/505.json')"
    eq "$label control: …keeping the tags it already had" '["keep-me","triaged"]' \
       "$(kb_stub_bodies PATCH '/tasks/505.json' | jq -c '.tags')"
}
# No `.data` key at all — a 2xx from something that is not this API, or a truncated envelope.
shape_leg "patch --triaged (2xx with no .data key)" '{"ok":true,"note":"a 2xx with no data key"}'
# `.data` present and JSON null — the trashed / permission-limited card shape.
shape_leg "patch --triaged (.data is null)"         '{"data":null}'
# `.data` a scalar. Already refused pre-fix (jq faults indexing a string, and the fault lands in
# the same empty arm), so this leg is a REGRESSION GUARD, not evidence of the defect: it pins
# that the shape test does not move a case the tolerant parse already covered.
shape_leg "patch --triaged (.data is a string)"     '{"data":"str"}'
unset -f shape_leg

echo "-- patch --triaged: a .data object whose tags is not a LIST is the same refusal --"
# The `.data`-object test above is a test on the WRAPPER, and the value that actually gets
# re-sent is `.data.tags`. A `.data` object carrying a non-array `tags` passes the wrapper test
# and then faults one line later inside the merge (`jq: error … string ("abc") and array
# (["triaged"]) cannot be added`) — already rc 2 with no PATCH, so no tag is destroyed, but the
# caller's whole diagnostic is jq's, with no `kbcard:` line at all. Same harm class, same
# refusal, same rc: CONTAINER type only. What `tags` CONTAINS is deliberately not tested here —
# `{"data":{"tags":[1,2]}}` still patches `[1,2,"triaged"]`, which is a change to what this verb
# ACCEPTS and is filed as its own ask-gated question.
tags_leg() {
    local label="$1" body="$2"
    kb_stub_reset
    KB_STUB_GET_BODY="$body" kbc patch --task 505 --triaged
    eq "$label → rc 2, this verb's own refusal rc"  "2"    "$rc"
    eq "$label → the tag-read refusal, in kbcard's words" "true" \
       "$(has 'refusing to replace this card' "$err")"
    eq "$label → leaks no raw jq diagnostic"        "false" "$(has 'jq: ' "$err")"
    eq "$label → prints nothing on stdout"          ""     "$out"
    eq "$label → issues NO PATCH at all"            "0"    "$(kb_stub_count PATCH '/tasks/505.json')"
}
tags_leg "patch --triaged (.data.tags is a string)" '{"data":{"id":505,"tags":"abc"}}'
tags_leg "patch --triaged (.data.tags is an object)" '{"data":{"id":505,"tags":{"a":1}}}'
tags_leg "patch --triaged (.data.tags is a number)" '{"data":{"id":505,"tags":5}}'
unset -f tags_leg

echo "-- patch --type: a tags OBJECT was a silent TAG WIPE, not just a bad diagnostic --"
# The sharpest leg in this block, and the reason the container test is not cosmetic. `--type`'s
# merge opens with `map(…)`, and jq's `map` over an OBJECT iterates its VALUES — so a `tags`
# object whose values are all strings does not fault at all: it degrades into a plausible list,
# the merge succeeds, and the PATCH replaces the card's real tags with that object's values.
# MEASURED on the bin before the container test: `{"tags":{"0":"keep-me"}}` + `--type fr` wrote
# `{"tags":["keep-me","type:fr"]}` at rc 0 — a card carrying other tags loses every one of them.
# `--triaged` alone never reached this (object + array faults); it takes a `map`-first flag.
wipe_leg() {
    local label="$1" body="$2"; shift 2
    kb_stub_reset
    KB_STUB_GET_BODY="$body" kbc patch --task 505 "$@"
    eq "$label → rc 2, this verb's own refusal rc" "2"    "$rc"
    eq "$label → issues NO PATCH (no tag wipe)"    "0"    "$(kb_stub_count PATCH '/tasks/505.json')"
    eq "$label → the tag-read refusal, in kbcard's words" "true" \
       "$(has 'refusing to replace this card' "$err")"
}
wipe_leg "patch --type (tags object of strings)"  '{"data":{"id":505,"tags":{"0":"keep-me"}}}' --type fr
wipe_leg "patch --type (tags empty object)"       '{"data":{"id":505,"tags":{}}}'              --type fr
wipe_leg "patch --type --triaged (tags object)"   '{"data":{"id":505,"tags":{"a":"x"}}}'       --type fr --triaged
# `tags:false` — the shape the container test could not see, because `//` was ABOVE it. jq's
# `//` treats `false` exactly as it treats `null`, so `.data.tags // []` substituted `[]` and
# `select(type == "array")` was then handed the DEFAULT rather than the value it was written to
# police. MEASURED on the bin before this leg landed: `{"data":{"id":505,"tags":false}}` +
# `--triaged` → rc 0, PATCH body `{"tags":["triaged"]}` — every real tag on the card gone, with
# no diagnostic anywhere. `--type` reaches it identically. The fix moves the shape test to the
# near side of the default; these legs red on any bin that reinstates the old ordering.
wipe_leg "patch --triaged (tags is false)"        '{"data":{"id":505,"tags":false}}'           --triaged
wipe_leg "patch --type (tags is false)"           '{"data":{"id":505,"tags":false}}'           --type fr
# `--tags` READS the card too (card#12348: it carries forward the stamp tags it may not send),
# so the same refusal reaches it — a list built over an unreadable read would drop those stamps.
wipe_leg "patch --tags (tags is false)"           '{"data":{"id":505,"tags":false}}'           --tags a,b
unset -f wipe_leg

# THE ACCEPTED SET IS UNCHANGED — asserted, not assumed. These three bodies wrote before the
# container test and must still write: a card whose `tags` key is absent, one whose `tags` is a
# server-sent JSON null (both reach `// []`), and one whose list is genuinely empty. Without
# these the container test could tighten acceptance and every leg above would still be green.
tags_accept_leg() {
    local label="$1" body="$2" want="$3"
    kb_stub_reset
    KB_STUB_GET_BODY="$body" kbc patch --task 505 --triaged
    eq "$label → still writes at rc 0"     "0"     "$rc"
    eq "$label → issues exactly one PATCH" "1"     "$(kb_stub_count PATCH '/tasks/505.json')"
    eq "$label → with the merged tag list" "$want" "$(kb_stub_bodies PATCH '/tasks/505.json' | jq -c '.tags')"
}
tags_accept_leg "patch --triaged (no tags key)"      '{"data":{"id":505}}'              '["triaged"]'
tags_accept_leg "patch --triaged (tags is null)"     '{"data":{"id":505,"tags":null}}'  '["triaged"]'
tags_accept_leg "patch --triaged (tags is [])"       '{"data":{"id":505,"tags":[]}}'    '["triaged"]'
tags_accept_leg "patch --triaged (tags is a list)"   '{"data":{"id":505,"tags":["a"]}}' '["a","triaged"]'
unset -f tags_accept_leg

tags_accept_leg_tags() {
    local label="$1" body="$2" want="$3"
    kb_stub_reset
    KB_STUB_GET_BODY="$body" kbc patch --task 505 --tags a,b
    eq "$label → still writes at rc 0"     "0"     "$rc"
    eq "$label → with the given list"      "$want" "$(kb_stub_bodies PATCH '/tasks/505.json' | jq -c '.tags')"
}
tags_accept_leg_tags "patch --tags (no tags key)"     '{"data":{"id":505}}'                      '["a","b"]'
tags_accept_leg_tags "patch --tags (stamped card)"    '{"data":{"id":505,"tags":["x","idem:s:k"]}}' '["a","b","idem:s:k"]'
unset -f tags_accept_leg_tags

echo "-- link: the relation echo --"
KB_STUB_LINK_BODY="$NONJSON" nonjson_leg "link" 3 "link" link --from 505 --to 506 --relation blocks
kbc link --from 505 --to 506 --relation blocks
eq "control: link on a well-formed echo → rc 0"  "0" "$rc"
eq "control: …and prints the created link"       "9" "$(jq -r '.id' <<<"$out")"

echo "-- the external-id resolver: 'no task found' is a claim about the BOARD --"
# An unreadable body is not an absent card. Routing it into the not-found arm would answer a
# question this read never reached — the same silent-empty trap `comments`' no-comments line
# sets. RED-when-reverted: fold the unreadable case into the not-found arm and the wording
# assertion below flips while the rc stays 1.
KB_STUB_SEARCH_BODY="$NONJSON" nonjson_leg "external-id lookup" 1 "external-id lookup" show --task EXT-9
KB_STUB_SEARCH_BODY="$NONJSON" kbc show --task EXT-9
eq "…and does NOT claim there is no such card"   "false" "$(has 'no task found' "$err")"
eq "…states only what is true: nothing could be read out of the body" "true" \
   "$(has 'could be read out of its body' "$err")"
# The genuine not-found answer still reads as not-found: a well-formed search result with no
# rows is the control that keeps the refusal above narrow.
KB_STUB_SEARCH_BODY='{"data":[]}' kbc show --task EXT-9
eq "control: a well-formed EMPTY result → the not-found arm" "1" "$rc"
eq "control: …and says so"                       "true" "$(has 'no task found' "$err")"
# A `.data` that is present and non-empty but NOT a list. The guard above is `[[ -n "$rows" ]]`,
# which a JSON object satisfies, so the row projection right after it used to run unguarded and
# print jq's own "Cannot index object with number" before the verb's message. THIS LEG ASSERTS
# ONLY THE PART THAT IS FIXED — no raw jq text on stderr. The verb's rc and its wording are
# DELIBERATELY unchanged and asserted as such: refusing here would change what a READ verb
# accepts, which is a separate, filed decision and not this change's to make.
KB_STUB_SEARCH_BODY='{"data":{"id":9}}' kbc show --task EXT-9
eq "a non-list .data → leaks no raw jq error"    "false" "$(has 'jq:' "$err")"
eq "…rc is UNCHANGED at 1"                       "1"     "$rc"
eq "…and so is the (residual, filed) wording"    "true"  "$(has 'no task found' "$err")"

echo "-- field list / field set-options --"
KB_STUB_CF_BODY="$NONJSON" nonjson_leg "field list" 1 "field" field list
kbc field list
eq "control: field list on a well-formed body → rc 0" "0" "$rc"
eq "control: …and projects the field"            "stage" "$(jq -r '.[0].key' <<<"$out")"
KB_STUB_CF_BODY="$NONJSON" nonjson_leg "field set-options (read)" 1 "field" \
    field set-options --field stage --options a,b
# _kbc_fetch_fields owns this refusal for BOTH sub-verbs, so set-options adding one of its own
# on top prints a second line that names no cause the first did not. `field list` above is the
# shape to match: one message, rc 1. Counted, not substring-matched — a second line is exactly
# what a `has` assertion cannot see.
KB_STUB_CF_BODY="$NONJSON" kbc field set-options --field stage --options a,b
eq "field set-options (read) → ONE kbcard line, as field list emits" "1" \
   "$(/usr/bin/grep -c '^kbcard: ' <<<"$err" || true)"
KB_STUB_CF_BODY="$NONJSON" kbc field list
eq "control: field list emits that same single line"                 "1" \
   "$(/usr/bin/grep -c '^kbcard: ' <<<"$err" || true)"
# The WRITE echo: the reconcile PATCH already landed (2xx), so this refusal is about the echo,
# not the write — and it must still not print jq's rc 5.
KB_STUB_CFW_BODY="$NONJSON" nonjson_leg "field set-options (write echo)" 3 "field" \
    field set-options --field stage --options a,b
kbc field set-options --field stage --options a,b
eq "control: set-options on a well-formed echo → rc 0" "0" "$rc"
eq "control: …and re-read the board's field index to confirm the converge" "2" \
   "$(kb_stub_count GET '/custom_fields.json')"
eq "control: …and projects the reconciled option set" '["a","b"]' \
   "$(jq -c '[.options[].value]' <<<"$out")"

# ⭐ a kbcard beside a lib without kb_api_status_var refuses field retype before any request. retype
# sends its conversion through it, after its own field read, so it is asked for by definedness at
# cmd_field's own dispatch: rc 2, no request at all, the lib named. No other field sub-verb is asked
# for it, driven below as the negative half of that same claim.
_fstale="$(_bin_beside_stale_lib "$TMP/stale-field-status" "$BIN" kb_api_status_var)"
kb_stub_reset; rc=0
out="$("$_fstale" field retype --field stage --to string 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
eq "⭐ lib without kb_api_status_var: field retype --field stage --to string → rc 2, NO request at all" "2|0" "$rc|$(kb_stub_total)"
eq "⭐ …names the function as not defined, says re-vendor, and that nothing was written" "true|true|true" \
   "$(has "kbcard: field retype: kb_api_status_var is not defined — the _kb-board-lib.sh beside this kbcard predates it" "$err")|$(has 're-vendor the lib with this kbcard' "$err")|$(has 'NOTHING was written' "$err")"
for _fsub in "list" "set-options --field stage --options a,b" "create --key probe --label Probe --type string" "delete --field stage"; do
    kb_stub_reset; rc=0
    # shellcheck disable=SC2086
    out="$("$_fstale" field $_fsub 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
    eq "⭐ …and field $_fsub is UNAFFECTED (not asked for kb_api_status_var)" "false" \
       "$(has 'kb_api_status_var is not defined' "$err")"
done
unset _fsub
# Control for the zero count: the SAME call through the real kbcard does reach the wire.
kbc field retype --field stage --to string
eq "control: with the real lib, field retype --field stage --to string issues at least one request" "true" \
   "$([[ "$(kb_stub_total)" -ge 1 ]] && echo true || echo false)"
unset _fstale

echo "-- set-options: a 2xx that did NOT converge is a HARD FAILURE, not a reconcile --"
# The claim this verb makes is about the BOARD ("the options are now exactly this list, in this
# order"), so it is made from a read of the board and not from the PATCH's own echo. With the
# index left stale the echo still says a,b and the board still says a — the exact shape a
# reconcile reported off its echo cannot see.
KB_STUB_CF_STALE=1 kbc field set-options --field stage --options a,b
eq "set-options over a stale board → rc 1"       "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'HARD FAILURE' "$err")"
eq "…and does NOT print the reconciled line"     "false" "$(has 'options reconciled' "$err")"
eq "…and prints nothing on stdout"               "" "$out"

echo "-- the write ECHO is COMPARED to the intent, not merely read --"
# create-card / move / patch --column all route through one owner. Each asks for a stage and
# each is answered with a DIFFERENT one; a verb that only checked the echo was READABLE prints
# a success here. Both directions are exercised, because a compare that always fails is as
# useless as one that never does.
kbc move --task 505 --column in_progress
eq "control: move whose echo agrees → rc 0"      "0" "$rc"
eq "control: …and the echoed stage is the asked one" "49" "$(jq -r '.workflow_stage_id' <<<"$out")"
KB_STUB_ECHO_STAGE=99 kbc move --task 505 --column in_progress
eq "move whose echo is a DIFFERENT stage → rc 1" "1" "$rc"
eq "…named as a HARD FAILURE naming both stages" "true" "$(has 'is in stage 99, not the stage 49' "$err")"
eq "…and prints nothing on stdout"               "" "$out"

KB_STUB_ECHO_STAGE=99 kbc patch --task 505 --column in_progress
eq "patch --column whose echo disagrees → rc 1"  "1" "$rc"
eq "…through the same owner, naming patch"       "true" "$(has 'kbcard: patch on task 505: HARD FAILURE' "$err")"
kbc patch --task 505 --dl DL-12
eq "control: a patch that names NO column makes no stage claim → rc 0" "0" "$rc"

# create-card's POST arm echoes stage 48 unconditionally, so asking for in_progress (49) is the
# disagreeing direction and asking for backlog (48) is the agreeing one.
kbc create-card --type fr --name probe --column in_progress
eq "create-card whose echo is a different stage → rc 1" "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'kbcard: create-card on board 42: HARD FAILURE' "$err")"
kbc create-card --type fr --name probe --column backlog
eq "control: create-card whose echo agrees → rc 0" "0" "$rc"

echo "-- link: the link is read back ON THE CARD, the create half of unlink's shape --"
kbc link --from 505 --to 506 --relation blocks
eq "control: a link the from-card carries → rc 0" "0" "$rc"
eq "control: …and the card WAS re-read"          "1" "$(kb_stub_count GET '/tasks/505.json')"
# The from-card's linked_tasks carries 506/blocks and nothing else, so this asks for a link the
# board does not hold while the POST still answers 201 with a link object — the class exactly.
kbc link --from 505 --to 507 --relation blocks
eq "link the from-card does NOT carry → rc 1"    "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'HARD FAILURE' "$err")"
eq "…and prints no link on stdout"               "" "$out"
# A card that cannot be re-read is UNVERIFIED, never a success and never a denial: the link may
# well be there.
KB_STUB_GET_HTTP=403 kbc link --from 505 --to 506 --relation blocks
eq "link whose from-card cannot be re-read → rc 3" "3" "$rc"
eq "…named as an UNVERIFIED WRITE"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
# A TRUNCATED list cannot prove an absence, so it is UNVERIFIED rather than a HARD FAILURE —
# the same rule `unlink` applies to its own re-reads.
KB_STUB_GET_BODY='{"data":{"id":505,"linked_tasks":[],"linked_tasks_truncated":true}}' \
    kbc link --from 505 --to 506 --relation blocks
eq "link whose from-card reports a TRUNCATED list → rc 3" "3" "$rc"
eq "…says the presence is UNMEASURED"            "true" "$(has 'UNMEASURED' "$err")"

echo "-- archive: the safety gate must fail CLOSED, and quietly --"
# The gate already refuses on an unreadable card (its `||` arm catches jq's death), so the rc
# and the absent PATCH are green either way — what is NOT green is the raw jq parse error the
# unguarded jq prints to stderr on its way there. That is the assertion this leg adds.
KB_STUB_GET_BODY="$NONJSON" kbc archive --task 505
eq "archive on an unreadable card → rc 1"        "1" "$rc"
eq "…refuses in kbcard's words"                  "true" "$(has 'archive withheld' "$err")"
eq "…leaks no raw jq parse error"                "false" "$(has 'parse error' "$err")"
eq "…and issues NO archive PATCH"                "0" "$(kb_stub_count PATCH '/tasks/505.json')"

echo "-- comments: a .data.comments that is not an ARRAY --"
# card#6426 (c), instance 1. `.data.comments // []` passes a non-array straight through to the
# renderer, whose `.[]` then dies with jq's "Cannot iterate over …" at rc 5 — mid-render, after
# the header work is done. It is not an empty comment list either, so it belongs in the verb's
# existing "nothing was read" arm, not in the no-comments line.
KB_STUB_GET_BODY='{"data":{"id":505,"comments":{"1":{"content":"x"}}}}' \
    nonjson_leg "comments with an object where the array goes" 1 "comments" comments --task 505
KB_STUB_GET_BODY='{"data":{"id":505,"comments":"nope"}}' \
    nonjson_leg "comments with a string where the array goes" 1 "comments" comments --task 505
KB_STUB_GET_BODY='{"data":{"id":505,"comments":{"1":{"content":"x"}}}}' kbc comments --task 505
eq "…and never claims the card has no comments"  "false" "$(has 'no comments' "$out")"

echo "-- comments: a row whose content is not a STRING --"
# card#6426 (c), instance 2. `explode` on a number is a jq error, so a single bad row exits 5
# PART WAY THROUGH the output — the caller gets some comments, no diagnostic it can attribute,
# and an rc from a program it never ran. Refuse the read instead: a partial audit trail that
# looks complete is the worst of the three outcomes.
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t","content":7}]}}' \
    nonjson_leg "comments with a numeric content" 1 "comments" comments --task 505
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t","content":{"a":1}}]}}' \
    nonjson_leg "comments with an object content" 1 "comments" comments --task 505
# A row that is not an object at all dies the same way one line earlier, on the header.
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[7]}}' \
    nonjson_leg "comments with a row that is not an object" 1 "comments" comments --task 505
# The controls that keep all of the above narrow: content ABSENT and content NULL are ordinary
# rows the renderer has always printed as empty, and must keep printing.
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t"}]}}' \
    kbc comments --task 505
eq "control: a row with NO content still renders" "0" "$rc"
# Header only: jq's `split` over the empty string yields NO elements, so an absent content
# emits no indented line at all. Pinned as the measured shape rather than assumed.
eq "control: …as a header with no content line"  "comment 1 · user 2 · t" "$out"
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t","content":null}]}}' \
    kbc comments --task 505
eq "control: a row with NULL content still renders" "0" "$rc"
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t","content":"hi"}]}}' \
    kbc comments --task 505
eq "control: an ordinary row is unaffected"      "0" "$rc"
eq "control: …and renders verbatim"              "$(printf 'comment 1 · user 2 · t\n  hi')" "$out"

unset -f kb_stub_route nonjson_leg
unset NONJSON SEARCH_BODY CARD_BODY LINK_BODY FIELDS_BODY FIELD_ROW_BODY

# ---------------------------------------------------------------------------
echo "== --name-file / --description-file — text that never meets a shell (card#6648) =="
# THE DEFECT THESE CLOSE. `--description "$TEXT"` forces externally-authored text through the
# CALLER's shell, which expands it before kbcard is started: a `$(…)` or a backtick sitting in a
# report someone else wrote RUNS as a command on this box, and argv already holds its output by
# the time any code here could look at it. No in-tool validator can see the unsafe case — the
# expansion happened in another process — so the fix is a source that never passes through a
# shell at all. That is why the load-bearing assertion below is on the REQUEST BODY and not on an
# exit code: what is being proven is that the bytes in the file are the bytes on the wire.
#
# BOTH NEW PAIRS RESOLVE THROUGH THE SAME `_kbc_text_arg` the shipped `comment` verb now uses, so
# the comment block above is ALSO this consolidation's regression suite: it runs unchanged against
# the hoisted resolver, and any drift in the mutual-exclusion, readability, CRLF, trailing-newline
# or blank-text semantics reds there before it reds here.
#
# WHAT IS DELIBERATELY NOT ASSERTED, because it is deliberately not built: the new flags do NOT
# require an absolute path, and neither does `--content-file`. What makes the file form safe is
# that the text never passes through a shell, which a relative path delivers exactly as well;
# absolute-required is ergonomics, and retrofitting it onto the shipped flag would change what an
# existing caller may pass. Nor is there a `$(`-sniffing check on the inline flags — see above.
_fresh_home
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48'
kb_stub_install

TA_CARD='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":[]}}'
export TA_CARD
kb_stub_route() {
    local method="$1" url="$2"
    case "$method $url" in
        "POST "*/tasks.json)        printf '201\n%s' "$TA_CARD" ;;
        "GET "*/tasks/search.json*) printf '200\n{"data":[{"id":505,"name":"probe"}]}' ;;
        "PATCH "*/tasks/*.json)     printf '200\n%s' "$TA_CARD" ;;
        "GET "*/tasks/*.json)       printf '200\n%s' "$TA_CARD" ;;
    esac
}
export -f kb_stub_route

# The injection fixture. SINGLE-quoted, so the only shell that could ever expand it is the one
# under test — and the assertion is that none does. `$(id -u)` is the shape that made this a
# security question rather than an ergonomics one; the backtick and `${…}` forms ride along
# because they are the same hole with different syntax.
TA_INJ='pre-$(id -u)-post `date` ${HOME} $((6*7))'
TA_INJ_JSON="$(jq -cn --arg s "$TA_INJ" '$s')"
printf '%s\n' "$TA_INJ" > "$TMP/inj.txt"
printf 'plain text\n'   > "$TMP/plain.txt"
printf 'trail\n\n\n'    > "$TMP/trail.txt"
printf 'c1\r\nc2\r\n'   > "$TMP/crlf.txt"
printf ' \t\n \n'       > "$TMP/blank.txt"
: >                       "$TMP/empty.txt"
mkdir -p "$TMP/adir"
TA_EM3=$'\xe2\x80\x83'                              # U+2003 EM SPACE
TA_EM3_JSON="$(jq -cn --arg s "$TA_EM3" '$s')"

# ta <verb> <field> <args…> — drive create-card or patch with the arguments that verb REQUIRES
# plus the text flags under test, on a fresh request log, recording where that verb's write lands.
# The (method, path) pair is the only thing that differs between the two verbs' assertions; the
# `name` column must not supply `--name` itself, since that flag is what is under test there.
ta() {
    local verb="$1" field="$2"; shift 2
    case "$verb" in
        create-card)
            TA_METHOD=POST; TA_PATH='/tasks.json'
            if [[ "$field" == name ]]; then kbc create-card --type fr "$@"
            else kbc create-card --type fr --name probe "$@"; fi ;;
        patch)
            TA_METHOD=PATCH; TA_PATH='/tasks/505.json'
            kbc patch --task 505 "$@" ;;
    esac
}
# ta_wire <field> — the value the last `ta` run's write put on the wire, as JSON.
ta_wire() { kb_stub_bodies "$TA_METHOD" "$TA_PATH" | jq -c ".$1"; }

for _verb in create-card patch; do
  for _field in name description; do
    _f="--$_field"; _ff="--$_field-file"
    _L="$_verb $_ff"

    # THE CARD'S WHOLE POINT, asserted on the wire and not on an rc.
    ta "$_verb" "$_field" "$_ff" "$TMP/inj.txt"
    eq "$_L: rc 0"                                    "0" "$rc"
    eq "$_L: the file's text is BYTE-EXACT on the wire" "$TA_INJ_JSON" "$(ta_wire "$_field")"
    # The independent witness that the equality above is measuring what it claims: the command
    # substitution is present AS TEXT. An expansion anywhere on the path would have consumed it,
    # so this cannot pass on a body that was expanded — and it needs no knowledge of what the
    # expansion would have produced on this particular box.
    eq "$_L: …the command substitution rides as TEXT, unexpanded" "true" \
       "$(has '$(id -u)' "$(ta_wire "$_field")")"
    eq "$_L: …in exactly one write"                   "1" "$(kb_stub_count "$TA_METHOD" "$TA_PATH")"
    # create-card also reads its board once for the twin check (tests/kbcard-twin-selftest.sh).
    _reads=0; [[ "$_verb" == create-card ]] && _reads=1
    eq "$_L: …the only other request is the twin check's board read" "$_reads" "$(kb_stub_count GET /tasks/search.json)"
    eq "$_L: …and no other request at all"            "$((1 + _reads))" "$(kb_stub_total)"

    # The refusals. Every one is decided offline, so each carries its own "no traffic" assertion;
    # the write above is the positive control that makes those zeros a measurement.
    ta "$_verb" "$_field" "$_f" inline "$_ff" "$TMP/plain.txt"
    eq "$_L + $_f → rc 2"                             "2" "$rc"
    eq "$_L + $_f → names them mutually exclusive"    "true" "$(has 'mutually exclusive' "$err")"
    eq "$_L + $_f → issues no request"                "0" "$(kb_stub_total)"

    ta "$_verb" "$_field" "$_ff" "$TMP/nope.txt"
    eq "$_L missing → rc 2"                           "2" "$rc"
    eq "$_L missing → via the readability guard"      "true" "$(has 'is not readable' "$err")"
    eq "$_L missing → names the path"                 "true" "$(has "$TMP/nope.txt" "$err")"
    eq "$_L missing → issues no request"              "0" "$(kb_stub_total)"

    # UNREADABLE-BUT-PRESENT, exercising the `cat` fallback the readability guard cannot catch: a
    # directory is `-r` yet uncattable. Deliberately NOT a chmod-000 file — CI may run as root,
    # where `-r` is true regardless, and a check that cannot fail on the runner is a decoration.
    ta "$_verb" "$_field" "$_ff" "$TMP/adir"
    eq "$_L unreadable → rc 2"                        "2" "$rc"
    eq "$_L unreadable → via the cat fallback"        "true" "$(has 'could not be read' "$err")"
    eq "$_L unreadable → issues no request"           "0" "$(kb_stub_total)"

    # `-` is refused BY NAME rather than falling into "not readable": `-` is not a stdin token
    # here. The assertion is on the TOKEN claim, deliberately not on "never reads stdin" — that
    # would be a false absolute, since `--…-file /dev/stdin` is a readable path and does work.
    # here, and the old message named the wrong problem. Acceptance is unchanged — `-` never
    # worked — so this is the diagnostic, asserted by its own wording.
    ta "$_verb" "$_field" "$_ff" -
    eq "$_L - → rc 2"                                 "2" "$rc"
    eq "$_L - → names the token, not a stdin ban"     "true" "$(has "'-' is not a stdin token" "$err")"
    eq "$_L - → issues no request"                    "0" "$(kb_stub_total)"

    ta "$_verb" "$_field" "$_ff" "$TMP/blank.txt"
    eq "$_L whitespace-only → rc 2"                   "2" "$rc"
    eq "$_L whitespace-only → names the field's text" "true" "$(has "holds no $_field text" "$err")"
    eq "$_L whitespace-only → issues no request"      "0" "$(kb_stub_total)"

    ta "$_verb" "$_field" "$_ff" "$TMP/empty.txt"
    eq "$_L empty file → rc 2"                        "2" "$rc"
    eq "$_L empty file → names the field's text"      "true" "$(has "holds no $_field text" "$err")"
    eq "$_L empty file → issues no request"           "0" "$(kb_stub_total)"

    ta "$_verb" "$_field" "$_ff" ""
    eq "$_L \"\" → rc 2 (the empty-value class)"      "2" "$rc"
    eq "$_L \"\" → names the flag"                    "true" \
       "$(has "$_ff requires a non-empty value" "$err")"

    # The two normalizations, inherited verbatim from the comment resolver.
    ta "$_verb" "$_field" "$_ff" "$TMP/trail.txt"
    eq "$_L → ALL trailing newlines are trimmed"      '"trail"' "$(ta_wire "$_field")"
    ta "$_verb" "$_field" "$_ff" "$TMP/crlf.txt"
    eq "$_L → CRLF is normalized to LF, no \\r on the wire" '"c1\nc2"' "$(ta_wire "$_field")"

    # ⛔ THE TWO HALVES RULE THE SAME WAY ON A TEXT-FREE VALUE (card#9222). Until that card the
    # file half refused a whitespace-only value at rc 2 while the inline half SENT it — one
    # product answering two ways at two doors.
    # ⚠ WHAT THE SENT VALUE THEN COST IS NOT THE SAME ON THE TWO FLAGS, and neither of them is
    # "a blank card was written" — measured against the live board, not inferred from this stub:
    #   * `--name "   "` came back HTTP 422 — `name` is not nullable, and the board's TrimStrings
    #     → ConvertEmptyStringsToNull had already made it null — so the caller paid a round trip
    #     for an rc 1 worded by the server, naming neither the flag nor the real problem.
    #   * `--description "   "` came back 200 and CLEARED the field, at rc 0. That is the
    #     quiet-wrong: `--description "$BODY"` with a $BODY that expanded to padding WIPED a
    #     card's body while reporting success — and it was also the only route this CLI had to
    #     clear the field, which is why `--clear-description` lands in the same change (its own
    #     section at the end of this file).
    # Tightening this narrowed a SHIPPED acceptance (`--name`/`--description` predate their file
    # twins) and was ask-gated; asked and granted on the ground that the newly-refused set is
    # values that are VISUALLY BLANK, which no caller can have meant.
    ta "$_verb" "$_field" "$_f" '   '
    eq "$_verb $_f whitespace-only → rc 2"            "2" "$rc"
    eq "$_verb $_f whitespace-only → names the field's text" "true" \
       "$(has "holds no $_field text" "$err")"
    eq "$_verb $_f whitespace-only → issues no request" "0" "$(kb_stub_total)"
    # The leg that puts the check on the INLINE side of the rewrite rather than after it. These
    # bytes are never rewritten for this pair (see below), so a check reading only a
    # CRLF-folded, trailing-newline-trimmed value would have to see them as content. Visually
    # blank is visually blank whichever spelling arrived.
    ta "$_verb" "$_field" "$_f" $'\r\n\r\n'
    eq "$_verb $_f CRLF-only → rc 2, same refusal"    "2" "$rc"
    eq "$_verb $_f CRLF-only → issues no request"     "0" "$(kb_stub_total)"

    # ⭐ THE CARVE-OUT THAT SURVIVES, AND ITS BOUND. `--name`/`--description` predate their file
    # twins, so the inline value's BYTES still ride to the wire exactly as typed — rewriting
    # them is a SEPARATE acceptance change and nobody has asked for it. These legs are what red
    # if a later "harmonization" makes it silently, and what red if the `<inline-verbatim>`
    # argument is dropped at the call sites instead of the blank check being fixed in the
    # primitive. They are also the positive control that keeps the refusals above a
    # measurement: the same door accepts, at rc 0, every inline value that HAS text.
    ta "$_verb" "$_field" "$_f" "$(printf 'i1\r\ni2')"
    eq "$_verb $_f CRLF → reaches the wire verbatim, unnormalized" '"i1\r\ni2"' \
       "$(ta_wire "$_field")"
    # The other observable property of the carve-out: an inline value's TRAILING newlines are not
    # trimmed either. The file half trims them, so this is the leg that distinguishes "the
    # carve-out applies" from "the file rules leaked into the inline path" — a distinction the
    # CRLF leg cannot draw on its own.
    ta "$_verb" "$_field" "$_f" $'nm\n\n'
    eq "$_verb $_f trailing newlines → ride UNTRIMMED" '"nm\n\n"' "$(ta_wire "$_field")"
    # LEADING AND TRAILING SPACES ARE CONTENT when there is any text at all — the leg that
    # separates "the blank check decides on a space-stripped COPY" from "the value is trimmed",
    # which the refusals above cannot tell apart on their own.
    ta "$_verb" "$_field" "$_f" '  padded  '
    eq "$_verb $_f padded text → rc 0"                "0" "$rc"
    eq "$_verb $_f padded text → its padding is CONTENT, on the wire" '"  padded  "' \
       "$(ta_wire "$_field")"
    # ⭐ THE REFUSED SET IS SIX ASCII CHARACTERS, AND THE VERDICT IS THE BYTES' — not the
    # caller's environment. This check used to read `${v//[[:space:]]/}`, and `[[:space:]]` in a
    # bash pattern is a LOCALE class: measured on the reference host, it strips U+2003 EM SPACE
    # under en_US.UTF-8 and KEEPS it under LC_ALL=C, so one product answered two ways on one
    # input depending on the environment it was started in — the very class this card closed,
    # relocated from the door axis to the locale axis. The lib's `kb_is_blank` pins the window and
    # spells the set out; this leg reaches that decision through the SHIPPED CLI and reds if the
    # pin is dropped while the runner has a collation-wide UTF-8 locale (this box does).
    # tests/locale-range-guard-selftest.sh is what asserts the two locales AGREE, and says so
    # loudly when the runner cannot exercise the UTF-8 half at all.
    ta "$_verb" "$_field" "$_f" "$TA_EM3"
    eq "$_verb $_f U+2003-only → rc 0, a non-ASCII blank is CONTENT" "0" "$rc"
    eq "$_verb $_f U+2003-only → rides to the wire verbatim" "$TA_EM3_JSON" "$(ta_wire "$_field")"
    # VT and FF are members of the set (card#9337): each alone is visually blank and refused.
    for _vf in $'\v' $'\f'; do
      _vfn="$(jq -cn --arg s "$_vf" '$s')"
      ta "$_verb" "$_field" "$_f" "$_vf"
      eq "$_verb $_f $_vfn-only → rc 2"                "2" "$rc"
      eq "$_verb $_f $_vfn-only → names the field's text" "true" "$(has "holds no $_field text" "$err")"
      eq "$_verb $_f $_vfn-only → issues no request"   "0" "$(kb_stub_total)"
    done
  done
done
unset _verb _field _f _ff _L _vf _vfn TA_EM3 TA_EM3_JSON

# NEITHER SOURCE GIVEN is the ordinary case for an optional setter and must stay silent — the
# half of the requiredness parameter that `comment` (where neither is rc 2) cannot exercise.
ta create-card description
eq "create-card with no description flag → rc 0"     "0" "$rc"
eq "…and no description key on the wire at all"      "false" \
   "$(kb_stub_bodies POST '/tasks.json' | jq -c 'has("description")')"
kbc patch --task 505 --dl DL-12
eq "patch with neither text flag → rc 0"             "0" "$rc"
eq "…and neither key on the wire"                    "false,false" \
   "$(kb_stub_bodies PATCH '/tasks/505.json' | jq -r '[has("name"),has("description")] | join(",")')"
# …while create-card's NAME requirement is now a question about the resolved name, not about
# which of the two flags carried it, and says so.
kbc create-card --type fr
eq "create-card with neither --name nor --name-file → rc 2" "2" "$rc"
eq "…and names both spellings"                       "true" "$(has '--name or --name-file required' "$err")"
eq "…and issues no request"                          "0" "$(kb_stub_total)"

# The third member of the pair set gets the `-` refusal too — it is one resolver, so a flag left
# out of it would be a divergence, and this is the leg that would see it.
kbc comment --task 505 --content-file -
eq "comment --content-file - → rc 2"                 "2" "$rc"
eq "…names the token, not a stdin ban"               "true" "$(has "'-' is not a stdin token" "$err")"
eq "…and issues no request"                          "0" "$(kb_stub_total)"

unset -f kb_stub_route ta ta_wire
unset TA_CARD TA_INJ TA_INJ_JSON TA_METHOD TA_PATH

# ---------------------------------------------------------------------------
echo "== search — the free-text verb, and the DESCRIPTION it exists to print (card#6771) =="
# THE GAP: the board's search endpoint has always matched name + description and returned the
# whole card, but no verb surfaced it — so the only board-wide read was `list`, whose nine-field
# projection drops `description`. A grep for a phrase in a card BODY through `list` therefore
# answered 0 no matter what the board held. The load-bearing property of this verb is that the
# field it MATCHED ON is the field it PRINTS; a result that hid it would move the same miss one
# layer over rather than close it.
#
# The server-side semantics asserted here are only the ones the CLIENT owes: that the query
# reaches the wire as one encoded term inside this board's `q=`. WHICH cards match is the
# server's rule (MATCH-in-boolean-mode vs a substring LIKE, decided there by driver and token
# length) and a stub cannot witness it — a test that faked it would be asserting on its own
# fixture. Read the parser, not this file, for that half.

# The renderer is pure, so it is asserted on synthetic cards first.
SR_MULTI='[{"id":7,"workflow_stage_id":48,"name":"probe card","description":"line one\nline two"}]'
eq "render: a hit is a header line + its description, EVERY line indented" \
   "$(printf 'card 7 · stage 48 · probe card\n  line one\n  line two')" \
   "$(printf '%s' "$SR_MULTI" | _kbc_search_render)"
# The whole point, asserted as an equality on the description text rather than on a line count:
# a renderer that printed only the first line, or a truncation of it, still prints A block.
eq "render: the description arrives WHOLE, not a first line or a summary" "true" \
   "$(has 'line two' "$(printf '%s' "$SR_MULTI" | _kbc_search_render)")"
eq "render: two hits are two blocks" "2" \
   "$(printf '%s' '[{"id":1,"name":"a","description":"x"},{"id":2,"name":"b","description":"y"}]' \
      | _kbc_search_render | /usr/bin/grep -c '^card ')"
# A card that matched on its NAME and has no body says so in words: an empty indented block
# reads as a rendering fault, i.e. exactly like the dropped field this verb exists to restore.
eq "render: a card with no description SAYS so rather than printing an empty block" \
   "$(printf 'card 3 · stage 48 · titled only\n  (no description)')" \
   "$(printf '%s' '[{"id":3,"workflow_stage_id":48,"name":"titled only"}]' | _kbc_search_render)"
eq "render: an explicitly null description is the same answer" \
   "$(printf 'card 4 · stage ? · n\n  (no description)')" \
   "$(printf '%s' '[{"id":4,"name":"n","description":null}]' | _kbc_search_render)"
# A description is UNTRUSTED text printed to a terminal, and it reaches the same shared C0
# sanitizer the comment renderer uses: `ESC[2K ESC[1A` in a card body would otherwise erase the
# `card <id>` line above it — the line that says which card the text came from.
eq "render: an ESC in the DESCRIPTION is neutralized" \
   "$(printf 'card 5 · stage ? · n\n  ?[2K?[1Abody')" \
   "$(jq -nc --arg e "$(printf '\033')" '[{id:5,name:"n",description:($e + "[2K" + $e + "[1Abody")}]' \
      | _kbc_search_render)"
# …and the header line's own fields come from the same untrusted body, under the STRICTER
# filter: a newline in a card NAME would forge a second `card N · …` block, which indented
# content can never do.
eq "render: a NEWLINE in the card NAME cannot forge a second block" "1" \
   "$(jq -nc '[{id:6,name:"n\ncard 99 · stage 1 · impostor",description:"b"}]' \
      | _kbc_search_render | /usr/bin/grep -c '^card ')"
eq "render: a TAB in the description survives (it cannot move the cursor backward)" \
   "$(printf 'card 8 · stage ? · n\n  col1\tcol2')" \
   "$(jq -nc '[{id:8,name:"n",description:"col1\tcol2"}]' | _kbc_search_render)"
# TOTAL, not gated: a description that is not a string renders as its JSON text instead of
# dying at jq's rc 5 PART WAY THROUGH the blocks and handing back a truncated result.
rc=0; out="$(printf '%s' '[{"id":9,"name":"n","description":{"oops":1}},{"id":10,"name":"m","description":"after"}]' \
             | _kbc_search_render 2>/dev/null)" || rc=$?
eq "render: a non-string description does not kill the render"        "0" "$rc"
eq "render: …and the block AFTER it is still printed"                 "true" "$(has 'card 10' "$out")"

echo "-- render --brief: header lines only, and the SAME BYTES as the block form's (card#7694) --"
# THE PROMISE THE FLAG MAKES is byte-identity with the header line the block form already
# prints, so nothing downstream needs a second parser. It is asserted here as an EQUALITY
# between the two renderers over one fixture, not as "--brief prints something header-shaped":
# a second rendering that agrees on the easy cards and diverges on a sanitized one would pass
# any weaker leg, and the sanitized cards are exactly the ones a consumer cannot re-derive.
#
# _kbs_headers <render-output> — the output's NON-INDENTED lines. This is a TOTAL split of the
# block form, not a heuristic: every body line it prints is indented two spaces, the
# no-description case included (it says so in words, indented). No pipeline — the shell reads a
# string it already holds.
_kbs_headers() {
    local line out=""
    while IFS= read -r line; do
        [[ "$line" == "  "* ]] && continue
        out+="$line"$'\n'
    done <<<"$1"
    printf '%s' "$out"
}
# One fixture carrying every shape the two forms could disagree on: a multi-line body, an absent
# body, an ESC in the description (c0_safe), a NEWLINE in the name (the stricter c0_header, and
# the one that would forge an extra line in a --brief count), a non-string name, and a card
# missing both id and stage.
SR_MIX="$(jq -nc --arg e "$(printf '\033')" '[
  {id:11,workflow_stage_id:48,name:"multi",description:"one\ntwo"},
  {id:12,workflow_stage_id:49,name:"bodyless"},
  {id:13,workflow_stage_id:50,name:"esc body",description:($e + "[2K" + $e + "[1Abody")},
  {id:14,workflow_stage_id:51,name:"forge\ncard 99 · stage 1 · impostor",description:"b"},
  {id:15,workflow_stage_id:52,name:{oops:1},description:"c"},
  {name:"no ids",description:"d"}]')"
SR_FULL="$(printf '%s' "$SR_MIX" | _kbc_search_render)"
SR_BRIEF="$(printf '%s' "$SR_MIX" | _kbc_search_render --brief)"
# Presence witnesses FIRST: the equality below is between two derived strings, and two empty
# ones satisfy it while measuring nothing at all.
eq "render --brief: the block form produced bodies to strip (witness)" "true" \
   "$(has '  one' "$SR_FULL")"
eq "render --brief: …and --brief produced output (witness)"            "true" \
   "$(has 'card 11' "$SR_BRIEF")"
eq "render --brief: one line per hit, no more"                         "6" \
   "$(printf '%s\n' "$SR_BRIEF" | /usr/bin/grep -c '^card ')"
eq "render --brief: BYTE-IDENTICAL to the block form's header lines" \
   "$(_kbs_headers "$SR_FULL")" "$SR_BRIEF"
# The three legs that say WHICH bytes were dropped — an identity that held because both forms
# had gone empty would still pass the equality above on its own.
eq "render --brief: the description is gone"                           "false" "$(has 'two' "$SR_BRIEF")"
eq "render --brief: …including the (no description) stand-in"          "false" "$(has '(no description)' "$SR_BRIEF")"
eq "render --brief: …and no line is indented at all"                   "false" "$(has "$(printf '\n  ')" "$SR_BRIEF")"
# The header sanitizer is NOT relaxed by dropping the bodies: a newline in a name would mint a
# second `card N · …` line, i.e. a forged hit, in the form a consumer is most likely to count.
# Line-anchored, not a substring: the sanitizer turns the newline into `?`, so the impostor text
# is still THERE — inside the real header line, which is exactly the point. What must not exist
# is a SECOND line beginning `card `, i.e. a hit this search never returned.
eq "render --brief: a NEWLINE in a card NAME still cannot forge a second line" "0" \
   "$(printf '%s\n' "$SR_BRIEF" | /usr/bin/grep -c '^card 99' || true)"
eq "render --brief: …the forged text stays inside its own header line" "true" \
   "$(has 'forge?card 99' "$SR_BRIEF")"
unset -f _kbs_headers; unset SR_MIX SR_FULL SR_BRIEF

# --- process-level: the real paginator + kb_api, over a faked kanban ---------
_fresh_home
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_IN_PROGRESS=49' 'export KB_TYPE_FR=7'
# Resolved BEFORE the stub PATH exists, so it names the real jq and not a stand-in.
KB_JQ_REAL="$(command -v jq)"; export KB_JQ_REAL
kb_stub_install

# One page of 200 rows is what makes the paginator ask for a second page — the only way to
# reach the mid-pagination rc from outside. Ids DESCEND, as the server's do: the walk keys its
# next request on the last row of this one (card#10626) and refuses a page it cannot key.
KBS_FULL_PAGE="$(jq -nc '{data:[range(200)|{id:(1199-.),workflow_stage_id:48,name:"bulk",description:"bulk body"}],meta:{last_page:2,total:400}}')"
KBS_HITS_BODY='{"data":[{"id":501,"workflow_stage_id":48,"card_type_id":7,"name":"deploy hook card","description":"first line\nsecond line"},{"id":502,"workflow_stage_id":49,"card_type_id":null,"name":"other","description":"other body"}],"links":{},"meta":{"last_page":1,"total":2}}'
export KBS_FULL_PAGE KBS_HITS_BODY
kb_stub_route() {
    local method="$1" url="$2"
    case "$method $url" in
        "GET "*/tasks/search.json*)
            case "${KBS_SCENARIO:-hits}" in
                hits)      printf '200\n%s' "$KBS_HITS_BODY" ;;
                empty)     printf '200\n{"data":[],"links":{},"meta":{"last_page":1,"total":0}}' ;;
                page1fail) printf '403\n{"message":"token lacks board scope"}' ;;
                # Page 2 is the request carrying the walk's `id<` window.
                page2fail) if [[ "$url" != *id%3C* ]]; then printf '200\n%s' "$KBS_FULL_PAGE"
                           else printf '500\n{"message":"upstream exploded"}'; fi ;;
                # The confirming request past the cap (card#10626 review round 2) must answer
                # NON-EMPTY, below the first page's cursor, or the cap violation this scenario
                # exists to exercise never fires.
                pagecap)   if [[ "$url" != *id%3C* ]]; then printf '200\n%s' "$KBS_FULL_PAGE"
                           else printf '200\n{"data":[{"id":999,"workflow_stage_id":48,"name":"bulk","description":"bulk body"}]}'; fi ;;
                shortread) printf '200\n{"data":[{"id":1,"name":"a","description":"x"}],"meta":{"last_page":1,"total":3}}' ;;
            esac ;;
    esac
}
export -f kb_stub_route
# The URL field of the one search request, for the wire assertions.
sq_url() { kb_stub_lines GET '/tasks/search.json' | cut -f2; }

echo "-- search: the query reaches the wire as ONE encoded term inside this board's q= --"
kbc search 'deploy hook'
eq "search → rc 0"                                   "0" "$rc"
eq "search → exactly one request"                    "1" "$(kb_stub_total)"
# board_id FIRST and the term after it: the board scope is this tool's, not the caller's, and a
# caller's own board_id token is ANDed with it rather than replacing it.
eq "search → q carries board_id then the term, space-encoded" "true" \
   "$(has 'q=board_id=42%20deploy%20hook&' "$(sq_url)")"
eq "search → still the whole-board page size and page 1"      "true" \
   "$(has 'limit=200&page=1' "$(sq_url)")"
# A term carrying an `&` must not become a second query parameter — the encode is what stops a
# search string from retargeting the read.
kbc search 'a&b c'
eq "search → an & in the term is encoded, not a new parameter" "true" \
   "$(has 'q=board_id=42%20a%26b%20c&' "$(sq_url)")"
eq "search → …so the request still carries exactly one q"      "1" \
   "$(sq_url | /usr/bin/grep -o 'q=' | /usr/bin/grep -c 'q=')"

echo "-- search: THE LOAD-BEARING LEG — the hit prints the FULL description --"
kbc search 'deploy hook'
eq "a hit prints its card header"                    "true" "$(has 'card 501 · stage 48 · deploy hook card' "$out")"
eq "a hit prints the description's FIRST line"       "true" "$(has '  first line' "$out")"
# The second line is the assertion a first-line-only or truncating render cannot pass, and the
# one that reds when `list`'s projection (which drops description entirely) is substituted.
eq "a hit prints the description's SECOND line too"  "true" "$(has '  second line' "$out")"
eq "…one block per matched card"                     "2" "$(/usr/bin/grep -c '^card ' <<<"$out")"
eq "…and nothing about it goes to stderr"            ""  "$err"

echo "-- search: a multi-word query is ONE term, both words on the wire --"
kbc search 'deploy hook'
eq "both words ride in the same q term"              "true" "$(has 'deploy%20hook' "$(sq_url)")"
eq "…and neither becomes its own parameter"          "1" "$(kb_stub_total)"

echo "-- search: zero hits exits cleanly and SAYS so --"
KBS_SCENARIO=empty kbc search 'nothing matches this'
eq "no hits → rc 0"                                  "0" "$rc"
eq "no hits → an explicit line, not a silent empty stdout" "true" \
   "$(has 'no card on board 42 matched this search' "$out")"
eq "no hits → no card block is printed"              "0" "$(/usr/bin/grep -c '^card ' <<<"$out" || true)"

echo "-- search: the refusals decided offline, each costing no traffic --"
kbc search
eq "no query → rc 2"                                 "2" "$rc"
eq "…names what the verb takes"                      "true" "$(has 'search requires a query' "$err")"
eq "…and issues no request"                          "0" "$(kb_stub_total)"
kbc search ""
eq "an EMPTY query → rc 2 (the unexpanded-variable class)" "2" "$rc"
eq "…and issues no request"                          "0" "$(kb_stub_total)"
# A whitespace-only term is not a narrow search: the server trims the q value, finds no token,
# and answers the WHOLE BOARD — which this verb would print as matches, every description
# included. That is the widest wrong answer available here, so it is refused before the wire.
kbc search '   '
eq "a whitespace-only query → rc 2"                  "2" "$rc"
eq "…says why (it would match every card)"           "true" "$(has 'matches every card' "$err")"
eq "…and issues no request"                          "0" "$(kb_stub_total)"
kbc search $'\v\f'
eq "a VT/FF-only query → rc 2 (kb_is_blank's set)"   "2" "$rc"
eq "…and issues no request"                          "0" "$(kb_stub_total)"
kbc search one two
eq "a second positional → rc 2"                      "2" "$rc"
eq "…and issues no request"                          "0" "$(kb_stub_total)"
kbc search x --column no-such-column
eq "an unknown --column → rc 2 through the shared resolver" "2" "$rc"
eq "…and issues no request"                          "0" "$(kb_stub_total)"

echo "-- search: --column / --type filter the match set and name their denominator --"
kbc search 'deploy hook' --column backlog
eq "--column → rc 0"                                 "0" "$rc"
eq "--column keeps the matching card"                "true" "$(has 'card 501' "$out")"
eq "--column drops the other one"                    "false" "$(has 'card 502' "$out")"
eq "--column names the denominator on stderr"        "true" "$(has 'search --column backlog: 1 of 2 cards matched by the query' "$err")"
kbc search 'deploy hook' --type fr
eq "--type resolves through the board's native id"   "true" "$(has 'card 501' "$out")"
eq "--type drops the untyped card"                   "false" "$(has 'card 502' "$out")"
# A filter that removes every match is a DIFFERENT answer from a query that matched nothing,
# and saying the first for the second sends a caller hunting the wrong thing.
kbc search 'deploy hook' --column in_progress --type fr
eq "filtered to nothing → rc 0"                      "0" "$rc"
eq "…says the query DID match, and the flags removed them" "true" \
   "$(has 'the query matched 2 card(s) on board 42, none of which passed the filter flags' "$out")"
eq "…and does not claim the board holds no match"    "false" "$(has 'no card on board 42 matched' "$out")"

echo "-- search --brief / --count: opt-in narrowings that do NOT move the default (card#7694) --"
# WHY THESE EXIST: on a large board a handful of hits is tens of KB of bodies, so a caller who
# cannot afford that falls back to `list` + a title match — which is structurally incapable of
# answering a body question and hands back a candidate set dressed as a derived population. Both
# flags are OPT-IN and the block form stays the default: a forgotten flag must cost too much
# output, never a silent truncation.
kbc search 'deploy hook' --brief
eq "--brief → rc 0"                                  "0" "$rc"
eq "--brief keeps every hit's header"                "true" "$(has 'card 501 · stage 48 · deploy hook card' "$out")"
eq "…including the second hit"                       "true" "$(has 'card 502 · stage 49 · other' "$out")"
eq "…and drops the body it would otherwise print"    "false" "$(has 'first line' "$out")"
eq "…the second body line too"                       "false" "$(has 'second line' "$out")"
eq "…so stdout is exactly one line per hit"          "2" "$(/usr/bin/grep -c '^card ' <<<"$out")"
eq "…with nothing else on stdout at all"             "2" "$(/usr/bin/grep -c . <<<"$out")"
eq "…and nothing on stderr"                          ""  "$err"
BRIEF_OUT="$out"
# The byte-identity promise, re-asserted THROUGH THE SHIPPED BIN and not only on the renderer:
# the unit leg proves the two jq forms agree, this one proves the verb wires --brief to the form
# that agrees. Same derivation as the unit leg (the block form's non-indented lines).
kbc search 'deploy hook'
FULL_HDRS=""
while IFS= read -r _l; do
    [[ "$_l" == "  "* ]] && continue
    FULL_HDRS+="$_l"$'\n'
done <<<"$out"
eq "control: the default form still prints the bodies (the flag changed the read, not the fixture)" \
   "true" "$(has '  second line' "$out")"
eq "--brief is BYTE-IDENTICAL to the default form's header lines" "${FULL_HDRS%$'\n'}" "$BRIEF_OUT"
unset BRIEF_OUT FULL_HDRS _l

# --brief suppresses BODIES, not the explicit zero lines: there are no headers to print, and a
# bare empty stdout would be indistinguishable from a read that failed — the property the prose
# arm exists for, which a projection flag must not quietly remove.
KBS_SCENARIO=empty kbc search 'nothing matches this' --brief
eq "--brief with no match → rc 0"                    "0" "$rc"
eq "…still says so in words, never a silent empty stdout" "true" \
   "$(has 'no card on board 42 matched this search' "$out")"

kbc search 'deploy hook' --count
eq "--count → rc 0"                                  "0" "$rc"
# ONE line, on STDOUT (the count IS the requested output), in the denominator's own words.
eq "--count prints the matched count and its denominator, and nothing else" \
   "kbcard: search: 2 of 2 cards matched by the query" "$out"
eq "…no card block is printed"                       "0" "$(/usr/bin/grep -c '^card ' <<<"$out" || true)"
eq "…and no body"                                    "false" "$(has 'first line' "$out")"
eq "…nothing on stderr (unfiltered: there is no denominator to add)" "" "$err"
# With a filter flag the stdout line is the SAME line the stderr denominator carries — one
# string with one owner, so the two streams can never quote different numbers.
kbc search 'deploy hook' --count --column backlog
eq "--count + --column: stdout carries the filtered denominator" \
   "kbcard: search --column backlog: 1 of 2 cards matched by the query" "$out"
eq "…and the stderr denominator is UNCHANGED (no existing caller's bytes moved)" "true" \
   "$(has 'kbcard: search --column backlog: 1 of 2 cards matched by the query' "$err")"
# The two ZERO answers stay distinguishable — which is the whole reason the prose lines exist —
# and `0 of 0` vs `0 of N` is how the count form says the same two things.
KBS_SCENARIO=empty kbc search 'nothing matches this' --count
eq "--count with no match at all → 0 of 0"           "kbcard: search: 0 of 0 cards matched by the query" "$out"
eq "…and does not ALSO print the prose line"         "false" "$(has 'no card on board 42 matched' "$out")"
kbc search 'deploy hook' --count --column in_progress --type fr
eq "--count filtered to nothing → 0 of 2, a different answer from 0 of 0" \
   "kbcard: search --column in_progress --type fr: 0 of 2 cards matched by the query" "$out"
eq "…and does not claim the board holds no match"    "false" "$(has 'no card on board 42 matched' "$out")"
# Neither flag touches WHICH cards matched: --brief + --column drops the same card the block
# form drops, so the flags compose rather than interacting.
kbc search 'deploy hook' --brief --column backlog
eq "--brief composes with --column: the filtered card is gone" "false" "$(has 'card 502' "$out")"
eq "…the kept one is still there"                    "true"  "$(has 'card 501' "$out")"
eq "…and the stderr denominator is unchanged"        "true"  \
   "$(has 'search --column backlog: 1 of 2 cards matched by the query' "$err")"

echo "-- search: --brief and --count TOGETHER are refused, before any request --"
# Refused rather than resolved for the caller: they answer different questions, and silently
# picking one would hand back a number where header lines were asked for.
kbc search 'deploy hook' --brief --count
eq "--brief --count → rc 2"                          "2" "$rc"
eq "…says they are different reads"                  "true" "$(has 'different reads' "$err")"
eq "…and issues NO request"                          "0" "$(kb_stub_total)"
eq "…with nothing on stdout"                         ""  "$out"
kbc search --count --brief 'deploy hook'
eq "…order-independent (--count first is the same refusal)" "2" "$rc"
eq "…and still issues no request"                    "0" "$(kb_stub_total)"
# THE REGRESSION GUARD: the DEFAULT is unmoved. Asserted last, after every flag has been
# exercised, because "the flags are opt-in" is the property the card turns on.
kbc search 'deploy hook'
eq "no flag → the block form, bodies and all"        "true" "$(has '  first line' "$out")"
eq "…still one block per matched card"               "2" "$(/usr/bin/grep -c '^card ' <<<"$out")"

echo "-- search: an INCOMPLETE read is a refusal, never a partial answer presented as whole --"
# THE mid-pagination case (card#6630): page 1 delivers a full 200 rows, page 2 fails. The
# paginator returns rc 2 and emits nothing; the verb must not print the 200 cards it does have.
KBS_SCENARIO=page2fail kbc search 'bulk'
eq "page 2 unreadable → rc 1"                        "1" "$rc"
eq "…NOT ONE card block reaches stdout"              "0" "$(/usr/bin/grep -c '^card ' <<<"$out" || true)"
eq "…stdout is empty entirely"                       ""  "$out"
eq "…the refusal names the paginator's rc"           "true" "$(has 'did not return a complete card list for this search (fetch rc=2)' "$err")"
eq "…and says it is refusing a partial answer"       "true" "$(has 'refusing to present a partial match set as a whole one' "$err")"
eq "…both pages really were attempted"               "2" "$(kb_stub_count_any '/tasks/search.json')"
# The other four paginator outcomes reach the same arm — this is the measurement behind the
# `rc 1,2,3,4,5` arity registered in tests/fetch-board-cards-caller-claims-selftest.sh.
KBS_SCENARIO=page1fail kbc search 'bulk'
eq "page 1 unreadable → rc 1"                        "1" "$rc"
eq "…naming fetch rc=1"                              "true" "$(has '(fetch rc=1)' "$err")"
eq "…with empty stdout"                              ""  "$out"
KBS_SCENARIO=pagecap BOARD_PAGE_CAP=1 kbc search 'bulk'
eq "the page cap → rc 1"                             "1" "$rc"
eq "…naming fetch rc=3"                              "true" "$(has '(fetch rc=3)' "$err")"
eq "…with empty stdout, though the paginator emitted its partial array" "" "$out"
KBS_SCENARIO=shortread kbc search 'bulk'
eq "a short read → rc 1"                             "1" "$rc"
eq "…naming fetch rc=4"                              "true" "$(has '(fetch rc=4)' "$err")"
eq "…with empty stdout"                              ""  "$out"

echo "-- search: an unencodable term is refused BEFORE any request (fetch rc 5) --"
# The one paginator rc only a search can reach. It is unreachable from any query string (a
# non-empty term always has a non-empty @uri), so the seam is a jq that fails exactly the
# `@uri` call and passes everything else through — see tests/_kb-jq-uri-fail-stub.sh.
cp "$HERE/_kb-jq-uri-fail-stub.sh" "$TMP/bin/jq"
chmod +x "$TMP/bin/jq"
kbc search 'deploy hook'
eq "an unencodable term → rc 1"                      "1" "$rc"
eq "…naming fetch rc=5"                              "true" "$(has '(fetch rc=5)' "$err")"
# The property that makes rc 5 worth its own rc: NOTHING was asked of the server. A dropped
# encode would instead have sent the bare board_id read — the whole board, answered as the
# match set.
eq "…and NO request was issued at all"               "0" "$(kb_stub_total)"
eq "…the paginator says why on stderr"               "true" "$(has 'could not be encoded' "$err")"
rm -f "$TMP/bin/jq"
# The control that says the stub, not the code, is what those three assertions measured.
kbc search 'deploy hook'
eq "control: with the real jq back, the same call is rc 0 again" "0" "$rc"
eq "control: …and issues its request"                "1" "$(kb_stub_total)"

unset -f kb_stub_route sq_url
unset KBS_SCENARIO KBS_FULL_PAGE KBS_HITS_BODY SR_MULTI KB_JQ_REAL

# ---------------------------------------------------------------------------
echo "== stages — the stage id → column name map, read out of the caller's OWN config (card#7694) =="
# THE GAP: `list` projects `stage` as a native numeric id, `--column` takes a name, and no verb
# read the map between them — so every consumer hardcoded or INFERRED it. Two seats got a
# confident wrong answer from that on one day: one inferred a stage id from the order of the
# --column enum, one filtered a board sweep on the wrong key and read `OPEN 0` over a real
# backlog, twice. Neither failure was an error; both were a plausible number.
#
# ⭐ THE PROPERTY THAT MAKES THIS AN EXPOSE AND NOT A SECOND MAP is asserted directly below:
# every row the verb emits is stage_name's own answer for that row's id.
#
# ⛔ WHAT THAT LEG DOES AND DOES NOT DISCRIMINATE, stated because it was MEASURED rather than
# assumed. Replacing the stage_name call with a local lowercase of the variable suffix reds
# NOTHING in this file — the two agree on every input a board env can hold, duplicate ids
# included, because both resolve through the same `${!KB_STAGE_@}` expansion and so pick the
# same alphabetically-first variable. The leg is therefore not a test of WHICH implementation
# the verb uses; it is a test that the verb's output still EQUALS the primitive's, which is the
# state a private copy leaves the moment either side moves. Its red was shown by moving
# stage_name (dropping its lowercasing) while a local copy stayed put — i.e. against the drift,
# not against the duplication. The duplication itself is a canon-#5 judgement, not a measurement,
# and `bin/kbcard`'s own header says so in those terms rather than claiming a behaviour split.

# The parent shell may still carry a KB_STAGE_* from a block above. The bin no longer reads it
# (kb_resolve_env clears the namespace before sourcing the board env, card#10858), but the legs
# below also call cmd_stages / stage_name IN-PROCESS, which read this shell — so scrub it.
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
export KB_BOARD_ID_SAVED="${KB_BOARD_ID:-}"
KB_BOARD_ID=42
# ⛔ KB_STAGE_ALPHA's ID IS THE LARGEST WHILE ITS NAME SORTS FIRST, AND THAT IS THE WHOLE POINT
# OF IT (card#9173). Before it, every fixture id ascended in the same order as its name, so the
# `rows are sorted by name` leg below was TRUE OF THE UNSORTED OUTPUT TOO and passed over a
# `cmd_stages` with `sort_by(.name)` deleted — measured, rc 0, that leg printing `ok`.
#
# ⭐ AND THE MECHANISM IS NOT THE ONE A READER WOULD GUESS, which is why the hole survived a
# review that looked at the env. It is NOT that bash hands back `${!KB_STAGE_@}` in name order
# (it does — `KB_STAGE_ALPHA KB_STAGE_ZEBRA` — but that is not what decides the output). It is
# `unique_by(.id)` on the emit line: jq's `unique_by` SORTS BY ITS KEY, so the rows reach
# `sort_by(.name)` already in ID order, and with `sort_by(.name)` removed that id order is what
# ships. Proven in isolation: `[{id:20,name:"alpha"},{id:10,name:"zebra"}] | unique_by(.id)`
# yields `["zebra","alpha"]`. So a discriminating fixture needs its IDS to disagree with its
# NAMES — an env-ordering argument cannot supply one. Before re-running that mutation to see
# this leg red: do it detached, with the restore in the same script, and assert the tree clean
# afterwards — `kbcard-contract-selftest.sh`'s header says why the interactive shape is
# unsafe on an agent seat.
export KB_STAGE_BACKLOG=48 KB_STAGE_IN_PROGRESS=49 KB_STAGE_TESTING=77 KB_STAGE_ALPHA=90
ST_ROWS="$(cmd_stages)"
eq "stages: emits a JSON array"                      "array" "$(jq -r 'type' <<<"$ST_ROWS")"
eq "stages: one row per mapped stage"                "4"     "$(jq 'length' <<<"$ST_ROWS")"
# ⭐ THE DISTINCT KEY SETS ACROSS EVERY ROW, not `.[0] | keys`. `ST_ROWS` holds four rows and
# this read spanned one of them, so a key emitted on any row but the first satisfied it — the
# exact spelling card#9173 fixed twice elsewhere, surviving here in the file that claimed to
# have audited itself. `unique` collapsing to a single member IS the "and nothing else" claim
# and the "every row" claim at once: a second distinct shape makes it two members.
eq "stages: EVERY row is {id, name} and nothing else" '[["id","name"]]' \
   "$(jq -c '[.[] | keys] | unique' <<<"$ST_ROWS")"
eq "stages: the id is a NUMBER, so it joins list's stage projection without a cast" "number" \
   "$(jq -r '.[0].id | type' <<<"$ST_ROWS")"
eq "stages: a board's OWN taxonomy resolves, not only names kbcard spells" "77" \
   "$(jq -r '.[] | select(.name == "testing") | .id' <<<"$ST_ROWS")"
eq "stages: a multi-word suffix keeps its underscores" "in_progress" \
   "$(jq -r '.[] | select(.id == 49) | .name' <<<"$ST_ROWS")"
# NO ORDINAL. Nothing this read can see carries the board's column ORDER, so a `position`/
# `ordinal` key would be a plausible-looking sequence with no source — the exact defect the
# card names, minted by the fix for it.
eq "stages: NO ordinal key is invented on any row" "true" \
   "$(jq -r 'map(has("ordinal") or has("position") or has("order")) | any | not' <<<"$ST_ROWS")"
# Rows come out sorted by NAME — deterministic, and visibly not a board order.
eq "stages: rows are sorted by name" "true" \
   "$(jq -r '. == (. | sort_by(.name))' <<<"$ST_ROWS")"
# …and the WITNESS that makes the leg above capable of failing, the same discipline as the reuse
# loop's below. Without it the assertion is satisfied by ANY order the fixture happens to produce,
# which is exactly how it passed with `sort_by(.name)` deleted. It asserts a property of the
# FIXTURE, not of the verb, so it stays true under that mutation and reds only if a later edit
# makes the ids ascend with the names again.
eq "  …over a fixture that can answer NO (its id order disagrees with its name order)" "false" \
   "$(jq -r '[.[].id] == ([.[].id] | sort)' <<<"$(jq -c 'sort_by(.name)' <<<"$ST_ROWS")")"

# ⭐ THE REUSE LEG. Every row must BE stage_name's answer, checked row by row against the
# primitive itself rather than against a re-typed expectation.
ST_BAD=""
while IFS=$'\t' read -r _id _nm; do
    [[ -n "$_id" ]] || continue
    [[ "$(stage_name "$_id")" == "$_nm" ]] || ST_BAD+="$_id=$_nm "
done < <(jq -r '.[] | "\(.id)\t\(.name)"' <<<"$ST_ROWS")
eq "stages: EVERY row is stage_name's own answer for its id (no second map)" "" "$ST_BAD"
eq "  …over a non-empty set of rows (witness: the loop had work to do)" "false" \
   "$([[ "$(jq 'length' <<<"$ST_ROWS")" -eq 0 ]] && echo true || echo false)"

# A duplicated id is ONE row, resolving to the one name stage_name returns for it — the case a
# hand-rolled lowercase of the variable suffix would print twice, under two different names.
export KB_STAGE_ALIAS_OF_BACKLOG=48
ST_DUP="$(cmd_stages)"
eq "stages: a duplicated id yields ONE row"          "1" \
   "$(jq '[.[] | select(.id == 48)] | length' <<<"$ST_DUP")"
eq "  …under the name stage_name resolves it to"     "$(stage_name 48)" \
   "$(jq -r '.[] | select(.id == 48) | .name' <<<"$ST_DUP")"
unset KB_STAGE_ALIAS_OF_BACKLOG

# A value that is not a native stage id is NAMED rather than dropped or emitted as a string: a
# row typed differently from the rest is a join that silently misses.
export KB_STAGE_JUNK="not-an-id"
ST_ERR="$(cmd_stages 2>&1 >/dev/null)"
ST_ROWS2="$(cmd_stages 2>/dev/null)"
eq "stages: a non-numeric KB_STAGE_* value is reported on stderr" "true" \
   "$(has "KB_STAGE_JUNK='not-an-id' is not a native stage id" "$ST_ERR")"
eq "  …and does not appear on stdout in any form"    "false" "$(has 'not-an-id' "$ST_ROWS2")"
eq "  …while the usable rows are still emitted"      "4" "$(jq 'length' <<<"$ST_ROWS2")"
unset KB_STAGE_JUNK
# `000` IS that case on a real box, not a synthetic one: it is what
# examples/kanban-board.env.example ships as the not-yet-configured placeholder, and it is not a
# stage id — a card written to stage `000` is not in any column, and `list --column` already
# dies on it. Reported, never listed as though it mapped something.
export KB_STAGE_UNCONFIGURED=000
ST_ERR="$(cmd_stages 2>&1 >/dev/null)"
eq "stages: the shipped 000 template placeholder is reported, not listed" "true" \
   "$(has "KB_STAGE_UNCONFIGURED='000' is not a native stage id" "$ST_ERR")"
eq "  …and the message names it as the template placeholder" "true" \
   "$(has 'not-yet-configured placeholder' "$ST_ERR")"
eq "  …so the row count is unchanged"                "4" "$(cmd_stages 2>/dev/null | jq 'length')"
unset KB_STAGE_UNCONFIGURED
# An EMPTY-valued var maps nothing (stage_name can never return it), so it is not a row either.
export KB_STAGE_UNSET_ON_THIS_BOARD=""
eq "stages: an empty-valued KB_STAGE_* is not a row" "4" "$(cmd_stages | jq 'length')"
unset KB_STAGE_UNSET_ON_THIS_BOARD

# rc 1, never `[]`: an empty array reads as "this board has no columns", and a board with no
# columns is not addressable by this tool at all — every --column would refuse.
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
rc=0; out="$(cmd_stages 2>/dev/null)" || rc=$?
err="$(cmd_stages 2>&1 >/dev/null || true)"
eq "  …and the LOCAL-NAMES declaration is NOT emitted (there are no rows to declare)" "false" \
   "$(has 'NAMES ARE LOCAL' "$err")"
eq "stages: a board env mapping NO stage → rc 1"     "1" "$rc"
eq "  …with nothing on stdout (never an empty array)" "" "$out"
eq "  …and says it is a board-env gap, not a board with no columns" "true" \
   "$(has 'that is a board-env gap' "$err")"
rc=0; cmd_stages --column backlog >/dev/null 2>&1 || rc=$?
eq "stages: takes no arguments → rc 2"               "2" "$rc"
KB_BOARD_ID="$KB_BOARD_ID_SAVED"; unset KB_BOARD_ID_SAVED ST_ROWS ST_ROWS2 ST_DUP ST_BAD ST_ERR _id _nm

# --- process-level: the verb through the real bin, and the --board selection ----
_fresh_home
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_SHIPPED_TO_DEV=51'
kb_stub_board_config other 99 'export KB_STAGE_BACKLOG=800' 'export KB_STAGE_TRIAGE=801'
kb_stub_install
kb_stub_route() { printf '500\n{"message":"stages must not reach the wire"}'; }
export -f kb_stub_route

kbc stages
eq "stages: through the bin → rc 0"                  "0" "$rc"
eq "stages: NO request is issued — it is a read of local config" "0" "$(kb_stub_total)"
eq "stages: the board env's own pairs come back"     '[{"id":48,"name":"backlog"},{"id":51,"name":"shipped_to_dev"}]' \
   "$(jq -c . <<<"$out")"
# ⭐ THE PROVENANCE LINE (rt#442). This assertion REPLACED an `err == ""` leg, which certified
# whatever happened to replace it: the verb prints local config in the shape of a board read, a
# consumer piping the JSON never opens the help that says so, and a seat wrote a board-resolved
# sprint filter in these local names. So the declaration is asserted by CONTENT, on the one
# channel a piping consumer still sees.
eq "stages: stderr DECLARES the names are local, not a board read" "true" \
   "$(has 'NAMES ARE LOCAL' "$err")"
eq "  …naming KB_STAGE_* as where they come from"    "true" "$(has 'KB_STAGE_' "$err")"
eq "  …and the board whose env was read"             "true" "$(has 'board 42' "$err")"
eq "  …and that nothing was requested"               "true" "$(has 'no request was issued' "$err")"
# ⛔ AND NOTHING ELSE RIDES IT. The legs above are PRESENCE assertions, and a presence-only
# assertion certifies whatever arrives alongside it — the inverse of the absence-only leg they
# replaced. A later debug echo, or a helper's warning leaking through, would red nothing on the
# one channel this declaration's entire value now rides. Asserted as a LINE COUNT so the leg
# fails on an addition rather than on a rewording of the line itself.
eq "  …and it is the ONLY line on the success path's stderr" "1" "$(grep -c . <<<"$err")"
eq "  …while STDOUT is unchanged — the declaration is not a row key, on ANY row" '[["id","name"]]' \
   "$(jq -c '[.[] | keys] | unique' <<<"$out")"
eq "  …and no part of it leaks onto stdout"          "false" "$(has 'NAMES ARE LOCAL' "$out")"
# --board actually selects WHICH env is read — the ids are per-install, which is the whole
# argument for reading them at run time, so a verb that ignored --board would be worse than
# useless. Asserted as a DIFFERENT answer, not merely a non-empty one.
kbc --board other stages
eq "--board other: rc 0"                             "0" "$rc"
eq "--board other: a different install's ids, read from that board's env" \
   '[{"id":800,"name":"backlog"},{"id":801,"name":"triage"}]' "$(jq -c . <<<"$out")"
eq "--board other: still no request"                 "0" "$(kb_stub_total)"
kbc stages --column backlog
eq "stages with an argument → rc 2 through the bin"  "2" "$rc"
eq "…names the global --board flag as the selector"  "true" "$(has 'select the board with the global --board flag' "$err")"
eq "…and issues no request"                          "0" "$(kb_stub_total)"
# The verb is REACHABLE: an unknown command is still rc 2, so the leg above is not passing
# because `stages` fell through to the unknown-command arm.
kbc stagez
eq "control: an unknown verb is still refused"       "2" "$rc"
eq "control: …in the unknown-command words, which the stages verb never took" "true" \
   "$(has "unknown command 'stagez'" "$err")"

unset -f kb_stub_route

# ---------------------------------------------------------------------------
echo "== --column resolves EVERY column the board env declares, through stages' own derivation (card#10858) =="
# THE DEFECT: `stages` enumerated the KB_STAGE_* variables while `stage_id` — the resolver every
# --column goes through — was a fixed case list of names. A board env declaring
# KB_STAGE_DONE therefore LISTED `done` and refused `--column done` as an unknown column. The
# legs below pin the resolution, the refusal that must survive it, and the agreement itself.
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
export KB_STAGE_BACKLOG=48 KB_STAGE_WONT_DO=60 KB_STAGE_DONE=112 KB_STAGE_TESTING=77
rc=0; out="$(stage_id "done" 2>/dev/null)" || rc=$?
eq "stage_id: a declared KB_STAGE_DONE resolves --column done → rc 0" "0" "$rc"
eq "  …to that variable's own id"                    "112" "$out"
eq "stage_id: a board's own taxonomy resolves too (KB_STAGE_TESTING)" "77" "$(stage_id testing 2>/dev/null || true)"
eq "stage_id: an existing name still resolves as before" "60" "$(stage_id wont_do)"

rc=0; out="$(stage_id review_later 2>"$TMP/e")" || rc=$?
eq "stage_id: an UNDECLARED column is still refused → rc 2" "2" "$rc"
eq "  …with nothing on stdout"                        "" "$out"
eq "  …in the 'is not defined on this board' words the dispatch hook relays" "true" \
   "$(has "column 'review_later' is not defined on this board" "$(cat "$TMP/e")")"
eq "  …pointing at the verb that lists what IS declared" "true" "$(has 'kbcard stages' "$(cat "$TMP/e")")"
# The accepted spelling is exactly the one `stages` prints — the lowercased suffix — so the
# upper-case and hyphenated spellings stay refused, as they were under the fixed list.
rc=0; stage_id DONE >/dev/null 2>&1 || rc=$?
eq "stage_id: the variable's own spelling (DONE) is NOT a column name → rc 2" "2" "$rc"
rc=0; stage_id wont-do >/dev/null 2>&1 || rc=$?
eq "stage_id: a hyphenated spelling is NOT a column name → rc 2" "2" "$rc"
export KB_STAGE_HELD=""
rc=0; stage_id held >/dev/null 2>"$TMP/e" || rc=$?
eq "stage_id: a DECLARED-BUT-EMPTY variable is refused → rc 2" "2" "$rc"
eq "  …as not defined on this board"                  "true" \
   "$(has "column 'held' is not defined on this board" "$(cat "$TMP/e")")"
unset KB_STAGE_HELD

# ⭐ THE AGREEMENT, both directions, over one env. Every row `stages` prints must resolve back to
# its own id through stage_id, and every name stage_id accepts must be a row. A fixed list in
# either reader reds the first loop on `done` / `testing`.
KB_BOARD_ID_SAVED="${KB_BOARD_ID:-}"; KB_BOARD_ID=42
AG_ROWS="$(cmd_stages 2>/dev/null)"
AG_BAD=""
while IFS=$'\t' read -r _id _nm; do
    [[ -n "$_id" ]] || continue
    [[ "$(stage_id "$_nm" 2>/dev/null || true)" == "$_id" ]] || AG_BAD+="$_nm "
done < <(jq -r '.[] | "\(.id)\t\(.name)"' <<<"$AG_ROWS")
eq "agreement: EVERY column stages lists is accepted by --column, at the same id" "" "$AG_BAD"
eq "  …over the four declared columns (witness: the loop had work to do)" "4" "$(jq 'length' <<<"$AG_ROWS")"
eq "  …including done" "112" "$(jq -r '.[] | select(.name == "done") | .id' <<<"$AG_ROWS")"
AG_BAD=""
for _nm in backlog prioritized in_progress in_review held shipped_to_dev released_to_main wont_do "done" testing triage; do
    if _sid="$(stage_id "$_nm" 2>/dev/null)"; then
        [[ "$(jq -r --arg n "$_nm" '.[] | select(.name == $n) | .id' <<<"$AG_ROWS")" == "$_sid" ]] || AG_BAD+="$_nm "
    elif [[ -n "$(jq -r --arg n "$_nm" '.[] | select(.name == $n) | .id' <<<"$AG_ROWS")" ]]; then
        AG_BAD+="$_nm "
    fi
done
eq "agreement: a probed name is accepted by --column IFF stages lists it" "" "$AG_BAD"
# A CASE-ONLY collision: two variables fold to one column name, and --column can reach only one
# of them. stages must not print a row --column cannot address, and must say why it left it out.
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
export KB_STAGE_DONE=112 KB_STAGE_Done=113
AG_ROWS="$(cmd_stages 2>"$TMP/e")"
eq "case-only collision: stages lists ONE done row, at the id --column done resolves" \
   "$(stage_id "done" 2>/dev/null)" "$(jq -r '[.[] | select(.name == "done") | .id] | join(",")' <<<"$AG_ROWS")"
eq "  …the witness: the two variables really do hold different ids" "112|113" "$KB_STAGE_DONE|$KB_STAGE_Done"
eq "  …and names the collision on stderr"               "true" "$(has "both name column 'done'" "$(cat "$TMP/e")")"
KB_BOARD_ID="$KB_BOARD_ID_SAVED"; unset KB_BOARD_ID_SAVED AG_ROWS AG_BAD _id _nm _sid
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}

# A lookup that matches the FIRST of many columns says nothing on stderr. Where SIGPIPE is ignored, as
# under a service manager or a CI runner, a lookup that stops reading there leaves the lister to print
# "write error: Broken pipe". The later names add up to more than a pipe holds, so the lister cannot
# finish before the lookup has its match.
_long="$(printf 'X%.0s' {1..20000})"
export KB_STAGE_A=100
for _i in 1 2 3; do printf -v "KB_STAGE_B${_i}_$_long" '%s' "20$_i"; done
eq "witness: the later columns are more than a pipe's 64 KiB" "true" \
   "$( (( $(_kbc_stage_columns | tail -n +2 | wc -c) > 65536 )) && echo true || echo false)"
eq "stage_id: the first column matches, SIGPIPE ignored → its id, and no other line" "100" \
   "$(trap '' PIPE; stage_id a 2>&1)"
eq "stage_name: the same → the column's name, and no other line" "a" "$(trap '' PIPE; stage_name 100 2>&1)"
# shellcheck disable=SC2086
unset _long _i ${!KB_STAGE_@}
export KB_STAGE_A=100 KB_STAGE_B=100
eq "stage_name: an id that two columns hold → the first column's name" "a" "$(stage_name 100)"
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
rc=0; out="$(stage_id "" 2>&1)" || rc=$?
eq "stage_id: a board env with no column at all → rc 2" "2" "$rc"
eq "  …with the refusal as its one line" "1|true" "$(grep -c . <<<"$out")|$(has 'is not defined on this board' "$out")"
rc=0; out="$(stage_name "" 2>&1)" || rc=$?
eq "stage_name: the same → rc 1, and nothing printed" "1|" "$rc|$out"

# --- process-level: every verb that takes a --column, through the real bin ----
_fresh_home
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_DONE=112' 'export KB_TYPE_FR=7'
kb_stub_install
DC_CARD='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":[]}}'
DC_LIST='{"data":[{"id":505,"name":"probe","workflow_stage_id":112,"board_id":42,"tags":[]},{"id":506,"name":"other","workflow_stage_id":48,"board_id":42,"tags":[]}]}'
export DC_CARD DC_LIST
# Writes echo the stage the request asked for, as the server's persisted model does.
kb_stub_route() {
    local method="$1" url="$2" body="${3:-}" st
    case "$method $url" in
        "GET "*/tasks/search.json*) printf '200\n%s' "$DC_LIST" ;;
        "PATCH "*/tasks/*.json|"POST "*/tasks.json)
            st="$(jq -r '.workflow_stage_id // .task.workflow_stage_id // 48' <<<"$body" 2>/dev/null || echo 48)"
            printf '200\n%s' "$(jq -c --argjson st "$st" '.data.workflow_stage_id = $st' <<<"$DC_CARD")" ;;
        "GET "*/tasks/*.json*) printf '200\n%s' "$DC_CARD" ;;
        *) printf '500\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route

kbc move --task 505 --column "done"
eq "move --column done → rc 0"                        "0" "$rc"
eq "  …the PATCH carries KB_STAGE_DONE's id"          "112" \
   "$(kb_stub_bodies PATCH '/tasks/505.json' | jq -r '.workflow_stage_id // .task.workflow_stage_id' | tail -1)"
kbc patch --task 505 --column "done"
eq "patch --column done → rc 0"                       "0" "$rc"
eq "  …the PATCH carries KB_STAGE_DONE's id"          "112" \
   "$(kb_stub_bodies PATCH '/tasks/505.json' | jq -r '.workflow_stage_id // .task.workflow_stage_id' | tail -1)"
kbc create-card --type fr --name probe --column "done"
eq "create-card --column done → rc 0"                 "0" "$rc"
eq "  …the POST births the card in KB_STAGE_DONE's id" "112" \
   "$(kb_stub_bodies POST '/tasks.json' | jq -r '.workflow_stage_id // .task.workflow_stage_id' | tail -1)"
kbc list --column "done"
eq "list --column done → rc 0"                        "0" "$rc"
eq "  …and filters to the done column's cards"        "[505]" "$(jq -c 'map(.id)' <<<"$out")"
kbc search probe --column "done"
eq "search --column done → rc 0"                      "0" "$rc"

# The refusal survives at the process level too, and before any request.
kbc move --task 505 --column triage
eq "move --column <undeclared> → rc 2"                "2" "$rc"
eq "  …issuing no request"                            "0" "$(kb_stub_total)"
eq "  …named as not defined on this board"            "true" "$(has "column 'triage' is not defined on this board" "$err")"
kbc list --column triage
eq "list --column <undeclared> → non-zero"            "true" "$([[ "$rc" -ne 0 ]] && echo true || echo false)"
eq "  …named as not defined on this board"            "true" "$(has "column 'triage' is not defined on this board" "$err")"
# stages and move, run through the bin over the SAME env, agree on done.
kbc stages
eq "stages over the same env lists done at the id move wrote" "112" \
   "$(jq -r '.[] | select(.name == "done") | .id' <<<"$out")"

# ⛔ THE COLUMN SET IS THE BOARD ENV'S, NOT THE PROCESS'S. Every leg above scrubs ${!KB_STAGE_@}
# first, so none could see a caller shell that EXPORTED keys from another board's env — which is
# what an operator shell that sourced one board env and then ran `--board <other>` carries. Those
# keys are exported here, the board env declares none of them, and each must be refused or ignored.
export KB_STAGE_HELD=999 KB_TYPE_BUG=998 KB_TYPING_MODE=tags KB_USER_GHOST=31
kbc move --task 505 --column held
eq "move --column <exported by the CALLER, not declared by the board env> → rc 2" "2" "$rc"
eq "  …issuing no request"                            "0" "$(kb_stub_total)"
eq "  …named as not defined on this board"            "true" "$(has "column 'held' is not defined on this board" "$err")"
kbc stages
eq "stages does not list a caller-exported column"    "" "$(jq -r '.[] | select(.name == "held" or .id == 999) | .id' <<<"$out")"
kbc create-card --type fr --name probe --column backlog
eq "create-card --type fr → rc 0"                     "0" "$rc"
eq "  …writes the board env's native type, not the caller's KB_TYPING_MODE=tags" "7" \
   "$(kb_stub_bodies POST '/tasks.json' | jq -r '.card_type_id // .task.card_type_id // "none"' | tail -1)"
unset KB_TYPING_MODE   # so the next leg cannot pass through tag mode rather than the missing alias
kbc create-card --type bug --name probe --column backlog
eq "create-card --type bug (caller-exported KB_TYPE_BUG only) → rc 0" "0" "$rc"
eq "  …writes NO card type from the caller's shell"  "none" \
   "$(kb_stub_bodies POST '/tasks.json' | jq -r '.card_type_id // .task.card_type_id // "none"' | tail -1)"
kbc patch --task 505 --assign ghost
eq "patch --assign <a seat only the CALLER exported> → rc 2" "2" "$rc"
eq "  …writing nothing"                               "" "$(kb_stub_bodies PATCH '/tasks/505.json')"
unset KB_STAGE_HELD KB_TYPE_BUG KB_TYPING_MODE KB_USER_GHOST
unset -f kb_stub_route
unset DC_CARD DC_LIST

# ---------------------------------------------------------------------------
echo "== unlink — the removal is the READ-BACK, never the status (card#8545) =="
# THE GAP: `link` shipped without its inverse, so a mislinked relation was PERMANENT with the
# shipped toolkit — the reported case is a `blocks` link that cannot be discharged by the work
# it blocks, which makes every gate count derived from links wrong by one, forever.
#
# ⭐ THE PROPERTY UNDER TEST, and the reason a `204` fixture is not enough on its own: a
# DELETE that answers 204 is the SERVER'S CLAIM, and this verb's whole contract is that it
# reports a removal only when it has READ the link's absence back — on BOTH ends, because a
# cross-board link projects onto both boards and one end is half a measurement. Every leg
# below is therefore paired with the request log, which nothing under test can truncate: a
# refusal that says the right words while still issuing the DELETE is the failure this file
# exists to catch, and only the log can tell the two apart.
#
# ⛔ THE FIXTURE'S SHARPEST EDGE, and it is a claim this section RESTS on rather than tests: a
# `linked_tasks` entry's `id` is the OTHER TASK and the link id is `task_link_id`. Every leg below
# measures the TOOL against a fixture built to that claim, never the claim against the API — so
# what state the claim is in is load-bearing here and is NOT restated here. `bin/kbcard`'s `unlink`
# header is the one place that says what has been measured and what has not; card#8545 owns the
# measurements and the run still owed. Read it there and do not re-derive the condition from this
# comment. Taking the claim as given: both are integers, both address real rows, and a tool reading
# the wrong one DELETEs a link belonging to some other pair of cards — which 204s, and reads back
# as gone from the card that was never linked by it. The entries below carry the two as DIFFERENT
# numbers (task 506, link 9) precisely so that confusion cannot pass, and the leg that names
# 506 as a `--link-id` is what holds it.
_fresh_home
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48'
kb_stub_board_config other 77 'export KB_STAGE_BACKLOG=48'
kb_stub_install

# u_card <card-id> <linked_tasks-array-json> <truncated:true|false> — a task-detail body in the
# shape the live API returns, counts derived from the array so the fixture cannot state a count
# its own list contradicts.
u_card() {
    jq -nc --argjson id "$1" --argjson l "$2" --argjson t "$3" '{data: {
        id: $id, name: "probe", workflow_stage_id: 48, board_id: 42,
        linked_tasks: $l,
        linked_tasks_count: {outgoing: ($l | map(select(.direction == "outgoing")) | length),
                             incoming: ($l | map(select(.direction == "incoming")) | length)},
        linked_tasks_truncated: $t}}'
}
# link 9: card 505 --blocks--> card 506, seen from 505 (outgoing) and its mirror seen from 505
# as the TO end (incoming, i.e. 506 --blocks--> 505). Link 12 is a SECOND link over the same
# pair and relation — the ambiguity the --from/--to/--relation form must refuse to guess at.
U_OUT9='{"id":506,"board_id":42,"name":"the other card","relation_type":"blocks","direction":"outgoing","created_at":"2026-09-01T00:00:00+00:00","task_link_id":9}'
U_IN9='{"id":506,"board_id":42,"name":"the other card","relation_type":"blocks","direction":"incoming","created_at":"2026-09-01T00:00:00+00:00","task_link_id":9}'
U_OUT12='{"id":506,"board_id":42,"name":"the other card","relation_type":"blocks","direction":"outgoing","created_at":"2026-09-01T00:00:00+00:00","task_link_id":12}'
U_FROM_PRE="$(u_card 505 "[$U_OUT9]" false)"
U_FROM_POST="$(u_card 505 '[]' false)"
U_TO="$(u_card 506 '[]' false)"
export U_OUT9 U_IN9 U_OUT12 U_FROM_PRE U_FROM_POST U_TO

# ROUTE_N is what separates the PRE-witness read of the from-card from the POST-witness one:
# they are the same method and the same URL, and the whole verb is the difference between
# them. Every knob defaults to the happy path so exactly one thing is failed per leg.
kb_stub_route() {
    local method="$1" url="$2" route_n="$4"
    case "$method $url" in
        # U_DEL_ECHO=1: the body ECHOES the bearer this request carried — $BEARER is the stub's
        # own parse of the `-H @-` header (tests/_kb-api-stub-curl.sh), in scope here because
        # the stub calls this route in its own shell (card#9777).
        "DELETE "*/task_links/*)    if [[ -n "${U_DEL_ECHO:-}" ]]; then
                                        printf '%s\n%s' "${U_DEL_HTTP:-204}" "{\"message\":\"debug\",\"authorization\":\"Bearer $BEARER\"}"
                                    else
                                        printf '%s\n%s' "${U_DEL_HTTP:-204}" "${U_DEL_BODY:-}"
                                    fi ;;
        "GET "*/tasks/search.json*) printf '200\n{"data":[{"id":505,"name":"probe"}]}' ;;
        "GET "*/tasks/505.json)     if [[ "$route_n" == 1 ]]; then
                                        printf '%s\n%s' "${U_PRE_HTTP:-200}" "$U_FROM_PRE"
                                    else
                                        printf '%s\n%s' "${U_POST_HTTP:-200}" "$U_FROM_POST"
                                    fi ;;
        "GET "*/tasks/506.json)     printf '%s\n%s' "${U_TO_HTTP:-200}" "$U_TO" ;;
    esac
}
export -f kb_stub_route

echo "-- unlink --link-id: the happy path, and what it had to READ to say so --"
kbc unlink --link-id 9 --on 505
eq "unlink: a witnessed link, a 204 and an absent re-read on both ends → rc 0" "0" "$rc"
eq "unlink: stdout is the removed link, in the same three keys \`link\` POSTs" \
   '{"task_link_id":9,"from_task_id":505,"to_task_id":506,"relation_type":"blocks"}' "$(jq -c . <<<"$out")"
eq "unlink: exactly ONE DELETE, addressed by task_link_id" "1" "$(kb_stub_count DELETE '/task_links/9.json')"
eq "unlink: …and no other link was touched at all"         "1" "$(kb_stub_count_any '/task_links/')"
eq "unlink: the from-card is read TWICE — once to witness, once to prove" "2" \
   "$(kb_stub_count GET '/tasks/505.json')"
eq "unlink: the TO end is read as well — one end is half a measurement" "1" \
   "$(kb_stub_count GET '/tasks/506.json')"
eq "unlink: four requests and no more (two witnesses, one delete, one far end)" "4" "$(kb_stub_total)"
eq "unlink: the success line says the proof was taken on both ends" "true" \
   "$(has 'is GONE — re-read on BOTH ends' "$err")"

echo "-- ⭐ THE LOAD-BEARING LEG: a 204 alone is NEVER the removal --"
# The server says success and the link is still on the card. There is no reading of the HTTP
# response that can detect this — only the read-back can — which is why this is the leg the
# mutant in the PR body is run against.
U_FROM_POST="$(u_card 505 "[$U_OUT9]" false)" kbc unlink --link-id 9 --on 505
eq "unlink: 204 + the link STILL on the from-card → rc 1, not success" "1" "$rc"
eq "unlink: …and nothing on stdout that could be mistaken for a removal" "" "$out"
eq "unlink: …named as a hard failure, not a warning"        "true" "$(has 'HARD FAILURE' "$err")"
eq "unlink: …naming the card it is still on"                "true" "$(has 'STILL on card 505' "$err")"
eq "unlink: …saying outright that the status is not the removal" "true" \
   "$(has 'The status is not the removal; the read-back is' "$err")"
eq "unlink: …and printing the card's OWN entry as the evidence" "true" \
   "$(has '"task_link_id":9' "$err")"
eq "unlink: control — the DELETE really was issued on this leg" "1" \
   "$(kb_stub_count DELETE '/task_links/9.json')"
# The FAR end is the half a single-end check would miss: the from-card is clean and the link
# survives on the to-card. A verb that stopped at the near end reports this as a success.
U_TO="$(u_card 506 "[$U_IN9]" false)" kbc unlink --link-id 9 --on 505
eq "unlink: 204 + the link still on the TO end → rc 1"      "1" "$rc"
eq "unlink: …naming the far card, not the near one"         "true" "$(has 'STILL on card 506' "$err")"
eq "unlink: …and nothing on stdout"                         "" "$out"

echo "-- a re-read that came back TRUNCATED is UNMEASURED, which is not a success --"
U_TO="$(u_card 506 '[]' true)" kbc unlink --link-id 9 --on 505
eq "unlink: a truncated post-witness → rc 1"                "1" "$rc"
eq "unlink: …says the list was TRUNCATED"                   "true" "$(has 'TRUNCATED' "$err")"
eq "unlink: …and calls the absence UNMEASURED by name"      "true" \
   "$(has 'ABSENCE of link 9 there is UNMEASURED' "$err")"
eq "unlink: …explicitly not a success"                      "true" "$(has 'which is not a success' "$err")"
eq "unlink: …and prints no removal object"                  "" "$out"

echo "-- an end that cannot be RE-READ is UNVERIFIED at that end, and the other is still read --"
U_TO_HTTP=500 kbc unlink --link-id 9 --on 505
eq "unlink: an unreadable far end → rc 1"                   "1" "$rc"
eq "unlink: …named as unverified rather than assumed gone"  "true" \
   "$(has 'the removal is UNVERIFIED at that end' "$err")"
eq "unlink: …and the NEAR end was still proven (both ends, always)" "2" \
   "$(kb_stub_count GET '/tasks/505.json')"
eq "unlink: …with nothing on stdout"                        "" "$out"
# ⭐ THE CROSS-BOARD CASE THE USAGE BLOCK NAMES, and the verb's motivating one: the far board
# refuses THIS board's token on the RE-READ — a policy status, not a transport fault, and on a
# request made AFTER the DELETE was already answered. It must land as a statement about the
# MEASUREMENT (unverified at that end) and never as the 401/403 arm's "the link is UNCHANGED",
# which would be false: the DELETE went out.
U_TO_HTTP=403 kbc unlink --link-id 9 --on 505
eq "unlink: a far end this token may not READ → rc 1"       "1" "$rc"
eq "unlink: …named UNVERIFIED at that end"                  "true" \
   "$(has 'the removal is UNVERIFIED at that end' "$err")"
eq "unlink: …and NOT as the DELETE's policy arm, which claims the link is unchanged" "false" \
   "$(has 'The link is UNCHANGED' "$err")"
eq "unlink: …with the DELETE already issued — which is why it is unverified, not undone" "1" \
   "$(kb_stub_count DELETE '/task_links/9.json')"
eq "unlink: …and nothing on stdout"                         "" "$out"

echo "-- nothing is deleted that was not first READ --"
kbc unlink --link-id 12 --on 505
eq "unlink: an id that is not on the named card → rc 2"     "2" "$rc"
eq "unlink: …naming the card AND the id"                    "true" \
   "$(has 'link 12 is not among card 505' "$err")"
eq "unlink: ⭐ …and issuing NO DELETE AT ALL"               "0" "$(kb_stub_count_any '/task_links/')"
# ⭐ The `id`-vs-`task_link_id` leg. 506 is the OTHER TASK's id, sitting right there in the
# same entry; a tool reading `id` as the link id would find a match here and DELETE link 506.
kbc unlink --link-id 506 --on 505
eq "unlink: the other TASK's id is not the LINK's id → rc 2" "2" "$rc"
eq "unlink: …and no DELETE was addressed to it"             "0" "$(kb_stub_count_any '/task_links/')"
# A truncated PRE-witness cannot say the link is absent — only that it was not in what came
# back. That is a different sentence from "it is not there", and a different one from a match.
U_FROM_PRE="$(u_card 505 '[]' true)" kbc unlink --link-id 9 --on 505
eq "unlink: a truncated pre-witness with no match → rc 2"   "2" "$rc"
eq "unlink: …says UNMEASURED, not 'not on this card'"       "true" "$(has 'is UNMEASURED' "$err")"
eq "unlink: …and does not claim the link is absent"         "false" "$(has 'is not among' "$err")"
eq "unlink: …with no DELETE"                                "0" "$(kb_stub_count_any '/task_links/')"

echo "-- the DELETE's failures are NAMED, each one differently --"
U_DEL_HTTP=403 U_DEL_BODY='{"message":"This board is read-only."}' kbc unlink --link-id 9 --on 505
eq "unlink: a 403 → rc 1"                                   "1" "$rc"
eq "unlink: …named as POLICY, not as a transport or address fault" "true" \
   "$(has 'HTTP 403 — POLICY' "$err")"
eq "unlink: …naming the condition: a read-only or trashed board at EITHER end" "true" \
   "$(has 'read-only or trashed board at either end refuses' "$err")"
eq "unlink: …and stating the link is unchanged"             "true" "$(has 'The link is UNCHANGED' "$err")"
eq "unlink: …carrying the server's own message"             "true" "$(has 'This board is read-only.' "$err")"
eq "unlink: …and taking NO post-witness read of the far end" "0" "$(kb_stub_count GET '/tasks/506.json')"
# A policy refusal routinely carries NO body, and `$()` strips the trailing newline off the
# status line — so an unguarded "everything after the newline" quotes the STATUS back as
# though the server had said it. Asserted as the absence of a quoted-message line at all.
U_DEL_HTTP=403 U_DEL_BODY='' kbc unlink --link-id 9 --on 505
eq "unlink: a 403 with an EMPTY body still → rc 1"          "1" "$rc"
eq "unlink: …and invents no 'server said' line for a body that does not exist" "false" \
   "$(has 'server said' "$err")"
eq "unlink: …while still naming the policy refusal"         "true" "$(has 'HTTP 403 — POLICY' "$err")"
U_DEL_HTTP=401 kbc unlink --link-id 9 --on 505
eq "unlink: a 401 takes the same policy arm → rc 1"         "1" "$rc"
eq "unlink: …and says POLICY there too"                     "true" "$(has 'HTTP 401 — POLICY' "$err")"
U_DEL_HTTP=404 kbc unlink --link-id 9 --on 505
eq "unlink: a 404 → rc 1"                                   "1" "$rc"
eq "unlink: …says the server does not know the link"        "true" \
   "$(has 'does not know link 9 (HTTP 404)' "$err")"
eq "unlink: …and is NOT worded as the policy refusal"       "false" "$(has 'POLICY' "$err")"
U_DEL_HTTP='!curl 7' kbc unlink --link-id 9 --on 505
eq "unlink: a request that never completed → rc 1"          "1" "$rc"
eq "unlink: …says DID NOT COMPLETE, with no HTTP status"    "true" "$(has 'DID NOT COMPLETE' "$err")"
eq "unlink: …and claims no outcome in either direction"     "true" \
   "$(has 'claims an outcome in either direction' "$err")"
eq "unlink: …taking no post-witness read"                   "0" "$(kb_stub_count GET '/tasks/506.json')"
U_DEL_HTTP=500 U_DEL_BODY='{"message":"boom"}' kbc unlink --link-id 9 --on 505
eq "unlink: an unclassified failure → rc 1"                 "1" "$rc"
eq "unlink: …calls the outcome UNKNOWN rather than picking one" "true" \
   "$(has 'Whether anything was removed is UNKNOWN' "$err")"
# A server that echoes request headers into its error body hands the bearer back (card#9777):
# both arms that quote the body mask it. Paired with a positive control that the quote line was
# printed and one that the DELETE really carried the token, so each absence is a measurement.
for _ue in 403 500; do
    U_DEL_HTTP=$_ue U_DEL_ECHO=1 kbc unlink --link-id 9 --on 505
    eq "unlink: HTTP $_ue echoing the bearer → rc 1"          "1" "$rc"
    eq "unlink: …control: the DELETE carried the token the body echoes" "stub-token" \
       "$(kb_stub_bearers DELETE '/task_links/9.json')"
    eq "unlink: …control: the 'server said' line was printed, with the echoed body" "true" \
       "$(has 'kbcard:   server said: {"message":"debug","authorization":"Bearer ' "$err")"
    eq "unlink: …the 'server said' line was printed, the token masked" "true" \
       "$(has 'kbcard:   server said: {"message":"debug","authorization":"Bearer ***"}' "$err")"
    eq "unlink: …and the token is NOT on stderr"              "false" "$(has 'stub-token' "$err")"
done
unset _ue

echo "-- which end is FROM comes from the card's own \`direction\`, never from the flag --"
# --on takes EITHER end, so a verb that inferred from/to from the flag would print a reversed
# relation for half its invocations. Same card named, same link id, opposite direction.
U_FROM_PRE="$(u_card 505 "[$U_IN9]" false)" kbc unlink --link-id 9 --on 505
eq "unlink: an INCOMING link named from its TO end → rc 0"  "0" "$rc"
eq "unlink: …reports 506 → 505, the direction the CARD declares" \
   '{"task_link_id":9,"from_task_id":506,"to_task_id":505,"relation_type":"blocks"}' "$(jq -c . <<<"$out")"
eq "unlink: …and still proves it on both ends"              "1" "$(kb_stub_count GET '/tasks/506.json')"
U_FROM_PRE="$(u_card 505 '[{"id":506,"relation_type":"blocks","direction":"sideways","task_link_id":9}]' false)" \
    kbc unlink --link-id 9 --on 505
eq "unlink: a direction that is neither → rc 2"             "2" "$rc"
eq "unlink: …says it cannot tell which end is which"        "true" \
   "$(has "declares direction 'sideways'" "$err")"
eq "unlink: …and deletes nothing on a shape it cannot read" "0" "$(kb_stub_count_any '/task_links/')"
# The other end's id is server data that becomes a URL PATH. ⚠ IT DOES NOT SELF-REPORT: an
# entry with no `id` yields the STRING `null`, which is valid JSON text, so the `--argjson`
# that later carries this value takes it at rc 0 (`jq -nc --argjson t null '{t:$t}'` →
# `{"t":null}`) — and no `--argjson` input in this verb can be non-JSON in the first place, since
# every one is either kb_is_uint-validated or resolve_task-derived. Left unchecked the run
# therefore goes on QUIETLY: the DELETE is sent and the post-witness addresses
# `GET /tasks/null.json`. So what the guard buys is the URL path and the no-DELETE contract,
# and those are what the legs below assert — an "it would have crashed" leg would be a
# decoration that no mutation of this guard can red.
U_FROM_PRE="$(u_card 505 '[{"relation_type":"blocks","direction":"outgoing","task_link_id":9}]' false)" \
    kbc unlink --link-id 9 --on 505
eq "unlink: an entry naming no other end → rc 2"            "2" "$rc"
eq "unlink: …says that end could not be re-read"            "true" \
   "$(has 'which is not a task id' "$err")"
eq "unlink: …addressing NO read to the literal /tasks/null.json" "0" \
   "$(kb_stub_count GET '/tasks/null.json')"
eq "unlink: …and deletes nothing"                           "0" "$(kb_stub_count_any '/task_links/')"
# The success object is advertised as machine-readable in the spelling `link` POSTs, so it may
# not INVENT a value: `jq -r` on an absent key yields the four-character string "null", which a
# consumer round-tripping into `link --relation` would turn into a relation literally named
# null. An absent relation is JSON null — a value a reader can test for. The removal itself is
# unaffected: relation_type is a report field and nothing branches on it.
U_FROM_PRE="$(u_card 505 '[{"id":506,"board_id":42,"direction":"outgoing","task_link_id":9}]' false)" \
    kbc unlink --link-id 9 --on 505
eq "unlink: an entry carrying no relation_type still removes the link → rc 0" "0" "$rc"
eq "unlink: ⭐ …reporting relation_type as JSON null, never the STRING \"null\"" \
   '{"task_link_id":9,"from_task_id":505,"to_task_id":506,"relation_type":null}' "$(jq -c . <<<"$out")"

echo "-- a 2xx no linked_tasks LIST can be read out of is UNMEASURED, never 'no links' --"
U_PRE_HTTP=200 U_FROM_PRE='<html><body>502 Bad Gateway</body></html>' kbc unlink --link-id 9 --on 505
eq "unlink: a 2xx that is not JSON at all → rc 1, not jq's rc 5" "1" "$rc"
eq "unlink: …in kbcard's words"                             "true" "$(has 'kbcard: unlink' "$err")"
eq "unlink: …leaking no raw jq parse error"                 "false" "$(has 'parse error' "$err")"
eq "unlink: …and no DELETE"                                 "0" "$(kb_stub_count_any '/task_links/')"
# `false` is the shape a `// []` default turns into an empty list — i.e. into "this card has
# no links", which would make an unmeasured end a green one.
U_FROM_PRE='{"data":{"id":505,"linked_tasks":false,"linked_tasks_truncated":false}}' \
    kbc unlink --link-id 9 --on 505
eq "unlink: a linked_tasks of \`false\` → rc 1"             "1" "$rc"
eq "unlink: …reported as UNMEASURED, never as 'no such link'" "true" \
   "$(has 'no linked_tasks LIST that could be read' "$err")"
eq "unlink: …and no DELETE"                                 "0" "$(kb_stub_count_any '/task_links/')"

echo "-- the --from/--to/--relation convenience form resolves ONE link or refuses --"
kbc unlink --from 505 --to 506 --relation blocks
eq "unlink by relation: exactly one match → rc 0"           "0" "$rc"
eq "unlink by relation: …DELETEs the id it resolved"        "1" "$(kb_stub_count DELETE '/task_links/9.json')"
eq "unlink by relation: …and reports the same object the id form does" \
   '{"task_link_id":9,"from_task_id":505,"to_task_id":506,"relation_type":"blocks"}' "$(jq -c . <<<"$out")"
kbc unlink --from 505 --to 506 --relation caused
eq "unlink by relation: no match → rc 2"                    "2" "$rc"
eq "unlink by relation: …naming both cards and the relation" "true" \
   "$(has "no 'caused' link from card 505 to card 506" "$err")"
eq "unlink by relation: …with no DELETE"                    "0" "$(kb_stub_count_any '/task_links/')"
U_FROM_PRE="$(u_card 505 "[$U_OUT9,$U_OUT12]" false)" kbc unlink --from 505 --to 506 --relation blocks
eq "unlink by relation: TWO matches → rc 2, refusing to pick" "2" "$rc"
eq "unlink by relation: …says how many matched"             "true" "$(has '2 links match' "$err")"
eq "unlink by relation: …lists their ids so one can be named" "true" "$(has 'Their ids: 9, 12' "$err")"
eq "unlink by relation: …and issues NO DELETE"              "0" "$(kb_stub_count_any '/task_links/')"
# The direction is part of the selection: `--from 505 --to 506` names a link running THAT way,
# and the mirror link (506 → 505) is a different link, not a looser match for this one.
U_FROM_PRE="$(u_card 505 "[$U_IN9]" false)" kbc unlink --from 505 --to 506 --relation blocks
eq "unlink by relation: an INCOMING link does not satisfy --from/--to → rc 2" "2" "$rc"
eq "unlink by relation: …and deletes nothing"               "0" "$(kb_stub_count_any '/task_links/')"
U_FROM_PRE="$(u_card 505 "[$U_OUT9]" true)" kbc unlink --from 505 --to 506 --relation blocks
eq "unlink by relation: a TRUNCATED list cannot say EXACTLY ONE → rc 2" "2" "$rc"
eq "unlink by relation: …says a second match may be in what was not returned" "true" \
   "$(has 'may be in the part that was not returned' "$err")"
eq "unlink by relation: …points at the --link-id form"      "true" "$(has 'name the link directly with --link-id' "$err")"
eq "unlink by relation: …and deletes nothing"               "0" "$(kb_stub_count_any '/task_links/')"

echo "-- the refusals decided OFFLINE, each costing no traffic at all --"
kbc unlink
eq "unlink with no flags → rc 2"                            "2" "$rc"
eq "unlink with no flags names both forms"                  "true" "$(has 'or --from <task> --to <task> --relation' "$err")"
eq "unlink with no flags issues no request"                 "0" "$(kb_stub_total)"
kbc unlink --link-id 9
eq "unlink --link-id with no --on → rc 2"                   "2" "$rc"
eq "…names --on as the missing half"                        "true" "$(has 'requires --on <id-or-ext>' "$err")"
eq "…and issues no request"                                 "0" "$(kb_stub_total)"
kbc unlink --on 505
eq "unlink --on with no --link-id → rc 2"                   "2" "$rc"
eq "…names --link-id, not the flag that WAS passed"         "true" "$(has 'but not WHICH link' "$err")"
eq "…and issues no request"                                 "0" "$(kb_stub_total)"
kbc unlink --link-id 9 --on 505 --relation blocks
eq "unlink mixing the two forms → rc 2"                     "2" "$rc"
eq "…refuses rather than giving one form precedence"        "true" "$(has 'never both' "$err")"
eq "…and issues no request"                                 "0" "$(kb_stub_total)"
kbc unlink --from 505 --to 506
eq "unlink --from/--to without --relation → rc 2"           "2" "$rc"
eq "…says all three are one form"                           "true" "$(has 'is ONE form' "$err")"
eq "…and issues no request"                                 "0" "$(kb_stub_total)"
for bad in abc 0 -1 9.5 " 9"; do
    kbc unlink --link-id "$bad" --on 505
    eq "unlink --link-id '$bad' → rc 2"                     "2" "$rc"
    eq "unlink --link-id '$bad' names the rule"             "true" \
       "$(has 'must be a positive integer' "$err")"
    eq "unlink --link-id '$bad' issues no request"          "0" "$(kb_stub_total)"
done
# The empty-value guard, on this verb's own two flags (registered in GUARDED_NOT_DRIVEN above).
for f in --link-id --on; do
    kbc unlink "$f" "" --on 505
    eq "unlink $f \"\" → rc 2"                              "2" "$rc"
    eq "unlink $f \"\" names the flag"                      "true" "$(has "$f requires a non-empty value" "$err")"
    eq "unlink $f \"\" issues no request"                   "0" "$(kb_stub_total)"
done
kbc unlink --link-id 9 --on 505 --frobnicate
eq "unlink with an unknown arg → rc 2"                      "2" "$rc"
eq "…names the argument"                                    "true" "$(has "unknown arg '--frobnicate'" "$err")"
eq "…and issues no request"                                 "0" "$(kb_stub_total)"

echo "-- the global --board selects the board through the SAME resolution \`link\` uses --"
# There is no second board-resolution path: the ref lookup this verb does is resolve_task's,
# so the board reaches the wire in the one place it always did. Asserted as a DIFFERENT board
# id on the wire, not merely as a run that succeeded.
kbc unlink --link-id 9 --on ext-abc
eq "unlink: an external ref resolves through the board's own search" "0" "$rc"
eq "unlink: …carrying the DEFAULT board's id"               "true" \
   "$(has 'board_id%3D42' "$(kb_stub_lines GET '/tasks/search.json')")"
kbc --board other unlink --link-id 9 --on ext-abc
eq "--board other unlink: rc 0"                             "0" "$rc"
eq "--board other unlink: the OTHER board's id is what goes on the wire" "true" \
   "$(has 'board_id%3D77' "$(kb_stub_lines GET '/tasks/search.json')")"
eq "--board other unlink: …and the default board's id does not"  "false" \
   "$(has 'board_id%3D42' "$(kb_stub_lines GET '/tasks/search.json')")"

unset -f kb_stub_route u_card
unset U_OUT9 U_IN9 U_OUT12 U_FROM_PRE U_FROM_POST U_TO bad f

# ---------------------------------------------------------------------------
echo "== delete / archive: the mutation is REPORTED from a read-back, never from the status =="
# THE CLASS (card#8556): a mutating verb reports success it never read back. The verb issues
# its write, the status class says 2xx, and it prints a success built out of what it SENT — so
# a mutation the server did not apply reaches the caller as applied. `delete --hard` is the
# severe member: a false success there tells the operator the DL ref is RELEASED, and that
# release is an input to the next DL mint (docs/DL-COUNTER-RECOVERY.md § Why it strands), so
# the wrong answer propagates into the numbering rather than stopping at one bad print.
#
# ⚠ THE ROUTE TABLE BELOW MODELS THE SERVER'S OWN TRASHED-VISIBILITY RULE, and that is the
# whole design of this block rather than a detail of it: `GET /tasks/{task}.json` binds
# `->withTrashed()` but 404s a trashed card unless the caller passes `?trashed=1`
# (routes/api.php + TasksController::guardTrashedVisibility). So a bare re-read answers 404 for
# a merely SOFT-deleted card exactly as it does for a purged one — and a `--hard` read-back
# built on it would confirm "permanently deleted, DL ref released" for a card still sitting in
# the trash pinning the allocation floor. Modelling the rule (rather than asserting the query
# string as a string) is what makes that a RED here: drop `?trashed=1` from kb_card_witness
# and the still-trashed leg below stops failing and starts reporting a purge.
_fresh_home
kb_stub_board_config dev 42
kb_stub_install

# The card as the three lifecycle reads see it. `deleted_at` / `archived_at` are the stamps the
# verbs rule on; both are on the live TaskResource (asserted against a real board read).
D_LIVE='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"archived_at":null,"deleted_at":null}}'
D_TRASHED='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"archived_at":null,"deleted_at":"2026-09-03T00:00:00+00:00"}}'
D_ARCHIVED='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"archived_at":"2026-09-03T00:00:00+00:00","deleted_at":null}}'
export D_LIVE D_TRASHED D_ARCHIVED

# KB_STUB_STATE — a comma list, one entry per re-read of card 505 IN ORDER (ROUTE_N indexes it),
# each `live` | `trashed` | `archived` | `gone` | `403` | `!curl` | `nojson`. Spelled as the
# card's STATE rather than as a status code because the server's answer to a re-read is derived
# from the state and from the query string TOGETHER, which is the rule under test.
kb_stub_route() {
    local method="$1" url="$2" route_n="$4" state
    case "$method $url" in
        "PATCH "*/tasks/505.json)              printf '%s\n%s' "${KB_STUB_PATCH_HTTP:-200}" "$D_TRASHED" ;;
        "POST "*/tasks/505/force-delete.json)  printf '%s\n' "${KB_STUB_FORCE_HTTP:-204}" ;;
        "GET "*/tasks/505.json*)
            state="$(printf '%s' "${KB_STUB_STATE:-trashed}" | cut -d, -f"$route_n")"
            [[ -n "$state" ]] || state="$(printf '%s' "${KB_STUB_STATE:-trashed}" | cut -d, -f1)"
            case "$state" in
                '!curl')  printf '!curl 7\n' ;;
                403)      printf '403\n{"message":"This action is unauthorized."}' ;;
                nojson)   printf '200\n<html>502 Bad Gateway</html>' ;;
                gone)     printf '404\n{"message":"Not Found"}' ;;
                # THE SERVER'S RULE, modelled: a trashed card is 404 to a re-read that did not
                # ask for it. `archived` is deliberately NOT gated — archiving hides a card from
                # the board, not from a card read.
                trashed)  if [[ "$url" == *"trashed=1"* ]]; then printf '200\n%s' "$D_TRASHED"
                          else printf '404\n{"message":"Not Found"}'; fi ;;
                archived) printf '200\n%s' "$D_ARCHIVED" ;;
                *)        printf '200\n%s' "$D_LIVE" ;;
            esac ;;
    esac
}
export -f kb_stub_route

echo "-- delete --hard: the happy path is a CONFIRMED absence, not a 204 --"
KB_STUB_STATE='trashed,gone' kbc delete --task 505 --hard --yes
eq "delete --hard confirmed → rc 0"                    "0" "$rc"
eq "…says the read-back, not the status, is the proof" "true" "$(has 'ABSENT' "$out")"
eq "…and still says the DL ref is released"            "true" "$(has 'DL ref released' "$out")"
eq "…four requests: soft PATCH, re-read, force-delete, re-read" "4" "$(kb_stub_total)"
eq "…the soft PATCH went"                              "1" "$(kb_stub_count PATCH '/tasks/505.json')"
eq "…the force-delete went"                            "1" "$(kb_stub_count POST '/tasks/505/force-delete.json')"
eq "…BOTH re-reads asked for the trash"                "2" "$(kb_stub_count GET '/tasks/505.json?trashed=1')"

echo "-- delete --hard: a 204 over a card STILL IN THE TRASH is a HARD FAILURE, not a success --"
# The leg the whole class is about, and the one that only fires because the re-read passes
# `?trashed=1`: without it this card answers 404 and the run reports a purge that did not happen.
KB_STUB_STATE='trashed,trashed' kbc delete --task 505 --hard --yes
eq "still trashed after the force-delete → rc 1"       "1" "$rc"
eq "…named as a HARD FAILURE"                          "true" "$(has 'HARD FAILURE' "$err")"
eq "…says the DL ref is NOT released"                  "true" "$(has 'DL ref is NOT released' "$err")"
eq "…quotes the card's own lifecycle stamps"           "true" "$(has '"deleted_at":"2026-09-03' "$err")"
eq "…and prints NO success line"                       "false" "$(has 'HARD-deleted' "$out")"

echo "-- delete --hard: an unreadable re-read is UNVERIFIED (rc 3), never a success --"
KB_STUB_STATE='trashed,403' kbc delete --task 505 --hard --yes
eq "re-read refused 403 → rc 3 (UNVERIFIED WRITE)"     "3" "$rc"
eq "…named as an UNVERIFIED WRITE"                     "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…tells the caller not to treat the DL ref as released" "true" \
   "$(has 'Do NOT treat the DL ref as released' "$err")"
eq "…says a policy refusal is not evidence the card is gone" "true" \
   "$(has 'not evidence the card is gone' "$err")"
eq "…and prints NO success line"                       "false" "$(has 'HARD-deleted' "$out")"

KB_STUB_STATE='trashed,!curl' kbc delete --task 505 --hard --yes
eq "re-read did not complete → rc 3"                   "3" "$rc"
eq "…and says the state is UNMEASURED"                 "true" "$(has 'UNMEASURED' "$err")"

KB_STUB_STATE='trashed,nojson' kbc delete --task 505 --hard --yes
eq "re-read 2xx that carries no card → rc 3"           "3" "$rc"
eq "…in kbcard's words, not jq's"                      "false" "$(has 'parse error' "$err")"

echo "-- delete --hard: an UNREAD soft leg sends NO force-delete --"
# --hard's force-delete is IRREVERSIBLE and 422s unless the card is already trashed, so the
# soft read-back is its precondition. An unread precondition is not one to send it behind.
KB_STUB_STATE='403' kbc delete --task 505 --hard --yes
eq "soft re-read refused → rc 3"                       "3" "$rc"
eq "…and NO force-delete was sent"                     "0" "$(kb_stub_count POST '/tasks/505/force-delete.json')"
eq "…says so by name"                                  "true" "$(has 'NO force-delete was sent' "$err")"

KB_STUB_STATE='live' kbc delete --task 505 --hard --yes
eq "soft-delete answered 2xx but the card is STILL LIVE → rc 1" "1" "$rc"
eq "…named as a HARD FAILURE"                          "true" "$(has 'STILL LIVE' "$err")"
eq "…and NO force-delete was sent"                     "0" "$(kb_stub_count POST '/tasks/505/force-delete.json')"

echo "-- delete (soft): the same rule, and its own two failures --"
KB_STUB_STATE='trashed' kbc delete --task 505
eq "soft delete confirmed → rc 0"                      "0" "$rc"
eq "…says deleted_at was read back"                    "true" "$(has 'deleted_at is stamped' "$out")"
eq "…and still says the DL ref is RETAINED"            "true" "$(has 'DL ref RETAINED' "$out")"
eq "…two requests: the PATCH and its re-read"          "2" "$(kb_stub_total)"
eq "…and it sent no force-delete"                      "0" "$(kb_stub_count POST '/tasks/505/force-delete.json')"

KB_STUB_STATE='gone' kbc delete --task 505
eq "soft delete over a row that is GONE → rc 1"        "1" "$rc"
eq "…is not reported as a recoverable delete"          "true" "$(has 'GONE rather than in the trash' "$err")"

KB_STUB_STATE='live' kbc delete --task 505
eq "soft delete that did not take → rc 1"              "1" "$rc"
eq "…named as a HARD FAILURE"                          "true" "$(has 'HARD FAILURE' "$err")"

echo "-- archive: archived_at read back, never the PATCH's status --"
KB_STUB_STATE='archived' kbc archive --task 505 --force
eq "archive confirmed → rc 0"                          "0" "$rc"
eq "…says archived_at was read back"                   "true" "$(has 'archived_at is stamped' "$out")"
eq "…one archive PATCH"                                "1" "$(kb_stub_count PATCH '/tasks/505.json')"
# ONE re-read, counted on the trash-asking URL so the archive GATE's own card read (which
# --force still makes, and which is a plain /tasks/505.json) cannot be mistaken for it.
eq "…and exactly one trash-asking re-read after it"    "1" "$(kb_stub_count GET '/tasks/505.json?trashed=1')"

KB_STUB_STATE='live' kbc archive --task 505 --force
eq "archive that did not take → rc 1"                  "1" "$rc"
eq "…named as a HARD FAILURE"                          "true" "$(has 'HARD FAILURE' "$err")"
eq "…and prints NO success line"                       "false" "$(has 'archived (off-board' "$out")"

KB_STUB_STATE='!curl' kbc archive --task 505 --force
eq "archive whose re-read did not complete → rc 3"     "3" "$rc"
eq "…named as an UNVERIFIED WRITE"                     "true" "$(has 'UNVERIFIED WRITE' "$err")"

echo "-- the write that was REFUSED is still rc 1: rc 3 did not widen over it --"
# rc 3 is a THIRD outcome, not a rename of rc 1. A refused write is KNOWN not to have landed
# and stays exactly where it was — asserted, because an rc-3 arm that swallowed this case would
# turn every definite failure into "we cannot say", which is the opposite of the fix.
KB_STUB_PATCH_HTTP=403 KB_STUB_STATE='live' kbc delete --task 505
eq "soft-delete REFUSED by the server → rc 1"          "1" "$rc"
eq "…and no re-read was even attempted"                "0" "$(kb_stub_count GET '/tasks/505.json?trashed=1')"
KB_STUB_FORCE_HTTP=403 KB_STUB_STATE='trashed' kbc delete --task 505 --hard --yes
eq "force-delete REFUSED by the server → rc 1"         "1" "$rc"
eq "…and says the card is left soft-deleted"           "true" "$(has 'now SOFT-DELETED' "$err")"

unset -f kb_stub_route
unset D_LIVE D_TRASHED D_ARCHIVED

echo "== kb_confirm_card: an UNRUNNABLE predicate is rc 3, never a HARD FAILURE at rc 1 =="
# rc 1 under this file's contract is an ASSERTION — "NOT APPLIED, and KNOWN" — and every caller
# above prints it as HARD FAILURE quoting the board. `jq -e` answers 1 for a filter that RAN and
# came out false, and 4/5 for one that never ran at all; only the first is a measurement, so the
# second must not borrow the first's certainty. A predicate that cannot run measured NOTHING,
# which is rc 3.
#
# ⚠ DRIVEN AS A DIRECT CALL, not through a verb, and that is not a shortcut. The four shipped
# predicates are LITERALS in `bin/kbcard`, so no invocation a caller can type reaches the fault
# arm — a leg driven through the CLI would certify the split without ever exercising it. The
# witness is stubbed so the read is unambiguously fine and the only thing left to fail is the
# filter. Top level of a fresh subprocess, as `_lane_child` above and for the same reason: an
# in-process capture suspends errexit for the code under test.
_conf_child='set -euo pipefail; source "'"$BIN"'";
  kb_card_witness() { printf "%s\n" "{\"state\":\"present\",\"http\":\"200\",\"card\":{\"id\":505}}"; };
  kb_confirm_card 505 "$1" >/dev/null'
conf() { rc=0; err="$(bash -c "$_conf_child" _ "$1" 2>&1 >/dev/null)" || rc=$?; }

conf '.state == "present"'
eq "confirm_card: a predicate that RAN and HOLDS → rc 0"     "0" "$rc"
eq "…and says nothing (the verb owns the words)"             ""  "$err"
conf '.state == "absent"'
eq "confirm_card: a predicate that RAN and is FALSE → rc 1"  "1" "$rc"
eq "…and still says nothing"                                 ""  "$err"
# The mutation that makes this a measurement: collapse the case back to `|| return 1` and the
# next three legs red — rc 3 becomes rc 1 and the diagnostic disappears.
conf '.state ==== "present"'
eq "confirm_card: a predicate that CANNOT RUN → rc 3, not rc 1" "3" "$rc"
eq "…names kbcard's own filter as the fault"                 "true" \
   "$(has "it is kbcard's own filter that is at fault" "$err")"
eq "…and claims NOTHING about the write"                     "true" \
   "$(has 'no claim in either direction' "$err")"
unset -f conf
unset _conf_child

echo "== patch --block-reason / --unblock — the blocker a burn-down can render (card#9213) =="
# THE GAP (roundtable #459). `sprint-burndown.py` renders a "Blocker / next action" column out of
# the board's native `block_reason`, and NOTHING on any product surface wrote that field — not
# this CLI, not the web UI. So the column read empty on every row of every board, and an operator
# reading it concluded nothing was blocked. A blocker recorded in a card COMMENT is not readable
# there. The field was reachable only by a hand-rolled API call.
#
# WHY THE CLEARER IS ASSERTED AS HARD AS THE SETTER. A reason that can be set and not unset goes
# stale in a structured field — precisely the failure `bin/_kbc-stale-blocker.py` exists to
# report — so a setter shipped alone would mint the defect the feature is justified by. The API
# rule is `nullable` and its per-key merge makes an OMITTED key "leave alone" and an explicit
# `null` "clear". So every assertion below reads `[has, value]`: a value-only test cannot tell an
# absent key from a null, and those are the two states this flag turns on.
#
# ⚠ WHAT THE `| type` ASSERTION DOES AND DOES NOT CLAIM. It pins the WIRE form — that the clear
# sends a JSON null and not `""`. It is NOT a claim that `""` would be a third STORED state: the
# board runs Laravel's TrimStrings then ConvertEmptyStringsToNull over JSON bodies, so `""` and
# any all-whitespace value reach the controller as null and store NULL, collapsing into the
# clear. That is read at the kanban-board declaring end and measured against the live board, and
# nothing in THIS repo can check it stays true — which is exactly why the assertion is scoped to
# the wire, the one end this suite owns. Sending null explicitly is the spelling that does not
# depend on the far end's normalization: it asks for the clear rather than being rewritten into
# one.
_fresh_home
kb_stub_board_config dev 42 \
    'export KB_STAGE_BACKLOG=48' \
    'export KB_STAGE_IN_REVIEW=50'
kb_stub_install

# The PATCH echo is the request MERGED onto a card that ALREADY CARRIES a reason, so a patch
# that leaves the field alone is distinguishable from one that clears it in the echo as well as
# on the wire.
kb_stub_route() {
    local method="$1" url="$2" body="$3"
    case "$method $url" in
        "PATCH "*/tasks/606.json)
            printf '200\n'
            jq -cn --argjson b "$body" \
                '{data: ({id:606,name:"probe",workflow_stage_id:48,tags:["type:task"],block_reason:"OLD REASON"} + $b)}' ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route

# bbody — the block_reason field of the PATCH this run issued, as [has, value]. `has` carries as
# much as the value: an omitted key and an explicit null are DIFFERENT WRITES under a per-key
# merge, and a test reading only the value cannot tell "cleared" from "left alone".
bbody() { kb_stub_bodies PATCH /tasks/606.json | jq -c '[has("block_reason"), .block_reason]'; }

REASON='blocked behind card#8300 — the D2 surface it needs does not exist yet'

# --- the setter: the content itself, not merely a non-empty field ----------------------
kbc patch --task 606 --block-reason "$REASON"
eq "patch --block-reason → rc 0"                  "0" "$rc"
eq "…the WIRE carries the reason verbatim"        "[true,\"$REASON\"]" "$(bbody)"
eq "…and the echo carries what the server recorded" "\"$REASON\"" "$(jq -c '.block_reason' <<<"$out")"

# --- ⛔ the clearer, and the null/empty-string distinction it turns on -----------------
kbc patch --task 606 --unblock
eq "patch --unblock → rc 0"                       "0" "$rc"
eq "…writes the key PRESENT and null"             '[true,null]' "$(bbody)"
eq "…and it is a JSON null, NOT an empty string"  '"null"' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c '.block_reason | type')"
eq "…and the ECHO shows it cleared, key present"  '[true,null]' \
   "$(jq -c '[has("block_reason"), .block_reason]' <<<"$out")"

# --- the negative control that makes both of the above attributable -------------------
# An omitted flag leaves its field ALONE. This is the assertion that says the writes above are
# the FLAG's doing and not something every patch does — and it is the property `--tags` does
# NOT have, which is why it is asserted rather than assumed.
kbc patch --task 606 --dl DL-7
eq "a patch naming NEITHER flag leaves the key absent" '[false,null]' "$(bbody)"
# …and the echo keeps its shape: a field rides the write echo only when THIS CALL set it (the
# projection rule every other corrective setter follows), so an unrelated patch neither claims
# a blocker nor prints a `null` that would read as one.
eq "…and the echo does not mention block_reason at all" "false" \
   "$(jq -c 'has("block_reason")' <<<"$out")"

# --- nothing else is perturbed --------------------------------------------------------
# The whole body, by KEYS: a block_reason patch must not carry tags (which the API replaces
# WHOLESALE), name, workflow_stage_id, swimlane_id, assigned_user_id or a payload object.
kbc patch --task 606 --block-reason "$REASON"
eq "a block_reason patch sends that key and NOTHING else" '["block_reason"]' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c 'keys')"
kbc patch --task 606 --unblock
eq "…and so does the clear"                       '["block_reason"]' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c 'keys')"
# It is a TOP-LEVEL column, not a payload key — the same shape swimlane_id has.
kbc patch --task 606 --block-reason "$REASON" --dl DL-7
eq "block_reason rides the task object, never task.payload" "false" \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c '(.payload // {}) | has("block_reason")')"
eq "…and a co-passed --dl still stamps"           '"DL-0007"' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c '.payload.dl_number')"

# --- the refusals, all of them BEFORE any request -------------------------------------
kbc patch --task 606 --block-reason "$REASON" --unblock
eq "--block-reason + --unblock → rc 2"            "2" "$rc"
eq "…NOT ONE request was issued"                  "0" "$(kb_stub_total)"
eq "…and it names both spellings"                 "true" "$(has '--block-reason and --unblock' "$err")"

# The exclusivity check reads the RESOLVED text, so it has to fire for the file form too — the
# leg that would silently pass if the check sat above `_kbc_text_arg` instead of below it.
printf 'blocked on something\n' > "$TMP/excl.txt"
kbc patch --task 606 --block-reason-file "$TMP/excl.txt" --unblock
eq "--block-reason-file + --unblock → rc 2"       "2" "$rc"
eq "…named as the same exclusion"                 "true" "$(has '--block-reason and --unblock' "$err")"
eq "…and cost no traffic"                         "0" "$(kb_stub_total)"

kbc patch --task 606 --block-reason "$REASON" --block-reason-file /dev/null
eq "--block-reason + --block-reason-file → rc 2"  "2" "$rc"
eq "…mutually exclusive, by name"                 "true" "$(has '--block-reason and --block-reason-file are mutually exclusive' "$err")"
eq "…and cost no traffic"                         "0" "$(kb_stub_total)"

kbc patch --task 606 --block-reason-file "$TMP/no-such-file"
eq "--block-reason-file missing → rc 2"           "2" "$rc"
# ⛔ THE LEG THAT MAKES THE rc ATTRIBUTABLE. An unknown flag is rc 2 with zero requests too, so
# the two assertions around this one pass unchanged on a binary that never heard of the pair —
# they are a control for nothing without a diagnostic naming the refusal that actually fired.
eq "…named as the unreadable file it is"          "true" "$(has 'is not readable' "$err")"
eq "…and cost no traffic"                         "0" "$(kb_stub_total)"

# --- the file form is the shipped prose-pair contract, not a second implementation -----
# CRLF folded, trailing newline trimmed — the normalization `_kbc_text_arg` owns for every pair.
printf 'blocked on the host provisioning ticket\r\n' > "$TMP/reason.txt"
kbc patch --task 606 --block-reason-file "$TMP/reason.txt"
eq "--block-reason-file → rc 0"                   "0" "$rc"
eq "…CRLF folded and the trailing newline trimmed" '[true,"blocked on the host provisioning ticket"]' "$(bbody)"

# The inline half of THIS pair is NORMALIZED too, not merely blank-checked — the property the
# carve-out withholds from --name/--description, and the one nothing pinned for any non-verbatim
# pair (not --content either). Both user-facing surfaces now claim it, so both legs exist: a
# refactor moving the normalization inside the `if [[ -n "$_ta_file" ]]` branch would leave the
# suite green and both docs false.
kbc patch --task 606 --block-reason "$(printf 'i1\r\ni2')"
eq "an INLINE --block-reason folds CRLF to LF"    '[true,"i1\ni2"]' "$(bbody)"
kbc patch --task 606 --block-reason $'trailing newlines are trimmed\n\n'
eq "…and trims its trailing newlines"             '[true,"trailing newlines are trimmed"]' "$(bbody)"

printf '   \n\n' > "$TMP/blank.txt"
kbc patch --task 606 --block-reason-file "$TMP/blank.txt"
eq "a whitespace-only --block-reason-file → rc 2" "2" "$rc"
eq "…named as holding no text"                    "true" "$(has 'holds no block-reason text' "$err")"
eq "…and cost no traffic"                         "0" "$(kb_stub_total)"

# ═══ ⛔ THE TWO HALVES OF THE PAIR RULE THE SAME WAY ON THE SAME INPUT ═══
# What a whitespace-only reason costs is a SILENT NO-OP, not a blank-looking blocker. Measured
# against the live board with the pre-fix build: rc 0, and the stored value is NULL — the board
# trims and then converts an empty string to null before its controller sees it — so the card
# ends up NOT BLOCKED while the caller was told the write landed. The echo was already printing
# that null; the exit STATUS said success, and automation reads the status. That is the
# readback-before-success shape, reported as success.
#
# Until card#9213 the inline half accepted it at rc 0 while the file half refused the identical
# bytes, because `_kbc_text_arg` carved an optional setter's inline value out of the blank check
# to preserve the SHIPPED acceptance of a flag whose inline spelling predates its file twin. This
# pair has none to preserve: both halves land in one commit, so it was never a decision, only an
# inheritance. ⭐ No pair is carved out of the blank check any more — card#9222 retired that half
# for `--name`/`--description` too, under the operator gate the acceptance change needed; what
# remains of the carve-out is the BYTES (see this file's `--name-file` section).
for _ws in " " "$(printf '\t\t')" "$(printf ' \n ')" $'\v' $'\f'; do
    kbc patch --task 606 --block-reason "$_ws"
    eq "a whitespace-only --block-reason → rc 2"  "2" "$rc"
    eq "…named as holding no text"                "true" "$(has 'holds no block-reason text' "$err")"
    eq "…and cost no traffic"                     "0" "$(kb_stub_total)"
done
# The property stated directly, rather than left to be inferred from two rc's sitting near each
# other: the SAME bytes decide the SAME way through either half.
printf ' \t \n' > "$TMP/ws.txt"
kbc patch --task 606 --block-reason-file "$TMP/ws.txt"; _ws_file_rc="$rc"
kbc patch --task 606 --block-reason "$(printf ' \t ')"; _ws_inline_rc="$rc"
eq "inline and file halves agree on whitespace-only" "$_ws_file_rc" "$_ws_inline_rc"
# The positive control that keeps the agreement above from being two failures agreeing: a reason
# with real text in it is accepted through BOTH halves.
printf '  leading space is CONTENT, not blankness\n' > "$TMP/real.txt"
kbc patch --task 606 --block-reason-file "$TMP/real.txt"
eq "…and both accept a reason that HAS text (control)" '[true,"  leading space is CONTENT, not blankness"]' "$(bbody)"

# --- the value is BUILT with jq, and that is now driven rather than asserted in a comment ---
# A naive `"\"$block\""` splice passes every other assertion in this section: the reasons they
# use carry no quote and no backslash, so the two builds are byte-identical over that corpus.
QREASON='blocked: the check greps "\bfoo\b" and dies on a \ in the path — see "notes"'
kbc patch --task 606 --block-reason "$QREASON"
eq "a reason carrying quotes and backslashes → rc 0" "0" "$rc"
eq "…rides as ONE JSON string, byte-exact"           "$QREASON" \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -r '.block_reason')"
eq "…and the body is still parseable, that key only" '["block_reason"]' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c 'keys')"

# --- the length cap is the BOARD's, and this CLI neither restates nor enforces it ------
# The API declares the limit and refuses a longer value itself. kbcard sends what it was given:
# a client-side copy of that number would be a second copy of the board's rule with nothing
# comparing them, so a board that widened the column would be refused by its own CLI — the same
# call `--pr` already makes about the board's declared field type. ⛔ AND IT NEVER TRUNCATES: a
# silently shortened blocker is a DIFFERENT SENTENCE from the one the caller wrote, stored under
# a rc 0 that says it landed.
LONG="$(printf 'x%.0s' $(seq 1 300))"
kbc patch --task 606 --block-reason "$LONG"
eq "an over-cap reason is not refused by the CLI"  "0" "$rc"
eq "…and rides UNTRUNCATED, at its own length"     "300" \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c '.block_reason | length')"

unset -f bbody kb_stub_route
unset REASON LONG QREASON _ws _ws_file_rc _ws_inline_rc

# ---------------------------------------------------------------------------
echo "== patch --clear-description — the clearer the blank refusal made necessary (card#9222) =="
# WHY THIS FLAG EXISTS, where the next maintainer will look for it. Refusing a blank
# `--description` REMOVED A CAPABILITY. Measured against the live board: a whitespace-only value
# reached it, and the board trims then converts an empty string to null (TrimStrings →
# ConvertEmptyStringsToNull), so `--description "  "` came back 200 and CLEARED the field at
# rc 0 — and that was the ONLY route this CLI had to clear it. A field a tool can SET and cannot
# UNSET goes stale in place, which is the argument `--unblock` shipped on one card earlier, so
# this flag is deliberately --unblock's SHAPE: an explicit JSON null, mutually exclusive with the
# setter, rc 2 before any request. Shipping the refusal without it would have closed a door and
# left no other.
#
# ⚠ THE `| type` LEG PINS THE WIRE, NOT A STORED STATE — the same scoping the --unblock block
# above states, for the same reason. `""` and a null collapse to one stored NULL at the board, so
# what an EXPLICIT null buys is that the clear does not DEPEND on another repo's middleware: it
# asks for the clear rather than being rewritten into one. This suite owns the wire.
_fresh_home
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48'
kb_stub_install

# The echo is the request MERGED onto a card that ALREADY CARRIES a body, so "cleared" and "left
# alone" are distinguishable in the echo as well as on the wire.
kb_stub_route() {
    local method="$1" url="$2" body="$3"
    case "$method $url" in
        "PATCH "*/tasks/707.json)
            printf '200\n'
            jq -cn --argjson b "$body" \
                '{data: ({id:707,name:"probe",workflow_stage_id:48,tags:["type:task"],description:"OLD BODY"} + $b)}' ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route

# dbody — [has, value], for the reason bbody is: under a per-key merge an ABSENT key and an
# explicit null are two different writes, and a value-only read cannot tell them apart.
dbody() { kb_stub_bodies PATCH /tasks/707.json | jq -c '[has("description"), .description]'; }

kbc patch --task 707 --clear-description
eq "patch --clear-description → rc 0"              "0" "$rc"
eq "…writes the key PRESENT and null"              '[true,null]' "$(dbody)"
eq "…and it is a JSON null, NOT an empty string"   '"null"' \
   "$(kb_stub_bodies PATCH /tasks/707.json | jq -c '.description | type')"
eq "…sends that key and NOTHING else"              '["description"]' \
   "$(kb_stub_bodies PATCH /tasks/707.json | jq -c 'keys')"
# The echo shows the RAW field on this call: the default projection is `.description // ""`,
# which renders the very null this flag exists to write as an empty string — indistinguishable,
# to a reader, from a description the call never touched.
eq "…and the ECHO shows the null, key present"     '[true,null]' \
   "$(jq -c '[has("description"), .description]' <<<"$out")"

# --- the controls that make the clear ATTRIBUTABLE --------------------------------------
# The setter still sets, through the same assembler…
kbc patch --task 707 --description 'a body that is really there'
eq "patch --description still writes its text"     '[true,"a body that is really there"]' "$(dbody)"
eq "…and its echo still carries the field"         "true" \
   "$(jq -c 'has("description")' <<<"$out")"
# …and a patch naming NEITHER leaves the key absent, which is what makes "clears" mean anything.
kbc patch --task 707 --dl DL-7
eq "a patch naming neither leaves the key ABSENT"  '[false,null]' "$(dbody)"

# --- the refusals, every one decided offline --------------------------------------------
kbc patch --task 707 --description 'text' --clear-description
eq "--description + --clear-description → rc 2"    "2" "$rc"
eq "…names both spellings"                         "true" \
   "$(has '--description and --clear-description are mutually exclusive' "$err")"
eq "…and NOT ONE request was issued"               "0" "$(kb_stub_total)"
# The exclusion reads the RESOLVED value, so the FILE half trips it too — the leg that would
# silently pass if the check sat above `_kbc_text_arg` instead of below it. It also pins the
# diagnostic to the half the caller ACTUALLY passed: a message naming the inline flag to someone
# who never typed it sends them hunting a flag that is not on their command line.
printf 'a body from a file\n' > "$TMP/desc.txt"
kbc patch --task 707 --description-file "$TMP/desc.txt" --clear-description
eq "--description-file + --clear-description → rc 2" "2" "$rc"
eq "…named as the FILE half, which is what was passed" "true" \
   "$(has '--description-file and --clear-description are mutually exclusive' "$err")"
eq "…and cost no traffic"                          "0" "$(kb_stub_total)"
# create-card does NOT take it: there is nothing to clear at birth, and a flag accepted there and
# quietly ignored reads as a flag that worked.
kbc create-card --type fr --name probe --clear-description
eq "create-card --clear-description → rc 2"        "2" "$rc"
eq "…refused BY NAME as an unknown arg"            "true" \
   "$(has "unknown arg '--clear-description'" "$err")"
eq "…and cost no traffic"                          "0" "$(kb_stub_total)"

unset -f dbody kb_stub_route


# ---------------------------------------------------------------------------
echo "== reorder — rank cards WITHIN a column, reported from what the board RETURNED (card#10346) =="
# THE GAP: `PUT /api/v3/tasks/reorder.json` shipped in kanban v0.47.0 and NO board tool could
# reach it, so a seat that needed to rank cards inside a column either did nothing or built a
# private wrapper — which is the one thing the fleet's one-method ruling exists to prevent.
#
# ⭐ THE PROPERTY UNDER TEST, and why a 200 fixture alone would not establish it: this route
# hands back the ranked cards WITH their new positions and a `meta` naming the untouched cards
# bracketing them, precisely so a caller can confirm the ACHIEVED placement from data. A verb
# that printed success off the status class would throw that away, and every leg below is
# therefore paired either with the REQUEST LOG (which nothing under test can truncate) or with a
# fixture the request itself could not have produced.
#
# ⛔ WHAT THE FIXTURES ARE EVIDENCE ABOUT. They are this repo's own statement of the route's
# response shape, read at the kanban tag it shipped in. They measure the TOOL against that shape;
# they measure NOTHING about the server. `bin/kbcard`'s reorder header owns which parts of that
# shape are a claim about another repo and cannot be checked from here — read it there.
_fresh_home
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
kb_stub_board_config dev 42
kb_stub_install

# r_resp <ids-csv> <before|null> <after|null> <renumbered:true|false> — a reorder response in the
# shape the route returns. The `data` collection is DERIVED from the id list, in that order, so a
# fixture cannot state a collection its own argument contradicts; `position` is a value NOTHING
# in the request carries, which is what makes it usable as proof of where stdout came from.
r_resp() {
    jq -nc --arg ids "$1" --argjson b "$2" --argjson a "$3" --argjson rn "$4" \
       '{data: [$ids | split(",") | to_entries[]
                | {id: (.value | tonumber), name: "card \(.value)", workflow_stage_id: 48,
                   swimlane_id: null, position: (1024 + (.key + 1) * 256)}],
         meta: {workflow_stage_id: 48, before_task_id: $b, after_task_id: $a, renumbered: $rn}}'
}
R_OK_TOP="$(r_resp 501,502 null 600 false)"
export R_OK_TOP

kb_stub_route() {
    local method="$1" url="$2"
    case "$method $url" in
        "GET "*/tasks/search.json*)  printf '200\n{"data":[{"id":901}]}' ;;
        "PUT "*/tasks/reorder.json)  printf '%s\n%s' "${R_HTTP:-200}" "${R_BODY:-$R_OK_TOP}" ;;
    esac
}
export -f kb_stub_route

# rrun <bin> <args…> — `kbc`, for a bin that is not $BIN (the mutant controls below).
rrun() { local b="$1"; shift; kb_stub_reset; rc=0; out="$("$b" "$@" 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"; }


# The control for the control, and the reason `_rmut` answers through a variable: a sed script
# that matches nothing must both REPORT and COUNT. Run in a subshell so this file's own counters
# are untouched — the verdict is the data here, not a failure of this run.
eq "⭐ _rmut: a mutation that matches NOTHING is counted, not just printed" "1" \
   "$( fails=0; _rmut nomatch 's/@@a-string-no-shipped-kbcard-carries@@/x/' _discard >/dev/null 2>&1; printf '%s' "$fails" )"
eq "control: a mutation that DOES match counts nothing" "0" \
   "$( fails=0; _rmut matches '/requires EXACTLY ONE placement and got none/{n;s/^        return 2$/        :/;}' _discard >/dev/null 2>&1; printf '%s' "$fails" )"

echo "-- the verb exists at all: the PRE-CHANGE behaviour is the control --"
# Before this card `kbcard reorder` was an unknown command at rc 2 — the whole defect, since the
# route was live and unreachable. This leg is what reds if the dispatch entry is ever dropped.
kbc reorder --ids 501 --placement top
eq "reorder: is dispatched, not refused as an unknown command" "false" \
   "$(has "unknown command 'reorder'" "$err")"

echo "-- the happy path: ONE PUT, and stdout built out of what came back --"
R_BODY="$R_OK_TOP" kbc reorder --ids 501,502 --placement top
eq "reorder --placement top: rc 0"                       "0" "$rc"
eq "reorder: exactly ONE request, and it is the PUT"     "1|1" "$(kb_stub_total)|$(kb_stub_count PUT '/tasks/reorder.json')"
eq "reorder: ids ride as ONE comma STRING, not a JSON array" '"501,502"' \
   "$(jq -c '.ids' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"
eq "reorder: the body carries the placement and NOTHING else" '["ids","placement"]' \
   "$(jq -c 'keys' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"
eq "reorder: …with the placement asked for"              '"top"' \
   "$(jq -c '.placement' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"
eq "reorder: stdout carries the meta block whole"        '{"workflow_stage_id":48,"before_task_id":null,"after_task_id":600,"renumbered":false}' \
   "$(jq -c 'del(.ranked)' <<<"$out")"
eq "reorder: …and every ranked row, in the order returned" '[501,502]' "$(jq -c '[.ranked[].id]' <<<"$out")"
# ⭐ THE LOAD-BEARING PAIR: `position` and `name` are fields the REQUEST never carried, so a verb
# restating what it sent could not print them at all — and the SAME call prints different values
# when the server returns different ones. That is the difference between a read-back and an echo.
eq "⭐ reorder: EVERY row's position is the one the BOARD returned" "[1280,1536]" \
   "$(jq -c '[.ranked[].position]' <<<"$out")"
eq "⭐ …and every row's name, which the request never carried"      '["card 501","card 502"]' \
   "$(jq -c '[.ranked[].name]' <<<"$out")"
R_BODY="$(jq -c '.data |= map(.position += 4096)' <<<"$R_OK_TOP")" kbc reorder --ids 501,502 --placement top
eq "⭐ …the SAME call prints the MOVED positions when the board returns different ones" "[5376,5632]" \
   "$(jq -c '[.ranked[].position]' <<<"$out")"
eq "reorder: the success line says where the answer came from" "true" \
   "$(has 'read back from the board' "$err")"

echo "-- each placement form reaches the wire under the board's own body key --"
R_BODY="$(r_resp 501 400 600 false)" kbc reorder --ids 501 --after-task 400
eq "reorder --after-task: rc 0, one PUT"       "0|1" "$rc|$(kb_stub_count PUT '/tasks/reorder.json')"
eq "reorder --after-task: body key + value"    '{"ids":"501","after_task_id":400}' \
   "$(jq -c '{ids,after_task_id}' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"
R_BODY="$(r_resp 501 400 600 false)" kbc reorder --ids 501 --before-task 600
eq "reorder --before-task: rc 0"               "0" "$rc"
eq "reorder --before-task: body key + value"   '{"ids":"501","before_task_id":600}' \
   "$(jq -c '{ids,before_task_id}' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"
R_BODY="$(r_resp 501 400 null false)" kbc reorder --ids 501 --placement bottom
eq "reorder --placement bottom: rc 0"          "0" "$rc"

echo "-- an external id resolves through the SAME resolver every --task takes --"
R_BODY="$(r_resp 901,502 null 600 false)" kbc reorder --ids EXT-A,502 --placement top
eq "reorder: an external-id member is resolved before the PUT" "0|1" "$rc|$(kb_stub_count GET '/tasks/search.json')"
eq "reorder: …and the RESOLVED id is what goes on the wire"    '"901,502"' \
   "$(jq -c '.ids' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"
# A numeric member costs no request: the whole list resolving through one GET is the proof.
eq "reorder: a numeric member issues no lookup of its own"     "1" "$(kb_stub_count_any '/tasks/search.json')"

echo "-- ⭐ EXACTLY ONE PLACEMENT, refused OFFLINE — each with its guard removed as the control --"
kbc reorder --ids 501
eq "reorder with NO placement: rc 2"                       "2" "$rc"
eq "reorder with NO placement: NOTHING was sent"           "0" "$(kb_stub_total)"
eq "reorder with NO placement: nothing on stdout"          ""  "$out"
eq "reorder with NO placement: names all three forms"      "true" \
   "$(has 'requires EXACTLY ONE placement and got none' "$err")"
_rmut noplacement '/requires EXACTLY ONE placement and got none/{n;s/^        return 2$/        :/;}' _rm
rrun "$_rm" reorder --ids 501
eq "control: with that guard removed the SAME call reaches the wire" "true" \
   "$([[ "$(kb_stub_total)" -ge 1 ]] && echo true || echo false)"

kbc reorder --ids 501 --placement top --after-task 400
eq "reorder with TWO placements: rc 2"                     "2" "$rc"
eq "reorder with TWO placements: NOTHING was sent"         "0" "$(kb_stub_total)"
eq "reorder with TWO placements: names the ones passed"    "true|true" \
   "$(has 'takes EXACTLY ONE placement and got' "$err")|$(has '--placement --after-task' "$err")"
_rmut twoplacements '/takes EXACTLY ONE placement and got/{n;s/^        return 2$/        :/;}' _rm
rrun "$_rm" reorder --ids 501 --placement top --after-task 400
eq "control: with that guard removed the SAME call reaches the wire" "1" \
   "$(kb_stub_count PUT '/tasks/reorder.json')"

kbc reorder --ids 501 --placement sideways
eq "reorder --placement sideways: rc 2, nothing sent"      "2|0" "$rc|$(kb_stub_total)"
eq "reorder --placement sideways: names the two values"    "true" \
   "$(has 'takes top or bottom, got' "$err")"
_rmut badplacement '/reorder --placement takes top or bottom/{n;s/^        return 2$/        :/;}' _rm
rrun "$_rm" reorder --ids 501 --placement sideways
eq "control: with that guard removed the bad value reaches the wire" '"sideways"' \
   "$(jq -c '.placement' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"

echo "-- a member naming no card is REFUSED, never dropped: dropping it ranks a different set --"
for _ids in "501,,502" "501," ",501" "501, ,502" "   "; do
    kbc reorder --ids "$_ids" --placement top
    eq "reorder --ids '$_ids': rc 2, nothing sent"          "2|0" "$rc|$(kb_stub_total)"
    eq "reorder --ids '$_ids': says why dropping it is wrong" "true" \
       "$(has 'has a member that names no card' "$err")"
done
# Surrounding blanks are TRIMMED, as the board trims them — the same spelling minus the empty
# member is accepted and reaches the wire with the padding gone.
R_BODY="$(r_resp 501,502 null 600 false)" kbc reorder --ids " 501 , 502 " --placement top
eq "reorder: a padded member is trimmed, not refused"      "0" "$rc"
eq "reorder: …and the padding never reaches the wire"      '"501,502"' \
   "$(jq -c '.ids' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"
_rmut blankmember '/has a member that names no card/{n;s/^            return 2$/            :/;}' _rm
rrun "$_rm" reorder --ids "501,,502" --placement top
eq "control: with that guard removed the blank member reaches the wire" "true" \
   "$([[ "$(kb_stub_total)" -ge 1 ]] && echo true || echo false)"

echo "-- the same card named TWICE is refused, including under two spellings --"
kbc reorder --ids 501,501 --placement top
eq "reorder --ids 501,501: rc 2, nothing sent"             "2|0" "$rc|$(kb_stub_total)"
eq "reorder --ids 501,501: names the card, once"           "true" \
   "$(has 'names card 501 twice' "$err")"
# ⭐ The case a caller can reach WITHOUT typing a repeat: an id and that card's external id are
# two spellings of one card, and the board's own refusal would then name a number nobody typed.
kbc reorder --ids 901,EXT-A --placement top
eq "⭐ reorder: an id and its EXTERNAL id are one card — rc 2, NO PUT" "2|0" \
   "$rc|$(kb_stub_count PUT '/tasks/reorder.json')"
eq "…and the lookup it took to find that out did happen (control)"    "1" \
   "$(kb_stub_count GET '/tasks/search.json')"
_rmut dupe '/the board refuses a repeated id/{n;s/return 2 ;;/;;/;}' _rm
rrun "$_rm" reorder --ids 501,501 --placement top
eq "control: with that guard removed the repeat reaches the wire" '"501,501"' \
   "$(jq -c '.ids' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"

echo "-- ⭐ …and an ANCHOR that is one of the moving cards is the SAME shape, so it is offline too --"
# It used to be RELAYED, on the stated rule "a fact about rows this call never reads" — which is
# FALSE of this one: both values are already in hand and the test is set membership, no stage
# rule re-derived. The cost of leaving it to the board was the wrong EXIT BUCKET: rc 1 (the
# server answered) for a purely malformed invocation whose sibling, the same card twice in --ids,
# is rc 2 (nothing sent). A caller branching on rc 2 as "my argv is wrong, do not retry" was told
# to retry a call that can never succeed.
kbc reorder --ids 501,502 --after-task 501
eq "reorder --after-task naming a card in --ids: rc 2, NOTHING sent" "2|0" "$rc|$(kb_stub_total)"
eq "reorder: …names the card and the flag"                 "true" \
   "$(has 'reorder --after-task names card 501, which is also in --ids' "$err")"
eq "reorder: …and says why it states no position at all"   "true" \
   "$(has 'cannot be placed relative to one of its own members' "$err")"
eq "reorder: …nothing on stdout"                           ""  "$out"
kbc reorder --ids 501,502 --before-task 502
eq "reorder --before-task naming a card in --ids: rc 2, NOTHING sent" "2|0" "$rc|$(kb_stub_total)"
eq "reorder: …names THAT flag, not the other one"          "true" \
   "$(has 'reorder --before-task names card 502, which is also in --ids' "$err")"
# ⭐ THE CASE A CALLER REACHES WITHOUT TYPING A REPEAT — the whole reason this is decided here and
# not left to the board, which would refuse it naming a number nobody typed.
kbc reorder --ids 901,502 --after-task EXT-A
eq "⭐ reorder: an anchor given as the EXTERNAL id of a card in --ids → rc 2, NO PUT" "2|0" \
   "$rc|$(kb_stub_count PUT '/tasks/reorder.json')"
eq "…and the lookup it took to find that out did happen (control)" "1" \
   "$(kb_stub_count GET '/tasks/search.json')"
# The negative control: an anchor that is NOT in --ids is not refused, through the same code.
R_BODY="$(r_resp 501,502 400 600 false)" kbc reorder --ids 501,502 --after-task 400
eq "control: an anchor outside --ids still reaches the wire" "0|1" \
   "$rc|$(kb_stub_count PUT '/tasks/reorder.json')"
_rmut anchorinids '/cannot be placed relative to one of its own members/{n;s/^            return 1 ;;$/            ;;/;}' _rm
rrun "$_rm" reorder --ids 501,502 --after-task 501
eq "control: with that guard removed the self-anchor reaches the wire" "501" \
   "$(jq -c '.after_task_id' <<<"$(kb_stub_bodies PUT '/tasks/reorder.json')")"

echo "-- ⭐ A 2xx IS NOT THE RANK: the echoed collection is compared against what was asked --"
R_BODY="$(r_resp 501,999 null 600 false)" kbc reorder --ids 501,502 --placement top
eq "reorder: a 2xx returning a card that was not asked for → rc 1" "1" "$rc"
eq "reorder: …nothing on stdout that could read as a rank"         ""  "$out"
eq "reorder: …named a HARD FAILURE, quoting what came back"        "true|true" \
   "$(has 'HARD FAILURE' "$err")|$(has "are '501,999'" "$err")"
eq "reorder: …saying outright that the status is not the rank"     "true" \
   "$(has 'The status is not the rank; the read-back is' "$err")"
eq "reorder: control — the PUT really was issued on this leg"      "1" \
   "$(kb_stub_count PUT '/tasks/reorder.json')"
# ORDER is half the claim: the right cards in the wrong order is a different rank.
R_BODY="$(r_resp 502,501 null 600 false)" kbc reorder --ids 501,502 --placement top
eq "reorder: the right cards in the WRONG ORDER → rc 1, no stdout"  "1|" "$rc|$out"
_rmut idecho '/the cards the board returned, in the order it returned them/{n;s/^        return 1$/        :/;}' _rm
R_BODY="$(r_resp 501,999 null 600 false)" rrun "$_rm" reorder --ids 501,502 --placement top
eq "control: with that comparison removed the wrong collection reads as SUCCESS" "0" "$rc"

echo "-- ⭐⭐ THE GATE THAT MEASURES THE ORDER INSIDE THE BLOCK: the RETURNED positions --"
# ⛔ WHY THIS EXISTS AND WHY THE ID ECHO IS NOT IT. The board builds the returned collection as
# `collect($orderedIds)->map(…)` — straight from the request's OWN ordered id list — so the id
# echo agrees with the request BY CONSTRUCTION and is a consistency check, never evidence of the
# achieved order. The bracket rules on where the block landed AS A WHOLE. Neither says anything
# about the order WITHIN it, which is exactly what `--ids` states. `position` is the one value in
# this response the request never supplied: the board computes it from the column's live
# coordinates. Before this gate it was projected, printed, and never compared — so a response
# that is the request's own id list plus a correct meta, with the positions DESCENDING or absent
# entirely, passed at rc 0 under a success line saying "read back from the board". Both shapes
# below are that response; neither is reachable on the server build the verb was read against,
# which is why the finding is a false SUCCESS CONTRACT rather than a live mis-rank.
R_BODY="$(jq -c '.data[0].position = 1536 | .data[1].position = 1280' <<<"$(r_resp 501,502 null 600 false)")" \
  kbc reorder --ids 501,502 --placement top
eq "positions DESCENDING under a correct id echo and a correct meta → rc 1" "1" "$rc"
eq "…nothing on stdout that could read as a rank"           ""  "$out"
eq "…named as the order, not as the placement"              "true" \
   "$(has 'are not strictly increasing in the order it returned them' "$err")"
eq "…quoting the positions the board actually wrote"        "true" \
   "$(has '[1536,1280]' "$err")"
eq "…and saying the cards WERE ranked, so re-read the column" "true" \
   "$(has 'The cards WERE ranked — just not in that order' "$err")"
eq "control: the PUT really was issued on this leg"         "1" \
   "$(kb_stub_count PUT '/tasks/reorder.json')"
# A TIE is not an ordering either: two cards on one coordinate leave the order between them to be
# broken by something this response does not carry.
R_BODY="$(jq -c '.data |= map(.position = 1280)' <<<"$(r_resp 501,502 null 600 false)")" \
  kbc reorder --ids 501,502 --placement top
eq "two cards on ONE position → rc 1, no stdout"            "1|" "$rc|$out"
eq "…named as not strictly increasing"                      "true" \
   "$(has 'not strictly increasing' "$err")"
# ⭐ THE OTHER SHAPE, AND IT IS A DIFFERENT ANSWER: a row with no NUMERIC position is not a wrong
# order, it is NO order that can be read — rc 3, never rc 1, because rc 1 would assert a
# measurement nobody made. This response is EXACTLY an echo of the request ids plus a meta block.
R_BODY='{"data":[{"id":501},{"id":502}],"meta":{"workflow_stage_id":48,"before_task_id":null,"after_task_id":600,"renumbered":false}}' \
  kbc reorder --ids 501,502 --placement top
eq "⭐ a collection with NO positions → rc 3 UNVERIFIED, not rc 1 and not rc 0" "3" "$rc"
eq "…nothing on stdout"                                     ""  "$out"
eq "…named an UNVERIFIED WRITE"                             "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…saying the ORDER is what is unmeasured"                "true" \
   "$(has 'the ORDER the board wrote is UNMEASURED' "$err")"
eq "…and naming what is left: this call's own id list"      "true" \
   "$(has "this call's own id list handed back" "$err")"
# A position that is a STRING is the same answer — jq sorts strings fine, so a type check is what
# separates "ordered" from "ordered by something that is not a coordinate".
R_BODY="$(jq -c '.data |= map(.position = (.position | tostring))' <<<"$(r_resp 501,502 null 600 false)")" \
  kbc reorder --ids 501,502 --placement top
eq "a STRING position → rc 3, not a silently accepted lexicographic order" "3" "$rc"
# The positive control for all four: the SAME bin, ascending numeric positions.
R_BODY="$(r_resp 501,502 null 600 false)" kbc reorder --ids 501,502 --placement top
eq "control: strictly-increasing numeric positions → rc 0" "0|[1280,1536]" \
   "$rc|$(jq -c '[.ranked[].position]' <<<"$out")"
# A ONE-card block has no interior order to violate: the gate must not manufacture one.
R_BODY="$(r_resp 501 null 600 false)" kbc reorder --ids 501 --placement top
eq "control: a single-card block passes the order gate"     "0" "$rc"
_rmut posorder '/are not strictly increasing in the order it returned them/{n;s/^            return 1 ;;$/            ;;/;}' _rm
R_BODY="$(jq -c '.data |= map(.position = 1280)' <<<"$(r_resp 501,502 null 600 false)")" \
  rrun "$_rm" reorder --ids 501,502 --placement top
eq "control: with the order gate removed, tied positions read as SUCCESS" "0" "$rc"
_rmut posnum '/the ORDER the board wrote is UNMEASURED/{s/_kbc_unverified/: _kbc_unverified/;}' _rm
R_BODY='{"data":[{"id":501},{"id":502}],"meta":{"workflow_stage_id":48,"before_task_id":null,"after_task_id":600,"renumbered":false}}' \
  rrun "$_rm" reorder --ids 501,502 --placement top
eq "control: with the numeric leg removed, a positionless echo reads as SUCCESS" "0" "$rc"
eq "…printing null positions for every row — the echo this verb exists to refuse" "[null,null]" \
   "$(jq -c '[.ranked[].position]' <<<"$out")"

echo "-- ⭐ …and the ACHIEVED PLACEMENT is read out of the meta, per placement form --"
R_BODY="$(r_resp 501 400 600 false)" kbc reorder --ids 501 --placement top
eq "top: a card left BEFORE the block → rc 1"              "1" "$rc"
eq "top: …names the key and both values"                   "true" \
   "$(has 'landed with before_task_id=400, where this call asked for before_task_id=null' "$err")"
eq "top: …saying the status is not the placement"          "true" \
   "$(has 'The status is not the placement; the read-back is' "$err")"
eq "top: …and nothing on stdout"                           ""  "$out"
R_BODY="$(r_resp 501 400 600 false)" kbc reorder --ids 501 --placement bottom
eq "bottom: a card left AFTER the block → rc 1"            "1" "$rc"
eq "bottom: …names after_task_id"                          "true" \
   "$(has 'landed with after_task_id=600, where this call asked for after_task_id=null' "$err")"
R_BODY="$(r_resp 501 400 700 false)" kbc reorder --ids 501 --before-task 600
eq "--before-task 600: the board says the block landed before 700 → rc 1" "1" "$rc"
eq "…names the anchor that was asked for"                  "true" \
   "$(has 'landed with after_task_id=700, where this call asked for after_task_id=600' "$err")"
R_BODY="$(r_resp 501 300 600 false)" kbc reorder --ids 501 --after-task 400
eq "--after-task 400: the board says the block landed after 300 → rc 1" "1" "$rc"
eq "…names the anchor that was asked for"                  "true" \
   "$(has 'landed with before_task_id=300, where this call asked for before_task_id=400' "$err")"
# The positive control for all four: the SAME bin, the SAME calls, a meta that agrees.
R_BODY="$(r_resp 501 null 600 false)" kbc reorder --ids 501 --placement top
eq "control: top with no card before the block → rc 0"     "0" "$rc"
R_BODY="$(r_resp 501 400 null false)" kbc reorder --ids 501 --placement bottom
eq "control: bottom with no card after the block → rc 0"   "0" "$rc"
R_BODY="$(r_resp 501 300 600 false)" kbc reorder --ids 501 --before-task 600
eq "control: --before-task 600 bracketed by 600 → rc 0"    "0" "$rc"
R_BODY="$(r_resp 501 400 700 false)" kbc reorder --ids 501 --after-task 400
eq "control: --after-task 400 bracketed by 400 → rc 0"     "0" "$rc"
_rmut bracket '/The status is not the placement/{n;s/^        return 1$/        :/;}' _rm
R_BODY="$(r_resp 501 400 600 false)" rrun "$_rm" reorder --ids 501 --placement top
eq "control: with that comparison removed the wrong placement reads as SUCCESS" "0" "$rc"

echo "-- ⚠ a RENUMBER is not N moves, and is never reported as movement --"
R_BODY="$(r_resp 501 null 600 true)" kbc reorder --ids 501 --placement top
eq "renumbered=true: still rc 0 — the placement landed"    "0" "$rc"
eq "renumbered=true: called out on stderr in the board's own terms" "true|true" \
   "$(has 'NO card' "$err")|$(has 'rank changed by it' "$err")"
eq "renumbered=true: …named as ONE event, not as N moves"  "true" \
   "$(has 'ONE lane.cards_renumbered event rather than as N moves' "$err")"
eq "⭐ renumbered=true: the ranked list is still ONLY the card this call ranked" "[501]" \
   "$(jq -c '[.ranked[].id]' <<<"$out")"
eq "renumbered=true: …and the flag rides stdout for a machine reader" "true" \
   "$(jq -c '.renumbered' <<<"$out")"
# The negative control that makes the line attributable: the same call, renumbered=false.
R_BODY="$(r_resp 501 null 600 false)" kbc reorder --ids 501 --placement top
eq "control: renumbered=false says nothing about a renumber" "false|false" \
   "$(has 'lane.cards_renumbered' "$err")|$(jq -c '.renumbered' <<<"$out")"

echo "-- a 2xx nothing can be read out of is an UNVERIFIED WRITE, never a printed rank --"
R_BODY='{"meta":{"workflow_stage_id":48,"before_task_id":null,"after_task_id":600,"renumbered":false}}' \
  kbc reorder --ids 501 --placement top
eq "reorder: a 2xx with no ranked-card list → rc 3"        "3" "$rc"
eq "reorder: …named an UNVERIFIED WRITE, not a failure"    "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "reorder: …says where those cards sit is UNMEASURED"    "true" "$(has 'is UNMEASURED' "$err")"
eq "reorder: …and nothing on stdout"                       ""  "$out"
R_BODY='{"data":{"id":501}}' kbc reorder --ids 501 --placement top
eq "reorder: a .data that is not a LIST → rc 3, not an empty rank" "3" "$rc"
R_BODY="$(jq -c 'del(.meta)' <<<"$R_OK_TOP")" kbc reorder --ids 501,502 --placement top
eq "reorder: a collection with NO meta → rc 3"             "3" "$rc"
eq "reorder: …names the ACHIEVED PLACEMENT as the thing unmeasured" "true" \
   "$(has 'ACHIEVED placement' "$err")"
R_BODY='not json at all' kbc reorder --ids 501 --placement top
eq "reorder: a 2xx that is not JSON → rc 3, no jq parse error leaking" "3|false" \
   "$rc|$(has 'parse error' "$err")"
R_HTTP=422 R_BODY='{"message":"All ids must be in the same workflow stage; got stage ids 35, 36."}' \
  kbc reorder --ids 501,502 --placement top
eq "reorder: the board's own 422 is RELAYED at rc 1, not re-derived here" "1" "$rc"
eq "reorder: …with the server's message on stderr"         "true" \
   "$(has 'must be in the same workflow stage' "$err")"
eq "reorder: …and nothing on stdout"                       ""  "$out"

echo "-- the value-taking flags reject an EMPTY value (the class kb_require_value owns) --"
for _f in --ids --placement --before-task --after-task; do
    kbc reorder "$_f" ""
    eq "reorder $_f \"\" → rc 2, nothing sent"             "2|0" "$rc|$(kb_stub_total)"
    eq "reorder $_f \"\" names the flag"                   "true" \
       "$(has "$_f requires a non-empty value" "$err")"
done
kbc reorder --ids
eq "reorder: a trailing flag with no argument names the flag, not set -u" "2|false" \
   "$rc|$(has 'unbound variable' "$err")"
kbc reorder --ids 501 --placement top --nonsense x
eq "reorder: an unknown arg is rc 2 before any request" "2|0" "$rc|$(kb_stub_total)"

echo "== reorder --task --up N / --down N / --push [--within-tag T] — ONE request, resolved by the board (card#10922) =="
# THE GAP: every `reorder` needed an anchor, so "up one place" was list, sort, find the
# neighbour, then --before-task — two calls that race a concurrent reorder, written again by
# every caller. The board now resolves the relative move and the scope under its stage lock in
# ONE request (kanban card#10926: `steps`, `within`, `placement` + `within`).
#
# ⛔ WHAT THESE LEGS CAN AND CANNOT MEASURE. The fixtures below model a column
#     301 lane:C · 302 (foreign) · 303 lane:C · 304 (foreign) · 305 lane:C
# and hand back what the board's reorder docblock says it answers for each move. Skipping the
# interleaved foreign cards, clamping at the scope's edge, and keeping a card already first where
# it is are the BOARD's behaviour, pinned by kanban's own TaskReorderRelativeTest; nothing here
# can re-derive them without a second copy of the board's rule. What is measured here is this
# tool's half: the request says exactly what was asked (the scope included), exactly ONE request
# goes out (no neighbour lookup), and the answer is ruled on and reported from `meta`.

# r_rel <id> <before|null> <after|null> <moved> <clamped> — a `steps` answer: one card, meta
# carrying moved/clamped, which only a steps request is answered with.
r_rel() {
    jq -nc --argjson id "$1" --argjson b "$2" --argjson a "$3" --argjson m "$4" --argjson c "$5" \
       '{data: [{id: $id, name: "card \($id)", workflow_stage_id: 48, swimlane_id: null, position: 2048}],
         meta: {workflow_stage_id: 48, before_task_id: $b, after_task_id: $a, renumbered: false,
                moved: $m, clamped: $c}}'
}
rbody() { kb_stub_bodies PUT '/tasks/reorder.json'; }
WC='tags:"lane:C"'

echo "-- up and down INSIDE a tag scope, skipping the interleaved foreign cards --"
# 303 up one among lane:C passes 302 (foreign) and lands immediately before 301.
R_BODY="$(r_rel 303 null 301 -1 false)" kbc reorder --task 303 --up 1 --within-tag lane:C
eq "--up 1 --within-tag: rc 0"                                  "0" "$rc"
eq "--up 1 --within-tag: exactly ONE request, the PUT — no neighbour lookup" "1|1" \
   "$(kb_stub_total)|$(kb_stub_count PUT '/tasks/reorder.json')"
eq "--up 1 --within-tag: the body is ids + steps (negative = up) + within, nothing else" \
   "{\"ids\":\"303\",\"steps\":-1,\"within\":$(jq -n --arg w "$WC" '$w')}" "$(jq -c . <<<"$(rbody)")"
eq "--up 1 --within-tag: says how far it moved, among what"     "true" \
   "$(has "card 303 moved up 1 place(s) among the cards of its column tagged 'lane:C'" "$err")"
eq "--up 1 --within-tag: stdout carries the board's moved/clamped" '{"moved":-1,"clamped":false}' \
   "$(jq -c '{moved, clamped}' <<<"$out")"
eq "--up 1 --within-tag: …and the bracket the board reported"  '[null,301]' \
   "$(jq -c '[.before_task_id, .after_task_id]' <<<"$out")"
# 303 down one among lane:C passes 304 (foreign) and lands immediately after 305.
R_BODY="$(r_rel 303 305 null 1 false)" kbc reorder --task 303 --down 1 --within-tag lane:C
eq "--down 1 --within-tag: rc 0, steps is POSITIVE"             "0|1" "$rc|$(jq -c '.steps' <<<"$(rbody)")"
eq "--down 1 --within-tag: the scope rides the request"         "$WC" "$(jq -r '.within' <<<"$(rbody)")"
eq "--down 1 --within-tag: says down"                           "true" \
   "$(has "card 303 moved down 1 place(s)" "$err")"
# card#10922 review round 2: 303 has only ONE lane:C sibling above it (301), so --up 2 in this
# scope CLAMPS at 1 place — it cannot give moved:-2 without a fourth tagged card above 303 that
# this column does not have. resolveRelative: from=1 (303's index among [301,303,305]),
# to=max(0, 1-2)=0, moved=0-1=-1, clamped=(-1 != -2)=true.
R_BODY="$(r_rel 303 null 301 -1 true)" kbc reorder --task 303 --up 2 --within-tag lane:C
eq "--up 2: steps is the board's own key, sent as asked"        "-2" "$(jq -c '.steps' <<<"$(rbody)")"
eq "--up 2: clamps at the scope's edge (only one sibling above)" "true" \
   "$(has "--up 2 CLAMPED — card 303 moved up 1 place(s), not 2, and is now first among the cards of its column tagged 'lane:C'" "$err")"

echo "-- clamp at BOTH edges: rc 0 and a named message, driven by meta.clamped --"
R_BODY="$(r_rel 303 null 301 -1 true)" kbc reorder --task 303 --up 5 --within-tag lane:C
eq "up past the top: rc 0, still one PUT"                       "0|1" "$rc|$(kb_stub_total)"
eq "up past the top: CLAMPED, how far it really went, now first" "true" \
   "$(has "--up 5 CLAMPED — card 303 moved up 1 place(s), not 5, and is now first among the cards of its column tagged 'lane:C'" "$err")"
R_BODY="$(r_rel 303 305 null 1 true)" kbc reorder --task 303 --down 5 --within-tag lane:C
eq "down past the bottom: rc 0"                                 "0" "$rc"
eq "down past the bottom: CLAMPED, now last"                    "true" \
   "$(has "--down 5 CLAMPED — card 303 moved down 1 place(s), not 5, and is now last among" "$err")"
R_BODY="$(r_rel 301 null 302 0 true)" kbc reorder --task 301 --up 1 --within-tag lane:C
eq "already first: rc 0"                                        "0" "$rc"
eq "already first: named as a clamp that did not move the card" "true" \
   "$(has "--up 1 CLAMPED — card 301 is already first among the cards of its column tagged 'lane:C', so it did not move and nothing was written" "$err")"
# card#10922 review round 2 (MINOR 3): a clamped moved:0 reply is the server's own "not a
# reorder" case (BoardPositionService::placeInStage) — the CLAMPED line above is the only stderr
# summary; the generic "N card(s) ranked …" line must not ALSO print, which would describe the
# same no-op as a write that happened. stdout is unaffected either way.
eq "already first: the 'N card(s) ranked' line is SKIPPED for this no-op" "false" \
   "$(has 'card(s) ranked in stage' "$err")"
eq "already first: stdout still carries the {meta, ranked} object, unaffected" "true" \
   "$(jq 'has("ranked") and has("workflow_stage_id")' <<<"$out")"
eq "already first: …with the unchanged card as the one ranked item" "1" \
   "$(jq '.ranked | length' <<<"$out")"
_rmut announcenoop 's/^    if \[\[ -n "\$steps" && "\$n_moved" == "0" \]\]; then$/    if false; then/' _rm
R_BODY="$(r_rel 301 null 302 0 true)" rrun "$_rm" reorder --task 301 --up 1 --within-tag lane:C
eq "control: with the skip removed, the misleading 'ranked' line reappears on a no-op" "true" \
   "$(has 'card(s) ranked in stage' "$err")"
# The negative control that makes the message attributable to meta.clamped, not to the flags —
# rebuilt on a reply the board CAN send. `BoardPositionService::resolveRelative` sets
# `clamped = (moved != steps)`, so clamped=false needs moved == steps EXACTLY: a full, unclamped
# 5-place move. The shared 3-card lane:C scope above (301/303/305) cannot host one — 303 has only
# ONE lane:C sibling above it, so --up 5 there clamps at moved=-1 (the CLAMPED case just above),
# never moved=-5. card#10922 review round 2: rewording this header is not enough — the fixture
# itself has to be one the modelled scope can send, so THIS ONE CONTROL pictures a WIDER lane:C
# scope instead, with at least five tagged siblings above 303 (the request is the identical
# --up 5 --within-tag lane:C); 1290 stands for whichever tagged sibling would land immediately
# above 303 there — it is not one of the five cards modelled elsewhere in this file.
R_BODY="$(r_rel 303 null 1290 -5 false)" kbc reorder --task 303 --up 5 --within-tag lane:C
eq "control: a full, unclamped move (moved == steps) says no CLAMPED" "0|false" \
   "$rc|$(has 'CLAMPED' "$err")"

echo "-- meta self-contradiction (clamped != (moved != steps)) is UNVERIFIED, never trusted --"
# The board's own rule, read out of BoardPositionService::resolveRelative, is
# clamped = (moved != steps). steps=-5, moved=-1 (a PARTIAL move) with clamped=false breaks that
# rule — the board would have had to set clamped=true here — so this reply is not a measurement
# of a wrong move, it is evidence the reply itself cannot be trusted.
R_BODY="$(r_rel 303 null 301 -1 false)" kbc reorder --task 303 --up 5 --within-tag lane:C
eq "contradiction: rc 3 UNVERIFIED, nothing on stdout"          "3|" "$rc|$out"
eq "contradiction: named self-contradictory, NOT a HARD FAILURE" "true|false" \
   "$(has 'self-contradictory' "$err")|$(has 'HARD FAILURE' "$err")"
eq "contradiction: names the board's own rule"                  "true" \
   "$(has 'clamped = (moved != steps)' "$err")"
_rmut relcontradiction 's/^            elif .clamped != (.moved != \$s) then "contradiction"$/            elif false then "contradiction"/' _rm
R_BODY="$(r_rel 303 null 301 -1 false)" rrun "$_rm" reorder --task 303 --up 5 --within-tag lane:C
eq "control: with the contradiction check removed, the impossible reply reads as SUCCESS" "0|true" \
   "$rc|$(has 'moved up 1 place(s)' "$err")"

echo "-- --push within a scope: placement top + within, and the bracket is NOT compared --"
# card#10922 review round 3 (MINOR M1): 300 is NOT one of the five modelled cards (301…305) —
# labelled explicitly, the way the -5 control above is, rather than left to look like a sixth
# real card. It stands for a foreign card sitting above 301 in a WIDER imagined column, there
# only to make "a foreign card above the scope" concrete; the request and the lane:C scope are
# real, only 300 itself is invented.
R_BODY="$(r_resp 305 300 301 false)" kbc reorder --task 305 --push --within-tag lane:C
eq "--push --within-tag: rc 0, one PUT"                         "0|1" "$rc|$(kb_stub_total)"
eq "--push --within-tag: the body is ids + placement top + within" \
   "{\"ids\":\"305\",\"placement\":\"top\",\"within\":$(jq -n --arg w "$WC" '$w')}" "$(jq -c . <<<"$(rbody)")"
eq "--push --within-tag: a foreign card above the scope is not a HARD FAILURE" "false" \
   "$(has 'HARD FAILURE' "$err")"
eq "--push --within-tag: says the bracket is reported, not compared" "true" \
   "$(has 'The bracket below is reported, not compared' "$err")"
_rmut scopedbracket 's/^    if \[\[ -z "\$steps" && -z "\$within" \]\]; then$/    if :; then/' _rm
R_BODY="$(r_resp 305 300 301 false)" rrun "$_rm" reorder --task 305 --push --within-tag lane:C
eq "control: comparing that bracket against 'first in the COLUMN' reds a correct push" "1" "$rc"

echo "-- no scope: parity with the column order (the board's own, as today) --"
# card#10922 review round 2: unscoped, the members are the WHOLE column [301,302,303,304,305], not
# just the lane:C subset — resolveRelative: from=2 (303's index in the full column), steps=-1,
# to=1, mode='before' anchor=siblings[1]=302 (siblings = the column minus 303). bracketsAround
# then reads before_task_id=301 (the last untouched card below the new position), after_task_id=
# 302 — NOT before_task_id=null, which was the (scoped) bracket for a DIFFERENT request above.
R_BODY="$(r_rel 303 301 302 -1 false)" kbc reorder --task 303 --up 1
eq "--up 1, no scope: rc 0"                                     "0" "$rc"
eq "--up 1, no scope: the body carries NO within"               '["ids","steps"]' "$(jq -c 'keys' <<<"$(rbody)")"
eq "--up 1, no scope: reported among its column"                "true" \
   "$(has 'card 303 moved up 1 place(s) among its column.' "$err")"
R_BODY="$(r_resp 303 null 301 false)" kbc reorder --task 303 --push
eq "--push, no scope: the SAME body as --ids X --placement top" '{"ids":"303","placement":"top"}' \
   "$(jq -c . <<<"$(rbody)")"
eq "--push, no scope: rc 0"                                     "0" "$rc"
R_BODY="$(r_resp 303 301 302 false)" kbc reorder --task 303 --push
eq "--push, no scope: a card left above it IS a HARD FAILURE (the top bracket gate applies)" "1|true" \
   "$rc|$(has 'landed with before_task_id=301, where this call asked for before_task_id=null' "$err")"
# card#10922 review round 3 (MINOR M1): 901 is NOT one of the five modelled cards either, and
# neither is its neighbour 302 here — this leg tests ONLY that --task resolves an external id
# through the same resolver --ids does; 901/302 are placeholders from a DIFFERENT, unmodelled
# column, chosen simply to be distinct from 301…305 so a resolver bug reusing the wrong id could
# not accidentally pass by coinciding with a real one.
R_BODY="$(r_rel 901 null 302 -1 false)" kbc reorder --task EXT-A --up 1
eq "--task takes an external id through the same resolver"      '0|1|"901"' \
   "$rc|$(kb_stub_count GET '/tasks/search.json')|$(jq -c '.ids' <<<"$(rbody)")"

echo "-- moving by 0 places is a no-op: a message, rc 0, and NO request --"
for _n in 0 000; do
    kbc reorder --task EXT-A --up "$_n" --within-tag lane:C
    eq "--up $_n: rc 0, nothing sent (not even the id lookup)" "0|0" "$rc|$(kb_stub_total)"
    eq "--up $_n: says so"                                     "true|true" \
       "$(has '--up 0 moves card' "$err")|$(has 'nothing was sent' "$err")"
done
kbc reorder --task 303 --down 0
eq "--down 0: rc 0, nothing sent, nothing on stdout"            "0|0|" "$rc|$(kb_stub_total)|$out"
eq "--down 0: named as nothing to do"                           "true" \
   "$(has '--down 0 moves card' "$err")"
_rmut zerostep 's/^        if \[\[ -z "\$n_raw" \]\]; then$/        if false; then/' _rm
R_BODY="$(r_rel 303 null 302 0 true)" rrun "$_rm" reorder --task 303 --down 0
eq "control: with the no-op guard removed, --down 0 reaches the wire" "1" "$(kb_stub_count PUT '/tasks/reorder.json')"

echo "-- a malformed --within-tag is refused BEFORE --up 0 / --down 0 is read as a no-op --"
# card#10922 review: the quote check used to sit AFTER the zero no-op, so a bad scope on a
# zero-place move slipped through silently at rc 0. It is now the first thing checked.
kbc reorder --task 303 --up 0 --within-tag 'a"b'
eq "--up 0 with a quote-carrying --within-tag: rc 2, NOT the zero no-op" "2|0" \
   "$rc|$(kb_stub_total)"
eq "…named as the scope refusal, never as 'nothing to do'"     "true|false" \
   "$(has 'contains a double quote' "$err")|$(has 'moves card' "$err")"
_rmut withinquote0 '/^    local within=""$/{n;n;n;n;s/^            return 2$/            :/;}' _rm
rrun "$_rm" reorder --task 303 --up 0 --within-tag 'a"b'
eq "control: with the quote check bypassed, the same call reaches the zero no-op instead" "0|true" \
   "$rc|$(has 'moves card' "$err")"

echo "-- refused OFFLINE, nothing sent: malformed relative moves --"
for _argv in "--task 303 --up -1" "--task 303 --up abc" "--task 303 --down 1.5" \
             "--task 303 --up 1234567890" \
             "--task 303 --up 1 --down 1" "--task 303 --push --up 1" \
             "--ids 303 --up 1" "--ids 303 --push" "--up 1" \
             "--task 303 --placement top" "--task 303 --after-task 301" \
             "--ids 303 --placement top --within-tag lane:C" \
             "--ids 303 --before-task 301 --within-tag lane:C"; do
    read -ra _a <<<"$_argv"
    kbc reorder "${_a[@]}"
    eq "reorder $_argv: rc 2, nothing sent"                     "2|0" "$rc|$(kb_stub_total)"
done
echo "-- over 9 digits: the hint names THIS direction's own edge, never the other one's --"
kbc reorder --task 303 --up 1234567890
eq "--up over 9 digits: hints --push (the UP edge)"            "true|false" \
   "$(has 'to put the card first use --push' "$err")|$(has 'put the card last' "$err")"
kbc reorder --task 303 --down 1234567890
eq "--down over 9 digits: hints --placement bottom, NEVER --push" "true|false" \
   "$(has 'to put the card last use --ids 303 --placement bottom' "$err")|$(has 'use --push' "$err")"
_rmut wrongedgehint '/local edge_hint/{n;s/^            if \[\[ -n "\$up" \]\]; then$/            if true; then/}' _rm
rrun "$_rm" reorder --task 303 --down 1234567890
eq "control: with the direction check collapsed, --down wrongly hints --push too" "true" \
   "$(has 'use --push' "$err")"
kbc reorder --task 303 --up -1
eq "--up -1: a sign is refused, not read as the other direction" "true" \
   "$(has "--up takes a number of places (0 or more, digits only), got '-1'" "$err")"
kbc reorder --ids 303 --up 1
eq "--up with --ids: names --task as the subject"               "true" \
   "$(has '--up moves ONE card and takes --task <id-or-ext>, not --ids' "$err")"
kbc reorder --up 1
eq "--up with no --task: rc 2, and the refusal names --task"   "2|true" \
   "$rc|$(has '--task <id-or-ext> with --up N' "$err")"
kbc reorder --task 303 --placement top
eq "--task with --placement: says which flags --task goes with" "true|false" \
   "$(has '--task goes with --up N, --down N or --push' "$err")|$(has 'has a member that names no card' "$err")"
# card#10922 review round 4: this return 2 is not what SETS the rc — --ids is blank whenever
# --task is used instead, so the later blank-ids check (below, in the --ids member loop) ALSO
# returns 2 on this exact call, whether or not this check ever ran. rc alone cannot prove this
# check matters. What it DOES control is whether execution stops at its own message: observed
# directly, deleting ONLY this return 2 leaves the echo just above it firing (echo was never
# touched) and falls through into the blank-ids check too, so BOTH refusals print — the base leg
# shows exactly ONE message (this one), the control shows BOTH, and that a second, unrelated
# refusal now cascades in at all is the proof this return 2 was doing real work.
# --task 303 --after-task 301 (in the offline-refusal loop above) hits this SAME check — no
# separate control for it, since it is the identical branch under a different anchor flag.
_rmut taskanchor '/reorder --task goes with --up N, --down N or --push/{n;s/^            return 2$/            :/;}' _rm
rrun "$_rm" reorder --task 303 --placement top
eq "control: with ONLY this return 2 removed, rc is UNCHANGED at 2 — but a SECOND, unrelated refusal now cascades in too" \
   "2|true|true" \
   "$rc|$(has '--task goes with --up N, --down N or --push' "$err")|$(has 'has a member that names no card' "$err")"
kbc reorder --ids 303 --placement top --within-tag lane:C
eq "--within-tag beside --placement: scopes the relative forms only" "true" \
   "$(has '--within-tag scopes --up, --down and --push only' "$err")"
kbc reorder --task 303 --push --up 1
eq "--push with --up: TWO placements, named"                    "true" \
   "$(has 'takes EXACTLY ONE placement and got --up --push' "$err")"
kbc reorder --task 303 --up 1 --within-tag 'a"b'
eq "--within-tag carrying a double quote: rc 2, nothing sent"   "2|0" "$rc|$(kb_stub_total)"
eq "…named as a scope the filter cannot spell"                  "true" \
   "$(has 'contains a double quote' "$err")"
kbc reorder --task 303 --up abc
eq "--up abc: rc 2, its own wording (not just rc) — same guard --down 1.5 hits above" "2|true" \
   "$rc|$(has "--up takes a number of places (0 or more, digits only), got 'abc'" "$err")"
_rmut sign 's/^        if ! kb_ere_match "\$n_raw" '"'"'\^\[0-9\]+\$'"'"'; then$/        if false; then/' _rm
rrun "$_rm" reorder --task 303 --up abc
eq "control: with the digits guard removed, a non-number is NOT refused offline" "false" \
   "$(has 'takes a number of places' "$err")"
_rmut idsrel '/moves ONE card and takes --task <id-or-ext>, not --ids/{n;s/^            return 2$/            :/;}' _rm
R_BODY="$(r_rel 303 null 302 -1 false)" rrun "$_rm" reorder --ids 303 --task 303 --up 1
eq "control: with the --ids refusal removed the call reaches the wire" "1" "$(kb_stub_count PUT '/tasks/reorder.json')"
_rmut withinanchor '/--within-tag scopes --up, --down and --push only/{n;s/^            return 2$/            :/;}' _rm
R_BODY="$(r_resp 303 null 301 false)" rrun "$_rm" reorder --ids 303 --placement top --within-tag lane:C
eq "control: with the --within-tag refusal removed the call reaches the wire" "1" "$(kb_stub_count PUT '/tasks/reorder.json')"
for _f in --task --up --down --within-tag; do
    kbc reorder "$_f" ""
    eq "reorder $_f \"\" → rc 2, nothing sent, names the flag" "2|0|true" \
       "$rc|$(kb_stub_total)|$(has "$_f requires a non-empty value" "$err")"
done

echo "-- GATE 4 DECISION TABLE (card#10922 review round 3) — every DELETABLE branch, evaluation order --"
# THE MUST-FIX, THIRD ROUND RUNNING: round 2's non-integer leg (moved:-1.5, clamped:false) fell
# into the CONTRADICTION branch once its own guard was deleted — also rc 3, so a bare rc==3
# assertion could not tell the guard was gone. That is not a one-off: MOST of gate 4's branches
# share rc 3 (unread, contradiction) or rc 1 (every overrun leaf) with a SIBLING branch, so an
# assertion that only checks rc is structurally unable to prove any of them individually
# load-bearing. This block is the fix, done once, exhaustively: every branch that can be DELETED
# below gets its own leg AND a wording assertion (not just an rc), plus a control that removes
# ONLY that branch. Row 9 (`else`) has neither — a terminal fallback is not a branch a mutation
# can remove and leave a DIFFERENT fallback behind, so it is listed for completeness, not tested.
#
# ⛔ THIS TABLE IS A HAND ENUMERATION of the `rel_verdict` jq pipeline in `bin/kbcard`'s
# `cmd_reorder`, not something either file derives from the other. A branch added to that jq
# expression makes NOTHING here fail — there is no population check tying this table's row count
# to the pipeline's — so re-derive this table BY HAND, against the jq itself, whenever gate 4
# changes, rather than trusting it still matches.
#
#   #  branch (jq, in evaluation order)                       | outcome        | leg                              | control
#   -- ------------------------------------------------------ | -------------- | --------------------------------- | ---------------
#   1  (.moved|type) != "number"                               | unread (rc 3)  | moved:null, clamped:false          | relmovedtype
#   2  (.clamped|type) != "boolean"                             | unread (rc 3)  | moved:-1, clamped:null             | relclampedtype
#   3  moved is a number but not an integer (moved != floor)    | unread (rc 3)  | moved:-1.5, clamped:TRUE           | relfloor
#   4  steps<0 and moved>0      (up, wrong direction)           | overrun (rc 1) | steps=-1, moved:1,  clamped:true   | relleafup1
#   5  steps<0 and moved<steps  (up, too far)                   | overrun (rc 1) | steps=-1, moved:-2, clamped:true   | relleafup2
#   6  steps>0 and moved<0      (down, wrong direction)         | overrun (rc 1) | steps=1,  moved:-1, clamped:true   | relleafdown1
#   7  steps>0 and moved>steps  (down, too far)                 | overrun (rc 1) | steps=1,  moved:3,  clamped:true   | relleafdown2
#   8a clamped:false, moved != steps                            | contradiction  | steps=-2, moved:-1, clamped:false  | relcontradiction
#   8b clamped:true,  moved == steps                            | contradiction  | steps=-1, moved:-1, clamped:true   | relcontradiction (same mutant, 2nd leg)
#   9  else — NO leg/control: nothing here removes a terminal fallback and leaves a different one
#
# ⛔ THE ROWS ABOVE ARE NOT SYMMETRIC IN WHAT "DELETED" MEANS TO REACH. Deleting row 3's guard
# falls through to OK only because its leg uses clamped:TRUE (a clamped:false leg here — the
# ORIGINAL round-2 mistake — falls through to CONTRADICTION instead, which is ALSO rc 3: the exact
# bug this whole block exists to stop recurring). Deleting row 2's guard (clamped mistyped) can
# NEVER reach OK, whatever the leg — but it does NOT always land on contradiction either: `.clamped
# != (moved != $s)` further down compares a non-boolean clamped against a genuine boolean, and
# jq's `!=` never considers those equal, so a mistyped clamped never satisfies "ok" — but a moved
# that ALSO overruns (e.g. moved:1, clamped:null, steps:-1) reaches OVERRUN first, since that
# branch is evaluated earlier and does not read clamped at all. The true claim is narrower than
# "always contradiction": row 2's guard gone NEVER reaches ok, landing on overrun or contradiction
# depending on moved — and it is precisely because BOTH remaining outcomes are non-ok that row 2's
# control asserts the WORDING, not the rc: proof the row still MATTERS even where "a different rc"
# is not reliably available as the signal (this test's OWN fixture, moved:-1 with steps:-2, always
# lands on contradiction specifically — it does not exercise the overrun-instead case, which is
# NAMED here rather than left for a future round to find). Deleting row 1's guard (moved mistyped)
# is different again: `.moved | . != floor` a few lines later calls `floor` on that same mistyped
# value UNGUARDED, which is a jq type error, not a clean fall-through — the guard exists BECAUSE
# downstream arithmetic assumes it already ran. ⚠ AND THE PUT HAS ALREADY BEEN SENT BY THE TIME
# GATE 4 RUNS — rel_verdict rules on the response of a write the server has ALREADY APPLIED, so
# this guard's failure mode without it is not "refuse before writing", it is "crash AFTER writing,
# with no read-back of what landed" — precisely the UNVERIFIED-WRITE shape rc 3 exists to name,
# reached here by a crash instead of a clean branch. Row 1's control therefore asserts the row's
# own wording is GONE (proof the guard fired originally) AND that the outcome is NOT this file's
# own rc 3 (proof something else happened) — see the leg below for the exact rc/stderr observed.

echo "-- row 1: moved is missing or not a number --"
R_BODY="$(r_rel 303 null 302 null false)" kbc reorder --task 303 --up 1
eq "row1 leg: rc 3 UNVERIFIED, nothing on stdout"                "3|" "$rc|$out"
eq "row1 leg: the UNREAD wording, not the contradiction one"     "true|false" \
   "$(has 'no integer moved and boolean clamped' "$err")|$(has 'self-contradictory' "$err")"
_rmut relmovedtype 's/(\.moved | type) != "number"/false/' _rm
R_BODY="$(r_rel 303 null 302 null false)" rrun "$_rm" reorder --task 303 --up 1
eq "control: with ONLY the moved-type check removed, row1's OWN wording no longer appears" "false" \
   "$(has 'no integer moved and boolean clamped' "$err")"
# card#10922 review round 4: asserting only that the wording is gone does not say WHAT happened
# instead. What actually happens, observed directly: `jq` itself errors on the unguarded `floor`
# a few lines later (a type error, "number required"), and under this file's `set -euo pipefail`
# that aborts the whole call — rc 5 (jq's own runtime-error code), never this file's rc 3.
eq "…and it is NOT this file's own rc 3 (it crashed instead, before ruling on anything)" "true" \
   "$([[ "$rc" != 3 ]] && echo true || echo false)"
eq "…specifically jq's own runtime error, not a silently swallowed one"                  "true" \
   "$(has 'jq: error' "$err")"

echo "-- row 2: clamped is missing or not a boolean (moved itself is fine) --"
R_BODY="$(r_rel 303 null 302 -1 null)" kbc reorder --task 303 --up 2
eq "row2 leg: rc 3 UNVERIFIED"                                    "3" "$rc"
eq "row2 leg: the UNREAD wording, not the contradiction one"     "true|false" \
   "$(has 'no integer moved and boolean clamped' "$err")|$(has 'self-contradictory' "$err")"
_rmut relclampedtype 's/(\.clamped | type) != "boolean"/false/' _rm
R_BODY="$(r_rel 303 null 302 -1 null)" rrun "$_rm" reorder --task 303 --up 2
eq "control: with ONLY the clamped-type check removed, this STILL reds — but rc alone can't" \
   "3" "$rc"
eq "…tell: it is now a CONTRADICTION, never row2's own UNREAD wording (the wording can tell)" \
   "false|true" "$(has 'no integer moved and boolean clamped' "$err")|$(has 'self-contradictory' "$err")"

echo "-- row 3: moved is a number but not an integer --"
R_BODY="$(r_rel 303 null 302 -1.5 true)" kbc reorder --task 303 --up 2
eq "row3 leg: rc 3 UNVERIFIED"                                    "3" "$rc"
eq "row3 leg: the UNREAD wording"                                 "true" \
   "$(has 'no integer moved and boolean clamped' "$err")"
_rmut relfloor 's/^            elif (\.moved | \. != floor) then "unread"$/            elif false then "unread"/' _rm
R_BODY="$(r_rel 303 null 302 -1.5 true)" rrun "$_rm" reorder --task 303 --up 2
eq "control: with ONLY the non-integer check removed (clamped:true keeps this OFF contradiction too), this reads as SUCCESS" \
   "0|true" "$rc|$(has 'moved up 1.5 place(s)' "$err")"

echo "-- row 4: overrun, UP, wrong direction (steps<0, moved>0) --"
R_BODY="$(r_rel 303 null 302 1 true)" kbc reorder --task 303 --up 1
eq "row4 leg: rc 1 HARD FAILURE"                                  "1|true" "$rc|$(has 'HARD FAILURE' "$err")"
_rmut relleafup1 's/(\.moved > 0 or \.moved < \$s)/(false or .moved < $s)/' _rm
R_BODY="$(r_rel 303 null 302 1 true)" rrun "$_rm" reorder --task 303 --up 1
eq "control: with ONLY the up-wrong-direction leaf removed, this reads as SUCCESS" "0" "$rc"

echo "-- row 5: overrun, UP, too far (steps<0, moved<steps) --"
R_BODY="$(r_rel 303 null 302 -2 true)" kbc reorder --task 303 --up 1
eq "row5 leg: rc 1 HARD FAILURE"                                  "1|true" "$rc|$(has 'HARD FAILURE' "$err")"
_rmut relleafup2 's/(\.moved > 0 or \.moved < \$s)/(.moved > 0 or false)/' _rm
R_BODY="$(r_rel 303 null 302 -2 true)" rrun "$_rm" reorder --task 303 --up 1
eq "control: with ONLY the up-too-far leaf removed, this reads as SUCCESS" "0" "$rc"

echo "-- row 6: overrun, DOWN, wrong direction (steps>0, moved<0) --"
R_BODY="$(r_rel 303 null 302 -1 true)" kbc reorder --task 303 --down 1
eq "row6 leg: rc 1 HARD FAILURE"                                  "1|true" "$rc|$(has 'HARD FAILURE' "$err")"
_rmut relleafdown1 's/(\.moved < 0 or \.moved > \$s)/(false or .moved > $s)/' _rm
R_BODY="$(r_rel 303 null 302 -1 true)" rrun "$_rm" reorder --task 303 --down 1
eq "control: with ONLY the down-wrong-direction leaf removed, this reads as SUCCESS" "0" "$rc"

echo "-- row 7: overrun, DOWN, too far (steps>0, moved>steps) --"
R_BODY="$(r_rel 303 null 302 3 true)" kbc reorder --task 303 --down 1
eq "row7 leg: rc 1 HARD FAILURE"                                  "1|true" "$rc|$(has 'HARD FAILURE' "$err")"
_rmut relleafdown2 's/(\.moved < 0 or \.moved > \$s)/(.moved < 0 or false)/' _rm
R_BODY="$(r_rel 303 null 302 3 true)" rrun "$_rm" reorder --task 303 --down 1
eq "control: with ONLY the down-too-far leaf removed, this reads as SUCCESS" "0" "$rc"
# Each leaf mutant touches a textually disjoint substring — witness one cross-check: the
# down-too-far mutant (just built) leaves the UP-too-far leg (row 5) working, unaffected.
R_BODY="$(r_rel 303 null 302 -2 true)" rrun "$_rm" reorder --task 303 --up 1
eq "…and a DIFFERENT row's own leaf is left working by this mutant"  "1" "$rc"

echo "-- row 8: the contradiction invariant, both shapes clamped != (moved != steps) can take --"
R_BODY="$(r_rel 303 null 302 -1 false)" kbc reorder --task 303 --up 2
eq "row8a leg (clamped:false, moved != steps): rc 3 UNVERIFIED, nothing on stdout" "3|" "$rc|$out"
eq "row8a leg: self-contradictory, NOT a HARD FAILURE"            "true|false" \
   "$(has 'self-contradictory' "$err")|$(has 'HARD FAILURE' "$err")"
R_BODY="$(r_rel 303 null 302 -1 true)" kbc reorder --task 303 --up 1
eq "row8b leg (clamped:true, moved == steps): rc 3 UNVERIFIED, nothing on stdout" "3|" "$rc|$out"
eq "row8b leg: self-contradictory, NOT a HARD FAILURE"            "true|false" \
   "$(has 'self-contradictory' "$err")|$(has 'HARD FAILURE' "$err")"
_rmut relcontradiction 's/^            elif .clamped != (.moved != \$s) then "contradiction"$/            elif false then "contradiction"/' _rm
R_BODY="$(r_rel 303 null 302 -1 false)" rrun "$_rm" reorder --task 303 --up 2
eq "control: row8a reads as SUCCESS with the contradiction check removed"  "0" "$rc"
R_BODY="$(r_rel 303 null 302 -1 true)" rrun "$_rm" reorder --task 303 --up 1
eq "control: row8b reads as SUCCESS with the SAME mutant"                  "0" "$rc"

# Row 9 (else -> ok) has no guard to delete — a bare `else` is the terminal fallback, not a
# branch that could be removed and leave a DIFFERENT terminal fallback behind. It is witnessed
# throughout this file by every successful relative-move call, starting with "--up 1
# --within-tag: rc 0" earlier in this section.

echo "-- a board WITHOUT the relative keys: its own refusal surfaces, no client fallback --"
R_HTTP=422 R_BODY='{"message":"Unknown field '"'"'steps'"'"' is not accepted by this endpoint.","errors":{"steps":["Unknown field '"'"'steps'"'"' is not accepted by this endpoint."]}}' \
  kbc reorder --task 303 --up 1
eq "steps refused by an older board: rc 1, one PUT and NOTHING else sent" "1|1|1" \
   "$rc|$(kb_stub_total)|$(kb_stub_count PUT '/tasks/reorder.json')"
eq "…the board's own message on stderr"                         "true" \
   "$(has "Unknown field 'steps' is not accepted by this endpoint" "$err")"
eq "…and nothing on stdout"                                     "" "$out"
R_HTTP=422 R_BODY='{"message":"Unknown field '"'"'within'"'"' is not accepted by this endpoint.","errors":{"within":["x"]}}' \
  kbc reorder --task 303 --push --within-tag lane:C
eq "within refused by an older board: rc 1, one request, its message relayed" "1|1|true" \
   "$rc|$(kb_stub_total)|$(has "Unknown field 'within'" "$err")"

unset -f r_rel rbody
unset WC _n _argv _a

unset -f kb_stub_route r_resp rrun
unset R_BODY R_HTTP R_OK_TOP _rm _ids _f

# ---------------------------------------------------------------------------
echo "== create-card: the board is the board env's, and a success SAYS which (card#10385) =="
# rt#556: three cards minted with KB_BOARD_ID=13 exported landed on another board at rc 0, and
# nothing on either channel named the board. These drive the real bin as a process, so the
# inherited id reaches it the way an operator's export does.
_fresh_home
# shellcheck disable=SC2086
unset ${!KB_STAGE_@}
kb_stub_board_config dev 5 'export KB_STAGE_BACKLOG=100'
printf 'export KB_STAGE_BACKLOG=100\n' > "$HOME/.kanban-noid-board.env"   # declares NO board id
kb_stub_install
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json*) printf '%s' "$KB_STUB_EMPTY_BOARD" ;;   # create-card's twin read
        "POST "*/tasks.json) printf '%s\n{"data":{"id":9001,"name":"probe","workflow_stage_id":100}}' "${CB_HTTP:-200}" ;;
    esac
}
export -f kb_stub_route
cb_board() { kb_stub_bodies POST '/tasks.json' | jq -r '.board_id'; }

export KB_BOARD_ID=13
kbc create-card --type feature --name probe
eq "P1 exported 13, no --board, env declares 5 → rc 0"   "0" "$rc"
eq "  …the POST carries the board env's id"               "5" "$(cb_board)"
eq "  …stderr SAYS the exported id was ignored"           "true" "$(has 'ignoring the inherited KB_BOARD_ID=13' "$err")"
eq "  …and names the board the card landed on"            "true" "$(has 'card 9001 created on board 5' "$err")"
kbc --board dev create-card --type feature --name probe
eq "P2 exported 13, --board dev → the POST carries 5"     "0|5" "$rc|$(cb_board)"
eq "  …and says so"                                       "true|true" \
   "$(has 'ignoring the inherited KB_BOARD_ID=13' "$err")|$(has 'created on board 5' "$err")"
kbc --board noid create-card --type feature --name probe
eq "C1 exported 13, env declares NONE → rc 2, no request" "2|0" "$rc|$(kb_stub_total)"
eq "  …naming the env that declares no id"                "true" "$(has "$HOME/.kanban-noid-board.env declares no KB_BOARD_ID" "$err")"
unset KB_BOARD_ID
# Every board-scoped verb, not create-card alone. With KB_BOARD_ID empty, resolve_task's lookup
# was `board_id= external_id:<ref>`, which the server reads as free text over EVERY board the
# token sees, so a patch/move landed on a card on another board at rc 0; list, search and the
# field routes read `/boards//…`. One family per request shape: an external-ref resolve (patch,
# move), a board card list (list), a board search (search), a board custom-field read (field).
for _v in "patch --task some-ref --name x" "move --task some-ref --column backlog" \
          "list" "search probe" "field list"; do
    read -ra _argv <<<"$_v"
    kbc --board noid "${_argv[@]}"
    eq "C1 $_v: env declares NONE → rc 2, no request"     "2|0" "$rc|$(kb_stub_total)"
    eq "  …naming the env that declares no id"            "true" "$(has "$HOME/.kanban-noid-board.env declares no KB_BOARD_ID" "$err")"
done
unset _v _argv

kbc create-card --type feature --name probe
eq "C2 nothing exported → board 5, rc 0"                  "0|5" "$rc|$(cb_board)"
# Compared as RAW BYTES from a file: `$(…)` strips trailing newlines and `jq -c` re-serialises,
# so either would pass a stray blank line or a re-indented projection.
kb_stub_reset
"$BIN" create-card --type feature --name probe >"$TMP/o" 2>/dev/null || true
printf '%s\n' '{' '  "id": 9001,' '  "name": "probe",' '  "workflow_stage_id": 100' '}' > "$TMP/o.want"
eq "  …stdout is the unchanged echo projection, byte for byte — no board key" "same" \
   "$(cmp -s "$TMP/o.want" "$TMP/o" && echo same || od -c "$TMP/o")"
# Exact line, so a debug echo or a stray warning riding the success path reds here.
eq "  …stderr is exactly the one confirmation line"       \
   "kbcard: create-card: card 9001 created on board 5" "$err"
export KB_BOARD_ID=5
kbc create-card --type feature --name probe
eq "exported id EQUAL to the env's → no warning, just the confirmation" "0|1" "$rc|$(grep -c . <<<"$err")"
unset KB_BOARD_ID
CB_HTTP=500 kbc create-card --type feature --name probe
eq "a failed POST → rc 1 and NO success line"             "1|false" "$rc|$(has 'created on board' "$err")"

unset -f kb_stub_route cb_board

echo "== move-board — a card to ANOTHER board in place, confirmed from a re-read (card#10381) =="
# THE GAP: `POST /tasks/{task}/move-board.json` is live on the board and nothing here could reach
# it, so a seat either concluded cross-board moves were impossible or re-created the card on the
# target and deleted the original — losing its comments, changelog, attachments, subtasks, time
# trackers and links. Every leg below drives the REAL bin as a process against the stub; the
# fixtures are this repo's statement of the route's contract (TaskMutator::moveToBoard) and
# measure the TOOL against it, never the server.
_fresh_home
# shellcheck disable=SC2086
unset ${!KB_STAGE_@} ${!KB_TYPE_@} ${!KB_SWIMLANE_@}
# SOURCE board 42 maps `held` (49); the TARGET board 77 deliberately does NOT — that asymmetry is
# what the leak leg below needs. Type and stage ids differ between the two so a value resolved from
# the wrong env is visible in the POST body.
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_HELD=49' \
    'export KB_TYPE_FEATURE=7' 'export KB_TYPE_BUG=8' 'export KB_SWIMLANE_3=src-lane' 'export KB_USER_ALICE=5'
printf 'tgt-token\n' > "$TMP/tgt.token"
kb_stub_board_config tgt 77 'export KB_STAGE_BACKLOG=880' 'export KB_STAGE_PRIORITIZED=881' \
    'export KB_TYPE_FEATURE=19' 'export KB_SWIMLANE_12=lane-a' "export KBCARD_TOKEN_FILE=\"$TMP/tgt.token\""
printf 'export KB_STAGE_BACKLOG=1\n' > "$HOME/.kanban-noid-board.env"   # declares NO board id
kb_stub_install

MB_PRE='{"data":{"id":901,"name":"probe","board_id":42,"workflow_stage_id":48,"card_type_id":7,"swimlane_id":3,"assigned_user_id":5,"payload":{"dl_number":"DL-0012","pr_number":88}}}'
# `name` differs from the pre-read so stdout can be attributed to the RE-READ, not the first read.
MB_OK='{"data":{"id":901,"name":"probe (re-read)","board_id":77,"workflow_stage_id":881,"card_type_id":19,"swimlane_id":12,"assigned_user_id":null,"payload":null}}'
export MB_PRE MB_OK
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/901.json?trashed=1)
            if [[ "$4" == 1 ]]; then printf '%s\n%s' "${MB_PRE_HTTP:-200}" "${MB_PRE_BODY:-$MB_PRE}"
            else printf '%s\n%s' "${MB_AFTER_HTTP:-200}" "${MB_AFTER:-$MB_OK}"; fi ;;
        "POST "*/tasks/901/move-board.json)
            printf '%s\n%s' "${MB_POST_HTTP:-200}" "${MB_POST_BODY:-$MB_OK}" ;;
    esac
}
export -f kb_stub_route
# mbc — kbc with stdin pinned to NOT a terminal, so the --yes rule is exercised the same way on a
# developer's terminal as in CI.
mbc() { kb_stub_reset; rc=0; out="$("$BIN" "$@" 2>"$TMP/e" </dev/null)" || rc=$?; err="$(cat "$TMP/e")"; }
mb_post() { kb_stub_bodies POST '/move-board.json'; }
MB_ARGS=(move-board --task 901 --to-board tgt --column prioritized --card-type feature --swimlane lane-a --yes)

echo "-- the verb exists, and the success is the RE-READ --"
mbc "${MB_ARGS[@]}"
eq "M1 rc 0"                                                  "0" "$rc"
eq "  …GET, POST, GET — the read BEFORE the write, then the re-read" \
   "3|2|1" "$(kb_stub_total)|$(kb_stub_count GET '/tasks/901.json?trashed=1')|$(kb_stub_count POST '/move-board.json')"
eq "  …the POST body is the TARGET's ids and nothing else" \
   '{"board_id":77,"card_type_id":19,"swimlane_id":12,"workflow_stage_id":881}' "$(mb_post | jq -cS .)"
eq "  …stdout is the RE-READ card (its name is the re-read's)" '"probe (re-read)"|77' "$(jq -c .name <<<"$out")|$(jq -r .board_id <<<"$out")"
eq "  …stdout carries exactly the documented keys" \
   '["assigned_user_id","board_id","card_type_id","id","name","payload","swimlane_id","workflow_stage_id"]' "$(jq -c 'keys' <<<"$out")"
eq "  …stderr names the board it left and the board it re-reads on" "true" "$(has 'card 901 moved from board 42 to board 77 — re-read after the POST' "$err")"
# Each key WITH its value: the board wipes the payload, so a name alone leaves the caller nothing
# to re-stamp from. A string prints raw, any other type as compact JSON.
eq "  …stderr names each payload key the move clears, with its value" "true|true|true" \
   "$(has 'which holds:' "$err")|$(has $'\n  dl_number=DL-0012\n' "$err")|$(has $'\n  pr_number=88\n' "$err")"
eq "  …stderr warns the assignment MAY be cleared, naming the seat" "true" "$(has 'assigned to alice (user 5)' "$err")"
eq "  …and says it WAS cleared once the re-read shows it"  "true" "$(has 'the board cleared the card' "$err")"

mbc move-board --task 901 --to-board 77 --column prioritized --card-type feature --swimlane lane-a --yes
eq "M2 --to-board by ID resolves the same env → same body, rc 0" \
   '0|{"board_id":77,"card_type_id":19,"swimlane_id":12,"workflow_stage_id":881}' "$rc|$(mb_post | jq -cS .)"

echo "-- offline refusals: rc 2, NO request --"
mbc move-board --task 901 --to-board tgt --column held --yes
eq "M3 a column the TARGET env does not map → rc 2, no request" "2|0" "$rc|$(kb_stub_total)"
eq "  …naming the target env it was resolved against"   "true" "$(has "resolved against the TARGET board env $HOME/.kanban-tgt-board.env" "$err")"
# THE CONTROL: with the lib's kb_board_keys_unset narrowed back to the ids alone (the unset
# kb_load_config runs before it sources the TARGET env), the SOURCE board's KB_STAGE_HELD=49 leaks
# into the target's resolution and the same call reaches the wire with stage 49 — a stage of the
# WRONG board. That shows what the column is resolved against; it does not attribute the refusal
# to one guard.
_rmut mb-leak '' MB_LEAK 's/^          \${!KB_STAGE_@} \${!KB_TYPE_@} \${!KB_USER_@} \${!KB_SWIMLANE_@} \${!KB_CF_@} \${!KB_A1_@}$/          /'
kb_stub_reset; rc=0; "$MB_LEAK" move-board --task 901 --to-board tgt --column held --yes </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the unset, the source's held=49 is POSTed to board 77" "49" "$(mb_post | jq -r .workflow_stage_id)"

mbc move-board --task 901 --to-board tgt --column prioritized --card-type bug --yes
eq "M4 a type alias the TARGET does not map (the source does) → rc 2, no request" "2|0" "$rc|$(kb_stub_total)"
kb_stub_reset; rc=0; "$MB_LEAK" move-board --task 901 --to-board tgt --column prioritized --card-type bug --yes </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the unset, the source's bug=8 is POSTed to board 77" "8" "$(mb_post | jq -r .card_type_id)"
# The mb-leak pair proves the target env is what M3/M4 resolve against, not that each refusal is
# its guard's. For the card type it is: with the unmapped-type refusal removed (the unset kept),
# the empty resolution is read as an omitted --card-type and the move goes out with no type. The
# column has no such control — without its refusal the empty stage still fails kb_is_uint offline.
_rmut mb-type '/maps no native card type in \$KB_BOARD_ENV/{n;s/^                return 2$/                :/}' MB_TYPE
kb_stub_reset; rc=0; "$MB_TYPE" move-board --task 901 --to-board tgt --column prioritized --card-type bug --yes </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the type refusal, the move is POSTed with NO card_type_id" \
   "1|false" "$(kb_stub_count POST '/move-board.json')|$(mb_post | jq 'has("card_type_id")')"
# mbm <mutant> <stdin> <args…> — mbc for a guard-removed copy: fresh log, rc captured, output dropped.
mbm() { local m="$1" in="$2"; shift 2; kb_stub_reset; rc=0; "$m" "$@" <<<"$in" >/dev/null 2>"$TMP/e" || rc=$?; err="$(cat "$TMP/e")"; }
# Every control below is a copy of kbcard with the refusal it controls removed (the empty
# --to-board one removes two, and says why), and it must then REACH THE WIRE.
# The refusals with no such control say why where each is asserted: removing
# the guard alone still refuses offline, through a second one.
mbc move-board --task 901 --to-board 99 --column backlog --yes
eq "M5 an id no board env declares → rc 2, no request"   "2|0" "$rc|$(kb_stub_total)"
eq "  …saying so"                                        "true" "$(has 'no board env on this box declares KB_BOARD_ID=99' "$err")"
_rmut mb-noenv '/boards found on this box: \$found/{n;s/^            return 2$/            :/}' MB_NOENV
mbm "$MB_NOENV" "" move-board --task 901 --to-board 99 --column backlog --yes
eq "  control: WITHOUT the refusal, an unknown id falls to the DEFAULT board and the card is READ" \
   "1" "$(kb_stub_count GET '/tasks/901.json?trashed=1')"
mbc move-board --task 901 --to-board noid --column backlog --yes
# NO network control: this is kb_load_config's refusal, and kbcard's own board-id check
# (`KB_BOARD_ID='' … is not a board id`) refuses the same call offline without it — so it is pinned
# by rc, request count and the loader's own message only.
eq "M6 a target env declaring NO board id → rc 2, no request, the loader's own refusal" \
   "2|0|true" "$rc|$(kb_stub_total)|$(has "$HOME/.kanban-noid-board.env declares no KB_BOARD_ID" "$err")"
mbc move-board --task 901 --to-board tgt --column prioritized
eq "M7 no --yes in a non-interactive shell → rc 2, no request" "2|0" "$rc|$(kb_stub_total)"
kb_stub_reset; rc=0; "$BIN" move-board --task 901 --to-board tgt --column prioritized <<<y >/dev/null 2>&1 || rc=$?
eq "  …a non-terminal stdin that SAYS y is still no consent → rc 2, no request" "2|0" "$rc|$(kb_stub_total)"
_rmut mb-yes '/move-board requires --yes in a non-interactive shell/{n;s/^        return 2$/        :/}' MB_YES
mbm "$MB_YES" y move-board --task 901 --to-board tgt --column prioritized
eq "  control: WITHOUT the refusal, that piped y is read as consent and the move is POSTed" \
   "1" "$(kb_stub_count POST '/move-board.json')"
mbc move-board --task 901 --to-board "" --column backlog --yes
eq "  an EMPTY --to-board → rc 2, no request, naming the flag" "2|0|true" "$rc|$(kb_stub_total)|$(has '--to-board requires a non-empty value' "$err")"
# Two guards stand in front of this one, the empty-value refusal and the required-flags check, and
# either alone refuses offline — so the control removes both, and shows what they stand in front of.
_rmut mb-emptyto 's/--to-board) kb_require_value "\$1" "\${2:-}" || return 2; to_board=/--to-board) to_board=/;s/^    \[\[ -z "\$task_ref" || -z "\$to_board" || -z "\$column" \]\] && { echo "kbcard: move-board requires .*$/    :/' MB_EMPTYTO
mbm "$MB_EMPTYTO" "" move-board --task 901 --to-board "" --column backlog --yes
eq "  control: WITHOUT both, an empty --to-board falls to the DEFAULT board and the card is READ" \
   "1" "$(kb_stub_count GET '/tasks/901.json?trashed=1')"
mbc move-board --task 901 --to-board tgt --column prioritized --card-type "" --yes
eq "  an EMPTY --card-type → rc 2, no request, naming the flag (not read as omitted)" "2|0|true" "$rc|$(kb_stub_total)|$(has '--card-type requires a non-empty value' "$err")"
_rmut mb-emptytype 's/--card-type) kb_require_value "\$1" "\${2:-}" || return 2; ctype=/--card-type) ctype=/' MB_EMPTYTYPE
mbm "$MB_EMPTYTYPE" "" move-board --task 901 --to-board tgt --column prioritized --card-type "" --yes
eq "  control: WITHOUT it, the empty type is read as OMITTED and the move is POSTed with no card_type_id" \
   "1|false" "$(kb_stub_count POST '/move-board.json')|$(mb_post | jq 'has("card_type_id")')"
# NO network control for M8/M8b: these arms only NAME the right command. Without them the call is
# still rc 2 with no request, through `move`'s unknown-argument refusal — pinned by rc, request
# count and message only.
mbc move --task 901 --to-board tgt --column backlog
eq "M8 the near-miss: move --to-board → rc 2, no request, pointing at move-board" \
   "2|0|true" "$rc|$(kb_stub_total)|$(has 'use: kbcard move-board' "$err")"
mbc move --task 901 --board tgt --column backlog
eq "M8b move --board → rc 2, no request, naming --board the GLOBAL flag that goes BEFORE the verb" \
   "2|0|true|false" "$rc|$(kb_stub_total)|$(has 'kbcard --board <name> move --task' "$err")|$(has 'move-board' "$err")"

echo "-- a card already ON the target board: refused before the write, after the read --"
MB_SAME='{"data":{"id":901,"name":"probe","board_id":77,"workflow_stage_id":880,"card_type_id":19,"swimlane_id":null,"payload":null}}'
for _d in --yes --dry-run; do
    MB_PRE_BODY="$MB_SAME" mbc move-board --task 901 --to-board tgt --column prioritized "$_d"
    eq "M20 $_d: pre-read on board 77 = the target → rc 2, the read and NO POST, saying so" \
       "2|1|0|true" "$rc|$(kb_stub_total)|$(kb_stub_count POST '/move-board.json')|$(has 'card 901 is already on board 77' "$err")"
done
unset _d
_rmut mb-same '/is already on board \$to_id/{n;s/^        return 2$/        :/}' MB_SAMEB
MB_PRE_BODY="$MB_SAME" mbm "$MB_SAMEB" "" move-board --task 901 --to-board tgt --column prioritized --yes
eq "  control: WITHOUT the refusal, the same-board move is POSTed" "1" "$(kb_stub_count POST '/move-board.json')"

echo "-- the TARGET env's token is never sent, so it need not be readable --"
# WHICH token: the stub logs each request's bearer. The target env's token file is READABLE here
# and holds `tgt-token`, so a move that read and sent it would be seen on the wire.
mbc "${MB_ARGS[@]}"
eq "M21a a READABLE target token → rc 0, the POST and every other request carried the SOURCE token, and none the target's" \
   "0|stub-token|stub-token|false" \
   "$rc|$(kb_stub_bearers POST '/move-board.json')|$(cut -f3 "$KB_STUB_AUTH_LOG" | sort -u)|$(has 'tgt-token' "$out$err")"
eq "  …the stub saw a bearer on every request (the log is not vacuous)" \
   "$(kb_stub_total)" "$(awk -F'\t' '$3 != ""' "$KB_STUB_AUTH_LOG" | wc -l | tr -d ' ')"
_rmut mb-tgttok '/^    to_tok="\$(jq -r .\.token_file. <<<"\$target")"$/a\    KB_TOKEN="$(cat "$to_tok")"' MB_TGTTOK
mbm "$MB_TGTTOK" "" "${MB_ARGS[@]}"
eq "  control: a move that loads the TARGET token POSTs it" "tgt-token" "$(kb_stub_bearers POST '/move-board.json')"
mv "$TMP/tgt.token" "$TMP/tgt.token.away"
mbc "${MB_ARGS[@]}"
eq "M21 an unreadable target token file → rc 0, the move POSTed with the source's token" \
   "0|1|false|stub-token" \
   "$rc|$(kb_stub_count POST '/move-board.json')|$(has 'token file not readable' "$err")|$(kb_stub_bearers POST '/move-board.json')"
mv "$TMP/tgt.token.away" "$TMP/tgt.token"
# UNDECLARED: no tier supplies the target a token file. The host env's declaration moves into the
# SOURCE board env (so the source still has one), the target env loses its own, and nothing is
# exported; the scratch HOME has no coord store. The control proves the fixture reaches the
# undeclared arm: the same call against a lib whose --no-token path refuses it (rc 7) sends nothing.
cp "$KANBAN_HOST_ENV" "$TMP/host.env.keep"; cp "$HOME/.kanban-dev-board.env" "$TMP/dev.env.keep"; cp "$HOME/.kanban-tgt-board.env" "$TMP/tgt.env.keep"
grep -v '^export KBCARD_TOKEN_FILE=' "$TMP/host.env.keep" > "$KANBAN_HOST_ENV"
grep -v '^export KBCARD_TOKEN_FILE=' "$TMP/tgt.env.keep" > "$HOME/.kanban-tgt-board.env"
printf 'export KBCARD_TOKEN_FILE="%s"\n' "$KB_STUB_TOKEN_FILE" >> "$HOME/.kanban-dev-board.env"
mbc "${MB_ARGS[@]}"
eq "M21b a target env declaring NO token file (no tier supplies one) → rc 0, the move POSTed with the source's token" \
   "0|1|false|stub-token|0" \
   "$rc|$(kb_stub_count POST '/move-board.json')|$(has 'no token file is declared' "$err")|$(kb_stub_bearers POST '/move-board.json')|$(grep -c 'tgt-token' "$KB_STUB_AUTH_LOG")"
mkdir -p "$TMP/mut-mb-undecl"
cp "$(readlink -f "$BIN")" "$TMP/mut-mb-undecl/kbcard"
sed 's/2>\/dev\/null)" || KB_TOKEN_FILE=""$/2>\/dev\/null)" || return 7/' \
    "$(dirname "$(readlink -f "$BIN")")/_kb-board-lib.sh" > "$TMP/mut-mb-undecl/_kb-board-lib.sh"
cmp -s "$TMP/mut-mb-undecl/_kb-board-lib.sh" "$(dirname "$(readlink -f "$BIN")")/_kb-board-lib.sh" \
    && bad "mb-undecl: the lib mutation matched nothing — this control would measure the path it exists to remove"
mbm "$TMP/mut-mb-undecl/kbcard" "" "${MB_ARGS[@]}"
eq "  control: with the lib refusing an undeclared target token, the same call → rc 2, nothing sent" \
   "2|0" "$rc|$(kb_stub_total)"
cp "$TMP/host.env.keep" "$KANBAN_HOST_ENV"; cp "$TMP/dev.env.keep" "$HOME/.kanban-dev-board.env"; cp "$TMP/tgt.env.keep" "$HOME/.kanban-tgt-board.env"

echo "-- --card-type omitted: the key is not sent, and the re-read must say null --"
MB_AFTER="$(jq -c '.data.card_type_id = null' <<<"$MB_OK")" mbc move-board --task 901 --to-board tgt --column prioritized --swimlane lane-a --yes
eq "M9 rc 0, and the body carries NO card_type_id key"   "0|false" "$rc|$(mb_post | jq 'has("card_type_id")')"
mbc move-board --task 901 --to-board tgt --column prioritized --swimlane lane-a --yes
eq "  …a re-read still carrying a type is not what was sent → rc 1" "1" "$rc"

echo "-- --dry-run: the disclosure and the request, nothing written --"
mbc move-board --task 901 --to-board tgt --column prioritized --card-type feature --dry-run
eq "M10 rc 0, ONE request (the read), no POST"           "0|1|0" "$rc|$(kb_stub_total)|$(kb_stub_count POST '/move-board.json')"
eq "  …stdout is the exact request"                      "true" "$(has 'POST /tasks/901/move-board.json  {"board_id":77,"workflow_stage_id":881,"card_type_id":19}' "$out")"
eq "  …stderr already names what would be cleared, values included" "true|true" \
   "$(has $'\n  dl_number=DL-0012\n' "$err")|$(has $'\n  pr_number=88\n' "$err")"
MB_PRE_BODY='{"data":{"id":901,"board_id":42,"workflow_stage_id":48,"payload":{"pr_url":"https://example.test/pull/7","refs":[1,"a"],"meta":{"k":null}}}}' mbc move-board --task 901 --to-board tgt --column prioritized --dry-run
eq "  …a string value prints raw, any other type as compact JSON" "true|true|true" \
   "$(has $'\n  pr_url=https://example.test/pull/7\n' "$err")|$(has $'\n  refs=[1,"a"]\n' "$err")|$(has $'\n  meta={"k":null}\n' "$err")"
MB_PRE_BODY='{"data":{"id":901,"board_id":42,"workflow_stage_id":48,"payload":[1,2]}}' mbc move-board --task 901 --to-board tgt --column prioritized --dry-run
eq "  …a payload that is not an object is printed whole, as JSON" "true" "$(has $'which holds:\n  [1,2]\n' "$err")"
MB_PRE_BODY='{"data":{"id":901,"board_id":42,"workflow_stage_id":48,"payload":null}}' mbc move-board --task 901 --to-board tgt --column prioritized --dry-run
eq "  …an empty payload is SAID to lose nothing, not skipped" "true" "$(has 'payload is empty, so the move' "$err")"
# The payload is board-writer text printed just above the [y/N] prompt: an ESC there is a terminal
# command (ESC[1A ESC[2K erases the warning line above it, OSC 52 writes the clipboard) and a raw
# newline mints an unindented line that forges the verdict (card#12311).
MB_FORGE="kbcard: move-board: the card's custom-field payload is empty, so the move's payload clear loses nothing"
MB_EVIL_NOTE=$'ok\n'"$MB_FORGE"
MB_EVIL_CLIP=$'\e]52;c;ZXZpbA==\a'
MB_EVIL_TAB=$'a\tb'
MB_LOOKALIKE='"a\nb"'   # quote, backslash, n, quote — no control, but shaped like an encoding
MB_PRE_BODY="$(jq -nc --arg n "$MB_EVIL_NOTE" --arg c "$MB_EVIL_CLIP" --arg t "$MB_EVIL_TAB" --arg q "$MB_LOOKALIKE" --arg k $'x\e[1A\e[2Ky' \
    '{data:{id:901,board_id:42,workflow_stage_id:48,payload:{($k):"v",note:$n,clip:$c,tab:$t,quoted:$q,pr_url:"https://example.test/pull/7"}}}')" \
    mbc move-board --task 901 --to-board tgt --column prioritized --dry-run
mb_held="$(sed -n '/which holds:$/,/none of it is carried/p' <<<"$err" | sed '1d;$d')"
eq "M10b no raw ESC or BEL from a key or value reaches stderr" "false|false" "$(has $'\e' "$err")|$(has $'\a' "$err")"
eq "  …no unindented forged verdict line, and each key is exactly ONE indented line" "0|6|6" \
   "$(grep -cxF "$MB_FORGE" <<<"$err" || :)|$(wc -l <<<"$mb_held" | tr -d ' ')|$(grep -c '^  [^ ]' <<<"$mb_held")"
eq "  …the key is sanitized, a clean string still prints raw" "true|true" \
   "$(has $'\n  x?[1A?[2Ky=v\n' "$err")|$(has $'\n  pr_url=https://example.test/pull/7\n' "$err")"
eq "  …a string holding a control or a leading \" prints as its JSON encoding, recoverable exactly" "true|true|true|true" \
   "$([[ "$(sed -n 's/^  note=//p' <<<"$mb_held" | jq -j .)" == "$MB_EVIL_NOTE" ]] && echo true || echo false)|$([[ "$(sed -n 's/^  clip=//p' <<<"$mb_held" | jq -j .)" == "$MB_EVIL_CLIP" ]] && echo true || echo false)|$([[ "$(sed -n 's/^  tab=//p' <<<"$mb_held" | jq -j .)" == "$MB_EVIL_TAB" ]] && echo true || echo false)|$([[ "$(sed -n 's/^  quoted=//p' <<<"$mb_held" | jq -j .)" == "$MB_LOOKALIKE" ]] && echo true || echo false)"

echo "-- the read BEFORE the write refuses when it is not a measurement --"
for _h in "500|{}" "200|<html>502</html>" "403|{}"; do
    MB_PRE_HTTP="${_h%%|*}" MB_PRE_BODY="${_h#*|}" mbc "${MB_ARGS[@]}"
    eq "M11 pre-read ${_h} → rc 1, NO POST"             "1|0" "$rc|$(kb_stub_count POST '/move-board.json')"
    # The unreadable read and the 404 are OPPOSITE answers; the second guard would also refuse
    # here, so the wording is what attributes the refusal to the right one.
    eq "  …saying the card could not be READ, never that it does not exist" "true|false" \
       "$(has 'the card could not be READ' "$err")|$(has '(404)' "$err")"
done
unset _h

echo "-- the board's refusals, as themselves --"
MB_POST_HTTP=403 MB_POST_BODY='{"message":"This action is unauthorized."}' mbc "${MB_ARGS[@]}"
eq "M12 a 403 → rc 1, named as the TWO-SIDED policy refusal" "1|true" "$rc|$(has 'UPDATE card 901 on board 42 AND to CREATE cards on board 77' "$err")"
eq "  …naming the token FILE the request carried, and the target's different one" "true" \
   "$(has "NOT the one board 77's env declares ($TMP/tgt.token)" "$err")"
eq "  …and no success line, no re-read"                  "false|1" "$(has 'moved from board' "$err")|$(kb_stub_count GET '/tasks/901.json?trashed=1')"
eq "  …and NOT called an invalid token"                   "false" "$(has 'invalid or expired' "$err")"
MB_POST_HTTP=401 MB_POST_BODY='{"message":"Unauthenticated."}' mbc "${MB_ARGS[@]}"
eq "M12b a 401 → rc 1, the token was NOT ACCEPTED — never a permission refusal" \
   "1|true|false" "$rc|$(has 'token was not accepted — invalid or expired' "$err")|$(has 'POLICY refusal' "$err")"
eq "  …naming the token FILE it carried"                  "true" "$(has "($KB_STUB_TOKEN_FILE)" "$err")"
MB_POST_HTTP=422 MB_POST_BODY='{"message":"The task is already on this board."}' mbc "${MB_ARGS[@]}"
eq "M13 a 422 → rc 1 with the board's own message"      "1|true" "$rc|$(has 'The task is already on this board.' "$err")"
eq "  …and NOT dressed as a policy refusal"              "false" "$(has 'POLICY refusal' "$err")"

echo "-- a 5xx or a POST that never completed is NOT 'not applied': the re-read decides --"
for _p in 500 '!curl 7'; do
    MB_POST_HTTP="$_p" mbc "${MB_ARGS[@]}"
    eq "M14 POST ${_p}, re-read on the target as sent → rc 0, the card re-read, saying the POST did not answer 2xx" \
       "0|2|true|true" "$rc|$(kb_stub_count GET '/tasks/901.json?trashed=1')|$(has 'moved from board 42 to board 77' "$err")|$(has 'the move landed anyway' "$err")"
    MB_POST_HTTP="$_p" MB_AFTER="$MB_PRE" mbc "${MB_ARGS[@]}"
    eq "  POST ${_p}, re-read still on board 42 → rc 1, it did not move" \
       "1|true|false" "$rc|$(has 'it did not move' "$err")|$(has 'UNVERIFIED' "$err")"
    MB_POST_HTTP="$_p" MB_AFTER="$(jq -c '.data.workflow_stage_id = 880' <<<"$MB_OK")" mbc "${MB_ARGS[@]}"
    eq "  POST ${_p}, re-read on board 77 in another stage → rc 1, it moved partially" \
       "1|true" "$rc|$(has 'moved partially' "$err")"
    MB_POST_HTTP="$_p" MB_AFTER_HTTP=500 mbc "${MB_ARGS[@]}"
    eq "  POST ${_p}, re-read fails → rc 3 UNVERIFIED, never 'not applied'" \
       "3|true|false" "$rc|$(has 'UNVERIFIED WRITE' "$err")|$(has 'Nothing was moved' "$err")"
done
unset _p

echo "-- the re-read decides, never the 2xx --"
MB_AFTER="$MB_PRE" mbc "${MB_ARGS[@]}"
eq "M15 2xx, card still on board 42 → rc 1 HARD FAILURE, did not take" \
   "1|true|false" "$rc|$(has 'still re-reads on board 42, not board 77' "$err")|$(has 'moved from board' "$err")"
MB_AFTER="$(jq -c '.data.workflow_stage_id = 880' <<<"$MB_OK")" mbc "${MB_ARGS[@]}"
eq "M16 2xx, on board 77 in another stage → rc 1, and it SAYS the card moved" \
   "1|true" "$rc|$(has 'DID move to board 77' "$err")"
MB_AFTER_HTTP=500 mbc "${MB_ARGS[@]}"
eq "M17 a re-read that fails → rc 3, not a success and not a failure" "3|false" "$rc|$(has 'moved from board' "$err")"
MB_AFTER='<html>502</html>' mbc "${MB_ARGS[@]}"
eq "M18 a 2xx re-read with no card in it → rc 3"         "3" "$rc"
MB_AFTER="$(jq -c '.data.assigned_user_id = 5' <<<"$MB_OK")" mbc "${MB_ARGS[@]}"
eq "M19 an assignee the target kept → rc 0, and NO 'cleared' line" "0|false" "$rc|$(has 'the board cleared the card' "$err")"

unset -f kb_stub_route mbc mb_post
unset MB_PRE MB_OK MB_ARGS MB_LEAK

echo "== a REFUSED stage write says why, with the token masked — kb_stage_write (card#9777) =="
# THE CLAIM: every kbcard write that carries a stage — move, patch --column, create-card and
# move-board — goes through the lib's kb_stage_write, so a board that refuses it is rendered as
# `kbcard: <METHOD> <path> answered HTTP <status>, server said: <excerpt>`, with the bearer token
# masked out of the excerpt and out of the durable failure log. Before it, kbcard echoed the RAW
# body under KB_API_ERRBODY=1: a header-echoing server's copy of `Bearer <token>` went to stderr
# and to ~/.kbcard-failures.log verbatim.
#
# THE BODY is the kanban server's terminal-stage refusal (a move into a terminal column on a parent
# with unfinished legs) as captured live on a production board (card#11790): its `message` and
# `errors` are verbatim. The `debug.authorization` field is ADDED — the real refusal carries no
# token — standing for a header-echoing server, so the mask has something to act on.
_fresh_home
# shellcheck disable=SC2086
unset ${!KB_STAGE_@} ${!KB_TYPE_@} ${!KB_SWIMLANE_@}
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_SHIPPED_TO_DEV=51' \
    'export KB_TYPE_FEATURE=7'
kb_stub_board_config tgt 77 'export KB_STAGE_BACKLOG=880' 'export KB_TYPE_FEATURE=19'
kb_stub_install
SW_TOKEN="$(cat "$KB_STUB_TOKEN_FILE")"
SW_CARD='{"data":{"id":505,"name":"probe","board_id":42,"workflow_stage_id":48,"card_type_id":7,"payload":null}}'
IFS= read -r SW_SHOWN_BODY <<'JSON'
{"message":"This write would leave a card in a terminal column with unfinished legs.","errors":{"workflow_stage_id":["Can't move #9451 to 'Shipped to dev': 1 unfinished leg (#11789)…"]},"debug":{"authorization":"Bearer ***"}}
JSON
SW_REFUSAL="${SW_SHOWN_BODY/'Bearer ***'/"Bearer $SW_TOKEN"}"
eq "control: the refusal body really carries the token" "true" "$(has "$SW_TOKEN" "$SW_REFUSAL")"
export SW_CARD SW_REFUSAL
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json*) printf '%s' "$KB_STUB_EMPTY_BOARD" ;;   # create-card's twin read
        "GET "*/tasks/505.json*)           printf '200\n%s' "$SW_CARD" ;;
        "PATCH "*/tasks/505.json)          printf '422\n%s' "$SW_REFUSAL" ;;
        "POST "*/tasks.json)               printf '422\n%s' "$SW_REFUSAL" ;;
        "POST "*/tasks/505/move-board.json) printf '422\n%s' "$SW_REFUSAL" ;;
    esac
}
export -f kb_stub_route
SW_SHOWN="HTTP 422, server said: $SW_SHOWN_BODY"
SW_LOG="$HOME/.kbcard-failures.log"
# sw_leg <label> <method> <path> <verb-args…> — one refused write, and everything it must say.
sw_leg() {
    local label="$1" method="$2" path="$3"; shift 3
    : > "$SW_LOG"
    kb_stub_reset; rc=0; out="$("$BIN" "$@" 2>"$TMP/e" </dev/null)" || rc=$?; err="$(cat "$TMP/e")"
    eq "$label: the refused write → rc 1"                       "1" "$rc"
    eq "$label: …the write DID reach the wire (the refusal is the board's)" "1" "$(kb_stub_count "$method" "$path")"
    eq "$label: …stderr names method, path, status and the server's own words" "true" \
       "$(has "kbcard: $method $path answered $SW_SHOWN" "$err")"
    eq "$label: …the bearer token is on NEITHER stderr nor the failure log" "false|false" \
       "$(has "$SW_TOKEN" "$err")|$(has "$SW_TOKEN" "$(cat "$SW_LOG")")"
    eq "$label: …the failure log still records the refusal, masked" "true" \
       "$(has 'HTTP-422 {"message":"This write would leave a card in a terminal column with unfinished legs."' "$(cat "$SW_LOG")")"
    # KB_API_ERRBODY=1 is kbcard's global; kb_stage_write owns the render for its one call, so the
    # body must appear ONCE — a second, raw copy is the leak this card closes.
    eq "$label: …and the body is rendered ONCE, not echoed a second time raw" "1" \
       "$(/usr/bin/grep -c 'unfinished leg (#11789)' <<<"$err" || true)"
    eq "$label: …and nothing on stdout" "" "$out"
}
sw_leg "move"          PATCH /tasks/505.json      move --task 505 --column shipped_to_dev
sw_leg "patch --column" PATCH /tasks/505.json     patch --task 505 --column shipped_to_dev
sw_leg "create-card"   POST  /tasks.json          create-card --type feature --name probe
sw_leg "move-board"    POST  /tasks/505/move-board.json move-board --task 505 --to-board tgt --column backlog --yes
# THE CONTROL: the same route answering 2xx for a move — so a green above is the refusal being
# rendered, not a verb that prints this line on every run.
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/505.json*)  printf '200\n%s' "$SW_CARD" ;;
        "PATCH "*/tasks/505.json) printf '200\n%s' "$(jq -c '.data.workflow_stage_id = 48' <<<"$SW_CARD")" ;;
    esac
}
export -f kb_stub_route
kb_stub_reset; rc=0; out="$("$BIN" move --task 505 --column backlog 2>"$TMP/e" </dev/null)" || rc=$?; err="$(cat "$TMP/e")"
eq "control: the same move answered 2xx → rc 0, and no refusal line" "0|false" "$rc|$(has 'answered HTTP' "$err")"
unset -f kb_stub_route sw_leg
unset SW_TOKEN SW_CARD SW_REFUSAL SW_SHOWN_BODY SW_SHOWN SW_LOG

# ---------------------------------------------------------------------------
echo "== create-card: the filing bar — the description states its IMPACT (README.md § kbcard create-card — the filing bar) =="
# DEFAULT ON: the `dev` board env below declares NO KB_MINT_BAR (KB_STUB_MINT_BAR empty), which
# is the state every board env written before the bar existed is in. Every refusal is asserted
# with ZERO requests, and the mutant control at the end is what attributes that to the bar.
_fresh_home
KB_STUB_MINT_BAR='' kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48'
kb_stub_board_config offbar 43 'export KB_STAGE_BACKLOG=48'                       # KB_MINT_BAR=off
KB_STUB_MINT_BAR=Off kb_stub_board_config oddbar 44 'export KB_STAGE_BACKLOG=48'  # not exactly `off`
KB_STUB_MINT_BAR=on kb_stub_board_config onbar 45 'export KB_STAGE_BACKLOG=48'    # the explicit ON
kb_stub_install
MB_CARD='{"data":{"id":606,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":[]}}'
export MB_CARD
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json*) printf '%s' "$KB_STUB_EMPTY_BOARD" ;;   # create-card's twin read
        "POST "*/tasks.json) printf '201\n%s' "$MB_CARD" ;;
    esac
}
export -f kb_stub_route
# mbar <label> <want-rc> <args…> — one create-card, and the request count its rc implies: a pass
# is exactly one POST, a refusal is NO request at all.
mbar() {
    local label="$1" want="$2"; shift 2
    kbc "$@"
    if [[ "$want" == 0 ]]; then
        eq "$label → rc 0, one POST" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
    else
        eq "$label → rc 2, NO request" "2|0" "$rc|$(kb_stub_total)"
    fi
}
MB=(create-card --type fr --name probe)
# D1 (README.md § Plain-language card text) is part of the bar, so a description that clears it
# carries a plain-language summary, the divider line, and the IMPACT line below the divider.
TN=$'What it is, in plain words.\n\nTechnical notes (for agents)\n'

echo "-- each of the four kinds passes --"
mbar "IMPACT: RUNTIME"   0 "${MB[@]}" --description $'what broke\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
mbar "IMPACT: SECURITY"  0 "${MB[@]}" --description $'the token leaks\nTechnical notes (for agents)\nIMPACT: SECURITY'
mbar "IMPACT: REQUESTED + REQUESTED BY" 0 "${MB[@]}" \
     --description "$TN"$'IMPACT: REQUESTED\nREQUESTED BY: operator 2026-10-11, "add a --foo flag"'
mbar "IMPACT: BELOW-BAR + BELOW-BAR REASON" 0 "${MB[@]}" \
     --description "$TN"$'IMPACT: BELOW-BAR\nBELOW-BAR REASON: a peer committed to it in the thread'
eq "  …and the description goes on the wire unchanged" '"What it is, in plain words.\n\nTechnical notes (for agents)\nIMPACT: BELOW-BAR\nBELOW-BAR REASON: a peer committed to it in the thread"' \
   "$(kb_stub_bodies POST /tasks.json | jq -c .description)"

echo "-- spellings the bar accepts --"
mbar "markdown emphasis: **IMPACT:** RUNTIME" 0 "${MB[@]}" --description "$TN"$'body\n**IMPACT:** RUNTIME'
mbar "lower case, a list/quote prefix: > - **impact:** security" 0 "${MB[@]}" --description "$TN"'> - **impact:** security'
mbar "emphasis on both labels: **IMPACT:** REQUESTED / **REQUESTED BY:** …" 0 "${MB[@]}" \
     --description "$TN"$'**IMPACT:** REQUESTED\n**REQUESTED BY:** operator, 2026-10-11'
printf '# title\r\n\r\nTechnical notes (for agents)\r\n**IMPACT:** BELOW-BAR\r\n**BELOW-BAR REASON:** paid-for analysis\r\n' > "$TMP/mb-crlf.md"
mbar "--description-file (a CRLF file, through the same reader)" 0 "${MB[@]}" --description-file "$TMP/mb-crlf.md"

echo "-- refusals: rc 2, before any request --"
mbar "no description at all" 2 "${MB[@]}"
eq "  …names the missing IMPACT line"           "true" "$(has 'states no IMPACT line' "$err")"
eq "  …lists the vocabulary"                    "true" "$(has 'IMPACT: RUNTIME | SECURITY | REQUESTED | BELOW-BAR' "$err")"
eq "  …and points at the doc that owns the bar" "true" "$(has 'README.md § kbcard create-card — the filing bar' "$err")"
mbar "a description with no IMPACT line" 2 "${MB[@]}" --description 'just a body'
mbar "an IMPACT label that is not at line start" 2 "${MB[@]}" --description 'see IMPACT: RUNTIME below'
mbar "an IMPACT kind outside the vocabulary" 2 "${MB[@]}" --description 'IMPACT: COSMETIC'
mbar "an IMPACT label with no kind" 2 "${MB[@]}" --description 'IMPACT:'
mbar "IMPACT: REQUESTED without REQUESTED BY" 2 "${MB[@]}" --description 'IMPACT: REQUESTED'
eq "  …names the missing REQUESTED BY line" "true" "$(has 'REQUESTED BY:' "$err")"
mbar "IMPACT: REQUESTED with an EMPTY REQUESTED BY (emphasis only)" 2 "${MB[@]}" \
     --description $'**IMPACT:** REQUESTED\n**REQUESTED BY:**'
mbar "IMPACT: BELOW-BAR without BELOW-BAR REASON" 2 "${MB[@]}" --description 'IMPACT: BELOW-BAR'
eq "  …names the missing BELOW-BAR REASON line" "true" "$(has 'BELOW-BAR REASON:' "$err")"
mbar "IMPACT: BELOW-BAR with an EMPTY reason" 2 "${MB[@]}" --description $'IMPACT: BELOW-BAR\nBELOW-BAR REASON:   '
printf 'no impact here\n' > "$TMP/mb-none.md"
mbar "--description-file with no IMPACT line" 2 "${MB[@]}" --description-file "$TMP/mb-none.md"
mbar "the IMPACT line in --name, not the description" 2 create-card --type fr --name 'IMPACT: RUNTIME'

echo "-- the opt-out is the board env's, exactly 'off' --"
mbar "KB_MINT_BAR=off in the board env: an IMPACT-less card passes" 0 --board offbar "${MB[@]}" --description 'just a body'
mbar "KB_MINT_BAR=off: no description at all passes too" 0 --board offbar "${MB[@]}"
mbar "KB_MINT_BAR=Off (not exactly 'off') stays ON" 2 --board oddbar "${MB[@]}" --description 'just a body'
eq "  …and WARNS that the value is not the opt-out" "true" "$(has "KB_MINT_BAR='Off'" "$err")"
mbar "KB_MINT_BAR=Off: a card that clears the bar still passes" 0 --board oddbar "${MB[@]}" --description "$TN"'IMPACT: RUNTIME'
eq "  …still warning" "true" "$(has "KB_MINT_BAR='Off'" "$err")"
mbar "KB_MINT_BAR=on is ON" 2 --board onbar "${MB[@]}" --description 'just a body'
eq "  …and is not warned about" "false" "$(has "KB_MINT_BAR=" "$err")"
# A board key, so the CALLING shell cannot switch it off (card#10858's one-source rule): an
# exported KB_MINT_BAR=off — e.g. left behind by sourcing the offbar env — does not reach `dev`.
export KB_MINT_BAR=off
mbar "an exported KB_MINT_BAR=off does not opt a board out" 2 "${MB[@]}" --description 'just a body'
# …and that is kb_board_keys_unset's doing: with KB_MINT_BAR dropped from the lib's unset, the
# exported value survives the board env (which declares none) and the same call is POSTed.
_rmut mint-bar-leak '' MB_LEAK 's/^    unset KB_BOARD_ID KB_WORKFLOW_ID KB_TYPING_MODE KB_MINT_BAR KB_TITLE_BAR KB_TWIN_BOARDS \\$/    unset KB_BOARD_ID KB_WORKFLOW_ID KB_TYPING_MODE KB_TITLE_BAR KB_TWIN_BOARDS \\/'
kb_stub_reset; rc=0; "$MB_LEAK" "${MB[@]}" --description 'just a body' </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the unset, the exported off leaks and the call is POSTed" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
unset KB_MINT_BAR

# THE CONTROL: with the bar's `return 2` removed, the same IMPACT-less call must REACH the wire —
# so the zero-request refusals above are the bar's, not a call that could never have been sent.
_rmut mint-bar 's/^    _kbc_mint_bar "\$desc" || return 2$/    _kbc_mint_bar "$desc" || :/' MB_MUT
kb_stub_reset; rc=0; "$MB_MUT" "${MB[@]}" --description 'just a body' </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the bar's return, the same call is POSTed" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
unset -f kb_stub_route mbar
unset MB_CARD MB MB_MUT MB_LEAK

# ---------------------------------------------------------------------------
echo "== plain-language card text: the rule file, T1-T6, D1, tags, --component / --risk (README.md § Plain-language card text) =="
# Every refusal below is asserted on its MESSAGE and on the request count it implies (none), and each
# has a known-good twin that IS written — so a refusal is the rule's, not a call that never sends.
RULES="$HERE/../bin/_card-text-rules.json"

echo "-- the rule file: parses, is schema 1, and every pattern is usable --"
eq "the rule file is one JSON object of schema 1" "agent-board-toolkit/card-text-rules|1" \
   "$(jq -r '"\(.schema)|\(.schema_version)"' "$RULES" 2>/dev/null)"
eq "it declares the FR's rule ids, once each" "D1 T1 T2 T3 T4 T5 T6" \
   "$(jq -r '[.title.rules[].id, .description.rules[].id] | sort | join(" ")' "$RULES")"
eq "every check is a kind kbcard applies" "" \
   "$(jq -r '.title.rules[] | .id as $i | .checks[] | select(.kind | IN("max_length", "prefix", "ere") | not) | "\($i):\(.kind)"' "$RULES")"
eq "every ere check names a boundary kbcard applies" "" \
   "$(jq -r '.title.rules[].checks[] | select(.kind == "ere") | select(.boundary | IN("word", "start", "none") | not) | .ere' "$RULES")"
_rf_bad=""
while IFS= read -r _re; do
    _rc=0; ( LC_ALL=C; [[ "x" =~ $_re ]] ) 2>/dev/null || _rc=$?
    [[ "$_rc" != 2 ]] || _rf_bad+="does-not-compile:$_re "
    if ( LC_ALL=C; [[ "" =~ ^($_re)$ ]] ); then _rf_bad+="matches-empty:$_re "; fi
done < <(jq -r '.title.rules[].checks[] | select(.kind == "ere") | .ere' "$RULES")
eq "every pattern compiles as a bash ERE and none matches the empty string" "" "$_rf_bad"
# The control for that loop: a pattern that matches the empty string IS caught by the same test.
eq "  control: the empty-match test catches [0-9]*" "true" "$( ( LC_ALL=C; [[ "" =~ ^([0-9]*)$ ]] ) && echo true || echo false)"
# README restates the closed lists for a human reader; this holds it level with the file.
_rd_sec="$(awk '/^## Plain-language card text/{f=1} f && /^## `kbcard field`/{exit} f' "$HERE/../README.md")"
_rd_miss=""
while IFS= read -r _v; do
    [[ "$(has "$_v" "$_rd_sec")" == true ]] || _rd_miss+="$_v "
done < <(jq -r '(.title.rules[].checks[] | select(.kind == "prefix") | .values[]),
                (.title.rules[].checks[] | select(.kind == "max_length") | "at most \(.limit) characters"),
                (.description.rules[].divider), (.tags.refused_prefixes[].prefix),
                (.tags.refused_on_native_type_boards[].prefix)' "$RULES")
eq "README § Plain-language card text names every closed-list value the rule file holds" "" "$_rd_miss"
eq "  control: that section was found at all" "true" "$(has 'Technical notes (for agents)' "$_rd_sec")"
# README § kbcard create-card — the filing bar keeps a table of the IMPACT kinds for a human reader
# (what each is for); its kinds and required lines must EQUAL the rule file's, in order.
_rd_kinds() {   # <readme> — `KIND|REQUIRED LINE: <text>` per table row
    awk '/^## `kbcard create-card` — the filing bar/{f=1; next} f && /^## /{exit} f' "$1" \
        | sed -nE 's/^\| `([A-Z0-9-]+)` \|[^|]*\| (a `([^`]*)` line|—) \|$/\1|\3/p'
}
_fb_kinds() {   # <rules>
    jq -r '.description.filing_bar.kinds[] | "\(.kind)|\(if .requires_line then "\(.requires_line): \(.requires_text)" else "" end)"' "$1"
}
eq "README's filing-bar kind table equals the rule file's kinds and required lines" "$(_fb_kinds "$RULES")" "$(_rd_kinds "$HERE/../README.md")"
eq "  control: the table was read at all" "true" "$(has 'REQUESTED|REQUESTED BY: <who, when, the ask>' "$(_rd_kinds "$HERE/../README.md")")"
jq '.description.filing_bar.kinds += [{"kind": "PLANTED"}]' "$RULES" > "$TMP/fb-planted.json"
eq "  control: a kind added to the rule file alone makes the two differ" "false" \
   "$([[ "$(_fb_kinds "$TMP/fb-planted.json")" == "$(_rd_kinds "$HERE/../README.md")" ]] && echo true || echo false)"
sed 's/^| `BELOW-BAR` |.*$//' "$HERE/../README.md" > "$TMP/fb-readme.md"
eq "  control: a kind dropped from README's table alone makes the two differ" "false" \
   "$([[ "$(_fb_kinds "$RULES")" == "$(_rd_kinds "$TMP/fb-readme.md")" ]] && echo true || echo false)"
unset -f _rd_kinds _fb_kinds

echo "-- the rule file's patterns are portable: a PCRE reader following README's algorithm agrees with kbcard --"
# README.md § The rule file's schema claims the patterns carry no backslash inside a bracket
# expression, never contain the delimiter `@`, and mean the same to a PCRE reader. Each claim is
# checked here over EVERY pattern the file holds (every string under a key `ere` or `*_ere`, so a
# pattern added under a new key is covered), and each check has a planted control that fails it.
_need -x "$(command -v perl || echo /no-perl-on-PATH)" perl
_ere_all() { jq -r '[paths(type == "string") as $p | select($p[-1] | tostring | test("^ere$|_ere$")) | getpath($p)] | .[]' "$1"; }
cat > "$TMP/ctr-reader.pl" <<'PERL'
use strict; use warnings; use JSON::PP; use Encode ();
# A second reader of bin/_card-text-rules.json, written from README.md § The rule file's schema.
# Modes: brackets <pattern> | titles <rules> <corpus> | descriptions <rules> <file>...
my $mode = shift @ARGV;
sub bracket_backslash {    # 1 when a `\` sits inside a bracket expression, else 0
    my ($p) = @_; my ($i, $n) = (0, length $p);
    while ($i < $n) {
        my $c = substr($p, $i, 1);
        if ($c eq '\\') { $i += 2; next }
        if ($c ne '[') { $i++; next }
        $i++; $i++ if substr($p, $i, 1) eq '^';
        my $first = $i;
        while ($i < $n) {
            my $d = substr($p, $i, 1);
            last if $d eq ']' && $i > $first;
            if ($d eq '[' && substr($p, $i + 1, 1) =~ /[:.=]/) {
                my $e = index($p, substr($p, $i + 1, 1) . ']', $i + 2);
                return 1 if $e < 0; $i = $e + 2; next;
            }
            return 1 if $d eq '\\';
            $i++;
        }
        $i++;
    }
    return 0;
}
if ($mode eq 'brackets') { print bracket_backslash($ARGV[0]), "\n"; exit 0 }
my $R = do { local $/; open my $fh, '<', shift @ARGV or die "rules: $!"; decode_json(<$fh>) };
sub rx { my ($re, $ic) = @_; return $ic ? qr/(?aai:$re)/ : qr/(?aa:$re)/ }
sub norm { my ($w) = @_; $w =~ s/[ \t\r\n\x0b\f]+/ /g; $w =~ s/^ //; $w =~ s/ $//; return $w }
sub leftmost {
    my ($t, $re, $b, $ic) = @_; my $q = rx($re, $ic);
    if ($b eq 'word')  { return $t =~ /(?<![A-Za-z0-9_])($q)(?![A-Za-z0-9_])/ ? ($-[1], $1) : () }
    if ($b eq 'start') { return $t =~ /^($q)/ ? (0, $1) : () }
    return $t =~ /($q)/ ? ($-[1], $1) : ();
}
if ($mode eq 'titles') {
    open my $c, '<', shift @ARGV or die "corpus: $!";
    while (my $title = <$c>) {
        chomp $title; print "=== $title\n";
        (my $trim = $title) =~ s/^[ \t\r\n\x0b\f]+|[ \t\r\n\x0b\f]+$//g;
        my $w = norm($title);
        for my $rule (@{ $R->{title}{rules} }) {
            for my $ck (@{ $rule->{checks} }) {
                if ($ck->{kind} eq 'max_length') {
                    my $len = length Encode::decode('UTF-8', $trim);
                    print "L\t$rule->{id}\t$len\t$ck->{limit}\n" if $len > $ck->{limit};
                } elsif ($ck->{kind} eq 'prefix') {
                    for my $v (@{ $ck->{values} }) {
                        next unless index($w, $v) == 0;
                        print "F\t$rule->{id}\t$v\n"; $w = norm(' ' . substr($w, length $v));
                    }
                } else {
                    while (my ($at, $tok) = leftmost($w, $ck->{ere}, $ck->{boundary}, $ck->{ignore_case})) {
                        die "empty match\n" if $tok eq '';
                        print "F\t$rule->{id}\t$tok\n";
                        $w = norm(substr($w, 0, $at) . ' ' . substr($w, $at + length $tok));
                    }
                }
            }
        }
        print "R\t$w\n";
    }
    exit 0;
}
if ($mode eq 'descriptions') {
    my $D = $R->{description}; my $fb = $D->{filing_bar};
    my ($div) = map { $_->{divider} } grep { $_->{id} eq 'D1' } @{ $D->{rules} };
    my $lab = sub { (my $l = $_[0]) =~ s/ /$fb->{label_space_ere}/g; $D->{line_lead_ere} . $l . $fb->{label_sep_ere} };
    for my $f (@ARGV) {
        my $text = do { local $/; open my $fh, '<', $f or die; <$fh> };
        my @lines = split /\n/, $text, -1;
        my ($kind, $kind_at, $div_at, $above, $req) = ('', -1, -1, 0, '');
        for my $n (0 .. $#lines) {
            my $up = uc $lines[$n];
            if ($kind eq '') {
                for my $k (@{ $fb->{kinds} }) {
                    next unless $up =~ rx($lab->($fb->{label}) . $k->{kind} . $fb->{kind_end_ere});
                    ($kind, $kind_at, $req) = ($k->{kind}, $n, $k->{requires_line} // ''); last;
                }
            }
            next if $div_at >= 0;
            (my $rest = $up) =~ s/${\ rx($D->{line_lead_ere})}//;
            $rest =~ s/${\ rx($D->{line_trail_ere})}//;
            if ($rest eq uc $div) { $div_at = $n } elsif ($lines[$n] !~ /^[ \t\r\n\x0b\f]*$/) { $above = 1 }
        }
        my $have = $req eq '' ? 1 : scalar grep { uc($_) =~ rx($lab->($req) . $fb->{value_ere}) } @lines;
        my $v = $kind eq '' ? 'noimpact' : !$have ? 'noreq' : $div_at < 0 ? 'nodiv'
              : !$above ? 'noabove' : $kind_at < $div_at ? 'above' : 'ok';
        print "$v\n";
    }
    exit 0;
}
if ($mode eq 'derived') {
    my $D = $R->{description}; my $fb = $D->{filing_bar};
    my $lab = sub { (my $l = $_[0]) =~ s/ /$fb->{label_space_ere}/g; $D->{line_lead_ere} . $l . $fb->{label_sep_ere} };
    for my $f (@ARGV) {
        my $text = do { local $/; open my $fh, '<', $f or die; <$fh> };
        my @up = map { uc } split /\n/, $text, -1;
        my $kind = '';
        LINE: for my $u (@up) {
            for my $k (@{ $fb->{kinds} }) {
                if ($u =~ rx($lab->($fb->{label}) . $k->{kind} . $fb->{kind_end_ere})) { $kind = $k->{kind}; last LINE }
            }
        }
        my @tags;
        for my $t (@{ $D->{derived_tags} // [] }) {
            next unless $kind ne '' && $t->{kind} eq $kind;
            my ($line) = grep { $_ =~ rx($lab->($t->{line}) . $fb->{value_ere}) } @up;
            next unless defined $line;
            for my $w (@{ $t->{leading_words} }) {
                (my $wr = $w) =~ s/ /$fb->{label_space_ere}/g;
                if ($line =~ rx($lab->($t->{line}) . $wr . $t->{word_end_ere})) { push @tags, $t->{tag}; last }
            }
        }
        print join(',', @tags) || '-', "\n";
    }
    exit 0;
}
die "mode?\n";
PERL
# kbcard's own answer over the same inputs, from the kbcard under test, against <rules>.
_kbc_titles() {   # <rules> <corpus>
    bash -c 'source "$1" >/dev/null 2>&1; KBC_TEXT_RULES="$2"; _KBC_RULES=""; _kbc_rules || exit 2
             while IFS= read -r t; do printf "=== %s\n" "$t"; _kbc_title_findings "$t"; done < "$3"' _ "$BIN" "$1" "$2"
}
_kbc_descs() {    # <rules> <file>...
    bash -c 'source "$1" >/dev/null 2>&1; KBC_TEXT_RULES="$2"; _KBC_RULES=""; shift 2
             for f in "$@"; do
                 d="$(cat "$f"; printf x)"; d="${d%x}"; rc=0
                 err="$(KB_MINT_BAR=on _kbc_mint_bar "$d" probe 2>&1)" || rc=$?
                 case "$rc:$err" in
                     0:*) echo ok ;; *"states no"*) echo noimpact ;; *"no non-empty"*) echo noreq ;;
                     *"has no '"'"'"*) echo nodiv ;; *"no plain-language text above"*) echo noabove ;;
                     *"sits above"*) echo above ;; *) echo "other:$rc" ;;
                 esac
             done' _ "$BIN" "$@"
}

_bs_hit=""
while IFS= read -r _re; do
    [[ "$(perl "$TMP/ctr-reader.pl" brackets "$_re")" == 0 ]] || _bs_hit+="$_re "
done < <(_ere_all "$RULES")
eq "no pattern in the rule file has a backslash inside a bracket expression" "" "$_bs_hit"
eq "  control: the bracket check flags a planted [\\.]" "1" "$(perl "$TMP/ctr-reader.pl" brackets '[\.]')"
eq "  control: …and not \\[[^]]*\\] or [[:space:]*_]" "0|0" \
   "$(perl "$TMP/ctr-reader.pl" brackets '\[[^]]*\]')|$(perl "$TMP/ctr-reader.pl" brackets '[[:space:]*_]')"
eq "the patterns were found at all (title and filing-bar keys alike)" "true|true" \
   "$(has 'rc[[:space:]]+[0-9]+' "$(_ere_all "$RULES")")|$(has '[^[:space:]*_]' "$(_ere_all "$RULES")")"
eq "no pattern contains @, the delimiter README names for a PCRE reader" "" "$(_ere_all "$RULES" | command grep -F '@' || true)"
eq "the filing-bar labels and kinds are plain literal text (A-Z, 0-9, -, and spaces in a label)" "" \
   "$(jq -r '.description.filing_bar | (.label, .kinds[].requires_line // empty | select(test("^[A-Z0-9 -]+$") | not)),
             (.kinds[].kind | select(test("^[A-Z0-9-]+$") | not))' "$RULES")"
eq "each derived tag's line and leading words are plain literal text, and its kind is a filing-bar kind" "" \
   "$(jq -r '[.description.filing_bar.kinds[].kind] as $k | .description.derived_tags[]
             | ((.line, .leading_words[]) | select(test("^[A-Z0-9 -]+$") | not)), (.kind | select(IN($k[]) | not))' "$RULES")"
eq "  control: the derived-tag fields were found at all" "REQUESTED|REQUESTED BY|2" \
   "$(jq -r '.description.derived_tags[0] | "\(.kind)|\(.line)|\(.leading_words | length)"' "$RULES")"

cat > "$TMP/ctr-titles.txt" <<'CORPUS'
Card titles follow a plain-language format
Fix docs/SPRINT.md parsing and README.md.
Explain `foo` and `bar baz` usage
Follow up card#11140 and fw#12, PR 12, pr#5, DL-0288, #123 and the #1 priority
[fw] CLASS: kb_board_keys_unset() with $KB_MINT_BAR and ${HOME} and --name in ~/x and /home/kanban/y
SECURITY: Security: a selftest, selftests, seen-to-fail, canon #5, rc 2 and RC 2 and RC1
OPERATOR-DIRECTED: and/or plain words, e.g. a 50/50 split, my-tool.sh foo.bar.md
   padded    with	tabs   and Built: v0.47.0
Speed up render() and a.b::c() calls, snake_case_word, read-only mode
Pick x\y from the list
flag --x-
--x--
--flag-
CLASS: CLASS: x
SECURITY: CLASS: x
CORPUS
printf '%s\n' "$(printf 'a%.0s' {1..81})" "$(printf '\xc3\xa9%.0s' {1..81})" >> "$TMP/ctr-titles.txt"
_pt="$(perl "$TMP/ctr-reader.pl" titles "$RULES" "$TMP/ctr-titles.txt" 2>&1)"
_bt="$(_kbc_titles "$RULES" "$TMP/ctr-titles.txt" 2>&1)"
eq "titles: the PCRE reader's findings and rewrites equal kbcard's, title by title" "$_bt" "$_pt"
eq "  control: the corpus exercises every title rule" "T1 T2 T3 T4 T5 T6" \
   "$(printf '%s\n' "$_bt" | awk -F'\t' '$1 == "F" || $1 == "L" {print $2}' | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//')"
# The planted control: a [\.] pattern means "backslash or dot" to kbcard's POSIX engine and "dot"
# to PCRE, and the corpus line `x\y` tells them apart — so this comparison can fail.
jq '(.title.rules[] | select(.id == "T3") | .checks) += [{"kind": "ere", "boundary": "none", "ignore_case": false, "what": "planted", "ere": "x[\\.]y"}]' \
   "$RULES" > "$TMP/ctr-planted.json"
eq "  control: with a planted x[\\.]y the bracket check flags it" "1" \
   "$(perl "$TMP/ctr-reader.pl" brackets "$(jq -r '.title.rules[] | select(.id == "T3") | .checks[-1].ere' "$TMP/ctr-planted.json")")"
eq "  control: …and the two readers DISAGREE on it" "false" \
   "$([[ "$(perl "$TMP/ctr-reader.pl" titles "$TMP/ctr-planted.json" "$TMP/ctr-titles.txt" 2>&1)" == "$(_kbc_titles "$TMP/ctr-planted.json" "$TMP/ctr-titles.txt" 2>&1)" ]] && echo true || echo false)"
# A flag token ending in `-` at the end of the title keeps its `-`: a word boundary that is end of
# text must not let the shorter token, followed by its own last `-`, win the match.
_tt() { printf '%s\n' "$1" > "$TMP/ctr-one.txt"; _kbc_titles "$RULES" "$TMP/ctr-one.txt" 2>&1 | sed 1d | tr '\t\n' ' |'; }
eq "the flag in 'flag --x-' is --x-, and the rewrite keeps no -" "F T3 --x-|R flag|" "$(_tt 'flag --x-')"
eq "the flag in '--x--' is --x--, and nothing is left" "F T3 --x--|R |" "$(_tt '--x--')"
eq "the flag in '--flag-' is --flag-, and nothing is left" "F T3 --flag-|R |" "$(_tt '--flag-')"
eq "  control: mid-title, the same flag was already whole" "F T3 --x-|R a b|" "$(_tt 'a --x- b')"
eq "a listed WORD: prefix is cut once: CLASS: CLASS: x keeps one" "F T6 CLASS:|R CLASS: x|" "$(_tt 'CLASS: CLASS: x')"
eq "  …and one a later cut exposes stays: SECURITY: CLASS: x keeps CLASS:" "F T6 SECURITY:|R CLASS: x|" "$(_tt 'SECURITY: CLASS: x')"
unset -f _tt

mkdir -p "$TMP/ctr-desc"
_cd() { printf '%s' "$2" > "$TMP/ctr-desc/$1"; }
_cd 01 $'Summary.\n\nTechnical notes (for agents)\nIMPACT: RUNTIME\n'
_cd 02 $'Summary.\n## **Technical notes (for agents):** ##\n> - **impact:** security'
_cd 03 $'Summary.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED  BY: operator, 2026-10-17'
_cd 04 $'Summary.\nTechnical notes (for agents)\n**IMPACT:** REQUESTED\n**REQUESTED BY:**   '
_cd 05 $'Summary.\nTechnical notes (for agents)\nIMPACT: BELOW-BAR\nBELOW-BAR REASON: a peer asked'
_cd 06 $'Summary.\nIMPACT: RUNTIME\nTechnical notes (for agents)\nx'
_cd 07 $'\n  \nTechnical notes (for agents)\nIMPACT: RUNTIME'
_cd 08 $'what broke\nIMPACT: RUNTIME'
_cd 09 $'Summary.\nTechnical notes (for agents)\nthe IMPACT: RUNTIME is mid-sentence'
_cd 10 $'Summary.\nTechnical notes (for agents)\nIMPACT: RUNTIMES'
_cd 11 $'Summary.\r\nTechnical notes (for agents)\r\nIMPACT: SECURITY\r\n'
_cd 12 $'Summary.\nTechnical notes (for agents) extra\nIMPACT: RUNTIME'
_cd 13 $'Summary.\nTechnical notes (for agents)\n\\IMPACT: RUNTIME'
_cd 14 $'Summary.\nTechnical notes (for agents)\nIMPACT: RUNTIME\nTechnical notes (for agents)'
_cd 15 $'\nTechnical notes (for agents)\nIMPACT: RUNTIME\nSummary.\nTechnical notes (for agents)'
_cd 16 $'\v\f \t\r\nTechnical notes (for agents)\nIMPACT: RUNTIME'
_cd 17 $'\xc2\xa0\nTechnical notes (for agents)\nIMPACT: RUNTIME'
_cd 18 $'Summary.\rTechnical notes (for agents)\rIMPACT: RUNTIME'
_pd="$(perl "$TMP/ctr-reader.pl" descriptions "$RULES" "$TMP"/ctr-desc/* 2>&1)"
_bd="$(_kbc_descs "$RULES" "$TMP"/ctr-desc/* 2>&1)"
eq "descriptions: the PCRE reader's filing-bar and D1 verdicts equal kbcard's" "$_bd" "$_pd"
eq "  control: the corpus reaches every verdict" "above noabove nodiv noimpact noreq ok" \
   "$(printf '%s\n' "$_bd" | LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//')"
# README.md § The rule file's schema states how a description is read; each statement has a case
# above whose verdict would differ were it false.
eq "the reading rules: a backslash is no lead, the first divider wins, blank is the six ASCII blanks, lines split on LF only" \
   "13:noimpact 14:ok 15:noabove 16:noabove 17:ok 18:noimpact" \
   "$(printf '%s\n' "$_bd" | awk 'NR >= 13 {printf "%s%d:%s", (NR > 13 ? " " : ""), NR, $0}')"
# The planted control: a [\\.] in the line lead means "backslash or dot" to kbcard's POSIX engine and
# "dot" to PCRE, and case 13's `\IMPACT:` line tells them apart — so this comparison can fail.
jq '.description.line_lead_ere = "^[[:space:]*_>#\\.-]*"' "$RULES" > "$TMP/ctr-dplanted.json"
eq "  control: with a planted [\\.] in the line lead the bracket check flags it" "1" \
   "$(perl "$TMP/ctr-reader.pl" brackets "$(jq -r '.description.line_lead_ere' "$TMP/ctr-dplanted.json")")"
eq "  control: …and the two readers DISAGREE on the descriptions" "false" \
   "$([[ "$(perl "$TMP/ctr-reader.pl" descriptions "$TMP/ctr-dplanted.json" "$TMP"/ctr-desc/* 2>&1)" == "$(_kbc_descs "$TMP/ctr-dplanted.json" "$TMP"/ctr-desc/* 2>&1)" ]] && echo true || echo false)"
# description.derived_tags: the PCRE reader's tags equal kbcard's, description by description.
mkdir -p "$TMP/ctr-dtag"
_cdt() { printf '%s' "$2" > "$TMP/ctr-dtag/$1"; }
_cdt 01 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator, chat 2026-10-29: "x"'
_cdt 02 $'S.\nTechnical notes (for agents)\n**IMPACT:** requested\n> - **Requested  by:** The   Operator, chat'
_cdt 03 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: sola-pm: "the operator may want this"'
_cdt 04 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operators-team'
_cdt 05 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator-bot'
_cdt 06 $'S.\nTechnical notes (for agents)\nIMPACT: RUNTIME\nREQUESTED BY: operator'
_cdt 07 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: sola-pm\nREQUESTED BY: operator'
_cdt 08 $'S.\r\nTechnical notes (for agents)\r\nIMPACT: REQUESTED\r\nREQUESTED BY: operator\r\n'
_cdt 09 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY:\nREQUESTED BY: operator'
_cdt 10 $'IMPACT: REQUESTED\nREQUESTED BY: theoperator'
_cdt 11 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator (via sola-pm), chat'
_cdt 12 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator\'s PM, chat'
_cdt 13 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator\xe2\x80\x99s PM, chat'
_cdt 14 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator.bot'
_cdt 15 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator/sola-pm'
_kbc_dtags() {    # <rules> <file>...
    bash -c 'source "$1" >/dev/null 2>&1; KBC_TEXT_RULES="$2"; _KBC_RULES=""; shift 2
             for f in "$@"; do
                 d="$(cat "$f"; printf x)"; d="${d%x}"
                 _kbc_derived_tags probe "$d" 2>/dev/null || { echo "rc:$?"; continue; }
                 echo "${_KBC_DERIVED:--}"
             done' _ "$BIN" "$@"
}
_bdt="$(_kbc_dtags "$RULES" "$TMP"/ctr-dtag/* 2>&1)"
eq "derived tags: the PCRE reader's tags equal kbcard's" "$_bdt" "$(perl "$TMP/ctr-reader.pl" derived "$RULES" "$TMP"/ctr-dtag/* 2>&1)"
eq "  control: kbcard tags exactly the operator cases (1, 2, 8, 9, 11)" "1 2 8 9 11" \
   "$(printf '%s\n' "$_bdt" | awk '$0 == "operator-directed" {printf "%s%d", (n++ ? " " : ""), NR}')"
# The planted control: a [\\.] in word_end_ere means "neither backslash nor dot" to kbcard's
# POSIX engine and "not a dot" to PCRE, and a backslash after the word tells them apart.
_cdt 16 $'S.\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator\\x'
jq '.description.derived_tags[0].word_end_ere = "([^\\.]|$)"' "$RULES" > "$TMP/ctr-tplanted.json"
eq "  control: …and with a planted [\\.] in word_end_ere the two readers DISAGREE" "false" \
   "$([[ "$(perl "$TMP/ctr-reader.pl" derived "$TMP/ctr-tplanted.json" "$TMP"/ctr-dtag/* 2>&1)" == "$(_kbc_dtags "$TMP/ctr-tplanted.json" "$TMP"/ctr-dtag/* 2>&1)" ]] && echo true || echo false)"
unset -f _ere_all _kbc_titles _kbc_descs _cd _cdt _kbc_dtags
unset _bdt
unset _bs_hit _pt _bt _pd _bd

_fresh_home
# dev (the default board): the title rules ON (no KB_TITLE_BAR declared — the product default), filing bar OFF so the
# title legs are about titles. dbar: the filing bar + D1 ON. The rest are the opt-out spellings, a
# board with native card types (for `type:`), and a tag-typed board.
KB_STUB_TITLE_BAR='' kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_IN_PROGRESS=49'
kb_stub_board_config toff 43 'export KB_STAGE_BACKLOG=48'                                    # KB_TITLE_BAR=off
KB_STUB_TITLE_BAR=Off kb_stub_board_config todd 44 'export KB_STAGE_BACKLOG=48'              # not exactly `off`
KB_STUB_TITLE_BAR='' KB_STUB_MINT_BAR='' kb_stub_board_config dbar 45 'export KB_STAGE_BACKLOG=48'
KB_STUB_TITLE_BAR='' kb_stub_board_config native 46 'export KB_STAGE_BACKLOG=48' 'export KB_TYPE_FR=21'
KB_STUB_TITLE_BAR='' kb_stub_board_config tagmode 47 'export KB_STAGE_BACKLOG=48' 'export KB_TYPE_FR=21' 'export KB_TYPING_MODE=tags'
kb_stub_install
PT_CARD='{"data":{"id":606,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":[],"payload":{}}}'
PT_FIELDS='{"data":[{"id":122,"key":"component","label":"Component","type":"multi_select","options":[{"value":"plugin"},{"value":"bridge"},{"value":"toolkit"},{"value":"docs"},{"value":"ci"},{"value":"process"}]},{"id":123,"key":"risk","label":"Risk","type":"enum","options":[{"value":"routine"},{"value":"reserved"}]},{"id":124,"key":"origin","label":"Origin","type":"string","options":null}]}'
export PT_CARD PT_FIELDS
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json*) printf '%s' "$KB_STUB_EMPTY_BOARD" ;;   # create-card's twin read
        "POST "*/tasks.json)                    printf '201\n%s' "$PT_CARD" ;;
        "PATCH "*/tasks/606.json)               printf '200\n%s' "$PT_CARD" ;;
        "GET "*/tasks/606.json*)                printf '200\n%s' "$PT_CARD" ;;
        "PATCH "*/tasks/60[78].json)            printf '200\n%s' "$PT_CARD" ;;
        "GET "*/tasks/607.json*)                printf '200\n%s' "$(jq -c '.data.id = 607 | .data.tags = ["a","b"]' <<<"$PT_CARD")" ;;
        "GET "*/tasks/608.json*)                printf '200\n%s' "$(jq -c '.data.id = 608 | .data.tags = ["a","operator-directed"]' <<<"$PT_CARD")" ;;
        "GET "*/boards/42/custom_fields.json*)  printf '200\n%s' "$PT_FIELDS" ;;
        "GET "*/boards/43/custom_fields.json*)  printf '200\n%s' '{"data":[]}' ;;
    esac
}
export -f kb_stub_route
# pt <label> <want-rc> <args…> — one kbcard call; a pass is exactly one write, a refusal NO request.
pt() {
    local label="$1" want="$2"; shift 2
    kbc "$@"
    if [[ "$want" == 0 ]]; then
        eq "$label → rc 0, one write" "0|1" "$rc|$(( $(kb_stub_count POST /tasks.json) + $(kb_stub_count PATCH /tasks/606.json) ))"
    else
        eq "$label → rc 2, NO request" "2|0" "$rc|$(kb_stub_total)"
    fi
}
PC=(create-card --type fr)
T80="$(printf 'a%.0s' {1..80})"

echo "-- T1: at most 80 characters --"
pt "an 81-character title is refused" 2 "${PC[@]}" --name "${T80}b"
eq "  …naming T1, the length and the fix" "true|true" \
   "$(has 'T1 (at most 80 characters): the title is 81 characters, over the limit of 80' "$err")|$(has 'shorten it' "$err")"
pt "  control: an 80-character title is written" 0 "${PC[@]}" --name "$T80"
pt "  control: the limit is counted after the trim (80 + padding)" 0 "${PC[@]}" --name "  $T80  "
pt "  control: the limit counts characters, not bytes (80 × é)" 0 "${PC[@]}" --name "$(printf '\xc3\xa9%.0s' {1..80})"

echo "-- T2: no file path --"
pt "docs/SPRINT.md in a title is refused" 2 "${PC[@]}" --name 'Update docs/SPRINT.md for the new sprint'
eq "  …naming T2 and the token" "true" "$(has 'T2 (no file path): docs/SPRINT.md' "$err")"
eq "  …with the token cut out of a suggested title" "true" "$(has 'suggested title: Update for the new sprint' "$err")"
eq "  …and the token as a technical-notes line" "true" "$(has 'technical notes line (paste it below the description'"'"'s Technical notes divider): docs/SPRINT.md' "$err")"
pt "a bare file name (README.md) is refused" 2 "${PC[@]}" --name 'Rewrite README.md'
pt "a ~/ path is refused" 2 "${PC[@]}" --name 'Clean up ~/worktrees'
pt "  control: the same idea in plain words is written" 0 "${PC[@]}" --name 'Update the sprint plan for the new sprint'
pt "  control: and/or and a 50/50 split are not paths" 0 "${PC[@]}" --name 'Pick one and/or the other, a 50/50 split'

echo "-- T3: no code identifier --"
pt "\`foo\` in a title is refused" 2 "${PC[@]}" --name 'Explain `foo` to readers'
eq "  …naming T3 and the token" "true" "$(has 'T3 (no code identifier): `foo`' "$err")"
pt "a snake_case word is refused" 2 "${PC[@]}" --name 'Rename kb_board_keys'
pt "a --flag is refused" 2 "${PC[@]}" --name 'Add a --quiet option'
pt "a \$VAR is refused" 2 "${PC[@]}" --name 'Honour $HOME everywhere'
pt "a call() is refused" 2 "${PC[@]}" --name 'Speed up render() calls'
pt "  control: a hyphenated word is not a flag" 0 "${PC[@]}" --name 'Make the read-only mode faster'

echo "-- T4: no card, PR, issue or DL number --"
pt "card#11140 in a title is refused" 2 "${PC[@]}" --name 'Follow up on card#11140'
eq "  …naming T4 and the token" "true" "$(has 'T4 (no card, PR, issue or DL number): card#11140' "$err")"
pt "DL-0288 is refused" 2 "${PC[@]}" --name 'Close DL-0288'
pt "PR 12 is refused (any case)" 2 "${PC[@]}" --name 'Land pr 12 first'
pt "#123 is refused" 2 "${PC[@]}" --name 'Fix the #123 crash'
pt "  control: a #1 ranking is not a reference" 0 "${PC[@]}" --name 'Make search the #1 priority'

echo "-- T5: no leading [...] prefix --"
pt "[fw] x is refused" 2 "${PC[@]}" --name '[fw] x'
eq "  …naming T5 and pointing at --component" "true|true" "$(has 'T5 (no leading [...] prefix): [fw]' "$err")|$(has '--component' "$err")"
pt "  control: brackets later in the title are fine" 0 "${PC[@]}" --name 'Show the [draft] label on cards'

echo "-- T6: no WORD: prefix from the closed list, no process jargon --"
pt "CLASS: x is refused" 2 "${PC[@]}" --name 'CLASS: x'
eq "  …naming T6 and the token" "true" "$(has 'T6 (no WORD: prefix and no process jargon): CLASS:' "$err")"
pt "uppercase SECURITY: is refused" 2 "${PC[@]}" --name 'SECURITY: tokens leak into logs'
pt "  control: Security: is the one allowed prefix" 0 "${PC[@]}" --name 'Security: tokens leak into logs'
pt "selftest jargon is refused" 2 "${PC[@]}" --name 'Add a selftest for search'
pt "rc 2 jargon is refused" 2 "${PC[@]}" --name 'Exit with rc 2 on a bad flag'
pt "  control: a release candidate (RC1) is not rc N" 0 "${PC[@]}" --name 'Ship the RC1 build'
pt "  control: rc N is case-sensitive, so RC 2 passes" 0 "${PC[@]}" --name 'Ship RC 2 to testers'

echo "-- several rules at once: one refusal names them all --"
pt "a title breaking T2, T3 and T4" 2 "${PC[@]}" --name 'Fix `x` in docs/a.md for card#5'
eq "  …names each rule once" "true|true|true" "$(has '  T2 (' "$err")|$(has '  T3 (' "$err")|$(has '  T4 (' "$err")"
eq "  …and one notes line carries every token" "true" "$(has 'divider): docs/a.md, `x`, card#5' "$err")"

echo "-- --name-file is the same text, and patch --name is held to the same rules --"
printf 'Follow up on card#11140\n' > "$TMP/pt-name.txt"
pt "create-card --name-file with a card number" 2 "${PC[@]}" --name-file "$TMP/pt-name.txt"
pt "patch --name with a card number" 2 patch --task 606 --name 'Follow up on card#11140'
eq "  …in the patch verb's own words" "true" "$(has 'kbcard: patch: the title breaks the plain-language card rules' "$err")"
pt "patch --name-file with a card number" 2 patch --task 606 --name-file "$TMP/pt-name.txt"
pt "  control: patch --name with a plain title is written" 0 patch --task 606 --name 'Follow up on the sprint plan'
pt "  control: patch --column reads no title, so an old card is never refused" 0 patch --task 606 --column backlog

echo "-- the opt-out is the board env's, exactly 'off' --"
pt "KB_TITLE_BAR=off: the refused title is written" 0 --board toff "${PC[@]}" --name 'Follow up on card#11140'
pt "KB_TITLE_BAR=Off (not exactly 'off') stays ON" 2 --board todd "${PC[@]}" --name 'Follow up on card#11140'
eq "  …and WARNS that the value is not the opt-out" "true" "$(has "KB_TITLE_BAR='Off'" "$err")"
export KB_TITLE_BAR=off
pt "an exported KB_TITLE_BAR=off does not opt a board out" 2 "${PC[@]}" --name 'Follow up on card#11140'
unset KB_TITLE_BAR

echo "-- D1: the description layout (with the filing bar ON) --"
DB=(--board dbar create-card --type fr --name 'A plain title')
pt "a description with no divider is refused" 2 "${DB[@]}" --description $'what broke\nIMPACT: RUNTIME'
eq "  …naming the missing divider and D1" "true|true" \
   "$(has "the description has no 'Technical notes (for agents)' line" "$err")|$(has 'D1 (README.md § Plain-language card text)' "$err")"
pt "IMPACT: above the divider is refused" 2 "${DB[@]}" --description $'what broke\nIMPACT: RUNTIME\nTechnical notes (for agents)\nsrc: x'
eq "  …saying it sits above" "true" "$(has "the IMPACT line sits above the 'Technical notes (for agents)' line" "$err")"
pt "a divider with nothing above it is refused" 2 "${DB[@]}" --description $'\n  \nTechnical notes (for agents)\nIMPACT: RUNTIME'
eq "  …saying there is no plain-language text above it" "true" "$(has 'no plain-language text above' "$err")"
pt "  control: summary, divider, IMPACT below is written" 0 "${DB[@]}" --description $'what broke\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
pt "  control: a decorated divider (## …:) counts" 0 "${DB[@]}" --description $'what broke\n\n## **Technical notes (for agents):**\nIMPACT: RUNTIME'
pt "  control: a divider with a closing ## counts" 0 "${DB[@]}" --description $'what broke\n\n## Technical notes (for agents) ##\nIMPACT: RUNTIME'
pt "patch --description is held to D1 too" 2 --board dbar patch --task 606 --description $'what broke\nIMPACT: RUNTIME'
eq "  …in the patch verb's own words" "true" "$(has 'kbcard: patch: the description has no' "$err")"
pt "  control: patch --description with the layout is written" 0 --board dbar patch --task 606 --description $'what broke\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'

echo "-- tags are for filtering --"
pt "--tags owner:a/b is refused" 2 "${PC[@]}" --name 'A plain title' --tags owner:a/b
eq "  …naming the tag and where the data belongs" "true|true" "$(has "'owner:a/b' is a data tag" "$err")|$(has 'assignee' "$err")"
pt "a padded data tag in a list is refused" 2 "${PC[@]}" --name 'A plain title' --tags 'ok, idem:k1'
pt "patch --add-tags related:x is refused" 2 patch --task 606 --add-tags related:x
pt "patch --tags design:y is refused" 2 patch --task 606 --tags design:y
pt "  control: a filtering tag is written" 0 "${PC[@]}" --name 'A plain title' --tags needs-review
pt "  control: --remove-tags owner:a/b is written (it is how a card moves off one)" 0 patch --task 606 --remove-tags owner:a/b
pt "type: is refused on a board with a native card type" 2 --board native "${PC[@]}" --name 'A plain title' --tags type:bug
eq "  …naming the env key and --type" "true|true" "$(has 'KB_TYPE_FR' "$err")|$(has 'use --type' "$err")"
pt "  control: type: is written on a tag-typed board" 0 --board tagmode "${PC[@]}" --name 'A plain title' --tags type:bug
pt "  control: type: is written where no native type is mapped" 0 "${PC[@]}" --name 'A plain title' --tags type:bug
kbc --board native create-card --type bug --name 'A plain title'
eq "  …and the type: tag create-card adds itself (an alias with no native id) is not refused" "0|true" \
   "$rc|$(kb_stub_bodies POST /tasks.json | jq -c '.tags | index("type:bug") != null')"

echo "-- --component / --risk are checked against the board's option sets --"
kbc "${PC[@]}" --name 'A plain title' --risk nonsense
eq "--risk nonsense → rc 2, the field read only, NO write" "2|1|0" "$rc|$(kb_stub_count GET /boards/42/custom_fields.json)|$(kb_stub_count POST /tasks.json)"
eq "  …naming the value and the option set" "true" "$(has "'nonsense' is not an option of the 'risk' field on board 42 — its options are: routine, reserved" "$err")"
kbc "${PC[@]}" --name 'A plain title' --risk routine --component plugin,docs
eq "  control: --risk routine --component plugin,docs → rc 0, one read, one POST" "0|1|1" \
   "$rc|$(kb_stub_count GET /boards/42/custom_fields.json)|$(kb_stub_count POST /tasks.json)"
eq "  …the enum as a string and the multi_select as an array" '{"component":["plugin","docs"],"risk":"routine"}' \
   "$(kb_stub_bodies POST /tasks.json | jq -c '.payload | {component, risk}')"
kbc "${PC[@]}" --name 'A plain title' --component plugin,web
eq "--component with one unknown member → rc 2, no write, naming it" "2|0|true" "$rc|$(kb_stub_count POST /tasks.json)|$(has "'web' is not an option" "$err")"
kbc "${PC[@]}" --name 'A plain title' --risk routine,reserved
eq "--risk with two values on an enum → rc 2, no write" "2|0|true" "$rc|$(kb_stub_count POST /tasks.json)|$(has 'takes ONE value' "$err")"
kbc --board toff "${PC[@]}" --name 'A plain title' --risk routine
eq "--risk on a board with no risk field → rc 2, no write" "2|0|true" "$rc|$(kb_stub_count POST /tasks.json)|$(has "board 43 has no 'risk' custom field" "$err")"
kbc patch --task 606 --component bridge
eq "patch --component bridge → rc 0, written as the payload key" "0|[\"bridge\"]" "$rc|$(kb_stub_bodies PATCH /tasks/606.json | jq -c '.payload.component')"
kbc patch --task 606 --risk nonsense
eq "patch --risk nonsense → rc 2, no PATCH" "2|0" "$rc|$(kb_stub_count PATCH /tasks/606.json)"
pt "  and no field read at all when neither flag is passed" 0 "${PC[@]}" --name 'A plain title'
eq "  …(zero reads of the field set)" "0" "$(kb_stub_count GET /boards/42/custom_fields.json)"

echo "-- title-check / description-check: the same checks, no request, no token --"
kbc title-check --name 'Follow up on card#11140'
eq "title-check on a refused title → rc 2, NO request, the same refusal" "2|0|true" \
   "$rc|$(kb_stub_total)|$(has 'T4 (no card, PR, issue or DL number): card#11140' "$err")"
eq "  …saying it was a dry run" "true" "$(has 'this was a dry run; no request is ever sent.' "$err")"
kbc title-check --name 'Follow up on the sprint plan'
eq "  control: title-check on a plain title → rc 0, NO request" "0|0|true" "$rc|$(kb_stub_total)|$(has 'passes' "$err")"
kbc --board toff title-check --name 'Follow up on card#11140'
eq "title-check on an opted-out board → rc 0, says so" "0|true" "$rc|$(has 'KB_TITLE_BAR=off' "$err")"
kbc --board dbar description-check --description $'what broke\nIMPACT: RUNTIME'
eq "description-check with no divider → rc 2, NO request" "2|0|true" "$rc|$(kb_stub_total)|$(has "no 'Technical notes (for agents)' line" "$err")"
kbc --board dbar description-check --description $'what broke\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
eq "  control: description-check on the layout → rc 0" "0|0" "$rc|$(kb_stub_total)"
kbc title-check
eq "title-check with no text → rc 2 naming the flags" "2|true" "$rc|$(has 'title-check requires --name' "$err")"
# No token: the dry runs read the board env only. With the token file gone, create-card cannot load
# its config at all, and title-check still answers.
mv "$KB_STUB_TOKEN_FILE" "$TMP/token.away"
kbc title-check --name 'Follow up on the sprint plan'
eq "title-check with the token file gone → rc 0" "0" "$rc"
kbc "${PC[@]}" --name 'Follow up on the sprint plan'
eq "  control: create-card with the token file gone → rc 2 (it needs the token)" "2|true" "$rc|$(has 'token file not readable' "$err")"
mv "$TMP/token.away" "$KB_STUB_TOKEN_FILE"

echo "-- the refusals come from the rule file --"
# A kbcard beside an EDITED rule file: T1 at 20 and a new T6 prefix. The real file accepts both
# titles below, the edited one refuses them — so the limit and the list are read, not restated.
RE_BIN="$TMP/rules-edit/kbcard"; mkdir -p "$TMP/rules-edit"
cp "$(readlink -f "$BIN")" "$RE_BIN"; cp "$(dirname "$(readlink -f "$BIN")")/_kb-board-lib.sh" "$TMP/rules-edit/"
jq '(.title.rules[] | select(.id == "T1") | .checks[0].limit) = 20
    | (.title.rules[] | select(.id == "T6") | .checks[0].values) += ["WIBBLE:"]' "$RULES" > "$(dirname "$RE_BIN")/_card-text-rules.json"
kb_stub_reset; rc=0; err="$("$RE_BIN" "${PC[@]}" --name 'A title of thirty characters' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "with T1 set to 20 in the file, a 28-character title → rc 2 naming the new limit" "2|true|0" "$rc|$(has 'over the limit of 20' "$err")|$(kb_stub_total)"
kb_stub_reset; rc=0; err="$("$RE_BIN" "${PC[@]}" --name 'WIBBLE: a plain title' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "with WIBBLE: added to T6 in the file → rc 2 naming it" "2|true" "$rc|$(has 'T6 (no WORD: prefix and no process jargon): WIBBLE:' "$err")"
pt "  control: the real file accepts the 28-character title" 0 "${PC[@]}" --name 'A title of thirty characters'
pt "  control: the real file accepts WIBBLE:" 0 "${PC[@]}" --name 'WIBBLE: a plain title'
rm -f "$(dirname "$RE_BIN")/_card-text-rules.json"
kb_stub_reset; rc=0; err="$("$RE_BIN" "${PC[@]}" --name 'A plain title' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "a kbcard with no rule file beside it → rc 2, NO request, naming the file" "2|0|true" \
   "$rc|$(kb_stub_total)|$(has 'the card-text rule file is not readable' "$err")"
jq '.schema_version = 2' "$RULES" > "$(dirname "$RE_BIN")/_card-text-rules.json"
kb_stub_reset; rc=0; err="$("$RE_BIN" "${PC[@]}" --name 'A plain title' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "a rule file of another schema_version → rc 2, NO request" "2|0|true" "$rc|$(kb_stub_total)|$(has 'is not a schema_version 1' "$err")"

echo "-- a mistake anywhere in the rule file refuses; it never switches a rule off --"
# rf <jq filter> <args…> — one call of a kbcard beside the shipped rule file edited by the filter.
rf() {
    jq "$1" "$RULES" > "$TMP/rules-edit/_card-text-rules.json"; shift
    BIN="$RE_BIN" kbc "$@"
}
# rf_bad <label> <jq filter> <the message's part> <args…>
rf_bad() {
    local label="$1" edit="$2" want="$3"; shift 3
    rf "$edit" "$@"
    eq "$label → rc 2, NO request, naming the file and the entry" "2|0|true|true" \
       "$rc|$(kb_stub_total)|$(has "$TMP/rules-edit/_card-text-rules.json has a mistake in it" "$err")|$(has "$want" "$err")"
}
RF_DESC=$'Summary.\n\nTechnical notes (for agents)\nIMPACT: REQUESTED\nREQUESTED BY: operator, 2026-10-29'
RF_NOVALUES='del(.title.rules[5].checks[0].values)'
rf_bad "a prefix rule without values, title-check" "$RF_NOVALUES" \
    'title.rules[5].checks[0].values must be of type array, not null' title-check --name 'CLASS: a plain title'
rf_bad "a prefix rule without values, create-card with a forbidden title" "$RF_NOVALUES" \
    'title.rules[5].checks[0].values must be of type array, not null' "${PC[@]}" --name 'CLASS: a plain title'
rf_bad "no refused_prefixes, create-card with an owner: tag" 'del(.tags.refused_prefixes)' \
    'tags.refused_prefixes must be of type array, not null' "${PC[@]}" --name 'A plain title' --tags owner:a/b
rf_bad "leading_words as text, patch with a description that earns the tag" \
    '.description.derived_tags[0].leading_words = "OPERATOR"' \
    'description.derived_tags[0].leading_words must be of type array, not string' patch --task 607 --description "$RF_DESC"
rf_bad "two mistakes" 'del(.tags.refused_prefixes) | .title.rules = 5' \
    'title.rules must be of type array, not number; tags.refused_prefixes must be' "${PC[@]}" --name 'A plain title'
# The right type, and still a rule that would be skipped or applied wrongly.
while IFS='~' read -r edit want; do
    rf_bad "$edit" "$edit" "$want" "${PC[@]}" --name 'A plain title'
done <<'CASES'
.title.rules[1].checks[0].kind = "eer"~title.rules[1].checks[0].kind is "eer", not one of: max_length, prefix, ere
.title.rules[1].checks[0].boundary = "wrod"~title.rules[1].checks[0].boundary is "wrod", not one of: word, start, none
.title.rules[1].checks[0].ere = "(a"~title.rules[1].checks[0].ere is not a valid pattern
.title.rules[0].checks[0].limit = 80.5~title.rules[0].checks[0].limit must be a whole number
.title.rules[1].checks[0].ere = "a\nb"~title.rules[1].checks[0].ere must not contain a line break
.description.line_lead_ere = "[[:space:]*_>#-]*"~description.line_lead_ere must start with ^
.description.line_trail_ere = "[[:space:]*_:#]*"~description.line_trail_ere must end with $
.description.filing_bar.value_ere = ""~description.filing_bar.value_ere must not be empty
.description.filing_bar.kinds[0].kind = "Runtime"~description.filing_bar.kinds[0].kind must be written with only capital letters
.description.filing_bar.kinds[2] |= (.require_line = .requires_line | del(.requires_line))~description.filing_bar.kinds[2] has requires_text without requires_line
.description.derived_tags[0].kind = "REQUEST"~description.derived_tags[0].kind is "REQUEST", not one of: RUNTIME
.description.derived_tags[0].leading_words = ["operator"]~description.derived_tags[0].leading_words[0] must be written with only capital letters
.description.derived_tags[0].leading_words = []~description.derived_tags[0].leading_words must not be empty
.description.rules[0].id = "D2"~description.rules must have exactly one entry with the id D1
CASES
# Every entry of the shipped file in turn, one per list, given a wrong type. What is accepted must be
# exactly what no reader uses, so a key added to the file is checked or listed here.
RF_SWEEP="$(jq -c '. as $r | [paths] | unique_by(map(if type == "number" then "[]" else . end))[] | . as $p
                   | {at: (map(if type == "number" then "[]" else . end) | join(".")),
                      file: ($r | setpath($p; if getpath($p) | type == "object" then [] else {} end))}' "$RULES")"
RF_ACCEPTED="$(while IFS= read -r _rf; do
        jq -c .file <<<"$_rf" > "$TMP/rf-sweep.json"
        if ( KBC_TEXT_RULES="$TMP/rf-sweep.json"; _KBC_RULES=""; _kbc_rules 2>/dev/null ); then jq -r .at <<<"$_rf"; fi
    done <<<"$RF_SWEEP" | LC_ALL=C sort | tr '\n' ' ')"
eq "every entry a reader uses is refused with a wrong type; only these are not looked at" \
   "about description.rules.[].summary tags.summary title.rules.[].checks.[].what twin.stop_words.[] " "$RF_ACCEPTED"
eq "  control: the sweep reached the nested entries" "true" "$(has 'derived_tags.[].leading_words.[]' "$RF_SWEEP")"

rf . "${PC[@]}" --name 'A plain title'
eq "  control: the shipped file → rc 0, one POST" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
rf '.comment = 1 | .title.comment = [] | .title.rules[0].comment = "why" | .tags.refused_prefixes[0].comment = {}' \
    "${PC[@]}" --name 'A plain title'
eq "keys no reader knows → accepted" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
rf 'del(.twin, .description.derived_tags)' patch --task 606 --name 'A plain title'
eq "an older file without the twin and derived_tags sections → patch still works" "0|1" "$rc|$(kb_stub_count PATCH /tasks/606.json)"
rf "$RF_NOVALUES" patch --task 606 --column backlog
eq "a mistake in the file, and a patch that writes no text or tag → rc 0, one PATCH" "0|1" "$rc|$(kb_stub_count PATCH /tasks/606.json)"
rf "$RF_NOVALUES" list
eq "a mistake in the file, and list → rc 0, nothing said about the file" "0|false" "$rc|$(has 'has a mistake in it' "$err")"
rf "$RF_NOVALUES" --board toff title-check --name 'CLASS: a plain title'
eq "a mistake in the file, and title-check on a board with KB_TITLE_BAR=off → rc 0" "0" "$rc"
unset -f rf rf_bad
unset RF_DESC RF_NOVALUES RF_SWEEP RF_ACCEPTED _rf

# THE CONTROL for "NO request": with the title bar's `return 2` removed, the same refused title
# reaches the wire — so the zero-request refusals above are the bar's.
_rmut title-bar 's/^    _kbc_title_bar create-card "\$name" || return 2$/    _kbc_title_bar create-card "$name" || :/' TB_MUT
kb_stub_reset; rc=0; "$TB_MUT" "${PC[@]}" --name 'Follow up on card#11140' </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the title bar's return, the same call is POSTed" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
_rmut tag-guard 's/^    _kbc_tag_guard --tags "\$tags" || return 2$/    _kbc_tag_guard --tags "$tags" || :/' TG_MUT
kb_stub_reset; rc=0; "$TG_MUT" "${PC[@]}" --name 'A plain title' --tags owner:a/b </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the tag guard's return, --tags owner:a/b is POSTed" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
echo "-- a description that says the operator asked for the card earns the operator-directed tag --"
# README.md § Plain-language card text owns the rule; description.derived_tags of the rule file is
# its data. dbar has the filing bar ON, dev has it OFF, and the tag follows the text on both.
OD_TN=$'What it is, in plain words.\n\nTechnical notes (for agents)\nIMPACT: REQUESTED\n'
OD_OP="${OD_TN}"'REQUESTED BY: operator, chat 2026-10-29: "add it"'
_od_tags() { kb_stub_bodies "$1" "$2" | jq -c '.tags'; }
kbc --board dbar create-card --type fr --name 'A plain title' --description "$OD_OP"
eq "REQUESTED BY: operator, … → the card is created with the tag" '0|["type:fr","operator-directed"]' "$rc|$(_od_tags POST /tasks.json)"
eq "  …and says so, and why" "true" \
   "$(has "kbcard: create-card: the card gets the tag 'operator-directed', because the description says the operator asked for this card (IMPACT is REQUESTED and the REQUESTED BY line starts with \"operator\")" "$err")"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'**REQUESTED BY:** The operator, chat 2026-10-29: "add it"'
eq "REQUESTED BY: The operator, … (emphasised, any case) → tagged" '0|["type:fr","operator-directed"]|true' \
   "$rc|$(_od_tags POST /tasks.json)|$(has 'starts with "the operator"' "$err")"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'REQUESTED BY: sola-pm, chat 2026-10-29: "the operator may want this"'
eq "REQUESTED BY: sola-pm, …: \"the operator may want this\" → no tag, nothing said" '0|["type:fr"]|false' \
   "$rc|$(_od_tags POST /tasks.json)|$(has 'operator-directed' "$err")"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'REQUESTED BY: operators-team, 2026-10-29'
eq "REQUESTED BY: operators-team → no tag (operator must end at a word boundary)" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'REQUESTED BY: operator-bot, 2026-10-29'
eq "REQUESTED BY: operator-bot → no tag (a - continues the word)" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"$'REQUESTED BY: sola-pm, 2026-10-29\nREQUESTED BY: operator, 2026-10-29'
eq "the first REQUESTED BY line decides: sola-pm first → no tag" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --description $'Summary.\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
eq "IMPACT: RUNTIME with no such line → no tag" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --description $'Summary.\n\nTechnical notes (for agents)\nIMPACT: RUNTIME\nREQUESTED BY: operator, 2026-10-29'
eq "IMPACT: RUNTIME beside a REQUESTED BY: operator line → no tag (the kind decides)" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar create-card --type fr --name 'A plain title' --tags 'x, operator-directed' --description "$OD_OP"
eq "the caller already passes --tags operator-directed → it appears once" '0|1' \
   "$rc|$(kb_stub_bodies POST /tasks.json | jq '[.tags[] | select(test("operator-directed"))] | length')"
_rmut od-dedupe 's/^    extra="\$(_kbc_tags_missing "\$tags" "\$_KBC_DERIVED")"$/    extra="$_KBC_DERIVED"/' OD_MUT
kb_stub_reset; rc=0; "$OD_MUT" --board dbar create-card --type fr --name 'A plain title' --tags 'x, operator-directed' \
    --description "$OD_OP" </dev/null >/dev/null 2>&1 || rc=$?
eq "  control: WITHOUT the dedupe, the same call sends it twice" '0|2' \
   "$rc|$(kb_stub_bodies POST /tasks.json | jq '[.tags[] | select(test("operator-directed"))] | length')"
kbc create-card --type fr --name 'A plain title' --description "$OD_OP"
eq "KB_MINT_BAR=off (board dev) → still tagged" '0|["type:fr","operator-directed"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar patch --task 607 --description "$OD_OP"
eq "patch --description adding the line on a card tagged a,b → a,b,operator-directed" '0|["a","b","operator-directed"]|1' \
   "$rc|$(_od_tags PATCH /tasks/607.json)|$(kb_stub_count GET /tasks/607.json)"
eq "  …and says so" "true" "$(has "kbcard: patch: the card gets the tag 'operator-directed'" "$err")"
kbc --board dbar patch --task 608 --description $'Summary.\n\nTechnical notes (for agents)\nIMPACT: RUNTIME'
eq "patch --description without the line on a card that has the tag → tags untouched (no tag write, no read)" '0|null|0' \
   "$rc|$(_od_tags PATCH /tasks/608.json)|$(kb_stub_count GET /tasks/608.json)"
kbc --board dbar patch --task 608 --tags c --description "$OD_OP"
eq "patch --tags c with the line → c, the kept tags, then operator-directed" '0|["c","operator-directed"]' "$rc|$(_od_tags PATCH /tasks/608.json)"
kbc --board dbar patch --task 607 --add-tags c --description "$OD_OP"
eq "patch --add-tags c with the line → it rides add_tags, no read, no tags replace" '0|["c","operator-directed"]|null|0' \
   "$rc|$(kb_stub_bodies PATCH /tasks/607.json | jq -c '.add_tags')|$(_od_tags PATCH /tasks/607.json)|$(kb_stub_count GET /tasks/607.json)"
kbc --board dbar patch --task 608 --remove-tags operator-directed --description "$OD_OP"
eq "patch --remove-tags operator-directed with the line → the removal wins, said once" '0|null|["operator-directed"]|1' \
   "$rc|$(kb_stub_bodies PATCH /tasks/608.json | jq -c '.add_tags')|$(kb_stub_bodies PATCH /tasks/608.json | jq -c '.remove_tags')|$(printf '%s\n' "$err" | command grep -c 'operator-directed')"
# The board trims each tag before it compares two, so a blank-padded spelling is the same tag.
_od_pad() {   # <bin> — the three padded spellings, one line each: remove_tags+add_tags, tags, add_tags
    kb_stub_reset; rc=0; "$1" --board dbar patch --task 608 --remove-tags 'triaged, operator-directed' \
        --description "$OD_OP" </dev/null >/dev/null 2>&1 || rc=$?
    echo "$rc|$(kb_stub_bodies PATCH /tasks/608.json | jq -c '[.add_tags, .remove_tags]')"
    kb_stub_reset; rc=0; "$1" --board dbar patch --task 608 --tags 'x, operator-directed' \
        --description "$OD_OP" </dev/null >/dev/null 2>&1 || rc=$?
    echo "$rc|$(_od_tags PATCH /tasks/608.json)"
    kb_stub_reset; rc=0; "$1" --board dbar patch --task 607 --add-tags 'c, operator-directed' \
        --description "$OD_OP" </dev/null >/dev/null 2>&1 || rc=$?
    echo "$rc|$(kb_stub_bodies PATCH /tasks/607.json | jq -c '.add_tags')"
}
_odp="$(_od_pad "$BIN")"
eq "patch --remove-tags 'triaged, operator-directed' with the line → the removal wins: not in add_tags beside remove_tags" \
   '0|[null,["triaged"," operator-directed"]]' "$(sed -n 1p <<<"$_odp")"
eq "patch --tags 'x, operator-directed' with the line → the tag is sent once" '0|["x"," operator-directed"]' "$(sed -n 2p <<<"$_odp")"
eq "patch --add-tags 'c, operator-directed' with the line → the tag is sent once" '0|["c"," operator-directed"]' "$(sed -n 3p <<<"$_odp")"
_rmut od-trim 's/^        \[\[ "\$(_kbc_trim_blank "\$m")" == "\$want" \]\] && return 0$/        [[ "$m" == "$want" ]] \&\& return 0/' OD_MUT
eq "  control: WITHOUT _kbc_tag_listed's trim, all three send the padded tag beside the plain one" \
   '0|[["operator-directed"],["triaged"," operator-directed"]] 0|["x"," operator-directed","operator-directed"] 0|["c"," operator-directed","operator-directed"]' \
   "$(_od_pad "$OD_MUT" | tr '\n' ' ' | sed 's/ $//')"
for _odw in "operator's PM" $'operator\xe2\x80\x99s PM' operator.bot operator/sola-pm; do
    kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}REQUESTED BY: $_odw, 2026-10-29"
    eq "REQUESTED BY: $_odw → no tag (the word ends only at a blank, , ; : ( or the line's end)" '0|["type:fr"]' "$rc|$(_od_tags POST /tasks.json)"
done
kbc --board dbar create-card --type fr --name 'A plain title' --description "${OD_TN}"'REQUESTED BY: operator (via sola-pm), 2026-10-29'
eq "REQUESTED BY: operator (via sola-pm) → tagged" '0|["type:fr","operator-directed"]' "$rc|$(_od_tags POST /tasks.json)"
kbc --board dbar patch --task 607 --column backlog
eq "  control: a patch writing no description reads no tag rule" '0|null' "$rc|$(_od_tags PATCH /tasks/607.json)"
# The rule is the file's: a kbcard beside an edited copy tags what that copy says.
OD_BIN="$TMP/od-edit/kbcard"; mkdir -p "$TMP/od-edit"
cp "$(readlink -f "$BIN")" "$OD_BIN"; cp "$(dirname "$(readlink -f "$BIN")")/_kb-board-lib.sh" "$TMP/od-edit/"
jq '.description.derived_tags[0] |= (.tag = "planted-tag" | .leading_words = ["SOLA-PM"])' "$RULES" > "$TMP/od-edit/_card-text-rules.json"
kb_stub_reset; rc=0; err="$("$OD_BIN" --board dbar create-card --type fr --name 'A plain title' \
    --description "${OD_TN}"'REQUESTED BY: sola-pm, 2026-10-29' 2>&1 >/dev/null </dev/null)" || rc=$?
eq "with the rule file's tag and words edited, the edited rule tags the card" '0|["type:fr","planted-tag"]' "$rc|$(_od_tags POST /tasks.json)"
unset -f _od_tags _od_pad
unset OD_TN OD_OP OD_BIN OD_MUT _odp _odw

unset -f kb_stub_route pt
unset PT_CARD PT_FIELDS PC DB T80 RULES RE_BIN TB_MUT TG_MUT _rf_bad _re _rc _rd_sec _rd_miss _v

_summary "kbcard-selftest"
