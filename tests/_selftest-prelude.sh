# shellcheck shell=bash
# _selftest-prelude.sh — shared harness for the tests/*-selftest.sh scripts.
#
# Sourced by each selftest AFTER it computes its own HERE:
#     HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
#     source "$HERE/_selftest-prelude.sh"
#
# It carries the harness for the suite: assertion and reporting helpers, guards, scratch
# setup, and shared extractors. It defines no test cases and asserts nothing; the fixtures
# and cases stay in each selftest.
#
# ⛔ WHAT IS IN HERE IS NOT ENUMERATED HERE, AND THAT IS THE FIX RATHER THAN AN OMISSION. This
# docblock used to list the contents ("ok/bad/fails, eq, expect_rc/expect_out, has, the
# required-bin guard, the temp-dir setup, the summary") and the list went stale on EVERY
# addition — `has_line`, `expect_value_flags`, `_value_flags`, `_adopt_fn`, `_since_stamp` and
# `_stamp_taken` all landed without it, and it named `fails` (a counter VARIABLE) as if it were
# a helper. Three separate rounds appended one missing name and left the next addition to
# re-mint the drift; card#8548 ruled the restatement itself the defect. The contents are
# DERIVED instead: `tests/prelude-shadow-selftest.sh` extracts them from this file on every run
# and prints them as its denominator, so `bash tests/prelude-shadow-selftest.sh` is the current
# list and cannot disagree with the file. Nothing here needs editing when a helper is added.
#
# ⛔ NOR IS THE ADMISSION RULE "shared verbatim by every selftest" — that sentence was also here
# and is also false: `_adopt_fn` arrived with ONE caller. What earns a place is that a SECOND
# hand-spelling of one behaviour would otherwise exist in the suite (canon #5), which is a
# statement about the class, not about the caller count.
#
# It deliberately does NOT run `set` — each selftest keeps its own shell options
# (board-snapshot omits -e on purpose). A selftest that needs a variant helper defines its
# own after sourcing and lists it in `prelude-shadow-selftest.sh`'s SANCTIONED array.

# The suite runs OUT OF the checkout whose `bin/` is symlinked onto a maintainer's PATH, and
# several selftests path-load `bin/*.py` with `importlib.util.spec_from_file_location` — a load
# that caches the compiled bytecode beside its target, i.e. inside `bin/`. The shipped helpers
# suppress that for themselves (card#6871); this covers the TEST side once, for every python3 any
# selftest spawns, rather than at each heredoc. `bin-artifact-hygiene-selftest.sh` deliberately
# clears it again per probe — its mutants have to be able to write, or they measure nothing.
export PYTHONDONTWRITEBYTECODE=1

# $GITHUB_REPOSITORY IS REMOVED FOR THE WHOLE SUITE, and this is a floor rather than a tidy-up.
# Actions sets it to the repository the workflow is running in, and since card#8538
# `bin/promote-released-cards` REFUSES a resolved `.promote.source` that is not it. Several
# files drive that bin with a fixture source (`acme/widget`) while asking about something else
# entirely — the charset guard, the unsourced-card report, the coverage section — and every one
# of them would then refuse for the WRONG reason IN CI while passing on a laptop. No count is
# written here, because one in a comment rots: reproduce it by deleting this line, exporting
# GITHUB_REPOSITORY to this repo's own slug, and running promote-source-qualify-selftest,
# release-pr-body-selftest and locale-range-guard-selftest — all three red, all three green
# locally, which is the whole hazard.
#
# The floor is HERE and not at each call site on purpose: a per-site scrub is a hand-kept list,
# and the site it misses is a CI-ONLY red — the most expensive kind to diagnose. A file for
# which the variable IS the subject sets it EXPLICITLY per arm instead
# (`promote-source-qualify-selftest.sh` § 7 is the one that does, and asserts this floor holds).
unset GITHUB_REPOSITORY

# THE REVIEW-RECORD VERIFIER IS TURNED OFF FOR THE WHOLE SUITE, for the same reason and at the same
# layer. With the variable unset, `bin/release-pr-body` runs whatever `coord-review-verify` the
# HOST has on $PATH, once per bundled PR, against the `<owner>/<repo>` it derives from a fixture's
# origin path. On a machine with the coord plugin installed that is the real verifier, which calls
# the real `gh api` with the operator's credentials ($GH_TOKEN or ~/.config/gh): an outward
# GitHub request from a selftest, and a `gh` state dir written into $HOME. A CI runner has no
# verifier on PATH, so it never happens there and only a laptop sees it. A per-call
# `RELEASE_PR_REVIEW_VERIFIER=off` was the previous spelling, and the call sites it missed are how
# it leaked. A file for which the verifier IS the subject removes this per arm (`env -u`) and
# hands in a stub; `release-pr-body-selftest.sh` asserts this floor holds.
export RELEASE_PR_REVIEW_VERIFIER=off

fails=0
# `checks` counts every assertion that ran, passed or failed. `fails` alone cannot tell a suite
# that ran its whole battery from one that lost half of it: delete an `eq` line and the file
# still prints `all checks passed`. A selftest that wants that leg closed asserts on this
# counter itself (`composite-action-wiring-selftest.sh` does); nothing here reads it, so no
# other file's behaviour changes.
checks=0
ok()  { checks=$((checks + 1)); printf '  ok   %s\n' "$1"; }
bad() { checks=$((checks + 1)); printf '  FAIL %s\n' "$1" >&2; fails=$((fails + 1)); }

# eq <label> <expected> <got> — string-equality assertion.
eq() { [[ "$2" == "$3" ]] && ok "$1" || bad "$1 — expected '$2' got '$3'"; }

# has <needle> <haystack> → true/false on a LITERAL substring match (robust against
# the JSON quotes/braces and glob metacharacters in captured output).
#
# NEEDLE FIRST — a real contract, not a preference. Reversing the arguments is not a type
# error and not a syntax error: it silently becomes a substring test between two different
# strings, so it reads as a plain `false` and an assertion expecting `false` still passes.
# Ten selftests once defined this locally and one of them had exactly that inversion, which is
# why this lives here and nowhere else (card#5740). `prelude-shadow-selftest.sh` is what keeps
# that true — re-declaring any helper defined here reds it.
has() { case "$2" in *"$1"*) echo true ;; *) echo false ;; esac; }

# ⚑ WHEN A SELFTEST MAY STILL REACH FOR `grep -q` — stated here because this function is what
# would otherwise be the unexplained second idiom (card#7175). `has` and `has_line` are the
# owners for LITERAL substring / whole-line membership, and they answer with a STRING, which is
# what `eq <label> true|false "$(has …)"` consumes. Two questions they do not answer:
#   * a REGEX or an ANCHOR — `"board-branch-lint:.*card 4524"`, `"^usage: board-card-start"`, or
#     a needle supplied by the caller of a local helper, which may be either.
#   * an rc, where the site's shape is `<test> && ok … || bad "…: $out"` — `eq` prints
#     `expected 'true' got 'false'` and CANNOT carry the captured output into the failure
#     message, which at those sites is the whole diagnostic.
# In both cases the sanctioned spelling is `grep -q <needle> <<< "$var"` — a HERESTRING, whose
# producer is the shell itself writing an already-complete string, so the early-exit window this
# helper exists to close does not exist there either.
#
# ⚑ COUNTED, NOT ASSERTED, so the claim above is checkable: of the nineteen herestring sites in
# `board-card-start-selftest.sh`, six carry a REGEX or an anchor and four take a needle from
# their caller (either shape) — ten `has` cannot answer at all. Of the remaining NINE literal
# ones, seven interpolate the captured `$_out` into their `bad` text and one is rc-shaped inside
# a helper's `||` chain. **That leaves exactly one — the `'OKMSG-emitted'` negative — for which
# no counter-argument holds**, and it is left as a herestring on purpose: its mirror-image twin
# two lines above DOES interpolate `$_out`, and splitting an adjacent assertion pair across two
# idioms costs more to read than the single conversion buys. Recorded rather than done, so the
# next author meets the decision instead of re-deriving it.
# ⛔ WHAT IS FORBIDDEN IS THE PIPELINE — `<producer> | grep -q`, in any file under `bin/`,
# `hooks/` or `tests/`. `tests/piped-match-gate-selftest.sh` derives that population every run
# and reds on any occurrence it does not already disposition, so this is a gate, not advice.

# has_line <line> <text> → true/false on WHOLE-LINE membership: is <line> one of <text>'s
# lines? The line-anchored twin of `has`, and the replacement for every
# `<producer> | grep -qx <line>` in this suite (card#7175).
#
# ⛔ WHY IT EXISTS — a pipeline answers this question WRONG, and only sometimes. `grep -q`
# exits the moment it matches, closing the pipe while its writer is still writing. The writer
# then fails on that closed pipe, `set -o pipefail` promotes ITS non-zero status to the whole
# pipeline's, and the `&& echo true || echo false` tail reports a MATCH as `false`. (The status
# is 141 where SIGPIPE is at its default and 1 — an EPIPE write error — where an ancestor has
# ignored it, as the GitHub Actions runner does. Both are non-zero and both are promoted.) It
# cost a CI red on
# `lib-set-derivation-selftest.sh`, which was green on five consecutive local runs and red in CI
# on the same commit once a second multi-KB `[Unreleased]` entry pushed the payload past the pipe
# buffer.
#
# ⚑ THE DISCRIMINATOR IS NOT builtin-vs-external. Two conditions decide it, and both must hold:
# (a) `grep -q` leaves EARLY — the match is near the START of the stream, so the reader is gone
# while the writer still has bytes to push (a match at the END means grep read everything and
# exited after the writer did: no closed pipe, no signal); and (b) the writer has more than the
# PIPE BUFFER left to write at that moment — 64 KiB unless the writer raised it (uutils `cat`
# does, to 1 MiB; card#12948). Measured on this host (bash 5.2.21),
# `printf '%s\n' "$big" | grep -qx MATCH-ME` — a BUILTIN writer:
#     needle first, 60009 bytes → rc 0    PIPESTATUS 0 0    (payload fits the buffer)
#     needle first, 65009 bytes → rc 141  PIPESTATUS 141 0  (the builtin's subshell DIED)
#     needle last,  5 MB        → rc 0    PIPESTATUS 0 0    (grep never left early)
# — taken with SIGPIPE at its DEFAULT. Under an inherited SIG_IGN the middle row reads rc 1 /
# PIPESTATUS `1 0` instead: the writer is not killed, it takes EPIPE and exits 1. Same defect.
# So a `printf`/`echo` upstream is not a safe form, only an untested one — which is the same
# "green until it is not" this helper exists to remove. `tests/pipeline-free-match-selftest.sh`
# pins every cell of that matrix, on both writer classes, asserting PIPESTATUS.
#
# NEEDLE FIRST, matching `has` — same contract, same reason (card#5740).
# No pipeline, no subprocess, not even a `grep`: a `case` glob over the text with the newline
# sentinels made explicit, so the SIGPIPE window structurally cannot exist. `"$1"` is quoted
# inside the pattern, so a needle carrying glob metacharacters is matched literally.
#
# ⛔ ONE divergence from `grep -qx`, and it is command substitution's, not this helper's: `$(…)`
# strips trailing newlines, so a producer that emitted one empty line and one that emitted
# nothing both arrive here as "". Both answer `true` for an EMPTY needle where `grep -qx ''`
# distinguishes them. No caller passes an empty needle; if one ever needs to, it must not
# capture through `$(…)` first.
has_line() {
    local nl=$'\n'
    case "$nl$2$nl" in *"$nl$1$nl"*) echo true ;; *) echo false ;; esac
}

# _n_lines <captured-output> — how many lines a STATIC SCANNER reported, with EMPTY meaning zero.
# Hoisted here (card#10230): every scanner selftest in this tree reports its findings as a captured
# multi-line string and then asserts a count, and `printf '%s\n' "" | wc -l` answers 1 for no
# findings — so each such site needs the empty case handled, and a second private copy of that
# handling is one more place for the two to disagree about what "clean" prints.
#
# WHO CALLS IT IS DERIVED, NEVER LISTED. A list of callers is a count in longer form: it is true
# when written, nothing checks it, and it is false the next time a caller is added. Re-derive it:
#     grep -rln '_n_lines' tests/ | grep -v '/_selftest-prelude\.sh$'
#
# ⛔ THE `awk 'NF'` FAMILY IS NOT THIS FUNCTION AND IS DELIBERATELY NOT MIGRATED — dispositioned
# here so the next reader does not re-open it as an oversight. Re-derive that family with:
#     grep -rnE "awk 'NF'[[:space:]]*\|[[:space:]]*wc -l" tests/
# They answer a DIFFERENT question: they count NON-BLANK lines anywhere in the stream, where this
# counts LINES and treats only the wholly-empty capture as zero. On a scanner report with no
# interior blank line the two agree, which is exactly what makes the difference silent — fed
# "a\n\nb" this answers 3 and they answer 2. Migrating them would move each call site's predicate
# without moving its assertion, and every one of them is a denominator. They stay where they are.
_n_lines() { [[ -z "$1" ]] && { printf '0'; return 0; }; printf '%s\n' "$1" | wc -l | tr -d ' '; }

# expect_rc <label> <expected-rc> <fn> <args...> — assert a call's exit status.
expect_rc() {
    local label="$1" exp="$2"; shift 2
    local rc=0; "$@" >/dev/null 2>&1 || rc=$?
    [[ "$rc" -eq "$exp" ]] && ok "$label (rc=$rc)" || bad "$label expected rc=$exp got rc=$rc"
}
# expect_out <label> <expected> <fn> <args...> — assert a call's stdout.
expect_out() {
    local label="$1" exp="$2"; shift 2
    local got; got="$("$@" 2>/dev/null || true)"
    [[ "$got" == "$exp" ]] && ok "$label" || bad "$label expected '$exp' got '$got'"
}

# _need <-r|-x> <path> [label] — guard a bin the test needs; exit 1 if it can't run.
# label defaults to the path, reproducing the "selftest: <path> not found" message.
_need() {
    local flag="$1" path="$2" label="${3:-$2}" have=1
    case "$flag" in
        -r) [[ -r "$path" ]] && have=0 ;;
        -x) [[ -x "$path" ]] && have=0 ;;
    esac
    [[ "$have" -eq 0 ]] || { printf 'selftest: %s not found\n' "$label" >&2; exit 1; }
}

# _fn_src <src> <name> — the SOURCE TEXT of one shell function in <src>, on stdout; exits 1
# naming it if <src> does not define it. `_adopt_fn` below is this plus an `eval`, so there is
# ONE definition of "where does that function's text start and stop" for both the callers that
# want to RUN the function and the callers that want to READ it (`board-snapshot-selftest.sh`
# counts early-exit arms inside `board_report`; `token-duplication-selftest.sh` counts
# `_kb_expand_home` call sites inside the mirrored lib function). A text-returning sibling is
# what those readers used to hand-spell, so it is here rather than in one of them.
#
# ⛔ THE `exit 1` IS THE POINT, not defensive padding. An extraction that silently answered ""
# would `eval` nothing, leave the caller's later invocations to fail as "command not found" in a
# subshell, and — where the caller compares two outputs — retire the comparison rather than red
# it. A rename in the bin must red the build, which is the same rule the population-glob and
# `require_value` derivations in this file are built on.
#   ⚑ A CALLER THAT CAPTURES IT MUST PROPAGATE THE STATUS. `x="$(_fn_src …)"` runs the exit in a
#     SUBSHELL: the message reaches stderr but the exit does not leave the caller's shell. Under
#     `set -e` the failed assignment ends the script; a caller that omits `set -e` (or captures
#     inside a pipeline) gets "" and must red on its own floor — `board-snapshot-selftest.sh`'s
#     `[[ "$early_exits" -ge 4 ]]` is that floor. `_adopt_fn` propagates explicitly.
#
# ⚑ BOUND: this recognises a definition at COLUMN ZERO spelled `name()` — any run of spaces is
# allowed between the name and the `()`, and between the `()` and the `{`. `function name {` and an
# INDENTED definition are still NOT extracted; it exits 1 naming the function, so the bound is loud
# rather than silent. (`bin/next-dl`'s nested `unusable()` is the one indented definition in `bin/`,
# and it is file-local to a subshell.) The spacing was pinned to exactly ONE space until card#8529,
# which refused `bin/promote-released-cards`'s `uint_ok()     {` on its SPELLING while the caller
# that wanted it also needed the one-line MODE below — two bounds reported as one, so relaxing
# either alone would have changed nothing at any live site.
#
# ⚑ ONE-LINE MODE (card#8529). A definition whose whole body sits on its own line — `max_int() {
# …; }` — carries no `^}` line, so the `^}` range runs on to the NEXT function's closing brace and
# would hand that function's body back with it: `_fn_src bin/next-dl max_int` returned 129 lines
# carrying two further definitions, at rc 0. The FIRST line of the range is therefore tested for the
# one-line spelling and returned ALONE when it matches. That spelling is the line ENDING in `; }` or
# `;}`, NOT a bare trailing `}`: `${x}` and `"$*"$'\n'` end a great many opening lines, and a
# predicate they satisfy would truncate a multi-line function to its first line — a plausible-looking
# wrong answer, which is the one failure shape this docblock promises not to have.
#   ⚑ BOUND: a MULTI-line function whose OPENING line ended in `; }` would still be truncated. No
#     such spelling exists in `bin/` — and the way to see that is to re-run the enumeration rather
#     than to trust this note, which is a measurement with a date on it:
#     `command grep -rnE '^[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\(\)[[:space:]]*\{.*;[[:space:]]*\}[[:space:]]*$' bin/`
#     listed 57 hits on the day this landed, every one a whole function on one line.
#
# ⚑ THE SWALLOW REFUSAL SURVIVES the one-line mode, for the case it was minted on: a MULTI-line
# extraction whose range ran past its own end. A second top-level definition inside the extracted
# text is still a refusal that names what got swallowed.
_fn_src() {
    local src first swallowed
    src="$(sed -n "/^$2 *() *{/,/^}/p" "$1")"
    [[ -n "$src" ]] || { printf 'selftest: could not extract %s from %s — did it get renamed?\n' "$2" "$1" >&2; exit 1; }
    first="${src%%$'\n'*}"
    case "$first" in
        *'; }'|*';}') printf '%s\n' "$first"; return 0 ;;
    esac
    swallowed="$(printf '%s\n' "$src" | sed -nE '/^[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\(\)[[:space:]]*\{/p' | tail -n +2 | tr '\n' ' ')"
    [[ -z "$swallowed" ]] || {
        printf 'selftest: %s in %s opens a body whose range ran past its own end and swallowed: %s— extract it by hand and disposition the site in prelude-shadow-selftest.sh\n' \
            "$2" "$1" "$swallowed" >&2
        exit 1
    }
    printf '%s\n' "$src"
}

# _adopt_fn <src> <name> — eval one shell function out of <src>, by name, into THIS shell, and
# exit 1 naming it if <src> does not define it. The one spelling of "borrow a function from the
# tool under test", for the tests that drive a bin's internal function directly rather than the
# bin's CLI (`token-duplication-selftest.sh` adopts five out of
# `bin/agent-board-toolkit-runtime-check`: the digest that defines its needle, and the four
# `_kb-board-lib.sh` mirrors its parity block drives row-by-row).
#
# ⚑ OTHER SITES IN THE SUITE STILL HAND-SPELL THIS EXTRACTION, and the count is NOT written here
# — a number in a comment is a quoted authority that outlives the edit that falsifies it, which
# is how "five hand-spellings" survived two more being added. `prelude-shadow-selftest.sh`
# derives the live population every run, prints it as a denominator and REDS on one its
# disposition list does not carry; its list is where each residual site's reason lives.
_adopt_fn() {
    local src
    src="$(_fn_src "$1" "$2")" || exit 1
    eval "$src"
}

# ── splitting a file's LIVE head from its FROZEN history ─────────────────────────────────────
# Hoisted here at the second caller (canon #5). `tests/lib-set-derivation-selftest.sh` leg 3 and
# `tests/by-ref-source-claim-selftest.sh` leg 3 each refuse a prose shape ANYWHERE in the repo, and
# each must exempt the append-only at-that-version records — `docs/CHANGELOG.md`, `docs/UPGRADE.md`,
# and `docs/recent-changes.md`'s release table — where a statement that was true AT a
# version cannot rot. Two hand-spellings of one split is the shape prelude-shadow-selftest.sh
# exists to refuse.

# _headings <file> <ere> — the `<lineno>:<text>` lines of <file> whose text matches <ere>.
# The `|| true` is what makes "no heading matched" an ASSERTABLE state instead of a death: under
# `set -e` + `pipefail` grep's rc 1 kills the assignment at the call site. The guard this replaced
# — `[[ -n "$cut" ]] || { printf ... ; exit 1; }` — could never fire for exactly that reason.
_headings() { grep -nE "$2" "$1" || true; }

# _carve <file> <ere> <live-out> <frozen-out> — split <file> at its FIRST line matching <ere>:
# everything ABOVE that line is the LIVE region, that line and everything below is the FROZEN one.
# BOTH halves are written, because the frozen half is the witness that the cut landed on the
# heading the caller says it did.
#
# ⛔ THE CUT IS BY HEADING TEXT, NEVER BY A SECTION NUMBER. `docs/UPGRADE.md` was split on `^## 6\.`
# while one sentence beside it called the split "derived, not a line number" (the file mentioned
# the split three times; only that one made the claim): only the OFFSET was
# derived — the 6 was a hand-kept fact, i.e. that file's own subject, inside that file. Measured:
# inserting a new LIVE `## 6.` section carrying an enumeration line and renumbering the history to
# `## 7.` left the whole run rc 0 all-green while the live region silently SHRANK, because the only
# premise beside the cut asserted what the live region LACKS — a direction that can catch a too-WIDE
# cut and never a too-narrow one. Each caller must also assert how many headings matched and that
# the matched one is in the frozen complement, which is the missing direction.
#
# No match at all ⇒ the whole file is LIVE and the frozen half is empty. Fail-CLOSED: a caller's
# prohibition then scans everything (reporting more, never less) while its count assertion reds.
_carve() {
    local file="$1" pat="$2" live="$3" frozen="$4" cut
    cut="$(_headings "$file" "$pat" | head -n 1 | cut -d: -f1)"
    if [[ -z "$cut" ]]; then
        cp "$file" "$live"; : > "$frozen"; return 0
    fi
    sed -n "1,$((cut - 1))p" "$file" > "$live"
    sed -n "$cut,\$p" "$file" > "$frozen"
}

# _contains <needle> <file> — `has` against a file's contents, with an EMPTY needle answering
# false. `has ""` matches anything, so a presence witness built from a heading that was never
# found would pass at exactly the moment the split it witnesses had failed.
_contains() { [[ -n "$1" ]] || { echo false; return 0; }; has "$1" "$(cat "$2")"; }

# _mktmp_scratch [--home] — set TMP to a fresh temp dir + an EXIT trap that removes it.
# With --home, also export a scratch HOME=$TMP so no real ~/.kanban-* file taints a result.
_mktmp_scratch() {
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT
    if [[ "${1:-}" == "--home" ]]; then
        export HOME="$TMP"
        mkdir -p "$HOME"
    fi
}

# PARTS — groups of checks that run at the same time as each other, each in a subshell of its own:
#
#     _part_new "the comment verbs"; ( _part_begin --home
#     …checks…
#     _part_end ) &>"$PART_LOG" &
#
# A part starts from what the file has set up before it, and nothing it does reaches another part or
# the file. `_part_begin` gives it a scratch dir of its own, with the arguments of `_mktmp_scratch`,
# which the file itself has called before its first part. `_summary` prints what the parts printed,
# in the order of the file, and fails for a part that stopped before its `_part_end`.
PARTS=()

# _part_new <name> — register the next part, set PART_LOG, and wait until fewer than the most parts
# run: half the processors, because the suite runs two selftests at a time, and at most four.
_part_new() {
    local most=$(( $(getconf _NPROCESSORS_ONLN) / 2 ))
    (( most >= 1 )) || most=1
    (( most <= 4 )) || most=4
    while (( $(jobs -rp | wc -l) >= most )); do wait -n || true; done
    PART_LOG="$TMP/.part-${#PARTS[@]}"
    PARTS+=("$1")
}

_part_begin() { checks=0; fails=0; _mktmp_scratch "$@"; }

# Removes the scratch dir itself, because the checks of a part may have replaced its EXIT trap.
_part_end() { rm -rf "$TMP"; printf '%s %s\n' "$checks" "$fails" > "$PART_LOG.counts"; }

_parts_collect() {
    local i log part_checks part_fails
    wait
    for i in "${!PARTS[@]}"; do
        log="$TMP/.part-$i"
        cat "$log" || true
        if [[ -s "$log.counts" ]]; then
            read -r part_checks part_fails < "$log.counts"
            checks=$((checks + part_checks)); fails=$((fails + part_fails))
        else
            bad "the part '${PARTS[$i]}' stopped before its end"
        fi
    done
}

# _bin_beside_stale_lib <dir> <bin> <function>... — copy <bin> and the `_kb-board-lib.sh` beside it
# into <dir>, with each named lib function undefined once the lib has been sourced, and print the
# copied bin's path. That is what a bin newer than the lib vendored beside it runs against: the
# bin's own code, and a lib lacking what that code calls (card#9756).
_bin_beside_stale_lib() {
    local dir="$1" bin="$2" src; shift 2
    src="$(readlink -f "$bin")"
    mkdir -p "$dir"
    cp "$src" "$dir/" && cp "$(dirname "$src")/_kb-board-lib.sh" "$dir/" || return 1
    printf '\nunset -f %s\n' "$*" >> "$dir/_kb-board-lib.sh"
    printf '%s' "$dir/$(basename "$src")"
}

# ── a window measured from a stamp the FIXTURE wrote (card#8533) ─────────────────────────────
#
# WHY A SHARED PAIR RATHER THAN TWO LOCAL COPIES. A selftest that bounds elapsed time around a
# tool must not start its clock in the TEST: the tool's own startup then sits inside the window
# and a loaded box reds the cell for a defect the tool does not have. The fix is that the
# fixture stamps the instant its subject began — `release-tag-check-selftest`'s `ext::` remote
# helper stamps the read it is about to hang, `board-session-close-selftest`'s hanging delegate
# stamps its own launch — and the test measures from there. The WRITERS are properly different
# (a git remote helper vs a `/bin/sh` delegate); the READER is one behaviour, and it arrived in
# two near-verbatim copies in a single commit. Extracted at that second caller.
#
# ⛔ THE TWO ARE A PAIR, AND USING `_since_stamp` WITHOUT `_stamp_taken` IS THE TRAP. A stamp
# that was never written reads as epoch 0, so `_since_stamp` answers the seconds since 1970 —
# a number no bound passes, which LOOKS like the bound firing. The failure text then blames the
# subject for an interval that never happened. Assert `_stamp_taken` first, as its own cell, so
# a fixture that was never reached is reported as a fixture that was never reached.

# _since_stamp <stamp-file> — whole seconds from the epoch second in <stamp-file> until now.
# A stamp that yields NO epoch second counts from 0 (see the pairing rule above), and that is
# THREE states, not two: absent, unreadable, and — the one the writers actually produce —
# PRESENT BUT EMPTY. `date +%s > stamp` opens the redirect before it execs `date`, so a fixture
# killed in that window leaves a real zero-byte file, which `cat` then reads SUCCESSFULLY as
# nothing. `${s:-0}` is what covers that third state; without it the arithmetic is
# `$(( now -  ))` — a syntax error, so the reader fails instead of the subject, and in a
# `set -e` selftest the whole file aborts at this call, ahead of the `_stamp_taken` cell that
# exists to name exactly this. The `|| echo 0` is kept as well as `${s:-0}`, not replaced by
# it: it is what makes the absent/unreadable states independent of `inherit_errexit`, which no
# file here sets today and nothing stops a consumer setting tomorrow.
_since_stamp() { local s; s="$(cat "$1" 2>/dev/null || echo 0)"; echo $(( $(date +%s) - ${s:-0} )); }

# _stamp_taken <stamp-file> — true/false: did the fixture actually write the stamp? The
# precondition cell for every `_since_stamp` window; answers a STRING for `eq <label> true …`,
# the same contract as `has`/`has_line`.
# `-s`, not `-e`, and that is the half that pairs with the third state above: the zero-byte
# stamp is a file that EXISTS, so `-e` would answer `true` for a fixture that never wrote and
# hand the window a start it never had — the wrong diagnosis this pair exists to prevent.
_stamp_taken() { [[ -s "$1" ]] && echo true || echo false; }

# _summary <name> — the trailing PASS/FAIL block: fail loud on stderr + exit 1, else pass.
_summary() {
    [[ "${#PARTS[@]}" -eq 0 ]] || _parts_collect
    if [[ "$fails" -gt 0 ]]; then
        echo "$1: $fails check(s) FAILED" >&2
        exit 1
    fi
    echo "$1: all checks passed"
}

# ── value-taking-flag parity (card#6645) ────────────────────────────────────────────────────
#
# WHY THIS LIVES HERE. Six selftest blocks asserted "every value-taking flag rejects an empty
# value" over a HAND-TYPED list of flags, and four more carried the same hand list without
# making the claim out loud. A hand list cannot go red when the bin grows a flag, so a claim
# made over one narrows silently and nothing fails: measured on this tree,
# promote-stage-guard-selftest listed FIVE of promote-released-cards' SIX guarded flags —
# `--cards` (v0.26.0) was never driven and the block still said "the whole class, not one
# instance", and kbcard-selftest drove TWO of bin/kbcard's 27. The fix is not ten repaired
# lists, which re-mint the defect at the eleventh; it is ONE derivation of the population FROM
# THE BIN, two-way-compared against what each block names — the same shape
# `help-output-selftest.sh` uses to hold its `--help` registry level with `bin/`.
#
# THE PREDICATE, STATED. A "value-taking flag" here means exactly one thing: a flag whose parse
# arm calls `require_value` or `kb_require_value`. BOTH spellings, deliberately — the three
# release movers are vendored standalone and MUST NOT source the lib, so each carries its own
# copy of the guard, while everything else uses `_kb-board-lib.sh`'s. A derivation covering one
# spelling would answer the empty set for half the toolkit.
#
# Each call site is resolved back to a flag by, in this order:
#   1. a literal flag as the call's own first argument (`require_value "--dl" …`);
#   2. the `case` pattern opening the SAME line (`--dls) require_value "$1" …`), with alias arms
#      (`-b|--board)`) split on `|` so both spellings are members;
#   3. the nearest preceding NON-COMMENT line that is either such a `case` pattern or an
#      `if [[ "${1:-}" == "--flag" ]]` test. That third rule is not padding: it is the only way
#      board-stats' and next-dl's multi-line arms are seen at all, and kbcard's global `--board`
#      — the highest-stakes flag in the toolkit — sits in an `if`, not in the `case`.
# A call site that none of the three resolves is NOT dropped. It is emitted as
# `UNRESOLVED:<line>`, a member no hand list can contain, so an arm shape this predicate does
# not recognise reds the gate instead of silently shrinking the population it reports.
#
# ⛔ WHAT IT STRUCTURALLY CANNOT SEE — stated so the gate is not over-cited:
#   * A value-taking flag with NO guard at all, or one guarded some other way. The predicate
#     keys on the GUARD, so it answers "is every GUARDED flag accounted for", never "is every
#     value-taking flag guarded". `agent-board-toolkit-runtime-check`'s `--reference` is the live
#     instance — it guards with `"${2:?…}"` and is invisible here. That one is a DELIBERATE
#     exclusion with its own reasoning (`docs/CONSOLIDATION-PLAN.md` § Stage C: that bin validates
#     `_kb-board-lib.sh`, so it must not source it, and its rc 1 is fixed in place by that), not a
#     gap this gate is failing to report. What is invisible is the SHAPE, whatever its reason.
#   * Whether a listed flag is actually DRIVEN by the block. The list is the block's own claim
#     about what it covers; this only holds that claim level with the bin.
#   * Anything about behaviour. It compares NAMES.
#
# awk rather than grep: resolving rule 3 needs a backward walk over the file, which a
# line-oriented match cannot do, and that walk has to skip comment lines — a header narrating
# `--dls) require_value "$1"` is prose, not an arm.

# _value_flags <bin-path> — the flags <bin> guards, derived from the file, C-collated, deduped.
_value_flags() {
    awk '
    function add_pattern(pat,   k, i, t, tok) {
        k = split(pat, tok, /\|/)
        for (i = 1; i <= k; i++) {
            t = tok[i]
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", t)
            if (t ~ /^--?[A-Za-z0-9][A-Za-z0-9-]*$/) { out[t] = 1; got = 1 }
        }
    }
    # arm_pattern <line> — the case-arm pattern this line opens, or "" if it opens none.
    function arm_pattern(L,   p) {
        if (L !~ /\)/) return ""
        p = L; sub(/\).*$/, "", p)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", p)
        return (p ~ /^--?[A-Za-z0-9][A-Za-z0-9|_-]*$/) ? p : ""
    }
    { lines[NR] = $0 }
    END {
        for (i = 1; i <= NR; i++) {
            L = lines[i]
            if (L ~ /^[[:space:]]*#/) continue
            if (L !~ /(^|[^A-Za-z0-9_])(kb_)?require_value[[:space:]]/) continue
            got = 0
            if (match(L, /(kb_)?require_value[[:space:]]+"--[A-Za-z0-9][A-Za-z0-9-]*"/)) {
                # `^[^"]*"`, never `^.*"`: a greedy prefix eats through BOTH quotes and
                # leaves the empty string, which reads as "this call site resolved to nothing".
                s = substr(L, RSTART, RLENGTH); sub(/^[^"]*"/, "", s); sub(/"$/, "", s)
                out[s] = 1; continue
            }
            p = arm_pattern(L)
            if (p != "") { add_pattern(p); if (got) continue }
            for (j = i - 1; j >= 1 && j >= i - 40; j--) {
                P = lines[j]
                if (P ~ /^[[:space:]]*#/) continue
                p = arm_pattern(P)
                if (p != "") { add_pattern(p); break }
                if (match(P, /==[[:space:]]*"?--[A-Za-z0-9][A-Za-z0-9-]*"?/)) {
                    s = substr(P, RSTART, RLENGTH); sub(/^[^-]*--/, "--", s); gsub(/["[:space:]]/, "", s)
                    out[s] = 1; got = 1; break
                }
                # the arm above ended, or the construct did: this call site is in neither, so
                # stop walking rather than attribute it to an unrelated flag further up.
                if (P ~ /;;[[:space:]]*$/ || P ~ /^[[:space:]]*(esac|fi|done)[[:space:]]*$/) break
            }
            if (!got) out["UNRESOLVED:" i] = 1
        }
        for (k in out) print k
    }' "$1" | LC_ALL=C sort -u
}

# expect_value_flags <bin-path> <flag>... — two-way parity between the flags <bin> GUARDS and
# the flags the calling block names. Reds in BOTH directions, which is the whole point: a flag
# the bin grew and this test never heard of, and a flag this test still names after the bin
# dropped it. `comm` validates its inputs' order in the AMBIENT locale, so both sides are
# pinned to C alongside their producers — en_US.UTF-8 ignores punctuation in its primary pass
# and orders `-`-bearing tokens differently from codepoint order.
expect_value_flags() {
    local bin="$1"; shift
    local name derived listed
    _need -r "$bin"
    name="$(basename "$bin")"
    derived="$(_value_flags "$bin")"
    listed="$(printf '%s\n' "$@" | awk 'NF' | LC_ALL=C sort -u)"
    # Positive control FIRST: the two legs below are assertions of ABSENCE, and an empty
    # derivation — a moved bin, a renamed guard, an awk that matched nothing — satisfies both
    # while measuring nothing at all.
    eq "$name: the require_value derivation carries real data (positive control)" "false" \
       "$([[ -z "$derived" ]] && echo true || echo false)"
    eq "$name: guarded flag the bin has and this block does not name (add + drive it here)" "" \
       "$(LC_ALL=C comm -23 <(printf '%s\n' "$derived" | awk 'NF') <(printf '%s\n' "$listed" | awk 'NF'))"
    eq "$name: flag named here that the bin no longer guards (drop it)" "" \
       "$(LC_ALL=C comm -13 <(printf '%s\n' "$derived" | awk 'NF') <(printf '%s\n' "$listed" | awk 'NF'))"
}
