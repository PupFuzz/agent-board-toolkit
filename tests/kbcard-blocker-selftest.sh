#!/usr/bin/env bash
# kbcard-blocker-selftest.sh — setting and clearing a field with `kbcard patch`: `--block-reason` and
# `--unblock`, `--description` and `--clear-description`. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

echo "== patch --block-reason / --unblock — the blocker a burn-down can render (card#9213) =="
# The API leaves a key alone when it is absent and clears the field when it is null, so each check
# reads `[has, value]`; the value alone cannot tell the two apart. The type check is about the request
# only: the board would turn an empty string into null by itself.
_mktmp_scratch --home
kb_stub_scrub_env
kb_stub_board_config dev 42 \
    'export KB_STAGE_BACKLOG=48' \
    'export KB_STAGE_IN_REVIEW=50'
kb_stub_install

# The card already carries a reason, so that the echo shows "left alone" and "cleared" differently.
kb_stub_route() {
    local method="$1" url="$2" body="$3"
    case "$method $url" in
        "PATCH "*/tasks/606.json)
            printf '200\n'
            jq -cn --argjson b "$body" \
                '{data: ({id:606,name:"probe",workflow_stage_id:48,tags:["type:task"],block_reason:"OLD REASON"} + $b)}' ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route

# bbody — the block_reason of the last PATCH, as [has, value].
bbody() { kb_stub_bodies PATCH /tasks/606.json | jq -c '[has("block_reason"), .block_reason]'; }

REASON='blocked behind card#8300 — the D2 surface it needs does not exist yet'

# --- setting it
kbc patch --task 606 --block-reason "$REASON"
eq "patch --block-reason → rc 0"                  "0" "$rc"
eq "…the WIRE carries the reason verbatim"        "[true,\"$REASON\"]" "$(bbody)"
eq "…and the echo carries what the server recorded" "\"$REASON\"" "$(jq -c '.block_reason' <<<"$out")"

# --- clearing it
kbc patch --task 606 --unblock
eq "patch --unblock → rc 0"                       "0" "$rc"
eq "…writes the key PRESENT and null"             '[true,null]' "$(bbody)"
eq "…and it is a JSON null, NOT an empty string"  '"null"' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c '.block_reason | type')"
eq "…and the ECHO shows it cleared, key present"  '[true,null]' \
   "$(jq -c '[has("block_reason"), .block_reason]' <<<"$out")"

# --- control: a patch without the flag leaves the field alone
kbc patch --task 606 --dl DL-7
eq "a patch naming NEITHER flag leaves the key absent" '[false,null]' "$(bbody)"
# A `null` in the echo of an unrelated patch would read as a claim about the blocker.
eq "…and the echo does not mention block_reason at all" "false" \
   "$(jq -c 'has("block_reason")' <<<"$out")"

# --- nothing else is sent: the API replaces `tags` whole
kbc patch --task 606 --block-reason "$REASON"
eq "a block_reason patch sends that key and NOTHING else" '["block_reason"]' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c 'keys')"
kbc patch --task 606 --unblock
eq "…and so does the clear"                       '["block_reason"]' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c 'keys')"
kbc patch --task 606 --block-reason "$REASON" --dl DL-7
eq "block_reason rides the task object, never task.payload" "false" \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c '(.payload // {}) | has("block_reason")')"
eq "…and a co-passed --dl still stamps"           '"DL-0007"' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c '.payload.dl_number')"

# --- the refusals, all before any request
kbc patch --task 606 --block-reason "$REASON" --unblock
eq "--block-reason + --unblock → rc 2"            "2" "$rc"
eq "…NOT ONE request was issued"                  "0" "$(kb_stub_total)"
eq "…and it names both spellings"                 "true" "$(has '--block-reason and --unblock' "$err")"

# The check must read the resolved text, or the file form would slip past it.
printf 'blocked on something\n' > "$TMP/excl.txt"
kbc patch --task 606 --block-reason-file "$TMP/excl.txt" --unblock
eq "--block-reason-file + --unblock → rc 2"       "2" "$rc"
eq "…named as the same exclusion"                 "true" "$(has '--block-reason and --unblock' "$err")"
eq "…and cost no traffic"                         "0" "$(kb_stub_total)"

kbc patch --task 606 --block-reason "$REASON" --block-reason-file /dev/null
eq "--block-reason + --block-reason-file → rc 2"  "2" "$rc"
eq "…mutually exclusive, by name"                 "true" "$(has '--block-reason and --block-reason-file are mutually exclusive' "$err")"
eq "…and cost no traffic"                         "0" "$(kb_stub_total)"

kbc patch --task 606 --block-reason-file "$TMP/no-such-file"
eq "--block-reason-file missing → rc 2"           "2" "$rc"
# An unknown flag is also rc 2 with no request; the message says which refusal this is.
eq "…named as the unreadable file it is"          "true" "$(has 'is not readable' "$err")"
eq "…and cost no traffic"                         "0" "$(kb_stub_total)"

# --- the file form is normalized like the other text files
printf 'blocked on the host provisioning ticket\r\n' > "$TMP/reason.txt"
kbc patch --task 606 --block-reason-file "$TMP/reason.txt"
eq "--block-reason-file → rc 0"                   "0" "$rc"
eq "…CRLF folded and the trailing newline trimmed" '[true,"blocked on the host provisioning ticket"]' "$(bbody)"

# Inline too, unlike --name and --description.
kbc patch --task 606 --block-reason "$(printf 'i1\r\ni2')"
eq "an INLINE --block-reason folds CRLF to LF"    '[true,"i1\ni2"]' "$(bbody)"
kbc patch --task 606 --block-reason $'trailing newlines are trimmed\n\n'
eq "…and trims its trailing newlines"             '[true,"trailing newlines are trimmed"]' "$(bbody)"

printf '   \n\n' > "$TMP/blank.txt"
kbc patch --task 606 --block-reason-file "$TMP/blank.txt"
eq "a whitespace-only --block-reason-file → rc 2" "2" "$rc"
eq "…named as holding no text"                    "true" "$(has 'holds no block-reason text' "$err")"
eq "…and cost no traffic"                         "0" "$(kb_stub_total)"

# The board turns a blank reason into null, so the card would stay unblocked while the command reports
# success. Both halves must refuse it.
for _ws in " " "$(printf '\t\t')" "$(printf ' \n ')" $'\v' $'\f'; do
    kbc patch --task 606 --block-reason "$_ws"
    eq "a whitespace-only --block-reason → rc 2"  "2" "$rc"
    eq "…named as holding no text"                "true" "$(has 'holds no block-reason text' "$err")"
    eq "…and cost no traffic"                     "0" "$(kb_stub_total)"
done
printf ' \t \n' > "$TMP/ws.txt"
kbc patch --task 606 --block-reason-file "$TMP/ws.txt"; _ws_file_rc="$rc"
kbc patch --task 606 --block-reason "$(printf ' \t ')"; _ws_inline_rc="$rc"
eq "inline and file halves agree on whitespace-only" "$_ws_file_rc" "$_ws_inline_rc"
# Control: two failures would agree as well.
printf '  leading space is CONTENT, not blankness\n' > "$TMP/real.txt"
kbc patch --task 606 --block-reason-file "$TMP/real.txt"
eq "…and both accept a reason that HAS text (control)" '[true,"  leading space is CONTENT, not blankness"]' "$(bbody)"

# --- quotes and backslashes: a value spliced into the JSON by hand passes every check above
QREASON='blocked: the check greps "\bfoo\b" and dies on a \ in the path — see "notes"'
kbc patch --task 606 --block-reason "$QREASON"
eq "a reason carrying quotes and backslashes → rc 0" "0" "$rc"
eq "…rides as ONE JSON string, byte-exact"           "$QREASON" \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -r '.block_reason')"
eq "…and the body is still parseable, that key only" '["block_reason"]' \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c 'keys')"

# --- the length limit is the board's: sent whole, never shortened, because a shortened reason is
# another sentence
LONG="$(printf 'x%.0s' $(seq 1 300))"
kbc patch --task 606 --block-reason "$LONG"
eq "an over-cap reason is not refused by the CLI"  "0" "$rc"
eq "…and rides UNTRUNCATED, at its own length"     "300" \
   "$(kb_stub_bodies PATCH /tasks/606.json | jq -c '.block_reason | length')"

unset -f bbody kb_stub_route
unset REASON LONG QREASON _ws _ws_file_rc _ws_inline_rc

# ---------------------------------------------------------------------------
echo "== patch --clear-description — the clearer the blank refusal made necessary (card#9222) =="
# A blank --description is refused, so this flag is the only way to clear the field. As above, the
# type check is about the request only.
_fresh_home
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48'
kb_stub_install

kb_stub_route() {
    local method="$1" url="$2" body="$3"
    case "$method $url" in
        "PATCH "*/tasks/707.json)
            printf '200\n'
            jq -cn --argjson b "$body" \
                '{data: ({id:707,name:"probe",workflow_stage_id:48,tags:["type:task"],description:"OLD BODY"} + $b)}' ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route

# dbody — the description of the last PATCH, as [has, value].
dbody() { kb_stub_bodies PATCH /tasks/707.json | jq -c '[has("description"), .description]'; }

kbc patch --task 707 --clear-description
eq "patch --clear-description → rc 0"              "0" "$rc"
eq "…writes the key PRESENT and null"              '[true,null]' "$(dbody)"
eq "…and it is a JSON null, NOT an empty string"   '"null"' \
   "$(kb_stub_bodies PATCH /tasks/707.json | jq -c '.description | type')"
eq "…sends that key and NOTHING else"              '["description"]' \
   "$(kb_stub_bodies PATCH /tasks/707.json | jq -c 'keys')"
# The usual echo is `.description // ""`, which would print the null as an empty text.
eq "…and the ECHO shows the null, key present"     '[true,null]' \
   "$(jq -c '[has("description"), .description]' <<<"$out")"

# --- controls: the setter still sets, and a patch without either flag leaves the field alone
kbc patch --task 707 --description 'a body that is really there'
eq "patch --description still writes its text"     '[true,"a body that is really there"]' "$(dbody)"
eq "…and its echo still carries the field"         "true" \
   "$(jq -c 'has("description")' <<<"$out")"
kbc patch --task 707 --dl DL-7
eq "a patch naming neither leaves the key ABSENT"  '[false,null]' "$(dbody)"

# --- the refusals, all before any request
kbc patch --task 707 --description 'text' --clear-description
eq "--description + --clear-description → rc 2"    "2" "$rc"
eq "…names both spellings"                         "true" \
   "$(has '--description and --clear-description are mutually exclusive' "$err")"
eq "…and NOT ONE request was issued"               "0" "$(kb_stub_total)"
# The message must name the flag that was typed, the file form here.
printf 'a body from a file\n' > "$TMP/desc.txt"
kbc patch --task 707 --description-file "$TMP/desc.txt" --clear-description
eq "--description-file + --clear-description → rc 2" "2" "$rc"
eq "…named as the FILE half, which is what was passed" "true" \
   "$(has '--description-file and --clear-description are mutually exclusive' "$err")"
eq "…and cost no traffic"                          "0" "$(kb_stub_total)"
# A new card has nothing to clear; a flag that is accepted and ignored would look like one that works.
kbc create-card --type fr --name probe --clear-description
eq "create-card --clear-description → rc 2"        "2" "$rc"
eq "…refused BY NAME as an unknown arg"            "true" \
   "$(has "unknown arg '--clear-description'" "$err")"
eq "…and cost no traffic"                          "0" "$(kb_stub_total)"

_summary "kbcard-blocker-selftest"
