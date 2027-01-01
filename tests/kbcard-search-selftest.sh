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
# What the verb matched on, the description included, must be in what it prints. Which cards match is
# the server's rule and cannot be tested against a stand-in.

SR_MULTI='[{"id":7,"workflow_stage_id":48,"name":"probe card","description":"line one\nline two"}]'
eq "render: a hit is a header line + its description, EVERY line indented" \
   "$(printf 'card 7 · stage 48 · probe card\n  line one\n  line two')" \
   "$(printf '%s' "$SR_MULTI" | _kbc_search_render)"
eq "render: the description arrives WHOLE, not a first line or a summary" "true" \
   "$(has 'line two' "$(printf '%s' "$SR_MULTI" | _kbc_search_render)")"
eq "render: two hits are two blocks" "2" \
   "$(printf '%s' '[{"id":1,"name":"a","description":"x"},{"id":2,"name":"b","description":"y"}]' \
      | _kbc_search_render | /usr/bin/grep -c '^card ')"
# An empty indented block would look like a rendering fault.
eq "render: a card with no description SAYS so rather than printing an empty block" \
   "$(printf 'card 3 · stage 48 · titled only\n  (no description)')" \
   "$(printf '%s' '[{"id":3,"workflow_stage_id":48,"name":"titled only"}]' | _kbc_search_render)"
eq "render: an explicitly null description is the same answer" \
   "$(printf 'card 4 · stage ? · n\n  (no description)')" \
   "$(printf '%s' '[{"id":4,"name":"n","description":null}]' | _kbc_search_render)"
# `ESC[2K ESC[1A` in a description would erase the line above it, which says which card it is.
eq "render: an ESC in the DESCRIPTION is neutralized" \
   "$(printf 'card 5 · stage ? · n\n  ?[2K?[1Abody')" \
   "$(jq -nc --arg e "$(printf '\033')" '[{id:5,name:"n",description:($e + "[2K" + $e + "[1Abody")}]' \
      | _kbc_search_render)"
eq "render: a NEWLINE in the card NAME cannot forge a second block" "1" \
   "$(jq -nc '[{id:6,name:"n\ncard 99 · stage 1 · impostor",description:"b"}]' \
      | _kbc_search_render | /usr/bin/grep -c '^card ')"
eq "render: a TAB in the description survives (it cannot move the cursor backward)" \
   "$(printf 'card 8 · stage ? · n\n  col1\tcol2')" \
   "$(jq -nc '[{id:8,name:"n",description:"col1\tcol2"}]' | _kbc_search_render)"
# A failure at that row would cut the output short at jq's rc 5.
rc=0; out="$(printf '%s' '[{"id":9,"name":"n","description":{"oops":1}},{"id":10,"name":"m","description":"after"}]' \
             | _kbc_search_render 2>/dev/null)" || rc=$?
eq "render: a non-string description does not kill the render"        "0" "$rc"
eq "render: …and the block AFTER it is still printed"                 "true" "$(has 'card 10' "$out")"

echo "-- render --brief: header lines only, and the SAME BYTES as the block form's (card#7694) --"
# --brief promises the same bytes as the header lines of the block form, so the two are compared with
# each other, over cards that the filters change.
#
# _kbs_headers <render-output> — the lines that are not indented. Every body line is indented, the
# "(no description)" one included.
_kbs_headers() {
    local line out=""
    while IFS= read -r line; do
        [[ "$line" == "  "* ]] && continue
        out+="$line"$'\n'
    done <<<"$1"
    printf '%s' "$out"
}
# A body of two lines, no body, an ESC in the body, a newline in the name, a name that is not text,
# and a card without id and stage.
SR_MIX="$(jq -nc --arg e "$(printf '\033')" '[
  {id:11,workflow_stage_id:48,name:"multi",description:"one\ntwo"},
  {id:12,workflow_stage_id:49,name:"bodyless"},
  {id:13,workflow_stage_id:50,name:"esc body",description:($e + "[2K" + $e + "[1Abody")},
  {id:14,workflow_stage_id:51,name:"forge\ncard 99 · stage 1 · impostor",description:"b"},
  {id:15,workflow_stage_id:52,name:{oops:1},description:"c"},
  {name:"no ids",description:"d"}]')"
SR_FULL="$(printf '%s' "$SR_MIX" | _kbc_search_render)"
SR_BRIEF="$(printf '%s' "$SR_MIX" | _kbc_search_render --brief)"
# Two empty strings would be equal too.
eq "render --brief: the block form produced bodies to strip (witness)" "true" \
   "$(has '  one' "$SR_FULL")"
eq "render --brief: …and --brief produced output (witness)"            "true" \
   "$(has 'card 11' "$SR_BRIEF")"
eq "render --brief: one line per hit, no more"                         "6" \
   "$(printf '%s\n' "$SR_BRIEF" | /usr/bin/grep -c '^card ')"
eq "render --brief: BYTE-IDENTICAL to the block form's header lines" \
   "$(_kbs_headers "$SR_FULL")" "$SR_BRIEF"
eq "render --brief: the description is gone"                           "false" "$(has 'two' "$SR_BRIEF")"
eq "render --brief: …including the (no description) stand-in"          "false" "$(has '(no description)' "$SR_BRIEF")"
eq "render --brief: …and no line is indented at all"                   "false" "$(has "$(printf '\n  ')" "$SR_BRIEF")"
# At the start of a line: the forged text is still there, inside the real header line.
eq "render --brief: a NEWLINE in a card NAME still cannot forge a second line" "0" \
   "$(printf '%s\n' "$SR_BRIEF" | /usr/bin/grep -c '^card 99' || true)"
eq "render --brief: …the forged text stays inside its own header line" "true" \
   "$(has 'forge?card 99' "$SR_BRIEF")"
unset -f _kbs_headers; unset SR_MIX SR_FULL SR_BRIEF

# --- process-level: the real paginator and kb_api, over a faked kanban
_mktmp_scratch --home
kb_stub_scrub_env
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_IN_PROGRESS=49' 'export KB_TYPE_FR=7'
# Before the stand-ins are on PATH, so that it names the real jq.
KB_JQ_REAL="$(command -v jq)"; export KB_JQ_REAL
kb_stub_install

# 200 rows make the paginator ask for a second page. Ids descend, as the server's do: the next request
# is keyed on the last row.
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
                # Page 2 is the request with the `id<` window.
                page2fail) if [[ "$url" != *id%3C* ]]; then printf '200\n%s' "$KBS_FULL_PAGE"
                           else printf '500\n{"message":"upstream exploded"}'; fi ;;
                # The request past the cap must answer with a row, or the cap is never exceeded.
                pagecap)   if [[ "$url" != *id%3C* ]]; then printf '200\n%s' "$KBS_FULL_PAGE"
                           else printf '200\n{"data":[{"id":999,"workflow_stage_id":48,"name":"bulk","description":"bulk body"}]}'; fi ;;
                shortread) printf '200\n{"data":[{"id":1,"name":"a","description":"x"}],"meta":{"last_page":1,"total":3}}' ;;
            esac ;;
    esac
}
export -f kb_stub_route
sq_url() { kb_stub_lines GET '/tasks/search.json' | cut -f2; }

echo "-- search: the query reaches the wire as ONE encoded term inside this board's q= --"
kbc search 'deploy hook'
eq "search → rc 0"                                   "0" "$rc"
eq "search → exactly one request"                    "1" "$(kb_stub_total)"
# The board's scope comes first, so that the caller's own board_id only narrows it.
eq "search → q carries board_id then the term, space-encoded" "true" \
   "$(has 'q=board_id=42%20deploy%20hook&' "$(sq_url)")"
eq "search → still the whole-board page size and page 1"      "true" \
   "$(has 'limit=200&page=1' "$(sq_url)")"
kbc search 'a&b c'
eq "search → an & in the term is encoded, not a new parameter" "true" \
   "$(has 'q=board_id=42%20a%26b%20c&' "$(sq_url)")"
eq "search → …so the request still carries exactly one q"      "1" \
   "$(sq_url | /usr/bin/grep -o 'q=' | /usr/bin/grep -c 'q=')"

echo "-- search: THE LOAD-BEARING LEG — the hit prints the FULL description --"
kbc search 'deploy hook'
eq "a hit prints its card header"                    "true" "$(has 'card 501 · stage 48 · deploy hook card' "$out")"
eq "a hit prints the description's FIRST line"       "true" "$(has '  first line' "$out")"
# A first line alone would pass the check above.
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
# The server finds no term in a blank query and answers with the whole board.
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
# "The flags removed every match" and "the query matched nothing" are different answers.
kbc search 'deploy hook' --column in_progress --type fr
eq "filtered to nothing → rc 0"                      "0" "$rc"
eq "…says the query DID match, and the flags removed them" "true" \
   "$(has 'the query matched 2 card(s) on board 42, none of which passed the filter flags' "$out")"
eq "…and does not claim the board holds no match"    "false" "$(has 'no card on board 42 matched' "$out")"

echo "-- search --brief / --count: opt-in narrowings that do NOT move the default (card#7694) --"
# The block form stays the default: a forgotten flag may cost output, never hide it.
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
# Once more through the program: here it is the verb that must choose the right form.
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

# An empty stdout would look like a failed read.
KBS_SCENARIO=empty kbc search 'nothing matches this' --brief
eq "--brief with no match → rc 0"                    "0" "$rc"
eq "…still says so in words, never a silent empty stdout" "true" \
   "$(has 'no card on board 42 matched this search' "$out")"

kbc search 'deploy hook' --count
eq "--count → rc 0"                                  "0" "$rc"
eq "--count prints the matched count and its denominator, and nothing else" \
   "kbcard: search: 2 of 2 cards matched by the query" "$out"
eq "…no card block is printed"                       "0" "$(/usr/bin/grep -c '^card ' <<<"$out" || true)"
eq "…and no body"                                    "false" "$(has 'first line' "$out")"
eq "…nothing on stderr (unfiltered: there is no denominator to add)" "" "$err"
kbc search 'deploy hook' --count --column backlog
eq "--count + --column: stdout carries the filtered denominator" \
   "kbcard: search --column backlog: 1 of 2 cards matched by the query" "$out"
eq "…and the stderr denominator is UNCHANGED (no existing caller's bytes moved)" "true" \
   "$(has 'kbcard: search --column backlog: 1 of 2 cards matched by the query' "$err")"
KBS_SCENARIO=empty kbc search 'nothing matches this' --count
eq "--count with no match at all → 0 of 0"           "kbcard: search: 0 of 0 cards matched by the query" "$out"
eq "…and does not ALSO print the prose line"         "false" "$(has 'no card on board 42 matched' "$out")"
kbc search 'deploy hook' --count --column in_progress --type fr
eq "--count filtered to nothing → 0 of 2, a different answer from 0 of 0" \
   "kbcard: search --column in_progress --type fr: 0 of 2 cards matched by the query" "$out"
eq "…and does not claim the board holds no match"    "false" "$(has 'no card on board 42 matched' "$out")"
kbc search 'deploy hook' --brief --column backlog
eq "--brief composes with --column: the filtered card is gone" "false" "$(has 'card 502' "$out")"
eq "…the kept one is still there"                    "true"  "$(has 'card 501' "$out")"
eq "…and the stderr denominator is unchanged"        "true"  \
   "$(has 'search --column backlog: 1 of 2 cards matched by the query' "$err")"

echo "-- search: --brief and --count TOGETHER are refused, before any request --"
kbc search 'deploy hook' --brief --count
eq "--brief --count → rc 2"                          "2" "$rc"
eq "…says they are different reads"                  "true" "$(has 'different reads' "$err")"
eq "…and issues NO request"                          "0" "$(kb_stub_total)"
eq "…with nothing on stdout"                         ""  "$out"
kbc search --count --brief 'deploy hook'
eq "…order-independent (--count first is the same refusal)" "2" "$rc"
eq "…and still issues no request"                    "0" "$(kb_stub_total)"
kbc search 'deploy hook'
eq "no flag → the block form, bodies and all"        "true" "$(has '  first line' "$out")"
eq "…still one block per matched card"               "2" "$(/usr/bin/grep -c '^card ' <<<"$out")"

echo "-- search: an INCOMPLETE read is a refusal, never a partial answer presented as whole --"
# The paginator emits nothing here; the verb must not print the 200 cards it could have shown.
KBS_SCENARIO=page2fail kbc search 'bulk'
eq "page 2 unreadable → rc 1"                        "1" "$rc"
eq "…NOT ONE card block reaches stdout"              "0" "$(/usr/bin/grep -c '^card ' <<<"$out" || true)"
eq "…stdout is empty entirely"                       ""  "$out"
eq "…the refusal names the paginator's rc"           "true" "$(has 'did not return a complete card list for this search (fetch rc=2)' "$err")"
eq "…and says it is refusing a partial answer"       "true" "$(has 'refusing to present a partial match set as a whole one' "$err")"
eq "…both pages really were attempted"               "2" "$(kb_stub_count_any '/tasks/search.json')"
# The other paginator outcomes, 1, 3 and 4, reach the same arm.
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
# No query can cause this one, so a jq stand-in fails the `@uri` call alone.
cp "$HERE/_kb-jq-uri-fail-stub.sh" "$TMP/bin/jq"
chmod +x "$TMP/bin/jq"
kbc search 'deploy hook'
eq "an unencodable term → rc 1"                      "1" "$rc"
eq "…naming fetch rc=5"                              "true" "$(has '(fetch rc=5)' "$err")"
# Without the encoded term the request would have read the whole board.
eq "…and NO request was issued at all"               "0" "$(kb_stub_total)"
eq "…the paginator says why on stderr"               "true" "$(has 'could not be encoded' "$err")"
rm -f "$TMP/bin/jq"
kbc search 'deploy hook'
eq "control: with the real jq back, the same call is rc 0 again" "0" "$rc"
eq "control: …and issues its request"                "1" "$(kb_stub_total)"

_summary "kbcard-search-selftest"
