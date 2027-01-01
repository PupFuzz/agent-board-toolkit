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
# Every row must be stage_name's own answer for its id. These checks compare the two results; they
# cannot tell whether the verb calls stage_name or holds an equal copy of it.

KB_BOARD_ID=42
# ALPHA sorts first by name and last by id. `unique_by(.id)` leaves the rows in id order, so with ids
# that rise with the names the order check below would pass without any sort by name.
export KB_STAGE_BACKLOG=48 KB_STAGE_IN_PROGRESS=49 KB_STAGE_TESTING=77 KB_STAGE_ALPHA=90
ST_ROWS="$(cmd_stages)"
eq "stages: emits a JSON array"                      "array" "$(jq -r 'type' <<<"$ST_ROWS")"
eq "stages: one row per mapped stage"                "4"     "$(jq 'length' <<<"$ST_ROWS")"
# Over every row: `.[0] | keys` would miss a key on a later one.
eq "stages: EVERY row is {id, name} and nothing else" '[["id","name"]]' \
   "$(jq -c '[.[] | keys] | unique' <<<"$ST_ROWS")"
eq "stages: the id is a NUMBER, so it joins list's stage projection without a cast" "number" \
   "$(jq -r '.[0].id | type' <<<"$ST_ROWS")"
eq "stages: a board's OWN taxonomy resolves, not only names kbcard spells" "77" \
   "$(jq -r '.[] | select(.name == "testing") | .id' <<<"$ST_ROWS")"
eq "stages: a multi-word suffix keeps its underscores" "in_progress" \
   "$(jq -r '.[] | select(.id == 49) | .name' <<<"$ST_ROWS")"
# Nothing in the board env says in which order the columns stand.
eq "stages: NO ordinal key is invented on any row" "true" \
   "$(jq -r 'map(has("ordinal") or has("position") or has("order")) | any | not' <<<"$ST_ROWS")"
eq "stages: rows are sorted by name" "true" \
   "$(jq -r '. == (. | sort_by(.name))' <<<"$ST_ROWS")"
eq "  …over a fixture that can answer NO (its id order disagrees with its name order)" "false" \
   "$(jq -r '[.[].id] == ([.[].id] | sort)' <<<"$(jq -c 'sort_by(.name)' <<<"$ST_ROWS")")"

ST_BAD=""
while IFS=$'\t' read -r _id _nm; do
    [[ -n "$_id" ]] || continue
    [[ "$(stage_name "$_id")" == "$_nm" ]] || ST_BAD+="$_id=$_nm "
done < <(jq -r '.[] | "\(.id)\t\(.name)"' <<<"$ST_ROWS")
eq "stages: EVERY row is stage_name's own answer for its id (no second map)" "" "$ST_BAD"
eq "  …over a non-empty set of rows (witness: the loop had work to do)" "false" \
   "$([[ "$(jq 'length' <<<"$ST_ROWS")" -eq 0 ]] && echo true || echo false)"

export KB_STAGE_ALIAS_OF_BACKLOG=48
ST_DUP="$(cmd_stages)"
eq "stages: a duplicated id yields ONE row"          "1" \
   "$(jq '[.[] | select(.id == 48)] | length' <<<"$ST_DUP")"
eq "  …under the name stage_name resolves it to"     "$(stage_name 48)" \
   "$(jq -r '.[] | select(.id == 48) | .name' <<<"$ST_DUP")"
unset KB_STAGE_ALIAS_OF_BACKLOG

# A row with text for an id would silently miss in a join.
export KB_STAGE_JUNK="not-an-id"
ST_ERR="$(cmd_stages 2>&1 >/dev/null)"
ST_ROWS2="$(cmd_stages 2>/dev/null)"
eq "stages: a non-numeric KB_STAGE_* value is reported on stderr" "true" \
   "$(has "KB_STAGE_JUNK='not-an-id' is not a native stage id" "$ST_ERR")"
eq "  …and does not appear on stdout in any form"    "false" "$(has 'not-an-id' "$ST_ROWS2")"
eq "  …while the usable rows are still emitted"      "4" "$(jq 'length' <<<"$ST_ROWS2")"
unset KB_STAGE_JUNK
# `000` is the placeholder in examples/kanban-board.env.example.
export KB_STAGE_UNCONFIGURED=000
ST_ERR="$(cmd_stages 2>&1 >/dev/null)"
eq "stages: the shipped 000 template placeholder is reported, not listed" "true" \
   "$(has "KB_STAGE_UNCONFIGURED='000' is not a native stage id" "$ST_ERR")"
eq "  …and the message names it as the template placeholder" "true" \
   "$(has 'not-yet-configured placeholder' "$ST_ERR")"
eq "  …so the row count is unchanged"                "4" "$(cmd_stages 2>/dev/null | jq 'length')"
unset KB_STAGE_UNCONFIGURED
export KB_STAGE_UNSET_ON_THIS_BOARD=""
eq "stages: an empty-valued KB_STAGE_* is not a row" "4" "$(cmd_stages | jq 'length')"
unset KB_STAGE_UNSET_ON_THIS_BOARD

# `[]` would read as a board without columns.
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
unset KB_BOARD_ID ST_ROWS ST_ROWS2 ST_DUP ST_BAD ST_ERR _id _nm

# --- process-level: the verb through the real bin, and --board
_mktmp_scratch --home
kb_stub_scrub_env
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
# The rows look like a board read but are local config, and a caller who pipes the JSON sees only
# stderr.
eq "stages: stderr DECLARES the names are local, not a board read" "true" \
   "$(has 'NAMES ARE LOCAL' "$err")"
eq "  …naming KB_STAGE_* as where they come from"    "true" "$(has 'KB_STAGE_' "$err")"
eq "  …and the board whose env was read"             "true" "$(has 'board 42' "$err")"
eq "  …and that nothing was requested"               "true" "$(has 'no request was issued' "$err")"
# Counted, because the checks above would pass with anything printed beside the declaration.
eq "  …and it is the ONLY line on the success path's stderr" "1" "$(grep -c . <<<"$err")"
eq "  …while STDOUT is unchanged — the declaration is not a row key, on ANY row" '[["id","name"]]' \
   "$(jq -c '[.[] | keys] | unique' <<<"$out")"
eq "  …and no part of it leaks onto stdout"          "false" "$(has 'NAMES ARE LOCAL' "$out")"
kbc --board other stages
eq "--board other: rc 0"                             "0" "$rc"
eq "--board other: a different install's ids, read from that board's env" \
   '[{"id":800,"name":"backlog"},{"id":801,"name":"triage"}]' "$(jq -c . <<<"$out")"
eq "--board other: still no request"                 "0" "$(kb_stub_total)"
kbc stages --column backlog
eq "stages with an argument → rc 2 through the bin"  "2" "$rc"
eq "…names the global --board flag as the selector"  "true" "$(has 'select the board with the global --board flag' "$err")"
eq "…and issues no request"                          "0" "$(kb_stub_total)"
kbc stagez
eq "control: an unknown verb is still refused"       "2" "$rc"
eq "control: …in the unknown-command words, which the stages verb never took" "true" \
   "$(has "unknown command 'stagez'" "$err")"

unset -f kb_stub_route

echo "== kb_confirm_card: an UNRUNNABLE predicate is rc 3, never a HARD FAILURE at rc 1 =="
# rc 1 claims that the write is known not to have landed. `jq -e` answers 1 for a filter that came out
# false and 4 or 5 for one that never ran; the second measured nothing, so it must be rc 3.
# Called directly, because the filters of the verbs are literals and no command line can break one. In
# a process of its own, because capturing the output in this one would suspend errexit.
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
conf '.state ==== "present"'
eq "confirm_card: a predicate that CANNOT RUN → rc 3, not rc 1" "3" "$rc"
eq "…names kbcard's own filter as the fault"                 "true" \
   "$(has "it is kbcard's own filter that is at fault" "$err")"
eq "…and claims NOTHING about the write"                     "true" \
   "$(has 'no claim in either direction' "$err")"

_summary "kbcard-stages-selftest"
