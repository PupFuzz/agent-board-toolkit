#!/usr/bin/env bash
# promote-fork-selftest.sh — bin/promote-released-cards gives no card for a pull request that came from
# another repository, whichever way it was merged, and says so. The mover runs as a process over a real
# git range, with a canned board and a stand-in for GitHub (tests/_gh-own-pr-stub.sh). It proves nothing
# about a live board, or about what GitHub answers for a real fork.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
PRC="$HERE/../bin/promote-released-cards"
RPB="$HERE/../bin/release-pr-body"
_need -x "$PRC"
_need -x "$RPB"
_mktmp_scratch --home
# shellcheck source=/dev/null
source "$HERE/_promote-curl-stub.sh"
promote_install_curl_stub "$TMP/bin"

export KANBAN_WRITEBACK_TOKEN=tkn KANBAN_EXPECTED_HOST=kanban.test GITHUB_ACTIONS=1
export PATCH_LOG="$TMP/patches.log" GET_LOG="$TMP/gets.log" BOARD_FILE="$TMP/board.json" GH_STUB_LOG="$TMP/gh.log"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
CFG="$TMP/release-pr.json"
jq -n '{ref_token_regex:"DL-[0-9]+",promote:{board_id:"12",released_stage_id:"85",api_base:"https://kanban.test/api/v3",source:"acme/widget"}}' > "$CFG"

# repo <dir>: a repository tagged v0.1.0, and $R set to it.
repo() {
  R="$TMP/$1"; git -c init.defaultBranch=main init -q "$R"
  commit base "chore: init"; git -C "$R" tag v0.1.0
}
commit() { echo "$1" > "$R/$1"; git -C "$R" add "$1"; git -C "$R" commit -qm "$2"; }
sha() { git -C "$R" rev-parse "${1:-HEAD}"; }
# promote [args...]: the mover over $R's range v0.1.0..HEAD. Sets rc, out, err and moved (the ids).
promote() {
  : > "$PATCH_LOG"; : > "$GET_LOG"; : > "$GH_STUB_LOG"; rc=0
  out="$(cd "$R" && GITHUB_REPOSITORY=acme/widget "${MOVER:-$PRC}" --config "$CFG" --base v0.1.0 "$@" 2>"$TMP/err")" || rc=$?
  err="$(cat "$TMP/err")"
  moved="$(sed -E 's#^.*/tasks/([0-9]+)\.json.*#\1#' "$PATCH_LOG" | sort -n | paste -sd' ' -)"
}
withheld() { grep -oE '⊘ pull request #[0-9]+: from another repository' <<<"$err" | grep -oE '[0-9]+' | paste -sd' ' - || true; }

# One card per route: #1 and #2 by the title's decision number, #3 and #4 by pr_url.
jq -n '
  def dl($id; $n): {id: $id, workflow_stage_id: 51, payload: {dl_number: $n, repo: "acme/widget"}};
  def pr($id; $n): {id: $id, workflow_stage_id: 51, payload: {pr_number: $n, pr_url: "https://github.com/acme/widget/pull/\($n)"}};
  [dl(1; "DL-5"), dl(2; "DL-6"), pr(3; "21"), pr(4; "23")] | {data: ., meta: {last_page: 1, total: length}}' > "$BOARD_FILE"

echo "== a squash-merged pull request: #21 names DL-5, #23 names DL-6 =="
repo squash
commit a "feat: a DL-5 (#21)"; commit b "fix: b DL-6 (#23)"
promote
eq "both from this repo: every card moves, and nothing is said of a fork" "0|1 2 3 4||false" \
   "$rc|$moved|$(withheld)|$(has "fork-prs-withheld" "$out")"
GH_STUB_FORK_PRS=21 promote
eq "#21 from a fork: neither its DL card nor its pr_url card moves; ours do" "0|2 4" "$rc|$moved"
eq "…it is named once, and counted on the summary line" "21|true" "$(withheld)|$(has " 1 fork-prs-withheld, " "$out")"
eq "…and no text its author wrote is printed" "false" "$(has "feat: a" "$out$err")"
GH_STUB_HEADLESS_PRS=21 promote
eq "#21 with no head repository: the same" "0|2 4|21" "$rc|$moved|$(withheld)"
GH_STUB_FORK_PRS=21 promote --dls DL-5
eq "--dls names the card on purpose, and asks GitHub nothing" "0|1|" "$rc|$moved|$(cat "$GH_STUB_LOG")"
GH_STUB_FORK_PRS=21 promote --cards 3
eq "--cards names the card on purpose, and asks GitHub nothing" "0|3|" "$rc|$moved|$(cat "$GH_STUB_LOG")"
GH_STUB_FORK_PRS="21 23" promote
eq "a release of forks' work alone says so where it says it has nothing to do" "0||true" \
   "$rc|$moved|$(has "nothing to do (2 fork-prs-withheld: " "$out")"

echo "== one merge closed our pull request and a fork's =="
GH_STUB_FORK_PRS=66 GH_STUB_ALSO_MERGED="$(sha HEAD~1):66" promote
eq "the commit counts as ours" "0|1 2 3 4|" "$rc|$moved|$(withheld)"

echo "== a failed read moves nothing =="
GH_STUB_STATUS=502 promote
eq "GitHub does not answer: rc 2, no card moved, the board never read, and the reason is printed" "2|||true" \
   "$rc|$moved|$(cat "$GET_LOG")|$(has "(HTTP 502)" "$err")"
GH_STUB_BODY='{"data":{"repository":{"id":"R_own","c0":null}},"errors":[{"type":"FORBIDDEN"}]}' promote
eq "GitHub answers in part, with an error: the same" "2|||true" \
   "$rc|$moved|$(cat "$GET_LOG")|$(has "(FORBIDDEN)" "$err")"
mkdir -p "$TMP/old"; cp "$PRC" "$TMP/old/"
sed '/^    --withhold-forks) /d' "$RPB" > "$TMP/old/release-pr-body"; chmod +x "$TMP/old/release-pr-body"
MOVER="$TMP/old/promote-released-cards" promote
eq "a release-pr-body that cannot tell a fork's commit: rc 2, nothing moved, and the remedy" "2||true" \
   "$rc|$moved|$(has "re-vendor the two TOGETHER" "$err")"

echo "== a pull request that arrived commit by commit (a merge commit, or a rebase merge) =="
repo commits
commit a "feat: a DL-5"; A="$(sha)"; commit b "fix: b"; B="$(sha)"; commit c "fix: c DL-6"
promote
eq "direct pushes, with no pull request of their own, move their cards" "0|1 2|" "$rc|$moved|$(withheld)"
GH_STUB_BROUGHT_IN="$A:31 $B:31" promote
eq "a pull request of this repo brought them in: the same" "0|1 2|" "$rc|$moved|$(withheld)"
GH_STUB_FORK_PRS=31 GH_STUB_BROUGHT_IN="$A:31 $B:31" promote
eq "a fork's brought two of them in: its card stays, and it is named and counted once" "0|2|31|true" \
   "$rc|$moved|$(withheld)|$(has " 1 fork-prs-withheld, " "$out")"

echo "== reverts of a fork's pull request, and by one =="
repo reverts
commit a "feat: a DL-5 (#21)"; git -C "$R" revert --no-edit HEAD >/dev/null
GH_STUB_FORK_PRS=21 promote
eq "reverted in the range: no card, as for our own" "0|" "$rc|$moved"
repo reapply
commit a "feat: a DL-5 (#21)"; A="$(sha)"
git -C "$R" rm -q a; git -C "$R" commit -qm 'Revert "feat: a DL-5 (#21)" (#40)' -m "This reverts commit $A."; V="$(sha)"
commit a 'Reapply "feat: a DL-5 (#21)" (#41)'; git -C "$R" commit -q --amend -m 'Reapply "feat: a DL-5 (#21)" (#41)' -m "This reverts commit $V."
GH_STUB_FORK_PRS=21 promote
eq "reverted and reapplied by pull requests of ours: its card still does not move" "|21" "$moved|$(withheld)"
eq "…and with only our cardless pull request left behind a non-merge tip, rc 2 as for any such release" "2|true" \
   "$rc|$(has "0 cards newly promoted" "$err")"
commit b "fix: b DL-6 (#23)"
GH_STUB_FORK_PRS=21 promote
eq "…beside work of ours that moves a card, rc 0" "0|2 4|21" "$rc|$moved|$(withheld)"
repo by-fork
commit a "feat: a DL-5 (#21)"; A="$(sha)"
git -C "$R" rm -q a; git -C "$R" commit -qm "fix: b DL-6 (#23)" -m "This reverts commit $A."
GH_STUB_FORK_PRS=23 promote
eq "a fork's squash that reverts ours: its own title moves no card, and ours stays too" "0||23" "$rc|$moved|$(withheld)"

echo "== release-pr-body: what the flag changes, and what a release costs =="
repo fifty
for i in $(seq 1 50); do git -C "$R" commit -q --allow-empty -m "fix: n (#$i)"; done
GH_STUB_FORK_PRS="7" promote
eq "50 commits are one request to GitHub" "50 acme/widget" "$(cat "$GH_STUB_LOG")"
classify() { (cd "$R" && GITHUB_REPOSITORY=acme/widget GH_STUB_FORK_PRS=7 "$RPB" --classify-commits --base v0.1.0 --head HEAD "$@") | awk -F '\037' '$3 == 7 || $4 == 7 { print $1 "|" $3 "|" $4 "|" $5 }'; }
eq "with --withhold-forks the commit ships nothing and names the pull request" "fork||7|" "$(classify --withhold-forks)"
eq "without it the commit is classified as before" "shipped|7||fix: n (#7)" "$(classify)"
frc=0; ferr="$("$RPB" --withhold-forks --manifest 2>&1)" || frc=$?
eq "the flag without --classify-commits is refused" "2|true" "$frc|$(has "works only with --classify-commits" "$ferr")"

_summary "promote-fork-selftest"
