# shellcheck shell=bash disable=SC1090,SC1091,SC2034
# _release-pr-body-lib.sh — what the release-pr-body selftests share. Source it after
# `_selftest-prelude.sh`, HERE set. It makes the scratch dir and puts the GitHub stub on PATH.
BIN="$HERE/../bin/release-pr-body"
_need -x "$BIN"

contains()     { # <label> <haystack> <needle>
  case "$2" in *"$3"*) ok "$1";; *) bad "$1 — expected to find '$3'";; esac
}
not_contains() { # <label> <haystack> <needle>
  case "$2" in *"$3"*) bad "$1 — must NOT contain '$3'";; *) ok "$1";; esac
}

# Deterministic git identity/config, independent of the runner's.
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
g() { git -c init.defaultBranch=main -c commit.gpgsign=false -c tag.gpgsign=false "$@"; }

_mktmp_scratch; T="$TMP"   # T keeps the fixture's short name; the prelude owns cleanup

# GitHub's answer to "which pull request is this commit", from the fixture repo each case runs in.
# shellcheck source=/dev/null
source "$HERE/_gh-own-pr-stub.sh"
gh_own_pr_stub "$T/gh"
