#!/usr/bin/env bash
# canonicalize-source-copies-selftest.sh — the kanban server's `canonicalizeSource` rule is copied
# three times in two tools: `_ata_canon_source` in bin/adopt-to-dl, and `src_canon` (shell) and
# `canon_source` (jq) in bin/promote-released-cards. When two copies disagree, a release matches no
# card and still ends with exit code 0, or it moves the cards of another repository.
#
#   Part 1 finds the copies: each is where the comments in both tools say, and the two patterns below
#          find no other line in these two files that lowercases text.
#   Part 2 runs the copies: all three give the same answer for each name in one list.
#
# WHAT IT DOES NOT FIND:
#   * a copy in any other file, unless that file is under bin/ and contains the word
#     `canonicalizeSource`;
#   * a further copy in these two files whose lowercasing the patterns do not know, such as
#     `tr '\101-\132' '\141-\172'`, `tr 'A-MN-Z' 'a-mn-z'`, a mapping written letter by letter or
#     computed, or alphabets held in variables. Any list of spellings is incomplete.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"
BINDIR="$HERE/../bin"
_need -r "$BINDIR/adopt-to-dl"
_need -r "$BINDIR/promote-released-cards"
_mktmp_scratch

_SRC_CANON_SRC="$(_fn_src "$BINDIR/promote-released-cards" src_canon)"
_ATA_CANON_SRC="$(_fn_src "$BINDIR/adopt-to-dl" _ata_canon_source)"
_JQ_CANON_SRC="$(awk '/def canon_source:/ {f=1} f {print} f && /end;[[:space:]]*$/ {exit}' "$BINDIR/promote-released-cards")"

echo "== 1. the copies are where the comments say, and the patterns find no other in these two files =="
# A line counts when it NAMES a lowercase operation or SPELLS one.
#   NAMED is matched against the lowercased line, as bare substrings: a word boundary would miss
#     `ascii_downcase`. Only `lc`, `lcase` and `lcfirst` need one, because of `LC_ALL=C`. So a message
#     with a word such as "lower" counts too when it is added to one of these two files: raise the
#     expected count for such a message, do not narrow the pattern.
#   SPELLED is bash's case operators and `-l` attribute, `\L`, `\l` and `y///` of sed and perl, and an
#     upper and a lower alphabet as two operands. `[A-Za-z]` has nothing between them and does not count.
_FOLD_NAMED='lower|downcase|casefold|[^a-z0-9_](lc|lcase|lcfirst)[^a-z0-9_]|conv=[^[:space:]]*case'
_FOLD_SPELLED='\$\{[#!]?[A-Za-z0-9_@*]+(\[[^]]*\])?,'
_FOLD_SPELLED="$_FOLD_SPELLED"'|\$\{[^}]*@[A-Za-z]\}'
_FOLD_SPELLED="$_FOLD_SPELLED"'|[^[:alnum:]_](declare|typeset|local|readonly)[[:space:]]+-[[:alnum:]]*l[^[:alnum:]]'
_FOLD_SPELLED="$_FOLD_SPELLED"'|\\[Ll][^[:alnum:]]'
_FOLD_SPELLED="$_FOLD_SPELLED"'|A-Z[^[:alnum:]]*[[:space:]/'"'"'"][^[:alnum:]]*a-z'
_FOLD_SPELLED="$_FOLD_SPELLED"'|\[:upper:\][^[:alnum:]]*\[:lower:\]'
_FOLD_SPELLED="$_FOLD_SPELLED"'|[^[:alnum:]_]y/[^/]*/[^/]*/'
_FOLD_SPELLED="$_FOLD_SPELLED"'|ABCDEFGHIJKLMNOPQRSTUVWXYZ'
# _fold_count — the number of such lines on stdin. A line continued with a backslash is one line, and
# comments do not count. The patterns travel through the environment because awk expands the
# backslashes of a `-v` value.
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

eq "the bins naming canonicalizeSource are exactly the two that hold a copy" \
   "adopt-to-dl promote-released-cards" \
   "$(command grep -rl 'canonicalizeSource' "$BINDIR" | sed 's|.*/||' | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"

eq "adopt-to-dl lowercases on one line in all"          "1" "$(_fold_count < "$BINDIR/adopt-to-dl")"
eq "…and that line is in _ata_canon_source"             "1" "$(_fold_count <<< "$_ATA_CANON_SRC")"
eq "promote-released-cards lowercases on two lines"     "2" "$(_fold_count < "$BINDIR/promote-released-cards")"
eq "…one of them in src_canon"                          "1" "$(_fold_count <<< "$_SRC_CANON_SRC")"
eq "…and one in the jq canon_source"                    "1" "$(_fold_count <<< "$_JQ_CANON_SRC")"
# At least two, not exactly two: a third value that goes through src_canon is no fault.
eq "both sides of promote's repository check call src_canon" "true" \
   "$( [ "$(command grep -c 'src_canon "' "$BINDIR/promote-released-cards")" -ge 2 ] && echo true || echo false )"

# The comment in each tool that lists the copies names all three. `-w`, because `_ata_canon_source`
# contains `canon_source`.
_names_sym() { command grep -qw -- "$1" <<< "$2" && echo true || echo false; }
# _redact_sym <symbol> <comment> — the same question with the whole-word mentions of <symbol> removed.
# Not `sed` with `\b`, which only GNU sed knows: elsewhere it would remove nothing.
_redact_sym() {
  _names_sym "$1" "$(_S="$1" awk '{ s = " " $0 " "
      gsub("[^A-Za-z0-9_]" ENVIRON["_S"] "[^A-Za-z0-9_]", " REDACTED ", s)
      print substr(s, 2, length(s) - 2) }' <<< "$2")"
}
_census_of() { sed -n '/MIRRORS OF/,/^[^#]/p' "$1" | command grep '^#'; }
_PRC_CENSUS="$(_census_of "$BINDIR/promote-released-cards")"
_ATD_CENSUS="$(_census_of "$BINDIR/adopt-to-dl")"
for _sym in src_canon canon_source _ata_canon_source; do
  eq "promote's list of copies names $_sym"     "true" "$(_names_sym "$_sym" "$_PRC_CENSUS")"
  eq "adopt-to-dl's list of copies names $_sym" "true" "$(_names_sym "$_sym" "$_ATD_CENSUS")"
  eq "control: promote's list with $_sym removed does NOT name it"     "false" \
     "$(_redact_sym "$_sym" "$_PRC_CENSUS")"
  eq "control: adopt-to-dl's list with $_sym removed does NOT name it" "false" \
     "$(_redact_sym "$_sym" "$_ATD_CENSUS")"
done

echo "== 1b. controls: a further copy in either file is counted =="
_MIRROR_MUT="$TMP/mirror-mutant"
for _row in adopt-to-dl:2 promote-released-cards:3; do
  { cat "$BINDIR/${_row%:*}"; printf '%s\n' 'SOURCE_ALT="${SOURCE_IN:0:255}"; SOURCE_ALT="${SOURCE_ALT,,}"'; } > "$_MIRROR_MUT"
  eq "control: a further copy in ${_row%:*} raises its count" "${_row#*:}" "$(_fold_count < "$_MIRROR_MUT")"
done

# <id>|<what the sample prints>|<a program that lowercases AbC>. Each is run, so that a row cannot
# stand for a program that lowercases nothing, and then added to a tool, where it must be counted.
# `sed-fold-rest` and `sed-fold-one` need GNU sed, `dd-lcase` GNU coreutils, and two rows need perl:
# without them those rows fail by name.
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
  eq "row $_id: added as a further copy it is COUNTED" "3" "$(_fold_count < "$_MIRROR_MUT")"
done

# `A-Z` and `a-z`, not the POSIX classes: `[:lower:]` contains `lower`, so its half would count alone
# and the check would pass without the joining of continued lines.
cp "$BINDIR/promote-released-cards" "$_MIRROR_MUT"
cat >> "$_MIRROR_MUT" <<'WRAPPED'
SOURCE_ALT="$(printf '%s' "$SOURCE_IN" \
  | tr A-Z \
       a-z)"
WRAPPED
eq "control: a fold SPLIT ACROSS A CONTINUATION is one logical line, and counted" "3" \
   "$(_fold_count < "$_MIRROR_MUT")"
eq "control: …while neither half of it is admitted alone" "0" \
   "$(printf '%s\n' '  | tr A-Z' '       a-z)' | _fold_count)"

# Two of the spellings that are not found. When a wider pattern finds one, its check fails, and the
# list at the top of this file needs correcting.
eq "residual: alphabets reached through variables really do fold" "abc" \
   "$(bash -c 'UP=A-Z; LO=a-z; printf %s AbC | tr "$UP" "$LO"' 2>&1)"
cp "$BINDIR/promote-released-cards" "$_MIRROR_MUT"
cat >> "$_MIRROR_MUT" <<'ESCAPE1'
SOURCE_ALT="$(printf '%s' "$SOURCE_IN" | tr "$UP_ALPHA" "$LO_ALPHA")"
ESCAPE1
eq "residual: …and that line is not counted" "2" \
   "$(_fold_count < "$_MIRROR_MUT")"
eq "residual: an arithmetic fold really does fold" "abc" \
   "$(bash -c 'python3 -c '\''import sys; sys.stdout.write("".join(chr(ord(c)+32) if "A"<=c<="Z" else c for c in "AbC"))'\''' 2>&1)"
cp "$BINDIR/promote-released-cards" "$_MIRROR_MUT"
cat >> "$_MIRROR_MUT" <<'ESCAPE2'
SOURCE_ALT="$(python3 -c 'import sys; sys.stdout.write("".join(chr(ord(c)+32) if "A"<=c<="Z" else c for c in sys.argv[1]))' "$SOURCE_IN")"
ESCAPE2
eq "residual: …and that line is not counted either" "2" "$(_fold_count < "$_MIRROR_MUT")"

# Lines that must not count. Without them, a pattern that matches every line would pass the rows above.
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

echo "== 2. the three copies behave alike =="
# The shell copies run in a fresh bash, so that nothing defined here can stand in for them.
_fold_sh() { bash -c 'eval "$1"; "$2" "$3"' _ "$1" "$2" "$3"; }
# The jq copy answers null for an empty value where the shell copies print nothing; `// ""` makes the
# two comparable.
_fold_jq() { jq -rn --arg v "$1" "$_JQ_CANON_SRC (\$v | canon_source) // \"\""; }

# Only names that `kb_is_repo_slug` accepts: `_ata_canon_source` leaves out the trim and the limit of
# 255 characters, because its caller has already refused every value they would change.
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
eq "an empty value: src_canon"                     ""     "$(_fold_sh "$_SRC_CANON_SRC" src_canon '')"
eq "an empty value: _ata_canon_source"             ""     "$(_fold_sh "$_ATA_CANON_SRC" _ata_canon_source '')"
eq "an empty value: the jq def answers null"       "null" "$(jq -rn --arg v '' "$_JQ_CANON_SRC (\$v | canon_source) | type")"

# That difference is intended, so it is checked from both sides: a change that makes the three copies
# equal fails here.
_PADDED='  ACME/Widget  '
eq "declared divergence: src_canon TRIMS"          "acme/widget"     "$(_fold_sh "$_SRC_CANON_SRC" src_canon "$_PADDED")"
eq "…and so does the jq def"                       "acme/widget"     "$(_fold_jq "$_PADDED")"
eq "…while _ata_canon_source does NOT"             "  acme/widget  " "$(_fold_sh "$_ATA_CANON_SRC" _ata_canon_source "$_PADDED")"
_LONG="acme/$(printf 'W%.0s' {1..300})"
eq "declared divergence: src_canon CAPS at 255"    "255" "$(_fold_sh "$_SRC_CANON_SRC" src_canon "$_LONG" | wc -c | tr -d ' ')"
eq "…and so does the jq def"                       "255" "$(_fold_jq "$_LONG" | tr -d '\n' | wc -c | tr -d ' ')"
eq "…while _ata_canon_source does NOT"             "305" "$(_fold_sh "$_ATA_CANON_SRC" _ata_canon_source "$_LONG" | wc -c | tr -d ' ')"

# Each copy without its lowercasing must answer the name unchanged. "The answers differ" would not be
# enough: a copy that the edit merely broke differs as well.
eq "control: src_canon with its fold removed answers the UNFOLDED value" "ACME/Widget" \
   "$(_fold_sh "$(printf '%s' "$_SRC_CANON_SRC" | sed "s/LC_ALL=C tr '\[:upper:\]' '\[:lower:\]'/cat/")" src_canon 'ACME/Widget')"
eq "control: the jq def with ascii_downcase removed does the same"       "ACME/Widget" \
   "$(jq -rn --arg v 'ACME/Widget' "$(printf '%s' "$_JQ_CANON_SRC" | sed 's/ | ascii_downcase//') (\$v | canon_source) // \"\"")"
eq "control: _ata_canon_source with its fold removed does the same"      "ACME/Widget" \
   "$(_fold_sh "$(printf '%s' "$_ATA_CANON_SRC" | sed "s/tr '\[:upper:\]' '\[:lower:\]'/cat/")" _ata_canon_source 'ACME/Widget')"

_summary "canonicalize-source-copies-selftest"
