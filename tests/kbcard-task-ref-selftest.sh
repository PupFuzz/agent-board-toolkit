#!/usr/bin/env bash
# kbcard-task-ref-selftest.sh — how `kbcard` reads the card a flag names, driven as a PROCESS over
# a faked kanban, for every flag whose usage line takes a CARD-NUMBER or a TASK:
#   - a value that is not a card number is rc 2 with no request at all;
#   - blanks around a card number are dropped, and the request goes to that card.
# The stub answers a card search with an unrelated card, so a flag that searched for its value
# would find one.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
_mktmp_scratch --home
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"
kb_stub_scrub_env
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_IN_PROGRESS=49'
kb_stub_board_config other 77 'export KB_STAGE_BACKLOG=78'
kb_stub_install
export KBCARD_BOARD_ENV="$HOME/.kanban-dev-board.env"
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json*) printf '200\n{"data":[{"id":9958,"name":"unrelated"}]}' ;;
        "GET "*/tasks/600.json*) printf '200\n{"data":{"id":600,"linked_tasks":[{"id":505,"direction":"outgoing","relation_type":"blocks","task_link_id":9}],"linked_tasks_truncated":false}}' ;;
        *) printf '500\n{"message":"nothing here serves this"}' ;;
    esac
}
export -f kb_stub_route

# One call per flag, with @ where the card goes. Every call is complete but for the card.
CALLS=(
    'move --task @ --column in_progress'
    'reorder --ids @ --placement top'
    'reorder --ids 600 --before-task @'
    'reorder --ids 600 --after-task @'
    'reorder --task @ --push'
    'move-board --task @ --to-board other --column backlog --yes'
    'patch --task @ --version v1'
    'link --from @ --to 600 --relation blocks'
    'link --from 600 --to @ --relation blocks'
    'unlink --link-id 9 --on @'
    'unlink --from @ --to 600 --relation blocks'
    'unlink --from 600 --to @ --relation blocks'
    'show --task @'
    'comment --task @ --content x'
    'comments --task @'
    'archive --task @ --force'
    'delete --task @'
)

# drive <call> <ref> — run the call with <ref> as ONE argument in place of the @.
drive() {
    local -a argv; read -ra argv <<<"$1"
    kbc "${argv[@]/#@/"$2"}"
}

echo "== the table above names every flag that takes a card =="
in_help="$(sed -n '/^# @verb/,/^set -/p' "$BIN" | awk '
    /^#   kbcard / { verb = $3
        for (i = 4; i < NF; i++) { f = $i; sub(/^\[/, "", f)
            if (f ~ /^--/ && $(i + 1) ~ /^"?(CARD-NUMBER|TASK)/) print verb, f } }' | sort -u)"
in_table="$(for c in "${CALLS[@]}"; do awk '{ for (i = 2; i <= NF; i++) if ($i == "@") print $1, $(i - 1) }' <<<"$c"; done | sort -u)"
eq "the usage lines name some" "true" "$([[ "$(wc -l <<<"$in_help")" -gt 5 ]] && echo true || echo false)"
eq "the usage lines and the table agree" "$in_help" "$in_table"

echo "== a value that is not a card number sends nothing =="
for call in "${CALLS[@]}"; do
    for ref in ' resolve_task' 'EXT-A' '12 34' '0' '007' '-5' '#505' '5&board_id=1'; do
        drive "$call" "$ref"
        eq "kbcard $call, @='$ref': rc 2, nothing sent, nothing on stdout" "2|0|" "$rc|$(kb_stub_total)|$out"
    done
    eq "…and says why" "true" "$(has "'5&board_id=1' is not a card number" "$err")"
done
kbc delete --task ' resolve_task' --dry-run
eq "delete --dry-run names no card either" "2|0|" "$rc|$(kb_stub_total)|$out"
kbc patch --task ' x' --component a
eq "patch --component: refused before the field set is read" "2|0" "$rc|$(kb_stub_total)"
kbc comment --task '   ' --content x
eq "a blank value: rc 2, nothing sent" "2|0" "$rc|$(kb_stub_total)"

echo "== blanks around a card number are dropped =="
for call in "${CALLS[@]}"; do
    drive "$call" $' 505\t'
    eq "kbcard $call, @=' 505<tab>': no search" "0" "$(kb_stub_count_any /tasks/search.json)"
    # Selecting a link by its far end sends no request that names that end: the DELETE of the link
    # card 600 holds to card 505 is what shows the number was read.
    want='(^|[^0-9])505([^0-9]|$)'
    [[ "$call" != 'unlink --from 600'* ]] || want='^DELETE.*/task_links/9[.]json'
    eq "…and a request names the card" "true" "$(grep -Eq "$want" "$KB_STUB_LOG" && echo true || echo false)"
done
kbc delete --task ' 505 ' --dry-run
eq "delete --dry-run prints the trimmed number" '0|  soft:  PATCH /tasks/505.json  {"_action":"delete"}' "$rc|$out"

_summary "kbcard-task-ref-selftest"
