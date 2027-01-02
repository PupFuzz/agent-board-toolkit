#!/usr/bin/env bash
# canonicalize-source-copies-selftest.sh — the copies of the server's `canonicalizeSource` rule in
# bin/adopt-to-dl and bin/promote-released-cards: where they are, and that they behave alike.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
_mktmp_scratch

echo "== 3d. LOCATING the canonicalizeSource MIRRORS under bin/ — BEST-EFFORT; § 3e is what BINDS them (card#8538) =="
# WHY THIS EXISTS. `canonicalizeSource` is the kanban server's rule, and this repo carries THREE
# copies of it across two vendored bins that must not share an implementation. Two hand-kept
# comments — one per bin — claim to enumerate every copy, and until this leg that comment WAS the
# mechanism. It failed the way a comment fails: a FOURTH copy was minted in
# `bin/promote-released-cards` (the $GITHUB_REPOSITORY side of the identity check in § 7),
# byte-identical to the config-side copy six lines of comment away, and both censuses went stale
# in the same commit with nothing red. That copy is gone — `src_canon` is the one shell spelling
# and both sides call it — and this leg is what catches the next one WHEN THE PREDICATE BELOW CAN
# SEE IT, which is a real guarantee and a bounded one; the bound is stated below, not implied. A
# census that enumerates copies with no check behind it is a comment, not a contract; the cost is
# not theoretical, since card#8421 already forced one correction to this rule across this pair.
#
# ⛔ AN INCLUSION LIST FAILS OPEN, AND THAT IS WHY THE NAMED HALF OF THIS PREDICATE IS
# DELIBERATELY OVER-BROAD — the SPELLED half is still one, and says so below.
# This leg's predicate has been an ALLOW-LIST OF SPELLINGS twice, and both times a legal fifth
# mirror walked through it while the leg answered rc 0. First it was two spellings
# (`tr '[:upper:]' '[:lower:]'` and `ascii_downcase`), covering 5 of the 12 folds present, and
# `${SOURCE_ALT,,}` defeated it. Then it was a 16-row table of constructs, derived per language
# — and `${1,,}`, `${1@L}`, `tr "A-Z" "a-z"`, `tr -- 'A-Z' 'a-z'` and a `perl -pe '$_=lc'` after
# a `then` all defeated THAT, each minted into the real bin, each answering rc 0 / 0 FAIL / 344
# ok. Four of those five are inside rows the table claimed: the rows required an
# IDENTIFIER-shaped parameter name, or a single-quoted `tr` operand. The lesson is structural
# rather than about the missing cells: an allow-list of spellings can always be defeated by a
# spelling nobody listed, and the control that was supposed to prove otherwise minted THE ROW'S
# OWN SAMPLE — which demonstrates that the sample matches its own regex, never that the regex
# covers the construct. A control that cannot fail for the property it appears to guarantee is
# the same defect this whole section exists to catch, sitting inside the catcher.
#
# So the polarity was flipped — ON THE NAMED HALF, and that is where the good news stops. NAMED
# is genuinely over-broad now: bare substrings, no command position, no language, 22 admitted
# lines under `bin/`, each declared below by name and reason. It has not been defeated. THE
# SPELLED HALF NEVER GOT THE SAME TREATMENT, and what follows is the account of what that leaves
# rather than a claim that nothing is left.
#
# ⛔ § 3d LOCATES MIRRORS ON A BEST-EFFORT BASIS; IT DOES NOT BOUND THE SET. `_FOLD_SPELLED`'s
# alphabet arms are an INCLUSION LIST of three tokens — `A-Z`, `ABCDEFGHIJKLMNOPQRSTUVWXYZ` and
# `[:upper:]` — so a `tr` whose alphabets are written some other way is a real, legal, literal
# case fold that this predicate scores 0. Six such spellings are known, measured against the
# predicate below rather than reasoned about:
#     tr '\101-\132' '\141-\172'          octal alphabets — and the LOCALE-SAFE `tr` idiom,
#                                         since a letter RANGE is collation-dependent, so this
#                                         is what a careful author writes
#     tr 'A-MN-Z' 'a-mn-z'                one `tr`, both operands literal, no `A-Z` substring
#     tr 'A-M' 'a-m' | tr 'N-Z' 'n-z'     two stages, four literal operands
#     sed 's/A/a/g;s/B/b/g;...'           a per-character mapping written out
#     awk '{ gsub(/A/, "a"); ... }'       the same, one interpreter over
#     a `case`-per-letter mapping         the same, in bash
# ⛔ READ THAT AS A DECLARED RESIDUAL, NOT AS SIX MISSING CELLS. Three consecutive rounds of this
# leg were each closed by adding the spellings the round before had missed, and each next round
# found more; a widening to cover these six was costed and REFUSED for exactly that reason. An
# inclusion list cannot be finished, so this one is DECLARED instead of extended — and the six
# are named here so that a maintainer auditing against this section gets the question rather than
# the confidence.
#
# ⭐ SO IF YOU CAME HERE FOR A GUARANTEE, THE ONE THAT EXISTS IS § 3e'S — AND IT IS BOUNDED TOO.
# § 3d asks "are there more copies than the censuses name", usefully but not completely. § 3e asks
# the question card#8421 actually posed, "do the copies AGREE", and answers it properly: it
# extracts the THREE NAMED copies from the shipped files and EXECUTES them over one corpus, so a
# divergence between them reds whatever spelling minted it — drop `| ascii_downcase` from the jq
# copy and § 3e reds while nothing here moves. ⛔ ITS POPULATION IS THOSE THREE. An unnamed fifth
# mirror is outside § 3e exactly as it is outside this predicate, so the two sections do NOT close
# each other's gap and must not be read as doing so. § 3d is a locator with a declared residual;
# § 3e is a contract over the copies that are named. Neither is a bound on the copies that are not.
#
# ⛔ WHAT § 3d CANNOT SEE — any one of these escapes:
#   * a fold spelled outside `_FOLD_SPELLED`'s alphabet tokens — the six above, and an OPEN class,
#     which is why this section no longer claims a bound;
#   * a fold whose evidence is not in the file's TEXT: the alphabets held in variables
#     (`tr "$UP" "$LO"`), the mapping computed arithmetically (`chr(ord(c) + 32)`), or the
#     program text assembled at run time. Two of those shapes are minted below and asserted to
#     ESCAPE, which pins THOSE TWO as still-escaping; it does not bound the residual;
#   * a mirror that reaches its fold through a helper defined in ANOTHER file — leg 1 is what
#     reds if a third file under `bin/` starts naming the rule;
#   * any copy outside `bin/`. Out of the population by choice: the two bins are the only
#     vendored standalones carrying the rule.
#
# ⭐ AND WHAT IT IS STILL WORTH, so the demotion does not read as a deletion: the census is
# re-derived from `bin/` on every run instead of trusted from a comment; a named copy that is
# renamed, moved or dropped reds at leg 2 or leg 4; the walk is recursive, so a copy one directory
# down is inside the population; and the battery below keeps, VERBATIM, the spellings that defeated
# this predicate's two allow-list predecessors, so those widenings cannot be quietly undone.
# ⛔ The six spellings named above defeat the CURRENT predicate and are deliberately NOT in that
# battery. Adding them as caught rows is the widening this round refused; adding them as rows
# asserted to ESCAPE would cement the escape as intended behaviour instead of declaring it as a
# limitation. They are declared in prose, where a limitation belongs, and § 3e is what a reader
# who needs more than a declaration should be reading.
BINDIR="$HERE/../bin"

# ── THE PREDICATE ────────────────────────────────────────────────────────────────────────────
# Two disjuncts over one LOGICAL line — backslash continuations are joined before matching, so a
# construct split across a wrapped pipeline is still one subject (a line-scoped predecessor
# missed `tr '[:upper:]' \` / `'[:lower:]'` entirely). Comment lines are dropped.
#
#   NAMED — the line NAMES a lowercase operation. Matched against the line LOWERCASED, so
#     `tolower`, `toLowerCase`, `TOLOWER` and `mb_strtolower` are one case of one rule.
#     `lower`, `downcase` and `casefold` are BARE SUBSTRINGS on purpose — `ascii_downcase`,
#     `.lower()` and `str.lower` all carry one, and requiring a boundary is exactly the
#     over-specification that let the last predicate be defeated. `lc`/`lcase`/`lcfirst` are the
#     one exception: word-bounded on `[^a-z0-9_]`, which is what keeps every `LC_ALL=C` locale
#     pin in this tree out while still admitting perl's `lc` and a variable named `lc`.
#   SPELLED — the line WRITES a fold whose operation it does not name: bash's case-modification
#     operators and `-l` attribute, `sed`/`perl`'s `\L`, `\l` and `y///`, `dd conv=lcase`, and
#     any line carrying an UPPER alphabet and a LOWER alphabet AS TWO OPERANDS. That last one is
#     what catches every `tr` spelling at once, in place of three rows that each pinned a
#     quoting style: two operands need a separator between them, so `A-Z` … `a-z` with a space,
#     quote or slash in between is admitted, while `[A-Za-z]` — which has NOTHING between them —
#     is not. The bash arms are bounded by bash's own grammar rather than by observation: a
#     case-modification expansion is `${`, an optional `#`/`!`, a name, an optional subscript,
#     then `,`; a transform is `@` and one letter before the `}`. `${1,,}` and `${1@L}` — the
#     two the predecessor missed — are inside those bounds, and no cell was added for them.
_FOLD_NAMED='lower|downcase|casefold|[^a-z0-9_](lc|lcase|lcfirst)[^a-z0-9_]|conv=[^[:space:]]*case'
_FOLD_SPELLED='\$\{[#!]?[A-Za-z0-9_@*]+(\[[^]]*\])?,'
_FOLD_SPELLED="$_FOLD_SPELLED"'|\$\{[^}]*@[A-Za-z]\}'
_FOLD_SPELLED="$_FOLD_SPELLED"'|[^[:alnum:]_](declare|typeset|local|readonly)[[:space:]]+-[[:alnum:]]*l[^[:alnum:]]'
_FOLD_SPELLED="$_FOLD_SPELLED"'|\\[Ll][^[:alnum:]]'
_FOLD_SPELLED="$_FOLD_SPELLED"'|A-Z[^[:alnum:]]*[[:space:]/'"'"'"][^[:alnum:]]*a-z'
_FOLD_SPELLED="$_FOLD_SPELLED"'|\[:upper:\][^[:alnum:]]*\[:lower:\]'
_FOLD_SPELLED="$_FOLD_SPELLED"'|[^[:alnum:]_]y/[^/]*/[^/]*/'
_FOLD_SPELLED="$_FOLD_SPELLED"'|ABCDEFGHIJKLMNOPQRSTUVWXYZ'
# awk, not a `grep | grep` chain: the continuation join, the comment exclusion and the two
# matches are one stateless pass. It reads STDIN, so the same predicate answers for a whole file
# and for an extracted block. Both regexes travel through the ENVIRONMENT rather than `-v`,
# because awk expands escape sequences in a `-v` value and half of `_FOLD_SPELLED` is
# backslashes. The line is padded with a space at each end so a word boundary can be written
# `[^[:alnum:]_]` — POSIX ERE has no `\b`.
_fold_count() {
  _N="$_FOLD_NAMED" _S="$_FOLD_SPELLED" awk '
    function admits(l,   s) {
      if (l ~ /^[[:space:]]*#/) return 0
      s = " " l " "
      return (tolower(s) ~ ENVIRON["_N"] || s ~ ENVIRON["_S"]) ? 1 : 0 }
    { line = (cont ? line : "") $0 }
    /\\$/ { cont = 1; sub(/\\$/, "", line); next }
    { cont = 0; n += admits(line) }
    END { if (cont) n += admits(line); print n+0 }'
}
# The sort is LC_ALL=C because the expected block below is written in BYTE order, and this repo
# has already been bitten by a locale-sensitive range (tests/locale-range-guard-selftest.sh):
# under en_US.UTF-8 collation `_shellcheck-pinned` sorts AFTER `promote-released-cards`, so the
# same census would read as a different one on a differently-configured runner. Measured here,
# not assumed — it is how this leg first failed.
# ⛔ THE WALK IS RECURSIVE, AND THAT IS A HOLE THIS ROUND CLOSED. Every predecessor iterated
# `"$d"/*` behind an `[ -f ]`, which SKIPS a directory silently — so a fifth mirror written to
# `bin/helpers/canon.sh` was invisible to every census this leg has ever taken, while leg 1's
# `grep -rl` (recursive) would only have seen it had it also carried the word
# `canonicalizeSource`. `bin/` is flat today, so the expected block below is byte-identical
# either way; what changes is that it stays true the day it is not. `! -type d` rather than
# `-type f` keeps a symlinked member in, which `[ -f ]` also admitted. The key is the path
# RELATIVE to `bin/`, not the basename, so two files with one name cannot merge into one row.
_fold_census() {
  local d="$1" f n
  while IFS= read -r f; do
    n="$(_fold_count < "$f")"
    if [ "$n" -gt 0 ]; then printf '%s=%s\n' "${f#"$d"/}" "$n"; fi
  done < <(find "$d" ! -type d) | LC_ALL=C sort
}

# ── EVERY ADMISSION, DECLARED ────────────────────────────────────────────────────────────────
# An over-broad predicate owes an account of what it over-admits, and this is it. Nothing here
# is subtracted from the census: leg 2 pins the WHOLE population, so an admission that disappears
# reds just as loudly as one that appears.
# ⛔ NO TOTAL IS WRITTEN IN THIS PROSE, DELIBERATELY. Two were ("23 lines" here, a 3/9/10 group
# split below), and BOTH drifted in one release while every assertion in this file stayed green —
# a count in a comment is a restatement of whatever it counted, with nothing to re-derive it. The
# figure lives in leg 2's arithmetic, which recomputes it from `_FOLD_CENSUS_EXPECTED` on every
# run. Read it there, or run this file; do not copy it back up here.
#
# THE MIRROR SET — legs 1 and 3 pin which function each of them lives in:
#   * bin/adopt-to-dl x1            `_ata_canon_source`
#   * bin/promote-released-cards x2 `src_canon` (shell) and the jq `canon_source`
#
# REAL FOLDS THAT ARE NOT MIRRORS. None of them takes a repo slug:
#   * bin/_kb-board-lib.sh x3 — `_kb_looks_like_pasted_secret` folds a candidate TOKEN before
#     matching known credential prefixes, and its awk env-file parser folds a KEY NAME twice for
#     the case-insensitive lookup;
#   * bin/agent-board-toolkit-runtime-check x3 — the same two, mirrored into that vendored bin
#     as `_rc_looks_like_pasted_secret` and its own copy of the parser. That mirroring is
#     deliberate, dispositioned and separately guarded: `docs/CONSOLIDATION-PLAN.md`
#     § Post-program dispositions owns the reasoning (the bin JUDGES the lib, so it must not
#     source it) and `tests/token-duplication-selftest.sh` drives both copies against each other
#     row by row — so it is not a finding to re-raise here;
#   * bin/kbcard x3 — `_kbc_stage_columns` folds a `KB_STAGE_*` VARIABLE NAME and `_kbc_user_name`
#     folds a `KB_USER_*` one (card#9169: the seat→id map behind `patch --assign`, same shape and same
#     reverse-lookup job as the stage map), and `_kbc_twin_score` folds card TITLES before it
#     compares their words (README.md § The twin check). None takes a repo slug;
#   * bin/_shellcheck-pinned x1 — folds `uname -s` into a release-asset name;
#   * bin/release-artifacts-check x1 — folds a CHANGELOG heading for its section selector.
#
# ADMITTED AND NOT A LOWERCASE FOLD AT ALL. This is the price of the polarity, paid openly:
#   * bin/_kb-board-lib.sh x2 and bin/agent-board-toolkit-runtime-check x2 — `local v="${1-}" lc`
#     and the `case "$lc" in` that reads it: a VARIABLE NAMED `lc`, in the two files that
#     genuinely fold beside it. Admitted rather than excluded, because narrowing `lc` to a
#     command position is how `perl -pe '$_=lc'` escaped the predecessor;
#   * bin/kbcard x1 (`_kbc_env_var`, the one owner of the alias→KB_<KIND>_<NAME> spelling) and
#     bin/release-pr-body x2 — `tr '[:lower:]' '[:upper:]'`, the UPPER
#     direction. The NAMED disjunct sees `lower` on either side of the arrow, and there is no
#     cheap way to tell an upper fold from a lower one that a lower fold cannot then be written
#     to evade;
#   * bin/gitignore-secret-family-check x2 — the words `LOWER BOUND` in two report strings;
#   * bin/gitignore-secret-family-check x1 — the letters written out as the characters a `[...]` class
#     is tried with, nothing folded. Declared rather than split, for the reason given below for
#     `repo_from_origin_url`;
#   * bin/gitignore-secret-family-check x1 — `tolower` on an ignore rule, to look for a keyword in it;
#   * bin/kbcard x1 — the word `lowercased` in the `stages` provenance line's report string.
#     That line tells a consumer the names it prints are a KB_STAGE_* variable's SUFFIX,
#     LOWERCASED — describing a fold that happens in `_kbc_stage_columns`, on a different
#     line, which the real-folds group already counts. Rewording it to dodge this predicate
#     would be weakening the check to go green, so it is admitted and declared instead;
#   * bin/kbcard x1 — the word `lowercased` in `stages`' case-collision line (card#10858),
#     which tells the operator why two KB_STAGE_* variables name one column. Same fold, same
#     reason it is declared rather than reworded;
#   * bin/kbcard x1 — the words `spelled lower-case` in the pr_number/pr_url refusal for a
#     `.../PULL/<N>` URL (`pull-case`). It tells the operator the segment must be lower-case, which
#     is what KB_JQ_PR_URL_REF reads; nothing is folded;
#   * bin/kbcard x1 — `${w,,}` in `_kbc_derived_tags`' stderr note, which names the rule-file
#     leading word that matched (`operator`) in lower case for the reader. It folds a word
#     from the rule file for display, not a source, so it is declared rather than reworded;
#   * bin/_kbc-stale-blocker.py x1 — `answered lower down` in the module docstring.
#   * bin/pin-check x1 — the words `lowercase hex digits` in a refusal: they describe the digest that
#     a PIN line must hold, nothing is folded;
#   * bin/card-completeness x1 and bin/release-pr-body x1 — `local al='abc…xyzABC…XYZ'` in
#     `repo_from_origin_url` (card#12169): the ASCII letters written out as a `case`-pattern SET for
#     GitHub's owner/repo charset, nothing folded. They are spelled out rather than written `A-Za-z`
#     because a bash bracket range is a collation range under a UTF-8 locale
#     (tests/locale-range-guard-selftest.sh). Admitted by the `ABCDEFGHIJKLMNOPQRSTUVWXYZ` arm;
#     splitting the literal to dodge it would be weakening the check to go green, so it is declared;
#
# ⛔ NO LANGUAGE CENSUS ANY MORE, AND THAT IS A DELETION, NOT AN OMISSION. The predecessor
# derived the set of LANGUAGES under `bin/` first, purely to bound a per-language construct
# table, and asserted `awk bash jq python3 sed tr`. The table is gone, so that assertion bounds
# nothing — and it was itself defeated: its command-position anchor missed `perl` after `then`,
# after `do`, at an absolute path, through `"$VAR"`, under `xargs`, under `command` and after
# `!` — seven of ten ordinary invocation shapes. Keeping a broken check whose only purpose has
# been removed would be churn that reads as coverage. The predicate above is language-blind by
# construction: it asks what the LINE says, not which interpreter would run it.

# LEG 1 — the bins that NAME the rule are exactly the bins that mirror it. A third file starting
# to carry a copy has to say so here first, which is the cheapest place to catch it.
eq "the bins naming canonicalizeSource are exactly the two that mirror it" \
   "adopt-to-dl promote-released-cards" \
   "$(command grep -rl 'canonicalizeSource' "$BINDIR" | sed 's|.*/||' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"

# LEG 2 — the whole population, per file, as ONE assertion, so a miss names the file that moved.
_FOLD_CENSUS_EXPECTED="$(printf '%s\n' '_kb-board-lib.sh=5' '_kbc-stale-blocker.py=1' \
                                       '_shellcheck-pinned=1' 'adopt-to-dl=1' \
                                       'agent-board-toolkit-runtime-check=5' 'card-completeness=1' \
                                       'gitignore-secret-family-check=4' 'kbcard=8' 'pin-check=1' \
                                       'promote-released-cards=2' 'release-artifacts-check=1' \
                                       'release-pr-body=3')"
eq "every line under bin/ this predicate admits, attributed per file" \
   "$_FOLD_CENSUS_EXPECTED" "$(_fold_census "$BINDIR")"
# …and this is the arithmetic that pins the census TOTAL: it sums the per-file expectations above
# and compares them against one number, so a file added to leg 2 without that number moving reds
# here. ⚠ WHAT IT DOES NOT DO is check the declaration's prose groups against that total — prose
# does not red on its own — which is exactly why no group figures are written up there any more.
eq "the per-file census sums to the declared total" "33" \
   "$(printf '%s\n' "$_FOLD_CENSUS_EXPECTED" | awk -F= '{ n += $2 } END { print n+0 }')"

# LEG 3 — each mirror is WHERE its census says it is. Leg 2's counts alone are satisfied by two
# folds sitting anywhere in the file, which is the state this leg exists to distinguish from.
eq "promote's shell fold is inside src_canon, and only there" "1" \
   "$(_fn_src "$BINDIR/promote-released-cards" src_canon | _fold_count)"
# A FLOOR, not an exact count. The regression this catches is a side that STOPS canonicalizing
# — folds stay at 2 and the caller count drops to 1, which leg 2 cannot see. Pinning it at
# exactly 2 would instead red on a THIRD caller, i.e. on reuse of the primitive that was just
# hoisted, which is the behaviour this whole section exists to encourage.
eq "…and BOTH sides of the identity comparison call it"       "true" \
   "$( [ "$(command grep -c 'src_canon "' "$BINDIR/promote-released-cards")" -ge 2 ] && echo true || echo false )"
eq "promote's jq fold is inside canon_source"                 "1" \
   "$(awk '/def canon_source:/ {f=1} f {print} f && /end;[[:space:]]*$/ {exit}' "$BINDIR/promote-released-cards" | _fold_count)"
eq "adopt-to-dl's fold IS _ata_canon_source"                  "1" \
   "$(awk '/^_ata_canon_source\(\)/ {print}' "$BINDIR/adopt-to-dl" | _fold_count)"

# LEG 4 — the DOC half, which is the half that actually went stale. Every mirror symbol above is
# named in BOTH censuses; a copy added, renamed or hoisted without both being updated reds here
# rather than shipping a census that enumerates a set it no longer describes.
#
# ⛔ WORD-BOUNDED, AND THAT IS A CORRECTION. These arms used the prelude's `has`, a LITERAL
# substring test, and `_ata_canon_source` CONTAINS `canon_source` — so two of the six arms could
# not fail: deleting every standalone mention of the jq def from both censuses still answered
# `true`. `grep -w` is the fix and it is exact here, because `_` is a word constituent to grep,
# so `_ata_canon_source` does not satisfy `-w canon_source`. A herestring, not a pipeline —
# `tests/piped-match-gate-selftest.sh` owns that rule.
_names_sym() { command grep -qw -- "$1" <<< "$2" && echo true || echo false; }
# _redact_sym <symbol> <census> — the control's other half: strip the STANDALONE mentions of
# <symbol> and re-ask. awk with an explicit boundary class, NOT `sed` with `\b`: `\b` is a GNU
# extension, and a control that silently redacted nothing under a BSD sed would answer `true`
# and read as exactly the arm it exists to disprove. Each line is padded so a symbol sitting at
# either end still has a boundary character to match.
_redact_sym() {
  _names_sym "$1" "$(_S="$1" awk '{ s = " " $0 " "
      gsub("[^A-Za-z0-9_]" ENVIRON["_S"] "[^A-Za-z0-9_]", " REDACTED ", s)
      print substr(s, 2, length(s) - 2) }' <<< "$2")"
}
_census_of() { sed -n '/MIRRORS OF/,/^[^#]/p' "$1" | command grep '^#'; }
_PRC_CENSUS="$(_census_of "$BINDIR/promote-released-cards")"
_ATD_CENSUS="$(_census_of "$BINDIR/adopt-to-dl")"
for _sym in src_canon canon_source _ata_canon_source; do
  eq "promote's census names $_sym"     "true" "$(_names_sym "$_sym" "$_PRC_CENSUS")"
  eq "adopt-to-dl's census names $_sym" "true" "$(_names_sym "$_sym" "$_ATD_CENSUS")"
  # CONTROL, per symbol and per census — each of the six arms watched to fail on the one input
  # it exists to reject. `\b` does not match inside `_ata_canon_source`, so redacting
  # `canon_source` leaves the containing symbol intact: exactly the state the old arms passed on.
  eq "control: promote's census with $_sym redacted does NOT name it"     "false" \
     "$(_redact_sym "$_sym" "$_PRC_CENSUS")"
  eq "control: adopt-to-dl's census with $_sym redacted does NOT name it" "false" \
     "$(_redact_sym "$_sym" "$_ATD_CENSUS")"
done

# ── CONTROLS — the instrument discriminates in BOTH directions (canon #9) ────────────────────
_MIRROR_MUT="$TMP/mirror-mutant"
eq "promote-released-cards carries exactly its two mirror folds" "2" \
   "$(_fold_count < "$BINDIR/promote-released-cards")"

# ⭐ THE CAUGHT CORPUS. `<id>|<what the sample must print>|<a sample that must REALLY fold AbC>`.
# ⛔ THIS IS A REGRESSION BATTERY, NOT THE PREDICATE, and that is the whole difference from the
# predecessor. There it was the same table twice — the rows WERE the predicate and the control
# minted each row's own sample, so it could only ever demonstrate that a sample matches its own
# regex. Here the predicate is the two EREs above, written once, and every sample below is an
# independent program that knows nothing about them: an arm reds exactly when a real fold
# escapes the predicate, which is the property the leg claims. The corpus is every construct the
# languages under `bin/` provide, PLUS every spelling that has ever defeated a predecessor of
# this leg — kept verbatim so a widening can never be undone quietly.
# Each row is checked three ways: its expectation is a case-ONLY transform that folded at least
# one character (so a row cannot declare `want=AbC` and certify a construct that folds nothing);
# the sample is EXECUTED and must really fold; and the sample is minted as a fifth mirror inside
# `bin/promote-released-cards`, which must move that file's count by EXACTLY ONE.
# ⚑ SAMPLES WITH A USERLAND FLOOR, NAMED HERE RATHER THAN GUARDED AWAY: `sed-fold-rest`,
# `sed-fold-one` and `perl-lc-after-then` need GNU sed / perl, `dd-lcase` GNU coreutils'
# `conv=lcase`, and the `@L` rows bash >= 5.1 (its own cell below, so an older bash reports the
# FLOOR rather than an unexplained mismatch). On a BSD userland those rows fail naming
# themselves — a loud, self-describing red rather than a silent pass, which is why there is no
# `skip` arm. CI and this repo's reference host are both GNU with perl 5.
_FOLD_ROWS=()
while IFS= read -r _row; do [ -n "$_row" ] && _FOLD_ROWS+=("$_row"); done <<'ROWS'
bash-comma|abc|v=AbC; printf %s "${v,,}"
bash-comma-first|abC|v=AbC; printf %s "${v,}"
bash-comma-positional|abc|f() { printf %s "${1,,}"; }; f AbC
bash-at-L|abc|v=AbC; printf %s "${v@L}"
bash-at-L-positional|abc|f() { printf %s "${1@L}"; }; f AbC
bash-declare-l|abc|declare -l v; v=AbC; printf %s "$v"
bash-typeset-l|abc|typeset -l v; v=AbC; printf %s "$v"
bash-local-l|abc|f() { local -l v=AbC; printf %s "$v"; }; f
tr-posix|abc|printf %s AbC | tr '[:upper:]' '[:lower:]'
tr-range|abc|printf %s AbC | tr -s A-Z a-z
tr-range-dquoted|abc|printf %s AbC | tr "A-Z" "a-z"
tr-range-ddash|abc|printf %s AbC | tr -- 'A-Z' 'a-z'
tr-explicit|abc|printf %s AbC | tr ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz
sed-fold-rest|abc|printf %s AbC | sed 's/.*/\L&/'
sed-fold-one|abc|printf %s AbC | sed 's/\(.\)\(.\)\(.\)/\l\1\l\2\l\3/'
sed-y|abc|printf %s AbC | sed 'y/AC/ac/'
awk-tolower|abc|printf %s AbC | awk '{ printf "%s", tolower($0) }'
jq-ascii-downcase|abc|printf '"AbC"' | jq -rj ascii_downcase
py-lower|abc|python3 -c 'import sys; sys.stdout.write("".join(map(str.lower, "AbC")))'
py-casefold|abc|python3 -c 'import sys; sys.stdout.write("AbC".casefold())'
dd-lcase|abc|printf %s AbC | dd conv=lcase 2>/dev/null
perl-lc-after-then|abc|if true; then perl -pe '$_=lc' <<< AbC | tr -d '\n'; fi
perl-tr-slashed|abc|printf %s AbC | perl -pe 'tr/A-Z/a-z/'
ROWS
eq "this bash can execute the \${v@L} rows (bash >= 5.1)" "true" \
   "$( ((BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] >= 501)) && echo true || echo false )"
for _row in "${_FOLD_ROWS[@]}"; do
  IFS='|' read -r _id _want _sample <<< "$_row"
  eq "row $_id: its expected output is a case-only fold of AbC" "ABC/folded" \
     "$(printf '%s' "$_want" | tr 'a-z' 'A-Z')/$( [ "$_want" != AbC ] && echo folded || echo unfolded )"
  eq "row $_id: the construct really folds case" "$_want" "$(bash -c "$_sample" 2>&1)"
  cp "$BINDIR/promote-released-cards" "$_MIRROR_MUT"
  printf '%s\n' "$_sample" >> "$_MIRROR_MUT"
  eq "row $_id: minted as a fifth mirror it is COUNTED, not missed" "3" "$(_fold_count < "$_MIRROR_MUT")"
done

# THE MUTANT THAT DEFEATED THE TWO-SPELLING PREDICATE, verbatim, as its own named control — a
# new site with nothing removed, against which that predicate answered rc 0, 0 FAIL, § 3d 14/14.
cp "$BINDIR/promote-released-cards" "$_MIRROR_MUT"
cat >> "$_MIRROR_MUT" <<'FIFTH'
SOURCE_ALT="${SOURCE_IN:-}"; SOURCE_ALT="${SOURCE_ALT:0:255}"; SOURCE_ALT="${SOURCE_ALT,,}"
FIFTH
eq "control: the \${SOURCE_ALT,,} mirror that defeated the TWO-SPELLING predicate is counted" "3" \
   "$(_fold_count < "$_MIRROR_MUT")"
# AND THE MUTANT THAT DEFEATED THE 16-ROW TABLE ON A PROPERTY NO ROW HAD: a `tr` fold — a
# construct that table DID carry — split across a backslash continuation. Every predicate this
# leg has had until now read one PHYSICAL line, so the fold was invisible while both halves sat
# in plain sight. It is a wrapped pipeline, which is ordinary style, not an evasion. The operands
# are `A-Z`/`a-z` rather than the POSIX classes ON PURPOSE: a `[:lower:]` operand carries the
# word `lower`, so that half-line matches the NAMED disjunct alone and the arm would pass with
# the continuation join deleted — a control that cannot fail for the property it names, which is
# the defect this whole round removed. With these operands neither half matches anything alone.
cp "$BINDIR/promote-released-cards" "$_MIRROR_MUT"
cat >> "$_MIRROR_MUT" <<'WRAPPED'
SOURCE_ALT="$(printf '%s' "$SOURCE_IN" \
  | tr A-Z \
       a-z)"
WRAPPED
eq "control: a fold SPLIT ACROSS A CONTINUATION is one logical line, and counted" "3" \
   "$(_fold_count < "$_MIRROR_MUT")"
# …and NEITHER HALF is admitted on its own, which is what makes the arm above about the JOIN
# rather than about `tr`.
eq "control: …while neither half of it is admitted alone" "0" \
   "$(printf '%s\n' '  | tr A-Z' '       a-z)' | _fold_count)"
# …and it moves the CENSUS, not merely one file's count — the census is what leg 2 asserts, so
# the two are bound rather than adjacent.
_MUT_BIN="$TMP/mirror-mutant-bin"
rm -rf "$_MUT_BIN"; cp -r "$BINDIR" "$_MUT_BIN"
cp "$_MIRROR_MUT" "$_MUT_BIN/promote-released-cards"
eq "control: …and the per-file CENSUS moves with it" \
   "$(printf '%s\n' "$_FOLD_CENSUS_EXPECTED" | sed 's/^promote-released-cards=2$/promote-released-cards=3/')" \
   "$(_fold_census "$_MUT_BIN")"
rm -rf "$_MUT_BIN"
# ⭐ …AND A COPY IN A SUBDIRECTORY OF `bin/` MOVES IT TOO. This is the arm that would have
# stayed green through every predecessor of this leg: the walk skipped directories, so a mirror
# one level down was outside the population without anything saying so.
rm -rf "$_MUT_BIN"; cp -r "$BINDIR" "$_MUT_BIN"; mkdir -p "$_MUT_BIN/helpers"
printf '%s\n' '#!/usr/bin/env bash' 'canon() { printf %s "${1,,}"; }' > "$_MUT_BIN/helpers/canon.sh"
eq "control: a mirror in a SUBDIRECTORY of bin/ is inside the census" \
   "$(printf '%s\n%s\n' "$_FOLD_CENSUS_EXPECTED" 'helpers/canon.sh=1' | LC_ALL=C sort)" \
   "$(_fold_census "$_MUT_BIN")"
rm -rf "$_MUT_BIN"

# ⭐ TWO NAMED MEMBERS OF THE RESIDUAL, MEASURED. ⛔ THESE ARMS DO NOT BOUND THE RESIDUAL AND
# MUST NOT BE READ AS DOING SO — the residual is an open class (the six spellings named at the top
# of this section escape too, and are not minted here). What these two arms buy is narrower and
# still worth having: each is a REAL fold, executed here, whose INVOCATION LINE carries no evidence
# of a fold, minted the same way as the caught corpus and asserted to move the count by ZERO — so
# if a later widening catches one, its arm reds and the residual paragraph at the top of this
# section has to be revisited in the same commit instead of drifting out of date quietly.
eq "residual: alphabets reached through variables really do fold" "abc" \
   "$(bash -c 'UP=A-Z; LO=a-z; printf %s AbC | tr "$UP" "$LO"' 2>&1)"
cp "$BINDIR/promote-released-cards" "$_MIRROR_MUT"
cat >> "$_MIRROR_MUT" <<'ESCAPE1'
SOURCE_ALT="$(printf '%s' "$SOURCE_IN" | tr "$UP_ALPHA" "$LO_ALPHA")"
ESCAPE1
eq "residual: …and its invocation line ESCAPES, exactly as stated above" "2" \
   "$(_fold_count < "$_MIRROR_MUT")"
eq "residual: an arithmetic fold really does fold" "abc" \
   "$(bash -c 'python3 -c '\''import sys; sys.stdout.write("".join(chr(ord(c)+32) if "A"<=c<="Z" else c for c in "AbC"))'\''' 2>&1)"
cp "$BINDIR/promote-released-cards" "$_MIRROR_MUT"
cat >> "$_MIRROR_MUT" <<'ESCAPE2'
SOURCE_ALT="$(python3 -c 'import sys; sys.stdout.write("".join(chr(ord(c)+32) if "A"<=c<="Z" else c for c in sys.argv[1]))' "$SOURCE_IN")"
ESCAPE2
eq "residual: …and so does an arithmetic one" "2" "$(_fold_count < "$_MIRROR_MUT")"

# ⛔ THE NEGATIVE CONTROLS AN OVER-BROAD PREDICATE OWES. Every `minted ⇒ 3` arm above is
# satisfied by a predicate that matches EVERYTHING, so without these the whole battery is
# vacuous — the same shape as the leg-B defect this round removed, one level up. Each line below
# is a real line of this tree, or one modelled on one, that must NOT be admitted.
while IFS='|' read -r _id _line; do
  cp "$BINDIR/promote-released-cards" "$_MIRROR_MUT"
  printf '%s\n' "$_line" >> "$_MIRROR_MUT"
  eq "negative control: $_id is not admitted" "2" "$(_fold_count < "$_MIRROR_MUT")"
done <<'NEGATIVES'
a fold NAMED in a comment|# a comment naming ascii_downcase and ${v,,} is prose, not a fold
a plain assignment|SOURCE_ALT="$SOURCE_IN"
an LC_ALL=C locale pin|uint_ok2() { local LC_ALL=C; case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; }
an A-Za-z character class|kb_ere_match "$1" '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
a ${!prefix@} name expansion|unset ${!KB_STAGE_@}
a -l flag on another command|NLINES="$(wc -l < "$f")"
NEGATIVES
echo "== 3e. THE THREE canonicalizeSource COPIES, BOUND BY BEHAVIOUR: one corpus, all three (card#8538) =="
# WHY NAME AND COUNT ARE NOT ENOUGH, and why this section exists beside § 3d rather than instead
# of it. § 3d LOCATES copies — it checks that the three the censuses name are where they say, and
# it catches a fourth spelled in a way its predicate admits; it is best-effort and says so, and a
# copy spelled outside that predicate is invisible to it. This section is the one that does not
# depend on any of that, because it does not read for a spelling at all. What it covers is also
# the class that has already cost this repo a defect: card#8421's divergence was BEHAVIOURAL, between two copies that were
# both present, both named and both counted (the `.GIT` casing). Concretely, what a divergence
# buys here is a SILENT ZERO in both directions — a `src_canon` ↔ `canon_source` disagreement
# over the admitted charset makes the config and card sides of promote's ONE comparison answer
# differently, so a release promotes 0 at rc 0 or promotes another repo's cards; an
# `_ata_canon_source` disagreement makes the source STAMPED at adopt time unmatchable at promote
# time, the same zero one bin over. This is § 3c's one-corpus-through-both pattern, applied to
# the folds instead of to the accept set.
#
# THE COPIES ARE DRIVEN, NOT READ. Each is extracted from the shipped file by the same awk § 3d
# uses to locate it, and executed — the two shell copies in a FRESH bash, so nothing this harness
# has defined can stand in for them, and the jq def as a program string, which is the only way it
# is ever reachable (a bash function cannot be called from inside `jq`, which is exactly why the
# copy exists).
#
# THE CORPUS IS RESTRICTED TO VALUES `kb_is_repo_slug` ADMITS, AND THAT IS THE CONTRACT, not a
# convenience: `_ata_canon_source` deliberately omits the trim and the 255-cap because its
# caller's gate has already refused every value either would change. Over that set all three must
# agree EXACTLY. The two omissions are then asserted SEPARATELY and in both directions as the
# DECLARED divergence, so unifying the copies by accident reds here rather than passing quietly.
_SRC_CANON_SRC="$(_fn_src "$BINDIR/promote-released-cards" src_canon)"
_ATA_CANON_SRC="$(awk '/^_ata_canon_source\(\)/ {print; exit}' "$BINDIR/adopt-to-dl")"
_JQ_CANON_SRC="$(awk '/def canon_source:/ {f=1} f {print} f && /end;[[:space:]]*$/ {exit}' "$BINDIR/promote-released-cards")"
eq "the three copies were all extracted (non-empty)" "yes yes yes" \
   "$( [ -n "$_SRC_CANON_SRC" ] && printf yes || printf no
      [ -n "$_ATA_CANON_SRC" ] && printf ' yes' || printf ' no'
      [ -n "$_JQ_CANON_SRC" ] && printf ' yes' || printf ' no' )"
# <function source> <function name> <value> — a fresh shell per call.
_fold_sh() { bash -c 'eval "$1"; "$2" "$3"' _ "$1" "$2" "$3"; }
# The jq def with `// ""` on the tail: `canon_source` answers null for a value that canonicalizes
# to nothing, and the shell copies answer the empty string; rendering null as "" is what makes
# the two comparable rather than papering over a difference (the empty row below pins it).
_fold_jq() { jq -rn --arg v "$1" "$_JQ_CANON_SRC (\$v | canon_source) // \"\""; }

while IFS= read -r _v; do
  [ -n "$_v" ] || continue
  _v="${_v#|}"
  _want="$(_fold_sh "$_SRC_CANON_SRC" src_canon "$_v")"
  eq "corpus '$_v' → jq canon_source agrees with src_canon"        "$_want" "$(_fold_jq "$_v")"
  eq "corpus '$_v' → _ata_canon_source agrees with src_canon"      "$_want" \
     "$(_fold_sh "$_ATA_CANON_SRC" _ata_canon_source "$_v")"
done <<'FOLDROWS'
|acme/widget
|ACME/Widget
|ACME/WIDGET
|AcMe/WiDgEt
|acme_org/My-Repo
|acme2/WIDGET3
|acme.github/Widget
|acme/widget.GITIGNORE
|A/B
|acme/Widget.js
FOLDROWS
# The empty value, and the one row where the shell copies and the jq def are TYPED differently:
# jq answers `null`, both shell copies answer the empty string, and the rendering above is what
# binds them. Asserted, because a future `// "-"` or a dropped `//` would change what promote
# compares against and nothing else here would see it.
eq "an empty value: src_canon"                     ""     "$(_fold_sh "$_SRC_CANON_SRC" src_canon '')"
eq "an empty value: _ata_canon_source"             ""     "$(_fold_sh "$_ATA_CANON_SRC" _ata_canon_source '')"
eq "an empty value: the jq def answers null"       "null" "$(jq -rn --arg v '' "$_JQ_CANON_SRC (\$v | canon_source) | type")"

# THE TWO DECLARED DIVERGENCES — `_ata_canon_source` omits the trim and the 255-cap. Both are
# asserted in BOTH directions: the two full copies must perform them and the partial copy must
# not, so a well-meaning "fix" that unifies the three reds here and meets the reason first.
_PADDED='  ACME/Widget  '
eq "declared divergence: src_canon TRIMS"          "acme/widget"     "$(_fold_sh "$_SRC_CANON_SRC" src_canon "$_PADDED")"
eq "…and so does the jq def"                       "acme/widget"     "$(_fold_jq "$_PADDED")"
eq "…while _ata_canon_source does NOT"             "  acme/widget  " "$(_fold_sh "$_ATA_CANON_SRC" _ata_canon_source "$_PADDED")"
_LONG="acme/$(printf 'W%.0s' {1..300})"
eq "declared divergence: src_canon CAPS at 255"    "255" "$(_fold_sh "$_SRC_CANON_SRC" src_canon "$_LONG" | wc -c | tr -d ' ')"
eq "…and so does the jq def"                       "255" "$(_fold_jq "$_LONG" | tr -d '\n' | wc -c | tr -d ' ')"
eq "…while _ata_canon_source does NOT"             "305" "$(_fold_sh "$_ATA_CANON_SRC" _ata_canon_source "$_LONG" | wc -c | tr -d ' ')"

# CONTROLS — the corpus DISCRIMINATES, and each control is pinned on the mutant's OWN output
# rather than on "they now differ": a mutation that merely broke the function would also make
# them differ, and would certify nothing. Each mutant must answer the UNFOLDED value exactly,
# which is only true if the harness really reached that copy and the fold really was what moved.
# Each mutation is applied to the EXTRACTED source, never to the file under `bin/`.
eq "control: src_canon with its fold removed answers the UNFOLDED value" "ACME/Widget" \
   "$(_fold_sh "$(printf '%s' "$_SRC_CANON_SRC" | sed "s/LC_ALL=C tr '\[:upper:\]' '\[:lower:\]'/cat/")" src_canon 'ACME/Widget')"
eq "control: the jq def with ascii_downcase removed does the same"       "ACME/Widget" \
   "$(jq -rn --arg v 'ACME/Widget' "$(printf '%s' "$_JQ_CANON_SRC" | sed 's/ | ascii_downcase//') (\$v | canon_source) // \"\"")"
eq "control: _ata_canon_source with its fold removed does the same"      "ACME/Widget" \
   "$(_fold_sh "$(printf '%s' "$_ATA_CANON_SRC" | sed "s/tr '\[:upper:\]' '\[:lower:\]'/cat/")" _ata_canon_source 'ACME/Widget')"

_summary "canonicalize-source-copies-selftest"
