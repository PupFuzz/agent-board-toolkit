#!/usr/bin/env bash
# kbcard-failed-read-selftest.sh — what each kbcard verb says and returns when the board or the card
# it reads first cannot be read: the exact last line on stderr, the exit code, nothing on stdout, and
# no write. Two kinds of failed read are driven for each: one the board refuses, and one that answers
# 2xx without the whole list, or without a card. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
_mktmp_scratch --home
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"
kb_stub_scrub_env
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_WONT_DO=60' \
    'export KB_TYPE_FR=7' 'export KB_USER_IMPL=7'
kb_stub_install
export KBCARD_BOARD_ENV="$HOME/.kanban-dev-board.env"
export COORD_CONFIG="$TMP/coord.json"
echo '{"project": "proj", "roster": []}' > "$COORD_CONFIG"

# BOARD_ANSWER and CARD_ANSWER are what the whole-board read and the card read get.
export BOARD_ANSWER="" CARD_ANSWER=""
kb_stub_route() {
    case "$1 $2" in
        "GET "*/tasks/search.json*) printf '%s' "$BOARD_ANSWER" ;;
        "GET "*/tasks/505.json*) printf '%s' "$CARD_ANSWER" ;;
        "GET "*/custom_fields.json) printf '200\n{"data":[{"id":3,"key":"size","label":"Size","type":"string"}]}' ;;
        "PATCH "*/tasks/505.json) printf '200\n'; jq -cn --argjson b "$3" '{data: ({id: 505, name: "probe"} + $b)}' ;;
        *) printf '599\nunserved' ;;
    esac
}
export -f kb_stub_route

# writes — how many requests of the last kbc run were not a GET.
writes() { grep -cv '^GET' "$KB_STUB_LOG" || true; }

# refused <rc> <last line of stderr> <kbcard arguments…>
refused() {
    local want_rc="$1" want="$2"; shift 2
    kbc "$@"
    eq "kbcard $*: the message" "$want" "$(tail -n 1 <<<"$err")"
    eq "…rc $want_rc, nothing on stdout, no write" "$want_rc||0" "$rc|$out|$(writes)"
}

REFUSED=$'403\n{"message":"This action is unauthorized."}'

# ---------------------------------------------------------------------------
echo "== a whole board that did not come back complete =="
# Fetch rc 1 is a refused first page; rc 4 a list shorter than its own total, which hands the verb
# some cards it must not use.
for case_ in "1 $REFUSED" $'4 200\n{"data":[{"id":505,"name":"probe","payload":{"size":"s"},"tags":["owner:proj/impl"]}],"meta":{"total":9}}'; do
    frc="${case_%% *}" BOARD_ANSWER="${case_#* }"
    refused 1 "kbcard: board 42 did not return a complete card list (fetch rc=$frc)" list
    refused 1 "kbcard: board 42 did not return a complete card list (fetch rc=$frc)" owner-migrate
    refused 1 "kbcard: board 42 did not return a complete card list for this search (fetch rc=$frc) — refusing to present a partial match set as a whole one" \
        search probe
    refused 1 "kbcard: board 42 did not return a complete card list (fetch rc=$frc) — refusing to act on a truncated denominator" \
        field delete --field size
    refused 1 "kbcard: create-card: board 42 did not return a complete card list (fetch rc=$frc), so the twin check cannot say the title is new. Nothing was sent." \
        create-card --type fr --name probe --description d
done
refused 1 "kbcard: create-card: board dev did not return a complete card list (fetch rc=4), so the twin check cannot say the title is new. Nothing was sent." \
    --board dev create-card --type fr --name probe --description d

# ---------------------------------------------------------------------------
echo "== one card that could not be read =="
P="kbcard: patch on task 505:"
CARD_ANSWER="$REFUSED"
refused 1 "kbcard: patch --partial on task 505: the card's current column could not be read, so nothing here can say it is finished — nothing written" \
    patch --task 505 --partial why
refused 1 "$P the card's current assignment could NOT be read, so nothing here can say whether this write would take another seat's claim — refusing before the write. Re-run when the board reads, or pass --steal to overwrite regardless." \
    patch --task 505 --assign impl
refused 1 "$P the card could NOT be read, so nothing here can say whether --issue 9 diverges from the issue_url it already carries — refusing before the write. Re-run when the board reads, or pass --issue-url with --issue." \
    patch --task 505 --issue 9
refused 1 "$P the card could NOT be read, so nothing here can say whether --issue-url diverges from the issue_number it already carries — refusing before the write. Re-run when the board reads, or pass --issue with --issue-url." \
    patch --task 505 --issue-url https://github.com/o/r/issues/9
refused 1 "$P the card could NOT be read, so nothing here can say whether this write leaves a pr_number that no pr_url names — refusing before the write. Re-run when the board reads, or pass --pr with --pr-url." \
    patch --task 505 --clear pr-url
refused 1 "kbcard: unlink: card 505 could not be read (see the status above) — its links are UNMEASURED" \
    unlink --link-id 9 --on 505

# A body that is not JSON, and one that is and holds no card.
for CARD_ANSWER in $'200\n<html>502</html>' $'200\n{"data":[]}'; do
    echo "-- 2xx, body '${CARD_ANSWER#*$'\n'}' --"
    refused 1 "kbcard: patch --partial on task 505: the read returned success but no workflow_stage_id could be read out of its body — nothing written" \
        patch --task 505 --partial why
    refused 1 "$P the assignment read returned success but no card could be read out of its body — nothing was read, so this run cannot say whether the write would take another seat's claim, and refuses before the write." \
        patch --task 505 --assign impl
    refused 1 "$P the read returned success but no card could be read out of its body — nothing was read, so this run cannot say whether --issue 9 diverges from the card's issue_url, and refuses before the write." \
        patch --task 505 --issue 9
    refused 1 "$P the read returned success but no card could be read out of its body — nothing was read, so this run cannot say whether --issue-url diverges from the card's issue_number, and refuses before the write." \
        patch --task 505 --issue-url https://github.com/o/r/issues/9
    refused 1 "$P the read returned success but no card could be read out of its body — nothing was read, so this run cannot say whether this write leaves a pr_number that no pr_url names, and refuses before the write." \
        patch --task 505 --clear pr-url
    refused 1 "kbcard: unlink: the read of card 505 returned success but no card could be read out of its body — its links are UNMEASURED (nothing was read)" \
        unlink --link-id 9 --on 505
done

# Several pairs in one call: one line for each, in the order pr, issue.
kbc patch --task 505 --pr 8 --issue 9
eq "two pairs, no card in the body: one line for each" "2" "$(grep -c 'cannot say whether --\(pr 8\|issue 9\) diverges' <<<"$err" || true)"
eq "…from one read, rc 1, no write" "1|1|0" "$(kb_stub_total)|$rc|$(writes)"

# ---------------------------------------------------------------------------
echo "== --steal and --unassign go on, and say what was not read =="
# goes_on <line on stderr> <kbcard arguments…>
goes_on() {
    local want="$1"; shift
    kbc "$@"
    eq "kbcard $*: the message" "true" "$(has_line "$want" "$err")"
    eq "…rc 0, one write" "0|1" "$rc|$(writes)"
}
CARD_ANSWER="$REFUSED"
goes_on "kbcard: --steal on task 505: the card's current assignment could not be READ, so nothing here can name the holder it is taking from — overwriting an assignment this run never saw" \
    patch --task 505 --assign impl --steal
goes_on "kbcard: --unassign on task 505: the card's current assignment could not be READ, so this run cannot say whose claim it is clearing — clearing it anyway (an unassign takes nothing for itself)" \
    patch --task 505 --unassign
CARD_ANSWER=$'200\n{"ok":true}'
goes_on "kbcard: --steal on task 505: the read returned success but no card could be read out of its body — overwriting an assignment this run never saw" \
    patch --task 505 --assign impl --steal
goes_on "kbcard: --unassign on task 505: the read returned success but no card could be read out of its body, so the holder being cleared is unknown — clearing it anyway (an unassign takes nothing for itself)" \
    patch --task 505 --unassign

_summary "kbcard-failed-read-selftest"
