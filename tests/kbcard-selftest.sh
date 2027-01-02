#!/usr/bin/env bash
# kbcard-selftest.sh — the kbcard functions that build what it prints and sends, called as
# functions: stage and seat names, the write echo, the `list` projection, the payload, and the fields
# and refusals of `create-card`, `patch` and `move`. No network. What each verb does as a program is
# in the other kbcard-*-selftest.sh files.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

# A board in the operator's shell must not be reached from here.
kb_stub_scrub_env

_REAL_WRITE_ECHO="$(declare -f _kbc_write_echo)"

# _stand_ins — for each section whose request stand-in answers with the request body.
# The write echo prints the response as it is; `eval "$_REAL_WRITE_ECHO"` puts the real one back.
# The twin check, which reads whole boards, passes, and the filing bar and the title rules are off;
# kbcard-twin-selftest.sh and kbcard-text-selftest.sh test those.
_stand_ins() {
    _kbc_write_echo() { printf '%s' "$3"; }   # $3 is the response
    _kbc_twin_check() { :; }
    export KB_MINT_BAR=off KB_TITLE_BAR=off
}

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
unset KB_STAGE_TESTING KB_STAGE_BACKLOG KB_STAGE_SHIPPED_TO_DEV

# ---------------------------------------------------------------------------
echo "== _kbc_annotate_card — show's stage/column population (omit, don't null) =="
export KB_STAGE_BACKLOG=48

# `show` names the stage like `list` does, and the column from the board env.
eq "stage populated from workflow_stage_id"  "48"          "$(annot '{"id":1,"workflow_stage_id":48}' '.stage')"
eq "column resolved from KB_STAGE_* env"     '"backlog"'   "$(annot '{"id":1,"workflow_stage_id":48}' '.column')"

# A null column would read as "no stage".
eq "unknown stage id still populates stage"  "999"   "$(annot '{"id":1,"workflow_stage_id":999}' '.stage')"
eq "unknown stage id ⇒ column key OMITTED"   "false" "$(annot '{"id":1,"workflow_stage_id":999}' 'has("column")')"

# A null sent by the serializer is replaced or dropped.
eq "serializer null stage overwritten with the real id" "48" \
   "$(annot '{"id":1,"workflow_stage_id":48,"stage":null,"column":null}' '.stage')"
eq "serializer null column resolved when the env maps it" '"backlog"' \
   "$(annot '{"id":1,"workflow_stage_id":48,"stage":null,"column":null}' '.column')"
eq "serializer null column DELETED when unresolvable" "false" \
   "$(annot '{"id":1,"workflow_stage_id":999,"stage":null,"column":null}' 'has("column")')"

eq "no workflow_stage_id ⇒ no stage key"  "false" "$(annot '{"id":1}' 'has("stage")')"
eq "no workflow_stage_id ⇒ no column key" "false" "$(annot '{"id":1}' 'has("column")')"

eq "other fields pass through" '"card"' "$(annot '{"id":1,"workflow_stage_id":48,"name":"card"}' '.name')"

# --- assignee: omitted like the column, over the KB_USER_* map. A null on an assigned card would read
# as "nobody is working on this".
export KB_USER_KANBAN_SOLO=7 KB_USER_SOLA_PM=9
eq "known id resolves to its seat name"          "kanban_solo" "$(_kbc_user_name 7)"
eq "a second seat resolves to ITS name"          "sola_pm"     "$(_kbc_user_name 9)"
rc=0; out="$(_kbc_user_name 555)" || rc=$?
eq "an unmapped id → rc 1"                       "1"  "$rc"
eq "an unmapped id → no output (never a guess)"  ""   "$out"
# `000` is the placeholder in the board env template, and maps nothing.
export KB_USER_NOT_SET_YET=000
rc=0; _kbc_user_name 000 >/dev/null || rc=$?
eq "a 000 placeholder maps no id"                "1"  "$rc"
eq "…and is not in the render map"               '{"7":"kanban_solo","9":"sola_pm"}' "$(_kbc_user_map)"
unset KB_USER_NOT_SET_YET
# What is printed must be a name that --assign takes.
eq "the rendered name resolves back to the same id" "7" "$(_kbc_user_id "$(_kbc_user_name 7)")"
eq "…and so does the hyphenated spelling"           "7" "$(_kbc_user_id kanban-solo)"

eq "assignee resolved from KB_USER_* env"    '"kanban_solo"' "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":7}' '.assignee')"
# The raw id stays on the card, so an unmapped assignee costs a name, not the answer.
eq "an UNMAPPED assignee ⇒ assignee key OMITTED"  "false" "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":555}' 'has("assignee")')"
eq "…and the raw id still rides the card"        "555"   "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":555}' '.assigned_user_id')"
eq "an UNASSIGNED card ⇒ no assignee key"        "false" "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":null}' 'has("assignee")')"
eq "a card with no such field ⇒ no assignee key" "false" "$(annot '{"id":1,"workflow_stage_id":48}' 'has("assignee")')"
eq "serializer null assignee resolved when the env maps it" '"sola_pm"' \
   "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":9,"assignee":null}' '.assignee')"
eq "serializer null assignee DELETED when unresolvable"     "false" \
   "$(annot '{"id":1,"workflow_stage_id":48,"assigned_user_id":555,"assignee":null}' 'has("assignee")')"
unset KB_USER_KANBAN_SOLO KB_USER_SOLA_PM

unset KB_STAGE_BACKLOG

echo "== _kbc_write_echo: payload rides only when the serializer sent the key (card #4390) =="
we() { _kbc_write_echo patch "on task 1" "$@"; }
r="$(we '{"data":{"id":1,"name":"x","workflow_stage_id":5}}')"
eq "absent payload key → omitted"  "false" "$(jq 'has("payload")' <<<"$r")"
r="$(we '{"data":{"id":1,"name":"x","workflow_stage_id":5,"payload":{"dl_number":"DL-0001"}}}')"
eq "real payload → included"       '{"dl_number":"DL-0001"}' "$(jq -c '.payload' <<<"$r")"
r="$(we '{"data":{"id":1,"name":"x","workflow_stage_id":5,"payload":null}}')"
eq "server-sent null → passed through (the server SAID null)" "true" "$(jq 'has("payload")' <<<"$r")"
r="$(we '{"data":{"id":1,"name":"x","workflow_stage_id":5,"description":"abcdef"}}' 'description: (.description // "" | .[0:3])')"
eq "extra-fields arg composes (patch echo)" '"abc"' "$(jq -c '.description' <<<"$r")"
# A body that holds no card must give no output, never a projection of nothing.
rc=0; r="$(we '<html>502</html>' 2>/dev/null)" || rc=$?
e="$(we '<html>502</html>' 2>&1 >/dev/null || true)"
eq "a body that is not JSON → rc 3 (UNVERIFIED WRITE)" "3" "$rc"
eq "…and nothing on stdout"                  ""  "$r"
eq "…refuses in kbcard's words, naming the verb" "true" "$(has 'kbcard: patch on task 1' "$e")"
eq "…and names it an UNVERIFIED WRITE"       "true" "$(has 'UNVERIFIED WRITE' "$e")"
eq "…and does NOT claim the body could not be parsed" "false" "$(has 'could not be parsed' "$e")"
unset -f we; unset e

# ---------------------------------------------------------------------------
echo "== cmd_move — decline (→ wont_do) clears correlation stamps in the same PATCH =="
# A stamp left on a declined card could bring the card back in a later release's scan. The nulls are
# explicit, because the board deletes a key only for a null.
_MOVE_BODY="$(mktemp)"; _MOVE_ERR="$(mktemp)"
trap 'rm -f "$_MOVE_BODY" "$_MOVE_ERR"' EXIT
kb_api() { printf '%s' "$3" > "$_MOVE_BODY"; printf '{"data":{"id":99,"name":"x","workflow_stage_id":60}}'; }
export KB_BOARD_ID=12 KB_STAGE_WONT_DO=60 KB_STAGE_IN_REVIEW=50
# mv_body <args...> — run cmd_move and print the request body; its stderr is in $_MOVE_ERR.
mv_body() { : > "$_MOVE_BODY"; cmd_move "$@" >/dev/null 2>"$_MOVE_ERR"; cat "$_MOVE_BODY"; }

# `[has, value]`: an absent key would read as null too.
b="$(mv_body --task 99 --column wont_do)"
eq "wont_do move → stage set to wont_do"            "60" "$(jq -c '.workflow_stage_id' <<<"$b")"
eq "wont_do move → dl_number present + null"        '[true,null]' "$(jq -c '[(.payload|has("dl_number")), .payload.dl_number]' <<<"$b")"
eq "wont_do move → pr_number present + null"        '[true,null]' "$(jq -c '[(.payload|has("pr_number")), .payload.pr_number]' <<<"$b")"
eq "wont_do move → pr_url present + null"           '[true,null]' "$(jq -c '[(.payload|has("pr_url")), .payload.pr_url]' <<<"$b")"
eq "wont_do move → prints what it cleared"          "true" "$(has 'cleared correlation stamps' "$(cat "$_MOVE_ERR")")"

b="$(mv_body --task 99 --column wont_do --keep-refs)"
eq "wont_do --keep-refs → no payload clear"         "false" "$(jq 'has("payload")' <<<"$b")"
eq "wont_do --keep-refs → still sets the stage"     "60"    "$(jq -c '.workflow_stage_id' <<<"$b")"
eq "wont_do --keep-refs → prints the retained note" "true"  "$(has 'retained' "$(cat "$_MOVE_ERR")")"

b="$(mv_body --task 99 --column in_review)"
eq "non-wont_do move → no payload key (unchanged)"  "false" "$(jq 'has("payload")' <<<"$b")"
eq "non-wont_do move → stage set"                   "50"    "$(jq -c '.workflow_stage_id' <<<"$b")"
eq "non-wont_do move → no clear/keep notice"        "false" "$(has 'correlation stamps' "$(cat "$_MOVE_ERR")")"

echo "-- cmd_patch — the SECOND decline call-site clears the same stamps --"
# An explicit ref flag of the same call wins over the null.
pt_body() { : > "$_MOVE_BODY"; cmd_patch "$@" >/dev/null 2>"$_MOVE_ERR"; cat "$_MOVE_BODY"; }
b="$(pt_body --task 99 --column wont_do)"
eq "wont_do patch → stage set to wont_do"           "60" "$(jq -c '.workflow_stage_id' <<<"$b")"
eq "wont_do patch → dl_number present + null"       '[true,null]' "$(jq -c '[(.payload|has("dl_number")), .payload.dl_number]' <<<"$b")"
eq "wont_do patch → pr_url present + null"          '[true,null]' "$(jq -c '[(.payload|has("pr_url")), .payload.pr_url]' <<<"$b")"
eq "wont_do patch → prints what it cleared"         "true" "$(has 'cleared correlation stamps' "$(cat "$_MOVE_ERR")")"

# The notice says that a write was made, so a call that is refused must not print it.
: > "$_MOVE_BODY"; rc=0; cmd_patch --task 99 --column wont_do --pr 179 >/dev/null 2>"$_MOVE_ERR" || rc=$?
eq "wont_do patch refused → rc 2"                   "2" "$rc"
eq "wont_do patch refused → nothing sent"           "" "$(cat "$_MOVE_BODY")"
eq "wont_do patch refused → no cleared notice"      "false" "$(has 'cleared correlation stamps' "$(cat "$_MOVE_ERR")")"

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
# The request stand-in answers with the request body, so the checks read what would be sent.
kb_api() { printf '%s' "$3"; }
_stand_ins
export KB_BOARD_ID=12 KB_STAGE_BACKLOG=48

# has_tag <body-json> <tag> — whether the card's tags hold it.
has_tag() { jq -e --arg t "$2" '((.tags // []) | index($t)) != null' <<<"$1" >/dev/null && echo true || echo false; }

export KB_TYPE_TASK=21; unset KB_TYPING_MODE 2>/dev/null || true
b="$(cmd_create_card --type task --name x --triaged 2>/dev/null)"
eq "native + --triaged → triaged tag present" "true"  "$(has_tag "$b" triaged)"
eq "native + --triaged → native card_type_id" "21"    "$(jq -c '.card_type_id' <<<"$b")"
eq "native + --triaged → no type: tag"        "false" "$(has_tag "$b" 'type:task')"

b="$(cmd_create_card --type task --name x 2>/dev/null)"
eq "native, no flag → triaged tag ABSENT"     "false" "$(has_tag "$b" triaged)"

# A board without native types gets a type:<alias> tag instead.
unset KB_TYPE_TASK; export KB_TYPING_MODE=tags
b="$(cmd_create_card --type task --name x --triaged 2>/dev/null)"
eq "tag-mode + --triaged → triaged tag present"   "true" "$(has_tag "$b" triaged)"
eq "tag-mode + --triaged → type:task tag present" "true" "$(has_tag "$b" 'type:task')"

b="$(cmd_create_card --type task --name x --tags backlog:pm --triaged 2>/dev/null)"
eq "--tags + --triaged → caller tag kept"    "true" "$(has_tag "$b" 'backlog:pm')"
eq "--tags + --triaged → triaged appended"   "true" "$(has_tag "$b" triaged)"
unset KB_TYPING_MODE KB_TYPE_TASK KB_BOARD_ID KB_STAGE_BACKLOG

# ---------------------------------------------------------------------------
echo "== swimlane resolution + list projection (card-4637) =="
# Keyed by id, unlike KB_STAGE_*: a lane name may hold characters that a variable name cannot.
# shellcheck disable=SC2086
unset ${!KB_SWIMLANE_@} 2>/dev/null || true
export KB_SWIMLANE_1=device
export KB_SWIMLANE_2=backend

eq "swimlane map resolves both lanes"   '{"1":"device","2":"backend"}' "$(_kbc_swimlane_map)"
export KB_SWIMLANE_3=""
eq "empty-valued swimlane var skipped"  '{"1":"device","2":"backend"}' "$(_kbc_swimlane_map)"
unset KB_SWIMLANE_3

# `0` counts, because lane ids are positive. A lane that is called `none` must be addressed by its id.
lanelessq() { if _kbc_swimlane_is_laneless_ref "$1"; then echo yes; else echo no; fi; }
eq "'none' is a laneless ref"        "yes" "$(lanelessq none)"
eq "'0' is a laneless ref"           "yes" "$(lanelessq 0)"
eq "a lane name is NOT laneless"     "no"  "$(lanelessq device)"
eq "a real lane id is NOT laneless"  "no"  "$(lanelessq 2)"

eq "name resolves to its id"     "2"    "$(swimlane_id backend)"
eq "numeric id passes through"   "9"    "$(swimlane_id 9)"
rc=0; err="$(swimlane_id nope 2>&1)" || rc=$?
eq "unmapped name → rc 2"        "2"    "$rc"
eq "unmapped name names itself"  "true" "$(has 'nope' "$err")"

# Without the list, the message could be read as "the board has no such swimlane".
eq "unresolved name enumerates the defined swimlanes" "true" \
   "$(has 'defined swimlanes: 1=device, 2=backend' "$err")"

# An empty list would look like the case above.
# shellcheck disable=SC2086
unset ${!KB_SWIMLANE_@}
err="$(swimlane_id whatever 2>&1)" || true
eq "no-swimlane board → distinct honest empty-case line" "true"  "$(has 'defines no swimlanes' "$err")"
eq "no-swimlane board → NOT an empty enumerated list"    "false" "$(has 'defined swimlanes:' "$err")"
export KB_SWIMLANE_1=device
export KB_SWIMLANE_2=backend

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

# The filter value for "no lane" is "null", because an empty one means "no filter" and would list the
# whole board. The length shows that; the card alone would be listed either way.
eq "--swimlane none → only the laneless card" "[3]" "$(proj '' '' '' null | jq -c 'map(.id)')"
eq "--swimlane none is NOT the whole board"   "1"   "$(proj '' '' '' null | jq 'length')"
eq "--swimlane none + stage 49 → card 3"      "[3]" "$(proj 49 '' '' null | jq -c 'map(.id)')"
eq "a laned card never matches laneless" "[]" \
   "$(printf '%s' '[{"id":9,"swimlane_id":2,"payload":{}}]' | _kbc_list_project '' '' '' null | jq -c 'map(.id)')"
eq "explicit swimlane_id:null is laneless" "[8]" \
   "$(printf '%s' '[{"id":8,"swimlane_id":null,"payload":{}}]' | _kbc_list_project '' '' '' null | jq -c 'map(.id)')"

# The filter compares the id as text, so an id sent as a string still matches.
eq "string-typed swimlane_id still filters" "[7]" \
   "$(printf '%s' '[{"id":7,"swimlane_id":"2","payload":{}}]' | _kbc_list_project '' '' '' 2 | jq -c 'map(.id)')"

# In a process of its own: capturing the output here would suspend errexit, which is what stops a
# mistyped lane from listing every card.
_lane_child='set -euo pipefail; source "'"$BIN"'";
  fetch_board_cards() { printf "%s" "[{\"id\":1,\"swimlane_id\":1,\"payload\":{}},{\"id\":2,\"payload\":{}}]"; }
  export KB_API=x KB_TOKEN=y KB_BOARD_ID=12 KB_SWIMLANE_1=device;
  cmd_list --swimlane "$1"'
out="$(bash -c "$_lane_child" _ device 2>/dev/null)" || true
eq "valid --swimlane lists that lane"           "[1]" "$(jq -c 'map(.id)' <<<"$out")"
rc=0; out="$(bash -c "$_lane_child" _ bogus 2>/dev/null)" || rc=$?
eq "typo'd --swimlane → rc 2 (loud, no drop)"   "2"   "$rc"
eq "typo'd --swimlane prints NO cards"          ""    "$out"

# One card with a lane and one without, so [1,2] would be the whole board.
rc=0; out="$(bash -c "$_lane_child" _ none 2>/dev/null)" || rc=$?
eq "--swimlane none → rc 0 (not an unknown lane)" "0"   "$rc"
eq "--swimlane none lists ONLY the laneless card" "[2]" "$(jq -c 'map(.id)' <<<"$out")"
rc=0; out="$(bash -c "$_lane_child" _ 0 2>/dev/null)" || rc=$?
eq "--swimlane 0 → rc 0"                          "0"   "$rc"
eq "--swimlane 0 is the same laneless filter"     "[2]" "$(jq -c 'map(.id)' <<<"$out")"
unset KB_SWIMLANE_1 KB_SWIMLANE_2

# ---------------------------------------------------------------------------
echo "== _kbc_list_project — the PROJECTED FIELD SET is the filterable surface =="
# A reader can only filter on a key that is printed; searching for one that is missing looks like an
# empty board.
PCARDS='[{"id":1,"name":"a","workflow_stage_id":48,"card_type_id":7,"external_id":990,
          "tags":["id:dep:acme#200","triaged"],"payload":{"dl_number":"DL-0007","pr_number":12}},
         {"id":2,"name":"b","workflow_stage_id":48,"payload":{}}]'
pproj() { printf '%s' "$PCARDS" | _kbc_list_project '' '' '' ''; }
PROJ="$(pproj)"

# Which keys, and in which order, is held against both documents by kbcard-contract-selftest.sh. Here:
# every row has the same ones, whatever its card carried.
eq "every row emits the SAME key set (omit-don't-null: the shape does not vary with the source)" "1" \
   "$(jq '[.[] | keys] | unique | length' <<<"$PROJ")"
eq "  …over more than one row (witness: the comparison had more than one row to compare)" "true" \
   "$([[ "$(jq 'length' <<<"$PROJ")" -gt 1 ]] && echo true || echo false)"

# Each row against its own source card, the card without the two keys included.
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
# The comparison above holds for any cards, so the sparse one must really be there.
eq "  …over a fixture that still contains a card carrying NEITHER (witness: the defaults are exercised)" "true" \
   "$(jq 'any(.[]; (has("tags") | not) and (has("external_id") | not))' <<<"$PCARDS")"

eq "a downstream prefix grep for the provenance tag finds the card" "1" \
   "$(pproj | grep -c 'id:dep:')"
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
eq "no KB_USER_* declared ⇒ id still projected, name null" '[7,null]' \
   "$(printf '%s' '[{"id":7,"payload":{},"assigned_user_id":7}]' \
      | _kbc_list_project '' '' '' '' | jq -c '[.[0].assigned_user_id, .[0].assignee]')"

# Left out on purpose: unbounded text on every row. `show` prints it.
eq "description is NOT projected, even when the card carries one" "false" \
   "$(printf '%s' '[{"id":3,"description":"x","payload":{}}]' \
      | _kbc_list_project '' '' '' '' | jq -c '.[0] | has("description")')"

# The order within a column is the priority, (position, id), lowest first. The cards arrive in none of
# the orders, with a tie at 2048 that only the id breaks, and with one fractional position.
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
eq "  …position outranks id (id 3 at 10000 sorts after id 30 at 2048)" "true" \
   "$(ord 49 | jq '(map(.id) | index(3)) > (map(.id) | index(30))')"
# Position is one ranking per stage across all lanes. With a sort by lane first, this would be
# [6,1,2,3,4,5].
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
# An empty result looks the same as an empty board, so a filtered read prints how many cards it looked
# at. On stderr: stdout stays the array.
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
# jq prints its value before it fails on text after it, so the check above would miss a line that
# leaked onto stdout.
printf '%s' "$_diag_board" | _kbc_list_project 48 '' '' '' >"$TMP/diagf.want"
eq "filtered stdout is byte-identical to the projection output (no leak onto stdout)" "true" \
   "$(cmp -s "$TMP/diag.out" "$TMP/diagf.want" && echo true || echo false)"
eq "filtered run names matched-of-total"      "true" \
   "$(has 'kbcard: list --column backlog: 1 of 3 board cards matched' "$(cat "$TMP/diag.err")")"

diag --column wont_do
eq "an empty filtered result is still []"     "[]" "$(jq -c '.' <"$TMP/diag.out")"
eq "…and still reports the population it came out of" "true" \
   "$(has 'kbcard: list --column wont_do: 0 of 3 board cards matched' "$(cat "$TMP/diag.err")")"

diag --column held --type bug
eq "both active filters are named in the line" "true" \
   "$(has 'kbcard: list --column held --type bug: 0 of 3 board cards matched' "$(cat "$TMP/diag.err")")"

# The array's own length is the number here.
diag
eq "an unfiltered read prints NOTHING on stderr" "" "$(cat "$TMP/diag.err")"
eq "…and still lists the whole board"            "3" "$(jq 'length' <"$TMP/diag.out")"
# A doubled or missing last newline is lost in every `$(…)` above.
printf '%s' "$_diag_board" | _kbc_list_project '' '' '' '' >"$TMP/diag.want"
eq "stdout is byte-identical to the projection output" "true" \
   "$(cmp -s "$TMP/diag.out" "$TMP/diag.want" && echo true || echo false)"
unset DIAG_BOARD
rm -rf "$TMP"   # a later section replaces the EXIT trap that would remove it

# ---------------------------------------------------------------------------
echo "== _kbc_build_payload — shared create/patch payload assembly (card-4511, dedup D2) =="
unset KB_CF_VERSION_TARGET 2>/dev/null || true
export KB_CF_VERSION_TARGET=99   # board HAS the version_target custom field

eq "full flag set → exact merged payload" \
   '{"dl_number":"DL-0093","pr_number":178,"pr_url":"https://github.com/o/r/pull/0","version_target":"v0.9.2"}' \
   "$(_kbc_build_payload DL-93 178 https://github.com/o/r/pull/0 v0.9.2 | jq -Sc .)"

eq "origin arg included, sent as a string" \
   '{"dl_number":"DL-0001","origin":"preemptive"}' \
   "$(_kbc_build_payload 1 '' '' '' '' '' preemptive | jq -Sc .)"

eq "issue_number coerced to a JSON number + issue_url string" \
   '{"issue_number":300,"issue_url":"https://github.com/o/r/issues/300"}' \
   "$(_kbc_build_payload '' '' '' '' 300 https://github.com/o/r/issues/300 | jq -Sc .)"
eq "issue + pr co-stamp — both number-typed keys present, independent" \
   '{"issue_number":300,"pr_number":305}' \
   "$(_kbc_build_payload '' 305 '' '' 300 '' | jq -Sc .)"
eq "no --issue → issue_number key ABSENT (not null)" "false" \
   "$(_kbc_build_payload '' '' '' '' '' '' | jq 'has("issue_number")')"

eq "no flags → {}" "{}" "$(_kbc_build_payload '' '' '' '')"

# Without the field the board would answer 422.
unset KB_CF_VERSION_TARGET
rc=0; out="$(_kbc_build_payload '' '' '' v1.2.3 2>/dev/null)" || rc=$?
eq "version w/o CF → rc 0"            "0"    "$rc"
eq "version w/o CF → empty payload"   "{}"   "$out"
err="$(_kbc_build_payload '' '' '' v1.2.3 2>&1 >/dev/null)"
eq "version w/o CF → warns on stderr" "true" "$(has 'version_target field' "$err")"
export KB_CF_VERSION_TARGET=000
eq "version_target=000 sentinel → dropped" "{}" "$(_kbc_build_payload '' '' '' v1.2.3 2>/dev/null)"
unset KB_CF_VERSION_TARGET

rc=0; out="$(_kbc_build_payload not-a-dl '' '' '' 2>/dev/null)" || rc=$?
eq "malformed --dl → rc 2"       "2" "$rc"
eq "malformed --dl → no payload" ""  "$out"

kb_api() { printf '%s' "$3"; }
_stand_ins
export KB_BOARD_ID=12 KB_STAGE_BACKLOG=48 KB_TYPE_TASK=21 KB_CF_VERSION_TARGET=99
unset KB_TYPING_MODE 2>/dev/null || true
cpay="$(cmd_create_card --type task --name x --dl DL-7 --pr 42 --pr-url https://github.com/o/r/pull/42 --version v1.0.0 2>/dev/null | jq -Sc '.payload')"
ppay="$(cmd_patch --task 99 --dl DL-7 --pr 42 --pr-url https://github.com/o/r/pull/42 --version v1.0.0 2>/dev/null | jq -Sc '.payload')"
eq "create + patch send identical payload" "$cpay" "$ppay"
eq "and it is the expected object" \
   '{"dl_number":"DL-0007","pr_number":42,"pr_url":"https://github.com/o/r/pull/42","version_target":"v1.0.0"}' "$cpay"

ci="$(cmd_create_card --type task --name x --issue 300 --issue-url https://github.com/o/r/issues/300 2>/dev/null | jq -Sc '.payload')"
eq "create-card --issue → number-typed issue_number + issue_url" \
   '{"issue_number":300,"issue_url":"https://github.com/o/r/issues/300"}' "$ci"
pi="$(cmd_patch --task 99 --issue 300 --issue-url https://github.com/o/r/issues/300 2>/dev/null | jq -Sc '.payload')"
eq "patch --issue sends the identical issue payload" "$ci" "$pi"
co="$(cmd_create_card --type task --name x --issue 300 --pr 305 --pr-url https://github.com/o/r/pull/305 2>/dev/null | jq -Sc '.payload')"
eq "create-card --issue + --pr co-stamp both keys, independent" \
   '{"issue_number":300,"pr_number":305,"pr_url":"https://github.com/o/r/pull/305"}' "$co"

export KB_SWIMLANE_1=device KB_SWIMLANE_2=backend
sp() { cmd_patch --task 99 "$@" 2>/dev/null | jq -c '.'; }
eq "patch --swimlane by name → resolved id"        "2"    "$(sp --swimlane backend | jq -c '.swimlane_id')"
eq "patch --swimlane by numeric id → passthrough"  "5"    "$(sp --swimlane 5 | jq -c '.swimlane_id')"
# `[has, value]`: an absent key would read as null too.
eq "patch --swimlane none → key present + null (unassign)" '[true,null]' \
   "$(sp --swimlane none | jq -c '[has("swimlane_id"), .swimlane_id]')"
eq "patch --swimlane 0 → key present + null (unassign)"    '[true,null]' \
   "$(sp --swimlane 0 | jq -c '[has("swimlane_id"), .swimlane_id]')"
eq "patch --swimlane sets a top-level column, not payload" "false" \
   "$(sp --swimlane backend | jq '(.payload // {}) | has("swimlane_id")')"
eq "patch without --swimlane → swimlane_id key ABSENT" "false" "$(sp --dl DL-1 | jq 'has("swimlane_id")')"
# Not through `sp`, whose pipe would hide the exit code.
rc=0; cmd_patch --task 99 --swimlane bogus >/dev/null 2>&1 || rc=$?
eq "patch --swimlane typo → rc 2 (loud, no write)" "2" "$rc"

# The echo shows the lane only when the flag was given. Here with the real echo.
kb_api() { printf '%s' '{"data":{"id":99,"name":"x","workflow_stage_id":5,"swimlane_id":2}}'; }
eval "$_REAL_WRITE_ECHO"
eq "patch --swimlane echo surfaces swimlane_id"      "true"  "$(cmd_patch --task 99 --swimlane backend 2>/dev/null | jq 'has("swimlane_id")')"
eq "patch WITHOUT --swimlane echo omits swimlane_id" "false" "$(cmd_patch --task 99 --dl DL-1 2>/dev/null | jq 'has("swimlane_id")')"
unset -f sp

# ---------------------------------------------------------------------------
echo "== cmd_create_card --swimlane — birth a card ON a lane (card#5671, roundtable #205) =="
# _CC_POSTED records whether a request was made at all; the body alone cannot show that none was.
_CC_POSTED="$(mktemp)"; trap 'rm -f "$_CC_POSTED"' EXIT
kb_api() { printf 'yes' > "$_CC_POSTED"; printf '%s' "$3"; }
_stand_ins
export KB_BOARD_ID=12 KB_STAGE_BACKLOG=48 KB_TYPE_TASK=21 KB_SWIMLANE_1=device KB_SWIMLANE_2=backend
cc() { : > "$_CC_POSTED"; cmd_create_card --type task --name x "$@" 2>/dev/null | jq -c '.'; }

eq "create --swimlane by name → resolved id"       "2" "$(cc --swimlane backend | jq -c '.swimlane_id')"
eq "create --swimlane by numeric id → passthrough" "5" "$(cc --swimlane 5       | jq -c '.swimlane_id')"
eq "create --swimlane none → key present + null" '[true,null]' \
   "$(cc --swimlane none | jq -c '[has("swimlane_id"), .swimlane_id]')"
eq "create --swimlane 0 → key present + null"    '[true,null]' \
   "$(cc --swimlane 0    | jq -c '[has("swimlane_id"), .swimlane_id]')"
eq "create --swimlane sets a top-level column, not payload" "false" \
   "$(cc --swimlane backend | jq '(.payload // {}) | has("swimlane_id")')"
eq "create without --swimlane → key ABSENT" "false" "$(cc | jq 'has("swimlane_id")')"

# A card without its lane would be worse than the refusal, so no request may be sent.
: > "$_CC_POSTED"
rc=0; cmd_create_card --type task --name x --swimlane bogus >/dev/null 2>&1 || rc=$?
eq "create --swimlane typo → rc 2"              "2"  "$rc"
eq "create --swimlane typo → NO card POSTed"    ""   "$(cat "$_CC_POSTED")"
: > "$_CC_POSTED"; cmd_create_card --type task --name x --swimlane backend >/dev/null 2>&1
eq "control: a valid create DOES reach the POST" "yes" "$(cat "$_CC_POSTED")"
rc=0; cmd_create_card --type task --name x --swimlane "" >/dev/null 2>&1 || rc=$?
eq "create --swimlane \"\" → rc 2" "2" "$rc"

# Both commands must read a lane the same way, `0` included.
for ref in backend 5 none 0; do
    eq "create/patch agree on --swimlane $ref" \
       "$(cmd_patch --task 99 --swimlane "$ref" 2>/dev/null | jq -c '.swimlane_id')" \
       "$(cc --swimlane "$ref" | jq -c '.swimlane_id')"
done

kb_api() { printf '%s' '{"data":{"id":77,"name":"x","workflow_stage_id":48,"swimlane_id":2}}'; }
eval "$_REAL_WRITE_ECHO"
eq "create --swimlane echo surfaces swimlane_id"      "true" \
   "$(cmd_create_card --type task --name x --swimlane backend 2>/dev/null | jq 'has("swimlane_id")')"
eq "create WITHOUT --swimlane echo omits swimlane_id" "false" \
   "$(cmd_create_card --type task --name x 2>/dev/null | jq 'has("swimlane_id")')"

rm -f "$_CC_POSTED"; unset _CC_POSTED; trap - EXIT
unset KB_BOARD_ID KB_STAGE_BACKLOG KB_TYPE_TASK
unset KB_SWIMLANE_1 KB_SWIMLANE_2
unset -f cc

# ---------------------------------------------------------------------------
echo "== patch's corrective setters — the five write-once-at-birth fields (card#5776) =="
# `patch` reads the card's tags first, because the API replaces the whole list. The GET answers with
# $_CUR_TAGS, any other method with its request body, and the log shows which requests were made.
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
_stand_ins
export KB_BOARD_ID=12 KB_STAGE_BACKLOG=48 KB_STAGE_IN_REVIEW=50
# pb <args…> — run cmd_patch on a fresh log and print the PATCH body.
pb() { : > "$_REQ_LOG"; cmd_patch --task 99 "$@" 2>/dev/null; }
# reqs — the methods of the last call, in order.
reqs() { tr '\n' ' ' < "$_REQ_LOG" | sed 's/ $//'; }

echo "-- --name: the member with the shipped consequence (card#5385) --"
eq "--name writes the new title"      '"retitled"' "$(pb --name retitled | jq -c '.name')"
eq "--name needs no tag read"         "PATCH"      "$(reqs)"
eq "no --name → name key ABSENT"      "false"      "$(pb --dl DL-7 | jq 'has("name")')"

echo "-- --external-id: numeric, fail-loud, and no half-write --"
eq "--external-id writes a JSON number" "4242"     "$(pb --external-id 4242 | jq -c '.external_id')"
eq "no --external-id → key ABSENT"      "false"    "$(pb --dl DL-7 | jq 'has("external_id")')"
: > "$_REQ_LOG"
rc=0; err="$(cmd_patch --task 99 --external-id abc 2>&1 >/dev/null)" || rc=$?
eq "--external-id non-numeric → rc 2"          "2"    "$rc"
eq "--external-id non-numeric names the flag"  "true" "$(has '--external-id must be numeric' "$err")"
eq "--external-id non-numeric → NO request"    ""     "$(reqs)"
eq "control: a valid --external-id reaches the PATCH" "PATCH" "$(pb --external-id 4242 >/dev/null; reqs)"

echo "-- --type: re-type the card, and never leave it reading as two types --"
export KB_TYPE_TASK=21; unset KB_TYPING_MODE 2>/dev/null || true
_CUR_TAGS='["type:bug","keep"]'
b="$(pb --type task)"
eq "native board → card_type_id written"        "21"          "$(jq -c '.card_type_id' <<<"$b")"
eq "native board → stale type: tag dropped"     '["keep"]'    "$(jq -c '.tags' <<<"$b")"
eq "--type reads the current tags first"        "GET PATCH"   "$(reqs)"
# `list --type bug` also matches the tag `type:bug`, so a card that kept it would still be listed.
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
# --tags may not send these prefixes, so a stamp that it dropped could not be put back, and the
# bridge would then create a duplicate card.
#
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
# From the rule file, so that a new prefix is tested too.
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
# Matched without the leading blank, as the guard does; the stored text is what is written.
_CUR_TAGS='["old"," idem:x:k"]'
eq "a stored stamp with a leading blank is carried, stored value unchanged" \
   '["a"," idem:x:k"]' "$(pbe --tags a | jq -c '.tags')"
# The line prints stored text to the terminal, where an ESC could erase the lines above it. It is
# written as a JSON escape here, never as a raw byte.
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
# The board applies these to the stored list under a lock; a read here would bring the race back. It
# answers 422 to `tags` beside one of them.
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
b="$(pb --add-tags x --triaged)"
eq "--add-tags + --triaged → triaged rides add_tags" '["x","triaged"]'        "$(jq -c '.add_tags' <<<"$b")"
eq "…with no read and no tags key"                 "PATCH false"              "$(reqs) $(jq 'has("tags")' <<<"$b")"
eq "--remove-tags + --triaged → triaged is an add" '{"add_tags":["triaged"],"remove_tags":["c"]}' \
   "$(pb --remove-tags c --triaged | jq -c '{add_tags,remove_tags}')"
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
_CUR_TAGS='["zeta","alpha"]'
eq "--triaged appends without re-sorting" '["zeta","alpha","triaged"]' "$(pb --triaged | jq -c '.tags')"
_CUR_TAGS='["alpha","triaged"]'
eq "--triaged is idempotent (no dupe)"    '["alpha","triaged"]'        "$(pb --triaged | jq -c '.tags')"
_CUR_TAGS='[]'

echo "-- --origin: provenance is correctable, through the same payload assembler --"
eq "--origin stamps payload.origin"  '"consumer-driven"' "$(pb --origin consumer-driven | jq -c '.payload.origin')"
eq "no --origin → payload key ABSENT" "false"            "$(pb --name x | jq 'has("payload")')"

echo "-- everything resolvable offline is resolved BEFORE any request --"
: > "$_REQ_LOG"
rc=0; cmd_patch --task 99 --column bogus --triaged >/dev/null 2>&1 || rc=$?
eq "--column typo → rc 2"          "2" "$rc"
eq "--column typo → NO request"    ""  "$(reqs)"
eq "control: a valid --column reaches the PATCH" "50" "$(pb --column in_review | jq -c '.workflow_stage_id')"

echo "-- ONE owner assembles the task fields for BOTH writers (canon #5) --"
# Comparing values field by field would not show a field that only one of the two commands has, so
# the shared function is replaced by a mark.
eval "_kbc_task_fields_orig() $(declare -f _kbc_task_fields | tail -n +2)"
_kbc_task_fields() { printf '{"_shared_owner":true}'; }
eq "create-card assembles via _kbc_task_fields" "true" \
   "$(cmd_create_card --type task --name x 2>/dev/null | jq '._shared_owner')"
eq "patch assembles via _kbc_task_fields"       "true" \
   "$(cmd_patch --task 99 --name y 2>/dev/null | jq '._shared_owner')"
eval "_kbc_task_fields() $(declare -f _kbc_task_fields_orig | tail -n +2)"
unset -f _kbc_task_fields_orig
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
# Refused where it is typed, because a stored value with several digit runs is read in different ways:
# the board finds no reference in "1.5", and a reader that drops the non-digits finds 15.
unset KB_CF_VERSION_TARGET 2>/dev/null || true

echo "-- the rule, on the shared assembler --"
# Argument 2 is --pr and 5 is --issue.
for bad in 1.5 2026-08-23 "PR 12 of 34" TBD 1.0e20; do
    rc=0; out="$(_kbc_build_payload '' "$bad" '' '' '' '' 2>/dev/null)" || rc=$?
    eq "--pr '$bad' -> rc 2"       "2" "$rc"
    eq "--pr '$bad' -> no payload" ""  "$out"
    rc=0; out="$(_kbc_build_payload '' '' '' '' "$bad" '' 2>/dev/null)" || rc=$?
    eq "--issue '$bad' -> rc 2"       "2" "$rc"
    eq "--issue '$bad' -> no payload" ""  "$out"
done
err="$(_kbc_build_payload '' 1.5 '' '' '' '' 2>&1 >/dev/null || true)"
eq "the refusal names the flag"  "true" "$(has "kbcard: --pr '1.5'" "$err")"
err="$(_kbc_build_payload '' '' '' '' 2026-08-23 '' 2>&1 >/dev/null || true)"
eq "…and names --issue when it is --issue" "true" "$(has "kbcard: --issue '2026-08-23'" "$err")"

# Controls: a rule that refuses everything would pass the checks above.
eq "control: a bare integer still stamps"     '{"pr_number":178}'   "$(_kbc_build_payload '' 178 '' '' '' '' | jq -Sc .)"
eq "control: a DECORATED integer still stamps" '{"pr_number":"#178"}' "$(_kbc_build_payload '' '#178' '' '' '' '' | jq -Sc .)"
eq "control: PR-085 is one decorated integer"  '{"issue_number":"PR-085"}' "$(_kbc_build_payload '' '' '' '' 'PR-085' '' | jq -Sc .)"
eq "control: a decorated value with an INTERIOR hyphen is not a sign" '{"pr_number":"PR-085"}' \
   "$(_kbc_build_payload '' 'PR-085' '' '' '' '' | jq -Sc .)"
# A minus sign is refused, although `-` is a non-digit like any decoration: the board would drop it and
# file the card under pull request 5. Zero is refused too; GitHub numbers from 1. The placeholder
# ".../pull/0" is a URL, and --pr-url takes it.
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
# `#0` and `PR-000` are sent as text, so a numeric comparison alone would miss them.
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
eq "scope: --pr-url is untouched, placeholder and all" \
   '{"pr_url":"https://github.com/o/r/pull/0"}' \
   "$(_kbc_build_payload '' '' 'https://github.com/o/r/pull/0' '' '' '' | jq -Sc .)"
eq "scope: --issue-url is untouched too" \
   '{"issue_url":"https://github.com/o/r/issues/0"}' \
   "$(_kbc_build_payload '' '' '' '' '' 'https://github.com/o/r/issues/0' | jq -Sc .)"
# The other two flags that take a number.
rc=0; _kbc_require_ext_id -5 >/dev/null 2>&1 || rc=$?
eq "sibling: --external-id -5 was ALREADY refused" "2" "$rc"
rc=0; kb_dl_canon -5 >/dev/null 2>&1 || rc=$?
eq "sibling: --dl -5 was ALREADY refused"          "2" "$rc"
rc=0; kb_dl_canon 0 >/dev/null 2>&1 || rc=$?
eq "sibling: --dl 0 was ALREADY refused"           "2" "$rc"

echo "-- both verbs refuse it, and the refusal costs NO request --"
_REF_LOG="$(mktemp)"
trap 'rm -f "$_REF_LOG"' EXIT
# Writing a number reads the card first, for the URL that belongs to it. This card's URL names 178.
kb_api() {
    printf '%s\n' "$1" >> "$_REF_LOG"
    case "$1" in
        GET) printf '{"data":{"id":99,"payload":{"pr_url":"https://github.com/acme/widget/pull/178"}}}' ;;
        *) printf '%s' "$3" ;;
    esac
}
_stand_ins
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
: > "$_REF_LOG"; cmd_patch --task 99 --pr 178 >/dev/null 2>&1
eq "control: a valid --pr reaches the PATCH (after the pair read)" "GET PATCH" "$(rreqs)"
: > "$_REF_LOG"; cmd_create_card --type task --name x --issue 300 >/dev/null 2>&1
eq "control: a valid --issue reaches the POST"    "POST"  "$(rreqs)"

# --assign reads the card before the PATCH; the refusal must come before that read.
: > "$_REF_LOG"
rc=0; cmd_patch --task 99 --assign 7 --pr 1.5 >/dev/null 2>&1 || rc=$?
eq "patch --task 99 --assign 7 --pr 1.5 -> rc 2"            "2" "$rc"
eq "…and NOT EVEN the --assign read was issued"             ""  "$(rreqs)"
: > "$_REF_LOG"; cmd_patch --task 99 --assign 7 --pr 178 >/dev/null 2>&1
eq "control: the same call DOES read twice, then PATCH, on a valid --pr" "GET GET PATCH" "$(rreqs)"
: > "$_REF_LOG"
rc=0; cmd_patch --task 99 --assign 7 --pr -5 >/dev/null 2>&1 || rc=$?
eq "patch --task 99 --assign 7 --pr -5 -> rc 2"             "2" "$rc"
eq "…and the sign refusal issued no read either"            ""  "$(rreqs)"
: > "$_REF_LOG"
rc=0; cmd_create_card --type task --name x --issue 0 >/dev/null 2>&1 || rc=$?
eq "create-card --issue 0 -> rc 2"                          "2" "$rc"
eq "create-card --issue 0 -> NO card POSTed"                ""  "$(rreqs)"
: > "$_REF_LOG"
rc=0; cmd_patch --task 99 --assign 7 --dl not-a-dl >/dev/null 2>&1 || rc=$?
eq "patch --task 99 --assign 7 --dl not-a-dl -> rc 2" "2" "$rc"
eq "…and issues no request either"                   ""  "$(rreqs)"

unset -f kb_api rreqs
unset KB_BOARD_ID KB_STAGE_BACKLOG KB_TYPE_TASK
rm -f "$_REF_LOG"; unset _REF_LOG; trap - EXIT

# ---------------------------------------------------------------------------
echo "== value-taking flags reject an EMPTY value (card#5146) =="
# A flag with an empty value, as in --dl "$DL" without DL, must not count as absent: the card would
# be left without its stamp at rc 0.
kb_api() { printf '%s' "$3"; }   # $3 is the request body
_stand_ins

rc=0; err="$(cmd_patch --task 99 --dl "" 2>&1 >/dev/null)" || rc=$?
eq "patch --dl \"\" → rc 2"                        "2"    "$rc"
eq "patch --dl \"\" names the flag"                "true" "$(has '--dl requires a non-empty value' "$err")"
eq "patch --dl DL-7 still stamps (control)"        "DL-0007" \
   "$(cmd_patch --task 99 --dl DL-7 2>/dev/null | jq -r '.payload.dl_number')"

# expect_value_flags compares the flags that the program guards with the two lists, so a new flag must
# join one of them. The second list is not driven here: one function guards every flag.
DRIVEN_HERE=(--dl --pr --pr-url --issue --issue-url --version --column --swimlane --description
             --name --tags --add-tags --remove-tags --type --external-id --origin --task --assign
             --block-reason --clear --partial --component --risk)
GUARDED_NOT_DRIVEN=(--board            # the global pre-verb flag; driven empty as a PROCESS in
                                       # kb-positional-guard-selftest.sh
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
_mktmp_scratch; _kbc_whole "$BIN" > "$TMP/kbcard"
expect_value_flags "$TMP/kbcard" "${DRIVEN_HERE[@]}" "${GUARDED_NOT_DRIVEN[@]}"
for f in "${DRIVEN_HERE[@]}"; do
    [[ "$f" != --task ]] || continue   # driven on its own, below
    rc=0; err="$(cmd_patch --task 99 "$f" "" 2>&1 >/dev/null)" || rc=$?
    eq "patch $f \"\" → rc 2"                      "2"    "$rc"
    eq "patch $f \"\" names the flag"              "true" "$(has "$f requires a non-empty value" "$err")"
done

rc=0; err="$(cmd_patch --task 99 --dl 2>&1 >/dev/null)" || rc=$?
eq "patch trailing --dl → rc 2"                    "2"    "$rc"
eq "patch trailing --dl does not leak set -u"      "false" "$(has 'unbound variable' "$err")"

rc=0; cmd_patch --task "" --dl DL-7 >/dev/null 2>&1 || rc=$?
eq "patch --task \"\" → rc 2"                      "2"    "$rc"

unset KB_BOARD_ID KB_STAGE_BACKLOG KB_TYPE_TASK KB_CF_VERSION_TARGET

_summary "kbcard-selftest"
