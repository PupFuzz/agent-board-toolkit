#!/usr/bin/env bash
# release-pr-body-review-selftest.sh — which pull request `bin/release-pr-body` says a commit is, and
# whether it was reviewed: the Review: sentence, merge trains, direct-push reverts, and GitHub's answer.
# Real fixture repos, a stub verifier, no network.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
# shellcheck source=/dev/null
source "$HERE/_release-pr-body-lib.sh"

echo "== the Review: sentence reports each bundled change's review record (card#11149, card#15178) =="
# THE CONTRACT: one verifier call per bundled PR, `<verifier> <owner>/<repo>#<pr>`; exit 0 is a
# record, 1 is none, 2 is unmeasured. With no verifier, or one turned off, nothing is measured and
# the sentence says so. Any other exit, a timeout, or a verifier that cannot run refuses: rc 2, no
# body. The sentence states its denominator and never folds unmeasured into either of the other two.
#
# THE FIXTURE. v0.1.0 → #11, #12, #13 (RV_MID) → a commit with no PR number → a direct push whose
# subject ends `(#11)`, which is not #11's merge commit. `v0.1.0..RV_MID` is three PRs;
# `v0.1.0..HEAD` adds two changes with no pull request of their own, named by short sha.
RV="$T/rv"; RVR="$RV/repo"; RVB="$RV/bin"; mkdir -p "$RVB"
g init -q "$RVR"
echo 0 > "$RVR/f"; g -C "$RVR" add f; g -C "$RVR" commit -qm "chore: init"; g -C "$RVR" tag v0.1.0
echo 1 > "$RVR/f"; g -C "$RVR" commit -qam "feat: eleven (#11)"
echo 2 > "$RVR/f"; g -C "$RVR" commit -qam "fix: twelve (#12)"
echo 3 > "$RVR/f"; g -C "$RVR" commit -qam "docs: thirteen (#13)"
RV_MID="$(g -C "$RVR" rev-parse HEAD)"
echo 4 > "$RVR/f"; g -C "$RVR" commit -qam "chore: a direct push with no pull request"
RV_NOPR="$(g -C "$RVR" log -1 --format=%h)"
echo 5 > "$RVR/f"; g -C "$RVR" commit -qam "fix: eleven again (#11)"
RV_BORROW="$(g -C "$RVR" log -1 --format=%h)"
echo '{"tag_format": "v{{version}}"}' > "$RVR/.release-pr.json"

# The stub verifier: exit code per PR from RV_MAP ("11=0 12=1"), RV_DEFAULT otherwise; it sleeps
# RV_SLEEP seconds first when the PR is RV_SLOW (`all`: every PR), and appends every argument it was given to RV_LOG.
cat > "$RVB/coord-review-verify" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RV_LOG"
pr="${1##*#}"
if [ "$pr" = "${RV_SLOW:-}" ] || [ "${RV_SLOW:-}" = all ]; then sleep "${RV_SLEEP:-0}"; fi
for kv in ${RV_MAP:-}; do
  if [ "${kv%%=*}" = "$pr" ]; then exit "${kv#*=}"; fi
done
exit "${RV_DEFAULT:-0}"
EOF
chmod +x "$RVB/coord-review-verify"
printf '#!/usr/bin/env bash\nexit 0\n' > "$RV/not-executable"

# A PATH with every directory that carries a real `coord-review-verify` removed, so the no-verifier
# case is not decided by whatever the host running this suite has installed.
RV_PATH=""
IFS=: read -r -a _rv_dirs <<< "$PATH"
for _d in "${_rv_dirs[@]}"; do
  [[ -x "$_d/coord-review-verify" ]] && continue
  RV_PATH="${RV_PATH:+$RV_PATH:}$_d"
done
eq "witness: the scrubbed PATH finds no coord-review-verify" "" "$(PATH="$RV_PATH" command -v coord-review-verify || true)"

# THE PRELUDE'S FLOOR HOLDS. Every call in this file that does not deliberately remove the variable
# (`env -u RELEASE_PR_REVIEW_VERIFIER`) runs the generator with the ambient environment, and a host with a real `coord-review-verify` on PATH would otherwise have it
# call the real `gh api` once per bundled PR. So the floor is asserted from the call side: a
# verifier IS on PATH here (the stub), and an ambient call must still not reach it. CI has no
# verifier of its own, so this pair is what reds there if the floor is dropped.
: > "$RV/log"
( cd "$RVR" && PATH="$RVB:$PATH" GITHUB_REPOSITORY=acme/widget RV_LOG="$RV/log" \
    "$BIN" --version 0.2.0 --base v0.1.0 --head "$RV_MID" ) >/dev/null 2>&1 || true
eq "an ambient call never runs a verifier on PATH (the suite floor)" "" "$(cat "$RV/log")"
: > "$RV/log"
( cd "$RVR" && env -u RELEASE_PR_REVIEW_VERIFIER PATH="$RVB:$PATH" GITHUB_REPOSITORY=acme/widget RV_LOG="$RV/log" \
    "$BIN" --version 0.2.0 --base v0.1.0 --head "$RV_MID" ) >/dev/null 2>&1 || true
eq "control: without the floor the same call DOES run it" "true" "$(has 'acme/widget#11' "$(cat "$RV/log")")"

# _rv <head> [VAR=value ...] — run the generator over v0.1.0..<head> under the scrubbed PATH with
# the stub dir prepended, GITHUB_REPOSITORY=acme/widget, and the extra env given. Sets RV_RC,
# RV_OUT (stdout), RV_ERR (stderr), RV_LINE (the line after the `## Bundled` heading) and RV_CALLS.
_rv() {
  local head="$1"; shift
  : > "$RV/log"; RV_RC=0
  ( cd "$RVR" && env -u RELEASE_PR_REVIEW_VERIFIER -u RELEASE_PR_REVIEW_VERIFIER_TIMEOUT \
      PATH="$RVB:$RV_PATH" GITHUB_REPOSITORY=acme/widget RV_LOG="$RV/log" "$@" \
      "$BIN" --version 0.2.0 --base v0.1.0 --head "$head" ) >"$RV/out" 2>"$RV/err" || RV_RC=$?
  RV_OUT="$(cat "$RV/out")"; RV_ERR="$(cat "$RV/err")"; RV_CALLS="$(cat "$RV/log")"
  RV_LINE="$(printf '%s\n' "$RV_OUT" | awk 'p { print; exit } $0 == "## Bundled (generated — do not hand-edit)" { p = 1 }')"
}

_rv "$RV_MID"
eq "all records → rc 0"                                  "0" "$RV_RC"
eq "…the sentence is the first line under ## Bundled"   "Review: 3 of 3 bundled changes have an independent review record." "$RV_LINE"
eq "…the verifier was asked <owner>/<repo>#<pr>, once per PR" "$(printf 'acme/widget#%s\n' 11 12 13)" "$(printf '%s\n' "$RV_CALLS" | sort)"
eq "…and the bundled rows still follow it"              "true" "$(has_line '- **#12** fix: twelve' "$RV_OUT")"

_rv "$RV_MID" RV_MAP="11=0 12=1 13=2"
eq "mixed 0/1/2 → rc 0"                                  "0" "$RV_RC"
eq "…1 is not covered and 2 is not measured, each by name" "Review: 1 of 3 bundled changes have an independent review record; not covered: #12; not measured: #13." "$RV_LINE"
eq "…the exit-2 PR is named on stderr"                  "true" "$(has 'release-pr-body: review: #13 not measured' "$RV_ERR")"

_rv "$RV_MID" RV_MAP="12=7"
eq "unexpected exit code → rc 2, and no body"            "2|" "$RV_RC|$RV_OUT"
eq "…and stderr names the PR and the exit code"         "true" "$(has 'release-pr-body: the review verifier failed on #12 (exit 7)' "$RV_ERR")"

RV_T0="$(date +%s)"
_rv "$RV_MID" RV_SLOW=13 RV_SLEEP=20 RELEASE_PR_REVIEW_VERIFIER_TIMEOUT=1
RV_SECS=$(( $(date +%s) - RV_T0 ))
eq "a verifier that times out on one PR → rc 2, and no body with a partial count" "2|" "$RV_RC|$RV_OUT"
eq "…the generator did not wait it out (<10s of a 20s hang)" "true" "$([[ "$RV_SECS" -lt 10 ]] && echo true || echo false)"
eq "…and stderr names the PR, the bound and the way out" "true|true" "$(has 'release-pr-body: the review verifier did not finish on #13 within 1s' "$RV_ERR")|$(has 'RELEASE_PR_REVIEW_VERIFIER=off' "$RV_ERR")"

_rv "$RV_MID" PATH="$RV_PATH"
eq "no verifier on PATH → rc 0"                          "0" "$RV_RC"
eq "…the no-verifier sentence, with its denominator"    "Review: not measured for any of the 3 bundled changes (no review-record verifier on this machine)." "$RV_LINE"

_rv "$RV_MID" RELEASE_PR_REVIEW_VERIFIER=off
eq "RELEASE_PR_REVIEW_VERIFIER=off → rc 0"               "0" "$RV_RC"
eq "…the turned-off sentence, with its denominator"     "Review: not measured for any of the 3 bundled changes (the review-record verifier is turned off on this machine)." "$RV_LINE"
eq "…and the verifier on PATH was never called"        "" "$RV_CALLS"

_rv "$RV_MID" RV_SLOW=all RV_SLEEP=20 RELEASE_PR_REVIEW_VERIFIER_TIMEOUT=1
eq "a verifier that hangs on EVERY PR → rc 2, and no body" "2|" "$RV_RC|$RV_OUT"
eq "…the first timeout ends the asking: only the first PR was asked, so the wait is one bound, not M" "acme/widget#11" "$RV_CALLS"

for _bad in 0 abc; do
  _rv "$RV_MID" RELEASE_PR_REVIEW_VERIFIER_TIMEOUT="$_bad"
  eq "RELEASE_PR_REVIEW_VERIFIER_TIMEOUT=$_bad → rc 0"   "0" "$RV_RC"
  eq "…falls back to 30s, so the calls still answer"    "Review: 3 of 3 bundled changes have an independent review record." "$RV_LINE"
  eq "…and stderr names the bad value"                  "true" "$(has "release-pr-body: review: RELEASE_PR_REVIEW_VERIFIER_TIMEOUT='$_bad' is not a positive whole number of seconds; using 30" "$RV_ERR")"
done
_rv "$RV_MID" RELEASE_PR_REVIEW_VERIFIER_TIMEOUT=5
eq "control: a valid bound draws no note"               "false" "$(has 'RELEASE_PR_REVIEW_VERIFIER_TIMEOUT=' "$RV_ERR")"

_rv v0.1.0
eq "zero bundled changes, with a verifier"              "Review: no bundled changes." "$RV_LINE"
eq "…and nothing is asked"                              "" "$RV_CALLS"
_rv v0.1.0 RELEASE_PR_REVIEW_VERIFIER=off
eq "zero bundled changes, verifier turned off"          "Review: no bundled changes." "$RV_LINE"
_rv v0.1.0 PATH="$RV_PATH"
eq "zero bundled changes, no verifier"                  "Review: no bundled changes." "$RV_LINE"

# CTRL-C REACHES IT. A terminal's Ctrl-C is a SIGINT to the foreground process GROUP; `timeout`
# runs the verifier in a group of its own, so only an interrupt the generator itself acts on stops
# the wait. The generator runs as its own group leader (setsid) under a wrapper that records its
# rc; SIGINT goes to that group while the verifier hangs 20s on the first PR, under a 30s bound.
# The launch is an ASYNC list, and with job control off POSIX has an async list start with SIGINT
# and SIGQUIT IGNORED — an ignore every exec below would inherit, so the generator could not trap
# the very interrupt this case sends. bash 5.2 skipped that ignore for an and-list like `cd … &&
# …`; bash 5.3 applies it (Ubuntu 26.04 ships 5.3, card#12948), which is how this case went red
# there with the generator untouched. The `trap - INT QUIT` inside the async list resets them to
# default (POSIX interp 751, which 5.3 implements), so the generator starts the way a terminal
# starts it, on either bash.
_need -x "$(command -v setsid || echo setsid)" setsid
printf '%s\n' '#!/usr/bin/env bash' 'echo $$ > "$RV_PG"' "trap ':' INT" '"$@"' 'echo $? > "$RV_RCF"' > "$RV/int-run"
chmod +x "$RV/int-run"
rm -f "$RV/pg" "$RV/rcf"
RV_T0="$(date +%s)"
( { trap - INT QUIT; cd "$RVR" && RV_PG="$RV/pg" RV_RCF="$RV/rcf" setsid "$RV/int-run" env -u RELEASE_PR_REVIEW_VERIFIER -u RELEASE_PR_REVIEW_VERIFIER_TIMEOUT \
    PATH="$RVB:$RV_PATH" GITHUB_REPOSITORY=acme/widget RV_LOG="$RV/log" RV_SLOW=all RV_SLEEP=20 \
    "$BIN" --version 0.2.0 --base v0.1.0 --head "$RV_MID" >"$RV/out" 2>"$RV/err"; } & )
for _i in $(seq 1 50); do [[ -s "$RV/pg" ]] && break; sleep 0.1; done
sleep 1.5
kill -INT -- "-$(cat "$RV/pg")" 2>/dev/null || true
for _i in $(seq 1 300); do [[ -s "$RV/rcf" ]] && break; sleep 0.1; done
RV_SECS=$(( $(date +%s) - RV_T0 ))
eq "SIGINT while the verifier hangs: the generator stops promptly (<10s of a 20s hang)" "true" "$([[ -s "$RV/rcf" && "$RV_SECS" -lt 10 ]] && echo true || echo false)"
eq "…as an interrupted run (rc 130), not a finished one" "130" "$(cat "$RV/rcf" 2>/dev/null)"
eq "…and it prints no body"                              "" "$(cat "$RV/out")"

_rv HEAD
eq "a bundled line with no PR number → rc 0"             "0" "$RV_RC"
eq "…it is not reviewed, named by its short sha, and so is the commit whose subject borrows #11" "Review: 3 of 5 bundled changes have an independent review record; not reviewed (no pull request of its own): $RV_BORROW, $RV_NOPR." "$RV_LINE"
eq "…the borrowing commit's row carries no number"      "true" "$(has_line '- fix: eleven again (#11)' "$RV_OUT")"
eq "…and #11 is asked about once"           "$(printf 'acme/widget#%s\n' 11 12 13)" "$(printf '%s\n' "$RV_CALLS" | sort)"

cp "$RVB/coord-review-verify" "$RV/override"
_rv "$RV_MID" PATH="$RV_PATH" RELEASE_PR_REVIEW_VERIFIER="$RV/override" RV_MAP="11=1"
eq "RELEASE_PR_REVIEW_VERIFIER=<path> is the verifier"   "Review: 2 of 3 bundled changes have an independent review record; not covered: #11." "$RV_LINE"

_rv "$RV_MID" RELEASE_PR_REVIEW_VERIFIER="$RV/not-executable"
eq "an override that is not executable → rc 2, and no body" "2|" "$RV_RC|$RV_OUT"
eq "…naming it"                                          "true" "$(has "the review verifier cannot run: '$RV/not-executable' is not an executable file" "$RV_ERR")"
eq "…the stub on PATH was never called"                "" "$RV_CALLS"

_rv "$RV_MID" GITHUB_REPOSITORY=
eq "an empty GITHUB_REPOSITORY and no origin → rc 2, and no body" "2|" "$RV_RC|$RV_OUT"
eq "…there is no repo to ask GitHub about"               "true" "$(has 'no <owner>/<repo> to ask GitHub about' "$RV_ERR")"
eq "…and the verifier was never called"                "" "$RV_CALLS"

g -C "$RVR" remote add origin git@github.com:acme/gadget.git
_rv "$RV_MID" GITHUB_REPOSITORY=
eq "the repo falls back to the origin remote"           "$(printf 'acme/gadget#%s\n' 11 12 13)" "$(printf '%s\n' "$RV_CALLS" | sort)"
_rv "$RV_MID"
eq "…and GITHUB_REPOSITORY outranks it"                 "$(printf 'acme/widget#%s\n' 11 12 13)" "$(printf '%s\n' "$RV_CALLS" | sort)"

# THE ORIGIN FALLBACK names <owner>/<repo> and nothing else of the URL (card#12169). The repo it
# derives is the verifier's argv, so a credential left in it — a `?access_token=` query, a `#`
# fragment, or `user:token@` userinfo — is handed to another program and to whatever it logs.
# RED when: the answer is taken from anything but PATH bytes (a `scheme://` authority not
# discarded whole, or the path not cut at its first `?`/`#`), one trailing `/` is not dropped, an
# origin holding a newline is not refused, or an owner/repo outside GitHub's charset is returned.
RV_SECRET='URLSECRET-0rigin-T0K'
for _u in "https://github.com/acme/gizmo.git?access_token=$RV_SECRET" \
          "https://github.com/acme/gizmo#$RV_SECRET" \
          "https://u:$RV_SECRET@github.com/acme/gizmo/" 'https://github.com/acme/gizmo.git/' \
          "https://github.com/acme/gizmo#x@h/o/$RV_SECRET" "https://github.com/acme/gizmo?t=a@b/c/$RV_SECRET" \
          "https://github.com/acme/gizmo?redirect=git@github.com:acme/$RV_SECRET" "https://github.com/acme/gizmo#@/a/$RV_SECRET" \
          'git@github.com:acme/gizmo.git' 'https://github.com/acme/gizmo'; do
  g -C "$RVR" remote set-url origin "$_u"
  _rv "$RV_MID" GITHUB_REPOSITORY=
  eq "origin [$_u]: the verifier is asked acme/gizmo#<pr>" "$(printf 'acme/gizmo#%s\n' 11 12 13)" "$(printf '%s\n' "$RV_CALLS" | sort)"
  eq "…and the credential is in no output and no call"    "false" "$(has "$RV_SECRET" "$RV_OUT$RV_ERR$RV_CALLS")"
done
for _u in "https://u:$RV_SECRET@git.example.com/gizmo" "https://user:$RV_SECRET@github.com/acme" \
          "https://user:$RV_SECRET/@github.com" "https://$RV_SECRET/abc#@github.com" \
          "https://user:$RV_SECRET/abc#1@github.com/acme/gizmo" "https://user:$RV_SECRET/abc?1@github.com/acme/gizmo" \
          'https://host:8443/gizmo' "ssh://user:$RV_SECRET@host:22/gizmo" 'https://github.com/-rf/gizmo' \
          "https://github.com/acme/gizmo"$'\n'"/$RV_SECRET/x" "https://u:x/$RV_SECRET"$'\n''@github.com/acme/gizmo'; do
  g -C "$RVR" config remote.origin.url "$_u"
  _rv "$RV_MID" GITHUB_REPOSITORY=
  eq "origin [$_u] names no repo → rc 2" "2|true" "$RV_RC|$(has 'no <owner>/<repo> to ask GitHub about' "$RV_ERR")"
  eq "…the verifier was never called"                     "" "$RV_CALLS"
  eq "…and the credential is in no output"                "false" "$(has "$RV_SECRET" "$RV_OUT$RV_ERR$RV_CALLS")"
done
# An Enterprise Managed User owner holds `_` (`mona-cat_octo`). RED when: the owner charset drops `_`.
g -C "$RVR" config remote.origin.url 'https://github.com/mona-cat_octo/gizmo'
_rv "$RV_MID" GITHUB_REPOSITORY=
eq "origin [https://github.com/mona-cat_octo/gizmo]: the verifier is asked mona-cat_octo/gizmo#<pr>" \
   "$(printf 'mona-cat_octo/gizmo#%s\n' 11 12 13)" "$(printf '%s\n' "$RV_CALLS" | sort)"
g -C "$RVR" remote set-url origin git@github.com:acme/gadget.git
unset _u RV_SECRET

echo "== a merge-train range is bundled and reviewed per PR, not per commit (card#11580) =="
# THE DEFECT (measured on agent-board-framework v0.64.0): a range carrying a merge-train commit
# listed the train's PRs as raw branch-commit subjects with no PR number, and the Review: sentence's
# denominator counted commits. Rows and sentence are now both one unit per bundled PR.
#
# (a) A range with NO merge commit has one row per commit: the GOLDEN body below is the card#11149
# fixture's `v0.1.0..HEAD` (squash commits, a direct push with no PR number, a direct push whose
# subject borrows one), verifier turned off.
_rv HEAD RELEASE_PR_REVIEW_VERIFIER=off
RV_GOLDEN="$(cat <<EOF
**\`dev → main\` release PR — v0.2.0.** Bundles 5 commit(s) since v0.1.0.

## Highlights
<!-- AUTHOR: write the 1–3 human-readable highlights of this release here. This is
     the ONLY non-deterministic section — everything below is generated from git. -->

## Bundled (generated — do not hand-edit)
Review: not measured for any of the 5 bundled changes (the review-record verifier is turned off on this machine).

- fix: eleven again (#11)
- chore: a direct push with no pull request
- **#13** docs: thirteen
- **#12** fix: twelve
- **#11** feat: eleven
EOF
)"
eq "(a) squash-only range: the whole body" "$RV_GOLDEN" "$RV_OUT"

# (b)/(c) THE TRAIN FIXTURE, built on `main` from v0.1.0, first-parent oldest → newest:
#   #21 squash · #22 squash · `Merge pull request #30` (the train) · #23 squash ·
#   `Merge branch 'hotfix'` (no PR number; two raw commits) · `Merge branch 'catchup'` (no PR
#   number; its side is only the squash #40).
# The train's side, oldest → newest: `Merge pull request #31` and `#32` (each over two raw branch
# commits), a raw commit made on the train itself, `Merge pull request #33` (a NESTED train: a
# `Merge pull request #34` over raw commits, then a squash #35), and `Merge branch 'main' into
# train` (a back-merge bringing #22, which mainline already carries).
TR="$RV/train"
g init -q "$TR"
echo 0 > "$TR/f"; g -C "$TR" add f; g -C "$TR" commit -qm "chore: init"; g -C "$TR" tag v0.1.0
_trc() { echo "$RANDOM$2" >> "$TR/$1"; g -C "$TR" add "$1"; g -C "$TR" commit -qm "$2"; }
_trm() { g -C "$TR" merge -q --no-ff "$1" -m "$2" ${3:+-m "$3"}; }
_trc a "feat: twenty-one (#21)"
g -C "$TR" checkout -qb train
for _n in 31 32; do
  g -C "$TR" checkout -qb "f$_n" train
  _trc "b$_n" "wip: $_n part one"; _trc "b$_n" "wip: $_n part two"
  g -C "$TR" checkout -q train
  _trm "f$_n" "Merge pull request #$_n from acme/f$_n" "$([ "$_n" = 31 ] && echo "feat: thirty-one card#9031" || echo "feat: thirty-two")"
done
_trc c "chore: train bookkeeping"
g -C "$TR" checkout -qb t2 train
g -C "$TR" checkout -qb f34 t2
_trc d "wip: 34 part one"; _trc d "wip: 34 part two"
g -C "$TR" checkout -q t2
_trm f34 "Merge pull request #34 from acme/f34" "feat: thirty-four"
_trc e "fix: thirty-five (#35)"
g -C "$TR" checkout -q train
_trm t2 "Merge pull request #33 from acme/t2" "train: the nested one"
g -C "$TR" checkout -q main
_trc g "feat: twenty-two (#22)"
g -C "$TR" checkout -q train
_trm main "Merge branch 'main' into train"
g -C "$TR" checkout -q main
_trm train "Merge pull request #30 from acme/train" "release train"
_trc h "fix: twenty-three (#23)"
g -C "$TR" checkout -qb hotfix
_trc i "fix: hot one"; _trc i "fix: hot two"
g -C "$TR" checkout -q main
_trm hotfix "Merge branch 'hotfix'"
TR_HOT="$(g -C "$TR" log -1 --format=%h)"
g -C "$TR" checkout -qb catchup
_trc j "feat: forty (#40)"
g -C "$TR" checkout -q main
_trm catchup "Merge branch 'catchup'"
echo '{"tag_format": "v{{version}}","card_token_regex": "card#[0-9]+"}' > "$TR/.release-pr.json"
g -C "$TR" add .release-pr.json; g -C "$TR" commit -qm "chore: config (#41)"

# _tr [VAR=value ...] — _rv's run, over the train fixture's v0.1.0..HEAD. Sets the same RV_* names.
_tr() {
  : > "$RV/log"; RV_RC=0
  ( cd "$TR" && env -u RELEASE_PR_REVIEW_VERIFIER -u RELEASE_PR_REVIEW_VERIFIER_TIMEOUT \
      PATH="$RVB:$RV_PATH" GITHUB_REPOSITORY=acme/widget RV_LOG="$RV/log" "$@" \
      "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD ) >"$RV/out" 2>"$RV/err" || RV_RC=$?
  RV_OUT="$(cat "$RV/out")"; RV_ERR="$(cat "$RV/err")"; RV_CALLS="$(cat "$RV/log")"
  RV_LINE="$(printf '%s\n' "$RV_OUT" | awk 'p { print; exit } $0 == "## Bundled (generated — do not hand-edit)" { p = 1 }')"
}
_tr
TR_ROWS="$(printf '%s\n' "$RV_OUT" | awk '/^## Bundled/ { p = 1; next } /^## / { p = 0 } p && /^- /')"
eq "(b) a merge-train range → rc 0"                      "0" "$RV_RC"
eq "(b) one row per bundled PR, each with its number — the train's, the nested train's and every PR they carry, in first-parent order" \
"$(cat <<EOF
- **#41** chore: config
- **#40** feat: forty
- Merge branch 'hotfix'
- **#23** fix: twenty-three
- **#30** release train
- **#33** train: the nested one
- **#35** fix: thirty-five
- **#34** feat: thirty-four
- **#32** feat: thirty-two
- **#31** (\`card#9031\`) feat: thirty-one card#9031
- **#22** feat: twenty-two
- **#21** feat: twenty-one
EOF
)" "$TR_ROWS"
eq "(b) …no raw branch commit of a numbered PR is a row of its own" "false" "$(has 'wip:' "$TR_ROWS")"
eq "(b) …nor the train's own raw commit, which #30 stands for" "false" "$(has 'bookkeeping' "$TR_ROWS")"
eq "(b) …the back-merge into the train brings nothing new and is not a row; #22 is listed once" "1" "$(printf '%s\n' "$TR_ROWS" | grep -c '#22')"
eq "(b) the Review: denominator is the bundled PRs, plus the one unit with no PR number" \
   "Review: 11 of 12 bundled changes have an independent review record; not reviewed (no pull request of its own): $TR_HOT." "$RV_LINE"
eq "(b) …and the verifier is asked once per bundled PR" \
   "$(printf 'acme/widget#%s\n' 21 22 23 30 31 32 33 34 35 40 41)" "$(printf '%s\n' "$RV_CALLS" | sort)"
eq "(c) a merge with no PR number that carries unnumbered commits is a row, not dropped" "true" "$(has_line "- Merge branch 'hotfix'" "$TR_ROWS")"
eq "(c) …and stderr names it as not reviewed, by short sha" "true" "$(has "release-pr-body: review: $TR_HOT not reviewed" "$RV_ERR")"
eq "(c) a merge with no PR number whose side is only PRs is not a row: its PR is" "false" "$(has "catchup" "$TR_ROWS")"

echo "== a direct-push revert is not credited to the PR it reverts (card#11587) =="
# THE DEFECT: `git revert` of squash-merged #21, pushed straight to the integration branch, has the
# subject `Revert "feat: x (#21)"`. Its LAST `(#N)` is #21's, inside the quoted original, so it was
# bundled as `**#21**` and, #21 having a review record, counted as reviewed. A revert never takes
# the PR number of the commit it reverts: where its message carries git's `This reverts commit
# <sha>` line, a trailing `(#N)` equal to the reverted subject's is inherited, not its own.
# EVERY REVERT HERE IS WRITTEN BY `git revert`, so the fixture follows the installed git's spelling:
# git 2.43 and later writes a revert of a revert as `Reapply "…"`, older git as `Revert "Revert "…""`.
# A "through a PR" revert is a squash: git's subject with ` (#N)` appended, body kept, as GitHub's
# default squash message keeps it. On separate files, first-parent oldest → newest:
#   #21 · #22 · #23 · #24 · #28 (squash PRs)
#   A1 A2 A3 — direct pushes, each reverting the one before it, starting from #21
#   B1 = #22 reverted through PR #25 · B2 = B1 reverted through PR #26
#   C1 = #23 reverted by a direct push · C2 = C1 reverted through PR #27
#   E1 = #28 reverted through PR #29 · E2 = E1 reverted by a direct push: on git 2.43 and later
#        `Reapply "feat: v (#28)" (#29)`, whose subject alone reads #29
#   #30 — squashed from a branch commit, which is then pruned; F = that pruned branch commit
#        reverted through PR #31: the commit its revert line names is not an ancestor of F and is
#        unreadable in this full clone. Until card#11662 the line was ignored; now #30, which has
#        the subject F quotes, is a possible copy of that commit, so F is a revert of #30 that
#        still ships its own #31, and #30 is not measured
#   #50 · #51 — multi-commit PRs whose branch holds a `git revert`, squashed with GitHub's default
#        body, which keeps the branch revert's `This reverts commit <branch-sha>.` line; the branch
#        is kept for #50 (readable, not an ancestor) and deleted for #51 (unreadable): both are
#        credited
#   #40 — the same, where the branch's own commit is titled `(#40)` as well: the squash shares the
#        reverted commit's number and is still #40
#   U  — a hand-written `Revert "feat: x (#21)` with no body line and a quote never closed: the
#        subject rule reads all of it as the original
#   M  — `Merge branch 'r'` (no PR number) whose side is one direct-push revert of #24: the merge-side
#        walk reads the same primitive, so M is a row of its own.
RVT="$RV/revert"
g init -q "$RVT"
echo 0 > "$RVT/f"; g -C "$RVT" add f; g -C "$RVT" commit -qm "chore: init"; g -C "$RVT" tag v0.1.0
_rvtc() { echo "$RANDOM" >> "$RVT/$1"; g -C "$RVT" add "$1"; g -C "$RVT" commit -qm "$2"; g -C "$RVT" rev-parse HEAD; }
_rvtr() { # <sha> [<pr>] — `git revert` <sha>; with <pr>, append the squash ` (#<pr>)`. Prints the new sha.
  g -C "$RVT" revert --no-edit "$1" >/dev/null
  if [ -n "${2:-}" ]; then
    g -C "$RVT" commit -q --amend -m "$(g -C "$RVT" log -1 --format=%s) (#$2)" -m "$(g -C "$RVT" log -1 --format=%b)"
  fi
  g -C "$RVT" rev-parse HEAD
}
RVT_21="$(_rvtc a "feat: x (#21)")"; RVT_22="$(_rvtc b "fix: y (#22)")"
RVT_23="$(_rvtc c "docs: z (#23)")"; RVT_24="$(_rvtc e "chore: w (#24)")"
RVT_A1="$(_rvtr "$RVT_21")"; RVT_A2="$(_rvtr "$RVT_A1")"; RVT_A3="$(_rvtr "$RVT_A2")"
RVT_B1="$(_rvtr "$RVT_22" 25)"; RVT_B2="$(_rvtr "$RVT_B1" 26)"
RVT_C1="$(_rvtr "$RVT_23")"; RVT_C2="$(_rvtr "$RVT_C1" 27)"
RVT_28="$(_rvtc v "feat: v (#28)")"; RVT_E1="$(_rvtr "$RVT_28" 29)"; RVT_E2="$(_rvtr "$RVT_E1")"
g -C "$RVT" checkout -qb gone; RVT_GONE="$(_rvtc q "chore: q")"; g -C "$RVT" checkout -q main
g -C "$RVT" cherry-pick -n "$RVT_GONE"; g -C "$RVT" commit -qm "chore: q (#30)"; RVT_30="$(g -C "$RVT" rev-parse HEAD)"; RVT_F="$(_rvtr "$RVT_GONE" 31)"
# A multi-commit PR whose branch holds a `git revert`, squashed with GitHub's default body, which
# lists the branch revert's `This reverts commit <branch-sha>.` line. _rvtq <pr> <file> <keep|prune>.
_rvtq() {
  local br="q$1" w r
  g -C "$RVT" checkout -qb "$br"; w="$(_rvtc "$2" "wip $1")"; r="$(_rvtr "$w")"
  g -C "$RVT" checkout -q main
  g -C "$RVT" commit -q --allow-empty -m "feat: g$1 (#$1)" -m "* wip $1

* $(g -C "$RVT" log -1 --format=%s "$r")

$(g -C "$RVT" log -1 --format=%b "$r")"
  RVT_Q="$(g -C "$RVT" rev-parse HEAD)"; RVT_QW="$w"
  if [ "$3" = prune ]; then g -C "$RVT" branch -qD "$br"; fi
}
_rvtq 50 g50 keep;  RVT_Q50="$RVT_Q"; RVT_Q50W="$RVT_QW"
_rvtq 51 g51 prune; RVT_Q51="$RVT_Q"; RVT_Q51W="$RVT_QW"
# The coincidence: the branch's own commit carries `(#40)`, is reverted on the branch, and the
# squash is titled `(#40)` too, so its body line names a reverted commit with the squash's number.
g -C "$RVT" checkout -qb q40; RVT_H="$(_rvtc h40 "feat: h (#40)")"; RVT_HR="$(_rvtr "$RVT_H")"
g -C "$RVT" checkout -q main
g -C "$RVT" commit -q --allow-empty -m "feat: h (#40)" -m "$(g -C "$RVT" log -1 --format=%b "$RVT_HR")"; RVT_Q40="$(g -C "$RVT" rev-parse HEAD)"
g -C "$RVT" branch -qD gone; g -C "$RVT" reflog expire --expire=now --all; g -C "$RVT" gc -q --prune=now
RVT_U="$(_rvtc d 'Revert "feat: x (#21)')"
g -C "$RVT" checkout -qb r "$RVT_U"; _rvtr "$RVT_24" >/dev/null
g -C "$RVT" checkout -q main
g -C "$RVT" merge -q --no-ff r -m "Merge branch 'r'"; RVT_M="$(g -C "$RVT" rev-parse HEAD)"
echo '{"tag_format": "v{{version}}"}' > "$RVT/.release-pr.json"
# _rvt_row <sha> [<pr>] — the row a unit renders: its own ` (#<pr>)` dropped, nothing else.
_rvt_row() { local s; s="$(g -C "$RVT" log -1 --format=%s "$1")"; if [ -n "${2:-}" ]; then printf -- '- **#%s** %s\n' "$2" "${s% (#$2)}"; else printf -- '- %s\n' "$s"; fi; }
_rvt_h() { g -C "$RVT" rev-parse --short "$1"; }
: > "$RV/log"; RV_RC=0
( cd "$RVT" && env -u RELEASE_PR_REVIEW_VERIFIER -u RELEASE_PR_REVIEW_VERIFIER_TIMEOUT \
    PATH="$RVB:$RV_PATH" GITHUB_REPOSITORY=acme/widget RV_LOG="$RV/log" \
    "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD ) >"$RV/out" 2>"$RV/err" || RV_RC=$?
RV_OUT="$(cat "$RV/out")"; RV_ERR="$(cat "$RV/err")"; RV_CALLS="$(cat "$RV/log")"
RV_LINE="$(printf '%s\n' "$RV_OUT" | awk 'p { print; exit } $0 == "## Bundled (generated — do not hand-edit)" { p = 1 }')"
RVT_ROWS="$(printf '%s\n' "$RV_OUT" | awk '/^## Bundled/ { p = 1; next } /^## / { p = 0 } p && /^- /')"
eq "fixture: the reverted #30 commit is gone, so F's revert line names nothing readable" \
   "false" "$(g -C "$RVT" cat-file -e "$RVT_GONE^{commit}" 2>/dev/null && echo true || echo false)"
eq "fixture: the pruned branch revert of #51 is gone; the kept one of #50 and #40 are not" \
   "false|true|true" "$(for c in "$RVT_Q51W" "$RVT_Q50W" "$RVT_H"; do g -C "$RVT" cat-file -e "$c^{commit}" 2>/dev/null && printf true || printf false; printf '|'; done | sed 's/|$//')"
eq "fixture: a through-a-PR revert keeps git's \`This reverts commit\` line, as a squash does" \
   "true" "$(has "This reverts commit $RVT_22" "$(g -C "$RVT" log -1 --format=%b "$RVT_B1")")"
eq "a range with direct-push reverts → rc 0"              "0" "$RV_RC"
eq "a direct-push revert, of any depth, carries no PR number; a revert made through a PR carries its own" \
"$(_rvt_row "$RVT_M"; _rvt_row "$RVT_U"; _rvt_row "$RVT_Q40" 40; _rvt_row "$RVT_Q51" 51; _rvt_row "$RVT_Q50" 50
   _rvt_row "$RVT_F" 31; _rvt_row "$RVT_30" 30
   _rvt_row "$RVT_E2"; _rvt_row "$RVT_E1" 29; _rvt_row "$RVT_28" 28; _rvt_row "$RVT_C2" 27; _rvt_row "$RVT_C1"
   _rvt_row "$RVT_B2" 26; _rvt_row "$RVT_B1" 25; _rvt_row "$RVT_A3"; _rvt_row "$RVT_A2"; _rvt_row "$RVT_A1"
   _rvt_row "$RVT_24" 24; _rvt_row "$RVT_23" 23; _rvt_row "$RVT_22" 22; _rvt_row "$RVT_21" 21)" "$RVT_ROWS"
eq "…a direct-push reapply of revert-PR #29 is not credited to #29" "false" "$(has "**#29** $(g -C "$RVT" log -1 --format=%s "$RVT_E2" | sed 's/ (#29)$//')" "$RVT_ROWS")"
eq "…the direct-push reverts and reapplies, and only those, are not reviewed" \
   "Review: 14 of 21 bundled changes have an independent review record; not reviewed (no pull request of its own): $(_rvt_h "$RVT_M"), $(_rvt_h "$RVT_U"), $(_rvt_h "$RVT_E2"), $(_rvt_h "$RVT_C1"), $(_rvt_h "$RVT_A3"), $(_rvt_h "$RVT_A2"), $(_rvt_h "$RVT_A1")." "$RV_LINE"
eq "…and the verifier is asked about each bundled PR once" \
   "$(printf 'acme/widget#%s\n' 21 22 23 24 25 26 27 28 29 30 31 40 50 51)" "$(printf '%s\n' "$RV_CALLS" | sort)"
RVT_CC="$(cd "$RVT" && "$BIN" --classify-commits --base v0.1.0 --head HEAD | awk 'BEGIN { FS = "\037" } { print $1 "|" $2 "|" $3 "|" $4 }')"
eq "…F, whose line names the pruned commit, reverts #30 — the commit carrying the subject it quotes — and ships #31; #30 is not measured (card#11662)" \
   "revert|$RVT_F|31|$RVT_30+unmeasured|$RVT_30||$RVT_F" "$(printf '%s\n' "$RVT_CC" | grep -F "|$RVT_F|")+$(printf '%s\n' "$RVT_CC" | grep -F "|$RVT_30|" | grep -v '^revert')"
eq "…while the squashes whose branch reverted a commit of its own (#50, #51, #40) are still shipped" \
   "shipped|50+shipped|51+shipped|40" "$(for c in "$RVT_Q50" "$RVT_Q51" "$RVT_Q40"; do printf '%s\n' "$RVT_CC" | awk -F'|' -v s="$c" '$2 == s { print $1 "|" $3 }'; done | paste -sd+ -)"

# THE ONE PATH THAT STAYS NOT MEASURED: a revert whose reverted commit is unreadable in a SHALLOW
# clone, where it may be an ancestor the clone cut off. History: x (#60) · base · a squash revert of
# x through PR #61; a depth-2 clone holds the last two commits only.
SH="$RV/shal-src"; g init -q "$SH"
echo 0 > "$SH/f"; g -C "$SH" add f; g -C "$SH" commit -qm "chore: init"
echo 1 > "$SH/f"; g -C "$SH" commit -qam "feat: s (#60)"; SH_S="$(g -C "$SH" rev-parse HEAD)"
echo 2 > "$SH/o"; g -C "$SH" add o; g -C "$SH" commit -qm "chore: base"; g -C "$SH" tag v0.1.0
g -C "$SH" revert --no-edit "$SH_S" >/dev/null
g -C "$SH" commit -q --amend -m "Revert \"feat: s (#60)\" (#61)" -m "This reverts commit $SH_S."
rm -rf "$RV/shal"; g clone -q --depth 2 "file://$SH" "$RV/shal" 2>/dev/null
echo '{"tag_format": "v{{version}}"}' > "$RV/shal/.release-pr.json"
: > "$RV/log"; SH_RC=0
( cd "$RV/shal" && env -u RELEASE_PR_REVIEW_VERIFIER -u RELEASE_PR_REVIEW_VERIFIER_TIMEOUT \
    PATH="$RVB:$RV_PATH" GITHUB_REPOSITORY=acme/widget RV_LOG="$RV/log" \
    "$BIN" --version 0.2.0 --base v0.1.0 --head HEAD ) >"$RV/sh-out" 2>/dev/null || SH_RC=$?
SH_LINE="$(awk 'p { print; exit } $0 == "## Bundled (generated — do not hand-edit)" { p = 1 }' "$RV/sh-out")"
eq "fixture: the clone is shallow and cannot read the reverted commit" \
   "true|false" "$(g -C "$RV/shal" rev-parse --is-shallow-repository)|$(g -C "$RV/shal" cat-file -e "$SH_S^{commit}" 2>/dev/null && echo true || echo false)"
eq "a revert whose reverted commit is unreadable in a shallow clone is not measured, not credited" \
   "0|Review: 0 of 1 bundled changes have an independent review record; not measured: $(g -C "$RV/shal" rev-parse --short HEAD)." "$SH_RC|$SH_LINE"
eq "…and the verifier is not asked about it" "" "$(cat "$RV/log")"

echo "== tag_format is REQUIRED: no default, refused by name where a tag or baseline is needed (card#12945) =="
# WHAT WAS SILENT. A config with no `tag_format` read as `v{{version}}`, so a repo tagging under any
# other scheme that forgot the key got the wrong tag name and baseline at rc 0. The framework treats
# a missing key as NOT DECLARED and stops; this tool now does too, in every mode that needs a tag
# name or a release baseline, and in no other. The header block `tag_format` HAS NO DEFAULT owns the
# mode list; each mode is driven here, both ways.
#
# THE FIXTURE CARRIES THE kanban-board SHAPE: lightweight `deploy/*` tags beside the `v*` ones — one
# on a release commit (double-tagged) and one on a later non-release commit. Unfiltered, `git
# describe --tags` names a `deploy/` tag in both places (the preconditions below measure it), so a
# baseline that is not matched against tag_format takes a non-release tag as the base.
TF="$T/tagfmt"; TFO="$T/tagfmt-origin.git"
g init --bare -q "$TFO"; g -C "$TFO" symbolic-ref HEAD refs/heads/main
g init -q "$TF"; g -C "$TF" symbolic-ref HEAD refs/heads/main
echo 1 > "$TF/f"; g -C "$TF" add f; g -C "$TF" commit -qm "chore: init"
g -C "$TF" tag v0.1.0
echo 2 > "$TF/f"; g -C "$TF" commit -qam "feat: a (#1) DL-1"
g -C "$TF" tag v0.2.0
g -C "$TF" tag deploy/20261001T000000Z
echo 3 > "$TF/f"; g -C "$TF" commit -qam "feat: b (#2) DL-2"
g -C "$TF" tag deploy/20261103T000000Z
echo 4 > "$TF/f"; g -C "$TF" commit -qam "feat: c (#3) DL-3"
g -C "$TF" remote add origin "$TFO"
g -C "$TF" push -q origin main --tags
g -C "$TF" branch -q dev
g -C "$TF" push -q origin dev
tfcfg() { printf '%s\n' "$1" > "$TF/.release-pr.json"; }
tfrun() { rc=0; TFOUT="$( (cd "$TF" && "$BIN" "$@") 2>"$T/tf.err" )" || rc=$?; TFERR="$(cat "$T/tf.err")"; }

echo "-- precondition: unfiltered describe names the deploy/ tags"
eq "precondition: describe of the tip names the non-release tag" "deploy/20261103T000000Z" "$(g -C "$TF" describe --tags --abbrev=0 main)"
eq "precondition: describe of the double-tagged release commit names deploy/" \
   "deploy/20261001T000000Z" "$(g -C "$TF" describe --tags --abbrev=0 v0.2.0)"

echo "-- tag_format ABSENT: every tag-needing mode refuses at rc 2, naming the key, the file and the fix"
tfcfg '{ "ref_token_regex": "DL-[0-9]+" }'
_tf_refused() { # <label> — the last tfrun was refused for the missing key
  eq "$1 → rc 2"                                   "2"     "$rc"
  eq "…names the key and the file"                 "true"  "$(has '.release-pr.json does not declare `tag_format`' "$TFERR")"
  eq "…names the fix for a v-prefixed line"        "true"  "$(has '"tag_format": "v{{version}}"' "$TFERR")"
  eq "…and prints nothing on stdout"               ""      "$TFOUT"
}
tfrun --tag --version 0.3.0;                                   _tf_refused "--tag"
tfrun --last-release-tag --head main;                          _tf_refused "--last-release-tag"
tfrun --version 0.3.0 --base v0.2.0 --head main;               _tf_refused "a body with both legs explicit"
# With origin unreachable, so the refusal is shown to come BEFORE the baseline fetch: a tool that
# fetched first would fail there, naming the fetch instead.
g -C "$TF" remote set-url origin "$T/no-such-origin.git"
tfrun --version 0.3.0 --head main;                             _tf_refused "a body with the base defaulted"
eq "…refused BEFORE the baseline fetch"                        "false" "$(has 'cannot fetch' "$TFERR")"
g -C "$TF" remote set-url origin "$TFO"
tfrun --version 0.3.0 --manifest --head main;                  _tf_refused "--manifest with the base defaulted"
tfrun --version 0.3.0 --card-manifest --head main;             _tf_refused "--card-manifest with the base defaulted"
# Declared EMPTY is not declared.
tfcfg '{ "ref_token_regex": "DL-[0-9]+", "tag_format": "" }'
tfrun --tag --version 0.3.0;                                   _tf_refused "--tag under an EMPTY tag_format"

echo "-- tag_format ABSENT: the modes that need no tag name still answer"
tfcfg '{ "ref_token_regex": "DL-[0-9]+", "card_token_regex": "card#[0-9]+" }'
tfrun --tool-version
eq "--tool-version → rc 0"                                     "0"     "$rc"
eq "…prints the stamp"                                         "$(sed -n "s/^ABTK_TOOL_VERSION='\(.*\)'$/\1/p" "$BIN")" "$TFOUT"
tfrun --classify-commits --base v0.2.0 --head main
eq "--classify-commits → rc 0"                                 "0"     "$rc"
eq "…classifies the range's commits"                           "2"     "$(_n_lines "$TFOUT")"
tfrun --version 0.3.0 --manifest --base v0.2.0 --head main
eq "--manifest with --base/--head explicit → rc 0"             "0"     "$rc"
eq "…lists the range's DL tokens"                              "DL-3
DL-2" "$TFOUT"
tfrun --version 0.3.0 --card-manifest --base v0.2.0 --head main
eq "--card-manifest with --base/--head explicit → rc 0"        "0"     "$rc"

echo "-- tag_format DECLARED: the tag resolves, and the baseline is a RELEASE tag"
tfcfg '{ "ref_token_regex": "DL-[0-9]+", "tag_format": "v{{version}}" }'
tfrun --tag --version 0.3.0
eq "--tag under v{{version}} → v0.3.0"                         "0|v0.3.0" "$rc|$TFOUT"
tfrun --last-release-tag --head main
eq "--last-release-tag skips a deploy/ tag on a later non-release commit" "0|v0.2.0" "$rc|$TFOUT"
tfrun --last-release-tag --head v0.2.0
eq "--last-release-tag on a double-tagged commit names the v tag"         "0|v0.2.0" "$rc|$TFOUT"
tfrun --last-release-tag --head v0.1.0
eq "--last-release-tag at the first release names it"                     "0|v0.1.0" "$rc|$TFOUT"
tfrun --last-release-tag --head "v0.1.0~0"
eq "…the same through any spelling of the ref"                            "0|v0.1.0" "$rc|$TFOUT"
tfrun --last-release-tag
eq "--last-release-tag with no --head → rc 2"                  "2"     "$rc"
eq "…naming the missing flag"                                  "true"  "$(has '--last-release-tag needs --head' "$TFERR")"
tfrun --last-release-tag --head no-such-ref
eq "--last-release-tag on an unresolvable --head → rc 2"       "2"     "$rc"
eq "…naming the ref"                                           "true"  "$(has "--head 'no-such-ref' does not resolve" "$TFERR")"
# No tag the format can produce is reachable: an empty answer at rc 0, the first-release case.
tfcfg '{ "ref_token_regex": "DL-[0-9]+", "tag_format": "release-{{version}}" }'
tfrun --last-release-tag --head main
eq "--last-release-tag with no matching tag → rc 0, empty"     "0|"    "$rc|$TFOUT"
# The BODY's defaulted baseline reads the same derivation: fetched from origin's main, whose tip
# carries the deploy/ tag. Unfiltered, the body said "since deploy/20261103T000000Z" and bundled
# one commit.
tfcfg '{ "ref_token_regex": "DL-[0-9]+", "tag_format": "v{{version}}" }'
tfrun --version 0.3.0 --head main
eq "a body with the base defaulted → rc 0"                     "0"     "$rc"
eq "…its baseline is the release tag, not the deploy/ tag"     "true"  "$(has 'Bundles 2 commit(s) since v0.2.0' "$TFOUT")"
eq "…and its header names the declared tag"                    "true"  "$(has 'release PR — v0.3.0.' "$TFOUT")"
tfrun --version 0.3.0 --manifest --head main
eq "--manifest with the base defaulted reads the same range"   "0|DL-3
DL-2" "$rc|$TFOUT"

echo "== a commit is a pull request only when GitHub records it as the merge commit (card#15178) =="
# THE DEFECT: a release-only commit whose subject ended `(#N)` was credited to #N, so the body
# counted it as reviewed. THE FIXTURE, oldest → newest: #11 (squash) · #12 (a merge commit whose
# side commits carry no number) · `release: cut (#12)`, a direct push · `fix: copied (#13)`, whose
# number no commit GitHub knows as #13's merge commit holds; #13 was never merged here.
OP="$T/own-pr"; g init -q "$OP"
_opc() { echo "$RANDOM" >> "$OP/$1"; g -C "$OP" add "$1"; g -C "$OP" commit -qm "$2"; }
_opc f "chore: init"; g -C "$OP" tag v0.1.0
_opc a "feat: eleven card#1 (#11)"; OP_11="$(g -C "$OP" rev-parse HEAD)"
g -C "$OP" checkout -qb side; _opc b "wip: one"; _opc b "wip: two"; g -C "$OP" checkout -q main
g -C "$OP" merge -q --no-ff side -m "Merge pull request #12 from acme/side" -m "feat: twelve"
OP_GOOD="$(g -C "$OP" rev-parse HEAD)"
_opc c "release: cut (#12)"; OP_REL="$(g -C "$OP" rev-parse HEAD)"
echo '{"tag_format": "v{{version}}","card_token_regex":"card#[0-9]+","artifacts":["CHANGELOG.md → {{version}}"]}' > "$OP/.release-pr.json"
# _op <head> [VAR=value ...] — a body run over v0.1.0..<head>. Sets OP_RC, OP_OUT, OP_ERR.
_op() {
  local head="$1"; shift; OP_RC=0
  ( cd "$OP" && env -u RELEASE_PR_REVIEW_VERIFIER PATH="$RVB:$RV_PATH" RV_LOG="$T/op.log" "$@" \
      "$BIN" --version 0.2.0 --base v0.1.0 --head "$head" ) >"$T/op.out" 2>"$T/op.err" || OP_RC=$?
  OP_OUT="$(cat "$T/op.out")"; OP_ERR="$(cat "$T/op.err")"
}
_op "$OP_GOOD"
eq "a correct release, a squash merge and a merge-commit PR: the whole body, rc 0" "0|$(cat <<'EOF'
**`dev → main` release PR — v0.2.0.** Bundles 3 commit(s) since v0.1.0.

## Highlights
<!-- AUTHOR: write the 1–3 human-readable highlights of this release here. This is
     the ONLY non-deterministic section — everything below is generated from git. -->

## Bundled (generated — do not hand-edit)
Review: 2 of 2 bundled changes have an independent review record.

- **#12** feat: twelve
- **#11** (`card#1`) feat: eleven card#1

## Release artifacts
- [ ] CHANGELOG.md → 0.2.0

<!-- release-manifest:shipped-cards=1 -->
EOF
)" "$OP_RC|$OP_OUT"
_op "$OP_REL"
eq "a release-only commit whose subject ends in a merged PR's number is not credited to it" \
   "Review: 2 of 3 bundled changes have an independent review record; not reviewed (no pull request of its own): $(g -C "$OP" rev-parse --short "$OP_REL")." \
   "$(printf '%s\n' "$OP_OUT" | grep '^Review:')"
eq "…and its row carries no number" "true" "$(has_line '- release: cut (#12)' "$OP_OUT")"
_opcc() { (cd "$OP" && env "$@" "$BIN" --classify-commits --base v0.1.0 --head "$OP_REL" 2>"$T/op.err"); }
eq "--classify-commits gives it no pull request either, and still credits the squash" "shipped|+shipped|11" \
   "$(_opcc A=b | awk -v r="$OP_REL" -v s="$OP_11" 'BEGIN { FS = "\037" } $2 == r { a = $1 "|" $3 } $2 == s { b = $1 "|" $3 } END { print a "+" b }')"

echo "== GitHub not answering is a refusal, never \"no pull request\" (card#15178) =="
# _opref <label> <needle> [VAR=value ...] — both modes refuse at rc 2 with nothing on stdout, in one line.
_opref() {
  local lab="$1" needle="$2" o rc=0; shift 2
  _op "$OP_GOOD" "$@"
  eq "$lab: no body, rc 2, one line that says why" "2||1|true" "$OP_RC|$OP_OUT|$(grep -c . <<<"$OP_ERR")|$(has "$needle" "$OP_ERR")"
  o="$(_opcc "$@")" || rc=$?
  eq "…and --classify-commits the same" "2||true" "$rc|$o|$(has "$needle" "$(cat "$T/op.err")")"
}
_opref "no network"            "the request did not complete (curl exit 6)" GH_STUB_TRANSPORT=6
_opref "HTTP 401"              "(HTTP 401)" GH_STUB_STATUS=401
_opref "HTTP 404"              "(HTTP 404)" GH_STUB_STATUS=404
_opref "a rate limit"          "(RATE_LIMITED)" 'GH_STUB_BODY={"errors":[{"type":"RATE_LIMITED","message":"x"}]}'
_opref "a token that may not read pull requests" "(FORBIDDEN)" \
       'GH_STUB_BODY={"data":{"repository":{"c0":null}},"errors":[{"type":"FORBIDDEN"}]}'
_opref "a repository it cannot see" "the repository was not found" 'GH_STUB_BODY={"data":{"repository":null}}'
_opref "an unreadable answer"  "the answer could not be parsed" 'GH_STUB_BODY=<html>'
_opref "an empty answer"       "commit" 'GH_STUB_BODY={"data":{"repository":{}}}'
_opref "a commit not pushed"   "commit $OP_11 is not on GitHub; push the branch that holds it" "GH_STUB_UNKNOWN=$OP_11"
_opref "an incomplete list"    "came back incomplete" \
       "GH_STUB_BODY=$(jq -nc '{data:{repository:([range(0;9)|{("c\(.)"):{associatedPullRequests:{totalCount:101,nodes:[]}}}]|add)}}')"
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/gh/gh"; chmod +x "$T/gh/gh"
_opref "no token anywhere"     "no GitHub token" GITHUB_TOKEN= GH_TOKEN=
printf '#!/usr/bin/env bash\n[ "$*" = "auth token" ] && echo from-gh-login\n' > "$T/gh/gh"
_op "$OP_GOOD" GITHUB_TOKEN= GH_TOKEN= GH_STUB_AUTH="$T/op.auth"
eq "with neither variable set, the token is the one \`gh\` is signed in with" "0|Authorization: Bearer from-gh-login" "$OP_RC|$(cat "$T/op.auth")"
rm -f "$T/gh/gh"
OP_TOK='gh_SENTINEL-T0KEN-do-not-leak'
( cd "$OP" && GITHUB_TOKEN="$OP_TOK" GH_STUB_AUTH="$T/op.auth" GH_STUB_ARGV="$T/op.argv" \
    bash -x "$BIN" --classify-commits --base v0.1.0 --head "$OP_GOOD" ) >"$T/op.out" 2>"$T/op.err" || true
eq "the token reaches curl on stdin, and is in no argument and no \`bash -x\` trace" "true|false|false" \
   "$(has "$OP_TOK" "$(cat "$T/op.auth")")|$(has "$OP_TOK" "$(cat "$T/op.argv")")|$(has "$OP_TOK" "$(cat "$T/op.out" "$T/op.err")")"
eq "--manifest and --card-manifest print no pull request, so they run with no network and no token" "0|1" \
   "$( (cd "$OP" && GITHUB_TOKEN= GH_STUB_TRANSPORT=6 "$BIN" --version 0.2.0 --card-manifest --base v0.1.0 --head "$OP_GOOD" >"$T/op.out" 2>/dev/null; echo "$?|$(cat "$T/op.out")") )"

# The cost of a long range: one request per 100 commits.
LR="$T/long"; g init -q "$LR"
{ printf 'commit refs/heads/main\nmark :1\ncommitter t <t@example.invalid> 1 +0000\ndata 4\ninit\n'
  for _i in $(seq 1 201); do printf 'commit refs/heads/main\ncommitter t <t@example.invalid> %s +0000\ndata <<M\nfeat: n (#%s)\nM\n' "$((_i + 1))" "$_i"; done
} | g -C "$LR" fast-import --quiet
g -C "$LR" tag v0.1.0 main~201
LR_N="$(cd "$LR" && GH_STUB_LOG="$T/long.log" "$BIN" --classify-commits --base v0.1.0 --head main | awk 'BEGIN { FS = "\037" } $3 != "" { n++ } END { print n }')"
eq "201 commits: three requests, and every commit answered" "100 100 1|201" "$(awk '{ print $1 }' "$T/long.log" | paste -sd' ' -)|$LR_N"

echo "== no code span is left open before a heading (card#15178) =="
# WHAT THIS SHOWS AND DOES NOT. A CommonMark renderer ends a paragraph at a heading line, so the
# swallow reported on card#14363 was not reproduced; these cells hold the shape out of the body.
g -C "$OP" tag 'v0`1' v0.1.0
SPAN_RC=0; SPAN_ERR="$( (cd "$OP" && "$BIN" --version 0.2.0 --base 'v0`1' --head "$OP_GOOD") 2>&1 >"$T/op.out")" || SPAN_RC=$?
eq "a ref name with a backtick leaves a span open in the scope line: rc 2, no body" "2|" "$SPAN_RC|$(cat "$T/op.out")"
eq "…naming the line and what to pass" "true|true" "$(has 'Bundles 3 commit(s) since v0`1.' "$SPAN_ERR")|$(has 'pass --base/--head as a name or sha without one' "$SPAN_ERR")"
_opc d 'fix: the `half-open title (#14)'; _opc d 'fix: a `closed` one (#15)'
_op HEAD
eq "a merged subject with an odd backtick does not block the release: it is written escaped" \
   "0|true|true" "$OP_RC|$(has_line '- **#14** fix: the \`half-open title' "$OP_OUT")|$(has_line '- **#15** fix: a `closed` one' "$OP_OUT")"

_summary "release-pr-body-review-selftest"
