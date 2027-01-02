#!/usr/bin/env bash
# kbcard-help-selftest.sh — `kbcard help`: the short list, one verb's text, and what is NOT a help
# request. It covers:
#   - every spelling of the request, run with no board env, no token and a curl that fails;
#   - the dispatch, the help markers, the short list and the sections name the same verbs, with a
#     broken copy of kbcard for each way they can disagree;
#   - the topics are the expected ones, and no name stands for two things;
#   - `--help` / `-h` as the VALUE of a flag stays a value, and the arm that decides this names
#     exactly the flags that take none;
#   - the refusal of an unknown argument names the verb and exactly the options that verb parses.
# Beyond those options, it says nothing about whether the help text is accurate.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
_mktmp_scratch --home
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"
kb_stub_scrub_env

# ---------------------------------------------------------------------------
echo "== help needs no board env, no token and no network =="
mkdir -p "$TMP/nohome" "$TMP/nonet"
printf '%s\n' '#!/bin/sh' "echo called >> '$TMP/nonet/log'" 'exit 7' > "$TMP/nonet/curl"
chmod +x "$TMP/nonet/curl"

# bare <args…> — kbcard in an environment that holds nothing but an empty HOME and that PATH.
bare() {
    rc=0
    out="$(env -i HOME="$TMP/nohome" PATH="$TMP/nonet:$PATH" "$BIN" "$@" 2>"$TMP/e")" || rc=$?
    err="$(cat "$TMP/e")"
}
bare stages
eq "control: a verb is refused in this environment" "2|" "$rc|$out"
eq "control: …for its missing board env" "true" "$(has 'board env file not readable' "$err")"

bare
list="$out"
eq "no arguments → rc 0, stderr silent" "0|" "$rc|$err"
eq "…the list names the global --board flag" "true" "$(has '--board NAME' "$list")"
eq "…and says how to get more" "true" "$(has 'kbcard help <name>' "$list")"
eq "…and is at most 60 lines" "true" "$([[ "$(wc -l <<<"$list")" -le 60 ]] && echo true || echo false)"
for args in "--help" "-h" "help" "help help" "help --help" "--board nosuch --help"; do
    # shellcheck disable=SC2086  # a deliberate word-split of the spelling under test
    bare $args
    eq "kbcard $args → the short list, rc 0, stderr silent" "0||true" "$rc|$err|$([[ "$out" == "$list" ]] && echo true || echo false)"
done

# `kbcard --board NAME` alone is how a setup checks that a board's config is readable.
bare --board nosuch
eq "--board with an unknown name and no verb → rc 2, stdout empty" "2|" "$rc|$out"
eq "…names the missing board env" "true" "$(has 'board env file not readable' "$err")"
echo 'KB_BOARD_ID=42' > "$TMP/nohome/.kanban-known-board.env"
printf '%s\n' 'KBCARD_API=http://127.0.0.1:1/api' 'KANBAN_EXPECTED_HOST=127.0.0.1' \
    "KBCARD_TOKEN_FILE='$TMP/nohome/token'" > "$TMP/nohome/.kanban-host.env"
bare --board known
eq "--board with a missing token file and no verb → rc 2, stdout empty" "2|" "$rc|$out"
eq "…names the token file" "true" "$(has 'token file not readable' "$err")"
mkdir "$TMP/nohome/token"
bare --board known show --task 5
eq "a token setting that names a folder → rc 2, stdout empty, the one message" \
   "2||kbcard: token file not readable: $TMP/nohome/token" "$rc|$out|$err"
rmdir "$TMP/nohome/token"
echo not-a-token > "$TMP/nohome/token"
bare --board known
eq "--board with a readable config and no verb → the short list, rc 0" "0||true" \
   "$rc|$err|$([[ "$out" == "$list" ]] && echo true || echo false)"

bare help show
show="$out"
eq "help show → rc 0, stderr silent" "0|" "$rc|$err"
eq "…starts at the verb's own line" "  kbcard show --task CARD-NUMBER" "$(head -n1 <<<"$show")"
eq "…and stops before the next verb" "1" "$(grep -c '^  kbcard ' <<<"$show")"
for args in "show --help" "show -h" "--help show" "--board nosuch show --help" "show --task 5 --help"; do
    # shellcheck disable=SC2086
    bare $args
    eq "kbcard $args → the text of help show, rc 0, stderr silent" "0||true" "$rc|$err|$([[ "$out" == "$show" ]] && echo true || echo false)"
done
bare field retype --field x --help
eq "a field subcommand's --help → the field text" "0|  kbcard field list" "$rc|$(head -n1 <<<"$out")"

for args in "help nope" "nope --help"; do
    # shellcheck disable=SC2086
    bare $args
    eq "kbcard $args → rc 2, stdout empty" "2|" "$rc|$out"
    eq "…names the word, a valid verb and kbcard help" "true true true" \
       "$(has "'nope'" "$err") $(has 'create-card, move, ' "$err") $(has 'kbcard help' "$err")"
done
bare help ""
eq "help with an empty name → refused at rc 2" "2||true" "$rc|$out|$(has '<verb> is empty' "$err")"
bare help show list
eq "help with two names → refused at rc 2" "2||true" "$rc|$out|$(has 'takes one verb' "$err")"
eq "curl was never called" "false" "$([[ -e "$TMP/nonet/log" ]] && echo true || echo false)"

# ---------------------------------------------------------------------------
echo "== help all is the whole header block =="
bare help all
eq "help all = the header from Usage: down, without the marker lines" "" \
   "$(diff <(sed -n '/^# Usage:/,/^$/p' "$BIN" | sed '/^# @/d; /^$/d; s/^# \{0,1\}//') <(printf '%s\n' "$out"))"
eq "control: it reaches the last line of the header" "true" "$(has 'KBCARD_DEBUG=1 is how to see its pages' "$out")"

# ---------------------------------------------------------------------------
echo "== the dispatch, the short list and the sections name the same verbs =="
# _help_gaps <kbcard> — one line for every verb the three do not agree on; nothing when they do.
_help_gaps() {
    local dispatch listed v first
    dispatch="$(sed -nE 's/^ +([a-z-]+)\) +cmd_[a-z_]+ "\$@" ;;$/\1/p' "$1" | LC_ALL=C sort)"
    listed="$("$1" help | awk '/^Verbs:/ { on = 1; next } /^$/ { on = 0 } on { print $1 }' | LC_ALL=C sort)"
    [[ -n "$dispatch" ]] || echo "no verb read from the dispatch"
    LC_ALL=C comm -23 <(echo "$dispatch") <(echo "$listed") | sed 's/^/not listed: /'
    LC_ALL=C comm -13 <(echo "$dispatch") <(echo "$listed") | sed 's/^/not dispatched: /'
    "$1" help | awk '/^  [a-z-]+ *$/ { print "no description: " $1 }'
    for v in $dispatch; do
        first="$("$1" help "$v" 2>/dev/null | grep -E "^  kbcard $v( |\$)" || true)"
        [[ -n "$first" ]] || echo "no section: $v"
    done
}
eq "kbcard as shipped: no gap" "" "$(_help_gaps "$BIN")"

mut=""   # set by _rmut
_rmut nomarker '/^# @verb show /d' mut
eq "control: a dispatched verb without a marker is reported" "not listed: show
no section: show" "$(_help_gaps "$mut")"
_rmut ghost 's/^# @verb show /# @verb ghost  no such verb\n&/' mut
eq "control: a listed verb the dispatch lacks is reported" "not dispatched: ghost" "$(_help_gaps "$mut")"
_rmut undispatched '/^ *show) *cmd_show /d' mut
eq "control: a verb dropped from the dispatch is reported" "not dispatched: show" "$(_help_gaps "$mut")"
_rmut nosection '/^#   kbcard show /d' mut
eq "control: a marker with no text of its own verb is reported" "no section: show" "$(_help_gaps "$mut")"
_rmut nosummary 's/^\(# @verb show\) .*/\1/' mut
eq "control: a marker with no description is reported" "true" "$(has 'no description:' "$(_help_gaps "$mut")")"

# ---------------------------------------------------------------------------
echo "== the topics are listed, and no name is used twice =="
# _topics <kbcard> — the topic names in the short list. _twice <kbcard> — every name listed twice.
_topics() { "$1" help | awk '/^More help:/ { on = 1; next } /^$/ { on = 0 } on { print $1 }' | paste -sd' ' -; }
_twice()  { "$1" help | awk '/^[^ ]/ { on = /^(Verbs|More help):/; next } on && NF && seen[$1]++ { print $1 }'; }
eq "the topics are common, exit-codes and debug" "common exit-codes debug" "$(_topics "$BIN")"
eq "no verb or topic name is used twice" "" "$(_twice "$BIN")"

_rmut notopic '/^# @topic debug /d' mut
eq "control: a topic without its marker is missing from the list" "common exit-codes" "$(_topics "$mut")"
_rmut topicverb 's/^# @topic debug /# @topic show /' mut
eq "control: a renamed topic changes the list" "common exit-codes show" "$(_topics "$mut")"
eq "control: a topic with the name of a verb is reported" "show" "$(_twice "$mut")"
_rmut twoverbs 's/^# @verb stages /# @verb list /' mut
eq "control: two verb markers with one name are reported" "list" "$(_twice "$mut")"

# ---------------------------------------------------------------------------
echo "== the arm of flags without a value matches the flags the verbs parse =="
# _flag_arms <source> — every flag a verb's parser has an arm for, one per line. The arm under test
# is not among them: it is the one arm with an empty body.
_flag_arms() {
    sed -nE 's/^ +(--?[a-z][a-z-]*(\|--?[a-z][a-z-]*)*)\)($| +[^ ;].*)/\1/p' "$1" \
        | tr '|' '\n' | grep -vxE -- '-h|--help' | LC_ALL=C sort -u
}
# _novalue_arm <kbcard> — the flags _kbc_wants_help takes to have no value.
_novalue_arm() {
    _fn_src "$1" _kbc_wants_help | sed -nE 's/^ +(--accept[^)]*)\) ;;$/\1/p' | tr '|' '\n' | LC_ALL=C sort
}
_novalue_gaps() { LC_ALL=C comm -3 <(LC_ALL=C comm -23 <(_flag_arms <(_kbc_whole "$1")) <(_value_flags <(_kbc_whole "$1"))) <(_novalue_arm "$1") | tr -d '\t'; }
eq "control: both sides hold real data" "true true" \
   "$(has_line '--dry-run' "$(_flag_arms <(_kbc_whole "$BIN"))") $(has_line '--dry-run' "$(_novalue_arm "$BIN")")"
eq "no flag is missing from the arm or stale in it" "" "$(_novalue_gaps "$BIN")"
_rmut stale 's/|--brief|/|/' mut
eq "control: a flag missing from the arm is reported" "--brief" "$(_novalue_gaps "$mut")"
_rmut extra 's/|--brief|/|--brief|--name|/' mut
eq "control: a flag in the arm that takes a value is reported" "--name" "$(_novalue_gaps "$mut")"

# ---------------------------------------------------------------------------
echo "== --help and -h as the value of a flag stay values =="
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48'
kb_stub_install
kb_stub_route() {
    case "$1 $2" in
        "POST "*/comments.json)  printf '201\n{"data":{"id":9}}' ;;
        "GET "*/tasks/505.json*) printf '200\n{"data":{"id":505,"comments":[{"id":9}]}}' ;;
        *) printf '500\n{}' ;;
    esac
}
export -f kb_stub_route
for word in --help -h; do
    kbc comment --task 505 --content "$word"
    eq "comment --content $word → the comment is sent" "0|$word" \
       "$rc|$(kb_stub_bodies POST /comments.json | jq -r '.content // .comment // .body')"
    kbc title-check --name "$word"
    eq "title-check --name $word → the title is checked" "0||true" "$rc|$out|$(has 'title-check:' "$err")"
done
kbc show --task --help
eq "show --task --help → --help is the task, not a help request" "false" "$(has 'kbcard show --task CARD-NUMBER' "$out")"
kbc comment --task 505 --content text --help
eq "a trailing --help on a write → the help text and no request" "0|0|  kbcard comment --task" \
   "$rc|$(kb_stub_total)|$(head -n1 <<<"$out" | cut -c1-23)"
kbc search --brief --help
eq "--help after a flag without a value → the help text" "0|0|  kbcard search <query>" \
   "$rc|$(kb_stub_total)|$(head -n1 <<<"$out" | cut -c1-23)"

# ---------------------------------------------------------------------------
echo "== a malformed command with a loose -h is refused, not answered with help =="
kbc comment --task 5 --content fix the -h flag
eq "an unquoted text holding -h → rc 2, stdout empty, no request" "2||0" "$rc|$out|$(kb_stub_total)"
eq "…names the first loose word" "true" "$(has "unknown arg 'the'" "$err")"
kbc comment --task --content -h
eq "a flag taken as another flag's value, then -h → rc 2, stdout empty, no request" "2||0" "$rc|$out|$(kb_stub_total)"
kbc search -h
search="$out"
kbc search word -h
eq "search's query is not a loose word → the search text" "0|0|true" \
   "$rc|$(kb_stub_total)|$([[ -n "$out" && "$out" == "$search" ]] && echo true || echo false)"
kbc search fix the -h flag
eq "…but a second word is → rc 2, stdout empty, no request" "2||0" "$rc|$out|$(kb_stub_total)"
kbc field create -h
eq "field's sub-verb is not a loose word → the field text" "0|0|  kbcard field list" \
   "$rc|$(kb_stub_total)|$(head -n1 <<<"$out")"
kbc field create x -h
eq "…but a word after it is → rc 2, stdout empty, no request" "2||0" "$rc|$out|$(kb_stub_total)"

# ---------------------------------------------------------------------------
echo "== an unknown argument: the refusal names the verb and its options =="
# _parsers <kbcard> — `<verb>|<function>` for every verb and field sub-verb whose parser refuses one.
_parsers() {
    local verb fn
    while read -r verb fn; do
        case "$fn" in _kbc_field_*) verb="field $verb" ;; esac
        [[ "$(_fn_src <(_kbc_whole "$1") "$fn")" != *'_kbc_unknown_arg '* ]] || echo "$verb|$fn"
    done < <(sed -nE 's/^ +([a-z-]+)\) +((cmd|_kbc_field)_[a-z_]+) "\$@" ;;$/\1 \2/p' <(_kbc_whole "$1"))
}
# _option_gaps <kbcard> — every verb whose refusal names other options than its parser has arms for.
# move has arms for --board and --to-board that only refuse, so they are not options it takes.
_option_gaps() {
    local verb fn parsed named msg
    while IFS='|' read -r verb fn; do
        # shellcheck disable=SC2086  # `field create` is two words
        msg="$("$1" $verb --no-such-option 2>&1 >/dev/null)" || true
        named="$(sed -nE "s/^kbcard: $verb takes: (.*) \(more: kbcard help ${verb%% *}\)\$/\1/p" <<<"$msg" | tr ' ' '\n' | LC_ALL=C sort)"
        parsed="$(_flag_arms <(_fn_src <(_kbc_whole "$1") "$fn"))"
        [[ "$verb" != move ]] || parsed="$(grep -vxE -- '--board|--to-board' <<<"$parsed")"
        [[ "$(head -n1 <<<"$msg")" == "kbcard: unknown arg '--no-such-option' for $verb" ]] || echo "$verb: not named"
        LC_ALL=C comm -3 <(echo "$parsed") <(echo "$named") | tr -d '\t' | sed "s/^/$verb: /"
    done < <(_parsers "$1")
}
eq "one place words the refusal" "1" "$(_kbc_whole "$BIN" | grep -c "echo \"kbcard: unknown arg '")"
eq "control: the parsers read include a verb and a field sub-verb" "true true" \
   "$(has_line 'move|cmd_move' "$(_parsers "$BIN")") $(has_line 'field create|_kbc_field_create' "$(_parsers "$BIN")")"
eq "every refusal names its verb and exactly that verb's options" "" "$(_option_gaps "$BIN")"
_rmut undocumented '/^#   kbcard archive /s/ \[--force\]//' mut
eq "control: an option missing from the usage line is reported" "archive: --force" "$(_option_gaps "$mut")"
_rmut wrongverb 's/_kbc_unknown_arg show /_kbc_unknown_arg comments /' mut
eq "control: a parser that names another verb is reported" "true" "$(has 'show: not named' "$(_option_gaps "$mut")")"

kbc show --task 505 --tsak 5
eq "the whole message: rc 2, stdout empty, no request" "2||0|kbcard: unknown arg '--tsak' for show
kbcard: show takes: --task (more: kbcard help show)" "$rc|$out|$(kb_stub_total)|$err"
kbc show 505
eq "a word that is not an option gets the same answer" "2|true" "$rc|$(has "unknown arg '505' for show" "$err")"

_summary "kbcard-help-selftest"
