#!/usr/bin/env bash
# kbcard-board-selftest.sh — what puts a card on a board, moves it to another or takes it or its link
# away, over a faked kanban: create-card's board, move-board, a refused stage write, unlink, delete, archive.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"
_mktmp_scratch --home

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
eq "unlink: a request that never completed → rc 3"          "3" "$rc"
eq "unlink: …says it did not complete, with no HTTP status" "true" \
   "$(has 'The request did not complete (no HTTP status came back)' "$err")"
eq "unlink: …and claims no outcome in either direction"     "true" \
   "$(has 'Nothing here says it landed and nothing says it did not' "$err")"
eq "unlink: …says why curl failed, and not that a server said it" "true|false" \
   "$(has 'kbcard:   curl failed: ' "$err")|$(has 'server said' "$err")"
eq "unlink: …taking no post-witness read"                   "0" "$(kb_stub_count GET '/tasks/506.json')"
U_DEL_HTTP=500 U_DEL_BODY='{"message":"boom"}' kbc unlink --link-id 9 --on 505
eq "unlink: a server error → rc 3"                          "3" "$rc"
eq "unlink: …calls the outcome NOT KNOWN rather than picking one" "true" \
   "$(has 'whether the write was saved is NOT KNOWN' "$err")"
U_DEL_HTTP=422 U_DEL_BODY='{"message":"no"}' kbc unlink --link-id 9 --on 505
eq "unlink: any other refusal → rc 1, nothing was removed"  "1|true" "$rc|$(has 'nothing was removed' "$err")"
# A server that echoes request headers into its error body hands the bearer back (card#9777):
# both arms that quote the body mask it. Paired with a positive control that the quote line was
# printed and one that the DELETE really carried the token, so each absence is a measurement.
for _ue in 403 500; do
    U_DEL_HTTP=$_ue U_DEL_ECHO=1 kbc unlink --link-id 9 --on 505
    eq "unlink: HTTP $_ue echoing the bearer → rc 1, or 3 on a server error" "$([[ $_ue == 5* ]] && echo 3 || echo 1)" "$rc"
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
eq "…names --on as the missing half"                        "true" "$(has 'requires --on <card-number>' "$err")"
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
# The empty-value guard, on this verb's own two flags (in GUARDED_NOT_DRIVEN of kbcard-selftest.sh).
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

echo "-- a card named by anything but its number is refused before the read --"
for _args in "--link-id 9 --on ext-abc" "--from ext-abc --to 600 --relation blocks" "--from 505 --to ext-abc --relation blocks"; do
    # shellcheck disable=SC2086
    kbc unlink $_args
    eq "unlink $_args: rc 2, nothing sent"                  "2|0" "$rc|$(kb_stub_total)"
done
unset _args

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
# Every board-scoped verb, not create-card alone. With KB_BOARD_ID empty, list, search and the
# field routes would read `/boards//…`. One family per request shape: a card write (patch, move),
# a board card list (list), a board search (search), a board custom-field read (field).
for _v in "patch --task 505 --name x" "move --task 505 --column backlog" \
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
CB_HTTP=422 kbc create-card --type feature --name probe
eq "a refused POST → rc 1 and NO success line"             "1|false" "$rc|$(has 'created on board' "$err")"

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
_cp_bin "$BIN" "$TMP/mut-mb-undecl"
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

MB_EVIL_CSI=$'é\xc2\x9b2K\x7f👩‍💻'
MB_PRE_BODY="$(jq -nc --arg c "$MB_EVIL_CSI" \
    '{data:{id:901,board_id:42,workflow_stage_id:48,payload:{("k" + $c):"v",csi:$c,list:[$c],plain:"é 👩‍💻"}}}')" \
    mbc move-board --task 901 --to-board tgt --column prioritized --dry-run
eq "M10c DEL and U+0080–U+009F: none printed, the key sanitized, plain text raw" "0|true|true" \
   "$(_ctl_count "$err")|$(has $'\n  ké?2K?👩‍💻=v\n' "$err")|$(has $'\n  plain=é 👩‍💻\n' "$err")"
eq "  …the string and the list decode back to the exact value" "true|true" \
   "$([[ "$(sed -n 's/^  csi=//p' <<<"$err" | jq -j .)" == "$MB_EVIL_CSI" ]] && echo true || echo false)|$([[ "$(sed -n 's/^  list=//p' <<<"$err" | jq -j '.[0]')" == "$MB_EVIL_CSI" ]] && echo true || echo false)"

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

_summary "kbcard-board-selftest"
