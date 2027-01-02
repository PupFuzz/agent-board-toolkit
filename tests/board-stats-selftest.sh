#!/usr/bin/env bash
# board-stats-selftest.sh — network-free tests for board-stats' argument surface, for WHERE
# ITS BACKWARD PAGING STOPS, for the per-transition human/service split it computes off a
# fixture changelog page, and for the two classifications every count downstream depends on:
# which stages are terminal/pullable, and which `task.moved` rows are transitions at all.
#
# WHY THESE. board-stats reads two different surfaces to answer two different questions, and
# each has a way of being quietly wrong that a live run cannot show you:
#
#   * THE WINDOW. The changelog endpoint has no date filter — a window is read by paging
#     backwards until the rows precede the cutoff. Stop one page too early and the report is a
#     short read presented as a whole one; stop too late and every window walks 90 days of
#     retention. Both look like a normal report. The pagination cases below therefore assert
#     not just the rows returned but WHICH PAGES WERE REQUESTED, against a fixture whose third
#     page holds rows that a correct run must never reach.
#
#   * THE SPLIT. Live boards can go weeks with no human `task.moved` row at all (measured: on
#     all three of this box's boards the only human-actored rows in the 90-day retention are
#     `board_member.role_changed`), so a human counter hardcoded to 0 would pass every live
#     run. It is fixture-proven here, in both directions, and a `null` actor_type — the third
#     value the API emits — is asserted to land in its own bucket rather than silently in one
#     of the two named ones.
#
#   * THE WINDOW ARITHMETIC. `--since 24h` must resolve to the PAST. GNU date reads "24h" as
#     now + 24 hours, so a tool that handed the relative form to date(1) would report an empty
#     window as a quiet day, at rc 0, forever. That trap is asserted directly — including a
#     control that measures date(1) doing exactly it, and the same control for every OTHER spec
#     date parses at rc 0 (`7` = 07:00 today, `tomorrow` = a future window) which is why the
#     spec's SHAPE is checked before date is consulted at all.
#
#   * THE CLASSIFICATIONS. Both are silent when wrong, and both produce zeros that read like a
#     measurement. Terminal/pullable is derived from the board's `lane_type` with the env's
#     KB_STAGE_* ids as a per-key override: the env alone lost every Won't-Do resolution on a
#     board whose env omits KB_STAGE_WONT_DO, so the derivation is asserted with its own control
#     (lane types stripped ⇒ the loss reappears), and an unclassifiable board is asserted to
#     produce a failure LINE rather than zeros. And a `task.moved` row whose from-stage equals
#     its to-stage is a SWIMLANE move, not a transition — ungrouped, one inside a terminal stage
#     mints a phantom resolution on every lane change.
#
# WHAT A GREEN RUN HERE DOES NOT PROVE: nothing about the live API's shape. Every response is
# a fixture, so a server that renamed `actor_type`, moved the cursor parameter, or started
# capping `limit` lower would leave this file green. The API facts it is built on were probed
# live and are recorded in the tool's own header.
set -uo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
BIN="$HERE/../bin/board-stats"
_need -x "$BIN"
# Scratch HOME: no real ~/.kanban-*-board.env or roster on this box may reach a case here.
_mktmp_scratch --home
# shellcheck source=/dev/null
source "$BIN"   # main-guarded — defines the pure functions, issues no request

# ---------------------------------------------------------------------------
echo "== the argument surface refuses before it reads anything =="
# Each of these must be answered by the parser, so none of them touches an API or a config.
expect_rc "an unknown argument is rc 2"              2 "$BIN" --nope
expect_rc "--format xml is rc 2"                     2 "$BIN" --format xml
expect_rc "--board with an empty value is rc 2"      2 "$BIN" --board ""
expect_rc "--since with an empty value is rc 2"      2 "$BIN" --since ""
expect_rc "--format with an empty value is rc 2"     2 "$BIN" --format ""
# Sibling of the card#6645 class, closed by the same shared gate: the three empty-value lines
# above are a HAND LIST of this bin's value-taking flags, so a fourth flag would join with
# nothing here able to notice. `expect_value_flags` derives the population from the bin's own
# guard call sites and reds in BOTH directions — a flag the bin grew that this block does not
# name, and a flag named here that the bin no longer guards.
expect_value_flags "$BIN" --board --since --format
expect_rc "--all and --board together are rc 2"      2 "$BIN" --all --board dev
expect_rc "--board given twice is rc 2"              2 "$BIN" --board a --board b
expect_rc "--since with an unreadable window is rc 2" 2 "$BIN" --since 24x
# The two shapes date(1) answers at rc 0 with a window nobody asked for: a bare number is
# TODAY at that hour (not N days), and any future instant is a window that can only ever be
# empty. Both are refused by the spec check, before date is consulted.
expect_rc "--since 7 (a bare number) is rc 2"        2 "$BIN" --since 7
expect_rc "--since a FUTURE instant is rc 2"         2 "$BIN" --since 2999-01-01
expect_rc "--help is rc 0"                           0 "$BIN" --help

# The rc alone cannot separate these: every refusal above answers 2, so each message is what
# says WHICH guard fired. (help-output-selftest.sh owns --help's content and channel.)
msg="$("$BIN" --board "" 2>&1 >/dev/null)"
eq "an empty --board names the flag"        "true"  "$(has '--board requires a non-empty value' "$msg")"
msg="$("$BIN" --all --board dev 2>&1 >/dev/null)"
eq "--all + --board names the exclusion"    "true"  "$(has 'mutually exclusive' "$msg")"
msg="$("$BIN" --board a --board b 2>&1 >/dev/null)"
eq "--board twice names the repetition"     "true"  "$(has '--board given twice' "$msg")"
msg="$("$BIN" --format xml 2>&1 >/dev/null)"
eq "a bad --format names the accepted set"  "true"  "$(has "not one of: text, json" "$msg")"
msg="$("$BIN" --since 24x 2>&1 >/dev/null)"
eq "a bad --since names the accepted forms" "true"  "$(has '<N>h / <N>d' "$msg")"
msg="$("$BIN" --since 2999-01-01 2>&1 >/dev/null)"
eq "a future --since is refused AS future, not as unparseable" "true" \
   "$(has 'is not in the past' "$msg")"
out="$("$BIN" --nope 2>/dev/null)"
eq "a refusal keeps stdout empty"           ""      "$out"

# ---------------------------------------------------------------------------
echo "== _bs_since_epoch — a relative window resolves into the PAST =="
NOW=1000000000
eq "24h is now minus 86400"  "$((NOW - 86400))"    "$(_bs_since_epoch 24h "$NOW")"
eq "7d is now minus 604800"  "$((NOW - 604800))"   "$(_bs_since_epoch 7d "$NOW")"
eq "1h is now minus 3600"    "$((NOW - 3600))"     "$(_bs_since_epoch 1h "$NOW")"
expect_rc "a zero-length window is refused"       2 _bs_since_epoch 0h "$NOW"
expect_rc "an unknown suffix is refused"          2 _bs_since_epoch 24x "$NOW"
expect_rc "a bare number is refused"              2 _bs_since_epoch 24 "$NOW"
expect_rc "an empty spec is refused"              2 _bs_since_epoch "" "$NOW"
expect_rc "a whitespace-only spec is refused"     2 _bs_since_epoch " " "$NOW"
eq "a VT/FF-only spec is refused as BLANK (kb_is_blank's set)" "true" \
   "$(has 'needs a window' "$(_bs_since_epoch $'\v\f' "$NOW" 2>&1 >/dev/null || true)")"
# The SHAPE gate, asserted where date(1) would otherwise answer. Each of these parses on a GNU
# box — `7` as 07:00 today, `tomorrow`/`next monday` as a future instant, `2026-08-01 UTC` as a
# real instant in a spelling the contract does not accept — and each answered at rc 0 with a
# window that reads as a measurement.
# The MESSAGE leg below is the discriminating one: with the synthetic $NOW in 2001, `date -d 7`
# lands in the future and the future-window refusal answers rc 2 as well, so an rc-only
# assertion here cannot tell the two guards apart (the shared-rc trap this repo has been bitten
# by — see docs/CONSOLIDATION-PLAN.md § Verification). The CLI leg above runs against the real
# clock, where only the shape gate can answer.
expect_rc "a bare 7 is refused (date reads it as 07:00 TODAY)" 2 _bs_since_epoch 7 "$NOW"
expect_rc "an English relative spec is refused"   2 _bs_since_epoch tomorrow "$NOW"
expect_rc "a non-ISO instant spelling is refused" 2 _bs_since_epoch "2026-08-01 UTC" "$NOW"
msg="$(_bs_since_epoch 7 "$NOW" 2>&1 >/dev/null)"
eq "…naming the accepted forms rather than blaming date(1)" "true" "$(has '<N>h / <N>d' "$msg")"
# THE CONTROL for the three above: date(1) is measured reading each of them at rc 0, so the
# refusals are pinned to a defect that was live in the alternative, not to a parse failure.
for spec in 7 tomorrow "2026-08-01 UTC"; do
    if dparsed="$(date -u -d "$spec" +%s 2>/dev/null)" && [[ "$dparsed" =~ ^[0-9]+$ ]]; then
        eq "control: date(1) DOES answer '$spec' at rc 0 (which is why it is not asked)" \
           "true" "$([[ "$dparsed" -gt 0 ]] && echo true || echo false)"
    fi
done
# Not hypothetical: date(1) answers `date -d ""` with today's MIDNIGHT at rc 0, so an
# unexpanded variable would silently become a since-midnight window rather than a refusal —
# which is why the empty case is answered before date(1) is ever reached.
if datemid="$(date -u -d "" +%s 2>/dev/null)" && [[ "$datemid" =~ ^[0-9]+$ ]]; then
    eq "control: date(1) answers an EMPTY spec with a plausible number, at rc 0" \
       "true" "$([[ "$datemid" -gt 0 ]] && echo true || echo false)"
fi

# THE CONTROL for the case above, and the reason the arithmetic is not delegated: date(1) is
# measured here reading the very same spec as a FUTURE instant. Without this the assertion
# above is just a number; with it, it is a defect that was live in the alternative.
if datefut="$(date -u -d 24h +%s 2>/dev/null)" && [[ "$datefut" =~ ^[0-9]+$ ]]; then
    nowreal="$(date -u +%s)"
    eq "control: date(1) reads '24h' as the FUTURE (which is why it is not used here)" \
       "true" "$([[ "$datefut" -gt "$nowreal" ]] && echo true || echo false)"
    eq "…while _bs_since_epoch reads it as the PAST" \
       "true" "$([[ "$(_bs_since_epoch 24h "$nowreal")" -lt "$nowreal" ]] && echo true || echo false)"
    # Resolved against the REAL now, because an ISO instant in the future is now refused as a
    # window that can only report zeros — and this fixture date is in the past only relative to
    # a real clock, never to the synthetic $NOW.
    isoep="$(date -u -d '2026-08-01T00:00:00Z' +%s)"
    eq "an ISO-8601 spec resolves through date(1)" "$isoep" \
       "$(_bs_since_epoch '2026-08-01T00:00:00Z' "$nowreal")"
    expect_rc "…while a FUTURE ISO instant is refused, not silently accepted" \
       2 _bs_since_epoch '2999-01-01T00:00:00Z' "$nowreal"
    expect_rc "…and an instant AT now is refused too (a zero-length window)" \
       2 _bs_since_epoch "$(date -u -d "@$nowreal" +%Y-%m-%dT%H:%M:%SZ)" "$nowreal"
else
    echo "  note: date(1) cannot parse a relative/ISO spec here — the ISO leg is not exercised"
fi

# ---------------------------------------------------------------------------
echo "== _bs_window_rows — the backward paging stops at the cutoff, and not later =="
# Fixture pages, newest-first, keyed by the cursor the tool would send. mkpage writes a page of
# <count> task.moved rows descending from <first-id>, one every <step> seconds back from <t0>.
mkpage() { # <file> <first-id> <t0-epoch> <step-seconds> <count> <subject-base>
    jq -n --argjson n "$5" --argjson id0 "$2" --argjson t0 "$3" --argjson st "$4" --argjson sb "$6" '
      { data: [ range(0; $n)
                | { id: ($id0 - .), board_id: 1, subject_id: ($sb + .), user_id: 3,
                    action: "task.moved",
                    payload: { from_stage_id: 1, to_stage_id: 2,
                               from_stage_name: "A", to_stage_name: "B",
                               from_swimlane_id: null, to_swimlane_id: null, index: null },
                    created_at: (($t0 - (. * $st)) | todate),
                    actor_type: "service" } ] }' > "$1"
}

T0=1786000000
mkpage "$TMP/page.first.json" 5000 "$T0"        60  200 10000   # newest 200, one per minute
mkpage "$TMP/page.4801.json"  4800 "$((T0 - 12060))" 600 200 20000   # older 200, one per 10min
mkpage "$TMP/page.4601.json"  4600 "$((T0 - 200000))" 60  10  30000  # a SHORT third page

# The stub records every URL it is asked for, so "which pages were requested" is assertable —
# the rows alone cannot tell a loop that stopped from one that fetched and filtered.
CALLS="$TMP/calls"
kb_api() {
    local url="$2" key
    printf '%s\n' "$url" >> "$CALLS"
    key="${url##*before=}"
    [[ "$key" == "$url" ]] && key=first
    cat "$TMP/page.$key.json" 2>/dev/null || return 1
}

# Cutoff inside page 2: page 1 is wholly in-window, page 2 crosses it, page 3 must never be
# requested at all.
CUT=$((T0 - 20000))
: > "$CALLS"; rowsf="$TMP/rows1.jsonl"; : > "$rowsf"
meta="$(_bs_window_rows 1 "$CUT" "$rowsf")"
rows="$(jq -s 'add // []' "$rowsf")"
eq "it reports 2 pages"                        "2" "$(printf '%s' "$meta" | jq -r '.pages')"
eq "…and it made exactly 2 requests"           "2" "$(wc -l < "$CALLS" | tr -d ' ')"
eq "…the second one carrying the page-1 cursor" "true" \
   "$(has 'before=4801' "$(cat "$CALLS")")"
eq "…and it never requested a third"           "false" "$(has 'before=4601' "$(cat "$CALLS")")"
eq "no error is reported"                      "null" "$(printf '%s' "$meta" | jq -r '.error | tostring')"
eq "the window is not flagged truncated"       "false" "$(printf '%s' "$meta" | jq -r '.truncated')"
# 200 from page 1, plus page 2's rows down to the cutoff: (12060 - 20000)/600 → 14 of them.
eq "it keeps page 1 whole and page 2 only to the cutoff" "214" "$(printf '%s' "$rows" | jq 'length')"
eq "every kept row is at or after the cutoff"  "true" \
   "$(printf '%s' "$rows" | jq --argjson c "$CUT" 'all(.[]; (.at | sub("\\+00:00$";"Z") | fromdate) >= $c)')"
# The third page's rows are IN-window by construction — impossible in a real descending log,
# and exactly what makes their absence proof that the loop STOPPED rather than filtered.
eq "no row from the unreached third page is present" "0" \
   "$(printf '%s' "$rows" | jq '[ .[] | select(.card >= 30000) ] | length')"

# THE CONTROL: same fixtures, a cutoff old enough that page 2 does not cross it. If the stop
# above were structural (a bad cursor, a two-page ceiling) this would stop at 2 as well.
: > "$CALLS"; rowsf2="$TMP/rows2.jsonl"; : > "$rowsf2"
meta2="$(_bs_window_rows 1 $((T0 - 999999)) "$rowsf2")"
eq "control: an older cutoff reaches the third page" "3" "$(printf '%s' "$meta2" | jq -r '.pages')"
eq "control: …and its rows ARE collected"            "10" \
   "$(jq -s 'add // [] | [ .[] | select(.card >= 30000) ] | length' "$rowsf2")"

echo "== _bs_window_rows — a log SHORTER than the window is a truncation, not a quiet board =="
# The run above is exactly that case: the fixture log ends at page 3's last row, which is still
# INSIDE a T0-999999 window. Before this was recorded the loop stopped on the short page and
# reported the window complete — a `--since 90d` over a 44-day-old log rendered as a full
# 90-day report at rc 0, with nothing in the output saying the data ran out rather than the
# events.
avail3="$(printf '%s' "$meta2" | jq -r '.data_available_from // "none"')"
eq "the log running out inside the window flags truncated" "true" \
   "$(printf '%s' "$meta2" | jq -r '.truncated')"
eq "…and records how far back the log actually reaches" "true" \
   "$([[ "$avail3" != none ]] && echo true || echo false)"
eq "…which is the OLDEST row the log holds" "$(date -u -d "@$((T0 - 200000 - 9*60))" +%Y-%m-%dT%H:%M:%SZ)" \
   "$avail3"
eq "…and it says the log, not the page cap, is what ended the read" "true" \
   "$(has 'the changelog itself ends at' "$(printf '%s' "$meta2" | jq -r '.error')")"

# THE CONTROL: the SAME short page, the only change being a cutoff the log DOES reach past. A
# flag that fired on every short page would be a decoration, and the third page would look
# truncated in every run above.
: > "$CALLS"; rowsf2b="$TMP/rows2b.jsonl"; : > "$rowsf2b"
meta2b="$(_bs_window_rows 1 $((T0 - 200300)) "$rowsf2b")"
eq "control: the same short page ends the log at 3 pages" "3" \
   "$(printf '%s' "$meta2b" | jq -r '.pages')"
eq "control: …and a log that REACHES the cutoff is not truncated" "false" \
   "$(printf '%s' "$meta2b" | jq -r '.truncated')"
eq "control: …carries no data_available_from"       "null" \
   "$(printf '%s' "$meta2b" | jq -r '.data_available_from | tostring')"
eq "control: …and no error"                          "null" \
   "$(printf '%s' "$meta2b" | jq -r '.error | tostring')"

echo "== _bs_window_rows — the page cap truncates LOUDLY, never silently =="
: > "$CALLS"; rowsf3="$TMP/rows3.jsonl"; : > "$rowsf3"
_BS_PAGE_CAP_SAVED="$_BS_PAGE_CAP"; _BS_PAGE_CAP=1
meta3="$(_bs_window_rows 1 $((T0 - 999999)) "$rowsf3")"
_BS_PAGE_CAP="$_BS_PAGE_CAP_SAVED"
eq "the cap stops the loop at one page"     "1"    "$(printf '%s' "$meta3" | jq -r '.pages')"
eq "…and flags the window truncated"        "true" "$(printf '%s' "$meta3" | jq -r '.truncated')"
eq "…naming the cap in the error"           "true" \
   "$(has 'page cap' "$(printf '%s' "$meta3" | jq -r '.error')")"
eq "…while still keeping the rows it read"  "200"  "$(jq -s 'add | length' "$rowsf3")"

echo "== _bs_window_rows — an unreadable first page is an error, not an empty window =="
: > "$CALLS"; rowsf4="$TMP/rows4.jsonl"; : > "$rowsf4"
# The stub sets KB_HTTP exactly as the real kb_api does when the server ANSWERED a non-2xx.
# A stub that left the global alone would measure this arm against a state the lib cannot
# produce, and the arm reads that global.
kb_api() { printf '%s\n' "$2" >> "$CALLS"; KB_HTTP="503"; return 1; }
meta4="$(_bs_window_rows 1 "$CUT" "$rowsf4")"
eq "no page is reported read"            "0"     "$(printf '%s' "$meta4" | jq -r '.pages')"
eq "an error is reported"                "false" "$(printf '%s' "$meta4" | jq -r '.error == null')"
eq "…and no rows are claimed"            "0"     "$(jq -s 'add // [] | length' "$rowsf4")"

echo "== _bs_window_rows — a request that NEVER COMPLETED is not a status the server sent (card#6680) =="
# THE DEFECT. The read was `resp="$(kb_api …)" || err="… (HTTP ${KB_HTTP:-000}) …"`, and a
# command substitution is a SUBSHELL: the KB_HTTP kb_api set inside it never reached that line,
# so the status came from the lib's own empty initialiser and EVERY failure rendered `HTTP 000`
# — the sentinel for a request that never completed — including the 403/500 the server actually
# answered. `KB_API_QUIET=1` also suppresses kb_api's own `HTTP 500 on GET …` line, so nothing
# anywhere in the run contradicted it: an answered non-2xx was reported, silently, as a
# transport failure. Measured before the fix: both stubs below produced the byte-identical
# `changelog read failed (HTTP 000) after 0 page(s)`.
#
# ⛔ ASSERTED AS A DISTINCTION, NOT AS A STRING. "an error is reported" above was already true
# of BOTH states, so it could not have failed on this defect. The two messages are compared
# against each other, in the same run.
: > "$CALLS"; rowsf4b="$TMP/rows4b.jsonl"; : > "$rowsf4b"
kb_api() { printf '%s\n' "$2" >> "$CALLS"; KB_HTTP="000"; return "$KB_API_RC_TRANSPORT"; }
meta4b="$(_bs_window_rows 1 "$CUT" "$rowsf4b")"
err4="$(printf '%s' "$meta4" | jq -r '.error')"
err4b="$(printf '%s' "$meta4b" | jq -r '.error')"
eq "⭐ the two failures do NOT share one message" "differ" \
   "$(if [[ "$err4" == "$err4b" ]]; then echo same; else echo differ; fi)"
eq "the ANSWERED non-2xx names the status the server sent" "true"  "$(has 'HTTP 503' "$err4")"
eq "…and never says the request failed to complete"        "false" "$(has 'DID NOT COMPLETE' "$err4")"
eq "the never-completed request says exactly that"         "true"  "$(has 'DID NOT COMPLETE' "$err4b")"
# `000` is this state's own sentinel, not something the server sent, so the line names no
# status at all rather than dressing the sentinel up as one.
eq "…and names NO status — none was read"                  "false" "$(has 'HTTP' "$err4b")"
eq "…reports no page read"                                 "0"     "$(printf '%s' "$meta4b" | jq -r '.pages')"
eq "…and claims no rows"                                   "0"     "$(jq -s 'add // [] | length' "$rowsf4b")"

echo "== _bs_window_rows — a body of the wrong shape is refused, not half-read =="
: > "$CALLS"; rowsf5="$TMP/rows5.jsonl"; : > "$rowsf5"
kb_api() { printf '%s\n' "$2" >> "$CALLS"; printf '%s' '<html>a proxy said hello</html>'; }
meta5="$(_bs_window_rows 1 "$CUT" "$rowsf5")"
eq "a non-JSON body is an error"         "true"  \
   "$(has 'not the shape this tool reads' "$(printf '%s' "$meta5" | jq -r '.error')")"
eq "…and no rows are claimed"            "0"     "$(jq -s 'add // [] | length' "$rowsf5")"

echo "== _bs_window_rows — a page carrying no ROW ARRAY is UNREADABLE, never an exhausted log =="
# The defect this closes (card#6630 — the third instance of the envelope shape the two card
# paginators already fixed, and the last one in the pager population docs/CONSOLIDATION-PLAN.md
# derives): the page parse opened with `(.data // []) as $d`, and jq's
# `//` substitutes for `false` and `null` as well as for absent — so a 2xx carrying a proxy's
# error object arrived as `n: 0`, which IS the loop's log-is-exhausted stop. The window ended
# there with truncated=false and no error, and the flow counts rendered off a truncated window
# with no ⚠ and no (WINDOW TRUNCATED) marker, at rc 0 — a plausible wrong answer.
#
# The fixtures are the MEASURED silent set, not a guessed one: every other unreadable shape
# already faulted the page parse at `$d[-1]` and was caught by the same `[[ -n "$page" ]]`
# guard the non-JSON leg above exercises, so a `.data`-shape test would over-claim what moved. `{"data":false}` is the discriminating member — it
# is silent under `//` and caught under a type test — and its control is `{"data":{}}` below.
_bs_page2_body=""
kb_api() {
    local url="$2"
    printf '%s\n' "$url" >> "$CALLS"
    if [[ "$url" == *before=* ]]; then printf '%s' "$_bs_page2_body"
    else cat "$TMP/page.first.json"; fi
}
# A cutoff far older than the whole fixture log, so nothing but the page-2 body can stop the
# loop — if it were the cutoff, this would pass with the predicate reverted.
CUT6=$((T0 - 999999))
for _bs_page2_body in '{"error":"upstream connect error"}' '{"data":null}' '{"data":false}'; do
    : > "$CALLS"; rowsf6="$TMP/rows6.jsonl"; : > "$rowsf6"
    meta6="$(_bs_window_rows 1 "$CUT6" "$rowsf6")"
    eq "page 2 = $_bs_page2_body is reported unreadable, not exhausted" "true" \
       "$(has 'changelog page 2 is not the shape this tool reads' \
              "$(printf '%s' "$meta6" | jq -r '.error // ""')")"
    eq "…and the rows page 1 DID deliver are kept (a floor, not a loss)" "200" \
       "$(jq -s 'add // [] | length' "$rowsf6")"
    eq "…and the loop stops there rather than paging on" "2" \
       "$(wc -l < "$CALLS" | tr -d ' ')"
done

# CONTROL 1 — the other half of the discriminating pair. `{"data":{}}` was ALREADY caught (it
# reaches `$d[-1]` as an object and faults the parse), so a fix that simply reported every
# page-2 body as unreadable would look identical on the three cases above. This one must keep
# answering exactly as it did before the predicate existed.
: > "$CALLS"; rowsf6c="$TMP/rows6c.jsonl"; : > "$rowsf6c"
_bs_page2_body='{"data":{}}'
meta6c="$(_bs_window_rows 1 "$CUT6" "$rowsf6c")"
eq "control: {\"data\":{}} is still caught, by the same message" "true" \
   "$(has 'changelog page 2 is not the shape this tool reads' \
          "$(printf '%s' "$meta6c" | jq -r '.error // ""')")"

# CONTROL 2 — the case the predicate must NOT touch, and the reason it is a TYPE test rather
# than a truthiness one: a genuinely exhausted log answers `{"data":[]}`, which is an array. It
# is a short page, it stops the loop, and it is SILENT — a board younger than its first event
# is not a failure. Without this leg, refusing every falsy `.data` would pass every assertion
# above while breaking every empty board in the roster.
: > "$CALLS"; rowsf6d="$TMP/rows6d.jsonl"; : > "$rowsf6d"
_bs_page2_body='{"data":[]}'
meta6d="$(_bs_window_rows 1 "$CUT6" "$rowsf6d")"
eq "control: an EMPTY page-2 array ends the log with no error" "null" \
   "$(printf '%s' "$meta6d" | jq -r '.error | tostring')"
eq "control: …and is not flagged truncated"        "false" \
   "$(printf '%s' "$meta6d" | jq -r '.truncated')"
eq "control: …while still keeping page 1's rows"   "200" \
   "$(jq -s 'add // [] | length' "$rowsf6d")"

# PAGE 1 IS THE SAME PREDICATE AND THE SAME MESSAGE — there is no page-dependent arm here, and
# this leg is what says so. (The two card paginators DO split by page, because each has two
# documented rcs to split between; this function has one channel, `error`, and `_bs_one_board`
# already renders pages>0 identically either way.) Pre-fix, a page-1 gateway error body
# produced a flow section of zeros that read as a quiet board.
: > "$CALLS"; rowsf6e="$TMP/rows6e.jsonl"; : > "$rowsf6e"
kb_api() { printf '%s\n' "$2" >> "$CALLS"; printf '%s' '{"data":null}'; }
meta6e="$(_bs_window_rows 1 "$CUT6" "$rowsf6e")"
eq "an unreadable PAGE 1 is unreadable too, naming page 1" "true" \
   "$(has 'changelog page 1 is not the shape this tool reads' \
          "$(printf '%s' "$meta6e" | jq -r '.error // ""')")"
# `pages` must still count the request: it is what _bs_one_board branches on to decide between
# a flagged flow section and a dropped one, so an unreadable page 1 that reported 0 pages would
# turn this ⚠ into "flow: UNAVAILABLE" and lose the zeros it qualifies.
eq "…and the request is still counted as one page"  "1" \
   "$(printf '%s' "$meta6e" | jq -r '.pages')"
# CONTROL for the leg above: the SAME page 1, the only change being an array `.data`. An empty
# first page is a board with no events, which must stay silent at every page number.
: > "$CALLS"; rowsf6f="$TMP/rows6f.jsonl"; : > "$rowsf6f"
kb_api() { printf '%s\n' "$2" >> "$CALLS"; printf '%s' '{"data":[]}'; }
meta6f="$(_bs_window_rows 1 "$CUT6" "$rowsf6f")"
eq "control: an empty PAGE 1 is a quiet board, not a failure" "null" \
   "$(printf '%s' "$meta6f" | jq -r '.error | tostring')"

# ---------------------------------------------------------------------------
echo "== _bs_board_json — the human/service split, per transition =="
# One fixture page carrying every shape the aggregation must keep apart: a multi-actor
# transition, two DIFFERENT terminal destinations (which must not collapse into one
# "resolutions" number), a terminal→terminal move (a resolution, NOT a wash), a
# terminal→non-terminal move (a WASH, which must survive in the transition list rather than
# being netted against the resolutions), and a null actor_type (the API's third value).
# Timestamps here are the API's "+00:00" spelling, which fromdateiso8601 rejects unaided.
NOW2=1786000000
cat > "$TMP/fx-rows.jsonl" <<'ROWS'
[
 {"action":"task.moved","at":"2026-08-11T10:00:00+00:00","card":1,"actor":"service","from_id":83,"to_id":84,"from_name":"Backlog","to_name":"In Progress"},
 {"action":"task.moved","at":"2026-08-11T10:01:00+00:00","card":2,"actor":"service","from_id":83,"to_id":84,"from_name":"Backlog","to_name":"In Progress"},
 {"action":"task.moved","at":"2026-08-11T10:02:00+00:00","card":3,"actor":"human","from_id":83,"to_id":84,"from_name":"Backlog","to_name":"In Progress"},
 {"action":"task.moved","at":"2026-08-11T10:03:00+00:00","card":4,"actor":"service","from_id":87,"to_id":89,"from_name":"In Review","to_name":"Shipped to dev"},
 {"action":"task.moved","at":"2026-08-11T10:04:00+00:00","card":5,"actor":"service","from_id":87,"to_id":89,"from_name":"In Review","to_name":"Shipped to dev"},
 {"action":"task.moved","at":"2026-08-11T10:05:00+00:00","card":6,"actor":"service","from_id":89,"to_id":85,"from_name":"Shipped to dev","to_name":"Released to main"},
 {"action":"task.moved","at":"2026-08-11T10:06:00+00:00","card":7,"actor":"unknown","from_id":90,"to_id":83,"from_name":"Won't Do","to_name":"Backlog"},
 {"action":"task.created","at":"2026-08-11T10:07:00+00:00","card":8,"actor":"service","from_id":null,"to_id":null,"from_name":null,"to_name":null},
 {"action":"task.created","at":"2026-08-11T10:08:00+00:00","card":9,"actor":"human","from_id":null,"to_id":null,"from_name":null,"to_name":null}
]
ROWS
cat > "$TMP/fx-cards.json" <<'CARDS'
[{"id":11,"workflow_stage_id":83,"created_at":"2026-08-01T00:00:00+00:00","deleted_at":null},
 {"id":12,"workflow_stage_id":83,"created_at":"2026-07-01T00:00:00+00:00","deleted_at":null},
 {"id":13,"workflow_stage_id":84,"created_at":"2026-07-15T00:00:00+00:00","deleted_at":null},
 {"id":14,"workflow_stage_id":85,"created_at":"2026-07-15T00:00:00+00:00","deleted_at":null},
 {"id":15,"workflow_stage_id":77,"created_at":"2026-07-15T00:00:00+00:00","deleted_at":null},
 {"id":16,"workflow_stage_id":83,"created_at":"2026-07-02T00:00:00+00:00","deleted_at":"2026-08-01T00:00:00+00:00"}]
CARDS
fxmeta="$(jq -n --argjson now "$NOW2" '
  { name: "fx", label: "Fixture board", board_id: 1,
    names: {"83":"Backlog","84":"In Progress","85":"Released to main","86":"Prioritized",
            "87":"In Review","89":"Shipped to dev","90":"Won'"'"'t Do"},
    order: ["83","86","84","87","89","85","90"],
    term: ["89","85","90"], pull: ["83","86"],
    now: $now, flow: {pages:1, truncated:false, error:null}, failures: [],
    stock_ok: true, flow_ok: true }')"
obj="$(_bs_board_json "$TMP/fx-cards.json" "$TMP/fx-rows.jsonl" "$fxmeta")"

eq "created counts only task.created"        "2" "$(printf '%s' "$obj" | jq '.flow.created')"
eq "moved counts only task.moved"            "7" "$(printf '%s' "$obj" | jq '.flow.moved')"
eq "the board-wide split is 1 human"         "1" "$(printf '%s' "$obj" | jq '.flow.actors.human')"
eq "…5 service"                              "5" "$(printf '%s' "$obj" | jq '.flow.actors.service')"
eq "…and 1 unattributed (a null actor_type)" "1" "$(printf '%s' "$obj" | jq '.flow.actors.other')"

t="$(printf '%s' "$obj" | jq -c '.flow.transitions[] | select(.from_stage_id == 83 and .to_stage_id == 84)')"
eq "the multi-actor transition counts 3"     "3" "$(printf '%s' "$t" | jq '.count')"
eq "…split 1 human"                          "1" "$(printf '%s' "$t" | jq '.actors.human')"
eq "…and 2 service"                          "2" "$(printf '%s' "$t" | jq '.actors.service')"
eq "…labelled from the board's own names"    "Backlog -> In Progress" \
   "$(printf '%s' "$t" | jq -r '"\(.from_stage) -> \(.to_stage)"')"
eq "…and not marked a resolution"            "false" "$(printf '%s' "$t" | jq '.resolution')"

echo "== _bs_board_json — resolutions stay PER DESTINATION, and a wash is a row =="
eq "two distinct terminal destinations stay two rows" "2" \
   "$(printf '%s' "$obj" | jq '.flow.resolutions | length')"
eq "…Shipped to dev counted on its own"      "2" \
   "$(printf '%s' "$obj" | jq '[.flow.resolutions[] | select(.stage_id == 89)] | .[0].count')"
eq "…Released to main counted on its own"    "1" \
   "$(printf '%s' "$obj" | jq '[.flow.resolutions[] | select(.stage_id == 85)] | .[0].count')"
eq "a terminal→terminal move is a resolution, not a wash" "true" \
   "$(printf '%s' "$obj" | jq '[.flow.transitions[] | select(.from_stage_id == 89 and .to_stage_id == 85)] | .[0] | (.resolution and (.wash | not))')"
eq "the terminal→non-terminal move is one wash" "1" \
   "$(printf '%s' "$obj" | jq '.flow.washes | length')"
eq "…identified by its endpoints"            "90->83" \
   "$(printf '%s' "$obj" | jq -r '.flow.washes[0] | "\(.from_stage_id)->\(.to_stage_id)"')"
eq "…carrying its own unattributed actor"    "1" \
   "$(printf '%s' "$obj" | jq '.flow.washes[0].actors.other')"
# The netting failure this guards is silent by construction: netted away, the wash simply
# would not be in the transition list, and every count would still add up.
eq "…and STILL present among the transitions (not netted away)" "1" \
   "$(printf '%s' "$obj" | jq '[.flow.transitions[] | select(.wash)] | length')"

echo "== _bs_board_json — the split is measured, not constant (control) =="
# Same fixture with the human row's actor changed to service. Without this, a human counter
# hardcoded to 1 — or one reading the board-wide count into every transition — passes above.
jq -c 'map(if .actor == "human" then .actor = "service" else . end)' "$TMP/fx-rows.jsonl" > "$TMP/fx-rows-nohuman.jsonl"
obj2="$(_bs_board_json "$TMP/fx-cards.json" "$TMP/fx-rows-nohuman.jsonl" "$fxmeta")"
eq "control: with no human row the human count is 0" "0" \
   "$(printf '%s' "$obj2" | jq '.flow.actors.human')"
eq "control: …and the transition's own human count is 0 too" "0" \
   "$(printf '%s' "$obj2" | jq '[.flow.transitions[] | select(.from_stage_id == 83)] | .[0].actors.human')"
eq "control: the service count absorbs it" "6" \
   "$(printf '%s' "$obj2" | jq '.flow.actors.service')"

echo "== _bs_board_json — stock counts columns, and ages only the PULLABLE ones =="
eq "a deleted card is not stock"             "5" "$(printf '%s' "$obj" | jq '.stock.total')"
eq "Backlog holds 2 live cards"              "2" \
   "$(printf '%s' "$obj" | jq '[.stock.columns[] | select(.stage_id == 83)] | .[0].cards')"
eq "…and reports its OLDEST live card"       "12" \
   "$(printf '%s' "$obj" | jq '[.stock.columns[] | select(.stage_id == 83)] | .[0].oldest_card.id')"
eq "…as an age in days off the +00:00 timestamp" "true" \
   "$(printf '%s' "$obj" | jq '[.stock.columns[] | select(.stage_id == 83)] | .[0].oldest_card.age_days > 0')"
eq "a NON-pullable column carrying cards has no age" "null" \
   "$(printf '%s' "$obj" | jq -r '[.stock.columns[] | select(.stage_id == 84)] | .[0].oldest_card | tostring')"
eq "an empty pullable column is still a row"  "0" \
   "$(printf '%s' "$obj" | jq '[.stock.columns[] | select(.stage_id == 86)] | .[0].cards')"
eq "…with no age to report"                   "null" \
   "$(printf '%s' "$obj" | jq -r '[.stock.columns[] | select(.stage_id == 86)] | .[0].oldest_card | tostring')"
eq "the terminal columns are marked terminal" "true" \
   "$(printf '%s' "$obj" | jq '[.stock.columns[] | select(.stage_id == 85)] | .[0].terminal')"
# A card sitting in a stage the board's own preload never named must still be counted, under
# an honest label — dropping it would make `total` disagree with the column sum silently.
eq "a card in an unnamed stage is still counted" "1" \
   "$(printf '%s' "$obj" | jq '[.stock.columns[] | select(.stage_id == 77)] | .[0].cards')"
eq "…and labelled by its id"                  "stage 77" \
   "$(printf '%s' "$obj" | jq -r '[.stock.columns[] | select(.stage_id == 77)] | .[0].stage')"
eq "the column counts sum to the total"       "true" \
   "$(printf '%s' "$obj" | jq '([.stock.columns[].cards] | add) == .stock.total')"

# ---------------------------------------------------------------------------
echo "== _bs_board_json — a SWIMLANE-only move is not a transition, and not a resolution =="
# The board emits `task.moved` for a swimlane change as well as a stage change, so a swimlaned
# board's log carries rows whose from_stage_id EQUALS their to_stage_id. Ungrouped, one of
# those inside a terminal stage mints a resolution out of a card that never moved column — and
# on a board where the release lane is swimlaned, it does so every time.
cat > "$TMP/fx-same.jsonl" <<'ROWS'
[
 {"action":"task.moved","at":"2026-08-11T10:00:00+00:00","card":1,"actor":"service","from_id":83,"to_id":84,"from_name":"Backlog","to_name":"In Progress"},
 {"action":"task.moved","at":"2026-08-11T10:01:00+00:00","card":2,"actor":"human","from_id":89,"to_id":89,"from_name":"Shipped to dev","to_name":"Shipped to dev"},
 {"action":"task.moved","at":"2026-08-11T10:02:00+00:00","card":3,"actor":"service","from_id":83,"to_id":83,"from_name":"Backlog","to_name":"Backlog"}
]
ROWS
objs="$(_bs_board_json "$TMP/fx-cards.json" "$TMP/fx-same.jsonl" "$fxmeta")"
eq "the two same-stage rows are counted on their own line" "2" \
   "$(printf '%s' "$objs" | jq '.flow.same_stage_moves')"
eq "…and are NOT transitions"                 "1" \
   "$(printf '%s' "$objs" | jq '.flow.transitions | length')"
eq "…the one transition being the real move"  "83->84" \
   "$(printf '%s' "$objs" | jq -r '.flow.transitions[0] | "\(.from_stage_id)->\(.to_stage_id)"')"
# The phantom this guards: stage 89 is terminal, so an ungrouped same-stage row there is a
# resolution of a card that never moved column.
eq "…so a same-stage row in a TERMINAL stage mints no resolution" "0" \
   "$(printf '%s' "$objs" | jq '.flow.resolutions | length')"
eq "…and no wash"                             "0" \
   "$(printf '%s' "$objs" | jq '.flow.washes | length')"
eq "moved still counts every task.moved event read" "3" \
   "$(printf '%s' "$objs" | jq '.flow.moved')"
eq "…so moved = the transitions plus the same-stage moves" "true" \
   "$(printf '%s' "$objs" | jq '.flow.moved == (([.flow.transitions[].count] | add // 0) + .flow.same_stage_moves)')"
# THE CONTROL: the same fixture with the two rows given a real destination. If the counter were
# a constant, or the grouping still swallowed them, this would not move.
jq -c 'map(if .from_id == .to_id then .to_id = 84 else . end)' "$TMP/fx-same.jsonl" > "$TMP/fx-same-ctl.jsonl"
objsc="$(_bs_board_json "$TMP/fx-cards.json" "$TMP/fx-same-ctl.jsonl" "$fxmeta")"
eq "control: with no same-stage row the counter is 0" "0" \
   "$(printf '%s' "$objsc" | jq '.flow.same_stage_moves')"
eq "control: …and all three rows are transitions"     "3" \
   "$(printf '%s' "$objsc" | jq '[.flow.transitions[].count] | add')"
printf '%s' "$objs" | jq -s --argjson now "$NOW2" '
    { generated_at: ($now|todate), since: {spec:"24h", cutoff:(($now-86400)|todate), epoch:($now-86400)},
      partial: false, failed_boards: 0, readable_boards: 1, boards: . }' > "$TMP/doc-same.json"
txtsame="$(_bs_render_text "$TMP/doc-same.json")"
eq "the same-stage count reaches the text on its own line" "true" \
   "$(has 'same-stage moves' "$txtsame")"
eq "…labelled as swimlane-only rather than left to read as a transition" "true" \
   "$(has 'swimlane-only; not transitions' "$txtsame")"

# ---------------------------------------------------------------------------
echo "== the terminal/pullable classification is DERIVED from the board's lane_type =="
# The board env is not the only source, and must not be the only source: it names stage ids by
# ROLE, so a role it omits (the shipped examples/kanban-board.env.example has no
# KB_STAGE_WONT_DO) silently emptied a whole class — every Won't-Do resolution and every wash
# out of it vanished at rc 0, with no failure line. The board's own `lane_type` answers the
# same question for stages the env never mentions.
cat > "$TMP/fx-preload.json" <<'PRE'
{"data":{"workflows":[{"id":1,"stages":[
  {"id":88,"name":"Blocked/Gated","lane_type":"in_progress","position":1024},
  {"id":83,"name":"Backlog","lane_type":"backlog_inventory","position":2048},
  {"id":86,"name":"Prioritized","lane_type":"backlog_inventory","position":3072},
  {"id":84,"name":"In Progress","lane_type":"in_progress","position":4096},
  {"id":87,"name":"In Review","lane_type":"in_progress","position":5120},
  {"id":89,"name":"Shipped to dev","lane_type":"waiting","position":6144},
  {"id":85,"name":"Released to main","lane_type":"done","position":7168},
  {"id":90,"name":"Won't Do","lane_type":"done","position":8192}]}]}}
PRE
fxmap="$(_bs_stage_map "$(cat "$TMP/fx-preload.json")")"
eq "the stage map carries the done-typed stages"     '["85","90"]' \
   "$(printf '%s' "$fxmap" | jq -c '.derived_term')"
eq "…and the backlog_inventory-typed ones"           '["83","86"]' \
   "$(printf '%s' "$fxmap" | jq -c '.derived_pull')"
eq "…while still carrying the column names"          "Won't Do" \
   "$(printf '%s' "$fxmap" | jq -r '.names["90"]')"

# A board env with NO KB_STAGE_WONT_DO — the shipped example's shape.
cls="$(_bs_classify "$fxmap" 89 85 "" 83 86)"
eq "Won't Do is terminal with no env key naming it"  "true" \
   "$(printf '%s' "$cls" | jq '.term | index("90") != null')"
eq "…and the env-only Shipped to dev stays terminal too (lane_type waiting)" "true" \
   "$(printf '%s' "$cls" | jq '.term | index("89") != null')"
eq "…so the class is the UNION, not either source alone" '["85","89","90"]' \
   "$(printf '%s' "$cls" | jq -c '.term')"
eq "pullable derives the same way"                   '["83","86"]' \
   "$(printf '%s' "$cls" | jq -c '.pull')"
# THE CONTROL for the derivation: with the lane types stripped, only the env keys remain — the
# pre-fix behaviour, and the defect itself, measured rather than asserted.
fxmap_nolane="$(_bs_stage_map "$(jq -c '.data.workflows[0].stages |= map(del(.lane_type))' "$TMP/fx-preload.json")")"
eq "control: with no lane_type the derivation is empty" "[]" \
   "$(printf '%s' "$fxmap_nolane" | jq -c '.derived_term')"
eq "control: …and Won't Do is then LOST to a wont-do-less env" "false" \
   "$(_bs_classify "$fxmap_nolane" 89 85 "" 83 86 | jq '.term | index("90") != null')"
eq "control: …while an env that DOES name it keeps it" "true" \
   "$(_bs_classify "$fxmap_nolane" 89 85 90 83 86 | jq '.term | index("90") != null')"
eq "an unusable preload plus an empty env classifies NOTHING" '{"term":[],"pull":[]}' \
   "$(_bs_classify "$(_bs_stage_map '<html>a proxy said hello</html>')" "" "" "" "" "" | jq -c '.')"

# ---------------------------------------------------------------------------
echo "== _bs_one_board — the derivation reaches the report, and an empty class SAYS SO =="
# End-to-end over stubs: a real board env (minus KB_STAGE_WONT_DO), the fixture preload, and a
# changelog page whose last row precedes the cutoff so the window is complete.
NOW4=1786000000
CUT4=$((NOW4 - 86400))
printf 'a-token\n' > "$TMP/fx-token"
# The breach preview every _bs_one_board case below is served: a readable one with nothing at
# its limit, so no WIP line joins the failure lists those cases assert on.
FX_NO_BREACHES='{"data":{"columns":[],"swimlanes":[],"cells":[]}}'
API="https://stub.invalid/api/v3"
cat > "$HOME/.kanban-fx-board.env" <<ENVF
export KB_BOARD_ID=1
export KBCARD_TOKEN_FILE="$TMP/fx-token"
export KB_STAGE_BACKLOG=83
export KB_STAGE_PRIORITIZED=86
export KB_STAGE_SHIPPED_TO_DEV=89
export KB_STAGE_RELEASED_TO_MAIN=85
ENVF
jq -n --argjson t "$NOW4" '
  { data: [ { id: 9, board_id: 1, subject_id: 1, action: "task.moved", actor_type: "service",
              payload: {from_stage_id: 87, to_stage_id: 90, from_stage_name: "In Review", to_stage_name: "Wont Do"},
              created_at: (($t - 3600) | todate) },
            { id: 8, board_id: 1, subject_id: 2, action: "task.moved", actor_type: "human",
              payload: {from_stage_id: 90, to_stage_id: 90, from_stage_name: "Wont Do", to_stage_name: "Wont Do"},
              created_at: (($t - 3700) | todate) },
            { id: 7, board_id: 1, subject_id: 3, action: "task.created", actor_type: "service",
              payload: {}, created_at: (($t - 90000) | todate) } ] }' > "$TMP/fx-changelog.json"
printf '%s' '[{"id":11,"workflow_stage_id":83,"created_at":"2026-08-01T00:00:00+00:00","deleted_at":null}]' \
    > "$TMP/fx-onecards.json"
kb_api() {
    case "$2" in
        */preload.json) cat "$TMP/fx-preload.json" ;;
        */changelog.json*) cat "$TMP/fx-changelog.json" ;;
        */wip-breaches.json) printf '%s' "$FX_NO_BREACHES" ;;
        *) return 1 ;;
    esac
}
fetch_board_cards() { cat "$TMP/fx-onecards.json"; }
mkdir -p "$TMP/b1"
onb="$(_bs_one_board fx "Fixture board" "$CUT4" "$NOW4" "$TMP/b1")"
eq "the board reports no failure"                    "0" \
   "$(printf '%s' "$onb" | jq '.failures | length')"
eq "the Won't-Do move IS a resolution, with no env key for it" "1" \
   "$(printf '%s' "$onb" | jq '[.flow.resolutions[] | select(.stage_id == 90)] | .[0].count')"
eq "…and the swimlane-only move in that same stage is not" "1" \
   "$(printf '%s' "$onb" | jq '.flow.same_stage_moves')"
eq "the pullable column is classified from lane_type too" "true" \
   "$(printf '%s' "$onb" | jq '[.stock.columns[] | select(.stage_id == 83)] | .[0].pullable')"

echo "== _bs_one_board — a token path that is a folder is a failure line =="
mkdir -p "$TMP/fx-tokdir" "$TMP/b1d"
printf 'export KB_BOARD_ID=1\nexport KBCARD_TOKEN_FILE=%s\n' "$TMP/fx-tokdir" > "$HOME/.kanban-fxdir-board.env"
onbd="$(_bs_one_board fxdir "Folder token" "$CUT4" "$NOW4" "$TMP/b1d")"
eq "the report names the folder, as its only failure" \
   "token file unreadable: $TMP/fx-tokdir — this board contributes nothing to the report" \
   "$(printf '%s' "$onbd" | jq -r '.failures[]')"

echo "== _bs_one_board — an EMPTY class is a failure line, never a silent zero =="
# Nothing to derive from (a preload with no lane_type) and nothing to override with (an env
# with no KB_STAGE_* key at all). The counts that follow are all zero, and without this line
# they read exactly like a board where nothing happened.
cat > "$HOME/.kanban-fx2-board.env" <<ENVF
export KB_BOARD_ID=1
export KBCARD_TOKEN_FILE="$TMP/fx-token"
ENVF
jq -c '.data.workflows[0].stages |= map(del(.lane_type))' "$TMP/fx-preload.json" > "$TMP/fx-preload-nolane.json"
kb_api() {
    case "$2" in
        */preload.json) cat "$TMP/fx-preload-nolane.json" ;;
        */changelog.json*) cat "$TMP/fx-changelog.json" ;;
        */wip-breaches.json) printf '%s' "$FX_NO_BREACHES" ;;
        *) return 1 ;;
    esac
}
mkdir -p "$TMP/b2"
onb2="$(_bs_one_board fx2 "Unclassifiable board" "$CUT4" "$NOW4" "$TMP/b2")"
eq "an unclassifiable terminal set is named"         "true" \
   "$(has 'no TERMINAL stage could be classified' "$(printf '%s' "$onb2" | jq -r '.failures[]')")"
eq "…and so is an unclassifiable pullable set"       "true" \
   "$(has 'no PULLABLE stage could be classified' "$(printf '%s' "$onb2" | jq -r '.failures[]')")"
eq "…each naming the board env that could override it" "true" \
   "$(has '.kanban-fx2-board.env' "$(printf '%s' "$onb2" | jq -r '.failures[]')")"
eq "the zeros it warns about are really there"       "0" \
   "$(printf '%s' "$onb2" | jq '.flow.resolutions | length')"
# THE CONTROL: the board above differs from the healthy one ONLY in what it can classify — so
# the failure lines cannot be an artifact of the stub, the env file, or the fixture log.
eq "control: the healthy board carries neither line"  "false" \
   "$(has 'could be classified' "$(printf '%s' "$onb" | jq -r '.failures[]')")"

echo "== _bs_one_board — a board that DECLARES no token file is a failure line (card#7245) =="
# It used to fall through to ~/.kanban-dev-token, i.e. report on a board using a credential
# nobody chose for it. The host tier is unset for this case because that is the tier under
# test; the witness below restores it and the SAME env reports normally.
cat > "$HOME/.kanban-fx3-board.env" <<'ENVF'
export KB_BOARD_ID=1
ENVF
kb_api() {
    case "$2" in
        */preload.json) cat "$TMP/fx-preload.json" ;;
        */changelog.json*) cat "$TMP/fx-changelog.json" ;;
        */wip-breaches.json) printf '%s' "$FX_NO_BREACHES" ;;
        *) return 1 ;;
    esac
}
mkdir -p "$TMP/b3a"
onb3a="$(unset KB_HOST_TOKEN_FILE; _bs_one_board fx3 "Undeclared board" "$CUT4" "$NOW4" "$TMP/b3a" 2>/dev/null)"
eq "the missing declaration is on the board's own failure list" "true" \
   "$(has 'no KBCARD_TOKEN_FILE declared' "$(printf '%s' "$onb3a" | jq -r '.failures[]')")"
eq "…naming the board env to add the line to"        "true" \
   "$(has '.kanban-fx3-board.env' "$(printf '%s' "$onb3a" | jq -r '.failures[]')")"
eq "…and it never names ~/.kanban-dev-token"         "false" \
   "$(has '.kanban-dev-token' "$(printf '%s' "$onb3a" | jq -r '.failures[]')")"
# WITNESS: the same env under a host-declared token file reports with no such line, so the
# assertions above are about the DECLARATION and not about this fixture being broken.
mkdir -p "$TMP/b3b"
onb3b="$(KB_HOST_TOKEN_FILE="$TMP/fx-token" _bs_one_board fx3 "Undeclared board" "$CUT4" "$NOW4" "$TMP/b3b" 2>/dev/null)"
eq "control: a host-declared token file covers that same board" "false" \
   "$(has 'no KBCARD_TOKEN_FILE declared' "$(printf '%s' "$onb3b" | jq -r '.failures[]')")"

echo "== _bs_one_board — an unreadable changelog page reaches the report as a FLOOR line =="
# This is the surface bin/board-stats' header promise is kept on: "a number that is a floor
# rather than a total (a capped card read, a truncated changelog window) says so where it is
# printed." The silent-envelope path falsified it — the counts rendered with nothing beside
# them — so the leg asserts the ⚠ line, not just the `error` field _bs_window_rows returns.
# Same env, same preload, same cards as the healthy board above; ONLY the changelog body moves.
kb_api() {
    case "$2" in
        */preload.json) cat "$TMP/fx-preload.json" ;;
        */changelog.json*) printf '%s' '{"data":null}' ;;
        */wip-breaches.json) printf '%s' "$FX_NO_BREACHES" ;;
        *) return 1 ;;
    esac
}
mkdir -p "$TMP/b3"
onb3="$(_bs_one_board fx "Fixture board" "$CUT4" "$NOW4" "$TMP/b3")"
eq "the unreadable window is named on the board's own failure list" "true" \
   "$(has 'changelog window INCOMPLETE' "$(printf '%s' "$onb3" | jq -r '.failures[]')")"
eq "…saying the flow counts are a floor rather than a total" "true" \
   "$(has 'a floor, not a total' "$(printf '%s' "$onb3" | jq -r '.failures[]')")"
eq "…and the flow section is still rendered, not dropped" "false" \
   "$(printf '%s' "$onb3" | jq '.flow == null')"
eq "…carrying the page count that kept it renderable" "1" \
   "$(printf '%s' "$onb3" | jq '.flow.pages')"
# …and the completeness state the renderer reads, which is FAIL-CLOSED (card#7235). This arm is
# a DIFFERENT cause from the truncation the e2e block drives — an unreadable page, which sets
# no `truncated` at all — reaching the same single `error` channel, so it is the leg that says
# the state is derived from that channel rather than from the truncation flag beside it.
eq "…and the flow half is marked INCOMPLETE for the renderer" "false" \
   "$(printf '%s' "$onb3" | jq '.flow_complete')"
# The ⚠ must reach the TEXT a human reads, above the counts it qualifies — the JSON field
# alone is not where this report is consumed.
printf '%s' "$onb3" | jq -s --argjson now "$NOW4" '
    { generated_at: ($now | todate),
      since: {spec: "24h", cutoff: (($now - 86400) | todate), epoch: ($now - 86400)},
      partial: true, failed_boards: 1, readable_boards: 1, boards: . }' > "$TMP/doc-flowfail.json"
txtff="$(_bs_render_text "$TMP/doc-flowfail.json")"
eq "the floor line is printed above the flow counts" "true" \
   "$(has '⚠ changelog window INCOMPLETE' "$txtff")"
# THE CONTROL: the healthy board, same fixtures apart from a readable changelog, carries no
# such line — otherwise the ⚠ would be a decoration that fires on every run.
eq "control: a readable window carries no INCOMPLETE line" "false" \
   "$(has 'changelog window INCOMPLETE' "$(printf '%s' "$onb" | jq -r '.failures[]')")"
eq "control: …and its flow half is marked COMPLETE, so the flag is not stuck false" "true" \
   "$(printf '%s' "$onb" | jq '.flow_complete')"

# ===========================================================================
# card#10347 — the board's WIP configuration reaches the report. A WIP refusal (a 422 keyed
# `workflow_stage_id`, `swimlane_id` or `_action`) fires only on a CONJUNCTION — the board is
# `enforced`, the target carries a limit, and the target is already at it — and before this
# section no shipped tool printed any of the three, so a tenant handed that 422 could not tell
# whether it applied to their board at all. The legs below assert the three are read TOGETHER,
# that a field the host did not send is never printed as a value, and that an unreadable breach
# preview is a ⚠ line rather than an "at or over a limit now: none".
# ===========================================================================
echo "== _bs_wip_config — the mode, the limits and is_terminal, read out of the preload =="
cat > "$TMP/wip-preload.json" <<'PRE'
{"data":{"wip_enforcement":"enforced","workflows":[{"id":1,"stages":[
  {"id":84,"name":"In Progress","lane_type":"in_progress","position":2,"wip_limit":3,"is_terminal":false},
  {"id":83,"name":"Backlog","lane_type":"backlog_inventory","position":1,"wip_limit":null,"is_terminal":false},
  {"id":85,"name":"Done","lane_type":"done","position":3,"wip_limit":null,"is_terminal":true}]}],
  "swimlanes":[{"id":6,"name":"Team B","position":2,"wip_limit":null},
               {"id":5,"name":"Team A","position":1,"wip_limit":2}]}}
PRE
wcfg="$(_bs_wip_config "$(cat "$TMP/wip-preload.json")")"
eq "the enforcement mode is read"                   "enforced" "$(printf '%s' "$wcfg" | jq -r '.enforcement')"
eq "every field was reported by this host"          "[]"       "$(printf '%s' "$wcfg" | jq -c '.unreported')"
eq "stages are in board position order, with their limits" '[[83,null],[84,3],[85,null]]' \
   "$(printf '%s' "$wcfg" | jq -c '[.stages[] | [.stage_id, .wip_limit]]')"
eq "is_terminal keeps false DISTINCT from true"     '[false,false,true]' \
   "$(printf '%s' "$wcfg" | jq -c '[.stages[].is_terminal]')"
eq "swimlanes are in position order, with their limits" '[["Team A",2],["Team B",null]]' \
   "$(printf '%s' "$wcfg" | jq -c '[.swimlanes[] | [.swimlane, .wip_limit]]')"
eq "no breach preview is claimed before one is read" "null" "$(printf '%s' "$wcfg" | jq -c '.breaches')"
eq "an unusable body is null — the section is unavailable, not limit-free" "null" \
   "$(_bs_wip_config '<html>a proxy said hello</html>')"
eq "…and so is a JSON body with no .data object"    "null" "$(_bs_wip_config '{"data":null}')"

echo "== _bs_wip_config — a field the host did NOT send is named, never read as null =="
# An older host's preload carries none of these keys. `wip_limit: null` means "no limit", so
# reading an ABSENT key as null would print "none set" over a limit that may be refusing the
# tenant's moves right now — the exact misdirection the section exists to remove.
wold="$(_bs_wip_config "$(jq -c 'del(.data.wip_enforcement)
        | .data.workflows[0].stages |= map(del(.wip_limit, .is_terminal))
        | .data.swimlanes |= map(del(.wip_limit))' "$TMP/wip-preload.json")")"
eq "every absent field is named in unreported" \
   '["wip_enforcement","stage wip_limit","stage is_terminal","swimlane wip_limit"]' \
   "$(printf '%s' "$wold" | jq -c '.unreported')"
eq "a board with no swimlanes KEY names that too"   "true" \
   "$(_bs_wip_config "$(jq -c 'del(.data.swimlanes)' "$TMP/wip-preload.json")" | jq '.unreported | index("swimlanes") != null')"
# A field is reported only when EVERY row carries it: one stage missing it is still unknown.
eq "one stage without wip_limit leaves the field unreported" '["stage wip_limit"]' \
   "$(_bs_wip_config "$(jq -c '.data.workflows[0].stages[0] |= del(.wip_limit)' "$TMP/wip-preload.json")" | jq -c '.unreported')"

echo "== _bs_wip_breaches — the at/over-limit set, labelled; an unreadable preview is an ERROR =="
cat > "$TMP/wip-breaches.json" <<'BR'
{"data":{"columns":[{"stage_id":84,"name":"In Progress","count":3,"limit":3}],
         "swimlanes":[{"swimlane_id":5,"name":"Team A","count":2,"limit":2}],
         "cells":[{"stage_id":84,"swimlane_id":6,"count":4,"limit":2}]}}
BR
kb_api() { cat "$TMP/wip-breaches.json"; }
wbr="$(_bs_wip_breaches 1 "$wcfg" "$TMP/wbr.body")"
eq "a readable preview carries no error"            "null" "$(printf '%s' "$wbr" | jq -c '.error')"
eq "a column breach keeps the server's count/limit" '["In Progress",3,3]' \
   "$(printf '%s' "$wbr" | jq -c '.breaches.columns[0] | [.stage, .count, .limit]')"
eq "a CELL (ids only on the wire) is labelled from the preload's names" '["In Progress","Team B",4,2]' \
   "$(printf '%s' "$wbr" | jq -c '.breaches.cells[0] | [.stage, .swimlane, .count, .limit]')"
# Each unreadable arm is its own route, and each must reach `error` — a preview read as "no
# breaches" is how a tenant is told nothing is at its limit while one is refusing them.
kb_api() { KB_HTTP="404"; return 1; }
eq "a non-2xx answer names the status"              "the server ANSWERED HTTP 404" \
   "$(_bs_wip_breaches 1 "$wcfg" "$TMP/wbr.body" | jq -r '.error')"
kb_api() { KB_HTTP="000"; return "$KB_API_RC_TRANSPORT"; }
eq "a request that never completed names no status" "the request DID NOT COMPLETE — no answer was read" \
   "$(_bs_wip_breaches 1 "$wcfg" "$TMP/wbr.body" | jq -r '.error')"
for body in '<html>502</html>' '{"data":null}' '{"data":{"columns":[],"swimlanes":[]}}' '{"data":{"columns":[],"swimlanes":[],"cells":null}}' \
            '{"data":{"columns":[],"swimlanes":[],"cells":[]}}<html>502</html>' \
            '{"data":{"columns":[],"swimlanes":[],"cells":[]}}{"data":{"columns":[],"swimlanes":[],"cells":[]}}'; do
    kb_api() { printf '%s' "$body"; }
    eq "an unreadable 2xx is an error, not an empty preview: $body" "true" \
       "$(_bs_wip_breaches 1 "$wcfg" "$TMP/wbr.body" | jq '.breaches == null and (.error | test("not the shape"))')"
done
# CONTROL: the genuinely empty preview is a readable ZERO, not an error — otherwise the arms
# above would pass on a helper that refused everything.
kb_api() { printf '%s' '{"data":{"columns":[],"swimlanes":[],"cells":[]}}'; }
eq "control: an EMPTY preview is readable, with no error" '{"columns":[],"swimlanes":[],"cells":[]} null' \
   "$(_bs_wip_breaches 1 "$wcfg" "$TMP/wbr.body" | jq -c '.breaches, .error' | paste -sd' ')"

# A board-stats vendored beside a lib that predates kb_jq_one (v0.36.0) must say THAT, not blame
# the server: the call would answer rc 127 with no output, which the shape guard reads as a body
# it could not parse (card#9756's rule — a missing lib function is named, by definedness).
_BS_STALE_LIB_ERR="bin/_kb-board-lib.sh beside this board-stats has no kb_jq_one — the lib is older than this tool; re-vendor bin/_kb-board-lib.sh together with bin/board-stats"
kb_api() { printf '%s\n' "$2" >> "$TMP/wip-calls"; cat "$TMP/wip-breaches.json"; }
: > "$TMP/wip-calls"
wstale="$( unset -f kb_jq_one; _bs_wip_breaches 1 "$wcfg" "$TMP/wbr.body" )"
eq "a lib without kb_jq_one is named as the cause, never the server" "$_BS_STALE_LIB_ERR" \
   "$(printf '%s' "$wstale" | jq -r '.error')"
eq "…with no breach set claimed"                    "null" "$(printf '%s' "$wstale" | jq -c '.breaches')"
eq "…and no request issued for a body it cannot read" "0" "$(wc -l < "$TMP/wip-calls" | tr -d ' ')"

echo "== _bs_one_board + _bs_render_text — the wip section reaches the report =="
# _wip_render <board-object>: the text a human reads for that one board.
_wip_render() {
    printf '%s' "$1" | jq -s --argjson now "$NOW4" '
        { generated_at: ($now | todate),
          since: {spec: "24h", cutoff: (($now - 86400) | todate), epoch: ($now - 86400)},
          partial: false, failed_boards: 0, readable_boards: 1, boards: . }' > "$TMP/doc-wip.json"
    _bs_render_text "$TMP/doc-wip.json"
}
_wip_section() { printf '%s\n' "$1" | awk '/^  wip/{f=1} /^▸/{f=0} /^⚠ /{f=0} f'; }
# _wip_board <preload-file> <breaches-body|FAIL>: one _bs_one_board run over the fx env.
_wip_board() {
    WIP_PRE="$1" WIP_BR="$2"
    kb_api() {
        case "$2" in
            */preload.json) cat "$WIP_PRE" ;;
            */changelog.json*) cat "$TMP/fx-changelog.json" ;;
            */wip-breaches.json)
                printf '%s\n' "$2" >> "$TMP/wip-calls"
                if [[ "$WIP_BR" == FAIL ]]; then KB_HTTP="500"; return 1; fi
                printf '%s' "$WIP_BR" ;;
            *) return 1 ;;
        esac
    }
    mkdir -p "$TMP/bw"; : > "$TMP/wip-calls"
    _bs_one_board fx "Fixture board" "$CUT4" "$NOW4" "$TMP/bw"
}
wb="$(_wip_board "$TMP/wip-preload.json" "$(cat "$TMP/wip-breaches.json")")"
eq "a readable config + preview adds no failure line" "0" "$(printf '%s' "$wb" | jq '.failures | length')"
eq "the board object carries the wip section"       "enforced" "$(printf '%s' "$wb" | jq -r '.wip.enforcement')"
eq "…with the preview merged into it"               "3" \
   "$(printf '%s' "$wb" | jq '[.wip.breaches.columns, .wip.breaches.swimlanes, .wip.breaches.cells] | map(length) | add')"
wtxt="$(_wip_section "$(_wip_render "$wb")")"
eq "the text names the mode and what it means"      "true" "$(has 'enforced — a card newly entering a target at its limit is REFUSED' "$wtxt")"
eq "…the column limit"                              "true" "$(has "$(printf '      %-46s%5s' 'In Progress' 3)" "$wtxt")"
eq "…the swimlane limit"                            "true" "$(has "$(printf '      %-46s%5s' 'Team A' 2)" "$wtxt")"
eq "…and not a swimlane that has none"              "false" "$(has 'Team B  ' "$(printf '%s' "$wtxt" | command grep -v '×')")"
# Read as the row's LAST FIELD, not a padded literal: printf pads in BYTES and `×` is two of
# them, while the renderer pads in codepoints, so a printf-built needle is off by one here.
eq "…each at/over-limit dimension, count/limit"     "column In Progress=3/3 swimlane Team A=2/2 cell In Progress × Team B=4/2" \
   "$(printf '%s\n' "$wtxt" | awk '/^      (column|swimlane|cell) / { l = $0; sub(/^ +/, "", l); n = $NF; sub(/ +[^ ]+$/, "", l); printf "%s%s=%s", sep, l, n; sep = " " }')"
eq "…and is_terminal as the board declares it"      "true" "$(has 'is_terminal (board-declared): Done' "$wtxt")"
eq "a declaration that agrees with lane_type adds no divergence line" "false" "$(has 'differs from lane_type' "$wtxt")"

# The mode alone flips the meaning of every limit below it, so the ADVISORY render is asserted
# as its own arm rather than inferred from the enforced one.
jq -c '.data.wip_enforcement = "advisory"' "$TMP/wip-preload.json" > "$TMP/wip-preload-adv.json"
wadv="$(_wip_section "$(_wip_render "$(_wip_board "$TMP/wip-preload-adv.json" "$(cat "$TMP/wip-breaches.json")")")")"
eq "advisory mode says no WIP refusal fires"        "true" "$(has 'advisory — limits are displayed, never enforced; no WIP refusal fires on this board' "$wadv")"
eq "…and never claims enforcement"                  "false" "$(has 'REFUSED' "$wadv")"

# is_terminal is a DECLARE-only leg on the server (nothing backfills it), so where it disagrees
# with lane_type — which the [terminal] marker is derived from — that is printed, not hidden.
jq -c '.data.workflows[0].stages |= map(.is_terminal = false)' "$TMP/wip-preload.json" > "$TMP/wip-preload-div.json"
wdiv="$(_wip_section "$(_wip_render "$(_wip_board "$TMP/wip-preload-div.json" "$(cat "$TMP/wip-breaches.json")")")")"
eq "no declared terminal stage reads as none"       "true" "$(has 'is_terminal (board-declared): none' "$wdiv")"
eq "…and the disagreement with lane_type is printed" "true" "$(has 'differs from lane_type=done (Done)' "$wdiv")"

# ABSENT is not NONE, through the whole pipeline. CONTROL: the same preload with every limit
# present-and-null renders "none set" — so NOT REPORTED is driven by the key, not the value.
jq -c 'del(.data.wip_enforcement) | .data.workflows[0].stages |= map(del(.wip_limit, .is_terminal))
       | .data.swimlanes |= map(del(.wip_limit))' "$TMP/wip-preload.json" > "$TMP/wip-preload-old.json"
wold_t="$(_wip_section "$(_wip_render "$(_wip_board "$TMP/wip-preload-old.json" "$(cat "$TMP/wip-breaches.json")")")")"
eq "an unsent mode is NOT REPORTED, not a mode"     "true" "$(has 'NOT REPORTED by this host — whether a WIP refusal can fire here is unknown' "$wold_t")"
eq "unsent column limits are unknown, not none"     "true" "$(has 'column limits: NOT REPORTED by this host — unknown, not none' "$wold_t")"
eq "unsent swimlane limits are unknown, not none"   "true" "$(has 'swimlane limits: NOT REPORTED by this host — unknown, not none' "$wold_t")"
eq "unsent is_terminal is NOT REPORTED"             "true" "$(has 'is_terminal: NOT REPORTED by this host' "$wold_t")"
eq "…and nothing in that section says none set"     "false" "$(has 'none set' "$wold_t")"
jq -c '.data.workflows[0].stages |= map(.wip_limit = null) | .data.swimlanes |= map(.wip_limit = null)' \
    "$TMP/wip-preload.json" > "$TMP/wip-preload-nolimit.json"
wnone="$(_wip_section "$(_wip_render "$(_wip_board "$TMP/wip-preload-nolimit.json" "$(cat "$TMP/wip-breaches.json")")")")"
eq "control: limits present-and-null ARE none set"  "true true" \
   "$(has 'column limits: none set' "$wnone") $(has 'swimlane limits: none set' "$wnone")"
eq "control: …and say nothing about NOT REPORTED"   "false" "$(has 'NOT REPORTED' "$wnone")"

# NO STAGE LIST is not NO LIMITS. A preload whose `.data.workflows` is absent, or whose workflows
# carry no `stages` key, reported no stage at all — so neither column limits nor is_terminal can
# be "none", and `stages` is named in `.wip.unreported`.
for shape in 'del(.data.workflows)' '.data.workflows |= map(del(.stages))'; do
    jq -c "$shape" "$TMP/wip-preload.json" > "$TMP/wip-preload-nost.json"
    eq "no stage list is named unreported: $shape"   "true" \
       "$(_bs_wip_config "$(cat "$TMP/wip-preload-nost.json")" | jq '.unreported | index("stages") != null')"
    wnostb="$(_wip_board "$TMP/wip-preload-nost.json" "$FX_NO_BREACHES")"
    # The preload WAS read — the wip section below renders out of it — so the ⚠ names the
    # missing stage list, never a failed read or a missing wip section.
    eq "…the ⚠ names the absent stage list: $shape"  "1" \
       "$(printf '%s' "$wnostb" | jq '[.failures[] | select(test("the preload carried no stage list") and test("lane_type classification below has nothing to derive from"))] | length')"
    eq "…and never calls the read failed or the wip section missing: $shape" "0" \
       "$(printf '%s' "$wnostb" | jq '[.failures[] | select(test("preload read failed") or test("wip section is missing"))] | length')"
    wnost="$(_wip_section "$(_wip_render "$wnostb")")"
    eq "…column limits are NOT REPORTED: $shape"     "true" "$(has 'column limits: NOT REPORTED by this host — unknown, not none' "$wnost")"
    eq "…is_terminal is NOT REPORTED: $shape"        "true" "$(has 'is_terminal: NOT REPORTED by this host' "$wnost")"
    eq "…and nothing says none for them: $shape"     "false false" \
       "$(has 'column limits: none set' "$wnost") $(has 'is_terminal (board-declared): none' "$wnost")"
done
eq "control: a preload WITH stages leaves stages reported" "false" \
   "$(_bs_wip_config "$(cat "$TMP/wip-preload.json")" | jq '.unreported | index("stages") != null')"

# An unreadable preview is a ⚠ on the board's own failure list, and the section says it could
# not answer — "at or over a limit now: none" would tell a refused tenant nothing is at a limit.
wfail="$(_wip_board "$TMP/wip-preload.json" FAIL)"
eq "an unreadable preview is a failure line"        "true" \
   "$(has 'WIP breach preview unavailable (the server ANSWERED HTTP 500)' "$(printf '%s' "$wfail" | jq -r '.failures[]')")"
wfail_t="$(_wip_section "$(_wip_render "$wfail")")"
eq "…the section says UNAVAILABLE"                  "true" "$(has 'at or over a limit now: UNAVAILABLE' "$wfail_t")"
eq "…and never says none"                           "false" "$(has 'at or over a limit now: none' "$wfail_t")"
eq "…while the configuration it DID read still renders" "true" "$(has 'enforced — a card newly entering' "$wfail_t")"
wempty_t="$(_wip_section "$(_wip_render "$(_wip_board "$TMP/wip-preload.json" "$FX_NO_BREACHES")")")"
eq "control: a readable EMPTY preview says none"    "true" "$(has 'at or over a limit now: none' "$wempty_t")"

# A host that sends no `wip_enforcement` predates the WIP API, so it has no breach preview to
# read either: the GET is skipped and the line says NOT REPORTED, with no ⚠ and no partial —
# a 404 from an endpoint the host never had is not a failed read of this board.
jq -c 'del(.data.wip_enforcement)' "$TMP/wip-preload.json" > "$TMP/wip-preload-nomode.json"
wnomode="$(_wip_board "$TMP/wip-preload-nomode.json" FAIL)"
eq "an unsent mode issues no breach request"        "0" "$(wc -l < "$TMP/wip-calls" | tr -d ' ')"
eq "…adds no failure line"                          "0" "$(printf '%s' "$wnomode" | jq '.failures | length')"
wnomode_t="$(_wip_section "$(_wip_render "$wnomode")")"
eq "…and the at/over line is NOT REPORTED"          "true" "$(has 'at or over a limit now: NOT REPORTED' "$wnomode_t")"
eq "…never UNAVAILABLE"                             "false" "$(has 'at or over a limit now: UNAVAILABLE' "$wnomode_t")"

# An unusable preload is ONE ⚠ naming both consequences, and no breach preview is requested
# for a section that has nothing to qualify.
printf '%s' '<html>a proxy said hello</html>' > "$TMP/wip-preload-bad.json"
wbad="$(_wip_board "$TMP/wip-preload-bad.json" "$(cat "$TMP/wip-breaches.json")")"
eq "an unusable preload leaves the section null"    "null" "$(printf '%s' "$wbad" | jq -c '.wip')"
eq "…the one preload ⚠ says the wip section is missing" "1" \
   "$(printf '%s' "$wbad" | jq '[.failures[] | select(test("preload read failed") and test("wip section is missing"))] | length')"
eq "…no breach preview was requested"               "0" "$(wc -l < "$TMP/wip-calls" | tr -d ' ')"
eq "…and the text says UNAVAILABLE"                 "true" \
   "$(has 'wip: UNAVAILABLE — see the ⚠ line(s) above' "$(_wip_render "$wbad")")"
eq "control: a readable preload DID request the preview" "1" \
   "$(_wip_board "$TMP/wip-preload.json" "$FX_NO_BREACHES" > /dev/null; wc -l < "$TMP/wip-calls" | tr -d ' ')"

# ---------------------------------------------------------------------------
echo "== _bs_render_text — the text renders what the JSON carries =="
printf '%s' "$obj" | jq -s --argjson now "$NOW2" '
    { generated_at: ($now | todate),
      since: {spec: "24h", cutoff: (($now - 86400) | todate), epoch: ($now - 86400)},
      partial: false, failed_boards: 0, readable_boards: 1, boards: . }' > "$TMP/doc.json"
txt="$(_bs_render_text "$TMP/doc.json")"
eq "the wash is rendered as a WASH row"       "true" "$(has '[WASH]' "$txt")"
eq "the resolutions are labelled per destination" "true" \
   "$(has 'resolutions, per destination stage' "$txt")"
eq "…and both destinations appear"            "true" \
   "$(has 'Shipped to dev' "$txt")"
eq "the human/service split reaches the text" "true" "$(has 'human 1 · service 2' "$txt")"
eq "the stock section names the oldest pullable card" "true" "$(has '(#12)' "$txt")"
# A window the LOG could not fill must say so where the counts are read, not only in the JSON:
# the counts themselves are indistinguishable from a quiet board.
jq '.boards[0].flow.data_available_from = "2026-07-01T00:00:00Z" | .boards[0].flow.truncated = true' \
    "$TMP/doc.json" > "$TMP/doc-short.json"
txtshort="$(_bs_render_text "$TMP/doc-short.json")"
eq "a log that ran out inside the window says so in the text" "true" \
   "$(has 'the changelog reaches back only to 2026-07-01T00:00:00Z' "$txtshort")"
eq "…and the flow heading is marked truncated"     "true" \
   "$(has 'WINDOW TRUNCATED' "$txtshort")"
eq "control: the untruncated report carries neither" "false" \
   "$(has 'reaches back only to' "$txt")"

echo "== _bs_render_text — a failed board is NAMED, never omitted =="
jq -n '{ generated_at: "2026-08-12T00:00:00Z",
         since: {spec:"24h", cutoff:"2026-08-11T00:00:00Z", epoch: 0},
         partial: true, failed_boards: 1, readable_boards: 0,
         boards: [ {board:"gone", label:"Gone board", board_id:null, stock:null, flow:null,
                    failures:["board env not readable: /nope — this board contributes nothing to the report"]} ] }' \
    > "$TMP/doc-fail.json"
txt2="$(_bs_render_text "$TMP/doc-fail.json")"
eq "the failed board still has a heading"   "true" "$(has 'Gone board' "$txt2")"
eq "its failure is printed"                 "true" "$(has 'board env not readable' "$txt2")"
eq "its stock section says UNAVAILABLE"     "true" "$(has 'stock: UNAVAILABLE' "$txt2")"
eq "its flow section says UNAVAILABLE"      "true" "$(has 'flow: UNAVAILABLE' "$txt2")"
eq "the report ends with a PARTIAL line"    "true" "$(has 'PARTIAL REPORT' "$txt2")"
# The control for the leg above: a healthy document must NOT carry that trailer, or "partial"
# would be a decoration that fires on every run.
eq "control: a healthy report carries no PARTIAL line" "false" "$(has 'PARTIAL REPORT' "$txt")"

# ===========================================================================
# card#7228 — THE STOCK NUMBERS THEMSELVES carry the floor marker on a partial
# read. The SECOND member of the class card#6365 closed for board-snapshot
# (docs/CONSOLIDATION-PLAN.md § the read-outcome entry).
#
# board-stats accepts fetch_board_cards' rc 3 (page cap) and rc 4 (short read)
# and RENDERS the partial array on purpose — that is what those two rcs are for.
# It said so on one ⚠ line and then printed NINE bare numbers per board under it
# (eight columns plus the total, measured on all three boards on this box). A
# number survives being quoted out of its line and the ⚠ does not, which is the
# whole argument card#6365 closed board-snapshot on.
#
# WHY THESE LEGS RUN THE BIN AS A PROCESS. The state they turn on is produced by
# the real paginator's own census — not by anything this file could fake at the
# function seam — and what it must change is the TEXT a human reads. Asserting on
# the sourced functions would exercise neither end. The curl stand-in is the same
# one board-snapshot-selftest drives.
# ===========================================================================
echo "== board-stats(1) — a partial card read floors every stock number (card#7228) =="
# shellcheck source=tests/_kb-api-stub.sh
source "$HERE/_kb-api-stub.sh"
kb_stub_scrub_env
kb_stub_board_config e2e 7 \
    'export KB_STAGE_BACKLOG=83' \
    'export KB_STAGE_SHIPPED_TO_DEV=89'
kb_stub_install

# One preload naming three stages, with the two lane_types the classification derives
# from, so no "could not be classified" line joins the failure list and the only ⚠ under
# test is the card read's. It carries the WIP configuration a current host sends (card#10347)
# — mode, one column limit, one swimlane limit, is_terminal — so the wip section renders
# populated rather than as NOT REPORTED, and the breach preview answers readable-and-empty so
# it adds no ⚠ of its own either.
KB_STUB_PRELOAD="$(jq -cn '{data:{wip_enforcement:"enforced",workflows:[{stages:[
    {id:83,name:"Backlog",position:1,lane_type:"backlog_inventory",wip_limit:null,is_terminal:false},
    {id:84,name:"In Progress",position:2,lane_type:null,wip_limit:2,is_terminal:false},
    {id:89,name:"Shipped to dev",position:3,lane_type:"done",wip_limit:null,is_terminal:true}]}],
  swimlanes:[{id:5,name:"Team A",position:1,wip_limit:1}]}}')"
KB_STUB_BREACHES='{"data":{"columns":[],"swimlanes":[],"cells":[]}}'
# THE SAME three cards under two different `meta` blocks: `complete` declares the total it
# delivered (rc 0), `short` declares five (rc 4 — the census sees sum_n < total). Same rows,
# so the two renders differ ONLY by what this change adds, which is what makes the
# strip-the-marker control below an equality rather than a resemblance.
_E2E_ROWS='[{"id":11,"workflow_stage_id":83,"created_at":"2026-01-02T00:00:00+00:00","deleted_at":null},
            {"id":12,"workflow_stage_id":84,"created_at":"2026-01-03T00:00:00+00:00","deleted_at":null},
            {"id":13,"workflow_stage_id":89,"created_at":"2026-01-04T00:00:00+00:00","deleted_at":null}]'
KB_STUB_CARDS_OK="$(jq -cn --argjson d "$_E2E_ROWS" '{data:$d,meta:{total:3,last_page:1}}')"
KB_STUB_CARDS_SHORT="$(jq -cn --argjson d "$_E2E_ROWS" '{data:$d,meta:{total:5,last_page:1}}')"
# A FULL page (the paginator's own limit=200) plus a page cap of 1 is the only way to reach
# rc 3 — see fetch_board_cards' rc table. 200 rows in one column, so the cap scenario's own
# numbers are distinct from the short one's. Ids DESCEND, as the server's do: the walk needs a
# valid cursor off this page to even REACH the cap, since it now confirms past it rather than
# stopping outright (card#10626 review round 2). Card #101 (the lowest id, last delivered) is
# given an earlier created_at than the other 199, so "the oldest card" is a real timestamp
# comparison rather than a tie the sort breaks by array order — the id-descending order this
# fixture now needs would otherwise silently flip which card the oldest-card assertion below
# expects.
KB_STUB_CARDS_FULL="$(jq -cn '{data:[range(300;100;-1)|{id:.,workflow_stage_id:83,
                                created_at:(if . == 101 then "2026-01-01T00:00:00+00:00" else "2026-01-02T00:00:00+00:00" end),
                                deleted_at:null}],
                               meta:{total:400,last_page:2}}')"
# One changelog page holding two rows INSIDE the 24h window and one that PRECEDES it. The last
# row is what closes the window: the pager stops on a page whose oldest row is older than the
# cutoff, so without it the log would read as ending inside the window and the flow half would
# contribute a ⚠ of its own to the failure list under test. The two in-window rows are a
# resolution (83 -> 89, non-terminal -> terminal) and a WASH (89 -> 83, back out of a terminal
# stage): the wash is here because `.flow.washes` was empty in every window fixture, so the
# washes render arm never ran and the floor marker on it was a check that could not fail.
KB_STUB_CHANGELOG="$(jq -cn '{data:[
  {id:10,board_id:7,subject_id:3,action:"task.moved",actor_type:"service",
   payload:{from_stage_id:89,to_stage_id:83,from_stage_name:"Shipped to dev",to_stage_name:"Backlog"},
   created_at:((now - 1800)|todate)},
  {id:9,board_id:7,subject_id:1,action:"task.moved",actor_type:"service",
   payload:{from_stage_id:83,to_stage_id:89,from_stage_name:"Backlog",to_stage_name:"Shipped to dev"},
   created_at:((now - 3600)|todate)},
  {id:8,board_id:7,subject_id:2,action:"task.created",actor_type:"human",
   payload:{},created_at:((now - 259200)|todate)}]}')"
# THE SAME rows minus the one that PRECEDES the cutoff. That row is what closes the
# window — the pager stops on a page whose oldest row is older than the cutoff — so without it
# the page is short with its oldest row still INSIDE the window, which is `the log ran out
# before the window did`: truncated, `data_available_from` set, and an `error` that makes
# _bs_one_board floor the flow half (card#7235). It contributes NO counts either way, since a
# row before the cutoff is filtered out of the complete fixture too — which is what lets the
# floored render be compared to the complete one as an EQUALITY below.
KB_STUB_CHANGELOG_SHORT="$(jq -cn '{data:[
  {id:10,board_id:7,subject_id:3,action:"task.moved",actor_type:"service",
   payload:{from_stage_id:89,to_stage_id:83,from_stage_name:"Shipped to dev",to_stage_name:"Backlog"},
   created_at:((now - 1800)|todate)},
  {id:9,board_id:7,subject_id:1,action:"task.moved",actor_type:"service",
   payload:{from_stage_id:83,to_stage_id:89,from_stage_name:"Backlog",to_stage_name:"Shipped to dev"},
   created_at:((now - 3600)|todate)}]}')"
# The same pair with NO move at all: the transitions and resolutions lists come out EMPTY, so
# the render reaches the arm that prints a word instead of a number. A zero is a quantity too,
# and `none in window` is the one claim in this section the marker cannot reach.
KB_STUB_CHANGELOG_NOMOVE="$(jq -cn '{data:[
  {id:9,board_id:7,subject_id:1,action:"task.created",actor_type:"human",
   payload:{},created_at:((now - 3600)|todate)},
  {id:8,board_id:7,subject_id:2,action:"task.created",actor_type:"human",
   payload:{},created_at:((now - 259200)|todate)}]}')"
KB_STUB_CHANGELOG_NOMOVE_SHORT="$(jq -cn '{data:[
  {id:9,board_id:7,subject_id:1,action:"task.created",actor_type:"human",
   payload:{},created_at:((now - 3600)|todate)}]}')"
export KB_STUB_PRELOAD KB_STUB_BREACHES KB_STUB_CARDS_OK KB_STUB_CARDS_SHORT KB_STUB_CARDS_FULL KB_STUB_CHANGELOG
export KB_STUB_CHANGELOG_SHORT KB_STUB_CHANGELOG_NOMOVE KB_STUB_CHANGELOG_NOMOVE_SHORT
# ONE route table for both e2e blocks. The changelog arm switches on KB_STUB_WINDOW, which
# `stats` — the ONLY caller that reaches this table, since every other invocation of the bin in
# this file is refused by the argument parser before a request is issued — exports on EVERY
# call, defaulting to `complete`. So the card#7228 legs above select the complete fixture they
# were written against by that default, not by leaving the variable unset, and the case below
# reads the variable directly: a `:-` fallback here would be a second declaration of the same
# default guarding a state no caller can produce.
kb_stub_route() {
    local url="$2"
    case "$url" in
        */preload.json*)   printf '200\n%s\n' "$KB_STUB_PRELOAD" ;;
        */wip-breaches.json*) printf '200\n%s\n' "$KB_STUB_BREACHES" ;;
        */changelog.json*)
            case "$KB_STUB_WINDOW" in
                short)        printf '200\n%s\n' "$KB_STUB_CHANGELOG_SHORT" ;;
                nomove)       printf '200\n%s\n' "$KB_STUB_CHANGELOG_NOMOVE" ;;
                nomove-short) printf '200\n%s\n' "$KB_STUB_CHANGELOG_NOMOVE_SHORT" ;;
                *)            printf '200\n%s\n' "$KB_STUB_CHANGELOG" ;;
            esac ;;
        *tasks/search.json*)
            case "$KB_STUB_SCENARIO" in
                complete) printf '200\n%s\n' "$KB_STUB_CARDS_OK" ;;
                short)    printf '200\n%s\n' "$KB_STUB_CARDS_SHORT" ;;
                # The confirming request past the cap (card#10626 review round 2) must answer
                # NON-EMPTY, below the first page's cursor, or the cap violation this scenario
                # exists to exercise never fires.
                cap)      if [[ "$url" == *id%3C* ]]; then
                              printf '200\n%s\n' '{"data":[{"id":100,"workflow_stage_id":83,"created_at":"2026-01-02T00:00:00+00:00","deleted_at":null}]}'
                          else
                              printf '200\n%s\n' "$KB_STUB_CARDS_FULL"
                          fi ;;
            esac ;;
    esac
}
export -f kb_stub_route

# stats <scenario> [format] [card-page-cap] [window] — the bin's STDOUT, its rc in $STATS_RC.
# <scenario> selects the CARD read, <window> the CHANGELOG read; the two are independent
# because the two sections are, and asserting that independence is a leg of card#7235.
STATS_RC=0
stats() {
    export KB_STUB_SCENARIO="$1" BOARD_STATS_CARD_PAGE_CAP="${3:-25}" KB_STUB_WINDOW="${4:-complete}"
    kb_stub_reset
    local out; out="$(bash "$BIN" --board e2e --format "${2:-text}" 2>/dev/null)"; STATS_RC=$?
    printf '%s' "$out"
}
# The report stamps the wall clock twice (generated_at, the window cutoff) and ages the
# oldest pullable card against it, so an EQUALITY over the render has to hold the clock
# still. Each clock-derived field is replaced by a placeholder rather than deleted, so a
# field that moved or vanished still reds — and the age's marker is kept OUTSIDE the
# placeholder, because whether it carries one is exactly what is under test.
#
# ⛔ THE MARKER IS GROUPED BEFORE IT IS MADE OPTIONAL — `(≥)?`, never `(≥?)`. `≥` is three
# bytes, and under a C/POSIX locale sed matches BYTES: `?` then binds to the last byte alone,
# so the group stops being able to match empty and the UNMARKED age is left un-normalized.
# Measured both ways: `oldest 254.1d` normalizes under en_US.UTF-8 and does NOT under LC_ALL=C.
# That is a different mechanism from the bracket-RANGE widening tests/locale-range-guard-selftest.sh
# watches (sed does not widen; it stops decoding), which is why that file's scan does not reach
# this line. The behaviour case below pins both locales so the byte spelling cannot come back.
_declock() { sed -E 's/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z/<TS>/g;
                     s/oldest (≥)?[0-9]+(\.[0-9]+)?d/oldest \1<AGE>d/g'; }

echo "== _declock normalizes the age under BOTH locales (the render equalities depend on it) =="
# The two full-render equalities below compare a declocked report against a literal. Under a
# C locale a `_declock` that silently stopped normalizing left the real age in the actual side
# and reported it as a report DIFFERENCE — a red naming board-stats for a defect in this file.
#
# ⚠ A SUBSHELL, not a `LC_ALL=C _declock` prefix: bash keeps a variable assignment that
# prefixes a FUNCTION call in the calling shell afterwards, so that spelling would silently
# re-locale every check below this point.
_declock_under() { ( export LC_ALL="$1"; printf '%s' "$2" | _declock ); }
# THE PROBE IS THE DEFECT ITSELF, which is what stops either half passing vacuously: the OLD
# byte-spelling `(≥?)` leaves a bare age alone exactly when sed is matching bytes. So the same
# one-liner establishes the C baseline is honest AND finds a locale that really decodes — no
# separate `locale -a` existence check, whose failure mode is not measured here.
_bytes_not_decoded() { ( export LC_ALL="$1"; printf 'oldest 7d' \
    | sed -E 's/oldest (≥?)[0-9]+(\.[0-9]+)?d/HIT/' ) ; }
if [[ "$(_bytes_not_decoded C)" == HIT ]]; then
    bad "LC_ALL=C decoded ≥ as one character — the C-locale baseline is not what it claims, so the case below proves nothing"
else
    ok "LC_ALL=C matches BYTES: the old (≥?) spelling does NOT normalize a bare age (baseline honest)"
fi
_DECLOCK_LOCALES=(C)
_UTF8=""
for _cand in en_US.UTF-8 en_US.utf8 C.UTF-8 C.utf8; do
    if [[ "$(_bytes_not_decoded "$_cand")" == HIT ]]; then _UTF8="$_cand"; break; fi
done
if [[ -n "$_UTF8" ]]; then
    _DECLOCK_LOCALES+=("$_UTF8")
    ok "a multibyte-DECODING locale is present ($_UTF8) — the UTF-8 half is really exercised"
else
    printf '  SKIP  no multibyte-decoding locale on this box — the UTF-8 half of the case\n' >&2
    printf '        below is NOT RUN. `locale -a` offers: %s\n' \
        "$(locale -a 2>/dev/null | tr '\n' ' ' | head -c 200)" >&2
fi
for _loc in "${_DECLOCK_LOCALES[@]}"; do
    eq "LC_ALL=$_loc: an UNMARKED age normalizes"  "oldest <AGE>d (#11)" \
       "$(_declock_under "$_loc" 'oldest 254.1d (#11)')"
    # The marked spelling passed even with the defective pattern, so on its own it proves
    # nothing — it is here as the control that the marker still survives the fix.
    eq "LC_ALL=$_loc: CONTROL a MARKED age keeps its marker" "oldest ≥<AGE>d (#11)" \
       "$(_declock_under "$_loc" 'oldest ≥254.1d (#11)')"
done
# The stock section only: the ⚠ lines sit above it and the flow counts below, and a marker
# in one says nothing about the other.
_stock_section() { printf '%s\n' "$1" | awk '/^  stock/{f=1} /^  flow/{f=0} f'; }
# _stock_count <render> <single-word column label> — that row's NUMBER, read as a field
# rather than matched inside a spacing literal: the count is right-padded into a fixed
# column, so a literal needle would encode the padding and red on the marker taking one of
# its cells (which is the point — the marker occupies a cell instead of adding one).
_stock_count() { _stock_section "$1" | awk -v k="$2" '$1 == k {print $2}'; }
# _bare_digits <stock-section> <board-object> — the digits still standing in the stock
# section after every FLOORED number and every identifier THE DOCUMENT ITSELF names is
# removed. The identifier set is derived from the board object — the column labels (which
# are a bare "stage <id>" on a column the preload never named) and the oldest-card ids — so
# a NEW number added to this section is in the population the day it is written rather than
# when someone remembers this rule. The id token is `#<id>` and NOT the `(#<id>)` the render
# happens to wrap it in: this predicate asks whether a NUMBER is unaccounted for, so encoding
# the render punctuation would make it red on any rewording of the text AROUND the id — which
# it did, the day the id gained its own qualifier. Empty means every number carries its marker.
_bare_digits() {
    local sect="$1" doc="$2" tok
    sect="$(printf '%s' "$sect" | sed -E 's/≥[0-9]+(\.[0-9]+)?//g')"
    while IFS= read -r tok; do
        [[ -n "$tok" ]] && sect="${sect//"$tok"/}"
    done < <(printf '%s' "$doc" | jq -r '
        ([ .stock.columns[].stage,
           (.stock.columns[] | select(.oldest_card != null) | "#\(.oldest_card.id)") ] | .[])')
    printf '%s' "$sect" | tr -cd '0-9'
}

# --- CONTROL FIRST: a COMPLETE read renders exactly as it always did --------
# An equality over the whole report, not a substring: a fix that marked every report
# incomplete would be worse than the defect this closes, and only an exact comparison can
# see that. The three clock-derived fields are placeholders (see _declock).
okout="$(stats complete)"
okexpect="── Board stats ── stock from the card snapshot · flow from the changelog ──
window: 24h — flow counts events at or after <TS> · generated <TS>

▸ e2e  [e2e · board 7]
  stock — a state question, read from the card snapshot
    Backlog                      1   oldest <AGE>d (#11)   [pullable]
    In Progress                  1
    Shipped to dev               1   [terminal]
    total                        3
  flow — a rate question, read from the changelog
    created                      0
    moved                        2   human 0 · service 2
    same-stage moves             0   swimlane-only; not transitions, not resolutions
    transitions:
      Backlog -> Shipped to dev                         1   human 0 · service 1   [resolution]
      Shipped to dev -> Backlog                         1   human 0 · service 1   [WASH]
    resolutions, per destination stage (never collapsed into one number):
      Shipped to dev                                    1   human 0 · service 1
    washes (terminal -> non-terminal; reported, NOT netted against the resolutions above):
      Shipped to dev -> Backlog                         1
  wip — the board configuration, read from the preload: a WIP refusal needs enforced mode AND a limit AND a target already at it
    enforcement             enforced — a card newly entering a target at its limit is REFUSED
    column limits:
      In Progress                                       2
    swimlane limits (in-progress cards per row):
      Team A                                            1
    cell limits: no read route returns them — a cell at or over its limit is listed below
    at or over a limit now: none
    is_terminal (board-declared): Shipped to dev"
eq "CONTROL rc 0: the complete-read report is byte-identical" "$okexpect" "$(printf '%s' "$okout" | _declock)"
eq "CONTROL rc 0: exits 0"                                    "0" "$STATS_RC"
eq "CONTROL rc 0: no floor marker anywhere in the report"     "false" "$(has '≥' "$okout")"

# --- positive 1: the short read (rc 4) --------------------------------------
shortout="$(stats short)"
# Read off THIS run, before the json one below moves $STATS_RC: a partial read is a finding
# in the report, not a broken instrument, and the exit status is where that is stated.
eq "rc 4: fail-soft — the report still exits 0"     "0" "$STATS_RC"
shortjs="$(stats short json)"
eq "rc 4: the ⚠ line still names the read INCOMPLETE and the rc" "true" \
   "$(has 'card snapshot INCOMPLETE (fetch rc=4)' "$shortout")"
eq "rc 4: a column count carries the marker"        "≥1" "$(_stock_count "$shortout" Backlog)"
eq "rc 4: the TOTAL carries it too"                 "≥3" "$(_stock_count "$shortout" total)"
eq "rc 4: the oldest-card AGE carries it"           "true" "$(has 'oldest ≥' "$shortout")"
# The card ID beside that age is the section's one NON-number, and a bare `(#11)` is an
# ATTRIBUTION — "the oldest Backlog card is #11" — asserted off a read this tool has just
# declared incomplete: by the same premise that floors the age, the card that is actually
# oldest can be one the read never delivered, and it has a DIFFERENT id. `≥` says nothing
# about an identity, so the id names the population it is the oldest OF instead, and it does
# so IN PLACE for the reason the markers exist at all — the ⚠ line does not survive the value
# being quoted out of it.
eq "rc 4: the oldest-card ID names the population it is the oldest OF" "true" \
   "$(has '(#11 among the cards read)' "$shortout")"
# The complete render of the SAME rows is the control for both: same fields, no markers.
eq "CONTROL rc 0: the same two numbers are bare"    "1 3" \
   "$(_stock_count "$okout" Backlog) $(_stock_count "$okout" total)"
# …and the same control for the id qualifier: on a WHOLE read the attribution is true as
# written, so the qualifier must be absent — a renderer that appended it unconditionally
# would satisfy the positive above while telling every operator their complete read is not.
eq "CONTROL rc 0: the id is bare on a complete read" "true"  "$(has '(#11)' "$okout")"
eq "CONTROL rc 0: …and carries no qualifier at all"  "false" "$(has 'among the cards read' "$okout")"

# The DENOMINATOR for "every stock number", re-derived from the document on every run
# rather than written down: one per column, one total, and one age per pullable column
# that holds a card.
want="$(printf '%s' "$shortjs" | jq '(.boards[0].stock.columns | length) + 1
        + ([.boards[0].stock.columns[] | select(.oldest_card != null)] | length)')"
# Counted with grep -o, not `tr -cd`: tr works on BYTES, and `≥` is three of them — two of
# which also occur inside the section's own em-dash, so a byte counter reads a marker that
# is not there.
got="$(_stock_section "$shortout" | command grep -o '≥' | command grep -c . || true)"
eq "rc 4: the marker count equals the numbers the document says are printed" "$want" "$got"
# …and the total statement the count alone cannot make: NOTHING numeric is left bare.
eq "rc 4: no bare digit survives in the stock section" "" \
   "$(_bare_digits "$(_stock_section "$shortout")" "$(printf '%s' "$shortjs" | jq -c '.boards[0]')")"
# CONTROL for that predicate — it must be able to fail. The rc-0 render is the same section
# with the same identifiers and no markers, i.e. exactly the pre-fix shape.
eq "CONTROL: the same predicate FINDS the bare numbers in a complete render" "true" \
   "$([[ -n "$(_bare_digits "$(_stock_section "$okout")" \
        "$(stats complete json | jq -c '.boards[0]')")" ]] && echo true || echo false)"

# CONTROL: the marker is the ONLY thing the partial render adds. Drop the two lines the tool
# already printed before this change, undo the marker, and what is left must equal the
# complete render BYTE FOR BYTE — same rows, same counts, same ages, same COLUMNS. A marker
# that moved a number, or that pushed a padded column out of alignment, does not survive it.
#
# Undoing it takes the section's two number KINDS plus the id qualifier, which is the same
# denominator _bare_digits derives: a count sits in a right-padded column, so its marker took
# a cell that must be given back as a space; the queue age is inline, so its marker is simply
# removed; and the id qualifier is inline text that is dropped whole.
eq "CONTROL rc 4: stripped of its floor annotations, the partial render IS the complete one" \
   "$(printf '%s' "$okout" | _declock)" \
   "$(printf '%s' "$shortout" | _declock | command grep -v 'card snapshot INCOMPLETE' \
      | command grep -v 'PARTIAL REPORT' \
      | sed -E 's/ among the cards read//g; s/oldest ≥/oldest /g; s/≥/ /g')"

# --- positive 2: the page cap (rc 3) ----------------------------------------
capout="$(stats cap text 1)"
eq "rc 3: fail-soft — the report still exits 0"     "0" "$STATS_RC"
capjs="$(stats cap json 1)"
eq "rc 3: the ⚠ line names the page cap's rc"       "true" \
   "$(has 'card snapshot INCOMPLETE (fetch rc=3)' "$capout")"
eq "rc 3: the column count carries the marker"      "≥200" "$(_stock_count "$capout" Backlog)"
eq "rc 3: the TOTAL carries it too"                 "≥200" "$(_stock_count "$capout" total)"
eq "rc 3: no bare digit survives in the stock section" "" \
   "$(_bare_digits "$(_stock_section "$capout")" "$(printf '%s' "$capjs" | jq -c '.boards[0]')")"
# The id qualifier is driven off the same single derived state as the markers, but this is the
# OTHER arm that reaches it, and `_bare_digits` cannot see the difference (it removes the id
# token either way) — so the qualifier is asserted here in its own right.
eq "rc 3: the oldest-card ID is qualified on this arm too" "true" \
   "$(has '(#101 among the cards read)' "$capout")"

# --- the JSON surface is DELIBERATELY unchanged (card#7228 half 2, OPEN) ----
# The machine-readable half of this card — a real completeness field instead of a prose
# string inside failures[] — is a CONTRACT change whose consumer set has not been
# enumerated, so it is not made here. That is a decision, not an oversight, and it is
# asserted so the next change to this renderer cannot make it by accident: the per-board
# key set is the same on a partial read as on a whole one.
# `wip` is card#10347's section — the board's WIP configuration, a new reading and not a
# completeness field for either half — so it is in the set on every read, and what this
# asserts is unchanged: no key appears or vanishes with the completeness of a read.
_e2e_keys='["board","board_id","failures","flow","label","stock","wip"]'
eq "the per-board JSON keys are unchanged on a COMPLETE read" "$_e2e_keys" \
   "$(printf '%s' "$(stats complete json)" | jq -c '.boards[0] | keys')"
eq "…and unchanged on a PARTIAL one"                          "$_e2e_keys" \
   "$(printf '%s' "$shortjs" | jq -c '.boards[0] | keys')"
eq "…with .stock still a fully populated object"              "false" \
   "$(printf '%s' "$shortjs" | jq '.boards[0].stock == null')"
eq "…so a JSON consumer still has only the PROSE in failures[] (half 2, OPEN)" "true" \
   "$(has 'card snapshot INCOMPLETE' "$(printf '%s' "$shortjs" | jq -r '.boards[0].failures[]')")"

# ===========================================================================
# card#7235 — THE FLOW NUMBERS carry the floor marker on a window this tool
# could only partly read. The THIRD member of the class card#6365 closed for
# board-snapshot and card#7228 closed for this tool's STOCK section
# (docs/CONSOLIDATION-PLAN.md § the read-outcome entry).
#
# The shape is the one directly above, one section lower in the same renderer:
# _bs_one_board sets `flow_ok=true` on a window it could only partly read,
# appends `changelog window INCOMPLETE: … — the flow counts below are a floor,
# not a total`, and then printed `created`, `moved`, `same-stage moves`, every
# per-transition / per-resolution / per-wash count and every human/service
# number inside them BARE under that one line. A number survives being quoted
# out of its line and the ⚠ does not.
#
# THE TWO STATES ARE SEPARATE, and the two controls that say so are the
# load-bearing legs here: the card read and the changelog window fail
# independently, so a marker driven off ONE state would floor a section that
# was read whole. Both directions are asserted — a partial CARD read must
# leave the flow section bare, and a partly-read WINDOW must leave the stock
# section bare — against the same bin, in the same run.
# ===========================================================================
echo "== board-stats(1) — a partly-read changelog window floors every flow number (card#7235) =="
# The flow section only: the ⚠ lines and the stock counts sit above it, and a marker in one
# section says nothing about the other — which is exactly what the cross controls below test.
# It stops at the next board heading and at the line-initial ⚠ of the report trailer, neither
# of which belongs to it (a board's own ⚠ lines are indented and sit above the section anyway).
_flow_section() { printf '%s\n' "$1" | awk '/^  flow/{f=1} /^  wip/{f=0} /^▸/{f=0} /^⚠ /{f=0} f'; }
# _flow_count <render> <label> — that row's NUMBER, read as the field AFTER the label rather
# than matched inside a spacing literal, for the reason _stock_count is a field read: the count
# is right-padded into a fixed column and the marker takes one of its cells instead of adding
# one, so a literal needle would encode the padding and red on the fix rather than on the
# defect. The label may carry spaces (`same-stage moves`, a transition's `A -> B`), so the
# field index is derived from the label's own word count rather than written down.
_flow_count() {
    _flow_section "$1" | awk -v k="$2" 'BEGIN { n = split(k, w, " ") }
        { ok = 1
          for (i = 1; i <= n; i++) if ($i != w[i]) ok = 0
          if (ok) { print $(n + 1); exit } }'
}
# _flow_row <render> <subsection header> <row label> — one ROW's number, read INSIDE the named
# subsection rather than off the first line of the section that carries the label. The three row
# lists are three separate render arms, and one move prints in two of them: a terminal ->
# non-terminal move is a transition row tagged [WASH] AND a row in the washes block below it. A
# read that took the first match would assert the transition arm twice and the washes arm never
# — which is how the marker on the washes arm stayed a check that COULD NOT FAIL: no window
# fixture produced a wash at all, so dropping `fl($fflow)` from that arm left all 228 checks in
# this file green (measured). The header is matched at its own indent (column 5) and the rows at
# theirs, so a subsection ends where the next header begins.
_flow_row() {
    _flow_section "$1" | awk -v h="$2" -v k="$3" '
        index($0, h) == 5 { f = 1; next }
        /^    [^ ]/       { f = 0 }
        f { n = split(k, w, " ")
            ok = 1
            for (i = 1; i <= n; i++) if ($i != w[i]) ok = 0
            if (ok) { print $(n + 1); exit } }'
}
# _flow_bare_digits <flow-section> <board-object> — the digits still standing in the flow
# section after every FLOORED number and every non-quantity THE DOCUMENT ITSELF names is
# removed. The non-quantity set is derived from the board object rather than listed here — the
# stage labels (a bare `stage <id>` on a stage the preload never named) and
# `data_available_from`, the instant the changelog itself ends, which is the oldest row that WAS
# read and is therefore exact, not a floor. Deriving it means a NEW number added to this section
# is in the population the day it is written rather than when someone remembers this rule.
# Empty means nothing numeric is left bare.
_flow_bare_digits() {
    local sect="$1" doc="$2" tok
    sect="$(printf '%s' "$sect" | sed -E 's/≥[0-9]+(\.[0-9]+)?//g')"
    while IFS= read -r tok; do
        [[ -n "$tok" ]] && sect="${sect//"$tok"/}"
    done < <(printf '%s' "$doc" | jq -r '
        ([ .flow.transitions[].from_stage, .flow.transitions[].to_stage,
           .flow.resolutions[].stage,
           .flow.washes[].from_stage, .flow.washes[].to_stage,
           (.flow.data_available_from // empty) ] | .[])')
    printf '%s' "$sect" | tr -cd '0-9'
}

# --- CONTROL FIRST: a window read to its cutoff renders as it always did ----
flowok="$(stats complete text 25 complete)"
eq "CONTROL complete window: exits 0"                    "0" "$STATS_RC"
eq "CONTROL complete window: no marker in the flow section" "false" \
   "$(has '≥' "$(_flow_section "$flowok")")"
eq "CONTROL complete window: the counts are bare"        "2 0" \
   "$(_flow_count "$flowok" moved) $(_flow_count "$flowok" created)"
# The wash row's count is the one flow quantity NO fixture reached before this leg was added:
# `.flow.washes` was empty in every window fixture, so the washes line never rendered and the
# marker on it was a check that could not fail — dropping `fl($fflow)` from that one render arm
# left all 228 checks green (measured). It is a SEPARATE render arm from the transition row
# that carries the same move with `[WASH]`, so neither asserts anything about the other.
eq "CONTROL complete window: the WASH row's count is bare" "1" \
   "$(_flow_row "$flowok" 'washes ' 'Shipped to dev -> Backlog')"

# --- positive: the log ends INSIDE the window -------------------------------
flowout="$(stats complete text 25 short)"
eq "partly-read window: fail-soft — the report still exits 0" "0" "$STATS_RC"
flowjs="$(stats complete json 25 short)"
eq "partly-read window: the ⚠ line still names it INCOMPLETE and a floor" "true" \
   "$(has 'changelog window INCOMPLETE' "$flowout")"
eq "partly-read window: created carries the marker"           "≥0" "$(_flow_count "$flowout" created)"
eq "partly-read window: moved carries it"                     "≥2" "$(_flow_count "$flowout" moved)"
eq "partly-read window: same-stage moves carries it"          "≥0" \
   "$(_flow_count "$flowout" 'same-stage moves')"
eq "partly-read window: the per-transition count carries it"  "≥1" \
   "$(_flow_row "$flowout" 'transitions:' 'Backlog -> Shipped to dev')"
eq "partly-read window: the per-resolution count carries it"  "≥1" \
   "$(_flow_row "$flowout" 'resolutions,' 'Shipped to dev')"
# The washes line is its OWN render arm — the same move also prints as a transition row tagged
# [WASH], and a marker on that row says nothing about this one.
eq "partly-read window: the per-WASH count carries it"        "≥1" \
   "$(_flow_row "$flowout" 'washes ' 'Shipped to dev -> Backlog')"
# The actor split is three MORE counts of the same rows, on the same line — the shape a fix
# that marked only the leading number of each row would leave bare.
eq "partly-read window: the human/service split carries it too" "true" \
   "$(has 'human ≥0 · service ≥1' "$flowout")"
eq "CONTROL complete window: that same split is bare"          "true" \
   "$(has 'human 0 · service 1' "$flowok")"

# The DENOMINATOR for "every flow number", re-derived from the document on every run rather
# than written down: created + moved + same-stage moves, the actor split on the moved line,
# then per transition and per resolution one count plus its own split, and one per wash row.
want="$(printf '%s' "$flowjs" | jq '
    def sp: (if .actors.other > 0 then 3 else 2 end);
    .boards[0].flow
    | 3 + sp
      + ([ .transitions[] | 1 + sp ] | add // 0)
      + ([ .resolutions[] | 1 + sp ] | add // 0)
      + (.washes | length)')"
# grep -o, not `tr -cd`: tr works on BYTES and `≥` is three of them, two of which also occur
# inside this section's own `⤷` and `·`, so a byte counter reads markers that are not there.
got="$(_flow_section "$flowout" | command grep -o '≥' | command grep -c . || true)"
eq "partly-read window: the marker count equals the numbers the document says are printed" \
   "$want" "$got"
# …and the total statement the count alone cannot make: NOTHING numeric is left bare.
eq "partly-read window: no bare digit survives in the flow section" "" \
   "$(_flow_bare_digits "$(_flow_section "$flowout")" "$(printf '%s' "$flowjs" | jq -c '.boards[0]')")"
# CONTROL for that predicate — it must be able to fail. The complete render is the same section
# with the same labels and no markers, i.e. exactly the pre-fix shape.
eq "CONTROL: the same predicate FINDS the bare numbers in a complete window" "true" \
   "$([[ -n "$(_flow_bare_digits "$(_flow_section "$flowok")" \
        "$(stats complete json 25 complete | jq -c '.boards[0]')")" ]] && echo true || echo false)"

# --- the two states are SEPARATE, asserted in both directions ---------------
# $shortout is the card#7228 scenario: a partial CARD read under a window read to its cutoff.
# A single shared flag — or a flag read off the wrong half — reds exactly one of these two.
eq "CONTROL: a partial CARD read leaves the FLOW section bare"  "false" \
   "$(has '≥' "$(_flow_section "$shortout")")"
eq "CONTROL: a partly-read WINDOW leaves the STOCK section bare" "false" \
   "$(has '≥' "$(_stock_section "$flowout")")"
# …and the presence witness that stops both of the above from passing over an empty section.
eq "CONTROL: each render DOES carry markers, in its own section" "true true" \
   "$(has '≥' "$(_stock_section "$shortout")") $(has '≥' "$(_flow_section "$flowout")")"

# CONTROL: the marker is the ONLY thing the floored render adds. Drop the lines the tool
# already printed before this change, undo the markers, and what is left must equal the
# complete render BYTE FOR BYTE — same rows, same counts, same COLUMNS. A marker that moved a
# number, or that pushed a padded column out of alignment, does not survive it. The two
# fixtures differ only by a row that PRECEDES the cutoff, which contributes to neither render.
#
# Undoing it takes the section's two number KINDS: a count sits in a right-padded column, so
# its marker took a cell that must be given back as a space, while the split-note numbers are
# inline and their marker is simply removed.
eq "CONTROL: stripped of its floor annotations, the floored render IS the complete one" \
   "$(printf '%s' "$flowok" | _declock)" \
   "$(printf '%s' "$flowout" | _declock \
      | command grep -v 'changelog window INCOMPLETE' \
      | command grep -v 'the changelog reaches back only to' \
      | command grep -v 'PARTIAL REPORT' \
      | sed -E 's/ \(WINDOW TRUNCATED\)//; s/(human|service|unattributed) ≥/\1 /g; s/≥/ /g')"

# --- the arm that prints a WORD instead of a number -------------------------
# A zero is a quantity too: `transitions: none in window` asserts a TOTAL of zero and survives
# being quoted out of the ⚠ line exactly as a digit does — and it is the one claim in this
# section the marker cannot reach, because there is no number to prefix. So the population the
# `none` is true of is named in its place, the route the oldest-card id already takes.
nomvout="$(stats complete text 25 nomove-short)"
nomvok="$(stats complete text 25 nomove)"
nomvjs="$(stats complete json 25 nomove-short)"
eq "empty transitions on a floored window name the population" "true" \
   "$(has 'transitions: none in the events read' "$nomvout")"
eq "…and so do empty resolutions"                              "true" \
   "$(has 'resolutions: none in the events read' "$nomvout")"
# CONTROL: on a window read to its cutoff the bare `none in window` is true as written, so the
# qualifier must be ABSENT — a renderer that appended it unconditionally would satisfy both
# positives above while telling every operator their complete report is not one.
eq 'CONTROL complete window: transitions read "none in window"' "true" \
   "$(has 'transitions: none in window' "$nomvok")"
eq "CONTROL complete window: …and carry no population qualifier at all" "false" \
   "$(has 'in the events read' "$nomvok")"
# The counts on that same floored render are still marked — the word arm must not be a route
# around the numbers beside it.
eq "the no-move floored render still marks created" "≥1" "$(_flow_count "$nomvout" created)"
eq "…and leaves no bare digit in the section either" "" \
   "$(_flow_bare_digits "$(_flow_section "$nomvout")" "$(printf '%s' "$nomvjs" | jq -c '.boards[0]')")"

# --- the JSON surface is DELIBERATELY unchanged (still OPEN) ----------------
# The machine-readable half is one decision for both sections and it has not been taken: the
# consumer set has to be enumerated before a key consumers must honour is added. Asserted so
# the next change to this renderer cannot make it by accident.
eq "the per-board JSON keys are unchanged on a partly-read WINDOW" "$_e2e_keys" \
   "$(printf '%s' "$flowjs" | jq -c '.boards[0] | keys')"
eq "…so no flow completeness field reaches a machine (OPEN)" "false" \
   "$(printf '%s' "$flowjs" | jq '.boards[0] | has("flow_complete")')"
eq "…and .flow is still a fully populated object"            "false" \
   "$(printf '%s' "$flowjs" | jq '.boards[0].flow == null')"
eq "…leaving a JSON consumer only the PROSE in failures[]"   "true" \
   "$(has 'changelog window INCOMPLETE' "$(printf '%s' "$flowjs" | jq -r '.boards[0].failures[]')")"

# ---------------------------------------------------------------------------
echo "== board-stats(1) — the api-host preflight refuses BEFORE any board is read (card#7245) =="
# Same stub, same board, same everything — the ONLY thing that moves is which host the host env
# declares. The request log is the observable that makes "refused before it read anything" a
# measurement rather than a claim about a message: a refusal that still issued the reads would
# leave lines in it.
kb_stub_reset
export KB_STUB_SCENARIO=complete
_pf_out="$(bash "$BIN" --board e2e 2>/dev/null)"; _pf_rc=$?
eq "control: the declared host is read normally (rc)" "0" "$_pf_rc"
eq "  …and it issued requests"                        "false" "$([[ "$(kb_stub_total)" -eq 0 ]] && echo true || echo false)"
eq "  …and rendered a report"                         "true"  "$(has 'stock' "$_pf_out")"

sed 's/^export KANBAN_EXPECTED_HOST=.*/export KANBAN_EXPECTED_HOST="somewhere.else.invalid"/' \
    "$KANBAN_HOST_ENV" > "$TMP/host-mismatch.env"
eq "the mismatch fixture really differs (control)" "false" \
   "$(cmp -s "$KANBAN_HOST_ENV" "$TMP/host-mismatch.env" && echo true || echo false)"
kb_stub_reset
_pf_err="$(KANBAN_HOST_ENV="$TMP/host-mismatch.env" bash "$BIN" --board e2e 2>&1 >/dev/null)"; _pf_rc=$?
eq "an undeclared api host is rc 1"                   "1" "$_pf_rc"
eq "  and NOTHING was requested"                      "0" "$(kb_stub_total)"
eq "  and the refusal names the host it refused"      "true" "$(has "$KB_STUB_HOST" "$_pf_err")"
eq "  and names the variable to fix"                  "true" "$(has 'KANBAN_EXPECTED_HOST' "$_pf_err")"

# ---------------------------------------------------------------------------
_summary "board-stats-selftest"
