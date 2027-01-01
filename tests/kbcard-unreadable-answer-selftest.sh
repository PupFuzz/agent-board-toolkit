#!/usr/bin/env bash
# kbcard-unreadable-answer-selftest.sh — what each kbcard verb does with a 2xx whose body it cannot
# use, and with a write answer that does not match the request. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

echo "== every projection refuses a 2xx it cannot read, in kbcard's words =="
# kb_api decides success on the HTTP status alone, so a proxy's HTML page or a truncated body sent
# with a 2xx reaches every verb as a success. Each verb must refuse it with its own exit code and
# words, never with jq's rc 5. Each has a control on the same route with a usable body.
_mktmp_scratch --home
kb_stub_scrub_env
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_IN_PROGRESS=49'
kb_stub_install

NONJSON='<html><body>502 Bad Gateway</body></html>'
SEARCH_BODY='{"data":[{"id":505,"name":"probe"}]}'
# `link` reads `linked_tasks` back from this card. Without `linked_tasks_truncated` it would call the
# list unmeasured.
CARD_BODY='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":["keep-me"],"linked_tasks":[{"id":506,"task_link_id":9,"relation_type":"blocks","direction":"outgoing"}],"linked_tasks_truncated":false,"linked_tasks_count":{"outgoing":1,"incoming":0}}}'
LINK_BODY='{"data":{"id":9,"relation_type":"blocks"}}'
FIELDS_BODY='{"data":[{"id":7,"key":"stage","label":"Stage","type":"enum","options":[{"value":"a","label":"a"}]}]}'
# The write echoes one field, not the board's list.
FIELD_ROW_BODY='{"data":{"id":7,"key":"stage","label":"Stage","type":"enum","options":[{"value":"a","label":"a"},{"value":"b","label":"b"}]}}'
# The board's list after a converge to `a,b`.
FIELDS_BODY_AFTER='{"data":[{"id":7,"key":"stage","label":"Stage","type":"enum","options":[{"value":"a","label":"a"},{"value":"b","label":"b"}]}]}'
export NONJSON SEARCH_BODY CARD_BODY LINK_BODY FIELDS_BODY FIELD_ROW_BODY FIELDS_BODY_AFTER
# One variable per route, so that only one request of a run fails.
kb_stub_route() {
    local method="$1" url="$2" body="${3:-}" route_n="${4:-1}"
    case "$method $url" in
        "GET "*/tasks/search.json*)  printf '200\n%s' "$SEARCH_BODY" ;;
        "POST "*/tasks.json)         printf '201\n%s' "${KB_STUB_POST_BODY:-$CARD_BODY}" ;;
        "POST "*/task_links.json)    printf '201\n%s' "${KB_STUB_LINK_BODY:-$LINK_BODY}" ;;
        # Like the server, the echo carries the stage the request asked for. KB_STUB_ECHO_STAGE forces
        # another one.
        "PATCH "*/tasks/*.json)
            if [[ -n "${KB_STUB_PATCH_BODY:-}" ]]; then
                printf '200\n%s' "$KB_STUB_PATCH_BODY"
            else
                local st="${KB_STUB_ECHO_STAGE:-}"
                [[ -n "$st" ]] || st="$(jq -r '.workflow_stage_id // empty' <<<"$body" 2>/dev/null || true)"
                [[ -n "$st" ]] || st=48
                printf '200\n%s' "$(jq -c --argjson st "$st" '.data.workflow_stage_id = $st' <<<"$CARD_BODY")"
            fi ;;
        "GET "*/tasks/*.json*)       printf '%s\n%s' "${KB_STUB_GET_HTTP:-200}" "${KB_STUB_GET_BODY:-$CARD_BODY}" ;;
        # `set-options` reads the fields twice, to resolve and to confirm; the second read shows the new
        # options. KB_STUB_CF_STALE keeps the old ones: a 2xx that did not converge.
        "GET "*/custom_fields.json)
            if [[ -n "${KB_STUB_CF_BODY:-}" || -n "${KB_STUB_CF_STALE:-}" || "$route_n" -lt 2 ]]; then
                printf '200\n%s' "${KB_STUB_CF_BODY:-$FIELDS_BODY}"
            else
                printf '200\n%s' "$FIELDS_BODY_AFTER"
            fi ;;
        "PATCH "*/custom_fields/*)   printf '200\n%s' "${KB_STUB_CFW_BODY:-$FIELD_ROW_BODY}" ;;
    esac
}
export -f kb_stub_route

# nonjson_leg <label> <expected-rc> <verb-word> <args…> — `parse error` is jq's own wording.
nonjson_leg() {
    local label="$1" want_rc="$2" verb="$3"; shift 3
    kbc "$@"
    eq "$label → rc $want_rc, not jq's rc 5"        "$want_rc" "$rc"
    eq "$label → refuses in kbcard's words"         "true"     "$(has "kbcard: $verb" "$err")"
    eq "$label → leaks no raw jq parse error"       "false"    "$(has 'parse error' "$err")"
    eq "$label → prints nothing on stdout"          ""         "$out"
}

echo "-- the help text renders as prose, not as comment markup --"
# A bare `#` separates the paragraphs of the header comment that the help is printed from.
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
# The API replaces `tags` whole. Taking an unreadable card for one without tags would write
# ["triaged"] and destroy the tags it had, so what counts here is that no PATCH is sent.
KB_STUB_GET_BODY="$NONJSON" nonjson_leg "patch --triaged (tag read)" 2 "patch" patch --task 505 --triaged
KB_STUB_GET_BODY="$NONJSON" kbc patch --task 505 --triaged
eq "…and issues NO PATCH at all (a tag wipe is worse than a refusal)" "0" "$(kb_stub_count PATCH '/tasks/505.json')"
kbc patch --task 505 --triaged
eq "control: the same patch on a readable card DOES write" "1" "$(kb_stub_count PATCH '/tasks/505.json')"
eq "control: …and the write keeps the card's existing tags" '["keep-me","triaged"]' \
   "$(kb_stub_bodies PATCH '/tasks/505.json' | jq -c '.tags')"

echo "-- patch --triaged: a 2xx that PARSES but carries no card is the same refusal --"
# `.data.tags // []` is empty only when jq fails. A body that parses but has no `.data` object gives
# `[]`, and the PATCH would wipe the tags just the same.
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
shape_leg "patch --triaged (2xx with no .data key)" '{"ok":true,"note":"a 2xx with no data key"}'
# The shape of a trashed card, or of one the token may not read.
shape_leg "patch --triaged (.data is null)"         '{"data":null}'
shape_leg "patch --triaged (.data is a string)"     '{"data":"str"}'
unset -f shape_leg

echo "-- patch --triaged: a .data object whose tags is not a LIST is the same refusal --"
# Only the type of the container is tested. What the list contains is not: `[1,2]` is still patched.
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
# jq's `map` over an object takes its values, so without the type test an object of strings becomes a
# plausible list and replaces the card's real tags at rc 0.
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
# `//` replaces `false` like null, so the type test must come before the default.
wipe_leg "patch --triaged (tags is false)"        '{"data":{"id":505,"tags":false}}'           --triaged
wipe_leg "patch --type (tags is false)"           '{"data":{"id":505,"tags":false}}'           --type fr
# `--tags` reads the card too, to carry forward the stamp tags that it may not send.
wipe_leg "patch --tags (tags is false)"           '{"data":{"id":505,"tags":false}}'           --tags a,b
unset -f wipe_leg

# What must still be accepted: no `tags` key, a null one, and an empty list.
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

echo "-- field list / field set-options --"
KB_STUB_CF_BODY="$NONJSON" nonjson_leg "field list" 1 "field" field list
kbc field list
eq "control: field list on a well-formed body → rc 0" "0" "$rc"
eq "control: …and projects the field"            "stage" "$(jq -r '.[0].key' <<<"$out")"
KB_STUB_CF_BODY="$NONJSON" nonjson_leg "field set-options (read)" 1 "field" \
    field set-options --field stage --options a,b
# One message, counted: a second line with no new cause would pass a `has` check.
KB_STUB_CF_BODY="$NONJSON" kbc field set-options --field stage --options a,b
eq "field set-options (read) → ONE kbcard line, as field list emits" "1" \
   "$(/usr/bin/grep -c '^kbcard: ' <<<"$err" || true)"
KB_STUB_CF_BODY="$NONJSON" kbc field list
eq "control: field list emits that same single line"                 "1" \
   "$(/usr/bin/grep -c '^kbcard: ' <<<"$err" || true)"
# The PATCH has landed here, so this refusal is about the echo.
KB_STUB_CFW_BODY="$NONJSON" nonjson_leg "field set-options (write echo)" 3 "field" \
    field set-options --field stage --options a,b
kbc field set-options --field stage --options a,b
eq "control: set-options on a well-formed echo → rc 0" "0" "$rc"
eq "control: …and re-read the board's field index to confirm the converge" "2" \
   "$(kb_stub_count GET '/custom_fields.json')"
eq "control: …and projects the reconciled option set" '["a","b"]' \
   "$(jq -c '[.options[].value]' <<<"$out")"

# Only `field retype` needs the function: it is refused before any request, and the other field verbs
# are not.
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
kbc field retype --field stage --to string
eq "control: with the real lib, field retype --field stage --to string issues at least one request" "true" \
   "$([[ "$(kb_stub_total)" -ge 1 ]] && echo true || echo false)"
unset _fstale

echo "-- set-options: a 2xx that did NOT converge is a HARD FAILURE, not a reconcile --"
# The claim is about the board, so it is made from a read of the board, not from the PATCH's echo.
KB_STUB_CF_STALE=1 kbc field set-options --field stage --options a,b
eq "set-options over a stale board → rc 1"       "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'HARD FAILURE' "$err")"
eq "…and does NOT print the reconciled line"     "false" "$(has 'options reconciled' "$err")"
eq "…and prints nothing on stdout"               "" "$out"

echo "-- the write ECHO is COMPARED to the intent, not merely read --"
# A verb that only checked that the echo is readable would report a card in the wrong stage as moved.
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

# The POST route always echoes stage 48.
kbc create-card --type fr --name probe --column in_progress
eq "create-card whose echo is a different stage → rc 1" "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'kbcard: create-card on board 42: HARD FAILURE' "$err")"
kbc create-card --type fr --name probe --column backlog
eq "control: create-card whose echo agrees → rc 0" "0" "$rc"

echo "-- link: the link is read back ON THE CARD, the create half of unlink's shape --"
kbc link --from 505 --to 506 --relation blocks
eq "control: a link the from-card carries → rc 0" "0" "$rc"
eq "control: …and the card WAS re-read"          "1" "$(kb_stub_count GET '/tasks/505.json')"
# The card carries a link to 506 only, while the POST still answers 201.
kbc link --from 505 --to 507 --relation blocks
eq "link the from-card does NOT carry → rc 1"    "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'HARD FAILURE' "$err")"
eq "…and prints no link on stdout"               "" "$out"
# Unreadable is neither a success nor a denial: the link may be there.
KB_STUB_GET_HTTP=403 kbc link --from 505 --to 506 --relation blocks
eq "link whose from-card cannot be re-read → rc 3" "3" "$rc"
eq "…named as an UNVERIFIED WRITE"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
KB_STUB_GET_BODY='{"data":{"id":505,"linked_tasks":[],"linked_tasks_truncated":true}}' \
    kbc link --from 505 --to 506 --relation blocks
eq "link whose from-card reports a TRUNCATED list → rc 3" "3" "$rc"
eq "…says the presence is UNMEASURED"            "true" "$(has 'UNMEASURED' "$err")"

echo "-- archive: the safety gate must fail CLOSED, and quietly --"
KB_STUB_GET_BODY="$NONJSON" kbc archive --task 505
eq "archive on an unreadable card → rc 1"        "1" "$rc"
eq "…refuses in kbcard's words"                  "true" "$(has 'archive withheld' "$err")"
eq "…leaks no raw jq parse error"                "false" "$(has 'parse error' "$err")"
eq "…and issues NO archive PATCH"                "0" "$(kb_stub_count PATCH '/tasks/505.json')"

echo "-- comments: a .data.comments that is not an ARRAY --"
# `.data.comments // []` passes a non-list on to the renderer, which would end at jq's rc 5.
KB_STUB_GET_BODY='{"data":{"id":505,"comments":{"1":{"content":"x"}}}}' \
    nonjson_leg "comments with an object where the array goes" 1 "comments" comments --task 505
KB_STUB_GET_BODY='{"data":{"id":505,"comments":"nope"}}' \
    nonjson_leg "comments with a string where the array goes" 1 "comments" comments --task 505
KB_STUB_GET_BODY='{"data":{"id":505,"comments":{"1":{"content":"x"}}}}' kbc comments --task 505
eq "…and never claims the card has no comments"  "false" "$(has 'no comments' "$out")"

echo "-- comments: a row whose content is not a STRING --"
# One bad row would end the output part way through; a partial list that looks whole is the worst
# outcome.
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t","content":7}]}}' \
    nonjson_leg "comments with a numeric content" 1 "comments" comments --task 505
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t","content":{"a":1}}]}}' \
    nonjson_leg "comments with an object content" 1 "comments" comments --task 505
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[7]}}' \
    nonjson_leg "comments with a row that is not an object" 1 "comments" comments --task 505
# A row whose content is absent or null is ordinary and must keep printing.
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t"}]}}' \
    kbc comments --task 505
eq "control: a row with NO content still renders" "0" "$rc"
eq "control: …as a header with no content line"  "comment 1 · user 2 · t" "$out"
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t","content":null}]}}' \
    kbc comments --task 505
eq "control: a row with NULL content still renders" "0" "$rc"
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[{"id":1,"user_id":2,"created_at":"t","content":"hi"}]}}' \
    kbc comments --task 505
eq "control: an ordinary row is unaffected"      "0" "$rc"
eq "control: …and renders verbatim"              "$(printf 'comment 1 · user 2 · t\n  hi')" "$out"

_summary "kbcard-unreadable-answer-selftest"
