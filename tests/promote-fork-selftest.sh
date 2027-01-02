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

echo "== the private fork of a security advisory: GitHub lists no pull request of it =="
# RED when: the title is not looked for, a commit of ours beside that merge is taken for the fork's, the
# rule overrules a pull request of ours, or a failed or impossible read of the history counts as ours.
short() { git -C "$R" rev-parse --short "$1"; }
# from_advisory: `<commit>><merge>` for each line that withholds one, sorted.
from_advisory() { sed -nE 's/^  ⊘ ([0-9a-f]+): came in from the private fork of a security advisory, merged as ([0-9a-f]+) .*/\1>\2/p' <<<"$err" | sort | paste -sd' ' - || true; }
# advise <merge title>: our direct push DL-6, with the advisory's A (DL-5) and B merged beside it as M.
advise() {
  git -C "$R" checkout -q -b advisory; commit a "fix: SENTINEL DL-5"; A="$(sha)"; commit b "fix: SENTINEL too"; B="$(sha)"
  git -C "$R" checkout -q main; commit c "fix: c DL-6"
  git -C "$R" merge -q --no-ff -m "$1" -m "SENTINEL DL-5" advisory; M="$(sha)"
}
repo advisory; advise "Merge commit from fork"; commit d "docs: d"
both="$(printf '%s\n' "$(short "$A")>$(short "$M")" "$(short "$B")>$(short "$M")" | sort | paste -sd' ' -)"
for bare in "" 1; do
  GH_STUB_BARE="$bare" promote
  eq "GitHub lists ${bare:+not even }our release: its card stays, our direct push moves its own" "0|2" "$rc|$moved"
  eq "…each commit is named with the merge, the merge is counted once, and no text of its author is printed" "$both|true|false" \
     "$(from_advisory)|$(has " 1 fork-prs-withheld, " "$out")|$(has SENTINEL "$out$err")"
done
GH_STUB_FAST_FORWARD="$B:90 $M:90" promote
eq "a release fast-forwarded to it: the same" "0|2|$both" "$rc|$moved|$(from_advisory)"
GH_STUB_ALSO_MERGED="$A:44" promote
eq "a pull request of ours made one of the commits: that one is ours" "0|1 2|$(short "$B")>$(short "$M")" "$rc|$moved|$(from_advisory)"
rows() { (cd "$R" && GITHUB_REPOSITORY=acme/widget "$RPB" --classify-commits --base v0.1.0 --head HEAD "$@") | awk -F '\037' -v s="$A" '$2 == s { print $1 "|" $3 "|" $4 "|" $5 }'; }
eq "release-pr-body names the merge in full, and only under the flag" "fork||advisory:$M||shipped|||fix: SENTINEL DL-5" \
   "$(rows --withhold-forks)|$(rows)"
# A git that fails on the one call GIT_FAIL_ON is a part of: at once, or, with GIT_FAIL_LATE, after its output.
REAL_GIT="$(command -v git)"; export REAL_GIT
cat > "$TMP/bin/git" <<'STUB'
#!/usr/bin/env bash
if [ -n "${GIT_FAIL_ON:-}" ] && [[ "$*" == *"$GIT_FAIL_ON"* ]]; then [ -z "${GIT_FAIL_LATE:-}" ] || "$REAL_GIT" "$@"; exit 128; fi
exec "$REAL_GIT" "$@"
STUB
chmod +x "$TMP/bin/git"
for call in '--format=%H%x1f%P%x1f%s' "rev-list $M^1..$M"; do
  GIT_FAIL_ON="$call" promote
  eq "git fails at ${call%% *}: rc 2, no card moved, and the reason is printed" "2||true" \
     "$rc|$moved|$(has "what came in from a security advisory's fork cannot be read" "$err")"
done
for late in "" 1; do
  GIT_FAIL_ON="log -z --topo-order" GIT_FAIL_LATE="$late" promote
  eq "git fails ${late:+late }at the read of the messages: rc 2, no card moved, and the reason is printed" "2||true" \
     "$rc|$moved|$(has "the range cannot be read, so it cannot be classified" "$err")"
done
rm "$TMP/bin/git"
repo other-title; advise "Merge commit from fork of a friend"
promote
eq "control, a merge with another title: both cards move" "0|1 2|" "$rc|$moved|$(from_advisory)"
repo advisory-squash
commit a "feat: a DL-5 (#21)"; A="$(sha)"; git -C "$R" rm -q a; git -C "$R" commit -qm 'Revert "feat: a DL-5 (#21)" (#40)' -m "This reverts commit $A."; V="$(sha)"
echo z > "$R/z"; git -C "$R" add z; git -C "$R" commit -qm "Merge commit from fork" -m "This reverts commit $V."
promote
eq "a squashed advisory says that it reverts our revert: our reverted work moves no card" "|$(short HEAD)>$(short HEAD)|true" \
   "$moved|$(from_advisory)|$(has "2 commits-unmeasured" "$out")"
repo advisory-decoy
git -C "$R" checkout -q -b advisory; commit a "feat: gone"; git -C "$R" checkout -q main
git -C "$R" merge -q --no-ff -m "Merge commit from fork" advisory; commit b x
git -C "$R" commit -q --amend -m 'Revert "feat: gone" (#23)' -m "This reverts commit 1234567890123456789012345678901234567890."
promote
eq "an advisory's commit is no copy of what our revert names: the revert stays not measured" "|true" "$moved|$(has "1 commits-unmeasured" "$out")"
# A branch made from the advisory's commit, and merged again: a clone of depth 3 holds that commit and not
# the advisory's merge.
repo deep; git -C "$R" tag -d v0.1.0 >/dev/null; advise "Merge commit from fork"
commit d "docs: d"; git -C "$R" tag v0.1.0
git -C "$R" checkout -q -b side "$A"; commit e "docs: e"; git -C "$R" checkout -q main; commit f "fix: f DL-6 (#23)"
git -C "$R" merge -q --no-ff -m "Merge branch side" side
git clone -q --depth 3 "file://$R" "$TMP/deep-clone" 2>/dev/null; R="$TMP/deep-clone"
eq "fixture: the shallow clone has the commit and not the merge" "true|no" \
   "$(git -C "$R" rev-parse --is-shallow-repository)|$(git -C "$R" cat-file -e "$M" 2>/dev/null && echo yes || echo no)"
promote
eq "in a shallow clone its card stays, and our squash moves its cards" "0|2 4" "$rc|$moved"
eq "…the commit is NOT MEASURED, and told from a commit that is reverted" "true|true" \
   "$(has "$(short "$A"): NOT MEASURED — GitHub names no pull request that made it, and in a shallow clone" "$err")|$(has "2 commits-unmeasured" "$out")"

echo "== a message cannot hide a commit of ours, nor speak for one =="
# RED when: a byte that a message can hold ends a record, or a `read` of titles or bodies runs in a UTF-8
# locale, where half a character at the end takes the separator after it.
taken_out() { repo "$1"; commit w "feat: w DL-5 (#21)"; git -C "$R" revert --no-edit HEAD >/dev/null; V="$(sha)"; }
# stranger <printf format> [args...]: one commit with that message, byte for byte, on a branch of its own.
# `git commit` would repair a message that is not UTF-8, so the commit object is written as it is.
# Its date is later than every other, so `git log` lists the commit it was made on right after it.
stranger() {
  local later=$(($(date +%s) + 60))
  git -C "$R" checkout -q -b theirs; echo q > "$R/q"; git -C "$R" add q
  # shellcheck disable=SC2059 # the format is the test's own
  Q="$({ printf 'tree %s\nparent %s\nauthor t <t@example.invalid> %s +0000\ncommitter t <t@example.invalid> %s +0000\n\n' \
         "$(git -C "$R" write-tree)" "$(sha)" "$later" "$later"; printf "$@"; } | git -C "$R" hash-object -t commit -w --stdin)"
  git -C "$R" reset -q --hard "$Q"; git -C "$R" checkout -q main
}
# merged_as <advisory|fork>: merge that branch with a merge commit, and promote.
merged_as() {
  case "$1" in
    advisory) git -C "$R" merge -q --no-ff -m "Merge commit from fork" theirs; promote ;;
    fork) git -C "$R" merge -q --no-ff -m "Merge pull request #66 from x/y" theirs; GH_STUB_FORK_PRS=66 GH_STUB_BROUGHT_IN="$Q:66" promote ;;
  esac
}
HALF='\342'   # the first of three bytes
export LC_ALL=C.UTF-8
IFS= read -r line < <(printf "a$HALF\nb\n")
case "$line" in *b) ;; *) echo "  skip: this bash does not join lines at half a character, so those checks cannot fail here" ;; esac
for how in advisory fork; do
  taken_out "record-$how"; commit x "chore: x (#30)"
  promote; eq "control ($how), our reverted work: no card moves" "" "$moved"
  stranger 'fix: q\n\n\036%s\037x\037\nThis reverts commit %s.\n' "$(sha)" "$V"; merged_as "$how"
  eq "$how: a made-up record says that our later commit reverts our revert: still none" "" "$moved"
  taken_out "half-body-$how"; stranger "fix: q\n\nhalf $HALF"; merged_as "$how"
  eq "$how: a body that ends in half a character does not hide our revert after it: still none" "" "$moved"
  repo "half-title-$how"; commit b "fix: b DL-6 (#23)"; stranger "fix: q $HALF"; merged_as "$how"
  eq "$how: a title that ends so does not hide our work after it: its cards move" "0|2 4" "$rc|$moved"
done
repo half-advisory; advise "Merge commit from fork"; stranger "fix: q $HALF"; merged_as fork
eq "a fork's title that ends so does not hide an advisory's merge: its card stays" "0|2|$(short "$A")>$(short "$M")" \
   "$rc|$moved|$(from_advisory | tr ' ' '\n' | command grep "^$(short "$A")>")"
repo half-copy; commit a "feat: gone DL-5 (#21)"; stranger "fix: q $HALF"; merged_as fork; commit b x
git -C "$R" commit -q --amend -m 'Revert "feat: gone DL-5" (#23)' -m "This reverts commit 1234567890123456789012345678901234567890."
GH_STUB_FORK_PRS=66 GH_STUB_BROUGHT_IN="$Q:66" promote
eq "…nor the copy of ours that our revert names: its cards stay, and the revert's own moves" "0|4" "$rc|$moved"
repo half-ours; commit b "fix: b DL-6"; stranger "fix: q DL-5 $HALF"; git -C "$R" merge -q --ff-only theirs; promote
eq "a commit of ours with such a title does not hide the next: both cards move" "0|1 2" "$rc|$moved"
unset LC_ALL

echo "== a release that was fast-forwarded: GitHub may call the last commit the release's own =="
# RED when: a pull request whose own head is the commit settles whose it is, or no longer counts at all.
repo ff; commit a "feat: a DL-5 (#21)"; A="$(sha)"
GH_STUB_FORK_PRS=21 GH_STUB_FAST_FORWARD="$A:90" promote
eq "the commit is a fork's squash: no card moves, and the fork's pull request is named" "0||21" "$rc|$moved|$(withheld)"
GH_STUB_FAST_FORWARD="$A:90" promote
eq "it is our own squash: the cards of our pull request move" "0|1 3|" "$rc|$moved|$(withheld)"
repo ff-push; commit a "feat: a DL-5"; A="$(sha)"
GH_STUB_FAST_FORWARD="$A:23" promote
eq "a pull request of ours that was itself fast-forwarded: its cards move" "0|1 4|" "$rc|$moved|$(withheld)"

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
eq "…which names the fork's withheld pull request as a possible cause" "true" "$(has "or the missing card belongs to a pull request from a fork (1 fork-prs-withheld, named above)" "$err")"
commit b "fix: b DL-6 (#23)"
GH_STUB_FORK_PRS=21 promote
eq "…beside work of ours that moves a card, rc 0" "0|2 4|21" "$rc|$moved|$(withheld)"
repo by-fork
commit a "feat: a DL-5 (#21)"; A="$(sha)"
git -C "$R" rm -q a; git -C "$R" commit -qm "fix: b DL-6 (#23)" -m "This reverts commit $A."
GH_STUB_FORK_PRS=23 promote
eq "a fork's squash that reverts ours: its own title moves no card, and ours stays too" "0||23" "$rc|$moved|$(withheld)"

echo "== a fork's commit says that it reverts ours: only a claim =="
# left_out <sha>: the line that names a commit a fork's revert line leaves in doubt.
left_out() { grep -E "⚠ $(git -C "$R" rev-parse --short "$1"): NOT MEASURED — commit $(git -C "$R" rev-parse --short HEAD), from a fork's pull request, claims" <<<"$err" | grep -c . || true; }
# reverts <original> <revert subject>: a commit that removes file a and reverts <original>.
reverts() { git -C "$R" rm -q a; git -C "$R" commit -qm "$2" -m "This reverts commit $1."; }
# claims <original> [subject]: a commit with an unrelated change that says it reverts <original>.
claims() { echo "$1" > "$R/z"; git -C "$R" add z; git -C "$R" commit -qm "${2:-docs: typo (#66)}" -m "This reverts commit $1."; }
repo taken-out
commit a "feat: a DL-5 (#21)"; A="$(sha)"; reverts "$A" 'Revert "feat: a DL-5 (#21)" (#40)'; V="$(sha)"
commit z "docs: typo (#66)"
GH_STUB_FORK_PRS=66 promote
eq "control, a fork's commit without the line: our reverted work moves no card" "|66" "$moved|$(withheld)"
git -C "$R" reset -q --hard "$V"; claims "$V"
GH_STUB_FORK_PRS=66 promote
eq "a fork's unrelated change says it reverts our revert: our reverted work still moves no card" "|66" "$moved|$(withheld)"
eq "…our revert and our original are each named, and both are counted" "1|1|true" \
   "$(left_out "$V")|$(left_out "$A")|$(has "2 commits-unmeasured" "$out")"
GH_STUB_FORK_PRS="" promote
eq "the same commit from this repo is a revert as before, and our work ships again" "1 3|" "$moved|$(withheld)"
git -C "$R" reset -q --hard "$V"; git -C "$R" revert --no-edit HEAD >/dev/null
GH_STUB_FORK_PRS=66 GH_STUB_BROUGHT_IN="$(sha):66" promote
eq "a fork's real git revert of it, brought in by a merge commit: the same" "|66|1|1" \
   "$moved|$(withheld)|$(left_out "$V")|$(left_out "$A")"
repo chain
commit a "feat: a DL-5 (#21)"; A="$(sha)"; T="$A"
for n in 40 41 42; do claims "$T" "fix: step (#$n)"; T="$(sha)"; done
promote
eq "a chain of three reverts of ours: the original is taken out" "" "$moved"
claims "$T"
GH_STUB_FORK_PRS=66 promote
eq "a fork's claim on top of the chain moves no card, and names the original" "|1" "$moved|$(left_out "$A")"
repo plain-claim
commit a "feat: a DL-5 (#21)"; A="$(sha)"; commit b "fix: b DL-6 (#23)"; claims "$A"
GH_STUB_FORK_PRS=66 promote
eq "a fork says it reverts our live work: that card stays, ours beside it moves" "0|2 4|1" "$rc|$moved|$(left_out "$A")"
eq "…and the run does not say that the work was reverted" "false" "$(has "reverted in this range" "$err")"
F="$(sha)"; git -C "$R" revert --no-edit "$F" >/dev/null
GH_STUB_FORK_PRS=66 promote
eq "our own revert of the fork's commit ends the claim: every card of ours moves" "0|1 2 3 4" "$rc|$moved"
repo decoy
commit a "feat: gone (#66)"; commit b 'x'
git -C "$R" commit -q --amend -m 'Revert "feat: gone" (#23)' -m "This reverts commit 1234567890123456789012345678901234567890."
promote
eq "our revert of a rebased commit of ours is measured by that commit's copy, and its card moves" "4" "$moved"
GH_STUB_FORK_PRS=66 promote
eq "a fork's commit with the quoted title is no such copy: the revert stays not measured, and its card stays" "|true" \
   "$moved|$(has "1 commits-unmeasured" "$out")"

echo "== the revert of a fork's pull request, with a title cut before its closing quote =="
repo cut
commit a 'feat: x" DL-5 and more words (#21)'; A="$(sha)"; reverts "$A" 'Revert "feat: x" DL-5 and more wo… (#23)'
GH_STUB_FORK_PRS=21 promote
eq "what follows the quote mark of its author moves no card; our own pull request's card moves" "0|4" "$rc|$moved"
eq "…and the revert is named and counted" "true|true" \
   "$(has "$(git -C "$R" rev-parse --short HEAD): names a decision number after a quoted title" "$err")|$(has "1 commits-unmeasured" "$out")"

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
