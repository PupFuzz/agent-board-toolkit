#!/usr/bin/env bash
# kbcard-search-selftest.sh — `kbcard search`: the query on the wire, the printed cards, `--brief`,
# `--count`, the filters and the incomplete reads. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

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
_mktmp_scratch --home
kb_stub_scrub_env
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

_summary "kbcard-search-selftest"
