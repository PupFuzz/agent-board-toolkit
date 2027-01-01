#!/usr/bin/env bash
# gitignore-secret-family-selftest.sh — the control for `bin/gitignore-secret-family-check`.
#
# WHY THIS FILE EXISTS. The tool's whole value is that it REDS when a secret-bearing .gitignore
# rule's backup family is not covered. A checker that silently derives an empty population, or
# whose sample instantiation resolves to a path nothing matches, reports "no findings" while
# having measured nothing — and that reads exactly like a clean repo. So every resolution rule
# gets a fixture pinning what it MUST see, every non-rule gets a fixture pinning what it must
# NOT see, and the verdict is driven to red and to green in both directions.
#
# THE FIXTURES ARE SYNTHETIC ON PURPOSE. Asserting an expected finding list for this repo's own
# .gitignore would be a hand list of rules — the defect one level up, and the thing the tool
# exists to remove. What is asserted against the REAL tree is the one property that needs no
# list: this repository's own .gitignore passes its own check.
#
# WHAT A GREEN RUN PROVES — the weakest reading the assertions support:
#   * that both classification routes (a keyword in the RULE, a keyword in the COMMENT BLOCK
#     above it) put a rule in the population, and that a comment block does not leak its
#     classification into a later, unrelated block;
#   * that a negation, a directory rule, a keyword-free rule, and a rule that IS itself a
#     backup-affix rule each contribute NO member;
#   * that an uncovered family member reds (rc 1) and naming it in the ignore file greens it;
#   * that a trailing-`*` rule covers its own suffix family, and that the emacs WRAPPER
#     spelling `#<name>#` is NOT covered by any `*.suffix` rule — the shape that made the
#     first pass of this fix incomplete;
#   * that an EMPTY derived population is a REFUSAL (rc 2), not a pass, and that --allow-empty
#     converts it to an explicit answer;
#   * that a family member which is TRACKED is not reported as a finding;
#   * that each fixture whose copy a real `git add -A` stages reds, and that the negations listed under
#     "cannot match a copy" stay green;
#   * that the fixtures under "a rule in a subfolder" and "copies that another rule takes back in"
#     red, each naming the exposed copy or its file, and that a file taken back in alone stays green;
#   * that a `git check-ignore` which fails or answers for only some paths is a refusal, and so is a
#     tracked .gitignore that a sparse checkout left out;
#   * that what only this clone has does not count as coverage: .git/info/exclude, an ignored
#     .gitignore, core.excludesFile, core.ignoreCase, and a GIT_DIR in the environment;
#   * that this repo's own .gitignore currently passes.
# It proves nothing about whether the affix table is COMPLETE — it cannot be, and the tool says
# so — and nothing about what .gitignore any deployed install actually runs.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/_selftest-prelude.sh"

ROOT="$(cd "$HERE/.." && pwd)"
BIN="$ROOT/bin/gitignore-secret-family-check"
_need -x "$BIN"
_mktmp_scratch --home

_n=0
# _fx <gitignore-body> [extra-args...] — build a throwaway repo carrying that .gitignore, run
# the tool in it, and set RC/OUT. Each fixture gets its own repo so no rule leaks between them.
_fx() {
    local body="$1"; shift
    _n=$((_n + 1))
    local d="$TMP/fx$_n"
    mkdir -p "$d"
    git -C "$d" init -q .
    printf '%s\n' "$body" > "$d/.gitignore"
    FX="$d"
    _run "$@"
}
# _run [args...] — run the tool in the last fixture again.
_run() { RC=0; OUT="$("$BIN" --repo "$FX" "$@" 2>&1)" || RC=$?; }
# _sub <folder> <gitignore-body> — add a .gitignore in a subfolder of the last fixture, and run.
_sub() {
    mkdir -p "$FX/$1"
    printf '%s\n' "$2" > "$FX/$1/.gitignore"
    _run
}

echo "== classification route 1 — a keyword in the RULE's own text =="
_fx '.env'
eq "a keyword-bearing rule enters the population" "true" "$(has 'secret-bearing rules derived: 1' "$OUT")"
eq "…and its uncovered family reds"               "1"    "$RC"
eq "…naming the rule that produced it"            "true" "$(has 'UNCOVERED' "$OUT")"
eq "…and tagging WHY it was classified"           "true" "$(has '[rule-text]' "$OUT")"

echo "== classification route 2 — a keyword in the COMMENT BLOCK above the rule =="
_fx '# per-environment secrets live here
.kanban-config'
eq "a keyword-free rule under a secrets heading is classified" "true" "$(has '[comment-block]' "$OUT")"
eq "…and is asserted, not skipped" "true" "$(has 'secret-bearing rules derived: 1' "$OUT")"

echo "== a comment block does NOT leak into the next block =="
# The defect this pins: a flag reset only on a blank line kept the first heading's
# classification alive over every later rule in the file, so `*.pyc` read as secret-bearing.
_fx '# secrets
.env*
# python bytecode
*.pyc'
eq "only the rule under the secrets heading is in the population" "true" \
   "$(has 'secret-bearing rules derived: 1' "$OUT")"

echo "== the negative controls — what must NOT become a member =="
_fx '!/.env'
eq "a NEGATION names no secret to protect" "2" "$RC"
eq "…and refuses rather than reporting clean over nothing" "true" "$(has 'ZERO secret-bearing rules' "$OUT")"
_fx '# secrets
secrets/'
eq "a DIRECTORY rule has no backup sibling" "true" "$(has 'SKIP dir-rule' "$OUT")"
_fx 'build/output.log'
eq "a keyword-free rule with no heading is invisible" "2" "$RC"
_fx '# secrets
.env*
*~
*.bak'
eq "a rule that IS a backup-affix rule is skipped by shape" "true" "$(has 'SKIP affix-rule' "$OUT")"

echo "== the verdict reds and greens in BOTH directions =="
_fx '.env'
eq "a bare literal rule is UNCOVERED" "1" "$RC"
eq "…and the emacs wrapper spelling is among the members named" "true" "$(has '#.env#' "$OUT")"
_fx '.env*'
eq "a trailing-* rule covers its whole SUFFIX family" "false" "$(has '.bak-20260717' "$OUT")"
eq "…but a *.suffix rule can never reach the WRAPPER spelling, so it still reds" "1" "$RC"
eq "…naming exactly that member" "true" "$(has '#.envx#' "$OUT")"
_fx '.env*
\#*#
.#*'
eq "adding the wrapper rules greens it" "0" "$RC"
eq "…over a non-zero assertion count (the run measured something)" "false" \
   "$(has 'family assertions made:       0' "$OUT")"

echo "== an UNESCAPED leading hash is a comment, not a rule — the second-pass defect =="
# `#*#` looks like the fix and does nothing at all. It must not green the wrapper leg.
_fx '.env*
#*#
.#*'
eq "an unescaped \`#*#\` leaves the wrapper member uncovered" "1" "$RC"

echo "== the affix TABLE parses as rows, not as its own prose =="
# THE BUG THIS PINS, measured: the table's provenance notes wrap onto INDENTED continuation
# lines, and a `read -r a _` reader strips leading whitespace — so `\`name (copy)\`` became an
# affix and the tool reported "`name" as an uncovered family member. Prose entering the
# population is the same class the tool exists to catch, one level up.
#
# Two independent counts of the same set: the tool's RUNTIME assertion count, and a count of
# column-0 rows taken from the tool's source here. They are compared, never hard-coded — a
# literal expected number would rot at the next affix added.
rows="$(awk '/^SUFFIX_AFFIXES=/{f=1;next} f && /^.$/{exit} f && /^[.~]/{c++} END{print c+0}' "$BIN")"
eq "witness: the affix table was actually read (non-zero row count)" "false" \
   "$([ "$rows" -eq 0 ] && echo true || echo false)"
_fx '# secrets
.env'
# one secret rule, tried in 3 places (its own folder and two arbitrary ones below it)
# x (rows suffix affixes + 2 wrapper affixes)
eq "runtime assertion count equals 3 places x (the table's column-0 rows + the 2 wrappers)" "true" \
   "$(has "family assertions made:       $((3 * (rows + 2)))" "$OUT")"
# Scoped to the MEMBERS line alone. The remedy prose below it legitimately carries backticks,
# so scanning the whole output asserts nothing about the population — it just reads the advice.
members="$(printf '%s\n' "$OUT" | sed -n 's/.*family members NOT ignored://p')"
eq "witness: a members line was actually captured" "false" \
   "$([ -z "$members" ] && echo true || echo false)"
eq "no derived family member carries a backtick (prose cannot enter the population)" "false" \
   "$(has '`' "$members")"

echo "== the population's own positive control =="
_fx '# nothing secret here
build/'
eq "an EMPTY derived population is a REFUSAL, never a pass" "2" "$RC"
_fx '# nothing secret here
build/' --allow-empty
eq "…and --allow-empty turns it into an explicit answer" "0" "$RC"
eq "…that says so on the record" "true" "$(has 'ZERO secret-bearing rules derived' "$OUT")"

echo "== a TRACKED family member is not a finding =="
# `git check-ignore` suppresses INDEXED paths and answers rc 1 for them — "not ignored" — even
# where a rule plainly matches. Asked in the repository itself, a tracked `.env.example` would be
# reported as an uncovered member, which is a false finding this tool must never emit.
_n=$((_n + 1)); d="$TMP/fxtracked"; mkdir -p "$d"
git -C "$d" init -q .
printf '%s\n' '# secrets' '.env*' '\#*#' '.#*' > "$d/.gitignore"
printf 'PLACEHOLDER=dummy\n' > "$d/.envx.bak"
git -C "$d" add -f .gitignore .envx.bak
git -C "$d" -c user.email=t@t.t -c user.name=t commit -qm x
RC=0; OUT="$("$BIN" --repo "$d" 2>&1)" || RC=$?
eq "a tracked family member does not read as uncovered" "0" "$RC"

# The backup block of a repository that covers every copy, wherever it lies.
COVER='*~
*.bak
*.backup
*.bak[-.]*
*.orig
*.rej
*.save*
*.sw[a-p]
*.old
*.tmp
*.copy
*.dpkg-*
*.rpm*
*.ucf-*
*.BACKUP.*
*.LOCAL.*
*.REMOTE.*
*.BASE.*
\#*#
.#*'

echo "== a rule in a subfolder is judged where it stands =="
# `/.env*` covers the root alone; app/.gitignore ignores `.env` there and none of its copies.
_fx '/.env*
/\#*#
/.#*'
eq "witness: the root rules alone are green" "0" "$RC"
_sub app '.env'
eq "copies exposed below a subfolder's .gitignore red" "1" "$RC"
eq "…naming the rule in the subfolder" "true" "$(has 'UNCOVERED  app/.gitignore:1' "$OUT")"
eq "…and the file whose copies are exposed" "true" "$(has 'sample: app/.env' "$OUT")"
_fx "$COVER"
_sub app '/.env'
eq "a subfolder rule that no root rule matches is resolved, and green" "0" "$RC"
_fx "$COVER"
_sub 'my app' '.env'
eq "a folder name with a space is read as one folder" "0" "$RC"
eq "…and its rule is in the population" "true" "$(has 'secret-bearing rules derived: 1' "$OUT")"
_fx ".env
/*.bak
$(printf '%s\n' "$COVER" | sed '/^\*\.bak$/d')"
eq "a root-anchored backup rule does not cover copies in a folder below" "1" "$RC"
eq "…naming the copy" "true" "$(has 'family members NOT ignored: .bak' "$OUT")"

_fx "**/config/.env*
$COVER"
_sub app '!*.bak'
eq "a rule with a folder part is tried below another .gitignore" "1" "$RC"
eq "…naming the file there" "true" "$(has 'sample: app/config/.env' "$OUT")"
_fx "apps/*/config/.env*
$COVER"
_sub apps/web '!*.bak'
eq "…also when that .gitignore lies inside the folder part" "1" "$RC"
eq "…naming the file there" "true" "$(has 'sample: apps/web/config/.env' "$OUT")"
_fx '/config/**/.env
/config/.env*
/config/.#*
/config/\#*#'
eq "a rule with \`**\` in the middle is tried in a folder it stands for" "1" "$RC"
eq "…naming the file there" "true" "$(has 'sample: config/any/folder/.env' "$OUT")"
_fx "$COVER
.env*"
_sub app '!*.bak
/*.bak'
eq "a copy hidden in one folder and taken back in below it reds" "1" "$RC"
eq "…naming the file there" "true" "$(has 'sample: app/any/folder/.env' "$OUT")"

echo "== copies that another rule takes back in =="
_fx ".env*
$COVER
!.env.bak"
eq "a copy taken back in by a later rule reds" "1" "$RC"
eq "…naming the copy" "true" "$(has 'family members NOT ignored: .bak' "$OUT")"
_fx ".env*
$COVER
!.env.prod.bak"
eq "a copy of a file that only the negation names reds" "1" "$RC"
eq "…naming that file" "true" "$(has 'sample: .env.prod' "$OUT")"
_fx "config/.env*
$COVER
!.env.prod.bak
!/.env.prod.orig"
eq "a later anchored negation does not undo what an earlier one holds for" "1" "$RC"
eq "…naming the file" "true" "$(has 'sample: config/.env.prod' "$OUT")"
_fx ".env*
$COVER
!.env.prod.bak
/.env*"
eq "a copy taken back in everywhere and hidden again in the root alone reds" "1" "$RC"
eq "…naming the file below the root" "true" "$(has '/.env.prod' "$OUT")"
for neg in '!*.prod.bak' '!*_prod.bak' '!\#*_prod#'; do
    _fx ".env*
$COVER
$neg"
    eq "$neg takes back copies that cannot be named, and reds" "1" "$RC"
    eq "…as UNRESOLVED, with the rule" "true" "$(has "UNRESOLVED .gitignore:22  $neg" "$OUT")"
done
_fx "build/x
$COVER
!*.prod.bak" --allow-empty
eq "…but not where no rule names a secret file" "0" "$RC"
_fx ".env*
$COVER
!*/.env.tmp"
eq "a negation whose folder is a wildcard reds, not a refusal" "1" "$RC"
eq "…naming the copy" "true" "$(has 'family members NOT ignored: .tmp' "$OUT")"
_fx ".env*
$COVER"
_sub app '!*.bak'
eq "a copy taken back in by a subfolder's .gitignore reds" "1" "$RC"
eq "…in that folder" "true" "$(has 'sample: app/.env' "$OUT")"
_fx ".env
$COVER
!.env"
eq "a rule whose own file is taken back in reds" "1" "$RC"
eq "…saying so" "true" "$(has 'the file itself is NOT ignored: .env' "$OUT")"

echo "== a copy that a real git add -A takes is never reported as ignored =="
# _exposed <copy> <rules> — git is the judge: the fixture counts only if git stages the copy.
_exposed() {
    _fx "$2"
    mkdir -p "$FX/$(dirname "$1")"; echo "not a real secret" > "$FX/$1"
    git -C "$FX" add -A
    eq "witness: git stages $1 with ${2//$'\n'/ }" "$1" "$(git -C "$FX" ls-files -- "$1")"
    eq "…and the check reds" "1" "$RC"
}
WRAP='\#*#
.#*'
for neg in '!*.prod.*' '!.e*d.bak' '!.env.pro?.bak' '!.env.prod.ba[k]' '!*' '!*k' '!**/.env.prod*'; do
    _exposed .env.prod.bak ".env*
$WRAP
$neg"
    eq "…as UNRESOLVED, with the rule" "true" "$(has "UNRESOLVED .gitignore:4  $neg" "$OUT")"
done
_exposed credentials.config.bak "credentials*
$WRAP
!*.config.*"
_exposed '.#credentials.json' "credentials*
$WRAP
!.*.json"
_exposed secrets/sub/key.bak 'secrets/**
!secrets/sub/
!secrets/sub/*.bak'
_exposed secrets/sub/key.bak 'secrets/**
!secrets/sub/
!secrets/sub/key.bak'
eq "…naming the file whose copy is taken back in" "true" "$(has 'sample: secrets/sub/key' "$OUT")"
_exposed app/.env.bak '.env
/*
!/.gitignore
!/app'
_exposed a/b/c/.env.bak ".env
/.env*
*/.env*
*/*/.env*
$WRAP"
_exposed a/.env.bak ".env
/.env*
*/*/**/.env*
$WRAP"
_exposed b/.env.bak ".env
/.env*
a*/**/.env*
$WRAP"
# A rule that names only folders hides the copies below them, and not those in another folder.
_exposed a/.env.bak ".env
/.env*
*/folder/
$WRAP"
_exposed Docs/config/.env.bak '**/config/.env
/config/
[a-z]*/**/config/'
# A rule that hides one folder, whose name the check could have picked for its own test.
for dir in 'folder/' 'any/' 'f*/' 'a*/' '*older/' '???/' '=*/'; do
    _exposed b/.env.bak ".env
/.env*
$dir
$WRAP"
done
_exposed apps/b/.env.bak '/apps/*/.env
x/'

_exposed .env.backup ".env
$(printf '%s\n' "$COVER" | sed '/^\*\.backup$/d')"
eq "…naming that copy alone" "true" "$(has 'family members NOT ignored: .backup'$'\n' "$OUT"$'\n')"
_exposed .env.backup ".env*
$WRAP
!*.backup"

echo "== a rule that hides every folder below covers the copies in them =="
for dir in '*/' '/*/' '?*/'; do
    _fx ".env
/.env*
$dir
$WRAP"
    mkdir -p "$FX/b"; : > "$FX/b/.env.bak"
    git -C "$FX" add -A
    eq "witness: git stages no copy in a folder with $dir" ".gitignore" "$(git -C "$FX" ls-files)"
    eq "…and the check stays green" "0" "$RC"
done
_exposed app/.env.bak ".env
/.env*
*/
!/app/
$WRAP"

echo "== a negation that cannot match a copy stays green =="
for neg in '!*.example' '!.env.*.example' '!**/*.sample' '!docs/*.md' '!*/' '!**/build*/' '!credentials/' \
           '![Bb]in/' '!*.json' '!/src/'; do
    _fx ".env*
credentials*
$WRAP
$neg"
    eq "$neg is not a finding" "0" "$RC"
done

echo "== a negation that only might match a copy reds, and the message names a spelling that passes =="
for neg in '![Bb]in' '!?*.json' '!*.[ch]' '!src/**' '!*.*.example' '!*?.json'; do
    _fx ".env*
$WRAP
$neg"
    eq "$neg reds" "1" "$RC"
    eq "…and is told how the name may start" "true" "$(has 'not start with ?, [...], or . and a wildcard, also not after a leading *' "$OUT")"
done

echo "== …and what is meant to be public stays green =="
_fx ".env*
$COVER
!.env.example"
eq "a template taken back in by name is not a finding" "0" "$RC"
_fx "*.pem
$COVER
!tests/*.pem"
eq "a file taken back in without its copies is not a finding" "0" "$RC"
eq "…and is on the record" "true" "$(has 'RE-INCLUDED' "$OUT")"
_fx ".env
$COVER
.env*"
eq "a rule overlapped by a later one is judged by what git ignores" "0" "$RC"

echo "== a [...] class is read as a class =="
_fx ".env.[ch]
$COVER"
eq "a rule with a class resolves" "0" "$RC"
_fx '.[eE]nv'
eq "a keyword spelled with a class puts the rule in the population" "true" \
   "$(has 'secret-bearing rules derived: 1' "$OUT")"
_fx '.en[tv]*'
eq "…also when the keyword needs a later character of the class" "true" \
   "$(has 'secret-bearing rules derived: 1' "$OUT")"
_fx '*.py[cod]
[Bb]in/
[Oo]bj'
eq "a class that spells no keyword leaves the rule out" "2" "$RC"
eq "…with none in the population" "true" "$(has 'secret-bearing rules derived: 0' "$OUT")"

echo "== an ignore rule that only this clone has is not coverage =="
_fx '.env'
mkdir -p "$FX/.git/info"
printf '%s\n' "$COVER" > "$FX/.git/info/exclude"
_run
eq "rules in .git/info/exclude do not green the check" "1" "$RC"
_fx '.env
/app/.gitignore'
_sub app "$COVER"
eq "an ignored, untracked .gitignore is not read" "true" "$(has 'scanned      1 .gitignore' "$OUT")"

printf '%s\n' "$COVER" > "$TMP/personal-ignore"
printf '[core]\n\texcludesFile = %s\n' "$TMP/personal-ignore" > "$TMP/excludes.config"
printf '[core]\n\tignoreCase = true\n' > "$TMP/ignorecase.config"
_fx '.env'
RC=0; OUT="$(GIT_CONFIG_GLOBAL="$TMP/excludes.config" "$BIN" --repo "$FX" 2>&1)" || RC=$?
eq "rules in a personal ignore file do not green the check" "1" "$RC"
_fx ".env
$(printf '%s\n' "$COVER" | sed 's/^\*\.old$/*.OLD/')"
RC=0; OUT="$(GIT_CONFIG_GLOBAL="$TMP/ignorecase.config" "$BIN" --repo "$FX" 2>&1)" || RC=$?
eq "core.ignoreCase does not make a rule in capitals cover a copy" "1" "$RC"
eq "…naming the copy" "true" "$(has 'family members NOT ignored: .old' "$OUT")"
_fx '.env'
mkdir -p "$FX/.git/info"
printf '%s\n' "$COVER" > "$FX/.git/info/exclude"
RC=0; OUT="$(cd "$FX" && GIT_DIR="$FX/.git" GIT_WORK_TREE="$FX" "$BIN" 2>&1)" || RC=$?
eq "GIT_DIR in the environment, as in a hook, does not bring those rules back" "1" "$RC"
eq "…and the copies are named" "true" "$(has 'family members NOT ignored: ~' "$OUT")"

echo "== a .gitignore that a sparse checkout left out is a refusal =="
_fx ".env*
$COVER"
_sub app '!*.bak'
mkdir -p "$FX/web"; : > "$FX/web/x"
git -C "$FX" add .
git -C "$FX" -c user.email=t@t.t -c user.name=t commit -qm x
git -C "$FX" sparse-checkout set web
_run
eq "a tracked .gitignore outside the sparse checkout is rc 2" "2" "$RC"
eq "…and is named" "true" "$(has 'app/.gitignore is left out of this sparse checkout' "$OUT")"

echo "== findings are shown also when nothing could be checked =="
# git skips a byte order mark at the start of the file; this tool reads it as part of the name.
_fx $'\xef\xbb\xbf.env*'
eq "a repository whose only secret rule is UNRESOLVED reds" "1" "$RC"
eq "…and names the rule" "true" "$(has 'UNRESOLVED .gitignore:1' "$OUT")"

echo "== a submodule is named, not judged =="
_fx ".env
$COVER"
git -C "$FX" update-index --add --cacheinfo "160000,1111111111111111111111111111111111111111,vendor/lib"
_run
eq "a repository with a submodule keeps its own verdict" "0" "$RC"
eq "…and says that the submodule was not checked" "true" "$(has 'NOT CHECKED  vendor/lib' "$OUT")"

echo "== a git command that fails is a refusal, not a finding =="
_fx ".env
$COVER"
mkdir -p "$TMP/failing-git"
cat > "$TMP/failing-git/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do [ "\$a" != check-ignore ] || exit 128; done
exec "$(command -v git)" "\$@"
EOF
chmod +x "$TMP/failing-git/git"
RC=0; OUT="$(PATH="$TMP/failing-git:$PATH" "$BIN" --repo "$FX" 2>&1)" || RC=$?
eq "a failed git check-ignore is rc 2" "2" "$RC"
eq "…and is named as the cause" "true" "$(has 'git check-ignore failed (rc 128)' "$OUT")"
# <what git answers> — nothing at rc 1, or the first bytes of the answer at rc 0.
for cut in 'cat >/dev/null; exit 1' "\"$(command -v git)\" \"\$@\" | head -c 200; exit 0"; do
    cat > "$TMP/failing-git/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do [ "\$a" != check-ignore ] || { $cut; }; done
exec "$(command -v git)" "\$@"
EOF
    RC=0; OUT="$(PATH="$TMP/failing-git:$PATH" "$BIN" --repo "$FX" 2>&1)" || RC=$?
    eq "an incomplete answer (${cut##*; }) is rc 2" "2" "$RC"
    eq "…and is named as the cause" "true" "$(has 'git check-ignore gave no answer about' "$OUT")"
done

echo "== usage / refusal surface =="
RC=0; OUT="$("$BIN" --repo "$TMP" 2>&1)" || RC=$?
eq "a directory that is not a git work tree is a refusal" "2" "$RC"
RC=0; OUT="$("$BIN" --bogus 2>&1)" || RC=$?
eq "an unknown option is rc 2" "2" "$RC"
RC=0; OUT="$("$BIN" --help 2>&1)" || RC=$?
eq "--help exits 0" "0" "$RC"
eq "…and reproduces the file's own header" "true" "$(has 'THE TWO DERIVATIONS, STATED' "$OUT")"

echo "== against the real tree: this repository's own .gitignore passes its own check =="
RC=0; OUT="$("$BIN" --repo "$ROOT" 2>&1)" || RC=$?
eq "the toolkit's own .gitignore covers every derived family member" "0" "$RC"
# The witness, first: a green verdict over a population of zero would satisfy the line above
# while measuring nothing, and this repo's .gitignore is exactly the artifact whose rules could
# be renamed out from under the predicate.
eq "witness: the real-tree run derived a non-empty population" "false" \
   "$(has 'secret-bearing rules derived: 0' "$OUT")"
eq "witness: …and made assertions against it" "false" \
   "$(has 'family assertions made:       0' "$OUT")"

_summary "gitignore-secret-family-selftest"
