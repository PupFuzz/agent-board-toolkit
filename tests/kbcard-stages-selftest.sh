#!/usr/bin/env bash
# kbcard-stages-selftest.sh — `kbcard stages`, which reads the board env and sends nothing, and the
# exit codes of `kb_confirm_card`. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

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
_mktmp_scratch --home
kb_stub_scrub_env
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

_summary "kbcard-stages-selftest"
