#!/usr/bin/env bash
# _gh-own-pr-stub.sh — the `curl` stand-in for the one request bin/release-pr-body sends GitHub:
# which merged pull request each commit is the merge commit of. No network.
#
# A selftest sources this file and calls `gh_own_pr_stub <dir>`, which puts the stub on PATH as
# <dir>/curl and exports a token and $GITHUB_REPOSITORY. tests/_promote-curl-stub.sh,
# which serves a board as `curl`, hands it the GraphQL url.
#
# WHAT IT ANSWERS, from the git repo it is run in: a commit is the merge commit of #N when its
# subject ends `(#N)` or opens `Merge pull request #N`, unless a commit before it in the history
# already is. So a later commit whose subject borrows a merged pull request's number gets none, as
# on GitHub, where a pull request has one merge commit. A quoted original (`Revert "x (#21)"`) does
# not end in `(#N)`. Every commit also carries an unrelated OPEN pull request and a MERGED one whose
# merge commit is another commit, because GitHub lists those beside its own. The open one is from a
# fork, the merged one from this repo (GitHub lists a release's pull request like that). A head
# repository is answered only when the query asks for it.
#
# KNOBS: $GH_STUB_LOG       one line per request: how many commits it asked about, and the repo.
#        $GH_STUB_AUTH      a file that receives the header read from stdin.
#        $GH_STUB_ARGV      a file that receives the arguments.
#        $GH_STUB_TRANSPORT exit with this curl status, answering nothing.
#        $GH_STUB_STATUS / $GH_STUB_BODY   answer this instead (either alone is enough).
#        $GH_STUB_UNKNOWN   a full sha GitHub does not have: answered null.
#        $GH_STUB_FORK_PRS      space-separated numbers of the pull requests that came from a fork.
#        $GH_STUB_HEADLESS_PRS  the same, for those whose head repository is gone: answered null.
#        $GH_STUB_BROUGHT_IN    space-separated `<full sha>:<number>`: that commit came in with merged
#                               pull request #number, whose merge commit is another commit.
#        $GH_STUB_ALSO_MERGED   the same shape: that commit is #number's merge commit too.
#        $GH_STUB_BARE          when set, the two unrelated pull requests are left out.
#        $GH_STUB_FAST_FORWARD  the same, and the commit is #number's own head as well, as for a pull
#                               request whose branch was fast-forwarded. A head commit is answered only
#                               when the query asks for it.

if [ "${BASH_SOURCE[0]}" != "$0" ]; then
    GH_OWN_PR_STUB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_gh-own-pr-stub.sh"
    export GH_OWN_PR_STUB
    gh_own_pr_stub() {
        mkdir -p "$1"
        { printf '#!/usr/bin/env bash\n'; printf 'exec bash %q "$@"\n' "$GH_OWN_PR_STUB"; } > "$1/curl"
        chmod +x "$1/curl"
        export PATH="$1:$PATH" GITHUB_TOKEN=stub-token GITHUB_REPOSITORY=acme/widget
    }
    return 0
fi

set -euo pipefail
url=""; data=""; want=""
[ -z "${GH_STUB_ARGV:-}" ] || printf '%s\n' "$*" > "$GH_STUB_ARGV"
for a in "$@"; do
    if [ -n "$want" ]; then data="$a"; want=""; continue; fi
    case "$a" in --data) want=1 ;; https://*) url="$a" ;; esac
done
case "$url" in */graphql) ;; *) echo "gh-own-pr-stub: unexpected url '$url'" >&2; exit 2 ;; esac
auth="$(cat)"
[ -z "${GH_STUB_AUTH:-}" ] || printf '%s\n' "$auth" > "$GH_STUB_AUTH"
shas="$(jq -r '.query | [scan("oid: \"([0-9a-f]{40})\"")[0]] | .[]' <<<"$data")"
if [ -n "${GH_STUB_LOG:-}" ]; then
    printf '%s %s\n' "$(grep -c . <<<"$shas")" "$(jq -r '"\(.variables.o)/\(.variables.r)"' <<<"$data")" >> "$GH_STUB_LOG"
fi
if [ -n "${GH_STUB_TRANSPORT:-}" ]; then exit "$GH_STUB_TRANSPORT"; fi
if [ -n "${GH_STUB_STATUS:-}${GH_STUB_BODY:-}" ]; then
    printf '%s\n%s' "${GH_STUB_BODY:-}" "${GH_STUB_STATUS:-200}"; exit 0
fi
# shellcheck disable=SC2086 # one full sha per word
owned="$(git log --topo-order --reverse --format='%H%x09%s' $shas -- | awk -F'\t' '
    { n = ""
      if (match($2, /\(#[0-9]+\)[ \t]*$/)) { n = substr($2, RSTART + 2); sub(/\).*/, "", n) }
      else if ($2 ~ /^Merge pull request #[0-9]+/) { n = $2; sub(/^Merge pull request #/, "", n); sub(/[^0-9].*/, "", n) }
      if (n != "" && !(n in seen)) { seen[n] = 1; print $1 " " n } }')"
jq -nj --arg shas "$shas" --arg owned "$owned" --arg unknown "${GH_STUB_UNKNOWN:-}" \
    --arg forks "${GH_STUB_FORK_PRS:-}" --arg headless "${GH_STUB_HEADLESS_PRS:-}" \
    --arg brought "${GH_STUB_BROUGHT_IN:-}" --arg also "${GH_STUB_ALSO_MERGED:-}" \
    --arg bare "${GH_STUB_BARE:-}" --arg ff "${GH_STUB_FAST_FORWARD:-}" --argjson tips "$(jq '.query | contains("headRefOid")' <<<"$data")" \
    --argjson heads "$(jq '.query | contains("headRepository { id }")' <<<"$data")" '
    def words: split(" ") | map(select(. != ""));
    def listed($h): words | map(split(":") | select(.[0] == $h) | .[1] | tonumber);
    def head: if $heads | not then .
        elif (.number | tostring) as $n | $headless | words | index($n) then . + { headRepository: null }
        elif (.number | tostring) as $n | $forks + " 9001" | words | index($n) then . + { headRepository: { id: "R_fork" } }
        else . + { headRepository: { id: "R_own" } } end;
    def tip: if $tips then { headRefOid: ("3" * 40) } + . else del(.headRefOid) end;
    ($owned | split("\n") | map(select(. != "") | split(" ") | {(.[0]): (.[1] | tonumber)}) | add // {}) as $own
    | ($shas | split("\n")) as $s
    | [ { number: 9001, merged: false, mergeCommit: { oid: ("0" * 40) } },
        { number: 9002, merged: true,  mergeCommit: { oid: ("1" * 40) } } ] | (if $bare == "" then . else [] end) as $other
    | { data: { repository: ({ id: "R_own" } + ([ range(0; $s | length) as $i | $s[$i] as $h
          | { ("c\($i)"): (if $h == $unknown then null else
              ($other + ($brought | listed($h) | map({ number: ., merged: true, mergeCommit: { oid: ("2" * 40) } }))
                      + ($ff | listed($h) | map({ number: ., merged: true, mergeCommit: { oid: $h }, headRefOid: $h }))
                      + ($also | listed($h) | map({ number: ., merged: true, mergeCommit: { oid: $h } })) + (if $own[$h] then [ { number: $own[$h], merged: true, mergeCommit: { oid: $h } } ] else [] end)) as $n
              | { associatedPullRequests: { totalCount: ($n | length), nodes: ($n | map(head | tip)) } } end) } ] | add)) } }'
printf '\n200'
