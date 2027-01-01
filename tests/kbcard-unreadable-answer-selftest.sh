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
_mktmp_scratch --home
kb_stub_scrub_env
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

_summary "kbcard-unreadable-answer-selftest"
