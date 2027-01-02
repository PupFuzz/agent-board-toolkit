#!/usr/bin/env bash
# kbcard-ref-pair-selftest.sh — no `kbcard` write may leave a card whose PR or issue number and URL
# disagree. Faked kanban, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_kbcard-lib.sh"

# ---------------------------------------------------------------------------
echo "== patch --pr without --pr-url refuses to leave the card naming two PRs (card#9837) =="
# The payload PATCH merges per key, so `--pr N` alone would leave a stored pr_url that names another
# pull request, and the board attributes the card from that URL unless a payload.repo that is a string
# containing `/` outranks it. The bin runs as a PROCESS because "NOTHING WAS WRITTEN" is a claim about
# the request log.
_mktmp_scratch --home
kb_stub_scrub_env
kb_stub_board_config dev 42 'export KB_STAGE_WONT_DO=60' 'export KB_STAGE_BACKLOG=48'
kb_stub_install

# KB_STUB_PAYLOAD is the card's stored payload (JSON); KB_STUB_READ swaps the read for a failure.
# create-card's POST is routed too: the pr_number/pr_url invariant below holds it to the same rule.
kb_stub_route() {
    local method="$1" url="$2" body="$3"
    case "$method $url" in
        "GET "*/tasks/search.json*) printf '%s' "$KB_STUB_EMPTY_BOARD" ;;   # create-card's twin read
        "GET "*/tasks/505.json*)
            case "${KB_STUB_READ:-ok}" in
                403)    printf '403\n{"message":"This action is unauthorized."}' ;;
                nocard) printf '200\n{"ok":true}' ;;
                *)      printf '200\n{"data":{"id":505,"name":"probe","workflow_stage_id":48,"payload":%s}}' "${KB_STUB_PAYLOAD:-{\}}" ;;
            esac ;;
        "PATCH "*/tasks/505.json)
            printf '200\n'
            jq -cn --argjson b "$body" '{data: ({id:505,name:"probe",workflow_stage_id:48} + $b)}' ;;
        "POST "*/tasks.json)
            printf '201\n'
            jq -cn --argjson b "$body" '{data: ({id:606,name:"probe",workflow_stage_id:48} + $b)}' ;;
        *)  printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route
unset KB_STUB_PAYLOAD KB_STUB_READ
PR178='{"pr_number":178,"pr_url":"https://github.com/acme/widget/pull/178"}'
ppay() { kb_stub_bodies PATCH /tasks/505.json | jq -Sc '.payload'; }
npatch() { kb_stub_count PATCH /tasks/505.json; }
nget() { kb_stub_count GET /tasks/505.json; }

# --- ⭐ the refusal ---------------------------------------------------------------------
KB_STUB_PAYLOAD="$PR178" kbc patch --task 505 --pr 179
eq "⭐ --pr 179 over a pr_url naming 178 → rc 2"            "2" "$rc"
eq "⭐ …and issues NO PATCH AT ALL"                          "0" "$(npatch)"
eq "…having READ the card to decide it"                     "1" "$(nget)"
eq "…the refusal names --pr-url"                            "true" "$(has '--pr-url' "$err")"
eq "…names the stored URL and the PR it names"              "true" \
   "$(has "the card's pr_url names PR 178 in acme/widget" "$err")"
eq "…and says nothing was written"                          "true" "$(has 'NOTHING WAS WRITTEN' "$err")"
eq "…and prints no write echo"                              ""  "$out"
# The repository in a refusal is read from the stored URL, so it is card text on a terminal.
KB_STUB_PAYLOAD='{"pr_number":178,"pr_url":"https://github.com/acme/wid\u001b[1A\u009b2Kget/pull/178"}' kbc patch --task 505 --pr 179
eq "control characters in the stored URL → rc 2, no PATCH, printed as ?" "2|0|0|true" \
   "$rc|$(npatch)|$(_ctl_count "$err")|$(has 'names PR 178 in acme/wid?[1A?2Kget, so' "$err")"
KB_STUB_PAYLOAD='{"pr_number":178,"pr_url":"https://github.com/acme/wid\u001b[1Aget/issues/7"}' kbc patch --task 505 --pr 178
eq "…and in the refusal of a PR number that no PR URL names" "2|0|0|true" \
   "$rc|$(npatch)|$(_ctl_count "$err")|$(has 'in acme/wid?[1Aget' "$err")"
# --pr is compared through the tool's own normalisation, so a decorated spelling diverges or
# agrees exactly as its bare number does.
KB_STUB_PAYLOAD="$PR178" kbc patch --task 505 --pr '#179'
eq "decorated --pr '#179' over 178 → rc 2, no PATCH"         "2|0" "$rc|$(npatch)"
KB_STUB_PAYLOAD="$PR178" kbc patch --task 505 --pr PR-178
eq "decorated --pr PR-178 over 178 → rc 0 (the same PR)"     "0|1" "$rc|$(npatch)"
# The URL is read the way the promote side derives `source`: case-insensitive host, a trailing
# path after the number, a `.git` repo suffix.
KB_STUB_PAYLOAD='{"pr_url":"https://GitHub.com/acme/widget/pull/178/files"}' kbc patch --task 505 --pr 179
eq "a /files URL with a mixed-case host naming 178 → rc 2"   "2|0" "$rc|$(npatch)"
# ⭐ A stored URL with trailing whitespace (--pr-url is sent as typed) still names PR 178 to the
# promote side, whose repo_from_gh_url is unanchored — so it must name 178 here too, not read as
# "not a pull URL" and proceed into the very pair this guard refuses.
KB_STUB_PAYLOAD='{"pr_url":"https://github.com/acme/widget/pull/178 "}' kbc patch --task 505 --pr 179
eq "⭐ a pr_url with a trailing SPACE naming 178 → rc 2, no PATCH"   "2|0" "$rc|$(npatch)"
KB_STUB_PAYLOAD='{"pr_url":"https://github.com/acme/widget/pull/178\n"}' kbc patch --task 505 --pr 179
eq "⭐ a pr_url with a trailing NEWLINE naming 178 → rc 2, no PATCH" "2|0" "$rc|$(npatch)"
for _u in 'https://github.com/acme/widget/pull/178?w=1' 'https://github.com/acme/widget/pull/178#issuecomment-1' \
          'https://github.com/acme/widget.git/pull/178'; do
    KB_STUB_PAYLOAD="{\"pr_url\":\"$_u\"}" kbc patch --task 505 --pr 179
    eq "$_u naming 178, --pr 179 → rc 2, no PATCH"          "2|0" "$rc|$(npatch)"
done
# A stored URL can carry userinfo, and the capture is unanchored, so the scheme need not sit at
# byte 0 (leading blanks, any prefix) — where a URL redactor does not see one. The refusal
# therefore prints only what the parse derived (owner/repo and number), never the stored text.
for _u in 'https://user:TOKEN-9837@github.com/acme/widget/pull/178' \
          ' https://user:TOKEN-9837@github.com/acme/widget/pull/178' \
          '\thttps://user:TOKEN-9837@github.com/acme/widget/pull/178' \
          'see https://user:TOKEN-9837@github.com/acme/widget/pull/178'; do
    KB_STUB_PAYLOAD="{\"pr_url\":\"$_u\"}" kbc patch --task 505 --pr 179
    eq "userinfo pr_url '$_u' naming 178 → rc 2"              "2" "$rc"
    eq "⭐ …names the PR and repo it derived"                  "true" "$(has "names PR 178 in acme/widget" "$err")"
    eq "⭐ …and never prints the token"                        "false" "$(has 'TOKEN-9837' "$err$out")"
done
# The refusal over an unparsed stored pr_url (bare: it names no pull request) does not echo the
# stored value either.
KB_STUB_PAYLOAD='{"pr_url":" https://user:TOKEN-9837@example.com/acme/widget/merge_requests/178"}' kbc patch --task 505 --pr 179
eq "an unparsed userinfo pr_url → rc 2, and the refusal never prints the token" "2|false" "$rc|$(has 'TOKEN-9837' "$err$out")"
# /issues/<N> is the other numbered segment promote derives a source through, and GitHub numbers
# issues and pull requests in ONE sequence — so it names a ref that can diverge from --pr.
KB_STUB_PAYLOAD='{"pr_url":"https://github.com/acme/widget/issues/178"}' kbc patch --task 505 --pr 179
eq "⭐ an /issues/178 pr_url, --pr 179 → rc 2, no PATCH"    "2|0" "$rc|$(npatch)"
# The same number read from an /issues/ segment is no pull request, so --pr 178 over it would
# leave a bare pr_number — refused, like the /issues/0 placeholder (the bare section below).
KB_STUB_PAYLOAD='{"pr_url":"https://github.com/acme/widget/issues/178"}' kbc patch --task 505 --pr 178
eq "an /issues/178 pr_url, --pr 178 → rc 2 (names no pull request)" "2|0" "$rc|$(npatch)"
# ⭐ commit / tree / blob carry no number but still name a repo — the one that attributes the card
# where no payload.repo outranks the URL (_kbc_ref_pair_guard's header owns that rule) — so --pr
# alone over one would name PR 179 under acme/widget whether or not it is there: refused, naming
# --pr-url and the derived repo, never the URL (operator ruling "A", card#9846 — card#9837 let it
# through with a notice).
KB_STUB_PAYLOAD='{"pr_url":"https://user:TOKEN-9846@github.com/acme/widget/commit/178"}' kbc patch --task 505 --pr 179
eq "⭐ a /commit/ pr_url, --pr 179 → rc 2, NO PATCH"         "2|0" "$rc|$(npatch)"
eq "…the refusal names --pr-url and the repo it derived"    "true" \
   "$(has "REFUSING --pr 179 without --pr-url — the card's pr_url names no PR number, only the repo acme/widget" "$err")"
eq "…says nothing was written, and never prints the token"  "true|false" \
   "$(has 'NOTHING WAS WRITTEN' "$err")|$(has 'TOKEN-9846' "$err$out")"
KB_STUB_PAYLOAD='{"pr_url":"https://github.com/acme/widget/pull/0178"}' kbc patch --task 505 --pr 178
eq "a zero-padded URL number is the same PR → rc 0"          "0|1" "$rc|$(npatch)"
# --keep-refs on a decline RETAINS the stored pr_url, so the divergence is still there.
KB_STUB_PAYLOAD="$PR178" kbc patch --task 505 --column wont_do --keep-refs --pr 179
eq "wont_do --keep-refs --pr 179 over 178 → rc 2, no PATCH"  "2|0" "$rc|$(npatch)"

# --- everything else is unchanged: rc 0, the same PATCH, and nothing on stderr --------------
# (No stored pr_url, the placeholder, and a pr_url naming no pull request are REFUSED under --pr
# alone — the bare section below owns those rows.)
KB_STUB_PAYLOAD="$PR178" kbc patch --task 505 --pr 178
eq "a pr_url naming the SAME number → rc 0"                 "0" "$rc"
eq "…the PATCH writes pr_number only"                       '{"pr_number":178}' "$(ppay)"
eq "…and says nothing"                                      ""  "$err"
KB_STUB_PAYLOAD="$PR178" kbc patch --task 505 --pr 179 --pr-url https://github.com/other/repo/pull/179
eq "--pr WITH --pr-url → rc 0"                              "0" "$rc"
eq "…writes both keys"                                      '{"pr_number":179,"pr_url":"https://github.com/other/repo/pull/179"}' "$(ppay)"
eq "…and never reads the card (the URL is replaced)"        "0" "$(nget)"
# (--pr beside --clear pr-url or a wont_do decline removes the URL in the same write, so the pair
# check has nothing to compare — and the result is a bare pr_number, which the invariant section
# below refuses.)
KB_STUB_PAYLOAD="$PR178" kbc patch --task 505 --dl DL-7
eq "a patch with no --pr → rc 0 and never reads the card"   "0|0" "$rc|$(nget)"

# --- the stored value it cannot read as a pull URL: a non-GitHub or non-string pr_url names no
# pull request, so --pr alone over one is REFUSED as bare (the bare section below owns the rows).

# --- a card that cannot be read is no answer: rc 1, nothing written ----------------------
for _r in 403 nocard; do
    KB_STUB_READ=$_r kbc patch --task 505 --pr 179
    eq "an unreadable card ($_r) → rc 1, no PATCH"           "1|0" "$rc|$(npatch)"
done

echo "== no write may leave a pr_number that no pr_url names — ONE invariant on the RESULTING state (agent-webhook-bridge DL-429) =="
# A PR number is a per-repo counter, and a repo moved to a new GitHub org restarts at 1, so a card
# names a pull request only through a pr_url naming its repo AND that number; the bridge neither
# reconciles nor promotes a card holding a bare pr_number. The rule is asked of the card the write
# would LEAVE (stored payload, this call's keys merged over it, a null removing a key), before any
# write, by every verb that writes pr_number or pr_url, whichever flag carried it. Each row: rc 2,
# ZERO writes (the stub's request log, PATCH and POST both), and the refusal names the pair to pass.
nwrite() { echo $(( $(kb_stub_count PATCH /tasks/505.json) + $(kb_stub_count POST /tasks.json) )); }
PR179='{"pr_number":179,"pr_url":"https://github.com/acme/widget/pull/179"}'
# The unlink hint (--clear pr,pr-url) may sit between the pair and NOTHING WAS WRITTEN, so the two
# are asserted separately.
PAIR179='Pass the pair: --pr 179 --pr-url https://github.com/<owner>/<repo>/pull/179.'
# <stored payload>|<args> — the args are word-split on purpose (no value here holds a space).
# OFFLINE_ROWS are the results the call's own keys decide (both halves, or a number beside a
# removed URL), so they must be refused with no request at all. The /PULL/ and /Pull/ rows hold
# the one definition of which pull request a pr_url names (KB_JQ_PR_URL_REF): the segment is
# case-sensitive, as promote and the bridge read it, so an upper-case one names no pull request.
# The /tree/, /blob/ and /issues/5/ rows hold its anchoring (card#10736): the number is read only
# from the match that gives the repo, so a `/pull/179` further along that path names no pull
# request — nor does one in a LATER URL, of any repo (the stored two-URL rows below; the args are
# word-split, a stored payload is not).
# BARE_ROWS adds the results that depend on the stored payload: the stored pr_url states --pr
# alone meets, and the other ways a write can end holding a bare number.
OFFLINE_ROWS=(
    '{}|create-card --type task --name probe --pr 179'
    '{}|patch --task 505 --pr 179 --pr-url https://github.com/acme/widget/pull/0'
    '{}|patch --task 505 --pr 179 --clear pr-url'
    '{}|patch --task 505 --column wont_do --pr 179'
    '{}|patch --task 505 --pr 179 --pr-url https://github.com/acme/widget/PULL/179'
    '{}|patch --task 505 --pr 179 --pr-url https://github.com/acme/widget/Pull/179'
    '{}|create-card --type task --name probe --pr 179 --pr-url https://github.com/acme/widget/PULL/179'
    '{}|create-card --type task --name probe --pr 179 --pr-url https://github.com/acme/widget/pull/0'
    '{}|create-card --type task --name probe --pr 179 --pr-url https://github.com/acme/widget/issues/179'
    '{}|patch --task 505 --pr 179 --pr-url https://github.com/acme/widget/pull/180'
    '{}|patch --task 505 --pr 179 --pr-url https://github.com/acme/widget/tree/main/pull/179'
    '{}|patch --task 505 --pr 179 --pr-url https://github.com/acme/widget/blob/main/pull/179'
    '{}|create-card --type task --name probe --pr 179 --pr-url https://github.com/acme/widget/issues/5/pull/179'
)
BARE_ROWS=(
    "${OFFLINE_ROWS[@]}"
    "$PR179|patch --task 505 --clear pr-url"
    '{}|patch --task 505 --pr 179'
    '{"pr_url":null}|patch --task 505 --pr 179'
    '{"pr_url":""}|patch --task 505 --pr 179'
    '{"pr_url":"https://github.com/acme/widget/pull/0"}|patch --task 505 --pr 179'
    '{"pr_url":"https://github.com/acme/widget/issues/0"}|patch --task 505 --pr 179'
    '{"pr_url":"https://example.com/acme/widget/merge_requests/179"}|patch --task 505 --pr 179'
    '{"pr_url":179}|patch --task 505 --pr 179'
    '{"pr_url":"https://github.com/acme/widget/issues/179"}|patch --task 505 --pr 179'
    '{"pr_url":"https://github.com/acme/widget/PULL/179"}|patch --task 505 --pr 179'
    '{"pr_url":"https://github.com/acme/widget/Pull/179"}|patch --task 505 --pr 179'
    "$PR179|patch --task 505 --column wont_do --keep-refs --clear pr-url"
    '{"pr_number":179}|patch --task 505 --pr-url https://example.com/acme/widget/merge_requests/179'
    '{"pr_url":"https://github.com/acme/widget/commit/abc https://github.com/acme/widget/pull/179"}|patch --task 505 --pr 179'
    '{"pr_url":"https://github.com/acme/widget/issues/179 https://github.com/other/repo/pull/179"}|patch --task 505 --pr 179'
)
for _row in "${BARE_ROWS[@]}"; do
    _p="${_row%%|*}"; read -r -a _args <<<"${_row#*|}"
    KB_STUB_PAYLOAD="$_p" kbc "${_args[@]}"
    eq "⭐ bare: ${_args[*]} over $_p → rc 2, ZERO writes"    "2|0" "$rc|$(nwrite)"
    eq "bare: …names the pair to pass, and that nothing was written" "true|true" \
       "$(has "$PAIR179" "$err")|$(has 'NOTHING WAS WRITTEN.' "$err")"
done
# Rows the call's own keys decide are refused OFFLINE — no request of any kind, not even the read.
for _row in "${OFFLINE_ROWS[@]}"; do
    _p="${_row%%|*}"; read -r -a _args <<<"${_row#*|}"
    KB_STUB_PAYLOAD="$_p" kbc "${_args[@]}"
    eq "bare: ${_args[*]} is decided without the card → NO request at all" "2|0" "$rc|$(kb_stub_total)"
done
# The message says where each half comes from, and prints no URL.
KB_STUB_PAYLOAD="$PR179" kbc patch --task 505 --clear pr-url
eq "--clear pr-url over pr_number 179 → names the stored number and the clear" "true" \
   "$(has 'would leave the card holding its stored pr_number 179 with no pr_url, which this same write removes' "$err")"
KB_STUB_PAYLOAD='{}' kbc patch --task 505 --pr 179 --pr-url https://github.com/acme/widget/pull/180
eq "--pr 179 --pr-url …/pull/180 → names the other PR by its derived repo and number" "true" \
   "$(has 'names a DIFFERENT pull request, #180 in acme/widget' "$err")"
KB_STUB_PAYLOAD='{}' kbc patch --task 505 --pr 179 --pr-url https://github.com/acme/widget/tree/main/pull/179
eq "--pr 179 --pr-url …/tree/main/pull/179 → says the URL names no PR number, not that it is mis-cased" "true|false" \
   "$(has 'which names no pull request number, only the repo acme/widget' "$err")|$(has 'spelled lower-case' "$err")"
KB_STUB_PAYLOAD='{"pr_url":"https://github.com/a/x/issues/5 https://github.com/b/y/pull/179"}' kbc patch --task 505 --pr 5
eq "--pr 5 over a stored two-URL pr_url (…/a/x/issues/5 …/b/y/pull/179) → rc 2, names the issue its first URL names" "2|0|true" \
   "$rc|$(nwrite)|$(has 'which names issue #5 in a/x (an .../issues/ URL), not a pull request' "$err")"
KB_STUB_PAYLOAD='{"pr_url":"https://example.com/x/pull/9 https://github.com/acme/widget/pull/179"}' kbc patch --task 505 --pr 179
eq "⭐ --pr 179 over a stored pr_url whose FIRST GitHub URL is …/acme/widget/pull/179, after a non-GitHub …/pull/9 → rc 0, ONE PATCH, silent" "0|1|" \
   "$rc|$(npatch)|$err"
KB_STUB_PAYLOAD='{"pr_url":" https://user:TOKEN-429@example.com/acme/widget/merge_requests/178"}' kbc patch --task 505 --pr 179
eq "an unparsed userinfo pr_url under --pr → rc 2, and the refusal never prints the token" "2|false" "$rc|$(has 'TOKEN-429' "$err$out")"
# A result that needs the stored payload and cannot read it is no answer: rc 1, nothing written.
for _r in 403 nocard; do
    KB_STUB_READ=$_r KB_STUB_PAYLOAD="$PR179" kbc patch --task 505 --clear pr-url
    eq "--clear pr-url on an unreadable card ($_r) → rc 1, no PATCH, says why" "1|0|true" \
       "$rc|$(npatch)|$(has 'leaves a pr_number that no pr_url names' "$err")"
done

# CONTROLS — the same flags where the RESULT is valid, and every write that does not touch the pair.
KB_STUB_PAYLOAD='{}' kbc patch --task 505 --pr 179 --pr-url https://github.com/acme/widget/pull/179
eq "control: --pr 179 --pr-url …/pull/179 → rc 0, both keys, no read" \
   '0|{"pr_number":179,"pr_url":"https://github.com/acme/widget/pull/179"}|0' "$rc|$(ppay)|$(nget)"
KB_STUB_PAYLOAD='{}' kbc create-card --type task --name probe --pr 179 --pr-url https://github.com/acme/widget/pull/179
eq "control: create-card --pr 179 --pr-url …/pull/179 → rc 0, ONE POST" "0|1" "$rc|$(kb_stub_count POST /tasks.json)"
KB_STUB_PAYLOAD='{"pr_url":"https://github.com/acme/widget/pull/179"}' kbc patch --task 505 --pr 179
eq "control: --pr 179 over a stored pr_url naming PR 179 → rc 0"   '0|{"pr_number":179}' "$rc|$(ppay)"
KB_STUB_PAYLOAD='{"pr_number":179}' kbc patch --task 505 --pr-url https://github.com/acme/widget/pull/179
eq "control: --pr-url …/pull/179 over a bare pr_number 179 (the repair) → rc 0" \
   '0|{"pr_url":"https://github.com/acme/widget/pull/179"}' "$rc|$(ppay)"
# ⭐ A card that is ALREADY bare still takes every edit that does not touch the pair — unread.
KB_STUB_PAYLOAD='{"pr_number":179}' kbc patch --task 505 --dl DL-7
eq "⭐ control: an unrelated patch on an already-bare card → rc 0, ONE PATCH, no read" "0|1|0" "$rc|$(npatch)|$(nget)"
KB_STUB_PAYLOAD='{"pr_number":179}' kbc patch --task 505 --column wont_do
eq "control: declining an already-bare card (nulls pr_number and pr_url) → rc 0" "0|1" "$rc|$(npatch)"
KB_STUB_PAYLOAD='{}' kbc patch --task 505 --clear pr-url
eq "control: --clear pr-url on a card with no pr_number → rc 0" "0|1" "$rc|$(npatch)"
KB_STUB_PAYLOAD='{"pr_number":0}' kbc patch --task 505 --pr-url https://github.com/acme/widget/pull/0
eq "control: a pr_number of 0 names no pull request → the placeholder stamp is rc 0" "0|1" "$rc|$(npatch)"
# --clear pr: the unlink path (operator-approved 2026-09-27, as relayed by the dispatching seat).
# Clearing BOTH halves leaves no pr_number, so neither check has anything to hold: decided offline.
KB_STUB_PAYLOAD="$PR179" kbc patch --task 505 --clear pr,pr-url
eq "⭐ --clear pr,pr-url unlinks: rc 0, both keys nulled, no read" \
   '0|{"pr_number":null,"pr_url":null}|0' "$rc|$(ppay)|$(nget)"
# Clearing only the NUMBER leaves a pr_url and no pr_number — not a bare number, so it is written.
KB_STUB_PAYLOAD="$PR179" kbc patch --task 505 --clear pr
eq "--clear pr alone over a named card: rc 0, pr_number nulled, no read" \
   '0|{"pr_number":null}|0' "$rc|$(ppay)|$(nget)"
KB_STUB_PAYLOAD='{"pr_number":179,"pr_url":"https://github.com/acme/widget/pull/180"}' kbc patch --task 505 --clear pr
eq "--clear pr alone over a diverged pair: rc 0 — nothing left to diverge from" '0|1' "$rc|$(npatch)"
KB_STUB_PAYLOAD='{}' kbc patch --task 505 --pr 179 --clear pr
eq "--pr and --clear pr together → rc 2, NO request" "2|0|true" \
   "$rc|$(kb_stub_total)|$(has '--pr and --clear pr are mutually exclusive' "$err")"
# The refusal of --clear pr-url alone names the unlink path beside the re-stamp pair.
KB_STUB_PAYLOAD="$PR179" kbc patch --task 505 --clear pr-url
eq "⭐ --clear pr-url alone over pr_number 179 → rc 2, and names --clear pr,pr-url as the unlink" "2|0|true" \
   "$rc|$(nwrite)|$(has 'To unlink the card from the pull request instead, pass --clear pr,pr-url.' "$err")"
KB_STUB_PAYLOAD='{}' kbc patch --task 505 --pr 179 --clear pr-url
eq "…but a GIVEN --pr beside --clear pr-url is not offered the unlink (it is setting the number)" "2|false" \
   "$rc|$(has 'pass --clear pr,pr-url' "$err")"
# The issue pair is NOT held to this: DL-429 is a PR-correlation ruling.
KB_STUB_PAYLOAD='{}' kbc patch --task 505 --issue 179
eq "control: --issue alone on a card with no issue_url → rc 0" '0|{"issue_number":179}' "$rc|$(ppay)"
unset -f nwrite
unset PR179 PAIR179 OFFLINE_ROWS BARE_ROWS _row _p _args

echo "== the rest of the number/URL pair class: --issue, and --pr-url / --issue-url alone (card#9846) =="
# ONE check over both pairs (pr_*, issue_*) and both directions, on the stub and helpers above. A
# URL-side write moves the card's by-ref `source` to that URL's repo while the stored number stays,
# unless a payload.repo that is a string containing `/` outranks every URL. promote then counts the
# card only by the number the pr_url names; it reads no issue key.

# --- member 2: --issue without --issue-url over a stored issue_url --------------------------
ISS42='{"issue_number":42,"issue_url":"https://github.com/acme/widget/issues/42"}'
KB_STUB_PAYLOAD="$ISS42" kbc patch --task 505 --issue 43
eq "⭐ --issue 43 over an issue_url naming 42 → rc 2"        "2" "$rc"
eq "⭐ …and issues NO PATCH AT ALL"                          "0" "$(npatch)"
eq "…having READ the card to decide it"                     "1" "$(nget)"
eq "…the refusal names --issue-url"                         "true" "$(has 'REFUSING --issue 43 without --issue-url' "$err")"
eq "…names the issue and repo it derived"                   "true" "$(has "the card's issue_url names issue 42 in acme/widget" "$err")"
eq "…and says nothing was written"                          "true" "$(has 'NOTHING WAS WRITTEN' "$err")"
eq "…and prints no write echo"                              ""  "$out"
KB_STUB_PAYLOAD='{"issue_url":"https://github.com/acme/widget/pull/42"}' kbc patch --task 505 --issue 43
eq "a /pull/42 issue_url (one number sequence), --issue 43 → rc 2, no PATCH" "2|0" "$rc|$(npatch)"
KB_STUB_PAYLOAD='{"issue_url":"https://user:TOKEN-9846@github.com/acme/widget/issues/42"}' kbc patch --task 505 --issue 43
eq "⭐ a userinfo issue_url: rc 2, and the refusal never prints the token" "2|false" "$rc|$(has 'TOKEN-9846' "$err$out")"
KB_STUB_PAYLOAD="$ISS42" kbc patch --task 505 --column wont_do --issue 43
eq "a wont_do decline does NOT null issue_url, so --issue 43 over 42 still → rc 2, no PATCH" "2|0" "$rc|$(npatch)"
for _p in '{}' '{"issue_url":null}' '{"issue_url":""}' '{"issue_url":"https://github.com/acme/widget/issues/0"}'; do
    KB_STUB_PAYLOAD="$_p" kbc patch --task 505 --issue 43
    eq "no issue_url or the placeholder ($_p) → rc 0, writes issue_number only, silent" \
       '0|{"issue_number":43}|' "$rc|$(ppay)|$err"
done
KB_STUB_PAYLOAD="$ISS42" kbc patch --task 505 --issue '#42'
eq "--issue '#42' over 42 → rc 0, silent (the same issue)"  '0|{"issue_number":"#42"}|' "$rc|$(ppay)|$err"
KB_STUB_PAYLOAD="$ISS42" kbc patch --task 505 --issue 43 --issue-url https://github.com/other/repo/issues/43
eq "--issue WITH --issue-url → rc 0, both written, NO read" \
   '0|{"issue_number":43,"issue_url":"https://github.com/other/repo/issues/43"}|0' "$rc|$(ppay)|$(nget)"
KB_STUB_PAYLOAD="$ISS42" kbc patch --task 505 --issue 43 --clear issue-url
eq "--issue with --clear issue-url → rc 0, NO read (the URL is removed)" \
   '0|{"issue_number":43,"issue_url":null}|0' "$rc|$(ppay)|$(nget)"
KB_STUB_PAYLOAD='{"issue_url":"https://github.com/acme/widget/commit/42"}' kbc patch --task 505 --issue 43
eq "⭐ a /commit/ issue_url, --issue 43 → rc 2, NO PATCH, names --issue-url and the repo" '2|0|true' \
   "$rc|$(npatch)|$(has "REFUSING --issue 43 without --issue-url — the card's issue_url names no issue number, only the repo acme/widget" "$err")"
KB_STUB_PAYLOAD='{"issue_url":"https://example.com/acme/widget/issues/42"}' kbc patch --task 505 --issue 43
eq "control: a non-GitHub issue_url (yields no repo) → rc 0, writes issue_number, with the not-checked notice" \
   '0|{"issue_number":43}|true' "$rc|$(ppay)|$(has "the card's issue_url is not a GitHub pull-request or issue URL" "$err")"
KB_STUB_PAYLOAD='{"issue_url":42}' kbc patch --task 505 --issue 43
eq "a NON-STRING issue_url → rc 0 with the notice" '0|true' "$rc|$(has 'could not be checked' "$err")"
for _r in 403 nocard; do
    KB_STUB_READ=$_r kbc patch --task 505 --issue 43
    eq "--issue on an unreadable card ($_r) → rc 1, no PATCH, names the pair" \
       '1|0|true' "$rc|$(npatch)|$(has 'whether --issue 43 diverges' "$err")"
done

# --- ⭐ the STORED-side mirror of "unnumbered-given", both pairs (operator ruling "A", card#9846) --
# A stored URL naming no number that still yields a repo (repo_from_gh_url), under --pr N / --issue
# N alone, is refused — naming the missing URL flag and the derived repo, never the URL. One that
# yields NO repo keeps the notice; a stored placeholder stays exempt.
for _ref in pr issue; do
    if [[ "$_ref" == pr ]]; then _seg=pull _noun=PR; else _seg=issues _noun=issue; fi
    _nf="--$_ref" _uf="--$_ref-url" _uk="${_ref}_url"
    for _u in "https://github.com/acme/widget/commit/abc" "https://github.com/acme/widget/tree/main" \
              "https://GitHub.com/acme/widget.git/blob/main/x.md" "https://github.com/acme/widget/$_seg/" \
              "https://github.com/acme/widget/$_seg/abc" \
              "https://github.com/acme/widget/commit/x https://github.com/other/repo/$_seg/179"; do
        KB_STUB_PAYLOAD="{\"$_uk\":\"$_u\"}" kbc patch --task 505 "$_nf" 179
        eq "⭐ a stored $_uk '$_u' (a repo, no number of its own), $_nf 179 → rc 2, NO PATCH" "2|0" "$rc|$(npatch)"
        eq "…names $_uf and acme/widget" "true" \
           "$(has "REFUSING $_nf 179 without $_uf — the card's $_uk names no $_noun number, only the repo acme/widget" "$err")"
    done
    # The issue pair keeps the notice and the placeholder exemption; on the pr pair the
    # pr_number/pr_url invariant refuses both, because --pr alone over either leaves a pr_number
    # that no pr_url names (agent-webhook-bridge DL-429 — the invariant section above).
    for _u in "https://example.com/acme/widget/$_seg/179" "https://github.com/acme/widget" "https://github.com/acme/widget/wiki"; do
        KB_STUB_PAYLOAD="{\"$_uk\":\"$_u\"}" kbc patch --task 505 "$_nf" 179
        if [[ "$_ref" == issue ]]; then
            eq "control: a stored $_uk yielding NO repo ('$_u'), $_nf 179 → rc 0, ONE PATCH, the not-checked notice" "0|1|true" \
               "$rc|$(npatch)|$(has "the card's $_uk is not a GitHub pull-request or issue URL" "$err")"
        else
            eq "a stored $_uk yielding NO repo ('$_u'), $_nf 179 → rc 2, NO PATCH, bare" "2|0|true" \
               "$rc|$(npatch)|$(has "the card's $_uk, which is not a GitHub pull-request URL" "$err")"
        fi
    done
    KB_STUB_PAYLOAD="{\"$_uk\":\"https://github.com/acme/widget/$_seg/00\"}" kbc patch --task 505 "$_nf" 179
    if [[ "$_ref" == issue ]]; then
        eq "control: a stored placeholder $_uk …/$_seg/00, $_nf 179 → rc 0, ONE PATCH, silent" "0|1|" "$rc|$(npatch)|$err"
    else
        eq "a stored placeholder $_uk …/$_seg/00, $_nf 179 → rc 2, NO PATCH, bare" "2|0|true" \
           "$rc|$(npatch)|$(has "only the pre-PR placeholder" "$err")"
    fi
    # The number split off another repo's URL is not the stored URL's number — but the SAME repo's
    # is, so these stay the ordinary same/diff comparison. On the pr pair the invariant then
    # refuses the same-number case: KB_JQ_PR_URL_REF reads a number only from the match that gives
    # the repo — here the /commit/ URL, which names none — so a later URL's /pull/179 names no
    # pull request (card#10736, the pair of bridge card#10735).
    KB_STUB_PAYLOAD="{\"$_uk\":\"https://github.com/acme/widget/commit/x https://github.com/acme/widget/$_seg/179\"}" kbc patch --task 505 "$_nf" 179
    if [[ "$_ref" == issue ]]; then
        eq "control: a stored $_uk whose number comes from the SAME repo's URL, $_nf 179 → rc 0, silent" "0|1|" "$rc|$(npatch)|$err"
    else
        eq "⭐ a stored $_uk whose /pull/179 sits in a LATER URL than its repo's, $_nf 179 → rc 2, NO PATCH, bare" "2|0|true" \
           "$rc|$(npatch)|$(has "the card's pr_url, which names no pull request number, only the repo acme/widget" "$err")"
    fi
    KB_STUB_PAYLOAD="{\"$_uk\":\"https://github.com/acme/widget/commit/x https://github.com/acme/widget/$_seg/178\"}" kbc patch --task 505 "$_nf" 179
    eq "control: …and naming a different number there, $_nf 179 → rc 2 as a divergence" "2|true" \
       "$rc|$(has "the card's $_uk names $_noun 178 in acme/widget" "$err")"
done

# --- members 3 and 4: --pr-url / --issue-url WITHOUT the number, over a stored number -------
for _ref in pr issue; do
    if [[ "$_ref" == pr ]]; then _seg=pull _noun=PR; else _seg=issues _noun=issue; fi
    _nf="--$_ref" _uf="--$_ref-url" _nk="${_ref}_number" _uk="${_ref}_url"
    _held="{\"$_nk\":178}"
    kb_stub_reset
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "https://github.com/other/repo/$_seg/179"
    eq "⭐ $_uf …/179 over a stored $_nk of 178 → rc 2"               "2" "$rc"
    eq "⭐ …and issues NO PATCH AT ALL"                        "0" "$(npatch)"
    eq "…having READ the card to decide it"                   "1" "$(nget)"
    eq "…the refusal names $_nf"                              "true" "$(has "REFUSING $_uf without $_nf" "$err")"
    eq "…names what it derived from the URL and the stored number" "true" \
       "$(has "the $_uf given names $_noun 179 in other/repo but the card's $_nk is $_noun 178" "$err")"
    eq "…and says nothing was written"                        "true" "$(has 'NOTHING WAS WRITTEN' "$err")"
    eq "…and prints no write echo"                            ""  "$out"
    KB_STUB_PAYLOAD="{\"$_nk\":\"PR-178\"}" kbc patch --task 505 "$_uf" "https://github.com/other/repo/$_seg/179"
    eq "$_uf …/179 over a DECORATED stored $_nk PR-178 → rc 2, no PATCH" "2|0" "$rc|$(npatch)"
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "https://user:TOKEN-9846@github.com/other/repo/$_seg/179"
    eq "⭐ a userinfo $_uf: rc 2, and the refusal never prints the token" "2|false" "$rc|$(has 'TOKEN-9846' "$err$out")"
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 --column wont_do --keep-refs "$_uf" "https://github.com/other/repo/$_seg/179"
    eq "wont_do --keep-refs $_uf …/179 over 178 → rc 2, no PATCH (the number is retained)" "2|0" "$rc|$(npatch)"

    # proceeds, unchanged
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "https://github.com/other/repo/$_seg/178"
    eq "$_uf naming the SAME number 178 → rc 0, writes $_uk only, silent" \
       "0|{\"$_uk\":\"https://github.com/other/repo/$_seg/178\"}|" "$rc|$(ppay)|$err"
    for _p in '{}' "{\"$_nk\":null}" "{\"$_nk\":\"\"}"; do
        KB_STUB_PAYLOAD="$_p" kbc patch --task 505 "$_uf" "https://github.com/other/repo/$_seg/179"
        eq "no stored $_nk ($_p) → rc 0, writes $_uk only, silent" \
           "0|{\"$_uk\":\"https://github.com/other/repo/$_seg/179\"}|" "$rc|$(ppay)|$err"
    done
    # A GIVEN placeholder is NOT exempt (operator ruling on card#9846): it says "no ref yet" about
    # a card whose number names one. Only a STORED placeholder is (member 1's legs, above).
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "https://github.com/other/repo/$_seg/0"
    eq "⭐ the placeholder $_uf …/$_seg/0 GIVEN over a stored 178 → rc 2, NO PATCH" "2|0" "$rc|$(npatch)"
    eq "…the refusal names $_nf and the stored number"   "true|true" \
       "$(has "REFUSING $_uf without $_nf" "$err")|$(has "the card's $_nk is $_noun 178" "$err")"
    eq "…says it is the placeholder, and nothing was written" "true|true" \
       "$(has "is the pre-$_noun placeholder" "$err")|$(has 'NOTHING WAS WRITTEN' "$err")"
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "https://user:TOKEN-9846@github.com/other/repo/$_seg/00"
    eq "⭐ a userinfo placeholder $_uf (…/00): rc 2, and the refusal never prints the token" "2|false" "$rc|$(has 'TOKEN-9846' "$err$out")"
    # …and the placeholder still proceeds where the card names no ref: nothing stored, or a 0.
    for _p in '{}' "{\"$_nk\":null}" "{\"$_nk\":0}" "{\"$_nk\":\"0\"}"; do
        KB_STUB_PAYLOAD="$_p" kbc patch --task 505 "$_uf" "https://github.com/other/repo/$_seg/0"
        eq "the placeholder $_uf over no real $_nk ($_p) → rc 0, writes $_uk only, silent" \
           "0|{\"$_uk\":\"https://github.com/other/repo/$_seg/0\"}|" "$rc|$(ppay)|$err"
    done
    # ⭐ A stored number of 0 names no ref at all, so ANY URL written over it diverges from nothing —
    # a real one, or one naming no number — exactly as adopt-to-dl adopts over it.
    for _p in "{\"$_nk\":0}" "{\"$_nk\":\"0\"}" "{\"$_nk\":\"#000\"}"; do
        KB_STUB_PAYLOAD="$_p" kbc patch --task 505 "$_uf" "https://github.com/other/repo/$_seg/179"
        eq "⭐ a stored $_nk of zero ($_p): $_uf …/179 → rc 0, writes $_uk only, silent" \
           "0|{\"$_uk\":\"https://github.com/other/repo/$_seg/179\"}|" "$rc|$(ppay)|$err"
        KB_STUB_PAYLOAD="$_p" kbc patch --task 505 "$_uf" "https://github.com/other/repo/commit/abc"
        eq "a stored $_nk of zero ($_p): a /commit/ $_uf → rc 0, writes $_uk only, silent" \
           "0|{\"$_uk\":\"https://github.com/other/repo/commit/abc\"}|" "$rc|$(ppay)|$err"
    done
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_nf" 179 "$_uf" "https://github.com/other/repo/$_seg/179"
    eq "$_uf WITH $_nf → rc 0, both written, NO read" \
       "0|{\"$_nk\":179,\"$_uk\":\"https://github.com/other/repo/$_seg/179\"}|0" "$rc|$(ppay)|$(nget)"
    # ⭐ The given URL names no number but still YIELDS A REPO the way promote-released-cards'
    # repo_from_gh_url derives one (commit/tree/blob, or a pull/issues segment with no digits): the
    # card would name 178 by number with a URL naming none (operator ruling "a", card#9846).
    # Refused, naming the missing flag and the derived repo, and echoing no URL.
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "https://user:TOKEN-9846@github.com/other/repo/commit/179"
    eq "⭐ a /commit/ $_uf over a stored 178 → rc 2, NO PATCH"     "2|0" "$rc|$(npatch)"
    eq "…the refusal names $_nf, the derived repo and the stored number" "true|true" \
       "$(has "REFUSING $_uf without $_nf" "$err")|$(has "the $_uf given names no $_noun number, only the repo other/repo, while the card's $_nk is $_noun 178" "$err")"
    eq "…says nothing was written, and never prints the token" "true|false" \
       "$(has 'NOTHING WAS WRITTEN' "$err")|$(has 'TOKEN-9846' "$err$out")"
    for _u in "https://github.com/other/repo/tree/main" "https://GitHub.com/other/repo.git/blob/main/x.md" \
              "https://github.com/other/repo/$_seg/" "https://github.com/other/repo/$_seg/abc"; do
        KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "$_u"
        eq "⭐ $_uf '$_u' (a repo, no number) over 178 → rc 2, NO PATCH, names other/repo" "2|0|true" \
           "$rc|$(npatch)|$(has 'only the repo other/repo' "$err")"
    done
    # ⭐ A given value holding two GitHub URLs: the repo comes from the FIRST (other/repo) and a
    # number from the second (another/repo). promote attributes the card to other/repo — where no
    # payload.repo outranks the URL (_kbc_ref_pair_guard's header owns that rule) — and 178 was
    # never read there, so it is the unnumbered case, refused over a real stored number.
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "https://github.com/other/repo/commit/x https://github.com/another/repo/$_seg/178"
    eq "⭐ $_uf whose 178 is read from ANOTHER repo's URL, over a stored 178 → rc 2, NO PATCH, names other/repo" "2|0|true" \
       "$rc|$(npatch)|$(has 'only the repo other/repo' "$err")"
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "https://github.com/other/repo/commit/x https://github.com/other/repo/$_seg/178"
    if [[ "$_ref" == issue ]]; then
        eq "control: …the same repo's URL naming 178, over 178 → rc 0, ONE PATCH, silent" "0|1|" "$rc|$(npatch)|$err"
    else
        # …which the pr_number/pr_url invariant refuses: the number is read only from the match
        # giving the repo, the /commit/ one (card#10736).
        eq "⭐ …the same repo's LATER URL naming 178, over 178 → rc 2, NO PATCH, bare" "2|0|true" \
           "$rc|$(npatch)|$(has "the --pr-url given, which names no pull request number, only the repo other/repo" "$err")"
    fi
    # The repos are compared as spelled (no case fold — that would be another copy of the server's
    # source lowercasing), so one repo spelled two ways in one value reads as two URLs: refused.
    KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "https://github.com/other/repo/commit/x https://github.com/Other/Repo/$_seg/178"
    eq "…the same repo spelled in another case there, over 178 → rc 2, NO PATCH" "2|0" "$rc|$(npatch)"
    # …and over a stored number that names no one number, it is the not-checked notice, as before.
    KB_STUB_PAYLOAD="{\"$_nk\":\"1.5\"}" kbc patch --task 505 "$_uf" "https://github.com/other/repo/commit/abc"
    eq "a /commit/ $_uf over a stored $_nk '1.5' → rc 0, writes, with the unparsed-number notice" "0|1|true" \
       "$rc|$(npatch)|$(has "the card's $_nk is not a $_noun number" "$err")"
    # A given URL that yields NO repo has nothing to disagree with, so the issue pair proceeds with a
    # notice that never echoes the URL. On the pr pair the result would hold pr_number 178 with a
    # pr_url naming no pull request, which the pr_number/pr_url invariant refuses.
    for _u in "https://user:TOKEN-9846@example.com/other/repo/$_seg/179" "https://github.com/other/repo" \
              "https://github.com/other/repo/wiki"; do
        KB_STUB_PAYLOAD="$_held" kbc patch --task 505 "$_uf" "$_u"
        if [[ "$_ref" == issue ]]; then
            eq "a $_uf yielding no repo ('${_u/TOKEN-9846/…}') over 178 → rc 0, writes, with the not-checked notice" \
               "0|1|true" "$rc|$(npatch)|$(has "the $_uf given is not a GitHub pull-request or issue URL" "$err")"
        else
            eq "a $_uf yielding no repo ('${_u/TOKEN-9846/…}') over 178 → rc 2, NO PATCH: pr_number 178 would be bare" \
               "2|0|true" "$rc|$(npatch)|$(has "the --pr-url given, which is not a GitHub pull-request URL" "$err")"
        fi
        # stderr only: stdout is the write echo, which reports the URL the server now holds —
        # the caller's own value, echoed as every successful URL write always has.
        eq "…and the stderr line never prints the token"     "false" "$(has 'TOKEN-9846' "$err")"
    done
    # a stored number that names no number: the same notice posture
    KB_STUB_PAYLOAD="{\"$_nk\":\"1.5\"}" kbc patch --task 505 "$_uf" "https://github.com/other/repo/$_seg/179"
    eq "a stored $_nk '1.5' (no one number) → rc 0, writes $_uk, with the notice" \
       "0|{\"$_uk\":\"https://github.com/other/repo/$_seg/179\"}|true" \
       "$rc|$(ppay)|$(has "the card's $_nk is not a $_noun number" "$err")"
    for _r in 403 nocard; do
        KB_STUB_READ=$_r kbc patch --task 505 "$_uf" "https://github.com/other/repo/$_seg/179"
        eq "$_uf on an unreadable card ($_r) → rc 1, no PATCH, names the pair" \
           "1|0|true" "$rc|$(npatch)|$(has "whether $_uf diverges from" "$err")"
    done
done
# --- ⭐ card#9918: every refusal states the DIVERGENCE and the REMEDY — and NO consequence -----
# A refusal says WHAT is refused and WHAT to pass, never who the card ends up attributed to. That
# follows from the card's by-ref SOURCE, which this pair cannot see: a payload.repo that is a string
# containing "/" takes the source off the URL entirely.
# Driven per arm, both pairs, as a PROCESS against the shipped bin. Each message is asserted WHOLE:
# a `has` on a fragment passes on a message that still trails a consequence, and the dropped
# vocabulary is asserted ABSENT beside it — the two legs red on opposite defects, a reason gone
# missing and a reason come back.
_c9918() { # <label> <stored-payload-json> <whole-message> <patch-args…>
    local label="$1" stored="$2" want="$3"; shift 3
    KB_STUB_PAYLOAD="$stored" kbc patch --task 505 "$@"
    eq "⭐ $label → rc 2, NO PATCH, and the WHOLE message is the divergence + the remedy" "2|0|true" \
       "$rc|$(npatch)|$(has "$want" "$err")"
    eq "…and it states no consequence: no attribution, no promotion, no source move" "false|false|false" \
       "$(has 'attributes' "$err")|$(has 'promote' "$err")|$(has 'by-ref source' "$err")"
}
for _ref in pr issue; do
    if [[ "$_ref" == pr ]]; then _seg=pull _noun=PR; else _seg=issues _noun=issue; fi
    _nf="--$_ref" _uf="--$_ref-url" _nk="${_ref}_number" _uk="${_ref}_url"
    _w9918="kbcard: patch on task 505: REFUSING $_nf 179 without $_uf — the card's $_uk names $_noun 178 in acme/widget, so this write would leave the card naming one $_noun by number and another by URL. Pass $_uf with the new $_noun's URL alongside $_nf. NOTHING WAS WRITTEN."
    _c9918 "refuse:$_ref:number:diff" "{\"$_uk\":\"https://github.com/acme/widget/$_seg/178\"}" "$_w9918" "$_nf" 179
    _c9918 "refuse:$_ref:url:diff" "{\"$_nk\":178}" \
        "kbcard: patch on task 505: REFUSING $_uf without $_nf — the $_uf given names $_noun 179 in other/repo but the card's $_nk is $_noun 178, so this write would leave the card naming one $_noun by number and another by URL. Pass $_nf with the new $_noun's number alongside $_uf. NOTHING WAS WRITTEN." \
        "$_uf" "https://github.com/other/repo/$_seg/179"
    _c9918 "refuse:$_ref:number:unnumbered-stored" "{\"$_uk\":\"https://github.com/acme/widget/commit/abc\"}" \
        "kbcard: patch on task 505: REFUSING $_nf 179 without $_uf — the card's $_uk names no $_noun number, only the repo acme/widget, so this write would leave the card naming $_noun 179 by number and a URL naming no $_noun at all. Pass $_uf with the $_noun's URL alongside $_nf. NOTHING WAS WRITTEN." \
        "$_nf" 179
    _c9918 "refuse:$_ref:url:unnumbered-given" "{\"$_nk\":178}" \
        "kbcard: patch on task 505: REFUSING $_uf without $_nf — the $_uf given names no $_noun number, only the repo other/repo, while the card's $_nk is $_noun 178, so this write would leave the card naming $_noun 178 by number and a URL naming no $_noun at all. Pass $_nf with $_uf to re-point both. NOTHING WAS WRITTEN." \
        "$_uf" "https://github.com/other/repo/commit/abc"
    _c9918 "refuse:$_ref:url:placeholder-given" "{\"$_nk\":178}" \
        "kbcard: patch on task 505: REFUSING $_uf without $_nf — the $_uf given is the pre-$_noun placeholder (a .../0 URL, \"no $_noun yet\") in other/repo, but the card's $_nk is $_noun 178, so this write would leave the card naming $_noun 178 by number while its URL says there is none. Pass $_nf with $_uf to re-point both. NOTHING WAS WRITTEN." \
        "$_uf" "https://github.com/other/repo/$_seg/0"
    # ⭐ THE PROPERTY THE RULING BUYS, and the one a consequence clause could not have: the message
    # does not depend on where the card's source comes from, so a payload.repo — the value that
    # outranks every URL — moves nothing. Both classes that used to need their own branch are
    # driven: one naming a DIFFERENT repo than the URL, one naming the SAME repo (the ordinary
    # single-repo card), plus two values derive_source does NOT read as a source.
    # ⛔ payload.repo is operator-supplied free text, not a parse of a URL path, so the
    # different-repo row carries a token and every row asserts it never appears.
    for _v in '"other-TOKEN-9918/secret"' '"acme/widget"' 'null' '"norepo"'; do
        KB_STUB_PAYLOAD="$(jq -cn --argjson r "$_v" --arg k "$_uk" --arg u "https://github.com/acme/widget/$_seg/178" '{($k): $u, repo: $r}')" \
            kbc patch --task 505 "$_nf" 179
        eq "⭐ a payload.repo of $_v changes NOTHING: rc 2, NO PATCH, the same whole message" "2|0|true" \
           "$rc|$(npatch)|$(has "$_w9918" "$err")"
        eq "…and the payload.repo value is never printed" "false" "$(has 'TOKEN-9918' "$err$out")"
    done
done
unset -f _c9918
unset _w9918

# A decline nulls pr_number (not issue_number), so --pr-url alone on a decline has nothing stored to
# diverge from; "no read" is measured against the same decline without it.
KB_STUB_PAYLOAD='{"pr_number":178}' kbc patch --task 505 --column wont_do
_ng="$(nget)"
KB_STUB_PAYLOAD='{"pr_number":178}' kbc patch --task 505 --column wont_do --pr-url https://github.com/other/repo/pull/179
eq "a wont_do decline with --pr-url → rc 0, no extra read (the decline nulls pr_number)" "0|$_ng" "$rc|$(nget)"
eq "…and writes the new URL over a nulled number" \
   '{"dl_number":null,"pr_number":null,"pr_url":"https://github.com/other/repo/pull/179"}' "$(ppay)"

# --- several pairs in one call: ONE read, and every refusal is named --------------------------
KB_STUB_PAYLOAD='{"pr_url":"https://github.com/acme/widget/pull/178","issue_number":42}' \
    kbc patch --task 505 --pr 179 --issue-url https://github.com/acme/widget/issues/43
eq "⭐ --pr 179 AND --issue-url …/43, both diverging → rc 2, no PATCH, ONE read" "2|0|1" "$rc|$(npatch)|$(nget)"
eq "…naming both refusals" "true|true" \
   "$(has 'REFUSING --pr 179 without --pr-url' "$err")|$(has 'REFUSING --issue-url without --issue' "$err")"
KB_STUB_PAYLOAD='{"pr_url":"https://github.com/acme/widget/pull/178","issue_url":"https://example.com/x"}' \
    kbc patch --task 505 --pr 179 --issue 43
eq "one pair refusing and one noticing → rc 2, and only the refusal is printed (nothing is written)" \
   "2|0|false" "$rc|$(npatch)|$(has 'could not be checked' "$err")"
KB_STUB_PAYLOAD="$ISS42" kbc patch --task 505 --dl DL-7 --version v1
eq "a patch writing neither half of either pair → rc 0 and never reads the card" "0|0" "$rc|$(nget)"

# --- ⭐ a kbcard beside a lib that predates the pair check refuses EVERY patch (card#9756's rule) --
# The pair check runs on every patch — it is what decides whether there is a pair to check — so a
# lib without kb_ref_pairs_alone cannot say "no pair here" either. That is fail-closed on purpose,
# and it answers the way --card-start's guard does beside an older lib: rc 2, nothing sent, and a
# line naming the function and the rc, never a policy refusal and never a silent rc 1.
_psstale="$(_bin_beside_stale_lib "$TMP/stale-pairs" "$BIN" kb_ref_pairs_alone kb_ref_pair_verdicts)"
for _args in "--dl DL-7" "--version v1" "--pr 179"; do
    kb_stub_reset; rc=0
    # shellcheck disable=SC2086
    out="$(KB_STUB_PAYLOAD="$PR178" "$_psstale" patch --task 505 $_args 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
    eq "⭐ lib without the pair check: patch $_args → rc 2, NO request at all" "2|0" "$rc|$(kb_stub_total)"
    eq "⭐ …the line names the function and the rc" "true" \
       "$(has "kbcard: patch on task 505: kb_ref_pairs_alone returned rc 127, which is not one of its answers" "$err")"
    eq "…says re-vendor the lib, and that nothing was written" "true|true" \
       "$(has 're-vendor the lib with this kbcard' "$err")|$(has 'NOTHING was written' "$err")"
done
# ⭐ The read that precedes the pair's own refuses nothing first either: --assign (its own card
# GET) is behind the offline pair preflight.
for _args in "--task 505 --assign 7" "--task 505 --assign 7 --pr 179"; do
    kb_stub_reset; rc=0
    # shellcheck disable=SC2086
    out="$(KB_STUB_PAYLOAD="$PR178" "$_psstale" patch $_args 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
    eq "⭐ lib without the pair check: patch $_args → rc 2, NO request at all" "2|0" "$rc|$(kb_stub_total)"
    eq "…naming kb_ref_pairs_alone" "true" "$(has 'kb_ref_pairs_alone returned rc 127' "$err")"
done
# ⭐ …and the same for the pr_number/pr_url invariant, which create-card asks too: a lib lacking
# ONLY kb_pr_named_verdict refuses every create-card and patch before any request, naming it —
# never an unchecked write (which is what a new kbcard beside an old lib would otherwise be).
_pnstale="$(_bin_beside_stale_lib "$TMP/stale-prnamed" "$BIN" kb_pr_named_verdict)"
for _args in "patch --task 505 --dl DL-7" "patch --task 505 --pr 179" \
             "create-card --type task --name probe" "create-card --type task --name probe --pr 179"; do
    kb_stub_reset; rc=0
    # shellcheck disable=SC2086
    out="$(KB_STUB_PAYLOAD="$PR178" "$_pnstale" $_args 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
    eq "⭐ lib without kb_pr_named_verdict: $_args → rc 2, NO request at all" "2|0" "$rc|$(kb_stub_total)"
    eq "…naming kb_pr_named_verdict and the re-vendor" "true|true" \
       "$(has 'kb_pr_named_verdict returned rc 127' "$err")|$(has 're-vendor the lib with this kbcard' "$err")"
done
unset _pnstale
# Control for those zero counts: the SAME calls through the real kbcard do reach the wire.
for _args in "--task 505 --dl DL-7" "--task 505 --assign 7"; do
    kb_stub_reset; rc=0
    # shellcheck disable=SC2086
    "$BIN" patch $_args >/dev/null 2>&1 || rc=$?
    eq "control: with the real lib, patch $_args issues at least one request" "true" \
       "$([[ "$(kb_stub_total)" -ge 1 ]] && echo true || echo false)"
done
# --- ⭐ beside a lib without kb_stage_write, create-card, move and patch refuse (card#9777) --
# move-board writes a stage too; it is asked for kb_xtrace_off, in the next section.
# Every stage write goes through the lib's kb_stage_write, so beside a lib that predates it the
# write died at rc 127 with a bare `command not found`, after the verb's own reads. Asked for by
# definedness at dispatch: rc 2, no request at all, the lib named — and the read verbs unaffected.
# The board env this section inherits declares none of the stages/types these writes name, so it
# would refuse them OFFLINE whatever the lib — re-declared here so the zero-request rows below are
# measurements (the next section rebuilds the whole fixture).
kb_stub_board_config dev 42 'export KB_STAGE_BACKLOG=48' 'export KB_STAGE_IN_PROGRESS=49' 'export KB_TYPE_FR=7'
_psstale="$(_bin_beside_stale_lib "$TMP/stale-sw" "$BIN" kb_stage_write)"
for _args in "create-card --type fr --name probe --column backlog" "move --task 505 --column in_progress" \
             "patch --task 505 --dl DL-7"; do
    kb_stub_reset; rc=0
    # shellcheck disable=SC2086
    out="$(KB_STUB_PAYLOAD="$PR178" "$_psstale" $_args 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
    eq "⭐ lib without kb_stage_write: $_args → rc 2, NO request at all" "2|0" "$rc|$(kb_stub_total)"
    eq "⭐ …names the function as not defined, says re-vendor, and that nothing was written" "true|true|true" \
       "$(has "kb_stage_write is not defined — the _kb-board-lib.sh beside this kbcard predates it" "$err")|$(has 're-vendor the lib with this kbcard' "$err")|$(has 'NOTHING was written' "$err")"
done
# Control for the zero counts: the SAME calls through the real kbcard do reach the wire.
for _args in "create-card --type fr --name probe --column backlog" "move --task 505 --column in_progress" \
             "patch --task 505 --dl DL-7"; do
    kb_stub_reset
    # shellcheck disable=SC2086
    KB_STUB_PAYLOAD="$PR178" "$BIN" $_args >/dev/null 2>&1 || true
    eq "control: with the real lib, $_args issues at least one request" "true" \
       "$([[ "$(kb_stub_total)" -ge 1 ]] && echo true || echo false)"
done
# Control: the preflight is scoped to the writers — a read verb beside the same lib still reads.
kb_stub_reset; rc=0
KB_STUB_PAYLOAD="$PR178" "$_psstale" show --task 505 >/dev/null 2>"$TMP/e" || rc=$?
eq "control: show beside that lib → rc 0 and it reached the wire" "0|true" \
   "$rc|$([[ "$(kb_stub_total)" -ge 1 ]] && echo true || echo false)"
unset ISS42 _ref _seg _noun _nf _uf _nk _uk _held _psstale _args _v
# --- ⭐ beside a lib without kb_xtrace_off, the verbs whose own lines call it refuse (card#11204) --
# move-board, archive and delete run `kb_xtrace_off <var>` as a statement; under kbcard's `set -e`
# that is rc 127 beside an older lib (archive and delete after their write). Asked for at dispatch
# instead: rc 2, no request, the function named.
_xostale="$(_bin_beside_stale_lib "$TMP/stale-xtrace" "$BIN" kb_xtrace_off)"
for _args in "move-board --task 505 --to-board dev --column backlog --dry-run" "archive --task 505" "delete --task 505"; do
    kb_stub_reset; rc=0
    # shellcheck disable=SC2086
    out="$("$_xostale" $_args 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
    eq "⭐ lib without kb_xtrace_off: ${_args%% *} → rc 2, NO request at all" "2|0" "$rc|$(kb_stub_total)"
    eq "⭐ …names kb_xtrace_off as not defined, and that nothing was written" "true|true" \
       "$(has "kb_xtrace_off is not defined — the _kb-board-lib.sh beside this kbcard predates it" "$err")|$(has 'NOTHING was written' "$err")"
done
# Control: the check is scoped to those verbs — a read verb beside the same lib still reads.
kb_stub_reset; rc=0
"$_xostale" show --task 505 >/dev/null 2>"$TMP/e" || rc=$?
eq "control: show beside that lib → rc 0 and it reached the wire" "0|true" \
   "$rc|$([[ "$(kb_stub_total)" -ge 1 ]] && echo true || echo false)"
# --- ⭐ the same for kb_api_status_var, which unlink, move --card-start and owner-migrate --apply send
# their requests through (card#15847). owner-migrate without --apply is a read and is not refused.
_svstale="$(_bin_beside_stale_lib "$TMP/stale-status-var" "$BIN" kb_api_status_var)"
printf '{"project":"acme","roster":[]}\n' > "$TMP/coord-empty.json"
for _args in "unlink --link-id 9 --on 505" "move --task 505 --column in_progress --card-start" "owner-migrate --apply"; do
    kb_stub_reset; rc=0
    # shellcheck disable=SC2086
    out="$(COORD_CONFIG="$TMP/coord-empty.json" "$_svstale" $_args 2>"$TMP/e")" || rc=$?; err="$(cat "$TMP/e")"
    eq "⭐ lib without kb_api_status_var: $_args → rc 2, NO request at all" "2|0" "$rc|$(kb_stub_total)"
    eq "⭐ …names kb_api_status_var as not defined, and that nothing was written" "true|true" \
       "$(has "kb_api_status_var is not defined — the _kb-board-lib.sh beside this kbcard predates it" "$err")|$(has 'NOTHING was written' "$err")"
done
for _args in "move --task 505 --column in_progress" "owner-migrate"; do
    kb_stub_reset
    # shellcheck disable=SC2086
    COORD_CONFIG="$TMP/coord-empty.json" "$_svstale" $_args >/dev/null 2>"$TMP/e" || true
    eq "control: $_args beside that lib is not refused for it, and reached the wire" "false|true" \
       "$(has 'kb_api_status_var is not defined' "$(cat "$TMP/e")")|$([[ "$(kb_stub_total)" -ge 1 ]] && echo true || echo false)"
done
unset _xostale _svstale _args

unset -f kb_stub_route ppay npatch nget
unset KB_STUB_PAYLOAD KB_STUB_READ PR178 _p _r _ng _u

_summary "kbcard-ref-pair-selftest"
