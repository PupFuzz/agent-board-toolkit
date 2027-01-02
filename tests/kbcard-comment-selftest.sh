#!/usr/bin/env bash
# kbcard-comment-selftest.sh — `kbcard comment` and `kbcard comments`: what is sent, what is printed,
# and that neither these verbs nor `show` mistake an unusable answer for a card. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

echo "== comment / comments — the card audit-trail verbs (card#6051) =="
# The bin runs as a process: success must be decided on the HTTP status, never on the body, and a
# stubbed `kb_api` would be the very code that decides it. The stand-in is `curl` (_kb-api-stub.sh).
#
# `/usr/bin/grep` by its path: on some hosts `grep` is a shim that colours its output or counts
# differently.

eq "render: one comment is a header line + its indented content" \
   "$(printf 'comment 13 · user 2238 · 2026-08-12T23:40:36+00:00\n  hello')" \
   "$(printf '%s' '[{"id":13,"user_id":2238,"content":"hello","created_at":"2026-08-12T23:40:36+00:00"}]' | _kbc_comments_render)"
# An unindented second line would read as the start of the next comment.
eq "render: every line of a multi-line comment is indented" \
   "$(printf 'comment 14 · user 7 · 2026-08-12T23:41:12+00:00\n  line1\n  line2')" \
   "$(printf '%s' '[{"id":14,"user_id":7,"content":"line1\nline2","created_at":"2026-08-12T23:41:12+00:00"}]' | _kbc_comments_render)"
eq "render: two comments are two blocks" "2" \
   "$(printf '%s' '[{"id":1,"user_id":7,"content":"a","created_at":"t"},{"id":2,"user_id":7,"content":"b","created_at":"t"}]' \
      | _kbc_comments_render | /usr/bin/grep -c '^comment ')"
# A comment row carries a user id and no name.
eq "render: a row with no header fields says ? rather than null" "comment ? · user ? · ?" \
   "$(printf '%s' '[{"content":"","created_at":null}]' | _kbc_comments_render)"
# A tab cannot move the cursor backward, and replacing it would damage pasted diffs.
eq "render: a TAB survives — it cannot move the cursor backward" \
   "$(printf 'comment 4 · user 7 · t\n  col1\tcol2')" \
   "$(printf '%s' '[{"id":4,"user_id":7,"content":"col1\tcol2","created_at":"t"}]' | _kbc_comments_render)"
# The header fields come from the same untrusted body, and their filter is stricter: an unindented
# newline there would forge a whole `comment N · user M` block. The control characters below are
# built from their codepoint; no raw one is in this file.
eq "render: an ESC in a header FIELD is neutralized, not just in the content" \
   "$(printf 'comment 5 · user 7 · t?[2K?[1Aimpostor\n  body')" \
   "$(jq -nc --arg e "$(printf '\033')" \
        '[{id:5,user_id:7,content:"body",created_at:("t" + $e + "[2K" + $e + "[1Aimpostor")}]' \
      | _kbc_comments_render)"
# In UTF-8 a terminal can read U+009B as it reads ESC [ .
eq "render: DEL and U+0080–U+009F are replaced in content and header, the text beside them is not" \
   "$(printf 'comment 5 · user 7 · t?2K\n  é?1A? ñ 👩‍💻 ok')" \
   "$(jq -nc '[{id:5,user_id:7,content:"é\u009b1A\u007f ñ 👩‍💻 ok",created_at:"t\u009b2K"}]' | _kbc_comments_render)"
eq "render: a NEWLINE in a header field cannot forge a second block" \
   "$(printf 'comment 6 · user 7 · t?comment 99 · user 1 · t\n  body')" \
   "$(jq -nc '[{id:6,user_id:7,content:"body",created_at:"t\ncomment 99 · user 1 · t"}]' \
      | _kbc_comments_render)"
eq "render: …so that fixture still renders exactly one block" "1" \
   "$(jq -nc '[{id:6,user_id:7,content:"body",created_at:"t\ncomment 99 · user 1 · t"}]' \
      | _kbc_comments_render | /usr/bin/grep -c '^comment ')"
eq "render: a TAB in a header field is replaced, unlike one in the content" \
   "$(printf 'comment 7 · user 7 · a?b\n  col1\tcol2')" \
   "$(jq -nc '[{id:7,user_id:7,content:"col1\tcol2",created_at:"a\tb"}]' | _kbc_comments_render)"

# --- process-level: the real kb_api, over a faked kanban
_mktmp_scratch --home
kb_stub_scrub_env
kb_stub_board_config dev 42
kb_stub_install

# KB_STUB_POST_HTTP / KB_STUB_POST_BODY answer the comment POST; KB_STUB_GET_HTTP and
# KB_STUB_GET_COMMENTS the card read; KB_STUB_GET_BODY replaces the whole body of that read.
# NOT_FOUND_BODY is the API's real 404 body: valid JSON without `.data`, so a reader that only asks
# whether the body parses takes it for an empty success.
NOT_FOUND_BODY='{"message":"The route api/v3/tasks/505/comments could not be found.","exception":"Symfony\\Component\\HttpKernel\\Exception\\NotFoundHttpException","file":"/app/vendor/laravel/framework/src/Illuminate/Routing/AbstractRouteCollection.php","line":44,"trace":[{"function":"handleMatchedRoute"}]}'
KB_STUB_CREATED='{"data":{"id":13,"task_id":505,"user_id":2238,"content":"x","deleted_at":null,"created_at":"2026-08-12T23:40:36+00:00","updated_at":"2026-08-12T23:40:36+00:00"}}'
# The default card carries the comment that the POST echoes (id 13), because `comment` reads it back.
# In a variable: inside `${…:-…}` the first `}` would end the JSON.
KB_STUB_CARD_COMMENTS='[{"id":13,"task_id":505,"user_id":2238,"content":"x","deleted_at":null,"created_at":"t","updated_at":"t"}]'
export NOT_FOUND_BODY KB_STUB_CREATED KB_STUB_CARD_COMMENTS
kb_stub_route() {
    local method="$1" url="$2"
    case "$method $url" in
        "POST "*/tasks/*/comments.json)
            printf '%s\n%s' "${KB_STUB_POST_HTTP:-201}" \
                "${KB_STUB_POST_BODY:-$KB_STUB_CREATED}" ;;
        "GET "*/tasks/search.json*)
            printf '200\n{"data":[{"id":505,"name":"probe"}]}' ;;
        # The trailing `*` also takes the read-back, /tasks/505.json?trashed=1.
        "GET "*/tasks/*.json*)
            if [[ -n "${KB_STUB_GET_BODY_FILE:-}" ]]; then
                printf '%s\n' "${KB_STUB_GET_HTTP:-200}"; cat "$KB_STUB_GET_BODY_FILE"
            elif [[ -n "${KB_STUB_GET_BODY:-}" ]]; then
                printf '%s\n%s' "${KB_STUB_GET_HTTP:-200}" "$KB_STUB_GET_BODY"
            else
                printf '%s\n{"data":{"id":505,"name":"probe","comments":%s}}' \
                    "${KB_STUB_GET_HTTP:-200}" "${KB_STUB_GET_COMMENTS:-$KB_STUB_CARD_COMMENTS}"
            fi ;;
    esac
}
export -f kb_stub_route

CPATH="/tasks/505/comments.json"

echo "-- comment: path, method, and the MEASURED flat body key --"
kbc comment --task 505 --content 'hello there'
eq "comment → rc 0"                              "0" "$rc"
eq "comment → exactly one POST to the .json comments path" "1" "$(kb_stub_count POST "$CPATH")"
eq "comment → and exactly one read-back of the card"       "1" "$(kb_stub_count GET '/tasks/505.json?trashed=1')"
eq "comment → and no other request at all"       "2" "$(kb_stub_total)"
# The key set, not a contains: the wrapped {"comment":{…}} form, which the API refuses, holds the
# text too.
eq "comment → body is FLAT, exactly {content}"   '["content"]' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c 'keys')"
eq "comment → body carries the text verbatim"    '"hello there"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
eq "comment → prints the CREATED comment id on stdout" "13" "$out"

echo "-- comment: --content-file reaches the body, multi-line included --"
printf 'file line 1\nfile line 2\n' > "$TMP/c.txt"
kbc comment --task 505 --content-file "$TMP/c.txt"
eq "--content-file → rc 0"                       "0" "$rc"
# Newlines inside the text are kept; every trailing one is trimmed, as the help says.
eq "--content-file → the file's text is the body, trailing newline TRIMMED" \
   '"file line 1\nfile line 2"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
printf 'file line 1\nfile line 2\n\n\n' > "$TMP/trail.txt"
kbc comment --task 505 --content-file "$TMP/trail.txt"
eq "--content-file → ALL trailing newlines are trimmed, not just one" \
   '"file line 1\nfile line 2"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"

echo "-- comment: a CRLF file does not put \\r on the wire --"
# Unnormalized, each \r would be printed as `?` by the reader.
printf 'crlf line 1\r\ncrlf line 2\r\n' > "$TMP/crlf.txt"
kbc comment --task 505 --content-file "$TMP/crlf.txt"
eq "CRLF --content-file → rc 0"                  "0" "$rc"
eq "CRLF → the wire body has LF line breaks and no \\r at all" \
   '"crlf line 1\ncrlf line 2"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
kbc comment --task 505 --content "$(printf 'inline 1\r\ninline 2')"
eq "CRLF --content → the same LF body"           '"inline 1\ninline 2"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
# A lone \r is a control character, not a line ending; the reader's filter owns it.
kbc comment --task 505 --content "$(printf 'lone\rcarriage')"
eq "a LONE \\r is left for the renderer's sanitizer, not rewritten here" \
   '"lone\rcarriage"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"

echo "-- comment: the card number is trimmed, and nothing else names a card --"
kbc comment --task $' 505\t' --content x
eq "a padded card number → POSTs to that card"   "0|1" "$rc|$(kb_stub_count POST "$CPATH")"
kbc comment --task EXT-9 --content x
eq "a ref that is not a number → rc 2, nothing sent" "2|0" "$rc|$(kb_stub_total)"

echo "-- comment: the refusals, each with NO request at all --"
kbc comment --task 505 --content x --content-file "$TMP/c.txt"
eq "--content + --content-file → rc 2"           "2" "$rc"
eq "…names both flags"                           "true" "$(has 'mutually exclusive' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
kbc comment --task 505
eq "neither --content nor --content-file → rc 2" "2" "$rc"
# `--content` is a substring of `--content-file`, so it must match with no flag character after it.
eq "…names both flags — and --content on its OWN, not just inside --content-file" "true" \
   "$(/usr/bin/grep -Eq -- '(^|[^[:alnum:]_-])--content([^[:alnum:]_-]|$)' <<<"$err" \
      && /usr/bin/grep -qF -- '--content-file' <<<"$err" && echo true || echo false)"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
kbc comment --task 505 --content ""
eq "--content \"\" → rc 2 (the empty-value class)" "2" "$rc"
eq "…names the flag"                             "true" "$(has '--content requires a non-empty value' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
kbc comment --task 505 --content-file "$TMP/nope.txt"
eq "--content-file missing → rc 2"               "2" "$rc"
eq "…names the path"                             "true" "$(has "$TMP/nope.txt" "$err")"
# By its wording: without this guard the `cat` failure would also end at rc 2 and name the path.
eq "…via the readability guard, not the cat fallback" "true" "$(has 'is not readable' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
: > "$TMP/empty.txt"
kbc comment --task 505 --content-file "$TMP/empty.txt"
eq "--content-file with no text → rc 2"          "2" "$rc"
eq "…says the file holds no comment text"        "true" "$(has 'holds no comment text' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
# The server trims before it validates, so a whitespace-only text would be a POST that is always
# refused, at rc 1. The local check must test the trimmed value.
printf ' \t\n \n' > "$TMP/blank.txt"
kbc comment --task 505 --content-file "$TMP/blank.txt"
eq "--content-file of only whitespace → rc 2"    "2" "$rc"
eq "…says the file holds no comment text"        "true" "$(has 'holds no comment text' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
kbc comment --task 505 --content '   '
eq "--content of only whitespace → rc 2"         "2" "$rc"
eq "…says it holds no comment text"              "true" "$(has 'holds no comment text' "$err")"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
kbc comment --task 505 --content $'\v\f'
eq "--content of only VT/FF → rc 2 (kb_is_blank's set)" "2" "$rc"
eq "…and issues no request"                      "0" "$(kb_stub_total)"
# Only the check is trimmed, not the text that is sent.
kbc comment --task 505 --content '  indented body'
eq "leading whitespace is content, not emptiness → rc 0" "0" "$rc"
eq "…and the body keeps it verbatim"             '"  indented body"' \
   "$(kb_stub_bodies POST "$CPATH" | jq -c '.content')"
kbc comment --content x
eq "comment without --task → rc 2"               "2" "$rc"
kbc comment --task 505 --content x
eq "control: a valid comment DOES reach the POST" "1" "$(kb_stub_count POST "$CPATH")"

echo "-- comment: the echoed id is READ BACK in the card's own comments array --"
# The card's own `comments` array is the only place a comment can be read, and it is complete, so an
# absence there is a real one.
KB_STUB_GET_COMMENTS='[]' kbc comment --task 505 --content x
eq "posted id absent from the card's comments → rc 1" "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'HARD FAILURE' "$err")"
eq "…and never prints the id it could not confirm" "" "$out"
KB_STUB_GET_HTTP=403 kbc comment --task 505 --content x
eq "card unreadable after the POST → rc 3"       "3" "$rc"
eq "…named as an UNVERIFIED WRITE"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and prints no id"                           "" "$out"
KB_STUB_GET_BODY='<html>502</html>' kbc comment --task 505 --content x
eq "card re-read is a 2xx carrying no card → rc 3" "3" "$rc"
eq "…and leaks no raw jq parse error"            "false" "$(has 'parse error' "$err")"
# Linux caps one argument at 131072 bytes: a card handed to jq in argv would make a comment that landed
# look unverified. From a file, because an exported variable of that size could not be passed either.
jq -nc --argjson c "$KB_STUB_CARD_COMMENTS" '{data: {id: 505, name: "probe", comments: $c, description: ("x" * 140000)}}' \
    > "$TMP/big-card.json"
eq "fixture: the re-read card is over MAX_ARG_STRLEN (witness: the cap is actually crossed)" "true" \
   "$([[ "$(wc -c < "$TMP/big-card.json")" -gt 131072 ]] && echo true || echo false)"
KB_STUB_GET_BODY_FILE="$TMP/big-card.json" kbc comment --task 505 --content x
eq "a landed comment on a >131072 B card → rc 0, not UNVERIFIED" "0" "$rc"
eq "…prints the confirmed comment id"            "13" "$out"
eq "…and says nothing about an UNVERIFIED WRITE" "false" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and jq never fails on its argument list"    "false" "$(has 'Argument list too long' "$err")"
KB_STUB_GET_BODY_FILE="$TMP/big-card.json" KB_STUB_POST_BODY='{"data":{"id":99}}' \
    kbc comment --task 505 --content x
eq "a >131072 B card NOT carrying the posted id → rc 1 (a measurement, not rc 3)" "1" "$rc"
eq "…named as a HARD FAILURE"                    "true" "$(has 'HARD FAILURE' "$err")"
# Read as a stream, the second text would confirm a comment that the first says is absent.
KB_STUB_GET_BODY='{"data":{"id":505,"comments":[]}}{"data":{"id":505,"comments":[{"id":13}]}}' \
    kbc comment --task 505 --content x
eq "a re-read body carrying two JSON texts → rc 3 (not one card, so nothing was measured)" "3" "$rc"
eq "…named as an UNVERIFIED WRITE"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and prints no id"                           "" "$out"

echo "-- comment: an HTTP failure carries the status AND the error body --"
KB_STUB_POST_HTTP=422 \
KB_STUB_POST_BODY='{"message":"The content field is required.","errors":{"content":["The content field is required."]}}' \
    kbc comment --task 505 --content x
eq "422 → rc 1"                                  "1" "$rc"
eq "422 → the status is named"                   "true" "$(has "HTTP 422 on POST $CPATH" "$err")"
eq "422 → the server's error body is echoed"     "true" "$(has 'The content field is required.' "$err")"
eq "422 → nothing on stdout (no id was created)" "" "$out"

echo "-- comment: success is decided on STATUS, never on a parseable body --"
KB_STUB_POST_HTTP=404 KB_STUB_POST_BODY="$NOT_FOUND_BODY" kbc comment --task 505 --content x
eq "404 with parseable JSON → rc 1 (status, not shape)" "1" "$rc"
eq "404 → the status is named"                   "true" "$(has 'HTTP 404' "$err")"
eq "404 → nothing on stdout"                     "" "$out"
# The echoed id is what the read-back looks for.
KB_STUB_POST_HTTP=201 KB_STUB_POST_BODY='{"data":{}}' kbc comment --task 505 --content x
eq "2xx with no comment id → rc 3 (UNVERIFIED WRITE)" "3" "$rc"
eq "…says the write is UNVERIFIED"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and never prints a bare null as an id"      "" "$out"
eq "…and does NOT go on to read a card back for an id it never got" "0" \
   "$(kb_stub_count GET '/tasks/505.json?trashed=1')"
# An unguarded jq here would end the script at jq's rc 5.
KB_STUB_POST_HTTP=200 KB_STUB_POST_BODY='<html><body>502 Bad Gateway</body></html>' \
    kbc comment --task 505 --content x
eq "2xx with a NON-JSON body → rc 3, not jq's rc 5" "3" "$rc"
eq "…says the write is UNVERIFIED"               "true" "$(has 'UNVERIFIED WRITE' "$err")"
eq "…and leaks no raw jq parse error"            "false" "$(has 'parse error' "$err")"
eq "…and never prints anything as an id"         "" "$out"

echo "-- comments: the read side projects the task detail's own array --"
KB_STUB_GET_COMMENTS='[{"id":13,"task_id":505,"user_id":2238,"content":"first","deleted_at":null,"created_at":"2026-08-12T23:40:36+00:00","updated_at":"2026-08-12T23:40:36+00:00"},{"id":14,"task_id":505,"user_id":2238,"content":"second\nline","deleted_at":null,"created_at":"2026-08-12T23:41:12+00:00","updated_at":"2026-08-12T23:41:12+00:00"}]' \
    kbc comments --task 505
eq "comments → rc 0"                             "0" "$rc"
eq "comments → one block per comment"            "2" "$(/usr/bin/grep -c '^comment ' <<<"$out")"
eq "comments → the exact rendered output"        \
   "$(printf 'comment 13 · user 2238 · 2026-08-12T23:40:36+00:00\n  first\ncomment 14 · user 2238 · 2026-08-12T23:41:12+00:00\n  second\n  line')" \
   "$out"
eq "comments → reads the task detail, not a comments route" "1" "$(kb_stub_count_any '/tasks/505.json')"
eq "comments → never GETs the comments path"     "0" "$(kb_stub_count_any "$CPATH")"

echo "-- comments: untrusted content cannot drive the terminal --"
# `ESC[2K ESC[1A` in a comment would erase the header line above it, which says who wrote it.
ESC="$(printf '\033')"
CTRL_COMMENTS="$(jq -nc --arg e "$ESC" \
    '[{id:21,task_id:505,user_id:7,content:("before" + $e + "[2K" + $e + "[1Aimpostor"),deleted_at:null,created_at:"t","updated_at":"t"}]')"
KB_STUB_GET_COMMENTS="$CTRL_COMMENTS" kbc comments --task 505
eq "control chars → rc 0 (rendered, not refused)" "0" "$rc"
eq "control chars → each replaced, text preserved" \
   "$(printf 'comment 21 · user 7 · t\n  before?[2K?[1Aimpostor')" "$out"
eq "control chars → the raw ESC byte is ABSENT from stdout" "0" \
   "$(printf '%s' "$out" | /usr/bin/grep -c -e "$ESC" || true)"
eq "control: that grep DOES find the ESC in the unsanitized fixture" "1" \
   "$(printf '%s' "$CTRL_COMMENTS" | jq -r '.[0].content' | /usr/bin/grep -c -e "$ESC" || true)"
HDR_COMMENTS="$(jq -nc --arg e "$ESC" \
    '[{id:("22" + $e + "[2K"),task_id:505,user_id:7,content:"body",deleted_at:null,created_at:"t\ncomment 99 · user 1 · t","updated_at":"t"}]')"
KB_STUB_GET_COMMENTS="$HDR_COMMENTS" kbc comments --task 505
eq "header control chars → rc 0 (rendered, not refused)" "0" "$rc"
eq "header control chars → the raw ESC byte is ABSENT from stdout" "0" \
   "$(printf '%s' "$out" | /usr/bin/grep -c -e "$ESC" || true)"
eq "control: that grep DOES find the ESC in the unsanitized header fixture" "1" \
   "$(printf '%s' "$HDR_COMMENTS" | jq -r '.[0].id' | /usr/bin/grep -c -e "$ESC" || true)"
eq "header newline → still exactly one comment block" "1" \
   "$(printf '%s' "$out" | /usr/bin/grep -c '^comment ')"
unset ESC CTRL_COMMENTS HDR_COMMENTS

echo "-- comments: an empty array SAYS so, at rc 0 --"
KB_STUB_GET_COMMENTS='[]' kbc comments --task 505
eq "no comments → rc 0"                          "0" "$rc"
eq "no comments → an explicit line, not silence" "kbcard: card 505 has no comments" "$out"

echo "-- comments: a 404 must NOT read as 'no comments' --"
# `.data.comments // []` over the 404 body is [], which would read as "no comments" at rc 0.
KB_STUB_GET_HTTP=404 KB_STUB_GET_COMMENTS='[]' kbc comments --task 505
eq "404 on the detail read → rc 1"               "1" "$rc"
eq "404 → the status is named"                   "true" "$(has 'HTTP 404' "$err")"
eq "404 → does NOT claim the card has no comments" "false" "$(has 'no comments' "$out")"
kbc comments
eq "comments without --task → rc 2"              "2" "$rc"
kbc comments --task 505 --bogus
eq "comments unknown arg → rc 2"                 "2" "$rc"

echo "-- comments / show: a 2xx whose body is not JSON at all --"
NONJSON_BODY='<html><body>502 Bad Gateway</body></html>'
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$NONJSON_BODY" kbc comments --task 505
eq "comments: 2xx NON-JSON body → rc 1, not jq's rc 5" "1" "$rc"
eq "…refuses in kbcard's own words, naming the verb" "true" "$(has 'kbcard: comments' "$err")"
eq "…and leaks no raw jq parse error"            "false" "$(has 'parse error' "$err")"
eq "…and never claims the card has no comments"  "false" "$(has 'no comments' "$out")"
eq "…and prints nothing on stdout"               "" "$out"
# The message may only say what holds on every way into this arm: valid JSON that is not a card, or a
# jq that cannot run, reaches it too, so "could not be parsed" would be wrong.
eq "…states what is true in EVERY arm: nothing could be read out of the body" "true" \
   "$(has 'no comment list could be read out of its body' "$err")"
eq "…and does NOT claim the body could not be parsed" "false" "$(has 'could not be parsed' "$err")"
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY='[]' kbc comments --task 505
eq "comments: 2xx of VALID JSON that is not a card → rc 1" "1" "$rc"
eq "…same true-in-every-arm wording"             "true" \
   "$(has 'no comment list could be read out of its body' "$err")"
eq "…and does NOT claim the body could not be parsed" "false" "$(has 'could not be parsed' "$err")"
eq "…and never claims the card has no comments"  "false" "$(has 'no comments' "$out")"
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$NONJSON_BODY" kbc show --task 505
eq "show: 2xx NON-JSON body → rc 1, not jq's rc 5" "1" "$rc"
eq "…refuses in kbcard's own words, naming the verb" "true" "$(has 'kbcard: show' "$err")"
eq "…and leaks no raw jq parse error"            "false" "$(has 'parse error' "$err")"
eq "…and prints nothing on stdout"               "" "$out"
eq "…states what is true in EVERY arm: no card could be read out of the body" "true" \
   "$(has 'no card could be read out of its body' "$err")"
eq "…and does NOT claim the body could not be parsed" "false" "$(has 'could not be parsed' "$err")"
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY='[]' kbc show --task 505
eq "show: 2xx of VALID JSON that is not a card → rc 1" "1" "$rc"
eq "…same true-in-every-arm wording"             "true" \
   "$(has 'no card could be read out of its body' "$err")"
eq "…and prints nothing on stdout"               "" "$out"
# A space, because the route tests KB_STUB_GET_BODY with `-n`; jq yields nothing from either.
KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY=' ' kbc show --task 505
eq "show: an EMPTY 2xx body → rc 1, never a silent success" "1" "$rc"
eq "…and says so rather than exiting 0 with no output" "true" \
   "$(has 'no card could be read out of its body' "$err")"
kbc show --task 505
eq "control: show on a well-formed body → rc 0"  "0" "$rc"
eq "control: …and returns the card"              "505" "$(jq -r '.id' <<<"$out")"

echo "-- comments / show: a 2xx that PARSES but carries no card object (card#10489) --"
# Valid JSON that is not one card: no `.data`, one that is null or not an object, a `comments` that is
# not a list (`//` replaces `false` as well as null), and two JSON texts, also where only one of them
# is a card. jq streams, so a filter per text would answer for the card and drop the other.
for body in '{"message":"session expired"}' '{"data":null}' '{"data":"str"}' \
            '{"data":{"id":505,"comments":false}}' \
            '{"data":{"id":505,"comments":[]}}{"data":{"id":505,"comments":[]}}' \
            '{"message":"session expired"}{"data":{"id":505,"comments":[]}}' \
            '{"data":{"id":505,"comments":false}}{"data":{"id":505,"comments":[]}}' \
            '{"data":{"id":505,"comments":[]}}<html>502</html>'; do
    KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$body" kbc comments --task 505
    eq "comments on $body → rc 1"                 "1" "$rc"
    eq "…never claims the card has no comments"   "false" "$(has 'no comments' "$out")"
    eq "…prints nothing on stdout"                "" "$out"
    eq "…refuses in the true-in-every-arm wording" "true" \
       "$(has 'no comment list could be read out of its body' "$err")"
done
for body in '{"message":"session expired"}' '{"data":null}' '{"data":"str"}' \
            '{"data":{"id":505}}{"data":{"id":505}}' \
            '{"message":"session expired"}{"data":{"id":505}}' \
            '{"data":{"id":505}}<html>502</html>'; do
    KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$body" kbc show --task 505
    eq "show on $body → rc 1"                     "1" "$rc"
    eq "…prints nothing on stdout (no 'null')"    "" "$out"
    eq "…refuses in the true-in-every-arm wording" "true" \
       "$(has 'no card could be read out of its body' "$err")"
done
# A card whose comments are null or absent was read, and has none.
for body in '{"data":{"id":505,"comments":null}}' '{"data":{"id":505}}'; do
    KB_STUB_GET_HTTP=200 KB_STUB_GET_BODY="$body" kbc comments --task 505
    eq "control: comments on $body → rc 0"        "0" "$rc"
    eq "control: …says the card has no comments"  "kbcard: card 505 has no comments" "$out"
done

_summary "kbcard-comment-selftest"
