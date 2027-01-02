#!/usr/bin/env bash
# board-card-start-fork-selftest.sh — a checkout of a stranger's branch starts, stamps and assigns no
# card, whatever its name; a checkout of our own still does. The real post-checkout hook fires on real
# checkouts in a clone of a local stand-in for our repository, with a faked kanban API.
#
# `gh` itself is not run: `gh_fork` and `gh_own` are the git commands `gh pr checkout` gives, in its
# order, as gh 2.108.0 was seen to give them. A gh that gives others is not tested here.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
BCS="${BCS_RUN:-$HERE/../bin/board-card-start}"
_need -x "$BCS"
_mktmp_scratch --home
# shellcheck source=/dev/null
source "$HERE/_kb-api-stub.sh"
kb_stub_scrub_env
kb_stub_board_config t 42 \
    'export KB_STAGE_IN_PROGRESS=84' 'export KB_STAGE_BACKLOG=81' 'export KB_STAGE_PRIORITIZED=82'
kb_stub_install
ln -s "$(readlink -f "$BCS")" "$TMP/bin/board-card-start"
jq -cn --arg h "$KB_STUB_HOST" '{project: "acme", roster: [{name: "builder", kanban_user_id: {($h): 7}}]}' > "$TMP/coord.json"
export COORD_CONFIG="$TMP/coord.json" COORD_AGENT=builder KB_BCS_LOG="$TMP/bcs.log"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TERMINAL_PROMPT=0

# Card 4242 waits in Backlog, and shows each write that this checkout has made.
kb_stub_route() {
    local card='{"id":4242,"board_id":42,"workflow_stage_id":81,"payload":{},"tags":[],"assigned_user_id":null,"comments":[]}'
    case "$1 $2" in
        "GET "*/tasks/4242.json*)
            printf '200\n'
            awk -F'\t' '$1 == "PATCH"' "$KB_STUB_LOG" | cut -f3- | jq -cs --argjson c "$card" '{data: (reduce .[] as $p ($c; . * $p))}' ;;
        "GET "*/tasks/search.json*) printf '200\n{"data":[],"meta":{"last_page":1,"total":0}}' ;;
        "PATCH "*) printf '200\n{"data":{"id":4242}}' ;;
        *) printf '404\n{"message":"unrouted"}' ;;
    esac
}
export -f kb_stub_route

# ours.git has our branch card-4242 and, at refs/pull/66/head, the pull request of stranger.git's.
git -c init.defaultBranch=dev init -q "$TMP/seed"
git -C "$TMP/seed" commit -q --allow-empty -m base
git -C "$TMP/seed" checkout -q -b theirs; git -C "$TMP/seed" commit -q --allow-empty -m theirs
git -C "$TMP/seed" checkout -q -b own dev; git -C "$TMP/seed" commit -q --allow-empty -m own
git -C "$TMP/seed" checkout -q dev
git clone -q --bare "$TMP/seed" "$TMP/ours.git"; git clone -q --bare "$TMP/seed" "$TMP/stranger.git"
for b in card-4242 card-4242-dl-5; do
    git -C "$TMP/ours.git" branch "$b" own; git -C "$TMP/stranger.git" branch "$b" theirs
done
git -C "$TMP/ours.git" update-ref refs/pull/66/head theirs

# clone: a fresh, armed clone of ours, which becomes the current directory.
clone() {
    cd "$TMP"; rm -rf "$TMP/maint" "$TMP/wt"
    git clone -q "$TMP/ours.git" "$TMP/maint"; cd "$TMP/maint"
    git config kanban.board-id 42; git config kanban.automove-on-checkout true
    cp "$HERE/../hooks/post-checkout" .git/hooks/; chmod +x .git/hooks/post-checkout
    fresh
}
fresh() { kb_stub_reset; rm -f "$KB_BCS_LOG"; }
writes() { kb_stub_bodies PATCH /tasks/4242.json | jq -cS . | paste -sd' ' -; }
gh_fork() {
    git fetch -q origin "refs/pull/66/head:$1" --no-tags && git checkout -q "$1" &&
        git config "branch.$1.remote" origin && git config "branch.$1.pushRemote" origin &&
        git config "branch.$1.merge" refs/pull/66/head
}
gh_own() {
    git fetch -q origin "+refs/heads/$1:refs/remotes/origin/$1" --no-tags &&
        git checkout -q -b "$1" --track "origin/$1"
}
MOVE='{"workflow_stage_id":84} {"assigned_user_id":7}'
STAMP='{"payload":{"dl_number":"DL-0005"}}'

# The board is not even read, and one line in the log says why.
withheld() {
    eq "$1: no request to the board" "" "$(cat "$KB_STUB_LOG")"
    eq "…and one line says so" "1|true" "$(grep -c . "$KB_BCS_LOG" 2>/dev/null || true)|$(has "no card is started" "$(cat "$KB_BCS_LOG" 2>/dev/null)")"
}
started() { eq "$1: the card is started and assigned" "$MOVE" "$(writes)"; }

echo "== a pull request from a fork =="
clone; gh_fork card-4242
withheld "gh pr checkout, before gh has written its settings"
git checkout -q dev; fresh; git checkout -q card-4242
withheld "the same branch again, with gh's settings"
out="$(board-card-start --lint card-4242 2>&1)"
eq "…and the push advice names the reason and what to do" "true|true" \
   "$(has "no card is started" "$out")|$(has "pass the branch name to board-card-start" "$out")"
clone; gh_fork card-4242-dl-5
withheld "a branch that also names a decision number"
clone; git fetch -q origin pull/66/head:card-4242; git checkout -q card-4242
withheld "git fetch origin pull/66/head:card-4242"
clone; git fetch -q origin refs/pull/66/head; git checkout -q -b card-4242 FETCH_HEAD
withheld "gh pr checkout into a worktree it made before (a branch created from FETCH_HEAD)"
clone; git fetch -q origin refs/pull/66/head:card-4242; git worktree add -q "$TMP/wt" card-4242
withheld "gh pr checkout --worktree"
clone; git branch -q card-4242; git fetch -q origin +refs/pull/66/head:card-4242; git checkout -q card-4242
withheld "a branch of ours that the pull request was fetched over"
clone; git checkout -q -b card-4242; git fetch -q origin refs/pull/66/head --no-tags; git merge -q --ff-only FETCH_HEAD
git config branch.card-4242.remote origin; git config branch.card-4242.merge refs/pull/66/head
git checkout -q dev; fresh; git checkout -q card-4242
withheld "a branch of ours that gh merged the pull request into, where only the settings show it"

echo "== a branch of a fork that is a remote here =="
clone; git remote add stranger "$TMP/stranger.git"; git fetch -q stranger
git checkout -q -b card-4242 --track stranger/card-4242
withheld "gh pr checkout, when the fork is a remote"
clone; git remote add stranger "$TMP/stranger.git"; git fetch -q stranger
git checkout -q --no-track -b card-4242 stranger/card-4242
withheld "the same without tracking"
git remote remove stranger; git checkout -q dev; fresh; git checkout -q card-4242
withheld "the same, after the remote was removed"
clone; git fetch -q "$TMP/stranger.git" card-4242:card-4242; git checkout -q card-4242
withheld "a fetch from the fork's address"
git config branch.card-4242.remote "$TMP/stranger.git"; git config branch.card-4242.merge refs/heads/card-4242
git reflog expire --expire=all refs/heads/card-4242; git checkout -q dev; fresh; git checkout -q card-4242
withheld "a fork's address in the settings, and no log of the branch"
clone; git remote rename origin me; git remote add up "$TMP/stranger.git"; git config remote.up.gh-resolved base
git checkout -q -b card-4242 me/card-4242
withheld "a clone of a fork, where gh marked another remote as the repository"

echo "== git does not say where the branch came from =="
clone; git config core.logAllRefUpdates false; git checkout -q --no-track -b card-4242 origin/dev
withheld "a clone that keeps no log of its branches"

echo "== our own branches, with the network down =="
clone; git remote set-url origin "$TMP/gone.git"
git checkout -q -b card-4242; started "git checkout -b"
git checkout -q dev; fresh; git checkout -q card-4242; started "…and again"
clone; git remote set-url origin "$TMP/gone.git"
git checkout -q card-4242; started "a checkout of origin/card-4242"
clone; git checkout -q --no-track -b card-4242 origin/dev; started "a branch from origin/dev without tracking"
clone; git checkout -q -b card-4242 "$(git rev-parse origin/dev)"; started "a branch from a commit"
clone; git worktree add -q -b card-4242 "$TMP/wt" origin/dev; started "a new branch in a worktree"
clone; gh_own card-4242; started "gh pr checkout of our own pull request"
clone; gh_own card-4242-dl-5
eq "…and one that names a decision number is stamped too" "$STAMP $MOVE" "$(writes)"
clone; git fetch -q origin card-4242:card-4242; git checkout -q card-4242; started "git fetch origin card-4242:card-4242"
clone; git remote rename origin github; git checkout -q card-4242; started "our only remote under another name"
clone; git remote rename origin github; git remote add fork "$TMP/stranger.git"; git config remote.github.gh-resolved base
git checkout -q -b card-4242 github/card-4242; started "the remote that gh marked as the repository"
clone; git remote add stranger "$TMP/stranger.git"; git fetch -q stranger
git checkout -q -b card-4242 origin/card-4242; started "our branch, where a fork has one of the same name"

echo "== a person names the branch =="
clone; gh_fork card-4242; fresh
board-card-start card-4242 2>/dev/null; started "board-card-start card-4242 on a fork's branch"
clone; gh_fork card-4242; fresh
err="$(board-card-start 2>&1)"
withheld "board-card-start without a name, as the hook calls it"
eq "…and the person sees the line" "true" "$(has "no card is started" "$err")"

echo "== the board does not answer =="
clone
kb_stub_route() { printf '!curl 7'; }; export -f kb_stub_route
rc=0; git checkout -q card-4242 || rc=$?
eq "our own branch: the checkout works, nothing is written, and the log names the cause" "0||true" \
   "$rc|$(writes)|$(has "unreachable" "$(cat "$KB_BCS_LOG")")"

_summary "board-card-start-fork-selftest"
