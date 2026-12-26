#!/usr/bin/env bash
# already-green-selftest.sh — `tests/_already-green.sh` says yes for a merge whose tree the pull
# request passed on, and no for each thing that breaks the proof. Real git repositories, with a `curl`
# stand-in for GitHub's API; no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
_mktmp_scratch --home

export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GITHUB_REPOSITORY=acme/widget GITHUB_API_URL=https://api.test STUB="$TMP/api"
mkdir -p "$TMP/path" "$STUB"
cat > "$TMP/path/curl" <<'SH'
#!/usr/bin/env bash
case "${!#}" in
    */actions/workflows/ci.yml/runs\?*) cat "$STUB/runs" ;;
    */pulls\?*)                         cat "$STUB/pulls" ;;
    */issues/7/timeline\?*)             cat "$STUB/timeline" ;;
    *) exit 22 ;;
esac
SH
chmod +x "$TMP/path/curl"

# The repository: `dev` at P, pull request #7 with head H on top of it.
G="$TMP/repo"
git init -q -b dev "$G"; cd "$G"
echo one > a; git add a; git commit -qm base; P="$(git rev-parse HEAD)"
echo two > a; git commit -qam work; H="$(git rev-parse HEAD)"
git update-ref refs/pull/7/head "$H"
git remote add origin "$G"
# squash <tree-ish> <parent> [subject] — a merged commit, printed.
squash() { git commit-tree "$1^{tree}" -p "$2" -m "${3:-work (#7)}"; }
S="$(squash "$H" "$P")"

# facts — the API's answers for a merge that holds the proof.
facts() {
    jq -n --arg h "$H" '{total_count: 1, workflow_runs: [{head_sha: $h, event: "pull_request", path: ".github/workflows/ci.yml",
        conclusion: "success", head_branch: "work", head_repository: {full_name: "acme/widget"}}]}' > "$STUB/runs"
    jq -n --arg h "$H" --arg s "$S" '[{number: 7, head: {sha: $h}, base: {ref: "dev"}, merge_commit_sha: $s},
        {number: 6, head: {sha: "0ld"}, base: {ref: "main"}, merge_commit_sha: null}]' > "$STUB/pulls"
    echo '[{"event":"committed"},{"event":"merged"},{"event":"closed"}]' > "$STUB/timeline"
}
# ask <commit> — run the proof; its exit status in RC, its words in OUT.
ask() { RC=0; OUT="$(PATH="$TMP/path:$PATH" bash "$HERE/_already-green.sh" "$1" 2>&1)" || RC=$?; }
# refuses <label> <words> [commit] — the proof must fail, for the stated reason.
refuses() { ask "${3:-$S}"; eq "$1 ⇒ run the tests" "1 true" "$RC $(has "$2" "$OUT")"; }
# spoil <file> <jq-program> — change one fact in the API's answers.
spoil() { facts; jq "$2" "$STUB/$1" > "$STUB/new"; mv "$STUB/new" "$STUB/$1"; }

echo "== the proof holds =="
facts
ask "$S"; eq "a squash merge of an up-to-date, green pull request" "0" "$RC"
M="$(git commit-tree "$H^{tree}" -p "$P" -p "$H" -m 'Merge pull request #7 from acme/work')"
spoil pulls ".[0].merge_commit_sha = \"$M\""
ask "$M"; eq "a merge commit of one" "0" "$RC"

echo "== git says no =="
facts
refuses "a commit that names no pull request" "names no pull request" "$(squash "$H" "$P" 'pushed directly')"
refuses "a pull request that does not exist" "could not fetch" "$(squash "$H" "$P" 'work (#8)')"
refuses "one file that differs" "the merged files differ" "$(squash "$P" "$P")"
Q="$(git commit-tree "$P^{tree}" -p "$P" -m 'dev moved')"
refuses "the same files, from a head that lacks the dev commit it merged onto" "was not up to date" "$(squash "$H" "$Q")"

echo "== the runs say no =="
for fault in '.workflow_runs[0].conclusion = "failure"' '.workflow_runs[0].conclusion = null' \
             '.workflow_runs[0].event = "push"' '.workflow_runs[0].path = ".github/workflows/other.yml"' \
             '.workflow_runs[0].head_sha = "other"' '.workflow_runs[0].head_repository.full_name = "fork/widget"' \
             '.workflow_runs += [.workflow_runs[0] | .conclusion = "failure"] | .total_count = 2' \
             '.workflow_runs += [.workflow_runs[0] | .head_branch = "twin"] | .total_count = 2' \
             '.total_count = 101' '{total_count: 0, workflow_runs: []}' '{message: "unexpected"}'; do
    spoil runs "$fault"; refuses "$fault" "did not pass in every run"
done

echo "== the pull request says no =="
for fault in '.[0].base.ref = "main"' '.[0].merge_commit_sha = "other"' '.[0].number = 9' \
             '.[1].head.sha = .[0].head.sha' '[]' '. + [range(98) as $i | .[1]]'; do
    spoil pulls "$fault"; refuses "$fault" "not the only pull request"
done
for fault in '. + [{event: "base_ref_changed"}]' '. + [{event: "automatic_base_change_succeeded"}]' \
             '. + [{event: "an_event_added_later"}]' '[]' '[range(100) as $i | .[0]]'; do
    spoil timeline "$fault"; refuses "$fault" "may have changed its base"
done

echo "== an answer that could not be read =="
for f in runs pulls timeline; do
    facts; rm "$STUB/$f"; refuses "no answer for the $f" "could not read"
    facts; echo '<html>' > "$STUB/$f"; ask "$S"
    eq "a page that is not JSON for the $f ⇒ run the tests" "1" "$RC"
done

_summary already-green-selftest
