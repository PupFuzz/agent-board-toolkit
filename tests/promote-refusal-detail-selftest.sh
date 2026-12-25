#!/usr/bin/env bash
# promote-refusal-detail-selftest.sh — card#9301. A card move that the board REFUSES must
# report the HTTP status and the server's own explanation; and it must do so without ever
# putting a credential on stderr, without an unbounded excerpt, and WITHOUT having changed
# which answers this tool treats as success.
#
# ─────────────────────────── WHAT WENT WRONG, AND WHERE ───────────────────────────
#
# `api()` was `curl -fsS …`, and **`-f` DISCARDS the HTTP error body**. By the time the move
# loop composed `✗ <ref> (#<id>): move failed (left in place)` there was nothing left to
# report, so a 401 (token expired), a 403 (the role lacks `task.update`), a 409 (the card moved
# under us) and a 422 (wrong stage id for this board) all reached the operator as ONE sentence
# — with the released cards left sitting in the wrong column and the next action a guess.
#
# ─────────────────────── WHY THIS FILE IS BIGGER THAN THAT FIX ───────────────────────
#
# Removing `-f` is three characters and it flips curl's rc on an HTTP error from 22 to **0**.
# Both callers gate on that rc (`resp="$(api …)" || die` and `if api -X PATCH …`), so the naive
# fix makes a 401 read as a SUCCESS: the board read would return a proxy's error page as the
# board, and a refused move would print `✓ moved`. The classification therefore has to be
# re-derived inside `api()` and reproduced EXACTLY — and "exactly" is not 2xx: `curl -f` fails
# at 400 and above and passes every 3xx through, body and all (measured; the table is in the
# bin, beside the `[123]??` arm that reproduces it). §5 below drives that whole table through
# the shipped tool.
#
# Three further things could go wrong silently, and each owns a section: the excerpt could
# carry the bearer token (§3 — a debug-rendering server echoes request headers into its own
# error page, measured); it could be unbounded (§3); and dropping `-f` could have disarmed
# `--retry`, which is what rides through the deploy window this tool races (§4 — COUNTED at
# the stub, never read off the flags).
#
# ⛔ THE STATUS RIDES A FILE, NOT A VARIABLE, and §2 is what proves it: the board-read caller's
# shape is `resp="$(api …)"`, a command substitution, i.e. a SUBSHELL — a global assigned
# inside it never reaches the `die` that renders the message. A green §1 with a red §2 is
# exactly what a variable-carried status looks like.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
PRC="$HERE/../bin/promote-released-cards"
_need -x "$PRC"

_mktmp_scratch --home

# shellcheck source=/dev/null
source "$HERE/_promote-curl-stub.sh"
promote_install_curl_stub "$TMP/bin"

cat > "$TMP/release-pr.json" <<'JSON'
{
  "ref_token_regex": "DL-[0-9]+",
  "promote": {
    "board_id": "12",
    "released_stage_id": "85",
    "api_base": "https://kanban.test/api/v3",
    "source": "*"
  }
}
JSON

export BOARD_FILE="$TMP/board.json"
cat > "$BOARD_FILE" <<'JSON'
{"data":[
  {"id":1,"workflow_stage_id":51,"payload":{"dl_number":"DL-100"}}
],"meta":{"last_page":1,"total":1}}
JSON

# A token with a shape a mask can be seen to act on, and long enough that a PREFIX of it is a
# recognisable leak on its own (§3's straddle case asserts no prefix survives).
TOKEN_VALUE='kbwb_AAAABBBBCCCCDDDDEEEEFFFF0123456789'
export KANBAN_WRITEBACK_TOKEN="$TOKEN_VALUE"
export KANBAN_EXPECTED_HOST=kanban.test
export PATCH_LOG="$TMP/patches.log"

# run_promote <extra-args…> — the real bin as a process, over the canned board.
run_promote() {
    : > "$PATCH_LOG"
    rc=0
    out="$(cd "$TMP" && KANBAN_API_BASE="${API_BASE_OVERRIDE:-}" \
        bash "$PRC" --config "$TMP/release-pr.json" --dls "DL-100" "$@" \
        2>"$TMP/err")" || rc=$?
    err="$(cat "$TMP/err")"
    patched="$(cat "$PATCH_LOG")"
}

# ═════════════════════════════════════════════════════════════════════════════════════════
echo "== § 1 — A REFUSED CARD MOVE NAMES THE STATUS AND THE SERVER'S OWN WORDS =="
# ═════════════════════════════════════════════════════════════════════════════════════════
# The four statuses the card names, each driven for real through the move loop. The point is
# not that a message appeared — it is that the four are now TOLD APART, which is the operator
# action the old single sentence could not decide.
STUB_PATCH_BODY='{"message":"The given data was invalid.","errors":{"workflow_stage_id":["The selected workflow stage id is invalid."]}}'
export STUB_PATCH_BODY

for st in 401 403 409 422; do
    STUB_PATCH_STATUS="$st" run_promote
    eq "$st: the move is still reported as FAILED"        "true"  "$(has '✗ DL-100 (#1): move failed (left in place)' "$err")"
    eq "$st: …and the line now carries HTTP $st"          "true"  "$(has "HTTP $st" "$err")"
    eq "$st: …and the server's own explanation"           "true"  "$(has 'The selected workflow stage id is invalid.' "$err")"
    eq "$st: …and the summary counts one failure"         "true"  "$(has '0 moved, 0 already-released, 0 no-card, 1 failed' "$out")"
    eq "$st: …and the PATCH was really attempted"         "true"  "$(has '/tasks/1.json' "$patched")"
done

# THE DISCRIMINATOR, stated as a value rather than implied by four passing rows above: the
# four refusals must produce four DIFFERENT lines. Before this card they produced one.
distinct=0
for st in 401 403 409 422; do
    STUB_PATCH_STATUS="$st" run_promote
    printf '%s\n' "$(printf '%s' "$err" | grep -F '✗ DL-100' || true)" >> "$TMP/refusal-lines"
done
distinct="$(sort -u "$TMP/refusal-lines" | grep -c . || true)"
eq "four different refusals render four DIFFERENT lines" "4" "$distinct"

# ⭐ THE PARENT-WITH-OPEN-LEGS REFUSAL, rendered the way every other stage writer renders it
# (card#9777). This tool cannot call the lib's kb_stage_write — it may not source the lib — so the
# same shape is held by two things: this leg, which drives the render through the real move loop,
# and tests/mirror-pair-parity-selftest.sh § 8, which holds resp_detail byte-equal to the lib's
# kb_render_refusal. The body is the kanban server's terminal-stage refusal as captured live on a
# production board (card#11790) — `message` and `errors` verbatim — plus an ADDED
# `debug.authorization` field carrying the token a header-echoing server would echo back, which
# must not survive. The real refusal carries no token.
IFS= read -r OL_SHOWN_BODY <<'JSON'
{"message":"This write would leave a card in a terminal column with unfinished legs.","errors":{"workflow_stage_id":["Can't move #9451 to 'Shipped to dev': 1 unfinished leg (#11789)…"]},"debug":{"authorization":"Bearer ***"}}
JSON
OL_BODY="${OL_SHOWN_BODY/'Bearer ***'/"Bearer $TOKEN_VALUE"}"
eq "control: the open-legs body really carries the token" "true" "$(has "$TOKEN_VALUE" "$OL_BODY")"
STUB_PATCH_STATUS=422 STUB_PATCH_BODY="$OL_BODY" run_promote
eq "open-legs 422: the refusal line carries the status and the server's words, token masked" "true" \
   "$(has "✗ DL-100 (#1): move failed (left in place) — HTTP 422, server said: $OL_SHOWN_BODY" "$err")"
eq "open-legs 422: …and the token appears nowhere in the run's output" "false" "$(has "$TOKEN_VALUE" "$err$out")"
unset OL_SHOWN_BODY OL_BODY

# ⛔ NEGATIVE CONTROL — the detector must NOT fire on a success. Without this every assertion
# above is satisfiable by a tool that appends `HTTP …` to every line it prints.
unset STUB_PATCH_STATUS
run_promote
eq "control: an ACCEPTED move still reports success"     "0"     "$rc"
eq "control: …as the ✓ line"                             "true"  "$(has '✓ DL-100 (#1): moved 51 → 85' "$out")"
eq "control: …with no refusal line at all"               "false" "$(has 'move failed' "$err")"
eq "control: …and no HTTP status anywhere"                "false" "$(has 'HTTP ' "$err$out")"
eq "control: …and no body excerpt anywhere"               "false" "$(has 'server said' "$err$out")"

# ⛔ THE WRITE THAT NEVER GOT AN ANSWER — A THIRD OUTCOME, AND A DIFFERENT CLAIM. Every row above
# drives a COMPLETED non-2xx, where `(left in place)` is a fact: the server read the PATCH and
# applied nothing. When the request does not complete, that parenthetical is a FALSE STATEMENT
# the tool is in no position to make — curl's connection can die AFTER the server applied the
# write, so the card may already have moved — and the old single line asserted `(left in place)`
# and `whether the server received it is UNKNOWN` in the same breath. An operator reading the
# first half re-runs or hand-moves a card that is possibly already moved.
# ⚑ THE STATE WAS UNDRIVEN UNTIL NOW: the stub had $STUB_GET_TRANSPORT and no PATCH twin, so the
# only transport case in this file was on the READ, which never reaches the move loop at all.
export STUB_PATCH_TRANSPORT=7
run_promote
eq "PATCH transport → the move is still reported with ✗"  "true"  "$(has '✗ DL-100 (#1):' "$err")"
eq "PATCH transport → it does NOT claim the card was left in place" "false" "$(has 'left in place' "$err")"
eq "PATCH transport → it says the move is NOT CONFIRMED"  "true"  "$(has 'move NOT CONFIRMED' "$err")"
eq "PATCH transport → and keeps the ambiguity sentence"   "true"  "$(has 'whether the server received it is UNKNOWN' "$err")"
# ⚠ NOT `has 'HTTP '` — THAT PREDICATE IS SATISFIED BY THE TRANSPORT SENTENCE ITSELF ("no HTTP
# status came back at all"), so it reds on the correct output. Written that way first and watched
# doing exactly that. resp_detail renders a status in exactly two shapes, and both are asserted
# absent by their OWN trailing text rather than by the bare protocol name: `HTTP %s, server said:`
# and `HTTP %s, and the server sent no body`.
eq "PATCH transport → renders no body excerpt"            "false" "$(has 'server said' "$err")"
eq "PATCH transport → nor the empty-body form of a status" "false" "$(has 'the server sent no body' "$err")"
eq "PATCH transport → the PATCH really was issued"        "true"  "$(has '/tasks/1.json' "$patched")"
eq "PATCH transport → and it counts as one failure"       "true"  "$(has '0 moved, 0 already-released, 0 no-card, 1 failed' "$out")"
unset STUB_PATCH_TRANSPORT
# ⛔ THE DISCRIMINATOR, AS A PAIR RATHER THAN AS FOUR ABSENCES. Each row above is satisfiable by a
# tool that simply stopped printing `left in place` — or stopped rendering a status at all —
# anywhere. These require the SAME run shape to say DIFFERENT things depending only on whether an
# answer came back, which is also the positive control for the two absence predicates above.
STUB_PATCH_STATUS=422 run_promote
eq "…while a COMPLETED refusal still says left in place"  "true"  "$(has 'move failed (left in place)' "$err")"
eq "…and does NOT borrow the not-confirmed wording"       "false" "$(has 'NOT CONFIRMED' "$err")"
eq "CONTROL: …and the excerpt predicate SEES that render" "true"  "$(has 'server said' "$err")"
# WITNESS that the transport switch is off again — without it the ✓ rows later could pass dead.
run_promote
eq "the PATCH transport switch is OFF again (witness)"    "true"  "$(has '✓ DL-100 (#1): moved' "$out")"

# ═════════════════════════════════════════════════════════════════════════════════════════
echo "== § 2 — THE OTHER CALL SITE: THE BOARD READ, ACROSS A COMMAND-SUBSTITUTION SUBSHELL =="
# ═════════════════════════════════════════════════════════════════════════════════════════
# `resp="$(api …)" || die` runs api() in a SUBSHELL. This section is the one that reds if the
# status is ever carried on a variable instead of the file — and it is driven on a
# credential-bearing api_base, because that is the base a real operator has and this die
# renders the base (card#7500).
export STUB_GET_FAIL=1
export STUB_GET_STATUS=403
export STUB_GET_BODY='{"message":"This action is unauthorized."}'
API_BASE_OVERRIDE="https://svc:not-a-real-password@kanban.test/api/v3" run_promote
eq "read refusal → dies rc 2"                            "2"     "$rc"
eq "read refusal → it IS the read-failure die"           "true"  "$(has 'check the token and api_base' "$err")"
eq "read refusal → the status CROSSED the subshell"      "true"  "$(has 'HTTP 403' "$err")"
eq "read refusal → so did the server's own words"        "true"  "$(has 'This action is unauthorized.' "$err")"
eq "read refusal → the credential is NOT echoed"         "false" "$(has 'not-a-real-password' "$err")"
eq "read refusal → nor is the username"                  "false" "$(has 'svc@' "$err")"
eq "read refusal → the base is still rendered MASKED"    "true"  "$(has 'api_base (https://***@kanban.test/api/v3)' "$err")"
eq "read refusal → nothing was PATCHed"                  ""      "$patched"

# THE TRANSPORT ARM IS A DIFFERENT STATE and must not be dressed up as a refusal: no status
# came back at all, so whether the server acted is UNKNOWN. `000` is the sentinel the lib's
# kb_api uses for the same state.
unset STUB_GET_FAIL STUB_GET_STATUS STUB_GET_BODY
export STUB_GET_TRANSPORT=7
run_promote
eq "transport failure → still dies rc 2"                 "2"     "$rc"
eq "transport failure → says the request DID NOT COMPLETE" "true" "$(has 'the request DID NOT COMPLETE' "$err")"
eq "transport failure → and says the outcome is UNKNOWN"  "true" "$(has 'UNKNOWN' "$err")"
eq "transport failure → does NOT invent an HTTP status"   "false" "$(has 'HTTP 0' "$err")"
eq "transport failure → nor claims the server said anything" "false" "$(has 'server said' "$err")"
unset STUB_GET_TRANSPORT
# WITNESS that the switch is off again — without it every later row could pass on a dead read.
run_promote
eq "the transport switch is OFF again (witness)"          "true" "$(has '/tasks/1.json' "$patched")"

# ═════════════════════════════════════════════════════════════════════════════════════════
echo "== § 3 — THE EXCERPT: MASKED FIRST, THEN BOUNDED BY A NAMED CONSTANT =="
# ═════════════════════════════════════════════════════════════════════════════════════════
# The bound is READ OUT OF THE SHIPPED FILE by name. Writing the number here would make this
# file a second authority for it that drifts the day the bin changes (canon #16); reading it
# means these rows pin the RULE and not a figure.
MAX="$(sed -n 's/^API_ERR_EXCERPT_MAX=\([0-9][0-9]*\)$/\1/p' "$PRC")"
[ -n "$MAX" ] || { echo "selftest: no API_ERR_EXCERPT_MAX= constant in $PRC — was it inlined?" >&2; exit 1; }
ok "the bound is a NAMED constant in the bin (read back as $MAX)"
eq "…and resp_detail cuts by that NAME, not by a literal" "true" \
   "$(has 'body:0:$API_ERR_EXCERPT_MAX' "$(_fn_src "$PRC" resp_detail)")"

# Drive the SHIPPED resp_detail directly: the bound and the mask are properties of that
# function, and a unit drive is the only way to feed it a body megabytes long and a token
# placed at a chosen offset.
_adopt_fn "$PRC" redact_userinfo
_adopt_fn "$PRC" resp_detail
API_ERR_FILE="$TMP/detail"; API_ERR_EXCERPT_MAX="$MAX"; TOKEN="$TOKEN_VALUE"
detail() { printf '%s\n%s' "$1" "$2" > "$API_ERR_FILE"; resp_detail; }

# A server that quotes a url back: every `scheme://` address is re-spelt as redact_userinfo
# spells it and cut after the host and port. Each expected value is a literal.
eq "an echoed url with a password keeps its host, not the password" \
   'HTTP 422, server said: {"m":"cannot reach https://***@kanban.example.com/…"}' \
   "$(detail 422 '{"m":"cannot reach https://bot:FAKEPW@kanban.example.com/api/v3"}')"
eq "…and a JSON-escaped one likewise" \
   'HTTP 422, server said: {"u":"https://***@kanban.example.com/…"}' \
   "$(detail 422 '{"u":"https:\/\/bot:FAKEPW@kanban.example.com\/api"}')"
eq "a password with a raw '/' prints no host at all" \
   'HTTP 422, server said: {"u":"https://***"}' \
   "$(detail 422 '{"u":"https://bot:FAKE/PW@kanban.example.com/api"}')"
eq "an echoed url loses a credential in its path and query" \
   'HTTP 404, server said: <p>No route for https://kanban.example.com/…</p>' \
   "$(detail 404 '<p>No route for https://kanban.example.com/FAKEPATH/api?access_token=FAKEQ</p>')"
eq "a url with a port and no tail is unchanged" \
   'HTTP 422, server said: see http://127.0.0.1:8080 now' \
   "$(detail 422 'see http://127.0.0.1:8080 now')"
# Everything after the host and port is dropped, up to whitespace, an unescaped `"` or `</`, so
# a quote, `<` or `'` inside the address does not end it early.
eq "an escaped quote inside the query does not end the address" \
   'HTTP 422, server said: {"u":"https://kanban.example.com/…"}' \
   "$(detail 422 '{"u":"https://kanban.example.com/api?t=ab\"FAKEQ2"}')"
eq "an escaped quote inside the password prints no host" \
   'HTTP 422, server said: {"u":"https://***"}' \
   "$(detail 422 '{"u":"https://bot:FA\"KEPW@kanban.example.com/api"}')"
eq "a raw '<' inside the query does not end the address" \
   'HTTP 422, server said: see https://kanban.example.com/… now' \
   "$(detail 422 'see https://kanban.example.com/api?t=a<FAKEQ3 now')"
eq "a raw \"'\" inside the query does not end the address" \
   'HTTP 422, server said: see https://kanban.example.com/… now' \
   "$(detail 422 "see https://kanban.example.com/api?t=a'FAKEQ4 now")"
eq "a double-escaped address is matched" \
   'HTTP 422, server said: {"u":"https://***@kanban.example.com/…"}' \
   "$(detail 422 '{"u":"https:\\/\\/bot:FAKEPW@kanban.example.com\\/api"}')"
eq "a \\u002f-escaped address is matched" \
   'HTTP 422, server said: {"u":"https://***@kanban.example.com/…"}' \
   "$(detail 422 '{"u":"https:\u002f\u002fbot:FAKEPW@kanban.example.com\u002fapi"}')"
# An escaped or entity-spelt `@` inside the authority must not end it before the `@`: the
# userinfo would print as the host. Each prints no host at all.
eq "an escaped '@' prints no host" \
   'HTTP 422, server said: see https://***' \
   "$(detail 422 'see https://ghp_SECRET\@github.com/x')"
eq "a twice-escaped \\u0040 prints no host" \
   'HTTP 422, server said: {"u":"https://***"}' \
   "$(detail 422 '{"u":"https:\/\/ghp_SECRET\\u0040github.com\/x"}')"
eq "a twice-escaped \\u0040 in a double-escaped address prints no host" \
   'HTTP 422, server said: {"u":"https://***"}' \
   "$(detail 422 '{"u":"https:\\/\\/bot:1234\\u0040kanban.example\\/api"}')"
eq "an HTML-entity '@' (&#64;) prints no host" \
   'HTTP 422, server said: see https://***' \
   "$(detail 422 'see https://ghp_SECRET&#64;github.com/x')"
eq "an HTML-entity '@' (&#x40;) prints no host" \
   'HTTP 422, server said: see https://***' \
   "$(detail 422 'see https://ghp_SECRET&#x40;github.com/x')"
eq "a percent-encoded '@' (%40) prints no host" \
   'HTTP 422, server said: see https://***' \
   "$(detail 422 'see https://ghp%40github.com/x')"
eq "CONTROL: an IPv6 zone id keeps its host" \
   'HTTP 422, server said: see https://[fe80::1%25eth0]:8443/… now' \
   "$(detail 422 'see https://[fe80::1%25eth0]:8443/api now')"
eq "CONTROL: a '%' in the password keeps the host" \
   'HTTP 422, server said: see https://***@kanban.example.com/… now' \
   "$(detail 422 'see https://bot:FA%25KE@kanban.example.com/api now')"
eq "CONTROL: a '%' in the query keeps the host" \
   'HTTP 422, server said: see https://kanban.example.com/… now' \
   "$(detail 422 'see https://kanban.example.com/api?a=%20b now')"
eq "CONTROL: an '&' after the authority keeps the host" \
   'HTTP 422, server said: see https://kanban.example.com/… now' \
   "$(detail 422 'see https://kanban.example.com/api?a=1&b=2 now')"
eq "an address holding another address is one address" \
   'HTTP 422, server said: go https://kanban.example.com/… now' \
   "$(detail 422 'go https://kanban.example.com/login?next=https://other.example/FAKEPATH now')"
# The token's escaped spellings: a server chooses how to escape the header it echoes.
_rd_saved="$TOKEN"; TOKEN='kbwb/A&B<C>'
eq "the JSON-escaped token is masked" \
   'HTTP 422, server said: {"h":"Bearer ***"}' "$(detail 422 '{"h":"Bearer kbwb\/A&B<C>"}')"
eq "the HTML-escaped token is masked" \
   'HTTP 422, server said: <td>Bearer ***</td>' "$(detail 422 '<td>Bearer kbwb/A&amp;B&lt;C&gt;</td>')"
TOKEN="$_rd_saved"; unset _rd_saved

short='{"message":"nope"}'
got="$(detail 422 "$short")"
eq "a body under the bound is rendered WHOLE"            "true"  "$(has "$short" "$got")"
eq "…and is not marked truncated"                        "false" "$(has '[truncated' "$got")"
eq "…under its own status"                               "true"  "$(has 'HTTP 422, server said: ' "$got")"

long="$(head -c 4000 /dev/zero | tr '\0' 'x')"
got="$(detail 500 "$long")"
eq "a body over the bound IS marked truncated"           "true"  "$(has "[truncated at $MAX bytes]" "$got")"
excerpt="${got#*server said: }"; excerpt="${excerpt%…*}"
eq "…and the excerpt is exactly the bound, in bytes"     "$MAX"  "$(printf '%s' "$excerpt" | LC_ALL=C wc -c | tr -d ' ')"

# ⛔ THE BOUND IS IN BYTES, AND THE `local LC_ALL=C` PIN IS WHAT MAKES IT SO. `${#s}` and
# `${s:0:n}` are CHARACTER operations, so on a UTF-8 runner an unpinned cut takes up to four
# times the bytes it says — and "the bound" stops being one number per runner locale. A
# MULTI-BYTE body is the discriminating input: an ASCII one measures the same either way, which
# is why the row above cannot see the pin at all.
mb="$(head -c 2000 /dev/zero | tr '\0' 'x' | sed 's/x/€/g')"
got="$(detail 500 "$mb")"
excerpt="${got#*server said: }"; excerpt="${excerpt%…*}"
eq "a multi-byte body is cut at the bound in BYTES"      "$MAX"  "$(printf '%s' "$excerpt" | LC_ALL=C wc -c | tr -d ' ')"
# CONTROL — the same function with the pin REMOVED must cut MORE bytes, or the row above is
# green for a reason that has nothing to do with the pin. Run over the real artifact's text.
#
# ⛔ THE CONTROL HAS TO CHOOSE ITS OWN LOCALE RATHER THAN INHERIT THE RUNNER'S, and that is not a
# convenience. What the pin defends against is the AMBIENT locale, so with the pin removed the
# copy cuts more bytes only where the ambient locale is multi-byte-aware. Under `LC_ALL=C` it cuts
# exactly $MAX too — correctly — and this control then RED, reporting an ENVIRONMENT as a defect
# (measured on this tree before the fix: rc 0 under `LANG=en_US.UTF-8`, rc 1 under `LC_ALL=C`, the
# only failure being this row; `ci-gate` would have gone red on a runner, with the code innocent).
# Deleting the control was not available — it is the only thing that makes the row above mean
# anything — and neither was loosening the assertion, which is the same green-by-weakening the
# whole file exists to refuse. So the discriminating case runs under a PROBED locale in a CHILD
# process, the shape tests/locale-range-guard-selftest.sh already owns, and the box that has none
# gets a stated SKIP instead of a false accusation.
#
# THE PROBE IS THE AVAILABILITY TEST, and it asks for exactly the property the case needs —
# `${#s}` counting a 3-byte character as ONE — with a bare parameter expansion in a subprocess,
# deliberately NOT through the function under test. An uninstalled locale falls back to C
# behaviour and so fails the probe; no separate `locale -a` existence check is written, because
# its failure mode was not measured.
UTF8_LOCALE=""
for cand in en_US.UTF-8 en_US.utf8 C.UTF-8 C.utf8; do
    if [ "$(LC_ALL="$cand" IN=$'\xe2\x82\xac' bash -c 'printf %s "${#IN}"' 2>/dev/null)" = 1 ]; then
        UTF8_LOCALE="$cand"; break
    fi
done
unpinned="$(_fn_src "$PRC" resp_detail)"
unpinned="${unpinned/resp_detail() \{/resp_detail_unpinned() \{}"
unpinned="${unpinned/  local LC_ALL=C all status body/  local all status body}"
eq "the pin really is the ONE line the control removes"  "true"  "$(has 'local all status body' "$unpinned")"
if [ -n "$UTF8_LOCALE" ]; then
    ok "a multi-byte-aware locale is available for the control ($UTF8_LOCALE reads a 3-byte character as 1)"
    printf '%s\n' "$unpinned" > "$TMP/unpinned-resp-detail.sh"
    printf '%s\n%s' 500 "$mb" > "$API_ERR_FILE"
    # The pinned and the unpinned copy are run in the SAME child under the SAME locale, so the
    # comparison is one variable — the `local LC_ALL=C` line — and not two ambient environments.
    _cut_bytes() { # <function-name> — bytes of the rendered excerpt, measured in the child
        LC_ALL="$UTF8_LOCALE" API_ERR_FILE="$API_ERR_FILE" API_ERR_EXCERPT_MAX="$MAX" \
        TOKEN="$TOKEN_VALUE" bash -c '
            . "$1"; . "$2"
            got="$('"$1"')"; exc="${got#*server said: }"; exc="${exc%…*}"; printf %s "$exc"
        ' _ "$TMP/unpinned-resp-detail.sh" "$TMP/pinned-resp-detail.sh" \
          | LC_ALL=C wc -c | tr -d ' '
    }
    _fn_src "$PRC" resp_detail > "$TMP/pinned-resp-detail.sh"
    bytes_p="$(_cut_bytes resp_detail)"
    bytes_u="$(_cut_bytes resp_detail_unpinned)"
    eq "under $UTF8_LOCALE the SHIPPED copy still cuts the bound in bytes" "$MAX" "$bytes_p"
    [ "$bytes_u" -gt "$MAX" ] \
      && ok "CONTROL: under $UTF8_LOCALE the copy with the pin removed cuts $bytes_u bytes, not $MAX" \
      || bad "CONTROL: the unpinned copy cut $bytes_u bytes under $UTF8_LOCALE — a locale this file PROVED is multi-byte-aware, so the pin is not what the row above is measuring"
else
    printf '  SKIP  no multi-byte-aware locale on this box, so the LC_ALL=C pin CANNOT be\n' >&2
    printf '        discriminated here: with the ambient locale already byte-oriented, the\n' >&2
    printf '        pinned and unpinned copies cut the same %s bytes and the row above is\n' "$MAX" >&2
    printf '        green for a reason that is not the pin. `locale -a` offers: %s\n' \
        "$(locale -a 2>/dev/null | tr '\n' ' ' | head -c 200)" >&2
    printf '        Install en_US.UTF-8 (or run under one) to exercise it.\n' >&2
fi

# A BODY WITH NO CONTENT AT ALL is its own answer: a 401 with an empty body must not render as
# `server said: ` with nothing after it, which reads as a truncation bug rather than a fact.
got="$(detail 401 "")"
eq "an empty body is NAMED as empty"                     "true"  "$(has 'HTTP 401, and the server sent no body' "$got")"

echo "-- § 3b THE CREDENTIAL. A debug-rendering server echoes request headers into its own"
echo "--       error page; MEASURED against a header-echoing server, the 422 body came back"
echo "--       carrying the bearer token verbatim. That is the reachable leak this masks."
echoed="{\"headers\":{\"Authorization\":\"Bearer $TOKEN_VALUE\"},\"message\":\"Server Error\"}"
got="$(detail 500 "$echoed")"
eq "an echoed bearer token is NOT rendered"              "false" "$(has "$TOKEN_VALUE" "$got")"
eq "…it is replaced by a mask"                           "true"  "$(has 'Bearer ***' "$got")"
eq "…and the rest of the body survives"                  "true"  "$(has 'Server Error' "$got")"

echo "-- § 3c THE ORDER. Mask BEFORE bound. A token STRADDLING the cut is the case that tells"
echo "--       the two orders apart: cut first and the mask no longer matches, so the token's"
echo "--       surviving PREFIX is printed."
pad_len=$(( MAX - 8 ))
straddle="$(head -c "$pad_len" /dev/zero | tr '\0' 'y')$TOKEN_VALUE tail"
got="$(detail 500 "$straddle")"
eq "a token straddling the bound leaks no whole token"    "false" "$(has "$TOKEN_VALUE" "$got")"
eq "…and no PREFIX of it either"                         "false" "$(has "${TOKEN_VALUE:0:8}" "$got")"

# ⛔ THE CONTROL THAT MAKES THE TWO ROWS ABOVE MEAN SOMETHING. An absence passes trivially for a
# function that prints nothing, or for a bound that happened to cut the token off entirely.
# This runs the INVERTED order — bound first, then mask — and requires it to LEAK, so the
# assertion is watched failing on the very mutant the ordering rule exists to exclude.
mutant_src="$(_fn_src "$PRC" resp_detail)"
mutant_src="${mutant_src/resp_detail() \{/resp_detail_mutant() \{}"
# swap the two statements: bound the body first, then try to mask it.
mutant_src="$(printf '%s\n' "$mutant_src" | sed \
  -e 's|^ *body="${body//"\$TOKEN"/\*\*\*}"$|  __MASK__|' \
  -e 's|^      "\$status" "${body:0:\$API_ERR_EXCERPT_MAX}" "\$API_ERR_EXCERPT_MAX"$|      "$status" "$(printf %s "${body:0:$API_ERR_EXCERPT_MAX}" \| sed "s/\$TOKEN/***/g")" "$API_ERR_EXCERPT_MAX"|')"
mutant_src="${mutant_src/__MASK__/:}"
eval "$mutant_src"
got_m="$(printf '%s\n%s' 500 "$straddle" > "$API_ERR_FILE"; resp_detail_mutant)"
eq "CONTROL: the bound-then-mask order DOES leak a prefix" "true" "$(has "${TOKEN_VALUE:0:8}" "$got_m")"

# ═════════════════════════════════════════════════════════════════════════════════════════
echo "== § 4 — --retry MUST SURVIVE THE LOSS OF -f =="
# ═════════════════════════════════════════════════════════════════════════════════════════
# WHY IT MATTERS: the merge-to-main promote job races the operator's deploy, which drops prod
# into maintenance (HTTP 503) for seconds. Card moves are idempotent and a 503 applies nothing,
# so retrying a PATCH is safe — and that whole argument is worth nothing if the retry stopped
# firing when `-f` was removed.
#
# ⛔ WHAT THIS SECTION CANNOT DO, STATED RATHER THAN FAKED. `--retry` is curl's OWN internal
# loop, and every case in this file replaces curl with a stub — so the stub IS the thing that
# would have to retry, and a stub answering 503 once is one invocation, not a retried one. A
# knob pretending otherwise would be a decoration. The BEHAVIOURAL claim was therefore measured
# against a REAL curl and a real 503-then-200 server, by hand, and is reproducible:
#
#   python3 -c 'import http.server,json,collections,sys
#   H=collections.Counter()
#   class S(http.server.BaseHTTPRequestHandler):
#    protocol_version="HTTP/1.1"
#    def log_message(s,*a): pass
#    def do_PATCH(s):
#     n=int(s.headers.get("Content-Length") or 0)
#     if n: s.rfile.read(n)
#     H[s.path]+=1; c=503 if H[s.path]<=2 else 200; b=json.dumps({"hits":H[s.path]}).encode()
#     s.send_response(c); s.send_header("Content-Length",str(len(b))); s.end_headers(); s.wfile.write(b)
#   http.server.ThreadingHTTPServer(("127.0.0.1",18931),S).serve_forever()' &
#   curl -sS --retry 5 --retry-connrefused --retry-max-time 60 -o /tmp/b -w "%{http_code}\n" \
#        -X PATCH -d "{}" http://127.0.0.1:18931/tasks/1.json
#
# MEASURED on curl 8.5.0: `200`, the server counted THREE hits, and /tmp/b holds ONE body —
# the 200's. Two facts come out of that, both load-bearing:
#   * `--retry` keys off the RESPONSE STATUS, not off `-f`, so dropping `-f` did not disarm it;
#   * with the body left on STDOUT instead of an `-o` file, the same run captures all THREE
#     bodies CONCATENATED — which is not JSON, and which fetch_whole_board would have handed to
#     jq as a board. That is why the fix uses `-o` and not a `-w` marker on stdout, and it is
#     the hazard a naive de-`-f` would have shipped.
# A loopback server is deliberately NOT started here: this suite is network-free and
# single-process by construction, and buying this one row with a bound port plus three seconds
# of backoff would trade a deterministic suite for a fact that cannot regress from inside this
# repo anyway. What CAN regress from inside this repo is the FLAG LINE, and that is pinned:
API_SRC="$(_fn_src "$PRC" api)"
for flag in '--retry 5' '--retry-connrefused' '--retry-max-time 60'; do
    eq "api() still carries $flag"                        "true"  "$(has "$flag" "$API_SRC")"
done
# ⛔ AND IT MUST NOT CARRY `-f` AGAIN. `-f` is what discarded the body this card exists to
# surface, and re-adding it would make every row of § 1 pass vacuously (a body of "" still
# renders a status). `--fail-with-body` is refused for a different reason: it needs curl >= 7.76
# and this repo declares no minimum curl anywhere, so it would move a floor by stealth.
eq "api() does not re-introduce -f"                       "false" "$(has ' -f' "$API_SRC")"
eq "…nor the long spelling"                               "false" "$(has '--fail' "$API_SRC")"
eq "api() captures the body to a FILE, not to stdout"     "true"  "$(has '-o "$API_BODY_FILE"' "$API_SRC")"
# CONTROLS — each predicate above is an ABSENCE or a presence over one string, so each is
# satisfiable by an api() that has been renamed out from under it. Watched against planted text.
eq "CONTROL: the -f predicate SEES a planted -f"          "true"  "$(has ' -f' 'curl -sS -f --retry 5')"
eq "CONTROL: the --fail predicate SEES a planted --fail"  "true"  "$(has '--fail' 'curl -sS --fail-with-body')"

# WHAT IS OBSERVABLE IN-SUITE: that the TOOL issues exactly ONE move request per card and never
# wraps api() in a retry loop of its own — which is the half that would double-apply a move. The
# count is of PATCHes: an accepted move is followed by its own read-back GET, which is a different
# request, not a second attempt at the move.
export ATTEMPT_LOG="$TMP/attempts.log"
: > "$ATTEMPT_LOG"
STUB_PATCH_STATUS=401 run_promote
eq "a refused move is attempted exactly ONCE by the tool"  "1" \
   "$(grep -c '^PATCH .*/tasks/1\.json$' "$ATTEMPT_LOG" || true)"
eq "…and is reported as a refusal"                        "true"  "$(has 'HTTP 401' "$err")"
: > "$ATTEMPT_LOG"
run_promote
eq "control: an accepted move is also attempted once"      "1" \
   "$(grep -c '^PATCH .*/tasks/1\.json$' "$ATTEMPT_LOG" || true)"
eq "control: the attempt log is not simply empty"          "true" \
   "$(has '/tasks/1.json' "$(cat "$ATTEMPT_LOG")")"
unset ATTEMPT_LOG

# ═════════════════════════════════════════════════════════════════════════════════════════
echo "== § 5 — THE CLASSIFICATION IS BYTE-IDENTICAL: THE SUCCESS BOUNDARY IS 400, NOT 200 =="
# ═════════════════════════════════════════════════════════════════════════════════════════
# `curl -f` fails at 400 and above; every 3xx passes through as a SUCCESS with its body. Both
# callers gate on that rc, so reproducing it is the whole safety argument for dropping `-f`.
# Measured on curl 8.5.0 and recorded in the bin beside the `[123]??` arm; these rows pin that
# the shipped tool still ACTS on it, at the move call site (a ✓ versus a ✗).
#
# ⚠ THE 3xx ROWS ARE A PRESERVATION, NOT AN ENDORSEMENT. A 302 body is not a card, and reading
# one as an applied move is a real (reported) defect — but narrowing to 2xx changes what this
# tool accepts, which is a decision this card does not get to make silently. If that narrowing
# is ever ruled on, THESE are the rows that must be flipped deliberately.
# ⚑ `101` IS IN THIS LOOP BECAUSE THE TABLE IT MIRRORS HAS A 1xx ROW, and the `1` in `[123]??`
# has to be driven by something or it is an arm nobody measured. It is the ONLY reachable 1xx:
# an interim `100 Continue` is never what `%{http_code}` reports (measured — curl reports the
# FINAL status, 200), so the bin's table records `101` and this row is it.
for st in 101 200 201 204 301 302 307 399; do
    STUB_PATCH_STATUS="$st" run_promote
    eq "HTTP $st is a SUCCESS (as it was under curl -f)"  "true"  "$(has '✓ DL-100 (#1): moved' "$out")"
    eq "…and is not reported as a failure"                "false" "$(has 'move failed' "$err")"
done
for st in 400 401 403 404 409 422 500 503; do
    STUB_PATCH_STATUS="$st" run_promote
    eq "HTTP $st is a FAILURE (as it was under curl -f)"  "true"  "$(has '✗ DL-100 (#1): move failed' "$err")"
    eq "…and is not reported as moved"                    "false" "$(has '✓ DL-100' "$out")"
done
unset STUB_PATCH_STATUS

# The SAME boundary at the read call site: a 3xx must not reach the read-failure die. It dies
# later, on `.data` not being an array — which is the leg that catches a redirect body.
export STUB_GET_FAIL=1 STUB_GET_STATUS=302 STUB_GET_BODY='<html>moved</html>'
run_promote
eq "a 3xx board read does NOT hit the read-failure die"  "false" "$(has 'read failed' "$err")"
eq "…it is caught by the no-readable-card-array leg"     "true" \
   "$(has 'returned 0 visible cards' "$err$(cat "$TMP/err")")"
STUB_GET_STATUS=500 run_promote
eq "control: a 5xx board read DOES hit the read-failure die" "true" "$(has 'read failed' "$err")"
unset STUB_GET_FAIL STUB_GET_STATUS STUB_GET_BODY

# ═════════════════════════════════════════════════════════════════════════════════════════
echo "== § 6 — NOTHING BUT api() AND resp_detail() TOUCHES THE DETAIL FILES =="
# ═════════════════════════════════════════════════════════════════════════════════════════
# The card#7500 shape, one card over: fixing two messages does not close the class. The third
# error path somebody adds next year reaches for $API_ERR_FILE because it is right there, and
# re-mints the unmasked, unbounded render — which is why resp_detail is the ONE renderable
# spelling and this row is DERIVED from the tree rather than asserted in prose.
#
# THE RULE: outside api() (which writes the detail) and resp_detail() (which reads it), the two
# names may appear only in their own declarations and the trap that removes them.
_strays() {
    awk '
      /^(api|resp_detail)\(\) \{/                     { inf = 1; next }
      inf && /^\}/                                     { inf = 0; next }
      inf                                              { next }
      /^[[:space:]]*#/                                 { next }
      /^(API_ERR_FILE|API_BODY_FILE)=/                 { next }
      /^[[:space:]]*\|\| die "cannot create a temporary file/ { next }
      /^trap /                                         { next }
      /API_ERR_FILE|API_BODY_FILE/                     { printf "%d: %s\n", FNR, $0 }
    ' "$1"
}
eq "no other site in the tool touches the detail files"  ""  "$(_strays "$PRC")"
# ⛔ THE CONTROL RUNS THE SAME awk OVER THE REAL ARTIFACT WITH ONE LINE PLANTED, not over a
# sample it minted itself: an empty result is otherwise equally consistent with an awk whose
# regex matches nothing at all.
cp "$PRC" "$TMP/prc-leak"
printf 'echo "an eleventh error path $API_ERR_FILE" >&2\n' >> "$TMP/prc-leak"
eq "CONTROL: the same predicate SEES a planted eleventh render" "true" \
   "$(has 'an eleventh error path' "$(_strays "$TMP/prc-leak")")"
# …and the inverse control: a planted line INSIDE resp_detail must be admitted, or the rule
# above is not "outside those two functions", it is "nowhere", and the fix itself would red.
eq "…and does NOT flag the legitimate readers"           "true" \
   "$(has 'API_ERR_FILE' "$(_fn_src "$PRC" resp_detail)")"

# ═════════════════════════════════════════════════════════════════════════════════════════
echo "== § 7 — A RELEASED CARD KEEPS ITS ASSIGNEE AND ITS TAGS: THE MOVE IS THE ONLY WRITE (card#10868) =="
# ═════════════════════════════════════════════════════════════════════════════════════════
# A finished card's assignee is the record of who did the work (README.md § The card owner), so a
# release moves the card and touches nothing else — no owner-tag clear, no assignee clear. Until
# card#10868 this tool stripped every `owner:*` tag in a second `{tags}` PATCH after the move.
# Asserted on the whole PATCH log, because a second write only shows there.
unset STUB_PATCH_BODY STUB_PATCH_STATUS
_move_line=$'https://kanban.test/api/v3/tasks/1.json\t{"workflow_stage_id":85}'
_owned='{"data":{"id":1,"assigned_user_id":7,"tags":["fr","owner:acme/builder","triaged","owner:other/reviewer"]}}'

STUB_CARD_BODY="$_owned" run_promote
eq "owned card: rc 0"                                     "0" "$rc"
eq "⭐ owned card: the stage-only move and NOTHING after it" "$_move_line" "$patched"
eq "owned card: …and nothing is said about an owner tag"  "false" "$(has 'owner tag' "$out$err")"
eq "owned card: the summary is the move's"                "true" "$(has '1 moved, 0 already-released, 0 no-card, 0 failed.' "$out")"
# THE NEGATIVE CONTROLS: a move that did not land, and a dry run, write nothing more and read nothing.
: > "$TMP/gets.log"
STUB_CARD_BODY="$_owned" STUB_PATCH_STATUS=403 GET_LOG="$TMP/gets.log" run_promote
eq "a refused move: the one PATCH, and no card read"      "https://kanban.test/api/v3/tasks/1.json|false" \
   "$(cut -f1 <<<"$patched")|$(has '/tasks/1.json' "$(cat "$TMP/gets.log")")"
: > "$TMP/gets.log"
STUB_CARD_BODY="$_owned" GET_LOG="$TMP/gets.log" run_promote --dry-run
eq "--dry-run: no write, and no card read"                "|false" "$patched|$(has '/tasks/1.json' "$(cat "$TMP/gets.log")")"
unset _move_line _owned

# ═════════════════════════════════════════════════════════════════════════════════════════
echo "== § 8 — A SECRET ENDING IN A NEWLINE OR A CR IS STILL THE ONE THE MASK MATCHES (card#9777) =="
# ═════════════════════════════════════════════════════════════════════════════════════════
# TOKEN is read from $KANBAN_WRITEBACK_TOKEN RAW; an Actions secret or an operator's shell
# export routinely carries a trailing newline, and the header api() builds goes through
# `$(printf …)` (which drops a trailing LF) while curl drops a trailing CR from a header
# line — so the value that reaches the wire, and that a header-echoing server hands back, is
# the token WITHOUT it. resp_detail's mask is a LITERAL match against $TOKEN, so with $TOKEN
# left raw the mask's string is longer than what the body actually carries and it misses.
#
# Driven through the real bin as a PROCESS, not resp_detail in isolation: the fix is at the
# READ, before resp_detail ever sees $TOKEN, so a unit drive with a clean $TOKEN set by hand
# (as § 3b does) cannot reach this bug at all — this section is that same echoed-body scenario
# taken through the one call site § 3b does not cover. The rule this pins is extracted and
# driven for real, byte for byte against the lib's kb_token_file_read, at
# tests/mirror-pair-parity-selftest.sh § 7.
_S8_LABELS=('a trailing LF' 'a trailing CR')
_S8_SUFFIXES=($'\n' $'\r')
_s8_echoed="{\"headers\":{\"Authorization\":\"Bearer $TOKEN_VALUE\"},\"message\":\"Server Error\"}"
for _s8_i in "${!_S8_SUFFIXES[@]}"; do
    _s8_label="${_S8_LABELS[$_s8_i]}"
    export KANBAN_WRITEBACK_TOKEN="$TOKEN_VALUE${_S8_SUFFIXES[$_s8_i]}"
    STUB_PATCH_STATUS=500 STUB_PATCH_BODY="$_s8_echoed" run_promote
    eq "[$_s8_label] the echoed token is NOT rendered"      "false" "$(has "$TOKEN_VALUE" "$err")"
    eq "[$_s8_label] …it is replaced by a mask"             "true"  "$(has 'Bearer ***' "$err")"
    eq "[$_s8_label] …and the rest of the body survives"    "true"  "$(has 'Server Error' "$err")"
done
unset STUB_PATCH_STATUS STUB_PATCH_BODY _s8_i _s8_label _s8_echoed _S8_LABELS _S8_SUFFIXES
export KANBAN_WRITEBACK_TOKEN="$TOKEN_VALUE"

# ═════════════════════════════════════════════════════════════════════════════════════════
echo "== § 9 — A WHITESPACE-ONLY SECRET IS REFUSED BY ITS OWN NAME, NOT AS 'not set' (card#9777 r3) =="
# ═════════════════════════════════════════════════════════════════════════════════════════
# § 8's strip left ONE case unhandled: a $KANBAN_WRITEBACK_TOKEN that is SET but strips down to
# nothing (all space/tab/CR/LF/VT/FF) used to send an empty bearer — silently, mask and all,
# since there was no token left to leak. Refusing it (this cut) is a NEW acceptance narrowing,
# and it must say what actually happened: "is not set" is FALSE of a variable that IS set, so
# a whitespace-only secret gets its OWN message, told apart from the truly-absent case.
export ATTEMPT_LOG="$TMP/attempts-s9.log"
: > "$ATTEMPT_LOG"
export KANBAN_WRITEBACK_TOKEN=$'   \t\n'
run_promote
eq "whitespace-only token: still refused, rc 2"           "2"     "$rc"
eq "whitespace-only token: named as SET, not absent"      "true"  "$(has 'KANBAN_WRITEBACK_TOKEN is set but is empty or whitespace-only' "$err")"
eq "whitespace-only token: …and NOT the unset wording"    "false" "$(has 'KANBAN_WRITEBACK_TOKEN is not set' "$err")"
eq "whitespace-only token: no request was issued"         "0"     "$(wc -l < "$ATTEMPT_LOG" | tr -d ' ')"
unset ATTEMPT_LOG

unset KANBAN_WRITEBACK_TOKEN
run_promote
eq "unset token: still the ORIGINAL wording"              "true"  "$(has 'KANBAN_WRITEBACK_TOKEN is not set' "$err")"
eq "unset token: …and NOT the whitespace-only wording"    "false" "$(has 'whitespace-only' "$err")"

export KANBAN_WRITEBACK_TOKEN=""
run_promote
eq "empty-string token: the SAME unset wording (never seen as whitespace-only)" "true" \
   "$(has 'KANBAN_WRITEBACK_TOKEN is not set' "$err")"

export KANBAN_WRITEBACK_TOKEN="$TOKEN_VALUE"

echo "== § 10 — UNDER bash -x THE TOKEN IS NOT TRACED (card#11204) =="
# xtrace prints every command with its words expanded, so the token's read, its strip and the
# header built from it are held with xtrace suspended, and api() feeds curl that header as a
# variable. THE CONTROLS: the move really happened (so the token was used), and the trace was live
# after the token was in hand (api() is traced). Only a success is driven: on a refusal a server
# that ECHOES the header puts the token into a body — a body, not an expansion of the token, and
# outside what this suspension can reach; resp_detail's own suspension covers it, § 11.
: > "$PATCH_LOG"
rc=0
out="$(cd "$TMP" && bash -x "$PRC" --config "$TMP/release-pr.json" --dls "DL-100" 2>"$TMP/xtrace.err")" || rc=$?
eq "bash -x: the token is NOT in the trace"                 "false" "$(has "$TOKEN_VALUE" "$(cat "$TMP/xtrace.err")")"
eq "bash -x: …nor on stdout"                                "false" "$(has "$TOKEN_VALUE" "$out")"
eq "bash -x: control — the move was really sent"            "true"  "$(has '/tasks/1.json' "$(cat "$PATCH_LOG")")"
eq "bash -x: control — the trace was live after the token"  "true"  "$(grep -qE '^\++ api ' "$TMP/xtrace.err" && echo true || echo false)"
eq "bash -x: the traced run still succeeds"                 "0"     "$rc"

echo "== § 11 — UNDER bash -x A REFUSAL BODY ECHOING THE TOKEN IS NOT TRACED (card#12177) =="
# § 10's residual: a server that echoes the Authorization header into its refusal body hands the
# token back, and resp_detail held that raw body in traced words (the read, the tests on it and
# the split) before masking it. It now suspends xtrace from the read through the mask.
# Driven through BOTH caller shapes — the board read's `die "… $(resp_detail) …"` and the move
# loop's `echo "… $(resp_detail)"` — at 401. The count is over stdout AND stderr together, so a
# leak on either surfaces. THE CONTROLS: the stub really served the token (the masked render is
# on stderr, so the body was read), and the trace RESUMED after the mask (resp_detail's final
# printf is traced) — so the 0 is not a trace that was simply switched off for the rest of the run.
_s11_body="{\"message\":\"Unauthenticated.\",\"headers\":{\"Authorization\":\"Bearer $TOKEN_VALUE\"}}"
_s11_trace() {   # <label> — runs the bin under bash -x, combined trace in $TMP/xtrace11.all
    : > "$PATCH_LOG"
    rc=0
    (cd "$TMP" && bash -x "$PRC" --config "$TMP/release-pr.json" --dls "DL-100") \
        > "$TMP/xtrace11.all" 2>&1 || rc=$?
    local all n
    all="$(cat "$TMP/xtrace11.all")"
    n="$({ grep -oF "$TOKEN_VALUE" "$TMP/xtrace11.all" || true; } | wc -l | tr -d ' ')"
    eq "[$1] bash -x: the token appears 0 times in stdout+stderr"   "0"     "$n"
    eq "[$1] …control: the echoed body WAS rendered, masked"        "true"  "$(has 'Bearer ***' "$all")"
    eq "[$1] …control: the trace resumed after the mask"            "true"  "$(grep -qF "printf 'HTTP %s, server said: %s' 401" "$TMP/xtrace11.all" && echo true || echo false)"
}
STUB_GET_FAIL=1 STUB_GET_STATUS=401 STUB_GET_BODY="$_s11_body" _s11_trace "board read 401"
eq "[board read 401] …the read-failure die still exits 2"          "2"     "$rc"
STUB_PATCH_STATUS=401 STUB_PATCH_BODY="$_s11_body" _s11_trace "move 401"
eq "[move 401] …the refused move still exits 1"                    "1"     "$rc"
eq "[move 401] …control: the PATCH was really sent"                "true"  "$(has '/tasks/1.json' "$(cat "$PATCH_LOG")")"
unset -f _s11_trace
unset _s11_body

_summary "promote-refusal-detail-selftest"
