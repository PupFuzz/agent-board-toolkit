#!/usr/bin/env bash
# kbcard-column-selftest.sh — the columns of a board, over a faked kanban: which ones --column names,
# and reorder, which ranks cards within one.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"
_mktmp_scratch --home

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

_summary "kbcard-column-selftest"
