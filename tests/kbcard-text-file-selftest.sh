#!/usr/bin/env bash
# kbcard-text-file-selftest.sh — `--name-file` and `--description-file`, and the rules they share with
# `--name` and `--description`. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

echo "== --name-file / --description-file — text that never meets a shell (card#6648) =="
# `--description "$TEXT"` passes text written by others through the caller's shell, which runs a
# `$(…)` in it before kbcard starts. A file never meets a shell, so what is checked is that the bytes
# in the file are the bytes on the wire.
_mktmp_scratch --home
kb_stub_scrub_env
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48'
kb_stub_install

TA_CARD='{"data":{"id":505,"name":"probe","workflow_stage_id":48,"board_id":42,"tags":[]}}'
export TA_CARD
kb_stub_route() {
    local method="$1" url="$2"
    case "$method $url" in
        "POST "*/tasks.json)        printf '201\n%s' "$TA_CARD" ;;
        "GET "*/tasks/search.json*) printf '200\n{"data":[{"id":505,"name":"probe"}]}' ;;
        "PATCH "*/tasks/*.json)     printf '200\n%s' "$TA_CARD" ;;
        "GET "*/tasks/*.json)       printf '200\n%s' "$TA_CARD" ;;
    esac
}
export -f kb_stub_route

# Single quotes: only the program under test could expand this.
TA_INJ='pre-$(id -u)-post `date` ${HOME} $((6*7))'
TA_INJ_JSON="$(jq -cn --arg s "$TA_INJ" '$s')"
printf '%s\n' "$TA_INJ" > "$TMP/inj.txt"
printf 'plain text\n'   > "$TMP/plain.txt"
printf 'trail\n\n\n'    > "$TMP/trail.txt"
printf 'c1\r\nc2\r\n'   > "$TMP/crlf.txt"
printf ' \t\n \n'       > "$TMP/blank.txt"
: >                       "$TMP/empty.txt"
mkdir -p "$TMP/adir"
TA_EM3=$'\xe2\x80\x83'                              # U+2003 EM SPACE
TA_EM3_JSON="$(jq -cn --arg s "$TA_EM3" '$s')"

# ta <verb> <field> <args…> — run the verb with the arguments it requires plus <args…>, and record
# where its write goes. For `name`, --name is left out, because that flag is under test.
ta() {
    local verb="$1" field="$2"; shift 2
    case "$verb" in
        create-card)
            TA_METHOD=POST; TA_PATH='/tasks.json'
            if [[ "$field" == name ]]; then kbc create-card --type fr "$@"
            else kbc create-card --type fr --name probe "$@"; fi ;;
        patch)
            TA_METHOD=PATCH; TA_PATH='/tasks/505.json'
            kbc patch --task 505 "$@" ;;
    esac
}
# ta_wire <field> — the value that the last write sent, as JSON.
ta_wire() { kb_stub_bodies "$TA_METHOD" "$TA_PATH" | jq -c ".$1"; }

for _verb in create-card patch; do
  for _field in name description; do
    _f="--$_field"; _ff="--$_field-file"
    _L="$_verb $_ff"

    ta "$_verb" "$_field" "$_ff" "$TMP/inj.txt"
    eq "$_L: rc 0"                                    "0" "$rc"
    eq "$_L: the file's text is BYTE-EXACT on the wire" "$TA_INJ_JSON" "$(ta_wire "$_field")"
    # Independent of the equality above: an expansion would have consumed the command substitution.
    eq "$_L: …the command substitution rides as TEXT, unexpanded" "true" \
       "$(has '$(id -u)' "$(ta_wire "$_field")")"
    eq "$_L: …in exactly one write"                   "1" "$(kb_stub_count "$TA_METHOD" "$TA_PATH")"
    # create-card also reads its board once, for the twin check.
    _reads=0; [[ "$_verb" == create-card ]] && _reads=1
    eq "$_L: …the only other request is the twin check's board read" "$_reads" "$(kb_stub_count GET /tasks/search.json)"
    eq "$_L: …and no other request at all"            "$((1 + _reads))" "$(kb_stub_total)"

    ta "$_verb" "$_field" "$_f" inline "$_ff" "$TMP/plain.txt"
    eq "$_L + $_f → rc 2"                             "2" "$rc"
    eq "$_L + $_f → names them mutually exclusive"    "true" "$(has 'mutually exclusive' "$err")"
    eq "$_L + $_f → issues no request"                "0" "$(kb_stub_total)"

    ta "$_verb" "$_field" "$_ff" "$TMP/nope.txt"
    eq "$_L missing → rc 2"                           "2" "$rc"
    eq "$_L missing → via the readability guard"      "true" "$(has 'is not readable' "$err")"
    eq "$_L missing → names the path"                 "true" "$(has "$TMP/nope.txt" "$err")"
    eq "$_L missing → issues no request"              "0" "$(kb_stub_total)"

    # A directory passes the `-r` test but cannot be read. Not a chmod-000 file: root could read that.
    ta "$_verb" "$_field" "$_ff" "$TMP/adir"
    eq "$_L unreadable → rc 2"                        "2" "$rc"
    eq "$_L unreadable → via the cat fallback"        "true" "$(has 'could not be read' "$err")"
    eq "$_L unreadable → issues no request"           "0" "$(kb_stub_total)"

    # `-` does not mean stdin here, and the message says only that: `/dev/stdin` is a readable path and
    # works.
    ta "$_verb" "$_field" "$_ff" -
    eq "$_L - → rc 2"                                 "2" "$rc"
    eq "$_L - → names the token, not a stdin ban"     "true" "$(has "'-' is not a stdin token" "$err")"
    eq "$_L - → issues no request"                    "0" "$(kb_stub_total)"

    ta "$_verb" "$_field" "$_ff" "$TMP/blank.txt"
    eq "$_L whitespace-only → rc 2"                   "2" "$rc"
    eq "$_L whitespace-only → names the field's text" "true" "$(has "holds no $_field text" "$err")"
    eq "$_L whitespace-only → issues no request"      "0" "$(kb_stub_total)"

    ta "$_verb" "$_field" "$_ff" "$TMP/empty.txt"
    eq "$_L empty file → rc 2"                        "2" "$rc"
    eq "$_L empty file → names the field's text"      "true" "$(has "holds no $_field text" "$err")"
    eq "$_L empty file → issues no request"           "0" "$(kb_stub_total)"

    ta "$_verb" "$_field" "$_ff" ""
    eq "$_L \"\" → rc 2 (the empty-value class)"      "2" "$rc"
    eq "$_L \"\" → names the flag"                    "true" \
       "$(has "$_ff requires a non-empty value" "$err")"

    ta "$_verb" "$_field" "$_ff" "$TMP/trail.txt"
    eq "$_L → ALL trailing newlines are trimmed"      '"trail"' "$(ta_wire "$_field")"
    ta "$_verb" "$_field" "$_ff" "$TMP/crlf.txt"
    eq "$_L → CRLF is normalized to LF, no \\r on the wire" '"c1\nc2"' "$(ta_wire "$_field")"

    # Both halves refuse a text without content. Sent, a blank --description would clear the field at
    # rc 0, because the board turns blank text into null; a blank --name would come back as HTTP 422.
    ta "$_verb" "$_field" "$_f" '   '
    eq "$_verb $_f whitespace-only → rc 2"            "2" "$rc"
    eq "$_verb $_f whitespace-only → names the field's text" "true" \
       "$(has "holds no $_field text" "$err")"
    eq "$_verb $_f whitespace-only → issues no request" "0" "$(kb_stub_total)"
    # An inline value is not normalized, so the blank check itself must see \r and \n as blank.
    ta "$_verb" "$_field" "$_f" $'\r\n\r\n'
    eq "$_verb $_f CRLF-only → rc 2, same refusal"    "2" "$rc"
    eq "$_verb $_f CRLF-only → issues no request"     "0" "$(kb_stub_total)"

    # Apart from that check, an inline value goes out byte for byte; only a file is normalized.
    ta "$_verb" "$_field" "$_f" "$(printf 'i1\r\ni2')"
    eq "$_verb $_f CRLF → reaches the wire verbatim, unnormalized" '"i1\r\ni2"' \
       "$(ta_wire "$_field")"
    ta "$_verb" "$_field" "$_f" $'nm\n\n'
    eq "$_verb $_f trailing newlines → ride UNTRIMMED" '"nm\n\n"' "$(ta_wire "$_field")"
    ta "$_verb" "$_field" "$_f" '  padded  '
    eq "$_verb $_f padded text → rc 0"                "0" "$rc"
    eq "$_verb $_f padded text → its padding is CONTENT, on the wire" '"  padded  "' \
       "$(ta_wire "$_field")"
    # Blank means six ASCII characters. `[[:space:]]` would depend on the caller's locale: it holds
    # U+2003 under en_US.UTF-8 and not under C.
    ta "$_verb" "$_field" "$_f" "$TA_EM3"
    eq "$_verb $_f U+2003-only → rc 0, a non-ASCII blank is CONTENT" "0" "$rc"
    eq "$_verb $_f U+2003-only → rides to the wire verbatim" "$TA_EM3_JSON" "$(ta_wire "$_field")"
    for _vf in $'\v' $'\f'; do
      _vfn="$(jq -cn --arg s "$_vf" '$s')"
      ta "$_verb" "$_field" "$_f" "$_vf"
      eq "$_verb $_f $_vfn-only → rc 2"                "2" "$rc"
      eq "$_verb $_f $_vfn-only → names the field's text" "true" "$(has "holds no $_field text" "$err")"
      eq "$_verb $_f $_vfn-only → issues no request"   "0" "$(kb_stub_total)"
    done
  done
done
unset _verb _field _f _ff _L _vf _vfn TA_EM3 TA_EM3_JSON

ta create-card description
eq "create-card with no description flag → rc 0"     "0" "$rc"
eq "…and no description key on the wire at all"      "false" \
   "$(kb_stub_bodies POST '/tasks.json' | jq -c 'has("description")')"
kbc patch --task 505 --dl DL-12
eq "patch with neither text flag → rc 0"             "0" "$rc"
eq "…and neither key on the wire"                    "false,false" \
   "$(kb_stub_bodies PATCH '/tasks/505.json' | jq -r '[has("name"),has("description")] | join(",")')"
kbc create-card --type fr
eq "create-card with neither --name nor --name-file → rc 2" "2" "$rc"
eq "…and names both spellings"                       "true" "$(has '--name or --name-file required' "$err")"
eq "…and issues no request"                          "0" "$(kb_stub_total)"

# `--content-file` goes through the same resolver.
kbc comment --task 505 --content-file -
eq "comment --content-file - → rc 2"                 "2" "$rc"
eq "…names the token, not a stdin ban"               "true" "$(has "'-' is not a stdin token" "$err")"
eq "…and issues no request"                          "0" "$(kb_stub_total)"

_summary "kbcard-text-file-selftest"
