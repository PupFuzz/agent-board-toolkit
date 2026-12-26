#!/usr/bin/env bash
# gh-code-search-selftest.sh — deterministic, network-free checks that `bin/gh-code-search`
# reports error / partial / complete and NEVER a bare count, driven as a real process over a
# faked `gh`.
#
# WHY THIS FILE EXISTS. `GET /search/code` answers HTTP 200 with `total_count: 0` and
# `incomplete_results: true` on a private repository — for a term that certainly exists and a
# term that cannot exist alike. The zero reads as an answer to anything that does
# `--jq '.total_count'`, which is how a cross-repository claim gets made from a search that
# never ran. The tool exists to make that state impossible to consume by accident; this file
# is what asserts it stays impossible.
#
# WHY FIXTURES AND NOT THE LIVE API — the deliberate choice, stated because the obvious
# reading is that live is free here (a private repo is a standing live positive, a public repo
# a standing negative, and both were in fact run against the real endpoint while this was
# written):
#   1. ONE OF THE FOUR STATES IS UNREACHABLE LIVE. `incomplete_results: true` with a NON-ZERO
#      count has never been observed by either seat that measured this — one of them went
#      looking with five deliberately broad queries (up to 27.5M hits) and got `false` five
#      times. That is a failure to observe, not a proof of impossibility, and the tool has to
#      handle it; a live-only suite could never exercise the arm at all.
#   2. THE LIVE POSITIVE IS NOT STABLE. `incomplete_results` varies BETWEEN CALLS on one seat,
#      same token, same query — both values were measured on one query in one window. A test
#      whose expected verdict flips between runs teaches people to re-run until green, which
#      is the same error in miniature as re-running a probe until the number looks right.
#   3. THE SEARCH API IS RATE-LIMITED to a handful of requests a minute, and roughly 2 of 9
#      probe attempts on the reference seat came back a secondary-rate-limit object. In CI
#      that is a flake with a scary message, and a suite that flakes gets ignored.
#   4. CI HAS NO TOKEN THAT CAN READ AN ARBITRARY PRIVATE REPO, so the failure branch would
#      simply not be reachable there under any spelling.
# So the fixtures are the population, and they cover shapes the live endpoint cannot be asked
# to produce on demand — an unreadable envelope, a mistyped field, a secondary-rate-limit
# body, a non-zero `gh` exit carrying a body that WOULD have parsed.
#
# A LIVE LEG EXISTS ANYWAY, opt-in, at the bottom of this file (canon #9 — a synthetic test is
# not the first real exercise of a boundary). It is OFF unless `GH_CODE_SEARCH_LIVE=1`, it
# bakes in NO repository (the toolkit is vendored onto other people's hosts and may assume
# none — the caller names both repos), and when it is off it SAYS so on stderr rather than
# passing silently, because a skipped leg that reports nothing is indistinguishable from one
# that ran.
#
# THE SEEN-TO-FAIL RECORD (canon #9 — a pass is evidence only if failure was possible). Eighteen
# mutations were applied to `bin/gh-code-search`, run, and reverted byte-identically (verified by
# `cmp` against a pre-mutation copy, not by `git checkout` — the file was untracked when this was
# done, and a checkout restore would have silently deleted it). Red counts as measured:
#   17  the ERROR verdict claims `total_count=0 incomplete_results=false` instead of UNKNOWN
#   15  UNANSWERED loses its `-eq 0` test, so a flagged zero falls through to PARTIAL — the whole
#       defect restored
#   13  the ERROR wording stops branching on the `gh` rc
#    8  the readability gate loses its item-shape clause
#    6  …its `total_count` type clause · 6  …its `incomplete_results` type clause
#    6  the UNANSWERED refusal stops naming the fallback
#    3  …its `items`-is-an-array clause · 3  the withheld emitter gains an `items` key
#    3  the withheld emitter prints `items_returned=0` · 3  UNANSWERED emits the item lines
#    2  PARTIAL exits 0 · 2  `items_truncated` pinned false · 2  the whitespace-query guard removed
#    2  `--per-page` loses its range test · 2  the query stops reaching the wire
#    1  `kb_is_uint` dropped from the `--per-page` guard
#    1  a single-dash typo becomes the query again
#
# THREE OF THOSE EIGHTEEN STARTED AT **ZERO** RED. Two were defects in the TOOL and one a gap in
# THIS FILE — recorded because the useful output of the exercise was not the green run:
#   * `if [[ "$gh_rc" -ne 0 || -z "$envelope" ]]` — mutating the rc clause away changed nothing,
#     because the parse that fills `envelope` runs only when `gh` exited 0. The clause was an
#     unfalsifiable defence against a state that cannot happen; it was REMOVED from the tool
#     rather than tested (canon #6). The rc still selects the wording, where it is observable —
#     that is the 13 above.
#   * "UNANSWERED emits the item lines anyway" — the real `unanswered` body carries no item, so
#     the assertion that no item line leaks out could not fail against it. The
#     `unanswered-with-item` fixture below exists for exactly that, and it is a FIXTURE, not a
#     handled case (see its own note).
#   * the unknown-flag arm matched `--*`, so `gh-code-search -v '<query>'` took `-v` as the QUERY
#     and sent it to GitHub as a search term. The arm is now `-*` and the case below is what
#     holds it there.
#
# ⛔ EVERY `rc 141` BELOW IS A PRE-FIX MEASUREMENT AT SIGPIPE'S **DEFAULT** DISPOSITION, AND
# NONE OF THEM IS A NUMBER TO ASSERT ON (card#7175). A writer whose reader has gone renders as
# 128+13 = 141 only where SIGPIPE is at its default; where an ancestor set `SIG_IGN` — which the
# GitHub Actions runner does, and `SIG_IGN` survives `execve` into every child — nothing is
# killed: `write()` returns EPIPE and the failure surfaces as an ordinary non-zero status. So a
# test written against `141` passes locally and REDS IN CI, which is the exact propagation this
# card exists to stop. What generalises in each figure below is the EMPTY STDERR and the
# destroyed verdict, never the rc.
#
# ⚑ THE ASSERTIONS IN THIS FILE ARE DISPOSITION-INDEPENDENT, and by construction rather than by
# luck: they run the POST-fix bin, which sets `trap '' PIPE` as its first statement after `set`,
# forcing the ignored case on every host — so the 3 / 4 / 1 they pin hold under either ambient
# disposition. What that DOES cost is stated at the one leg where it bites: the lib-less
# `2>&1 | head` case near the end of this file discriminates only at SIGPIPE's default, because
# the pre-fix shape it guards ALSO answers rc 1 under `SIG_IGN` — measured, both shapes, both
# dispositions, at that leg. Two assertion labels here used to read `…, not 141`; they now name
# the property instead, because a label is a claim about the world and that one was true on only
# one of the two hosts this suite runs on.
# `tests/pipeline-free-match-selftest.sh` owns the two-rendering measurement and pins both cells.
#
# TEN MORE, for the defects an adversarial review returned before merge. Same discipline —
# applied, run, restored by COPY and verified with `cmp` against a pre-mutation snapshot. Red
# counts as measured; a harness control (an identity mutation ⇒ 0 red, `PARTIAL exits 0` ⇒ 5 red)
# ran first, because a mutation harness that cannot see red certifies every mutation below:
#   11  the readability gate loses its integer-RENDERING clause, so `0.0` and `1e2` are envelopes
#       again (the flagged-float-zero case is what turns that from cosmetic into this tool's own
#       subject: it went to PARTIAL rc 3 WITH its item line)
#    8  the `--` terminator arm removed — no query beginning with `-` is expressible at all
#    8  `--per-page` loses its base-10 normalisation: `010` compares equal to 8, so a genuinely
#       FULL page reads as a short one at rc 0 with no warning, and `08` leaks a raw
#       `[[: 08: value too great for base` before refusing
#    6  `trap '' PIPE` removed — every state answers an EMPTY stderr to a reader that stops
#       reading (rc 141 on the default-disposition host it was measured on; caveat above)
#    6  the item lines go back down a `… | jq` stdout pipeline
#    5  `_put` loses its tolerated write — the kill becomes a `set -e` death at rc 1, i.e. a
#       WRONG VERDICT rather than a crash, which is why both properties are asserted separately
#    5  the gate's "exactly one document" clause weakened to `>= 1`
#    2  the withheld object's `reason` blanked · 2  its `total_count_is_estimate` dropped
#    1  `--help` writes to stdout directly again
#
# EIGHT MORE, for a SECOND adversarial pass — whose first finding was that the pass above had
# closed the SIGPIPE class while leaving two un-audited direct writers behind it. Same
# discipline, same harness controls re-run first (identity ⇒ 0 red, `PARTIAL exits 0` ⇒ 8 red):
#   18  `trap '' PIPE` removed outright
#   12  UNANSWERED discriminates on `total_count` ALONE again, so a flagged NON-ZERO count with
#       an EMPTY item set answers `PARTIAL … items_returned=0` at rc 3 — the empty result set
#       this tool exists to withhold, wearing a count that reads as an answer
#   11  `_put_err` loses its tolerated write · 10  `_put` loses its tolerated write
#    5  the `<query> is required` refusal goes back to a raw `echo "$USAGE" >&2`, which under
#       `trap '' PIPE` RETURNS 1 on an unwritable stderr and hands that to `set -e` before `die`
#       runs: rc 1 — the RETRYABLE ERROR in this tool's own table — for a wrong command line
#    4  the flagged-zero leg dropped from the withholding union, so a flagged zero that carries
#       an item emits it again
#    2  the withheld emitter hardcodes `total_count=0` instead of the count it was handed
#    1  `trap '' PIPE` moved back below the lib source, which leaves the lib-missing refusal in
#       FRONT of it: `--help 2>&1 | head -n 0` on a lib-less copy answers an empty stderr (rc 141
#       as measured; the number is the host), in the one state where that message is the whole
#       product
#
# A NINTH STARTED AT ZERO RED, and it is recorded here rather than fixed by
# adding an assertion, because the assertion could not fail: dropping the inline
# `2>/dev/null || true` from the lib-missing refusal changes no rc. `set -e` is live inside the
# `{ }` following the final `||`, so the failed write exits with status 1 — the same 1 the
# refusal intends. The tolerance stays (see its own note at the lib-less case below); what does
# not stay is a check that would have certified it.
#
# THE LIVE LEG WAS ALSO SEEN TO FAIL, on the real endpoint against a real private repository:
# with the first mutation above in place the tool answered
# `PARTIAL total_count=0 … incomplete_results=true items_returned=0` at rc 3 and the leg went
# red. That run is what motivated the leg's current predicate — an earlier spelling tested rc 0
# alone and would have PASSED on that output, certifying the defect at a different exit code.
#
# WHAT A GREEN RUN HERE ACTUALLY PROVES — the weakest property the assertions support: that
# the tool maps a given `gh` (rc, stdout, stderr) triple to the documented (rc, stdout, stderr)
# triple, that its one request carries the query and per_page it was given, and that a CONSUMER
# which stops reading stdout cannot change any of that. It proves nothing about what the real
# `search/code` returns for any query, and nothing about the accuracy of the prose in either
# file's header. The truncating-reader legs prove it for the two readers they use (`head -n 1`
# and `head -n 0`), for one payload past the pipe buffer, and — since the second review pass —
# for the MERGED stream (`2>&1 | head`) and for an unwritable stderr reached without any pipe at
# all (`2>/dev/full`, `2>&-`). The merged stream was listed here as a way a consumer can go away
# that these legs did not cover; it is covered now, and covering it is what found the two
# un-audited direct writers, so the disclosure earned its keep.
#
# WHAT IS STILL NOT COVERED, named rather than implied: a reader killed MID-read (as opposed to
# one that never reads or stops after N lines), and a full filesystem on STDOUT. The second is
# not merely untested but deliberately unguarded — `_put`'s tolerance is untargeted, so a
# COMPLETE payload that cannot be written is lost at rc 0 with no diagnostic (measured;
# `bin/gh-code-search`'s own write-rule section states the boundary). The rc still answers
# whether the SEARCH could be stood behind, which is the property this tool sells.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"

BIN="$HERE/../bin/gh-code-search"
_need -x "$BIN"
_need -r "$HERE/../bin/_kb-board-lib.sh"

_mktmp_scratch
UB="/usr/bin:/bin"
STUB="$TMP/bin"; mkdir -p "$STUB"
cp "$HERE/_gh-code-search-stub.sh" "$STUB/gh"
chmod +x "$STUB/gh"
BODIES="$TMP/bodies"; mkdir -p "$BODIES"
OUTF="$TMP/out"; ERRF="$TMP/err"; ARGV="$TMP/argv"

# ---------------------------------------------------------------------------
# Fixture bodies. Each is a WHOLE response body, written once and named for the state it is
# meant to drive, so a case selects a shape by naming a file.
# ---------------------------------------------------------------------------

# _item <repo> <path> — one code-search item, trimmed to the three fields the tool reads.
_item() { printf '{"repository":{"full_name":"%s"},"path":"%s","html_url":"https://example.invalid/%s"}' "$1" "$2" "$2"; }

# _body <name> <total> <flag> <item…> — an envelope with N items.
_body() {
    local name="$1" total="$2" flag="$3"; shift 3
    { printf '{"total_count":%s,"incomplete_results":%s,"items":[' "$total" "$flag"
      local first=1 it
      for it in "$@"; do [[ $first -eq 1 ]] || printf ','; printf '%s' "$it"; first=0; done
      printf ']}'
    } > "$BODIES/$name.json"
}

_body complete-2   2460 false "$(_item acme/app src/A.php)" "$(_item acme/app src/B.php)"
_body complete-0   0    false
_body complete-big 80740352 false "$(_item acme/app src/A.php)"
# THE DEFECT, verbatim off the wire: this is the exact body `repo:<private> class` returned on
# the reference seat, and the byte-identical body a term that CANNOT exist returned too.
_body unanswered   0    true
_body partial-2    17   true  "$(_item acme/app src/A.php)" "$(_item acme/app src/B.php)"
# A flagged ZERO that nonetheless carries an item. GitHub has NOT been seen to produce this, and
# it exists here for a measured reason: the dispatch is on (`total_count`, `incomplete_results`)
# while `items` is an independent axis, so against the real `unanswered` body — which carries no
# item — the "no item line leaks out" assertion could not fail, and a mutation that emitted the
# items on that branch reddened NOTHING. It is a fixture, not a handled case: the tool grows no
# code for it, the branch already withholds everything, and this is what makes that observable.
_body unanswered-with-item 0 true "$(_item acme/app src/A.php)"
# THE OTHER EMPTY: a flagged NON-ZERO count with an EMPTY item set. `total -eq 0` was the sole
# discriminator, so this reached PARTIAL at rc 3 and printed `items_returned=0` — the empty
# result set the withholding doctrine forbids, wearing a count that merely looks like an answer.
# The count is an ESTIMATE the tool's own header bars from equality tests; the item set is what
# was measured. Standing: NOT observed live — same as `unanswered-with-item` — but `items` and
# `total_count` are independent axes of the envelope and the flag says this call did not finish,
# so nothing rules it out; and unlike that fixture this one changed the TOOL, because the branch
# it lands in decided whether an empty result set is printed.
_body flagged-empty-items 17 true
# A page that comes back FULL at exactly ten items — the fixture the `--per-page 010` case needs,
# because the base-8 defect was only observable where `items_returned == --per-page` decides.
_full10=(); for _i in 1 2 3 4 5 6 7 8 9 10; do _full10+=("$(_item acme/app "src/F$_i.php")"); done
_body full-10 9999 false "${_full10[@]}"
# A payload larger than the 64 KiB pipe buffer (~92 KB rendered). Nothing about the padding is
# realistic; the SIZE is the whole point — see the truncating-reader section for why a fixture
# that fits the buffer cannot exercise a write that is cut mid-flight.
_pad="$(printf 'x%.0s' $(seq 1 900))"
_big=(); for _i in $(seq 1 100); do _big+=("$(_item acme/app "src/$_pad/$_i.php")"); done
_body big-100 9999 false "${_big[@]}"

# Unreadable-at-200 shapes. Every one of these must be ERROR, never a zero.
printf '{"message":"You have exceeded a secondary rate limit","documentation_url":"https://docs.github.com/rest/overview/resources-in-the-rest-api#secondary-rate-limits"}' > "$BODIES/ratelimit.json"
printf '<html><body>502</body></html>'                                    > "$BODIES/html.json"
printf '{"incomplete_results":false,"items":[]}'                          > "$BODIES/no-total.json"
printf '{"total_count":3,"items":[]}'                                     > "$BODIES/no-flag.json"
printf '{"total_count":"3","incomplete_results":false,"items":[]}'        > "$BODIES/total-string.json"
printf '{"total_count":3,"incomplete_results":"false","items":[]}'        > "$BODIES/flag-string.json"
printf '{"total_count":3,"incomplete_results":false}'                     > "$BODIES/no-items.json"
printf '{"total_count":3,"incomplete_results":false,"items":{}}'          > "$BODIES/items-object.json"
printf '{"total_count":1,"incomplete_results":false,"items":[{"repository":{"full_name":"acme/app"}}]}' > "$BODIES/item-no-path.json"
printf '{"total_count":1,"incomplete_results":false,"items":[{"path":"src/A.php"}]}'                    > "$BODIES/item-no-repo.json"
printf '{"total_count":1,"incomplete_results":false,'                     > "$BODIES/truncated.json"
printf '[]'                                                               > "$BODIES/array.json"
: > "$BODIES/empty.json"
# A count that is a NUMBER to jq but not an integer to bash. `type == "number"` is true for both,
# which is how they reached an arithmetic test.
printf '{"total_count":0.0,"incomplete_results":false,"items":[]}'        > "$BODIES/total-float.json"
printf '{"total_count":1e2,"incomplete_results":false,"items":[]}'        > "$BODIES/total-exponent.json"
# TWO concatenated documents. `jq` reads a document STREAM, so the gate emitted two lines and the
# `read -r` below consumed only the first — the flagged zero in the second was discarded and the
# run reported COMPLETE rc 0. Not producible by a non-`--paginate` `gh api` call: a hole in the
# gate, closed as one, not a live defect.
printf '{"total_count":5,"incomplete_results":false,"items":[]}\n{"total_count":0,"incomplete_results":true,"items":[]}' > "$BODIES/two-docs.json"
# THE FLAGGED FLOAT ZERO — the shape that made the non-integer count a correctness defect and not
# a cosmetic one: it carried `incomplete_results: true`, i.e. this tool's own subject.
printf '{"total_count":0.0,"incomplete_results":true,"items":[%s]}' "$(_item acme/app src/A.php)" > "$BODIES/float-zero-flagged.json"

# ---------------------------------------------------------------------------
# Harness. Every case names the (rc, stdout, stderr) the fake `gh` presents; the tool's own
# (RC, OUT, ERR) come back in globals.
# ---------------------------------------------------------------------------
GRC=0; GERR=""; BODY=""

# run <tool-args…> — drive the bin as a process with the current fixture selection.
run() {
    RC=0
    : > "$ARGV"
    env PATH="$STUB:$UB" GCS_BODY="$BODY" GCS_RC="$GRC" GCS_STDERR="$GERR" GCS_ARGV="$ARGV" \
        "$BIN" "$@" >"$OUTF" 2>"$ERRF" || RC=$?
    OUT="$(cat "$OUTF")"; ERR="$(cat "$ERRF")"
}

# run_piped <reader…> -- <tool-args…> — drive the bin with its stdout attached to a reader that
# STOPS READING, and recover the TOOL's own exit status.
#
# THE STATUS HAS TO COME OUT OF A FILE. `$?` after `tool | head` is HEAD's status, which is 0 in
# every case below and would certify nothing at all — the assertions would pass against a tool
# killed by SIGPIPE. It is captured inside the pipeline's left subshell by a `|| irc=$?`, which
# also stops `set -e` from ending that subshell before the capture runs; the write that records
# it goes to a FILE, so it cannot itself be lost to the closed pipe.
RCF="$TMP/piped-rc"
run_piped() {
    local reader=()
    while [[ "${1:-}" != "--" ]]; do reader+=("$1"); shift; done
    shift
    : > "$ARGV"; : > "$RCF"
    { local irc=0
      env PATH="$STUB:$UB" GCS_BODY="$BODY" GCS_RC="$GRC" GCS_STDERR="$GERR" GCS_ARGV="$ARGV" \
          "$BIN" "$@" 2>"$ERRF" || irc=$?
      printf '%s' "$irc" > "$RCF"
    } | "${reader[@]}" >"$OUTF" 2>/dev/null || true
    RC="$(cat "$RCF")"; OUT="$(cat "$OUTF")"; ERR="$(cat "$ERRF")"
}

# run_merged <reader…> -- <tool-args…> — the same, with stderr MERGED into the pipe (`2>&1 |`)
# instead of captured to a file.
#
# WHY IT IS A SECOND HARNESS AND NOT A FLAG ON THE FIRST. `run_piped` sends stderr to a FILE, so
# only the STDOUT writer ever meets the closed pipe; the refusal is written to a file that always
# accepts it, and a writer that cannot fail cannot be shown to survive failing.
# `2>&1 | head` is the invocation a caller reaches for precisely when they want the refusal and
# the verdict line together — this file's own header advertises both — and it puts EVERY write
# in the tool behind the dead reader, including the ones that run before `_put_err` exists. No
# ERR is set: there is nowhere for it to go, which is the point of the shape.
run_merged() {
    local reader=()
    while [[ "${1:-}" != "--" ]]; do reader+=("$1"); shift; done
    shift
    : > "$ARGV"; : > "$RCF"
    { local irc=0
      env PATH="$STUB:$UB" GCS_BODY="$BODY" GCS_RC="$GRC" GCS_STDERR="$GERR" GCS_ARGV="$ARGV" \
          "$BIN" "$@" 2>&1 || irc=$?
      printf '%s' "$irc" > "$RCF"
    } | "${reader[@]}" >"$OUTF" 2>/dev/null || true
    RC="$(cat "$RCF")"; OUT="$(cat "$OUTF")"; ERR=""
}

# case_body <name> — select a 200-with-this-body fixture.
case_body() { BODY="$BODIES/$1.json"; GRC=0; GERR=""; }

# _lines <text> — line count that reports 0 for the empty string (`wc -l` on "" is 0 too, but
# a here-string appends a newline and would report 1).
_lines() { [[ -z "$1" ]] && { echo 0; return; }; printf '%s\n' "$1" | wc -l | tr -d ' '; }

# _verdict <text> — the first stdout line, which is the verdict line in every state.
_verdict() { printf '%s\n' "$1" | head -n 1; }

Q='repo:acme/app class'

# ---------------------------------------------------------------------------
# CONTROL FIRST — the harness can produce a PASS and a FAIL, and the stub is really being
# reached. Every "must refuse" assertion below is an assertion about a non-zero rc, and a stub
# that was never invoked (a stale PATH, a tool that dies before the call) would make many of
# them pass for the wrong reason.
# ---------------------------------------------------------------------------
echo "== control — the stub is on PATH and is actually the thing being called =="
case_body complete-2
run "$Q"
eq "a well-formed COMPLETE body exits 0"            "0"    "$RC"
eq "…and the stub recorded an invocation"           "true" "$([ -s "$ARGV" ] && echo true || echo false)"
eq "…and the tool did NOT reach a real gh"          "true" "$(has 'search/code' "$(cat "$ARGV")")"
# The negative half: an invocation the stub does not recognize must be fatal, so a future
# rewrite that calls `gh` some other way cannot pass by being silently answered.
eq "the stub refuses an invocation it does not recognize" "2" \
   "$(env PATH="$STUB:$UB" gh repo list >/dev/null 2>&1; echo $?)"

# ---------------------------------------------------------------------------
echo "== COMPLETE (rc 0) — an answer GitHub did not flag =="
case_body complete-2
run "$Q"
eq "rc 0"                                        "0"    "$RC"
eq "verdict line says COMPLETE"                  "true" "$(has 'COMPLETE' "$(_verdict "$OUT")")"
eq "…carries the count"                          "true" "$(has 'total_count=2460' "$(_verdict "$OUT")")"
eq "…carries the flag ON THE SAME LINE"          "true" "$(has 'incomplete_results=false' "$(_verdict "$OUT")")"
eq "…tags the count an ESTIMATE"                 "true" "$(has '(ESTIMATE)' "$(_verdict "$OUT")")"
eq "…names the exact half of the answer"         "true" "$(has 'items_returned=2' "$(_verdict "$OUT")")"
eq "…echoes the query"                           "true" "$(has "query=$Q" "$(_verdict "$OUT")")"
eq "one verdict line + one line per item"        "3"    "$(_lines "$OUT")"
eq "an item line carries repo and path"          "true" "$(has "acme/app$(printf '\t')src/A.php" "$OUT")"
eq "a short page is not reported truncated"      "true" "$(has 'items_truncated=false' "$OUT")"
eq "nothing is written to stderr on a clean run" "0"    "$(_lines "$ERR")"

# ⛔ THE REFUTED MODULUS, asserted as behaviour rather than as a comment. 2460 is not divisible
# by 8 and IS a real stable code-search answer (measured, in a window that also returned 4472).
# A tool that had encoded "every total_count is divisible by 8" would have to reject, round or
# flag this; it passes through byte-identically.
eq "a count that is NOT divisible by 8 passes through verbatim" "true" "$(has 'total_count=2460 ' "$OUT")"
case_body complete-big
run "$Q"
eq "a coarse 8-figure count also passes through verbatim" "true" "$(has 'total_count=80740352 ' "$OUT")"
eq "…still tagged an ESTIMATE"                            "true" "$(has '(ESTIMATE)' "$OUT")"

# A GENUINE no-match. This is the one zero the tool is allowed to report, and it must stay
# reportable — a guard that refused every zero would be unusable and would get routed around.
case_body complete-0
run "$Q"
eq "an UNFLAGGED zero is a real answer: rc 0"     "0"    "$RC"
eq "…reported as COMPLETE"                        "true" "$(has 'COMPLETE' "$OUT")"
eq "…with the count and the flag together"        "true" "$(has 'total_count=0 (ESTIMATE) incomplete_results=false' "$OUT")"
eq "…and no item lines"                           "1"    "$(_lines "$OUT")"

# ---------------------------------------------------------------------------
echo "== UNANSWERED (rc 4) — the defect: a flagged ZERO is not \"no matches\" =="
case_body unanswered
run "$Q"
eq "rc 4"                                          "4"     "$RC"
eq "verdict says UNANSWERED"                       "true"  "$(has 'UNANSWERED' "$OUT")"
eq "…the count and the flag are on that one line"  "true"  "$(has 'total_count=0 (ESTIMATE) incomplete_results=true' "$OUT")"
eq "…and it says the results are WITHHELD"         "true"  "$(has 'results=WITHHELD' "$OUT")"
# THE CENTRAL INVARIANT: no empty result set, in any spelling. Not an empty stdout, not an
# `items_returned=0`, not an item line.
eq "stdout carries the verdict and NOTHING else"   "1"     "$(_lines "$OUT")"
eq "stdout never says items_returned=0"            "false" "$(has 'items_returned' "$OUT")"
eq "stderr refuses the zero in words"              "true"  "$(has 'That zero is NOT "no matches"' "$ERR")"
eq "stderr names the git/trees fallback"           "true"  "$(has 'git/trees/<ref>?recursive=1' "$ERR")"
eq "stderr names the contents fallback"            "true"  "$(has '/contents/<path>' "$ERR")"
eq "…with the repo resolved out of the query"      "true"  "$(has 'repos/acme/app/git/trees' "$ERR")"
# ⛔ NO STABILITY HEURISTIC — measured, not grepped. The confounded "a `false` flag comes with a
# stable count" hypothesis would be implemented as a re-run; exactly one request is issued, so
# there is no retry loop to have encoded it in.
eq "exactly ONE gh invocation — no retry loop"     "true"  "$(has 'search/code' "$(cat "$ARGV")")"
eq "…and that invocation carried one q="           "1"     "$(grep -c "^q=$Q\$" "$ARGV")"

case_body unanswered-with-item
run "$Q"
eq "a flagged zero carrying an item is STILL fatal"  "4"     "$RC"
eq "…and the item does NOT leak out"                 "1"     "$(_lines "$OUT")"
eq "…nor its path"                                   "false" "$(has 'src/A.php' "$OUT")"
run --format json "$Q"
eq "…nor through --format json"                      "false" "$(printf '%s' "$OUT" | jq -r 'has("items")')"

# THE OTHER HALF OF "NOTHING TO STAND ON": a flagged NON-ZERO count with an EMPTY item set. The
# count was the sole discriminator, so this answered `PARTIAL … items_returned=0` at rc 3 —
# the empty result set the withholding doctrine forbids, printed under a count that reads as an
# answer. The count is an ESTIMATE this tool's header bars from equality tests, so it cannot be
# the thing that certifies results exist; the item set is what was measured.
case_body flagged-empty-items
run "$Q"
eq "a flagged NON-ZERO count with NO items is fatal"  "4"     "$RC"
eq "…UNANSWERED, never PARTIAL"                       "false" "$(has 'PARTIAL' "$OUT")"
eq "…and it says UNANSWERED"                          "true"  "$(has 'UNANSWERED' "$OUT")"
eq "…the count still rides beside its flag"           "true"  "$(has 'total_count=17 (ESTIMATE) incomplete_results=true' "$OUT")"
eq "…results are WITHHELD"                            "true"  "$(has 'results=WITHHELD' "$OUT")"
# The invariant this state broke: an empty result set, in any spelling.
eq "…and NO items_returned=0 is emitted"              "false" "$(has 'items_returned' "$OUT")"
eq "…stdout is the verdict line and nothing else"     "1"     "$(_lines "$OUT")"
eq "stderr refuses the empty set in words"            "true"  "$(has 'That empty item set is NOT "no matches"' "$ERR")"
eq "…and says the count is an estimate, not a result" "true"  "$(has 'total_count=17 is an ESTIMATE, not a result set' "$ERR")"
eq "…and names the fallback here too"                 "true"  "$(has 'git/trees/<ref>?recursive=1' "$ERR")"
run --format json "$Q"
eq "…json rc 4"                                       "4"          "$RC"
eq "…json state"                                      "UNANSWERED" "$(printf '%s' "$OUT" | jq -r .state)"
eq "…json carries no items key"                       "false"      "$(printf '%s' "$OUT" | jq -r 'has("items")')"
eq "…nor an items_returned"                           "false"      "$(printf '%s' "$OUT" | jq -r 'has("items_returned")')"
eq "…and keeps the non-zero count, not a fabricated 0" "17"        "$(printf '%s' "$OUT" | jq -r .total_count)"
eq "…with a reason naming the empty item set"         "true"       "$(printf '%s' "$OUT" | jq -r '.reason | test("returned no items")')"
# THE CONTROL FOR THE UNION: widening the withholding must not have swallowed PARTIAL, which is
# the state that exists so a flagged answer with real matches stays usable. Same flag, same
# count, two items — still rc 3, still emitting them.
case_body partial-2
run "$Q"
eq "a flagged count WITH items is still PARTIAL rc 3" "3"     "$RC"
eq "…and its items are still emitted"                 "3"     "$(_lines "$OUT")"

# A query with no `repo:` qualifier still gets a recipe, with placeholders and a note saying so
# — never a silent omission of the way through. Back on the flagged-zero body: the two cases
# above moved the selection, and this case's whole point is the rc-4 refusal.
case_body unanswered
run 'org:acme HTTP 409'
eq "an org-wide query still refuses at rc 4"       "4"     "$RC"
eq "…and still names the fallback"                 "true"  "$(has 'git/trees/<ref>?recursive=1' "$ERR")"
eq "…with placeholders, since no repo is named"    "true"  "$(has 'repos/<owner>/<repo>/git/trees' "$ERR")"
eq "…and says why they are placeholders"           "true"  "$(has 'names no single `repo:`' "$ERR")"

# ---------------------------------------------------------------------------
echo "== PARTIAL (rc 3) — flagged but NON-ZERO: loud, and still usable =="
# Never observed live by either seat that measured this endpoint; reachable only here. A
# blanket fatal was rejected because it collapses "could not answer" into "answered partially",
# so this arm's whole point is that the items survive while the COUNT does not.
case_body partial-2
run "$Q"
eq "rc 3 — not 0, and not the fatal 4"        "3"    "$RC"
eq "verdict says PARTIAL"                     "true" "$(has 'PARTIAL' "$OUT")"
eq "…count and flag together"                 "true" "$(has 'total_count=17 (ESTIMATE) incomplete_results=true' "$OUT")"
eq "the items ARE emitted — this is usable"   "3"    "$(_lines "$OUT")"
eq "…and they are the real matches"           "true" "$(has "acme/app$(printf '\t')src/B.php" "$OUT")"
eq "stderr says the count is not authoritative" "true" "$(has 'COUNT is not authoritative' "$ERR")"
eq "stderr names the fallback here too"       "true" "$(has 'git/trees/<ref>?recursive=1' "$ERR")"

# ---------------------------------------------------------------------------
echo "== ERROR (rc 1) — the third state: an unreadable response is not an empty one =="
# THE CRISP CONTROL for "gate on the command's rc, never on the output's shape": the body here
# is the SAME one that produces COMPLETE above. Only `gh`'s exit status differs.
BODY="$BODIES/complete-2.json"; GRC=1; GERR='gh: ERROR_TYPE_QUERY_PARSING_FATAL unable to parse query! (HTTP 422)'
run "$Q"
eq "a non-zero gh exit is ERROR even with a parseable body" "1" "$RC"
eq "…the verdict does NOT claim a count"      "true"  "$(has 'total_count=UNKNOWN' "$OUT")"
eq "…nor a flag"                              "true"  "$(has 'incomplete_results=UNKNOWN' "$OUT")"
eq "…results WITHHELD"                        "true"  "$(has 'results=WITHHELD' "$OUT")"
eq "…and NO item line leaks through"          "1"     "$(_lines "$OUT")"
eq "…the count from the body never appears"   "false" "$(has '2460' "$OUT")"
eq "stderr quotes what gh said"               "true"  "$(has 'ERROR_TYPE_QUERY_PARSING_FATAL' "$ERR")"
eq "stderr forbids the no-matches reading"    "true"  "$(has 'Do NOT read this as "no matches"' "$ERR")"
eq "stderr names the fallback"                "true"  "$(has 'git/trees/<ref>?recursive=1' "$ERR")"

# Every 200-with-an-unreadable-body shape. The list is the tool's readability gate read as a
# population — one case per clause of it, plus the two live shapes (a secondary-rate-limit
# object and an HTML error page) that motivated the gate in the first place.
echo "-- 200 bodies that must be ERROR, never a zero --"
for shape in ratelimit html no-total no-flag total-string flag-string no-items items-object \
             item-no-path item-no-repo truncated array empty \
             total-float total-exponent two-docs; do
    case_body "$shape"
    run "$Q"
    eq "200 + $shape → rc 1"                   "1"     "$RC"
    eq "200 + $shape → no count claimed"       "true"  "$(has 'total_count=UNKNOWN' "$OUT")"
    eq "200 + $shape → no item line"           "1"     "$(_lines "$OUT")"
    eq "200 + $shape → not read as zero"       "true"  "$(has 'unreadable response is not an empty one' "$ERR")"
done

# The two shapes above that are NOT merely unreadable — each was a wrong ANSWER, not a fault.
#
# A count that is a number to jq and not an integer to bash. `0.0` carrying
# `incomplete_results: true` is this tool's own subject wearing a float: the gate admitted it,
# `[[ 0.0 -eq 0 ]]` faulted with a raw `line 265: [[: 0.0: syntax error` on stderr, and the
# FLAGGED ZERO fell through to PARTIAL rc 3 with its item line emitted.
case_body float-zero-flagged
run "$Q"
eq "a FLAGGED 0.0 is never reported as PARTIAL"   "false" "$(has 'PARTIAL' "$OUT")"
eq "…it is ERROR, at rc 1"                        "1"     "$RC"
eq "…no item line is emitted"                     "1"     "$(_lines "$OUT")"
eq "…nor its path"                                "false" "$(has 'src/A.php' "$OUT")"
eq "…and no raw bash arithmetic fault leaks out"  "false" "$(has 'syntax error' "$ERR")"

# Two concatenated documents: the SECOND carried the flagged zero and was silently dropped,
# leaving a confident `COMPLETE … total_count=5` at rc 0 off a body this tool cannot read.
case_body two-docs
run "$Q"
eq "a two-document body is never COMPLETE"        "false" "$(has 'COMPLETE' "$OUT")"
eq "…and the first document's count is not claimed" "false" "$(has 'total_count=5' "$OUT")"

# ---------------------------------------------------------------------------
echo "== --format json — the same four states, and the same withholding =="
case_body complete-2
run --format json "$Q"
eq "COMPLETE json rc 0"                       "0"          "$RC"
eq "…state"                                   "COMPLETE"   "$(printf '%s' "$OUT" | jq -r .state)"
eq "…count"                                   "2460"       "$(printf '%s' "$OUT" | jq -r .total_count)"
eq "…flag is in the SAME object"              "false"      "$(printf '%s' "$OUT" | jq -r .incomplete_results)"
eq "…and the count is labelled an estimate"   "true"       "$(printf '%s' "$OUT" | jq -r .total_count_is_estimate)"
eq "…items carry repository and path"         "src/A.php"  "$(printf '%s' "$OUT" | jq -r '.items[0].path')"
eq "…one object, one line"                    "1"          "$(_lines "$OUT")"

case_body unanswered
run --format json "$Q"
eq "UNANSWERED json rc 4"                     "4"           "$RC"
eq "…state"                                   "UNANSWERED"  "$(printf '%s' "$OUT" | jq -r .state)"
# `has_key`, not `.items == null`: a JSON consumer doing `.items | length` gets 0 from a null
# just as it does from `[]`, so the key has to be ABSENT for the withholding to be legible.
eq "…the object carries NO items key at all"  "false"       "$(printf '%s' "$OUT" | jq -r 'has("items")')"
eq "…nor an items_returned"                   "false"       "$(printf '%s' "$OUT" | jq -r 'has("items_returned")')"
eq "…it says results are WITHHELD"            "WITHHELD"    "$(printf '%s' "$OUT" | jq -r .results)"
eq "…the zero is still shown"                 "0"           "$(printf '%s' "$OUT" | jq -r .total_count)"
eq "…beside its flag, in the same object"     "true"        "$(printf '%s' "$OUT" | jq -r .incomplete_results)"
# The two fields the withheld object emits that nothing asserted on. Blanking `reason` and
# dropping `total_count_is_estimate` were both mutated and both reddened NOTHING, so the stated
# "every printed count is tagged ESTIMATE" invariant rested on nothing at all in this format.
eq "…and it says WHY it withheld"             "true"        "$(printf '%s' "$OUT" | jq -r '.reason | test("flagged this search incomplete and returned a count of zero")')"
eq "…and the count carries its ESTIMATE tag"  "true"        "$(printf '%s' "$OUT" | jq -r .total_count_is_estimate)"

case_body partial-2
run --format json "$Q"
eq "PARTIAL json rc 3"                        "3"           "$RC"
eq "…state"                                   "PARTIAL"     "$(printf '%s' "$OUT" | jq -r .state)"
eq "…items survive"                           "2"           "$(printf '%s' "$OUT" | jq -r '.items | length')"
eq "…flag rides with them"                    "true"        "$(printf '%s' "$OUT" | jq -r .incomplete_results)"

BODY="$BODIES/ratelimit.json"; GRC=0; GERR=""
run --format json "$Q"
eq "ERROR json rc 1"                          "1"           "$RC"
eq "…state"                                   "ERROR"       "$(printf '%s' "$OUT" | jq -r .state)"
eq "…count is null, never 0"                  "null"        "$(printf '%s' "$OUT" | jq -r .total_count)"
eq "…flag is null, never false"               "null"        "$(printf '%s' "$OUT" | jq -r .incomplete_results)"
eq "…no items key"                            "false"       "$(printf '%s' "$OUT" | jq -r 'has("items")')"
eq "…the reason names the unreadable body"    "true"        "$(printf '%s' "$OUT" | jq -r '.reason | test("not a readable code-search envelope")')"
eq "…and the ESTIMATE tag rides here too"     "true"        "$(printf '%s' "$OUT" | jq -r .total_count_is_estimate)"

# ---------------------------------------------------------------------------
echo "== the wire — what was actually sent =="
case_body complete-2
run --per-page 7 "$Q"
argv="$(cat "$ARGV")"
eq "GET is explicit"                          "true" "$(has '--method' "$argv")"
eq "…the path is search/code"                 "1"    "$(grep -c '^search/code$' "$ARGV")"
eq "…the query rides verbatim in q="          "1"    "$(grep -c "^q=$Q\$" "$ARGV")"
eq "…per_page is what was asked for"          "1"    "$(grep -c '^per_page=7$' "$ARGV")"
eq "…and the default is the endpoint maximum" "1"    "$(run "$Q"; grep -c '^per_page=100$' "$ARGV")"

# items_truncated errs toward "there is more": a page that comes back FULL cannot be known to
# be the whole set, so it is flagged even though total_count would suggest otherwise.
run --per-page 2 "$Q"
eq "a FULL page is reported truncated"        "true" "$(has 'items_truncated=true' "$OUT")"
eq "…and says so on stderr as well"           "true" "$(has 'came back FULL' "$ERR")"
run --per-page 3 "$Q"
eq "a page short of --per-page is not"        "true" "$(has 'items_truncated=false' "$OUT")"
eq "…and stays quiet on stderr"               "0"    "$(_lines "$ERR")"

# ---------------------------------------------------------------------------
echo "== a reader that stops reading must not be able to destroy the verdict =="
# `gh-code-search … | head -1` is the invocation this tool's OWN header invites ("One verdict
# line on stdout in every state, then one line per matched file"), and it used to kill the tool
# mid-emit. Measured on the pre-fix bin against this same stub, flagged 30-item page, SIGPIPE at
# its DEFAULT — the stderr column is the durable half, the rc is that host's rendering:
#     direct      rc=3   31 stdout lines, 679 bytes of stderr
#     | head -1   rc=141 0 bytes of stderr
# Both halves of the contract — the exit code AND the loud refusal — destroyed by the CONSUMER,
# with nothing anywhere saying so. That is worse than having no guard, because it looks like it
# worked; `set -euo pipefail` plus a stdout write standing in front of the verdict-carrying
# `exit` is all it took.
case_body partial-2
run_piped head -n 1 -- "$Q"
eq "PARTIAL through \`head -1\`: rc is the VERDICT 3, not a destroyed one" "3" "$RC"
eq "…and the refusal still reached stderr"           "true" "$(has 'COUNT is not authoritative' "$ERR")"
eq "…and the reader did receive the verdict line"    "true" "$(has 'PARTIAL' "$OUT")"

# A reader that reads NOTHING AT ALL is the harder case and the one that reds EVERY state: the
# tool must fork `gh` and `jq` before its first write, while `head -n 0` exits before its first
# read, so the reader is provably gone by the time the write happens. Pre-fix this was an EMPTY
# stderr in every state below, `--help` included (rc 141 on the default-disposition host it was
# measured on).
run_piped head -n 0 -- "$Q"
eq "PARTIAL through a reader that never reads: rc 3" "3"    "$RC"
eq "…stderr intact"                                  "true" "$(has 'COUNT is not authoritative' "$ERR")"
run_piped head -n 0 -- --format json "$Q"
eq "…and the same under --format json"               "3"    "$RC"

case_body unanswered
run_piped head -n 0 -- "$Q"
eq "UNANSWERED through such a reader: rc 4"          "4"    "$RC"
eq "…and the zero is still refused in words"         "true" "$(has 'That zero is NOT "no matches"' "$ERR")"

BODY="$BODIES/ratelimit.json"; GRC=0; GERR=""
run_piped head -n 0 -- "$Q"
eq "ERROR through such a reader: rc 1"               "1"    "$RC"
eq "…and the no-matches reading is still forbidden"  "true" "$(has 'Do NOT read this as "no matches"' "$ERR")"

# The cases above cannot show the WRITE surviving being cut mid-flight: their whole payload fits
# the 64 KiB pipe buffer, so it completes before the reader is ever missed. This page renders to
# ~92 KB, so the writer MUST block, and therefore MUST meet the closed pipe.
case_body big-100
run_piped head -n 1 -- "$Q"
eq "a payload past the pipe buffer, cut mid-write: rc 0" "0"    "$RC"
eq "…and the FULL-page warning still reached stderr"     "true" "$(has 'came back FULL' "$ERR")"

# --help is on the same rule: a terminal exit path with a stdout write standing in front of it.
run_piped head -n 0 -- --help
eq "--help through a reader that never reads: rc 0"      "0"    "$RC"

# ---------------------------------------------------------------------------
# THE MERGED STREAM — `2>&1 | head`, where the refusal meets the closed pipe TOO.
#
# The legs above route stderr to a file, so they exercise one writer. This section is the other
# half of the population, and it is not a theoretical reader: `gh-code-search $QUERY 2>&1 | head`
# with `QUERY` unset is the unexpanded-variable shape the usage refusals exist for. Measured
# before this section existed, on this same stub:
#     no query   2>&1 | head -n 0   rc 1   (direct: 2)
#     bare --    2>&1 | head -n 0   rc 1   (direct: 2)
# rc 1 is ERROR in this tool's own table — the RETRYABLE one — for a command line that is wrong
# and will never clear on retry. Cause: a raw `echo "$USAGE" >&2` as the last command of an `||`
# list. With `trap '' PIPE` in force an unwritable stderr makes it RETURN 1 instead of dying, and
# `set -e` took that status before `die` could set the real one. Every state is covered here
# because the fix is one shared writer and a mutation to it must red more than one case.
case_body partial-2
run_merged head -n 0 -- "$Q"
eq "PARTIAL, stderr merged into a dead reader: rc 3"     "3"    "$RC"
run_merged head -n 1 -- "$Q"
eq "…and through \`2>&1 | head -1\`"                     "3"    "$RC"
case_body unanswered
run_merged head -n 0 -- "$Q"
eq "UNANSWERED, merged: rc 4"                            "4"    "$RC"
BODY="$BODIES/ratelimit.json"; GRC=0; GERR=""
run_merged head -n 0 -- "$Q"
eq "ERROR, merged: rc 1"                                 "1"    "$RC"
case_body complete-2
run_merged head -n 0 -- "$Q"
eq "COMPLETE, merged: rc 0"                              "0"    "$RC"
run_merged head -n 0 -- --help
eq "--help, merged: rc 0"                                "0"    "$RC"
# The usage refusals, which is where the merged stream actually bit. rc 2, never the retryable 1.
run_merged head -n 0 --
eq "no query at all, merged: rc 2 — not the retryable 1" "2"    "$RC"
run_merged head -n 0 -- --
eq "a bare '--', merged: rc 2"                           "2"    "$RC"
run_merged head -n 0 -- --bogus "$Q"
eq "an unknown flag, merged: rc 2"                       "2"    "$RC"
run_merged head -n 0 -- --per-page 0 "$Q"
eq "an out-of-range --per-page, merged: rc 2"            "2"    "$RC"
# Past the pipe buffer, so the write is cut mid-flight on the merged stream too.
case_body big-100
run_merged head -n 1 -- "$Q"
eq "a payload past the pipe buffer, merged: rc 0"        "0"    "$RC"

# STDERR UNWRITABLE WITHOUT A PIPE AT ALL — the same failing-write shape reached by a full
# filesystem or a closed fd rather than by a dead reader, which is what shows the defect was in
# the WRITE, not in SIGPIPE. `--bogus` is the control: it already routed through the tolerated
# writer and answered 2 throughout, so a green here is not "both are broken the same way".
eq "premise: /dev/full exists"                     "true" "$([ -c /dev/full ] && echo true || echo false)"
eq "premise: a write to /dev/full really fails"    "1"    "$( (printf x >/dev/full) 2>/dev/null; echo $?)"
_rc_stderr() {
    local redir="$1"; shift
    local rc=0
    if [[ "$redir" == full ]]; then
        env PATH="$STUB:$UB" GCS_BODY="$BODY" GCS_RC="$GRC" GCS_STDERR="$GERR" GCS_ARGV="$ARGV" \
            "$BIN" "$@" >/dev/null 2>/dev/full || rc=$?
    else
        env PATH="$STUB:$UB" GCS_BODY="$BODY" GCS_RC="$GRC" GCS_STDERR="$GERR" GCS_ARGV="$ARGV" \
            "$BIN" "$@" >/dev/null 2>&- || rc=$?
    fi
    printf '%s' "$rc"
}
case_body complete-2
eq "no query, stderr on a full filesystem: rc 2"   "2" "$(_rc_stderr full)"
eq "no query, stderr CLOSED outright: rc 2"        "2" "$(_rc_stderr closed)"
eq "a bare '--', stderr full: rc 2"                "2" "$(_rc_stderr full --)"
eq "control: --bogus, stderr full: rc 2"           "2" "$(_rc_stderr full --bogus "$Q")"
# A SUCCESSFUL run that also writes to stderr — `--per-page 2` over a 2-item body is the FULL-page
# warning, i.e. the one rc-0 state with a stderr write in front of the final `exit`. An
# unwritable stderr must not convert a search that ran fine into this tool's ERROR code.
eq "a rc-0 answer whose stderr warning cannot be written stays 0" "0" "$(_rc_stderr full --per-page 2 "$Q")"

# ---------------------------------------------------------------------------
echo "== the writer census the bin's header publishes can actually see fd 1 =="
# THE HEADER TELLS A MAINTAINER TO RUN A COMMAND; this is the leg that keeps that command honest,
# and it exists because the first spelling of it was NOT. It was
# `grep -nE '(echo|printf).*>&2|^_put'` — `>&2` required in the first alternative, the two names
# in the second — so NO fd-1 write could appear in it, while the prose beside it claimed the
# anchors were "exactly the boundary that matters: what reaches fd 1 or fd 2 directly". A
# top-level `printf` planted between the flag parsing and the request produced ZERO census hits
# and collapsed every state to rc 1 through `| head -n 0`. The assertions above catch that
# mutation (70+ of them red); the rule a maintainer is told to APPLY did not, and that is the
# gap this leg closes.
#
# The command is EXTRACTED from the header rather than restated here, for the same reason
# `tests/lib-set-derivation-selftest.sh` extracts the lib-set derivation from its surfaces: a
# copy of it in this file is a second thing that can drift, and it would then be this file
# asserting about itself.
CENSUS_CMD="$(sed -n "s|^#[[:space:]]*\(grep -nE '.*' bin/gh-code-search\)$|\1|p" "$BIN")"
eq "the header publishes exactly one census command" "1" \
   "$(printf '%s' "$CENSUS_CMD" | grep -c . || true)"
CENSUS_PAT="$(printf '%s' "$CENSUS_CMD" | sed -E "s/^grep -nE '//; s/' bin\/gh-code-search\$//")"
eq "…and a pattern was extracted from it" "true" \
   "$([ -n "$CENSUS_PAT" ] && echo true || echo false)"

# The fixture is the planted writer in its two load-bearing spellings — at top level (fd 1, the
# spelling the old pattern was blind to) and via an explicit fd-2 redirect — beside two lines
# that must NOT be reported as new writers by a pattern that has merely been widened to match
# everything: an ordinary command, and an indented `_put_err` CALL.
cat > "$TMP/census-fixture.sh" <<'FIXTURE'
printf '%s\n' "planted: a top-level fd-1 writer"
echo "planted: an fd-2 writer" >&2
gh_out="$(gh api --method GET search/code -f "q=$QUERY")"
    _put_err "$msg"
FIXTURE
CENSUS_HITS="$(grep -nE "$CENSUS_PAT" "$TMP/census-fixture.sh" || true)"
eq "the published census REPORTS a planted fd-1 writer"  "true" "$(has 'planted: a top-level fd-1 writer' "$CENSUS_HITS")"
eq "…and a planted fd-2 writer"                          "true" "$(has 'planted: an fd-2 writer' "$CENSUS_HITS")"
# The other half of the pair, so the leg cannot pass by reporting everything.
eq "…and does NOT report an ordinary command"            "false" "$(has 'search/code' "$CENSUS_HITS")"
eq "…nor an indented call to the tolerated writer"       "false" "$(has '_put_err "$msg"' "$CENSUS_HITS")"

# THE CONTROL, pinned to the failure it guards rather than to "can this loop fail": the exact
# pattern that shipped. It parses, it runs, it exits 0 — and it reports NOTHING of fd 1, so a
# maintainer applying it concludes the file has no new direct writer when it has one.
OLD_PAT='(echo|printf).*>&2|^_put'
OLD_HITS="$(grep -nE "$OLD_PAT" "$TMP/census-fixture.sh" || true)"
eq "control: the shipped pattern MISSES the fd-1 writer" "false" "$(has 'planted: a top-level fd-1 writer' "$OLD_HITS")"
eq "control: …while still seeing the fd-2 one"           "true"  "$(has 'planted: an fd-2 writer' "$OLD_HITS")"
eq "control: …so it is not the pattern the header now publishes" "false" \
   "$([ "$CENSUS_PAT" == "$OLD_PAT" ] && echo true || echo false)"

# ---------------------------------------------------------------------------
echo "== usage refusals (rc 2) — and the ONE that is rc 1 =="
case_body complete-2
_usage_rc() { run "$@"; printf '%s' "$RC"; }
eq "no query at all"                    "2" "$(_usage_rc)"
eq "an empty query"                     "2" "$(_usage_rc '')"
eq "a whitespace-only query"            "2" "$(_usage_rc '   ')"
eq "a VT/FF-only query (kb_is_blank's set)" "true" "$(run $'\v\f'; has 'only whitespace' "$ERR")"
eq "…refused BEFORE any request"        "0" "$(run '   '; wc -c < "$ARGV" | tr -d ' ')"
eq "a second positional"                "2" "$(_usage_rc "$Q" 'extra')"
eq "an unknown flag"                    "2" "$(_usage_rc --bogus "$Q")"
# SINGLE dash too. `-v` is passed ALONE, and that is the whole point of the case: with a real
# query beside it the second positional refuses at rc 2 anyway, so the first spelling of this
# assertion passed under BOTH arms and reddened nothing when the arm was mutated back to `--*`.
# Alone, `-v` under a `--*` arm becomes the QUERY and is sent to GitHub as a search term at rc 0.
eq "a single-dash typo alone is a flag, not a query" "2" "$(_usage_rc -v)"
# Sibling of the card#6645 class, closed by the same shared gate: the value-taking flags this
# block refuses below are a HAND LIST, so a third would join with nothing here able to notice.
# `expect_value_flags` derives the population from the bin's own guard call sites and reds in
# both directions.
expect_value_flags "$BIN" --per-page --format
eq "--per-page with no value"           "2" "$(_usage_rc "$Q" --per-page)"
eq "--per-page empty"                   "2" "$(_usage_rc --per-page '' "$Q")"
eq "--per-page non-numeric"             "2" "$(_usage_rc --per-page abc "$Q")"
eq "--per-page 0"                       "2" "$(_usage_rc --per-page 0 "$Q")"
eq "--per-page 101"                     "2" "$(_usage_rc --per-page 101 "$Q")"
eq "--per-page 100 is accepted"         "0" "$(_usage_rc --per-page 100 "$Q")"
eq "--format with no value"             "2" "$(_usage_rc "$Q" --format)"
eq "--format bogus"                     "2" "$(_usage_rc --format yaml "$Q")"
# A non-ASCII digit must not satisfy the numeric guard — `kb_is_uint` matches under LC_ALL=C,
# and this is the assertion that keeps it doing so from here.
eq "--per-page with an Arabic-Indic digit" "2" "$(LC_ALL=en_US.UTF-8 _usage_rc --per-page '٣' "$Q")"

run --bogus "$Q"
eq "an unknown flag prints usage on stderr"  "true" "$(has 'usage: gh-code-search' "$ERR")"
eq "…and nothing on stdout"                  "0"    "$(_lines "$OUT")"

# ---------------------------------------------------------------------------
echo "== \`--\` — the end-of-options terminator =="
# Without it NO query beginning with `-` was expressible AT ALL: the `--` itself matched the
# `-*` arm and came back rc 2 naming the wrong thing. The comment justifying that arm asserted
# such a query could not exist ("code search needs at least one non-negated term"). It can, and
# it answers — measured on the live endpoint, one call:
#     gh api --method GET search/code -f 'q=-path:tests repo:laravel/framework class' -f per_page=1
#     → {"incomplete_results":false,"total_count":1536}
# so the arm was refusing real queries and the comment was a false claim about the world.
case_body complete-2
DASHQ='-path:tests repo:acme/app class'
run -- "$DASHQ"
eq "a query beginning with '-' runs, after '--'"     "0"    "$RC"
eq "…and reaches the wire VERBATIM"                  "1"    "$(grep -c "^q=$DASHQ\$" "$ARGV")"
eq "…and is echoed as the query, not as a flag"      "true" "$(has "query=$DASHQ" "$OUT")"
# Everything after `--` is the query, flag-shaped or not.
run -- --per-page
eq "'-- --per-page' takes it as the QUERY"           "0"    "$RC"
eq "…so per_page keeps its default"                  "1"    "$(grep -c '^per_page=100$' "$ARGV")"
eq "…and the wire carries the literal query"         "1"    "$(grep -c '^q=--per-page$' "$ARGV")"
# A flag BEFORE the terminator is still a flag — the terminator ends options, it does not
# retroactively demote them.
run --per-page 5 -- "$DASHQ"
eq "--per-page before '--' still takes effect"       "1"    "$(grep -c '^per_page=5$' "$ARGV")"
eq "…and the dash-leading query still rode through"  "1"    "$(grep -c "^q=$DASHQ\$" "$ARGV")"
eq "'--' with no query after it"                     "2"    "$(_usage_rc --)"
eq "a second positional after '--'"                  "2"    "$(_usage_rc -- "$Q" 'extra')"
run -v
eq "the single-dash refusal now names the way through" "true" "$(has "goes after '--'" "$ERR")"

# ---------------------------------------------------------------------------
echo "== leading zeros are read as BASE 10, at every arithmetic site =="
# ⛔ ONE class, three sites. `kb_is_uint` admits a leading zero (it tests the SHAPE) and bash
# reads one as OCTAL, which is not a formatting nit here — it inverted the direction of error
# the header commits to ("it errs toward 'there is more', never toward a short set reading as
# the whole set"). Measured pre-fix: `--per-page 010` over a genuinely FULL ten-item page gave
# `items_truncated=false`, rc 0 and NO warning, because `[[ 10 -eq 010 ]]` is `10 -eq 8`.
case_body full-10
run --per-page 010 "$Q"
eq "--per-page 010 is TEN: the page is accepted"      "0"    "$RC"
eq "…and a genuinely FULL page reads as truncated"    "true" "$(has 'items_truncated=true' "$OUT")"
eq "…and says so on stderr"                           "true" "$(has 'came back FULL' "$ERR")"
eq "…and the wire carries the decimal form"           "1"    "$(grep -c '^per_page=10$' "$ARGV")"
# `08` is not a legal octal literal at all: the raw `[[: 08: value too great for base` leaked to
# stderr before the refusal — verbatim the failure the guard above it was written to prevent.
run --per-page 08 "$Q"
eq "--per-page 08 is EIGHT, not an illegal literal"   "0"    "$RC"
eq "…and no raw bash arithmetic fault leaks out"      "false" "$(has 'value too great for base' "$ERR")"
eq "…and the wire carries the decimal form"           "1"    "$(grep -c '^per_page=8$' "$ARGV")"
# Out of range is still out of range, and the refusal quotes what the CALLER typed.
run --per-page 0101 "$Q"
eq "--per-page 0101 is 101 and is refused"            "2"    "$RC"
eq "…in the caller's own spelling"                    "true" "$(has "got '0101'" "$ERR")"

# `gh` missing is rc 2 (the run cannot be SET UP), matching release-artifacts-check's
# `jq is required` refusal — deliberately NOT rc 1, which means "the search ran and could not
# be trusted".
#
# A HAND-BUILT PATH, not `PATH=/usr/bin:/bin` minus a stub: the reference host has a REAL `gh`
# in /usr/bin, so the obvious spelling found it, issued a live search for a fixture repo and
# came back rc 4 — a network call from a "network-free" suite, passing for the wrong reason
# twice over. NOGH holds only what the tool legitimately needs, so the absence being asserted
# is the one named.
NOGH="$TMP/nogh"; mkdir -p "$NOGH"
# `bash` and `env` are in the list because the tool's `#!/usr/bin/env bash` shebang resolves
# `bash` through PATH: without them the run dies rc 127 and the rc-2 assertion below would be
# measuring a missing interpreter, not a missing dependency.
for c in bash env jq mktemp awk sed readlink basename dirname cat; do ln -sf "$(command -v "$c")" "$NOGH/$c"; done
_on_nogh() { env PATH="$NOGH" "$NOGH/bash" -c "command -v $1 >/dev/null 2>&1" && echo true || echo false; }
eq "the no-gh PATH really has no gh"      "false" "$(_on_nogh gh)"
eq "…and still has the jq the tool needs" "true"  "$(_on_nogh jq)"
eq "…and still resolves its own shared lib"  "true"  "$(_on_nogh dirname)"
RC=0; env PATH="$NOGH" "$BIN" "$Q" >"$OUTF" 2>"$ERRF" || RC=$?
eq "a PATH with no gh refuses at rc 2"       "2"    "$RC"
eq "…and says which dependency"              "true" "$(has 'gh is required' "$(cat "$ERRF")")"

# The lib-less install: rc 1 on EVERY invocation, including --help, matching every other
# lib-sourcing bin. A copy is used rather than the real bin so the tree is untouched.
mkdir -p "$TMP/lonely/bin"; cp "$BIN" "$TMP/lonely/bin/gh-code-search"
RC=0; env PATH="$STUB:$UB" "$TMP/lonely/bin/gh-code-search" --help >"$OUTF" 2>"$ERRF" || RC=$?
eq "vendored without _kb-board-lib.sh: rc 1"  "1"    "$RC"
eq "…naming the lib and the fix"              "true" "$(has '_kb-board-lib.sh not found' "$(cat "$ERRF")")"
# THE REFUSAL IS ITSELF A WRITE, and it is the one write that cannot route through `_put_err`:
# it runs before the lib is sourced, so before those functions exist. With `trap '' PIPE` set
# after the source instead of at the top of the file, this refusal stood IN FRONT of the trap
# and a merged stream into a dead reader killed it — measured on this same copy: an EMPTY stderr
# (rc 141, that host's default-disposition rendering), verbatim the pre-fix failure, in the one
# state (a mis-vendored install) where the naming message is the whole product.
RC=0
{ env PATH="$STUB:$UB" "$TMP/lonely/bin/gh-code-search" --help 2>&1 || RC=$?
  printf '%s' "$RC" > "$RCF"; } | head -n 0 >/dev/null 2>&1 || true
eq "…and through \`2>&1 | head\`: the refusal's own rc 1, not a destroyed one" "1" "$(cat "$RCF")"
# ⛔ THAT ASSERTION ONLY DISCRIMINATES AT SIGPIPE'S **DEFAULT**, AND CI RUNS THE OTHER HALF
# (card#7175). Measured on the pre-fix shape (the refusal in FRONT of the trap, no inline write
# tolerance) and on the current one, at both dispositions:
#     pre-fix, SIGPIPE default → rc 141   ← the defect, visible
#     pre-fix, SIGPIPE ignored → rc 1     ← the defect, INVISIBLE: same rc the refusal intends
#     current, either          → rc 1
# So on a GitHub runner — which inherits `SIG_IGN` from the runner's Node process — this leg
# passes against the broken shape too. It is kept because it is exact on a default-disposition
# host, which is where a maintainer runs it, and because the STDERR half asserted two lines above
# is what the defect actually destroyed; but it must not be cited as the CI-side guard for the
# trap's POSITION. The label previously read "rc 1, not 141", which asserted that discrimination
# in the one environment that cannot make it.
#
# ⛔ NO `2>/dev/full` CASE HERE, DELIBERATELY, AND THE ABSENCE IS THE FINDING. The refusal
# carries its own inline `2>/dev/null || true` (it cannot call `_put_err`, which does not exist
# yet), and that tolerance is NOT observable through the rc: `set -e` is live inside the `{ }`
# following the final `||`, so a failed write there exits with status 1 — the same 1 the
# refusal intends. Both spellings answer rc 1 and an assertion on it would pass either way.
# Recorded rather than written: a check that cannot fail is a decoration. The tolerance stays
# because it makes the documented rc a decision instead of a coincidence, and because a second
# statement added after that write would make the coincidence load-bearing.

# ---------------------------------------------------------------------------
echo "== --help =="
# help-output-selftest.sh owns the whole-header equality and the channel; this pair only pins
# that --help never reaches the network, which is this file's concern and not that one's.
run --help
eq "--help exits 0"                          "0"     "$RC"
eq "…prints the Usage block"                 "true"  "$(has 'Usage: gh-code-search' "$OUT")"
eq "…and issues no request"                  "0"     "$(wc -c < "$ARGV" | tr -d ' ')"

# ---------------------------------------------------------------------------
# OPT-IN LIVE LEG. Off by default; see the header for why the fixtures above are the
# population and this is the real-surface exercise rather than the other way round.
# ---------------------------------------------------------------------------
if [[ "${GH_CODE_SEARCH_LIVE:-}" == "1" ]]; then
    echo "== LIVE (GH_CODE_SEARCH_LIVE=1) — the real endpoint, real token =="
    priv="${GH_CODE_SEARCH_LIVE_PRIVATE_REPO:-}"
    pub="${GH_CODE_SEARCH_LIVE_PUBLIC_REPO:-}"
    if [[ -z "$priv" || -z "$pub" ]]; then
        bad "LIVE requested but GH_CODE_SEARCH_LIVE_PRIVATE_REPO / GH_CODE_SEARCH_LIVE_PUBLIC_REPO are not both set — nothing was measured (no repository is baked in: this toolkit is vendored onto other people's hosts)"
    else
        # The private leg is the known live POSITIVE for the failure branch. It asserts the
        # weakest thing that is still the defect: a zero was not presented as CONSUMABLE.
        # Consumable is rc 0 and rc 3 — the two states that emit a result set — so both are in
        # the predicate; an earlier spelling tested rc 0 alone and would have passed a mutated
        # tool that routed the flagged zero into PARTIAL at rc 3, which is the same defect
        # wearing a different code. Asserting rc 4 EXACTLY is deliberately not done: the flag is
        # measured to vary between calls, so that spelling would make the suite flake on a
        # property of GitHub rather than of this tool.
        RC=0; "$BIN" --per-page 1 "repo:$priv class" >"$OUTF" 2>"$ERRF" || RC=$?
        eq "LIVE private repo: a zero is never presented as consumable" "false" \
           "$([[ ( "$RC" -eq 0 || "$RC" -eq 3 ) && "$(has 'total_count=0 ' "$(cat "$OUTF")")" == true ]] && echo true || echo false)"
        echo "     (live private verdict: rc=$RC · $(head -n 1 "$OUTF"))"
        # The public leg is the known live NEGATIVE: the tool must not refuse a search that
        # really did run. rc 3 is tolerated for the same varies-between-calls reason.
        RC=0; "$BIN" --per-page 1 "repo:$pub class" >"$OUTF" 2>"$ERRF" || RC=$?
        eq "LIVE public repo: answers, does not refuse" "true" \
           "$([[ "$RC" -eq 0 || "$RC" -eq 3 ]] && echo true || echo false)"
        echo "     (live public verdict: rc=$RC · $(head -n 1 "$OUTF"))"
    fi
else
    echo "  SKIP  the LIVE leg — set GH_CODE_SEARCH_LIVE=1 plus GH_CODE_SEARCH_LIVE_PRIVATE_REPO"
    echo "   and GH_CODE_SEARCH_LIVE_PUBLIC_REPO to exercise the real endpoint. Nothing above"
    echo "   touched the network, so nothing above is a claim about what GitHub returns." >&2
fi

_summary gh-code-search-selftest
