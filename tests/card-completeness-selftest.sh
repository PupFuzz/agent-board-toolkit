#!/usr/bin/env bash
# card-completeness-selftest.sh — hermetic, network-free acceptance for `bin/card-completeness`,
# the COMPLETENESS ORACLE `promote-released-cards --require-complete` consults (toolkit
# card#10176). Adopted with the oracle from the framework repo's
# `templates/release/card-completeness.selftest.sh` (framework card#9869), where every case below
# was first written; card numbers in the case comments are the framework board's.
#
# WHY THIS FILE EXISTS. The oracle is the single place that decides whether a card's work is
# finished, and the release mover refuses a TERMINAL board write on its answer. Both failure
# directions are silent and both are expensive:
#   - a false COMPLETE promotes a partially-implemented card into a stage nobody re-reads;
#   - a false INCOMPLETE stalls a finished card forever.
# So every case runs THE REAL SCRIPT end-to-end with `curl` stubbed on PATH — no network, no
# assertion on an exit code alone, and a control wherever a pass could be vacuous.
#
# RED-FIRST EVIDENCE. Every block carries a `RED when:` line naming a mutation of the oracle that
# turns it red. That line is a CLAIM, re-verified by applying the mutation whenever the block
# changes — it is not re-applied by this file.
set -uo pipefail   # NOT -e: ported case bodies read an rc from a failing call in a
                   # plain assignment (`grep -c`, a refusal path), which -e would abort on.

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
CC="$HERE/../bin/card-completeness"
_need -x "$CC"
_mktmp_scratch --home

# ── fake curl on PATH ────────────────────────────────────────────────────────────────
# Serves the OPEN-PR read from per-page fixtures and records every call's argv. `000` is a
# TRANSPORT failure served the way curl serves one: `000` on stdout, exit 7, and the `-o` file
# NEITHER created NOR truncated — which is what makes the stale-body property assertable.
mkdir -p "$TMP/bin" "$TMP/fix"
FIX="$TMP/fix"; export FIX
export CALL_LOG="$TMP/calls.log" ARGV_LOG="$TMP/argv.log"
cat > "$TMP/bin/curl" <<'STUB'
#!/usr/bin/env bash
out=""; url=""; want=""
for a in "$@"; do
  case "$want" in o) out="$a"; want=""; continue ;; esac
  case "$a" in -o) want=o ;; http://*|https://*) url="$a" ;; esac
done
printf '%s\n' "$url" >> "$CALL_LOG"
printf '%s\n' "$*" >> "$ARGV_LOG"
# STDIN IS RECORDED TOO, and that is the control for the argv assertion: proving a credential
# is absent from argv proves nothing unless it is shown to be PRESENT somewhere it belongs.
cat >> "$TMP_STDIN_LOG" 2>/dev/null || true
# BLOCK names a file of the oracle's own temporary folder that must not be writable.
[ -z "${BLOCK:-}" ] || mkdir -p "$(dirname "$out")/$BLOCK"
page="${url##*page=}"; page="${page%%&*}"
# THREE populations, one fixture namespace each (card#9869 r1): the OPEN-PR list (`page<N>`),
# the release-head…integration COMPARE (`compare.page<N>`), and one per-commit PR lookup per
# window commit (`ghc.<sha>.page<N>`). The per-commit lookup is matched FIRST — its path also
# ends in `/pulls?`. Each DEFAULT is the healthy empty state, so a case that is not about a
# population is not asserting it.
case "$url" in
  */commits/*/pulls\?*) c="${url##*/commits/}"; kind="ghc.${c%%/pulls*}."; dflt='[]' ;;
  */compare/*)          kind="compare.";                             dflt='{"ahead_by":0,"commits":[]}' ;;
  *)                    kind="";                                     dflt='[]' ;;
esac
code="$(cat "$FIX/${kind}page$page.code" 2>/dev/null || echo 200)"
[ "$code" = 000 ] && { printf '000'; exit 7; }
if [ -n "$out" ]; then
  if [ -f "$FIX/${kind}page$page.body" ]; then cat "$FIX/${kind}page$page.body" > "$out"
  else printf '%s' "$dflt" > "$out"; fi
fi
printf '%s' "$code"
STUB
chmod +x "$TMP/bin/curl"
# A jq that fails, printing nothing, on the one filter JQ_FAIL_ON is a part of.
REAL_JQ="$(command -v jq)"; export REAL_JQ
cat > "$TMP/bin/jq" <<'STUB'
#!/usr/bin/env bash
[ -n "${JQ_FAIL_ON:-}" ] && [[ "$*" == *"$JQ_FAIL_ON"* ]] && { echo "jq: planted failure" >&2; exit 5; }
exec "$REAL_JQ" "$@"
STUB
chmod +x "$TMP/bin/jq"
export PATH="$TMP/bin:$PATH"
export TMP_STDIN_LOG="$TMP/stdin.log"

# from_here <json> — PR objects with the repositories GitHub gives each: this one as the base, and as
# the head too unless the case names a head repository of its own. Anything else is left as it is.
from_here() {
  jq -c 'if type == "array" then map(.base.repo.id = 1 | if .head | has("repo") then . else .head.repo.id = 1 end) else . end' \
    <<<"$1" 2>/dev/null || printf '%s' "$1"
}
# page <n> <json-array-or-status:NNN> — install one page of the open-PR read.
page() {
  case "$2" in
    status:*) printf '%s' "${2#status:}" > "$FIX/page$1.code"; printf '{"message":"nope"}' > "$FIX/page$1.body" ;;
    *)        printf '200' > "$FIX/page$1.code"; from_here "$2" > "$FIX/page$1.body" ;;
  esac
}
# prs <json-array> — page 1 is the given set, page 2 is empty (so the explicit `page=N` walk
# ends on a real SHORT page rather than on a 404, which the oracle would correctly call
# UNMEASURED and every case would then be asserting the wrong thing).
# It also RESETS the release-cut window to empty (every case not about clause (b) runs with
# nothing merged-but-unreleased).
prs() { rm -f "$FIX"/*page*.code "$FIX"/*page*.body; page 1 "$1"; page 2 '[]'
        : > "$CALL_LOG"; : > "$ARGV_LOG"; : > "$TMP_STDIN_LOG"; }
# window <ahead_by> <sha>… — page 1 of the compare: <ahead_by> and the listed commits.
window() {
  local ahead="$1" cs="" sep="" c; shift
  for c in "$@"; do cs="$cs$sep{\"sha\":\"$c\"}"; sep=","; done
  printf '200' > "$FIX/compare.page1.code"
  printf '{"ahead_by":%s,"commits":[%s]}' "$ahead" "$cs" > "$FIX/compare.page1.body"
}
# cpr <sha> <json-array|status:NNN> — what the PR lookup of window commit <sha> returns.
cpr() {
  case "$2" in
    status:*) printf '%s' "${2#status:}" > "$FIX/ghc.$1.page1.code"; printf '{"message":"nope"}' > "$FIX/ghc.$1.page1.body" ;;
    *)        printf '200' > "$FIX/ghc.$1.page1.code"; from_here "$2" > "$FIX/ghc.$1.page1.body" ;;
  esac
}
# merged_pr <number> <merge-sha> <branch> [title] — one MERGED PR object, as the lookup returns it.
merged_pr() {
  printf '{"number":%s,"state":"closed","merged_at":"2026-09-20T03:02:02Z","merge_commit_sha":"%s","head":{"ref":"%s"},"title":"%s"}' \
    "$1" "$2" "$3" "${4:-}"
}

export GITHUB_REPOSITORY=acme/widget
export GITHUB_TOKEN='gh_SENTINEL-T0KEN-do-not-leak'

# The release the verdicts are about. Every `run` passes both; § 10 drives their absence.
RH=(--release-head relhead0 --integration dev)
# run <args…> — the REAL oracle; captures rc/out/err.
run() {
  rc=0
  out="$("$CC" "${RH[@]}" "$@" 2>"$TMP/err")" || rc=$?
  err="$(cat "$TMP/err")"
}
# verdict <id> — the VERDICT column the oracle printed for that card, or NONE.
verdict() { awk -F'\t' -v id="$1" '$1 == id { print $2; f=1 } END { if (!f) print "NONE" }' <<<"$out"; }
# detail <id> — the DETAIL column.
detail() { awk -F'\t' -v id="$1" '$1 == id { print $3 }' <<<"$out"; }

echo "== 1. THE HEADLINE: an OPEN PR whose HEAD BRANCH names the card ⇒ INCOMPLETE =="
# RED when: the branch surface stops being read, or an open PR stops blocking.
prs '[{"number":674,"head":{"ref":"card-9606-bluetooth-disable-impl"},"title":"the implementation half"}]'
run --cards 9606
eq "the card is INCOMPLETE"                    "INCOMPLETE" "$(verdict 9606)"
eq "  … and the PR is NAMED, with its branch"  "true"  "$(has '#674 card-9606-bluetooth-disable-impl' "$(detail 9606)")"
eq "  … exit 5"                                "5"     "$rc"

echo "== 2. THE PASS SIDE: no open PR names it ⇒ COMPLETE =="
# POSITIVE-ONLY is the whole safety argument in the other direction. A finished card's normal
# state is exactly this absence, so if absence blocked, nothing would ever promote again.
# RED when: the oracle starts inferring incompleteness from an absence of any kind.
prs '[{"number":900,"head":{"ref":"card-7777-someone-else"},"title":"card#7777"}]'
run --cards 9606
eq "an unrelated open PR does not block"       "COMPLETE" "$(verdict 9606)"
eq "  … exit 0"                                "0"     "$rc"
prs '[]'
run --cards 9606
eq "an EMPTY open-PR set is COMPLETE"          "COMPLETE" "$(verdict 9606)"
eq "  … exit 0"                                "0"     "$rc"

echo "== 3. OVER-COLLECTION, LEG 1: a TITLE-only citation REPORTS but never blocks =="
# Measured: gating on branch-or-title took the terminal-stage match count from 3 to 4. The
# branch is the surface this install's tooling MINTS; a title is prose. So a title token the
# branch does not back is UNCORROBORATED — warned, so the author's miss is not silent, and
# never blocking. RED when: the title is read as authoritative (then case 3's card stalls).
prs '[{"number":977,"head":{"ref":"card-555-unrelated"},"title":"card#555: follow-up to card#9606"}]'
run --cards 9606
eq "a title-only citation leaves it COMPLETE"  "COMPLETE" "$(verdict 9606)"
eq "  … but WARNs, naming the PR"              "true"  "$(has 'UNCORROBORATED' "$err")"
eq "  … and says which PR"                     "true"  "$(has '#977' "$err")"
eq "  … and the WARN is on STDERR, not stdout" "false" "$(has 'UNCORROBORATED' "$out")"
eq "  … exit 0"                                "0"     "$rc"

echo "== 4. OVER-COLLECTION, LEG 2: the PR BODY is not a surface at all =="
# Measured: gating on ANY surface took the match count from 3 to 10, and SEVEN of those were a
# body citing a prior card as background or as a sibling — a gate on the body would refuse to
# close seven cards over a MENTION. The oracle does not even FETCH bodies, so this asserts the
# absence of the capability rather than a choice made per-PR.
# RED when: a body/`mentions` field is added to the read and consulted.
prs '[{"number":939,"head":{"ref":"card-1111-other"},"title":"card#1111","body":"context: see card#9606 for background"}]'
run --cards 9606
eq "a BODY mention does not block"             "COMPLETE" "$(verdict 9606)"
eq "  … and is not even warned about"          "false" "$(has 'UNCORROBORATED' "$err")"
eq "  … exit 0"                                "0"     "$rc"

echo "== 5. UNMEASURED IS NOT COMPLETE =="
# "No open PR names this card" and "I could not read the open PRs" are the same silence unless
# something refuses to let them be. Each arm names its own cause, because a caller's operator
# has to know whether to grant a permission, fix a slug, or retry.
# RED when: any read failure degrades to COMPLETE (the silent-green this exists to close).
prs '[]'; page 1 status:403
run --cards 9606
eq "a 403 is UNMEASURED"                       "UNMEASURED" "$(verdict 9606)"
eq "  … naming the permission to grant"        "true"  "$(has 'pull-requests: read' "$(detail 9606)")"
# ⛔ AND THE OTHER CAUSE, which this arm used to assert away. Clause (b) issues one
# `commits/<sha>/pulls` request PER unreleased commit, GitHub answers a secondary rate limit
# with 403, and `curl --retry` does not retry a 403 — so the MOST LIKELY 403 on a wide window is
# a rate limit, and a message naming only the permission sends the operator to grant one they
# already granted (canon #10). RED when: either cause is dropped, or one is asserted over the
# other.
eq "  … and the RATE LIMIT that answers alike" "true"  "$(has 'RATE-LIMITING' "$(detail 9606)")"
eq "  … exit 6 (more severe than 5)"           "6"     "$rc"
# A 401 is NOT ambiguous, and must not inherit the 403's hedge: no token, or a token this repo
# rejects. RED when: the two statuses collapse back into one arm.
prs '[]'; page 1 status:401
run --cards 9606
eq "a 401 is UNMEASURED"                       "UNMEASURED" "$(verdict 9606)"
eq "  … naming the credential as the cause"    "true"  "$(has 'credential is missing or was REJECTED' "$(detail 9606)")"
eq "  … and NOT blaming a rate limit"          "false" "$(has 'RATE-LIMITING' "$(detail 9606)")"
prs '[]'; page 1 status:404
run --cards 9606
eq "a 404 is UNMEASURED"                       "UNMEASURED" "$(verdict 9606)"
eq "  … naming the wrong-slug cause"           "true"  "$(has 'wrong repo slug' "$(detail 9606)")"
prs '[]'; page 1 status:000
run --cards 9606
eq "a TRANSPORT failure is UNMEASURED"         "UNMEASURED" "$(verdict 9606)"
eq "  … naming it as transport"                "true"  "$(has 'transport failure' "$(detail 9606)")"
eq "  … exit 6"                                "6"     "$rc"
prs '[]'; printf '200' > "$FIX/page1.code"; printf '{"message":"not an array"}' > "$FIX/page1.body"
run --cards 9606
eq "a NON-ARRAY body is UNMEASURED"            "UNMEASURED" "$(verdict 9606)"
eq "  … exit 6"                                "6"     "$rc"

echo "== 6. EVERY REQUESTED CARD GETS EXACTLY ONE LINE, in the order asked =="
# The callers key on the id, and a card the oracle SILENTLY OMITTED would read to a naive
# caller as "nothing to say". (Both movers additionally treat a missing line as UNMEASURED —
# belt and braces, because this is the failure that would un-gate a terminal write.)
# RED when: the verdict loop skips a card (e.g. `continue`s past an id with no PR rows) or
# iterates the PR rows instead of the requested ids.
prs '[{"number":674,"head":{"ref":"card-9606-impl"},"title":"x"}]'
run --cards "9606,card#9451,card-101"
eq "three cards asked, three lines back"       "3"     "$(printf '%s\n' "$out" | grep -c .)"
eq "  … in the order asked"                    "9606 9451 101 " "$(awk -F'\t' '{printf "%s ", $1}' <<<"$out")"
eq "  … mixed spellings all resolve"           "COMPLETE" "$(verdict 101)"
eq "  … and the blocked one is blocked"        "INCOMPLETE" "$(verdict 9606)"
eq "  … exit 5 (ANY incomplete)"               "5"     "$rc"

echo "== 7. THE SHARED GRAMMAR, driven through the real branch surface =="
# The accept-set is owned by the bridge (`CardTokenGrammar::PATTERN` — see the oracle's header).
# Nothing in this repo can read that pattern, so the rows below ARE this side's binding of the
# copy: each one is a shape the bridge's grammar accepts or refuses. They also pin that the
# oracle actually APPLIES the grammar to a branch name — a correct constant read by nothing is
# a decoration.
# RED when: `CARD_RE` loses an alternative (the glued or the `#` form), gains a `_` separator
# or a single-digit glued form, or `ids_in` stops being applied to the head ref.
prs '[{"number":1,"head":{"ref":"card-42-dash"},"title":""},
      {"number":2,"head":{"ref":"feat/card#43-hash"},"title":""},
      {"number":3,"head":{"ref":"card44-glued"},"title":""},
      {"number":4,"head":{"ref":"card-45-suffix_fix"},"title":""},
      {"number":5,"head":{"ref":"card_46-underscore"},"title":""},
      {"number":6,"head":{"ref":"card4-single-digit-glued-is-not-a-token"},"title":""}]'
run --cards "42,43,44,45,46,4"
eq "dash form correlates"                      "INCOMPLETE" "$(verdict 42)"
eq "hash form correlates"                      "INCOMPLETE" "$(verdict 43)"
eq "GLUED at two digits correlates"            "INCOMPLETE" "$(verdict 44)"
eq "a _-suffixed token still correlates"       "INCOMPLETE" "$(verdict 45)"
eq "card_46 is a NEAR-MISS: does NOT correlate" "COMPLETE"  "$(verdict 46)"
eq "single-digit glued card4 does NOT correlate" "COMPLETE" "$(verdict 4)"

echo "== 8. THE PAGE WALK is explicit, bounded, and never silently short =="
# A truncated read is UNMEASURED, never "no PR cites this card" — the 200-but-empty class.
# RED when: the walk breaks on page 1, or the cap degrades to a clean answer.
# A FULL page (100 rows), built in bash — deliberately NOT an embedded `python3 -` heredoc:
# this suite ships into an adopter's repo, and an embedded interpreter is a second language's
# encoding and line-ending contract riding along inside a shell file.
big="["; sep=""
for i in $(seq 1 100); do
  big="$big$sep{\"number\":$i,\"head\":{\"ref\":\"branch-$i\"},\"title\":\"\"}"; sep=","
done
big="$big]"
prs "$big"; page 2 '[{"number":674,"head":{"ref":"card-9606-impl"},"title":""}]'; page 3 '[]'
run --cards 9606
eq "a FULL page 1 does not end the walk"       "INCOMPLETE" "$(verdict 9606)"
eq "  … page 2 was actually fetched"           "true"  "$(has 'page=2' "$(cat "$CALL_LOG")")"
# Every page full, forever: an API that ignores `page=` must hit the cap and report it.
rm -f "$FIX"/page*.code "$FIX"/page*.body
for p in $(seq 1 25); do page "$p" "$big"; done
: > "$CALL_LOG"
run --cards 9606
eq "an unbounded walk hits the cap"            "UNMEASURED" "$(verdict 9606)"
eq "  … and says the read was TRUNCATED"       "true"  "$(has 'TRUNCATED' "$(detail 9606)")"
eq "  … exit 6"                                "6"     "$rc"

echo "== 9. THE CREDENTIAL NEVER ENTERS ARGV =="
# /proc/<pid>/cmdline is world-readable on a multi-user host, so a resolved bearer must not be
# an argument to an external command. THE CONTROL is the second assertion:
# proving absence from argv proves nothing unless the token is shown to be present where it
# BELONGS. RED when: `-H @-` is "simplified" to `-H "Authorization: Bearer $TOKEN"`.
prs '[]'
run --cards 9606
eq "the token is in NO argv"                   "false" "$(has "$GITHUB_TOKEN" "$(cat "$ARGV_LOG")")"
eq "  … control: it IS on stdin"               "true"  "$(has "$GITHUB_TOKEN" "$(cat "$TMP_STDIN_LOG")")"
eq "  … control: argv was recorded at all"     "true"  "$([ -s "$ARGV_LOG" ] && echo true || echo false)"
# And a TOKENLESS run sends no Authorization header at all rather than an empty bearer (whose
# 401 would be a message about the token's VALUE, not about its absence).
prs '[]'
( unset GITHUB_TOKEN GH_TOKEN; "$CC" "${RH[@]}" --cards 9606 >/dev/null 2>&1 )
eq "tokenless: control — the reads DID happen"   "true"  "$([ -s "$CALL_LOG" ] && echo true || echo false)"
eq "tokenless: no Authorization on stdin"      "false" "$(has 'Authorization' "$(cat "$TMP_STDIN_LOG")")"
# NOR IS IT IN A TRACE (card#11204). `bash -x` prints every command with its words expanded, so the
# token's assignment and the header built from it are held with xtrace suspended. THE CONTROLS: the
# token still reached curl's stdin on this run, and the trace was live after the token was in hand
# (the `api` calls that use it are traced). RED when the suspension is dropped from either line.
prs '[]'
rc=0; bash -x "$CC" "${RH[@]}" --cards 9606 >/dev/null 2>"$TMP/xtrace.err" || rc=$?
eq "bash -x: the token is NOT in the trace"     "false" "$(has "$GITHUB_TOKEN" "$(cat "$TMP/xtrace.err")")"
eq "  … control: it IS on stdin"               "true"  "$(has "$GITHUB_TOKEN" "$(cat "$TMP_STDIN_LOG")")"
eq "  … control: the trace was live after it"  "true"  "$(grep -qE '^\++ api ' "$TMP/xtrace.err" && echo true || echo false)"
eq "  … and the traced run answers as before"  "0"     "$rc"

echo "== 10. REFUSALS are refusals (rc 2), never a guessed answer =="
# RED when: any refusal below falls through to a read (an empty --cards read as "all
# complete", a plain-http base sent the credential, an absent --release-head/--integration
# answered clause (a) alone, or a missing repo guessed).
prs '[]'
run --cards ""
eq "no cards → rc 2"                           "2"     "$rc"
eq "  … and no verdict lines"                  ""      "$out"
run --cards 9606 --api "http://api.github.test"
eq "a non-https api base → rc 2"               "2"     "$rc"
eq "  … naming the refusal"                    "true"  "$(has 'refusing to send a credential' "$err")"
# The refusal must not echo the base: it is the path guaranteed to fire on a misconfigured one,
# and a base can carry userinfo (card#7500's class). RED when: the value is interpolated again.
run --cards 9606 --api "http://user:s3cr3t-pw@api.github.test"
eq "  … and does not echo a userinfo password" "false" "$(has 's3cr3t-pw' "$err")"
eq "  … (control: it did refuse)"              "2"     "$rc"
run --cards
eq "a missing option argument → rc 2"          "2"     "$rc"
run --cards 9606 --release-head ""
eq "an EMPTY --release-head → rc 2"            "2"     "$rc"
eq "  … naming the flag, not read as absent"   "true"  "$(has '--release-head requires a non-empty value' "$err")"
run --nonsense
eq "an unknown arg → rc 2"                     "2"     "$rc"
# NO --release-head / NO --integration. Clause (b)'s population is defined by the pair, and
# answering clause (a) alone would be the release-cut-window false COMPLETE itself — so each
# absence refuses, by name, before a single read.
: > "$CALL_LOG"
rc=0; out="$("$CC" --integration dev --cards 9606 2>"$TMP/err")" || rc=$?
eq "no --release-head → rc 2"                  "2"     "$rc"
eq "  … naming it"                             "true"  "$(has 'no --release-head' "$(cat "$TMP/err")")"
eq "  … and no verdict lines"                  ""      "$out"
rc=0; out="$("$CC" --release-head relhead0 --cards 9606 2>"$TMP/err")" || rc=$?
eq "no --integration → rc 2"                   "2"     "$rc"
eq "  … naming it"                             "true"  "$(has 'no --integration' "$(cat "$TMP/err")")"
eq "  … before any read"                       "false" "$([ -s "$CALL_LOG" ] && echo true || echo false)"
# NO repo derivable: GITHUB_REPOSITORY unset AND a cwd from which `git config --get
# remote.origin.url` yields nothing. The population a terminal-stage decision rests on is never
# guessed. A PLAIN DIRECTORY, not a `git init` — this suite ships, and a test that runs `git`
# with the ambient environment is the shape the framework's env-scrub guard exists to catch.
prs '[]'
noorigin="$TMP/noorigin"; mkdir -p "$noorigin"
rc=0; out="$(cd "$noorigin" && env -u GITHUB_REPOSITORY "$CC" "${RH[@]}" --cards 9606 2>"$TMP/err")" || rc=$?
eq "no derivable repo → rc 2"                  "2"     "$rc"
eq "  … and refuses to guess"                  "true"  "$(has 'Refusing to guess the population' "$(cat "$TMP/err")")"

echo "== 11. --help prints the WHOLE header and nothing but the header =="
# Same contract as the movers (tests/help-output-selftest.sh holds it over every bin too): a LINE-COUNT EQUALITY against the file's own comment block,
# never a fixed range (which truncates in one direction and leaks the script body in the other).
# RED when: `--help` is switched to a fixed `sed -n` range, or stops at a blank line rather
# than at the first non-comment line.
hdr_lines="$(awk 'NR>1 { if (substr($0,1,1) == "#") c++; else exit } END { print c }' "$CC")"
rc=0; helpout="$("$CC" --help 2>&1)" || rc=$?
eq "--help rc 0"                               "0"     "$rc"
eq "--help prints EXACTLY the header block"    "$hdr_lines" "$(printf '%s\n' "$helpout" | wc -l | tr -d ' ')"
eq "--help states the PREDICATE"               "true"  "$(has 'THE COMPLETENESS PREDICATE' "$helpout")"
eq "--help leaks no script body"               "false" "$(has 'set -euo pipefail' "$helpout")"

echo "== 12. THE RELEASE-CUT WINDOW: MERGED to the integration branch, NOT in the release head ⇒ INCOMPLETE =="
# card#9869 r1 review, M1 — the open-PR-only predicate's false COMPLETE, measured on the
# framework repo: PR #959 (`card-9451-waypoint-refs`) merged to dev after the v0.55.0 cut, so
# it was no longer open and not in the release, and card#9451 read COMPLETE against v0.55.0.
# RED when: clause (b) is not read (load_unreleased_prs skipped or its rows dropped), or the
# compare is asked the wrong way round (integration...head lists the RELEASED side).
prs '[]'
window 2 c0ffee0 facade0
cpr c0ffee0 "[$(merged_pr 959 c0ffee0 card-9451-waypoint-refs 'feat(waypoint): card#9451 part 3')]"
cpr facade0 "[$(merged_pr 960 facade0 card-555-other 'follow-up to card#9451')]"
run --cards 9451
eq "a merged-but-unreleased PR ⇒ INCOMPLETE"   "INCOMPLETE" "$(verdict 9451)"
eq "  … naming it, and WHY it blocks"          "true"  "$(has '#959 card-9451-waypoint-refs (merged to dev, not in the release head)' "$(detail 9451)")"
eq "  … exit 5"                                "5"     "$rc"
eq "  … the compare is <release-head>...<integration>" "true" "$(has '/compare/relhead0...dev?' "$(cat "$CALL_LOG")")"
eq "  … EVERY window commit was looked up"     "true"  "$(has '/commits/facade0/pulls' "$(cat "$CALL_LOG")")"
eq "  … a TITLE-only merged citation WARNs"    "true"  "$(has '#960' "$err")"
eq "  … and does not block"                    "false" "$(has '#960' "$(detail 9451)")"
# THE PASS SIDE of the same fixture: an empty window, same everything else ⇒ COMPLETE. Without
# it the case above could be passing because clause (b) blocks on anything.
prs '[]'
run --cards 9451
eq "an EMPTY window ⇒ COMPLETE"                "COMPLETE" "$(verdict 9451)"
eq "  … exit 0"                                "0"     "$rc"
# AN EMPTY FIELD STAYS EMPTY. A PR row carries a field AFTER the title (why it blocks), so a
# blank title must not shift it. RED when: the row separator goes back to TAB, which `read`
# collapses as IFS whitespace — the blank title then swallows the state label.
prs '[]'
window 1 c0ffee0
cpr c0ffee0 "[$(merged_pr 959 c0ffee0 card-9451-waypoint-refs '')]"
run --cards 9451
eq "a BLANK title does not shift the row"      "true"  "$(has '#959 card-9451-waypoint-refs (merged to dev, not in the release head)' "$(detail 9451)")"

echo "== 13. A PR IS THE WINDOW COMMIT'S MERGER ONLY IF ITS merge_commit_sha IS THAT COMMIT =="
# `commits/<sha>/pulls` ALSO returns every OPEN PR whose branch merely CONTAINS the commit —
# measured on the framework repo: one window commit's lookup returned its merging PR among
# every open PR based on top of it. Read as "merged by this commit", each of those would block
# its card on work it merely sits on.
# RED when: the `merge_commit_sha == $sha` / `merged_at != null` filter is dropped or loosened.
prs '[]'
window 1 c0ffee0
cpr c0ffee0 '[{"number":990,"state":"open","merged_at":null,"merge_commit_sha":"0ther00","head":{"ref":"card-9451-based-on-top"},"title":""},
             {"number":991,"state":"closed","merged_at":"2026-09-19T00:00:00Z","merge_commit_sha":"e1sewhere","head":{"ref":"card-9451-older"},"title":""}]'
run --cards 9451
eq "a PR that only CONTAINS the commit does not block" "COMPLETE" "$(verdict 9451)"
eq "  … exit 0"                                "0"     "$rc"

echo "== 13b. A PR FROM ANOTHER REPOSITORY counts for no card, open or merged, and is named =="
# RED when: the head repository is not read, a missing one reads as ours, a merged fork's PR still
# counts, or the line that names the PR goes.
fork_pr='{"number":66,"head":{"ref":"card-9451-x","repo":{"id":2}},"title":"SENTINEL-TITLE"}'
gone_pr='{"number":67,"head":{"ref":"card-9451-x","repo":null},"title":"SENTINEL-TITLE"}'
own_pr='{"number":68,"head":{"ref":"card-9451-x","repo":{"id":1}},"title":"t"}'
not_counted() {  # <label> <pr number>
  eq "$1: COMPLETE, exit 0"                    "COMPLETE|0" "$(verdict 9451)|$rc"
  eq "  … and ONE line names it, without its author's text" "1|true|false" \
     "$(grep -c . <<<"$err")|$(has "PR(s) #$2 come from another repository" "$err")|$(has SENTINEL "$err$out")"
}
prs "[$fork_pr]"; run --cards 9451; not_counted "an open PR from a fork" 66
prs "[$gone_pr]"; run --cards 9451; not_counted "an open PR whose head repository is gone" 67
prs '[{"number":69,"head":{"ref":"patch-1","repo":{"id":2}},"title":"card#9451 SENTINEL"}]'
run --cards 9451; not_counted "a fork's PR that names the card in its title only" 69
prs "[$own_pr]"; run --cards 9451
eq "our own open PR blocks as before, and no line speaks of a fork" "INCOMPLETE|5|" "$(verdict 9451)|$rc|$err"
prs "[$fork_pr,$own_pr]"; run --cards 9451
eq "a fork's PR beside ours: ours alone blocks" "#68 card-9451-x (open)" "$(detail 9451)"
merged_from() { jq -c --argjson r "$1" '.head.repo = $r' <<<"$(merged_pr 70 c0ffee0 card-9451-x SENTINEL)"; }
prs '[]'; window 1 c0ffee0; cpr c0ffee0 "[$(merged_from '{"id":2}')]"
run --cards 9451; not_counted "a fork's MERGED PR, not in the release head" 70
cpr c0ffee0 "[$(merged_from null)]"
run --cards 9451; not_counted "the same with its head repository gone" 70
cpr c0ffee0 "[$(merged_from '{"id":1}')]"; run --cards 9451
eq "our own merged PR blocks as before"        "INCOMPLETE|5" "$(verdict 9451)|$rc"
prs "[$fork_pr]"; page 1 status:502; run --cards 9451
eq "a failed read is UNMEASURED, never COMPLETE" "UNMEASURED|6" "$(verdict 9451)|$rc"
prs "[$fork_pr]"; : > "$CALL_LOG"; run --cards 9451
eq "telling a fork costs no request: the open PRs and the compare" "2" "$(grep -c . "$CALL_LOG")"

echo "== 14. THE WINDOW READ is complete, paged, bounded, or UNMEASURED =="
# RED when: the compare's commit list is trusted without its own `ahead_by` (a truncated window
# reads as released), the compare stops paging, a failed lookup is skipped, or the cap degrades
# to a clean answer.
prs '[]'
window 2 c0ffee0
run --cards 9451
eq "a list SHORTER than ahead_by is UNMEASURED" "UNMEASURED" "$(verdict 9451)"
eq "  … saying the window read is TRUNCATED"   "true"  "$(has 'TRUNCATED' "$(detail 9451)")"
eq "  … exit 6"                                "6"     "$rc"
prs '[]'
printf '404' > "$FIX/compare.page1.code"; printf '{"message":"Not Found"}' > "$FIX/compare.page1.body"
run --cards 9451
eq "an unknown release head is UNMEASURED"     "UNMEASURED" "$(verdict 9451)"
eq "  … naming the unpushed/wrong-branch cause" "true" "$(has 'unknown to GitHub' "$(detail 9451)")"
prs '[]'
window 1 c0ffee0; cpr c0ffee0 status:403
run --cards 9451
eq "a failed per-commit lookup is UNMEASURED"  "UNMEASURED" "$(verdict 9451)"
eq "  … naming that commit"                    "true"  "$(has 'c0ffee0' "$(detail 9451)")"
# PAGING: a FULL first page of 100 window commits must not end the walk, and a PR merged by a
# commit on page 2 must still be found. Built in bash (see § 8 for why not python).
prs '[]'
cs=""; sep=""
for i in $(seq 1 100); do cs="$cs$sep{\"sha\":\"p1c$i\"}"; sep=","; done
printf '200' > "$FIX/compare.page1.code"; printf '{"ahead_by":101,"commits":[%s]}' "$cs" > "$FIX/compare.page1.body"
printf '200' > "$FIX/compare.page2.code"; printf '{"ahead_by":101,"commits":[{"sha":"p2c1"}]}' > "$FIX/compare.page2.body"
cpr p2c1 "[$(merged_pr 777 p2c1 card-9451-page-two)]"
run --cards 9451
eq "a window commit on compare page 2 is read" "INCOMPLETE" "$(verdict 9451)"
eq "  … page 2 was actually fetched"           "true"  "$(has '/compare/relhead0...dev?per_page=100&page=2' "$(cat "$CALL_LOG")")"
# THE CAP: a window wider than WINDOW_CAP is refused before any per-commit lookup. The count is
# the fixture's own, derived from the constant in the script, never written here.
cap="$(sed -n 's/^WINDOW_CAP=\([0-9][0-9]*\)$/\1/p' "$CC")"
eq "  (fixture: WINDOW_CAP is extractable)"    "true"  "$([ -n "$cap" ] && echo true || echo false)"
prs '[]'
cs=""; sep=""; over=$((cap + 1))
for i in $(seq 1 "$over"); do cs="$cs$sep{\"sha\":\"w$i\"}"; sep=","; done
# Served across as many 100-commit pages as the oracle's own walk asks for, so the list DOES
# add up to ahead_by and the only thing left to refuse the window is the cap.
for pg in $(seq 1 $(( (over + 99) / 100 ))); do
  lo=$(( (pg - 1) * 100 + 1 )); hi=$(( pg * 100 )); [ "$hi" -gt "$over" ] && hi="$over"
  pcs=""; sep=""; for i in $(seq "$lo" "$hi"); do pcs="$pcs$sep{\"sha\":\"w$i\"}"; sep=","; done
  printf '200' > "$FIX/compare.page$pg.code"; printf '{"ahead_by":%s,"commits":[%s]}' "$over" "$pcs" > "$FIX/compare.page$pg.body"
done
run --cards 9451
eq "a window over the cap is UNMEASURED"       "UNMEASURED" "$(verdict 9451)"
eq "  … naming the cap"                        "true"  "$(has "${cap}-commit cap" "$(detail 9451)")"
eq "  … and looked up NO commit"               "false" "$(has '/commits/' "$(cat "$CALL_LOG")")"

echo "== 14b. A FAILED STEP between the reads and the verdict is UNMEASURED =="
# RED when: a step's status is dropped, so a failed one reads as "no PR merged it".
prs '[]'
window 1 c0ffee0; cpr c0ffee0 "[$(merged_pr 777 c0ffee0 card-9451-part)]"
run --cards 9451
eq "CONTROL: with every step working the card is INCOMPLETE" "INCOMPLETE 5" "$(verdict 9451) $rc"
# failed_step <label> <reason> — the last run gave no verdict, and said why on both streams.
failed_step() {
  eq "$1 ⇒ UNMEASURED, exit 6"                 "UNMEASURED 6" "$(verdict 9451) $rc"
  eq "  … naming the step"                     "true true" "$(has "$2" "$(detail 9451)") $(has "$2" "$err")"
}
JQ_FAIL_ON='.sha // empty' run --cards 9451
failed_step "the commit list cannot be extracted" "commit list could not be extracted"
BLOCK=window.shas run --cards 9451
failed_step "the commit list cannot be written"   "commit list could not be extracted"
JQ_FAIL_ON='.merge_commit_sha ==' run --cards 9451
failed_step "a commit's PRs cannot be filtered"   "PRs of unreleased commit c0ffee0 could not be filtered"
JQ_FAIL_ON='--arg st merged' run --cards 9451
failed_step "a merged PR's fields cannot be read" "'merged to dev, not in the release head' could not be extracted"
prs '[{"number":674,"head":{"ref":"card-9451-open"},"title":"t"}]'
JQ_FAIL_ON='.head.ref' run --cards 9451
failed_step "an open PR's fields cannot be read"  "'open' could not be extracted"

echo "== 15. THE ORIGIN FALLBACK names <owner>/<repo> and nothing else of the URL (card#12169) =="
# An origin URL can carry a credential the repo name must never carry: a `?access_token=` query,
# a `#` fragment, or `user:token@` userinfo. REPO is printed in every UNMEASURED label and sent in
# every request path, so whatever survives the parse is leaked to both. The origin is set through
# git's environment config in a PLAIN DIRECTORY — no `git init`, for the reason § 10 gives.
# RED when: the answer is taken from anything but PATH bytes — a `scheme://` authority (userinfo,
# host, port) not discarded whole, from after `//` to its first `/`, `?` or `#` (the password and
# port rows); the path not cut at its first `?`/`#` (the query and fragment rows, including those
# holding `@`, `/` or `:`) — or one trailing `/` is not dropped (trailing-slash rows), an origin
# holding a newline is not refused, or an owner/repo outside GitHub's charset is returned (`-rf`).
URL_SECRET='URLSECRET-0rigin-T0K'
# origin_run <origin-url> — the real oracle from a plain directory whose only repo source is the
# origin; captures rc/out/err like `run`.
origin_run() {
  prs '[]'
  rc=0
  out="$(cd "$noorigin" && env -u GITHUB_REPOSITORY GIT_CONFIG_COUNT=1 \
      GIT_CONFIG_KEY_0=remote.origin.url GIT_CONFIG_VALUE_0="$1" \
      "$CC" "${RH[@]}" --cards 9606 2>"$TMP/err")" || rc=$?
  err="$(cat "$TMP/err")"
}
# leaked — true when the URL credential is in any output or any request (argv, URL, stdin).
leaked() { has "$URL_SECRET" "$out$err$(cat "$CALL_LOG" "$ARGV_LOG" "$TMP_STDIN_LOG")"; }
for _u in "https://github.com/acme/widget.git?access_token=$URL_SECRET" \
          "https://github.com/acme/widget#$URL_SECRET" \
          "https://github.com/acme/widget.git?x=a/$URL_SECRET" \
          "https://u:$URL_SECRET@github.com/acme/widget/" 'https://github.com/acme/widget.git/' \
          "https://github.com/acme/widget#x@h/o/$URL_SECRET" "https://github.com/acme/widget?t=a@b/c/$URL_SECRET" \
          "https://github.com/acme/widget?redirect=git@github.com:acme/$URL_SECRET" "https://github.com/acme/widget#@/a/$URL_SECRET" \
          'git@github.com:acme/widget.git' 'https://github.com/acme/widget'; do
  origin_run "$_u"
  eq "origin [$_u] → COMPLETE, rc 0"            "0|COMPLETE" "$rc|$(verdict 9606)"
  eq "  … the request path is /repos/acme/widget/pulls?" "true" "$(has "/repos/acme/widget/pulls?" "$(cat "$CALL_LOG")")"
  eq "  … and the credential is in no output and no request" "false" "$(leaked)"
done
for _u in "https://u:$URL_SECRET@git.example.com/widget" "https://user:$URL_SECRET@github.com/acme" \
          "https://user:$URL_SECRET/@github.com" "https://$URL_SECRET/abc#@github.com" \
          "https://user:$URL_SECRET/abc#1@github.com/acme/widget" "https://user:$URL_SECRET/abc?1@github.com/acme/widget" \
          'https://host:8443/widget' "ssh://user:$URL_SECRET@host:22/widget" 'https://github.com/-rf/widget' \
          "https://github.com/acme/widget"$'\n'"/$URL_SECRET/x" "https://u:x/$URL_SECRET"$'\n''@github.com/acme/widget'; do
  origin_run "$_u"
  eq "origin [$_u] names no repo → rc 2"          "2"     "$rc"
  eq "  … refusing to guess, not reading the URL as a repo" "true" "$(has 'Refusing to guess the population' "$err")"
  eq "  … and the credential is in no output and no request" "false" "$(leaked)"
done
eq "  … (control: the leak probe sees a credential that IS printed)" "true" \
   "$(out="x$URL_SECRET"; leaked)"
# An owner may hold `_` after its first character: GitHub Enterprise Managed User handles do
# (`mona-cat_octo`, docs.github.com "Username considerations for external authentication").
# RED when: the owner charset drops `_`.
origin_run 'https://github.com/mona-cat_octo/widget'
eq "origin [https://github.com/mona-cat_octo/widget] → COMPLETE, rc 0" "0|COMPLETE" "$rc|$(verdict 9606)"
eq "  … the request path is /repos/mona-cat_octo/widget/pulls?" "true" "$(has "/repos/mona-cat_octo/widget/pulls?" "$(cat "$CALL_LOG")")"
unset -f origin_run leaked
unset _u URL_SECRET

echo "== 16. CLAUSE (c): every line a card OWES carries its Lands: trailer in that line's release head =="
# Real repos, built here: the clause reads git, so a mocked git would assert the clause's own
# assumptions back at it. Every git call (and the oracle's run) goes through `_g` / `cc_in`, which
# drop the ambient GIT_* location variables and global/system config, so a run from inside a hook
# or a developer's config cannot reach the fixture.
_scrub=(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_OBJECT_DIRECTORY -u GIT_COMMON_DIR
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1)
_g() { "${_scrub[@]}" git -c user.email=selftest@invalid -c user.name=selftest -c init.defaultBranch=main "$@"; }
UP="$TMP/lines-up"; CL="$TMP/lines-clone"
_g init -q "$UP"
_c() { _g -C "$UP" commit -q --allow-empty -m "$1"; _g -C "$UP" rev-parse HEAD; }
C0="$(_c 'base')"
C108="$(_c $'card 108, before the lines forked\n\nLands: card-108')"
_g -C "$UP" branch registry/main; _g -C "$UP" branch registry/dev
C101="$(_c $'fix 101 on the primary line\n\nLands: card-101')"
C102="$(_c $'fix 102 on the primary line only\n\nLands: card-102')"
# `Lands:` in PROSE: the last paragraph is not a trailer block by git's rule, so this names nothing.
_c $'fix 104\n\nThis paragraph mentions Lands: card-104 in passing.\nLands: card-104 is here too, but this paragraph is prose.' >/dev/null
_c $'fix 105\n\nLands: card-105' >/dev/null
_g -C "$UP" branch dev
_g -C "$UP" checkout -q registry/dev
_c $'backport 101\n\nLands: card-101' >/dev/null
_g -C "$UP" branch -f registry/main HEAD
_c $'fix 103 on registry/dev, not yet in registry/main\n\nLands: card-103' >/dev/null
_g -C "$UP" checkout -q main
_g clone -q "$UP" "$CL"
RELHEAD="$(_g -C "$CL" rev-parse origin/main)"
mkdir -p "$CL/bin" "$CL/sub/dir"
export OBL_LOG="$TMP/obl.log"
cat > "$CL/bin/line-obligation" <<'ORACLE'
#!/usr/bin/env bash
printf '%s|%s|%s|%s\n' "$#" "$1" "$PWD" "$(cat)" >> "$OBL_LOG"
case "$1" in
  card-101|card-102|card-108) printf 'dev\nregistry/dev\n' ;;
  card-103) printf '\nregistry/dev\n\n' ;;
  card-104) echo dev ;;
  card-105) exit 3 ;;
  card-106) ;;
  card-107) echo nonesuch/dev ;;
  card-109) printf 'dev\nhotfix/dev\n' ;;
  *) exit 9 ;;
esac
ORACLE
chmod +x "$CL/bin/line-obligation"
LINES=(--integration dev --line registry/dev:registry/main --line hotfix/dev:hotfix/main)
# cc_in <dir> <args…> — the REAL oracle, run from <dir> under the scrubbed git environment.
cc_in() {
  local d="$1"; shift
  rc=0
  out="$(cd "$d" && "${_scrub[@]}" "$CC" "$@" 2>"$TMP/err" <<<'stdin-the-oracle-must-not-see')" || rc=$?
  err="$(cat "$TMP/err")"
}
prs '[]'; : > "$OBL_LOG"
cc_in "$CL/sub/dir" --release-head "$RELHEAD" "${LINES[@]}" --line-obligation bin/line-obligation \
  --cards 101,102,103,104,105,106,107,108,109
# RED when: the obligation is not read, or the missing line is not named.
eq "landed on BOTH owed lines ⇒ COMPLETE"             "COMPLETE"   "$(verdict 101)"
eq "landed on one of two owed lines ⇒ INCOMPLETE"     "INCOMPLETE" "$(verdict 102)"
eq "  … naming the missing line"                      "true"  "$(has 'line registry/dev not landed' "$(detail 102)")"
eq "  … and not the landed one"                       "false" "$(has 'line dev not landed' "$(detail 102)")"
# RED when: a line is measured at its integration branch rather than its release head.
eq "on registry/dev, not in registry/main ⇒ INCOMPLETE" "INCOMPLETE" "$(verdict 103)"
eq "  … naming registry/main as where it is absent"   "true"  "$(has 'reachable from refs/remotes/origin/registry/main' "$(detail 103)")"
# RED when: the trailer is read off the message body rather than through git's trailer parser.
eq "Lands: in PROSE is not a landing ⇒ INCOMPLETE"    "INCOMPLETE" "$(verdict 104)"
# RED when: an oracle failure degrades to COMPLETE or to "owes nothing".
eq "the oracle exits non-zero ⇒ UNMEASURED"           "UNMEASURED" "$(verdict 105)"
eq "  … naming the exit status"                       "true"  "$(has 'exited 3 for card-105' "$(detail 105)")"
eq "the oracle prints nothing ⇒ UNMEASURED"           "UNMEASURED" "$(verdict 106)"
eq "  … naming the empty answer"                      "true"  "$(has 'printed no line for card-106' "$(detail 106)")"
eq "the oracle names an undeclared line ⇒ UNMEASURED" "UNMEASURED" "$(verdict 107)"
eq "  … naming it"                                    "true"  "$(has "named 'nonesuch/dev'" "$(detail 107)")"
# Reachability, not PR identity: a landing from before the lines forked counts on both.
eq "a landing inherited from before the fork counts"  "COMPLETE"   "$(verdict 108)"
# RED when: an unresolvable release ref reads as MISSING, or spoils cards that do not owe it.
eq "an owed line whose release ref does not resolve ⇒ UNMEASURED" "UNMEASURED" "$(verdict 109)"
eq "  … naming that ref"                              "true"  "$(has 'refs/remotes/origin/hotfix/main does not resolve' "$(detail 109)")"
eq "  … and cards that do not owe it are answered"    "COMPLETE"   "$(verdict 101)"
eq "UNMEASURED outranks INCOMPLETE in the exit: rc 6" "6"     "$rc"
# The oracle contract: argv exactly `card-<N>`, cwd the top level, stdin /dev/null.
eq "the oracle got exactly one argument, card-101"    "true"  "$(has_line "1|card-101|$(cd "$CL" && pwd -P)|" "$(cat "$OBL_LOG")")"
eq "  … and never saw the caller's stdin"             "false" "$(has 'stdin-the-oracle' "$(cat "$OBL_LOG")")"
# The order of the two families on one card: a (b)-INCOMPLETE card whose obligation is unread
# is UNMEASURED. RED when: clause (a)/(b)'s answer is allowed to outrank an unread obligation.
prs '[{"number":674,"head":{"ref":"card-105-part-two"},"title":""}]'
cc_in "$CL" --release-head "$RELHEAD" "${LINES[@]}" --line-obligation bin/line-obligation --cards 105,101
eq "open PR + unread obligation ⇒ UNMEASURED"         "UNMEASURED" "$(verdict 105)"
prs '[{"number":674,"head":{"ref":"card-102-part-two"},"title":""}]'
cc_in "$CL" --release-head "$RELHEAD" "${LINES[@]}" --line-obligation bin/line-obligation --cards 102,101
eq "open PR + missing line ⇒ INCOMPLETE naming both"  "true|true" \
   "$(has '#674 card-102-part-two (open)' "$(detail 102)")|$(has 'line registry/dev not landed' "$(detail 102)")"
eq "  … rc 5"                                         "5"     "$rc"

echo "== 17. CLAUSE (c) is OFF without --line-obligation, and fails CLOSED where history is unreadable =="
# RED when: any part of clause (c) runs without an oracle named (the existing cases above are the
# byte-for-byte witness; this one pins it in the fixture where (c) WOULD refuse).
prs '[]'
cc_in "$CL" --release-head "$RELHEAD" --integration dev --cards 102,104
eq "no --line-obligation: a card owing a missing line is COMPLETE as before" "COMPLETE|COMPLETE|0" \
   "$(verdict 102)|$(verdict 104)|$rc"
# RED when: a shallow clone is read as a full history (its MISSING is then a guess).
_g clone -q --depth 1 "file://$UP" "$TMP/lines-shallow"
mkdir -p "$TMP/lines-shallow/bin"; cp "$CL/bin/line-obligation" "$TMP/lines-shallow/bin/"
cc_in "$TMP/lines-shallow" --release-head "$(_g -C "$TMP/lines-shallow" rev-parse HEAD)" "${LINES[@]}" \
  --line-obligation bin/line-obligation --cards 101,102
eq "a SHALLOW clone ⇒ UNMEASURED"                     "UNMEASURED|UNMEASURED" "$(verdict 101)|$(verdict 102)"
eq "  … saying why"                                   "true"  "$(has 'shallow' "$(detail 101)")"
eq "  … rc 6"                                         "6"     "$rc"
cc_in "$noorigin" --release-head "$RELHEAD" "${LINES[@]}" --line-obligation bin/line-obligation --cards 101
eq "outside a git work tree ⇒ UNMEASURED"             "UNMEASURED" "$(verdict 101)"
eq "  … saying why"                                   "true"  "$(has 'not inside a git work tree' "$(detail 101)")"
# Refusals, before any read. RED when: one of them is accepted and measures something else.
cc_in "$CL" --release-head "$RELHEAD" --integration dev --line registry/dev:registry/main --cards 101
eq "--line without --line-obligation → rc 2"          "2"     "$rc"
cc_in "$CL" --release-head "$RELHEAD" --integration dev --line-obligation "$CL/bin/line-obligation" --cards 101
eq "an ABSOLUTE --line-obligation → rc 2"             "2"     "$rc"
cc_in "$CL" --release-head "$RELHEAD" --integration dev --line-obligation ../x/bin/line-obligation --cards 101
eq "a --line-obligation containing '..' → rc 2"       "2"     "$rc"
cc_in "$CL" --release-head "$RELHEAD" --integration dev --line dev:main --line-obligation bin/line-obligation --cards 101
eq "a --line repeating a declared integration → rc 2" "2"     "$rc"
cc_in "$CL" --release-head "$RELHEAD" --integration dev --line registry/dev --line-obligation bin/line-obligation --cards 101
eq "a --line with no :RELEASE → rc 2"                 "2"     "$rc"
cc_in "$CL" --release-head "$RELHEAD" --integration dev --line-obligation bin/line-obligation --range a..b --cards 101
eq "--range without --owed-lines → rc 2"              "2"     "$rc"

echo "== 18. --owed-lines: one row per (card, owed line), local git only =="
# The recorder's mode: the cards are those a Lands: trailer names in the range, each owed line is
# measured at its INTEGRATION tip, and nothing reads the API. RED when: a row is dropped, the
# trailer is read from prose, the declaring sha is not the range's commit, or the API is called.
: > "$CALL_LOG"
cc_in "$CL" --owed-lines --range "$C0..origin/main" --integration dev --line registry/dev:registry/main \
  --line-obligation bin/line-obligation
row() { awk -F'\t' -v id="$1" -v l="$2" '$1 == id && $2 == l { print $3 "\t" $4 }' <<<"$out"; }
eq "101 on dev: LANDED, with its declaring commit"    "LANDED	$C101"  "$(row 101 dev)"
eq "101 on registry/dev: LANDED"                      "LANDED	$C101"  "$(row 101 registry/dev)"
eq "102 on registry/dev: MISSING"                     "MISSING	$C102" "$(row 102 registry/dev)"
eq "108 (before the fork) on registry/dev: LANDED"    "LANDED	$C108"  "$(row 108 registry/dev)"
eq "the prose-only 104 is no row at all"              "false" "$(has $'\n104\t' $'\n'"$out")"
eq "an unanswerable card: one '-' row with its reason" "true" \
   "$(has $'105\t-\tUNMEASURED\tthe line-obligation oracle bin/line-obligation exited 3' "$out")"
eq "  … rc 6"                                         "6"     "$rc"
eq "  … and no API call was made"                     "false" "$([ -s "$CALL_LOG" ] && echo true || echo false)"
cc_in "$CL" --owed-lines --range "$C101..$C102" --integration dev --line registry/dev:registry/main \
  --line-obligation bin/line-obligation
eq "a range whose only card misses a line → rc 5"     "5|MISSING	$C102" "$rc|$(row 102 registry/dev)"
cc_in "$TMP/lines-shallow" --owed-lines --range "HEAD..HEAD" --integration dev --line-obligation bin/line-obligation
eq "--owed-lines in a SHALLOW clone → rc 6, no rows"  "6|" "$rc|$out"
cc_in "$CL" --owed-lines --range "$C0...origin/main" --integration dev --line-obligation bin/line-obligation
eq "a three-dot --range → rc 2"                       "2"     "$rc"
cc_in "$CL" --owed-lines --range "$C0..origin/main" --cards 101 --integration dev --line-obligation bin/line-obligation
eq "--owed-lines with --cards → rc 2"                 "2"     "$rc"
echo "== 19. CLAUSE (c): a landing that came in with a FORK's pull request does not count =="
# One commit of `main` carries each card's trailer, and the answer about its pull requests decides.
# RED when: the lookup or either half of its rule goes, a missing head repository or a commit without a
# pull request changes side, a failed lookup gives a verdict, or the line on stderr goes.
prs '[]'
_g -C "$CL" checkout -q -b forks origin/main
_cl() { _g -C "$CL" commit -q --allow-empty -m "$1"; _g -C "$CL" rev-parse HEAD; }
_lands() { _cl $'SENTINEL-TITLE\n\n'"Lands: card-$1"; }
L201="$(_lands 201)"; L202="$(_lands 202)"; L203="$(_lands 203)"
_g -C "$CL" checkout -q -b side; L204="$(_lands 204)"
_g -C "$CL" checkout -q forks
_g -C "$CL" merge -q --no-ff -m $'Merge pull request #84\n\nLands: card-205' side; L205="$(_g -C "$CL" rev-parse HEAD)"
# A record separator and a commit of ours inside a fork's trailer must not make that commit the lander.
L206="$(_cl $'t\n\nLands: \x1e'"$L201"$'\nLands: card-206\nLands: \x1f'"$L201"$'\tcard-206')"
cat > "$CL/bin/owes" <<'ORACLE'
#!/usr/bin/env bash
echo dev
[ "$1" != card-207 ] || echo registry/dev
ORACLE
chmod +x "$CL/bin/owes"
# lands <card> — ask about one card at the head of `forks`.
lands() {
  : > "$CALL_LOG"
  cc_in "$CL" --release-head "$(_g -C "$CL" rev-parse forks)" --integration dev --line registry/dev:registry/main \
    --line-obligation bin/owes --cards "$1"
}
# came <number> <merge sha> [head repository] — a merged pull request; the default is a fork's.
came() { jq -c --argjson r "${3-{\"id\":2\}}" '.head.repo = $r' <<<"$(merged_pr "$1" "$2" patch SENTINEL)"; }
ours='{"id":1}'
# withheld <label> <card> <sha> <where it came from>
withheld() {
  lands "$2"
  eq "$1: INCOMPLETE, exit 5"                          "INCOMPLETE|5" "$(verdict "$2")|$rc"
  eq "  … ONE line names the commit and where it came from, not the author's text" "1|true|false" \
     "$(grep -c . <<<"$err")|$(has "card#$2: the Lands: trailer in commit(s) $3 ($4) came in from a fork" "$err")|$(has SENTINEL "$err$out")"
}
counts() { lands "$2"; eq "$1: COMPLETE, and no line" "COMPLETE|0|" "$(verdict "$2")|$rc|$err"; }
cpr "$L201" "[$(came 81 "$L201")]";                      withheld "a fork's SQUASH" 201 "$L201" "#81"
eq "  … the detail says that only a fork's commit has it" "true" "$(has "apart from a fork's, no commit reachable" "$(detail 201)")"
cpr "$L201" "[$(came 81 "$L201" null)]";                 withheld "its head repository is gone" 201 "$L201" "#81"
cpr "$L201" "[$(came 82 "$L201" "$ours")]";              counts "our own squash" 201
cpr "$L201" "[$(came 81 "$L201"),$(came 82 "$L201" "$ours")]"; counts "one merge commit closed a fork's and ours" 201
cpr "$L201" "[$(came 81 elsewhere),$(came 82 "$L201" "$ours")]"; counts "our squash, also listed in a fork's" 201
cpr "$L202" "[$(came 83 "$L203")]";                      withheld "a fork's REBASE, not its last commit" 202 "$L202" "#83"
cpr "$L202" "[$(came 90 rel "$ours"),$(came 83 "$L203")]"; withheld "  … listed in our release as well" 202 "$L202" "#83"
cpr "$L203" "[$(came 83 "$L203")]";                      withheld "a fork's REBASE, its last commit" 203 "$L203" "#83"
cpr "$L202" "[$(came 85 "$L203" "$ours")]";              counts "our own rebase, not its last commit" 202
cpr "$L204" "[$(came 84 "$L205")]";                      withheld "a commit inside a fork's MERGE COMMIT" 204 "$L204" "#84"
cpr "$L205" "[$(came 84 "$L205")]";                      withheld "the merge commit itself" 205 "$L205" "#84"
cpr "$L204" "[$(came 86 "$L205" "$ours")]";              counts "a commit inside our own merge commit" 204
cpr "$L204" '[{"number":87,"state":"open","merged_at":null,"merge_commit_sha":"x","head":{"ref":"p","repo":{"id":2}},"title":""}]'
counts "a commit of ours that a fork's OPEN pull request holds" 204
cpr "$L204" '[]';                                        counts "a commit with NO pull request (a direct push)" 204
cpr "$L206" "[$(came 88 "$L206")]";                      withheld "a fork's trailer that names a commit of ours" 206 "$L206" "#88"
lands 20
eq "card 20 is not landed by card-201 and its like, and GitHub is not asked" "INCOMPLETE|false" "$(verdict 20)|$(has /commits/ "$(cat "$CALL_LOG")")"
# Our cherry-pick onto the second line, pushed without a pull request, beside the fork's original.
L207="$(_lands 207)"; cpr "$L207" "[$(came 89 "$L207")]"
_g -C "$CL" checkout -q --detach origin/registry/main; P207="$(_lands 207)"
_g -C "$CL" update-ref refs/remotes/origin/registry/main "$P207"
lands 207
eq "a fork's landing on one line, our cherry-pick on the other: only the fork's line is missing" "INCOMPLETE|true|false" \
   "$(verdict 207)|$(has 'line dev not landed' "$(detail 207)")|$(has 'line registry/dev not landed' "$(detail 207)")"
_g -C "$CL" checkout -q forks; M207="$(_lands 207)"; counts "our own commit repeats the fork's trailer" 207
eq "  … and the fork's commit behind it is not asked about" "false" "$(has "$L207" "$(cat "$CALL_LOG")")"
eq "  … and neither is a landing of another card"   "false" "$(has "$L201" "$(cat "$CALL_LOG")")"
eq "  … the landing commits were"                   "true|true" "$(has "/commits/$M207/pulls" "$(cat "$CALL_LOG")")|$(has "/commits/$P207/pulls" "$(cat "$CALL_LOG")")"
# RED when: an answer is not kept (the commit before the lines forked lands 108 on both).
cc_in "$CL" --release-head "$RELHEAD" "${LINES[@]}" --line-obligation bin/line-obligation --cards 108
eq "a commit on two lines is asked about once"      "COMPLETE|1" "$(verdict 108)|$(grep -c "/commits/$C108/pulls" "$CALL_LOG")"
# unread <label> <reason> — the last run could not measure card 204.
unread() { eq "$1 ⇒ UNMEASURED, exit 6, naming it" "UNMEASURED|6|true" "$(verdict 204)|$rc|$(has "$2" "$(detail 204)")"; }
cpr "$L204" status:403; lands 204;                       unread "a refused lookup" "landing commit $L204"
cpr "$L204" status:000; lands 204;                       unread "a lookup without an answer" "transport failure"
cpr "$L204" '[]'; JQ_FAIL_ON='own: (.merge_commit_sha' lands 204; unread "an answer that cannot be read" "PRs of landing commit $L204"
# The private fork of a SECURITY ADVISORY: GitHub lists no pull request of it, only, after a release, the
# release. RED when: the title is not looked for, the merge or what it brought in is left out, the rule
# reaches past the declared lines or over our own merge commits, or a git failure reads as "none".
_g -C "$CL" checkout -q -b advisory; L208="$(_lands 208)"; L209="$(_lands 209)"
_g -C "$CL" checkout -q forks; L210="$(_lands 210)"
_g -C "$CL" merge -q --no-ff -m $'Merge commit from fork\n\nLands: card-211' advisory; L211="$(_g -C "$CL" rev-parse HEAD)"
L212="$(_lands 212)"
adv="security advisory, merge $L211"
for _prs in '[]' "[$(came 91 release "$ours")]"; do
  cpr "$L208" "$_prs"; cpr "$L211" "$_prs"; cpr "$L210" "$_prs"; cpr "$L212" "$_prs"
  withheld "an advisory fork's commit, GitHub lists ${_prs:0:12}" 208 "$L208" "$adv"
  withheld "  … the advisory's merge itself" 211 "$L211" "$adv"
  counts "  … our direct push before that merge" 210
  counts "  … our direct push after it" 212
done
cpr "$L209" "[$(came 92 "$L209" "$ours")]";              counts "our own squash, taken into the advisory's fork" 209
_g -C "$CL" merge -q --no-ff -m 'Merge commit from fork of a friend' "$(_g -C "$CL" commit-tree -p forks -m $'t\n\nLands: card-213' 'forks^{tree}')"
counts "a merge with another title" 213
# A repository that squashes gets ONE commit with the title, and with the text of the fork's commits.
L217="$(_cl $'Merge commit from fork\n\nLands: card-217')"
for _prs in '[]' "[$(came 91 release "$ours")]"; do
  cpr "$L217" "$_prs"; withheld "a SQUASHED advisory, GitHub lists ${_prs:0:12}" 217 "$L217" "security advisory, merge $L217"
done
cpr "$L217" "[$(came 94 "$L217" "$ours")]";              counts "our own squash with that title" 217
# In a UTF-8 locale, a title that ends in half a character must not hide the merge listed after it.
_g -C "$CL" checkout -q -b half; L218="$(_lands 218)"; _g -C "$CL" checkout -q forks
_g -C "$CL" merge -q --no-ff -m 'Merge commit from fork' half; _cl 'docs: half @@' >/dev/null
# Through the object, because `git commit` would repair a message that is not UTF-8.
_g -C "$CL" reset -q --hard "$(_g -C "$CL" cat-file commit HEAD | LC_ALL=C sed $'s/@@/\342/' | _g -C "$CL" hash-object -t commit -w --stdin)"
export LC_ALL=C.UTF-8; cpr "$L218" '[]'
withheld "an advisory's commit, and the commit after its merge has half a character" 218 "$L218" "security advisory, merge $(_g -C "$CL" rev-parse HEAD~1)"
unset LC_ALL
# The advisory was merged on a line's integration branch; the line asked about got its commit by hand.
_g -C "$CL" checkout -q -b by-hand "$L209"; _g -C "$CL" update-ref refs/remotes/origin/registry/dev "$L211"
by_hand() { cc_in "$CL" --release-head "$L209" --integration dev --line registry/dev:registry/main --line-obligation bin/owes --cards 208; }
by_hand; eq "the advisory merge is on another declared line only: INCOMPLETE" "INCOMPLETE|true" "$(verdict 208)|$(has "$L208 ($adv)" "$err")"
_g -C "$CL" update-ref refs/remotes/origin/registry/dev "$C0"; by_hand
eq "  … on no declared line: COMPLETE"                "COMPLETE|0|" "$(verdict 208)|$rc|$err"
# A git that fails, printing nothing, on the one call GIT_FAIL_ON is a part of.
REAL_GIT="$(command -v git)"; export REAL_GIT
cat > "$TMP/bin/git" <<'STUB'
#!/usr/bin/env bash
[ -n "${GIT_FAIL_ON:-}" ] && [[ "$*" == *"$GIT_FAIL_ON"* ]] && exit 128
exec "$REAL_GIT" "$@"
STUB
chmod +x "$TMP/bin/git"
for _call in '--format=%H%x1f%P%x1f%s' 'rev-list'; do
  GIT_FAIL_ON="$_call" lands 208
  eq "git fails at $_call: UNMEASURED, exit 6, naming it" "UNMEASURED|6|true" \
     "$(verdict 208)|$rc|$(has "security advisory's fork could not be listed" "$(detail 208)")"
done
rm "$TMP/bin/git"
# A FAST-FORWARDED release: GitHub may give the fork's squash as the release's merge commit too.
# RED when: a pull request whose own head is the commit counts as the one that made it.
ff() { jq -c --arg h "$1" '.head.sha = $h' <<<"$(came 93 "$1" "$ours")"; }
cpr "$L201" "[$(ff "$L201"),$(came 81 "$L201")]";        withheld "a fork's squash, and a release fast-forwarded to it" 201 "$L201" "#81"
cpr "$L201" "[$(ff "$L201")]";                           counts "our own direct push, and a release fast-forwarded to it" 201
cpr "$L211" "[$(ff "$L211")]";                           withheld "an advisory's merge, and a release fast-forwarded to it" 211 "$L211" "$adv"
# RED when: a commit is checked once for each of its trailer lines. Counted, not timed.
# The card number is long because L206's trailer holds a commit id: a short number can be part of that id,
# and L206 would then be checked too.
_g -C "$CL" checkout -q forks
many=""; for _i in $(seq 1 40); do many="$many"$'Lands: card-2150000000\n'; done
L215="$(_cl $'t\n\n'"$many"'Lands: card-216')"; cpr "$L215" '[]'
counts "40 equal trailer lines and a second card: the last one counts" 216
rc=0; (cd "$CL" && "${_scrub[@]}" bash -x "$CC" --release-head "$L215" --integration dev --line-obligation bin/owes --cards 2150000000) 2>"$TMP/xtrace.err" >/dev/null || rc=$?
eq "  … and the commit is checked once, not 41 times" "0|1" "$rc|$(grep -cE '^\++ ids_in ' "$TMP/xtrace.err")"
# The report has no API: it counts the fork's trailer, and its help says so.
: > "$CALL_LOG"; _g -C "$CL" update-ref refs/remotes/origin/dev "$L201"
cc_in "$CL" --owed-lines --range "$L201^..$L201" --integration dev --line-obligation bin/owes
eq "--owed-lines still counts it, without a request" "201	dev	LANDED	$L201|0|" "$out|$rc|$(cat "$CALL_LOG")"
eq "  … and --help says so"                         "true" "$(has "A FORK'S TRAILER COUNTS HERE" "$helpout")"
unset -f _g _c _cl _lands lands came withheld counts unread by_hand ff cc_in row

_summary "card-completeness-selftest"
