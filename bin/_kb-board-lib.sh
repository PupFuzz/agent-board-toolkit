# shellcheck shell=bash
# _kb-board-lib.sh — shared helpers for the agent-board-toolkit's OWN scripts.
#
# CO-VENDORED, not toolkit-only. Every lib-sourcing bin `source`s this as a sibling,
# so a vendor-by-copy consumer MUST copy it too.
#
# ⛔ THE SET IS DERIVED, NEVER LISTED — here or anywhere else. Name it for the version in
# your hand with:
#     grep -lE '^[[:space:]]*source "\$KB_LIB"' bin/*
# That is the same anchored pattern agent-board-toolkit-drift-check's MISSING-LIB probe
# uses, and tests/drift-check-fixture-selftest.sh asserts the pattern still matches a
# real sourcer and still misses a real standalone — so the derivation cannot rot silently
# while the checks keep passing. The FOUR prose lists it replaced (here, ADOPTION.md,
# INSTALL.md section 6b and UPGRADE.md section 3) are gone for cause, three times
# demonstrated: this copy once omitted adopt-to-dl and board-stats — and adopt-to-dl is a
# kb_parse_resp caller, so the omission was load-bearing; the newest bin to join the set,
# gh-code-search, reached only one of them, leaving the rest telling a vendoring consumer
# to copy a set without it; and the pass that deleted three of the four declared the class
# closed against a denominator it had inherited rather than re-derived, so UPGRADE.md
# section 3 — the standing re-vendor recipe INSTALL.md section 6b points at — survived,
# naming six bins while the derivation answered nine.
#
# THAT THIRD DEMONSTRATION IS WHY THIS NOW CARRIES A GATE and not a fifth careful edit:
# tests/lib-set-derivation-selftest.sh runs every published spelling of the derivation
# above against the tree and reds when one answers a different set — or nothing, which is
# how the release note for that pass shipped it, unescaped, matching 0 files — and reds
# when an instruction line ANYWHERE IN THE TREE names members of the set instead of
# deriving them. A list that must be re-synced by hand at every added bin IS the defect;
# a fifth copy would have minted it again, and a hand audit had already proved it can
# miss one. That gate itself shipped scoped to four hand-listed paths in its first
# attempt — the same defect one layer up, since a fifth surface then joined in silence —
# and its population is now derived from the tree on every run, minus a named
# version-history carve-out and a per-line disposition set the check asserts is still
# live. The reversal is recorded in docs/CONSOLIDATION-PLAN.md.
#
# Cited by ANCHOR TEXT, never by line — these four were line numbers and three had
# rotted: INSTALL.md by 62 lines, the drift check by 17, the
# CHANGELOG quote by ~390 (the reason is at fetch_board_cards's parse site below).
# ADOPTION.md has no numbered sections and its "§8" means the Task-tracking
# standard's §8:
#   ADOPTION.md § "Where this fits" — a PM project may vendor these tools; the
#     lib-sourcing bins require _kb-board-lib.sh copied beside them.
#   docs/INSTALL.md § "6b. Non-Actions consumer — vendor + drift-check" — same
#     requirement, with the failure mode.
#   bin/agent-board-toolkit-drift-check, the "MISSING-LIB" probe — flags a
#     lib-sourcing bin vendored without the lib.
#   docs/CHANGELOG.md, the v0.15.0 entry — "Consumers who vendor: re-vendor
#     `promote-released-cards` (#110, diagnostic-only) and `_kb-board-lib.sh`
#     (#103/#106)." (No "[vendor]" tag on it: the only two in that file are
#     v0.14.0's, both for promote-released-cards. v0.11.2/#74 established the
#     co-vendoring requirement itself.)
# (promote-released-cards is the standalone exception: it is vendored and must
# never source this.) This header claimed the opposite until 2026-07-15 — treat any
# change here as having consumer blast radius, because it does.
#
# It is sourced, never executed. It collapses the config-resolution, kanban-API curl
# wrapper, tolerant response parse, whole-board pagination, and DL-canonicalization
# logic that was copy-pasted across the lib-sourcing bins into one definition.
#
# Source it from a sibling toolkit script with:
#   source "$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)/_kb-board-lib.sh"
#
# Conventions honored:
#   - API base ($KBCARD_API) is board-INDEPENDENT: host-level only
#     (~/.kanban-host.env, override $KANBAN_HOST_ENV). A board env that sets it is
#     refused, not honored — see kb_resolve_env.
#   - The resolved API base must be a host somebody DECLARED — $KANBAN_EXPECTED_HOST,
#     the same variable the api_base trust guard reads. An undeclared or mismatched
#     host is a refusal, never a fallback — see kb_require_known_api_host.
#   - Board env is ~/.kanban-<name>-board.env; kanban|dev (and "no --board") map
#     to the kanban-dev board.
#   - Token file is $KBCARD_TOKEN_FILE, DECLARED by a board env, a host env, or the
#     invoking environment; failing all three, the coord credential store's
#     `[kanban] api_token_file` POINTER is discovered. There is NO baked default — see
#     kb_declared_token_file and kb_coord_store_token_file.

if [[ -n "${_KB_BOARD_LIB_LOADED:-}" ]]; then return 0; fi
_KB_BOARD_LIB_LOADED=1
# The KB_BOARD_ID this PROCESS inherited, taken before any board env is sourced. kb_resolve_env
# names it when the board env overrides it; snapshotting per call instead would read a previous
# resolve's published id as "inherited" and warn about the lib's own output.
_KB_INHERITED_BOARD_ID="${KB_BOARD_ID:-}"

# Message prefix; a script may set KB_PROG, else its own basename is used.
_kb_prog() { printf '%s' "${KB_PROG:-${0##*/}}"; }

# --- ASCII-safe pattern matching --------------------------------------------
#
# WHY THESE EXIST — the non-obvious constraint. A bracket RANGE in a bash pattern
# (`[[ $x =~ [0-9] ]]`, and glob `case` arms alike) is a COLLATION range, not an
# ASCII range: it means "every character that sorts between these two in the
# CURRENT locale". Under an ordinary en_US.UTF-8 developer shell — measured on the
# reference host — `^[0-9]+$` matches U+0663 ARABIC-INDIC DIGIT THREE and
# `^[A-Za-z0-9_-]+$` matches é, Ⅳ and ﬁ; the same patterns reject all four under
# LC_ALL=C. Writing the class out longhand (`[0123456789]`) fixes it, but only
# where the class is short enough to stay readable, and it cannot be spelled at all
# for a pattern that arrives in a variable. A POSIX class is NOT the fix:
# `[[:alnum:]]` is locale-defined by construction, and `[[:digit:]]` is ASCII only
# because glibc happens to define it so. Matching under LC_ALL=C is what makes a
# class mean what every reader — and every error message quoting it — already
# thinks it says.
#
# WHAT THIS IS AND IS NOT. It is a MECHANISM (what "digit" means), so it belongs in
# the primitive; the POLICY on a refusal — die, warn, fall back, return an rc —
# stays at each caller, unchanged (docs/CONSOLIDATION-PLAN.md ground rule 5).
#
# kb_ere_match <string> <ere>: `[[ string =~ ere ]]` with ASCII bracket semantics.
# LC_ALL is `local`, so the C locale covers exactly this match and is restored on
# return; BASH_REMATCH is deliberately NOT local, so a caller's captures survive.
kb_ere_match() { local LC_ALL=C; [[ "$1" =~ $2 ]]; }

# kb_is_blank <string>: TRUE when the string carries no text a reader could see — it is empty
# once every ASCII space, tab, CR, LF, VT (\v) and FF (\f) is removed. THE one definition of
# "visually blank" in this toolkit: every lib-sourcing tool's blank verdict asks this (the
# standalone bin/release-artifacts-check cannot source this file; its file-pinned equivalent is
# measured against this set in tests/locale-range-guard-selftest.sh). That selftest's static
# backstop reds a new unpinned hand-rolled verdict in TWO spellings only — `-z`/`-n` over
# `${name//[[:space:]]/}` (or `[[:blank:]]`), and `=~ ^[[:space:]]*$`. Other spellings are NOT
# caught; the selftest's header names the measured misses.
#
# ⛔ THE SET IS SIX LITERAL CHARACTERS INSIDE AN `LC_ALL=C` WINDOW, NOT `[[:space:]]` (card#9337).
# `${v//[[:space:]]/}` asks bash for a LOCALE class, so on identical bytes it answered two ways:
# measured on the reference host, U+2003 EM SPACE and U+3000 IDEOGRAPHIC SPACE are stripped under
# en_US.UTF-8 (the value reads BLANK and is refused) and kept under LC_ALL=C (CONTENT, accepted).
# These six are exactly what `[[:space:]]` means under the C locale, so on a C-locale seat every
# verdict that spelling gave is unchanged; what moves is the UTF-8 seat, where a value made only of
# Unicode blanks is now CONTENT — the one widening, and the one that makes the verdict a property
# of the bytes. Spelled out rather than named because a class name is a set this file does not own.
# U+00A0 is CONTENT under both locales either way. An explicit Unicode-blank list
# would drift with every Unicode revision and cannot be re-derived from anything in this repo.
kb_is_blank() {
    local LC_ALL=C _kib_blank=$' \t\r\n\v\f'
    [[ -z "${1//[$_kib_blank]/}" ]]
}

# kb_is_uint <string>: true iff the string is the CANONICAL decimal spelling of a
# non-negative integer — `0`, or a run of ASCII digits that does not start with one.
# A leading zero is REFUSED: `0`, `1`, `42` accept; `00`, `08`, `010`, `007` refuse.
#
# WHY A LEADING ZERO IS REFUSED RATHER THAN NORMALISED. Every caller feeds the value it
# accepts straight to bash arithmetic (`[[ x -gt 0 ]]`, `[[ a -eq b ]]`, `$(( ))`), and
# bash reads a leading-zero literal as BASE 8 — measured: `[[ 010 -eq 10 ]]` is FALSE
# (010 is 8), and `08` is not a legal octal literal at all, so it dies mid-guard with
# `[[: 08: value too great for base` instead of refusing. That made this predicate answer
# "yes, that is a uint" about a string whose VALUE the next line then got wrong or faulted
# on. This is a PREDICATE: its job is to answer truthfully about the shape it is asked
# about, not to silently reinterpret the caller's spelling — a `010` that means ten and a
# `010` that is a typo are indistinguishable here, and the caller is the only layer that
# knows which. Normalisation therefore stays at the WRITE site (`$((10#$x))` the moment a
# value is accepted), where the tool that owns the input can also say what it did.
#
# `0` itself is still a uint — it is the one spelling of zero. NON-NEGATIVE is the whole
# claim: a caller that needs POSITIVE re-tests with its own `-gt 0` / `-ge 1`, which is the
# policy half and stays at the caller (see the mechanism-vs-policy note above). Multi-zero
# `00` is refused for the same reason as `08`: it is a second spelling of a value that
# already has one, and this predicate vouches for exactly one spelling per value.
kb_is_uint() { kb_ere_match "${1-}" '^(0|[1-9][0-9]*)$'; }

# kb_is_repo_slug <string>: true iff the string is a BARE GitHub `<owner>/<name>` —
# exactly one `/`, both sides non-empty, and only ASCII letters, digits, `.`, `_`
# and `-` either side of it. A `.git` suffix is refused.
#
# WHY THIS IS A PRIMITIVE AND NOT A SHAPE TEST AT EACH CALLER (card#8421). Every
# caller spends this value the same way: it becomes a `<owner>/<name>` segment of a
# GitHub URL or a request path, and — for the adoption path — of BOTH sides of one
# comparison (the placeholder `pr_url` a card is STAMPED with, and the `source=` of
# the by-ref VERIFY that is supposed to prove the stamp correlatable). A spelling
# that gets past the guard therefore derives the SAME garbage on both sides, so the
# verify passes VACUOUSLY: "adopted ⇒ correlatable" certified by a check that could
# not fail. A SHAPE-only predicate (`^[^[:space:]/]+/[^[:space:]/]+$`) is what did
# that — measured, it ACCEPTS `git@github.com:acme/widget` and `acme/*`, which are
# one slash and two non-empty parts apiece. Shape and charset are ONE pair and
# neither half stands alone: the shape admits the scp-style remote, the charset
# admits `acme/a/b`. The pair is spelled here once, as one regex.
#
# `.git` NEEDS ITS OWN ARM, and it is not an oversight that the regex does not carry
# it: `.git` is inside the charset and IS a legal repo-name ending, and ERE has no
# negative lookahead to exclude a suffix with. It is refused because the two
# derivations disagree about it — the server's source canonicalizer does not trim a
# `.git` while `repoFromGitHubUrl` does, so `acme/widget.git` stamps a card whose
# derived source is `acme/widget` and then verifies against `acme/widget.git`: it
# fails LOUD, but only AFTER the write. Refusing here leaves nothing half-applied.
#
# THE ARM IS CASE-INSENSITIVE because the disagreement it encodes is a property of the
# SUFFIX and not of its casing: GitHub `<owner>/<name>` is case-insensitive and the
# server's `repoFromGitHubUrl` is `/i`, so `acme/widget.GIT` derives the same
# `acme/widget` and half-applies exactly as the lowercase spelling does. A
# case-SENSITIVE arm accepted it (card#8421) while the duplicate in
# `bin/promote-released-cards` — which lowercases before its own `case` — refused it:
# one accept set, two verdicts. `[Gg][Ii][Tt]` is a bracket LIST of explicit ASCII
# members, not a bracket RANGE, so no collation order is consulted and the arm needs no
# `LC_ALL=C` window of its own — contrast the ranges tests/locale-range-guard-selftest.sh
# scans for, which do.
#
# ⛔ ONE ACCEPT PREDICATE, and callers may not re-spell it. `bin/promote-released-cards`
# is the one exception and cannot be fixed by adoption: it is VENDORED STANDALONE into
# consumer repos and MUST NOT source this lib, so its `src_charset_ok` plus its shape
# `case` are a deliberate duplicate of this function gating the SAME value at the other
# end of the SAME correlation. The two are held in sync BY A TEST rather than by two
# comments agreeing — the same regime kb_require_https_host's duplicate has in
# tests/kb-host-guard-selftest.sh: § 3c of tests/promote-source-qualify-selftest.sh
# drives ONE corpus through both and asserts the verdicts match row for row, with the
# only divergences (`*`, and promote-side trimming) declared there by name.
kb_is_repo_slug() {
    kb_ere_match "${1-}" '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' || return 1
    case "${1-}" in *.[Gg][Ii][Tt]) return 1 ;; esac
    return 0
}

# --- config resolution ------------------------------------------------------
#
# ONE token-file precedence, uniform across every resolver below:
#     a BOARD env's KBCARD_TOKEN_FILE > the HOST env's > an ambient one
#       > the coord credential store's `[kanban] api_token_file` POINTER
# The first three fall out of SOURCE ORDER (host first, board second) rather than a ladder of
# explicit tests; the fourth is a DISCOVERY, reached only when all three declared nothing —
# see kb_coord_store_token_file. KBCARD_API is the mirror image — board-independent, host
# env only.
#
# ⛔ THE FOURTH TIER IS A POINTER SOMEBODY WROTE DOWN, NOT A BAKED DEFAULT — and that
# distinction is card#7245's whole ruling, not a loophole in it. `~/.kanban-dev-token` was a
# baked default under those three until card#7245, and being a DEFAULT is what made it
# dangerous: NOT ONE board env on the reference host set KBCARD_TOKEN_FILE, so every board —
# three real ones and a test harness's — resolved to the SAME file, and a single write to it
# took all of them out at once. (The name is also a trap: `dev` there names the AGENT, not an
# environment; the file held a prod-capable token.) The invariant that replaced it survives
# intact: every tier is something a human wrote down in a named place. This toolkit still
# ships no path of its own — the store rung resolves whatever path an operator put in their
# own credential store — and a box with no store, or a store that declares no
# `[kanban] api_token_file`, still gets the refusal naming the file to add the line to.
#
# ⚠ THE STORE RUNG IS BOARD-INDEPENDENT, which is worth knowing before relying on it. The
# store holds ONE `[kanban] api_token_file`, so two boards that both declare nothing both
# discover the same file — the shared-credential SHAPE the old default had, minus the two
# properties that made the incident: nothing here invents the path, and the file it names is
# one the operator wrote, manages and can rotate. A board that must not share it declares its
# own KBCARD_TOKEN_FILE, which wins; that is why the discovery is LAST. See
# kb_declared_token_file.

# kb_coord_store_token_file: the token file the coord credential store POINTS AT, on stdout.
# With nothing on stdout: returns 1, SILENTLY, when the store is absent or declares no such
# pointer; returns 2, having said why on stderr, when the store cannot be read or says
# something this rung will not act on.
#
# WHY IT EXISTS (card#7316). Two packages resolve the same kanban secret through two
# conventions that are unaware of each other, so a seat whose credential store is already
# hardened had to mint a SECOND plaintext copy of the token for this toolkit to find one.
# This rung reads the store's own pointer instead. It is the LAST tier because an operator's
# own declaration must beat a discovered one.
#
# ⛔ POINTER-ONLY. THE INLINE FORM IS REFUSED BY NAME, even though the framework's own
# resolver still honours it. That store file is also the framework's first-stop DIAGNOSTIC
# surface — the file every seat greps when auth breaks — so reading an inline value would put
# a secret's VALUE through this toolkit's code and give the inline form a second consumer at
# the moment the framework is removing its first. The refusal names the pointer form, and
# that message IS the migration prompt, which is the useful behaviour.
#
# ⛔ NOTHING HERE PRINTS A STORE VALUE — not the pointer's text, not a basename, not a
# prefix. The realistic operator error under a store migration is pasting the TOKEN into the
# `_file` slot, and then the pointer's text IS the secret. This toolkit's callers name
# KB_TOKEN_FILE in their own failure messages (board-card-start's 401 arm does), so handing a
# pasted token back as a "path" would leak it through messages written before this rung
# existed. A credential-SHAPED pointer is refused HERE instead, and every message names the
# store COORDINATE plus a non-reversible fingerprint — the same rule the framework's resolver
# holds, where the leak it closed was a traceback that had rendered a live PAT.
#
# WHAT IT DELIBERATELY DOES NOT DO: it never reads the token, so a DISCOVERED path is handed
# back exactly as a declared one is, and a pointer at a missing file lands on the caller's
# existing "token file unreadable" arm — which is the right verdict. A source that is set but
# broken is a misconfiguration, never a reason to fall through to a weaker one.
#
# THE PARSE is awk over the ini — NO dependency on the framework's Python, so the toolkit
# stays standalone and keeps resolving on a box that has none. It follows configparser's
# reading of the shape it cares about: `#`/`;` FULL-LINE comments only (an inline `#` is part
# of a value), the first `=` or `:` is the delimiter, the section name is case-SENSITIVE and
# the key is matched exactly then case-folded. It is a READER FOR ONE KEY, not a validator:
# it does not re-implement configparser's strict duplicate/section checks, and an indented
# continuation line is not understood as one. The single exception is where guessing would
# hand out a token — a duplicated `api_token_file` is refused rather than resolved to one of
# the two.
_kb_coord_store_path() { printf '%s' "${COORD_CREDENTIALS:-$HOME/.config/coord/credentials.ini}"; }

# _kb_pointer_fingerprint <value>: `sha256:1a2b3c4d` — correlatable across two messages or two
# runs, and nowhere near invertible. The value reaches sha256sum over a PIPE from a shell
# BUILTIN: never argv (`ps` is world-readable), never a temp file. No digest tool ⇒ the label
# says so rather than the message losing its correlation silently.
_kb_pointer_fingerprint() {
    local h
    if h="$(printf '%s' "${1-}" | sha256sum 2>/dev/null)"; then
        printf 'sha256:%s' "${h:0:8}"
    else
        printf 'sha256:unavailable'
    fi
}

# kb_path_shown <value>: <value> as a message may print it — the value itself when it is shaped
# like a filesystem path (it contains `/` or `\`, or starts with `~` or `.`, and holds no
# whitespace) AND its directory part exists (everything before the last `/` or `\`, a leading `~`
# expanded; `.` when there is no separator), else `<value not shown: not a path>` (card#11204).
#
# WHY. A token-path slot (KBCARD_TOKEN_FILE, a store pointer) is where a pasted SECRET lands when
# an operator puts the token where its file belongs. The lib then treats it as a path, finds it
# unreadable, and the refusal used to print it: `token file not readable: <the token>`, on stderr
# and into durable logs, with no `-x` involved. tests/xtrace-token-selftest.sh § 6 requires every
# message line naming a token-path variable to pass it through here — the names derived from
# KBCARD_TOKEN_FILE / KB_TOKEN_FILE to a fixed point, the messages bounded by that leg's list of
# printers (its header states the rest of the bound).
# `\` counts as a separator so a Windows path (`C:\creds\tok`) is still shown where that directory
# exists. A value with whitespace is withheld even when it has a `/`, so a token pasted with a
# space and a slash is not shown; a real path containing a space is withheld too, which is the safe
# direction. An empty value is withheld. The directory test is what withholds a token whose
# alphabet includes `/` (standard base64): shaped like a path, but naming no directory. What is
# left: a pasted value whose directory part happens to exist (relative to the cwd), or that has no
# separator and starts with `~` or `.`, is still shown; a value whose ONLY separator is a single
# leading `/` (`/<anything>`) is shown whenever it has no whitespace, because its directory part
# is `/`; and a real path under a directory that is missing is withheld (card#11224).
# Its body runs untraced, so its own `local` cannot echo the value under `bash -x`; a caller's
# CALL line still expands the argument, so call it as `$(kb_xtrace_off; kb_path_shown "$p")`.
kb_path_shown() {
    local _kps_x; kb_xtrace_off _kps_x
    local LC_ALL=C v="${1-}" out='<value not shown: not a path>' d
    case "$v" in
        *[[:space:]]*) ;;
        */*|*\\*|'~'*|.*)
            case "$v" in
                */*|*\\*) d="${v%[/\\]*}"; d="${d:-/}" ;;
                *) d=. ;;
            esac
            [[ -d "$(_kb_expand_home "$d")" ]] && out="$v" ;;
    esac
    printf '%s' "$out"
    kb_xtrace_restore _kps_x
}

# _kb_looks_like_pasted_secret <value>: true when a value that is supposed to be a PATH has
# the shape of a CREDENTIAL instead. Ported from the framework's resolver so both tools
# recognise the same mis-paste rather than diverging on it.
#
# Conservative on purpose — a false positive here is a wrong-but-specific cause: it takes a
# value with NO directory separator and no leading `~`, AND either a known token prefix or a
# long extension-less blob. `REPLACE_ME` is not flagged, and neither are `tok.txt`,
# `~/.config/coord/tok` or `C:\creds\tok`. Matched under LC_ALL=C for the reason the ASCII
# helpers at the top of this file exist.
_kb_looks_like_pasted_secret() {
    local LC_ALL=C
    local v="${1-}" lc
    [[ -n "$v" ]] || return 1
    case "$v" in
        '~'*|*/*|*\\*) return 1 ;;
    esac
    lc="${v,,}"
    case "$lc" in
        ghp_*|gho_*|ghu_*|ghs_*|ghr_*|github_pat_*|glpat-*|xoxb-*|xoxp-*) return 0 ;;
    esac
    [[ ${#v} -ge 24 && "$v" != *.* ]]
}

# _kb_expand_home <value>: expand a LEADING `~`, `$HOME` or `${HOME}` — each only when it is
# the whole value or is followed by `/`. NEVER eval: the input is a value out of a credential
# store, and an eval on it is an arbitrary-command door.
#
# `~` is what the framework resolver's `Path.expanduser()` does. `$HOME` is a deliberate
# SUPERSET of it (asked for when this rung was specced): `expanduser()` does not expand
# environment variables, so a store spelling `$HOME/…` is unreadable to the framework and
# readable here. It cannot change an answer the framework gets RIGHT — no seat has a
# directory literally named `$HOME` — so the superset can only rescue a path, never redirect
# one. `~user` is NOT expanded (it needs a passwd lookup); spell it `~/…` or absolute.
_kb_expand_home() {
    local v="${1-}"
    # SC2088 is about a tilde that will not EXPAND; these are case PATTERNS, where a literal
    # `~` is precisely what has to match, and the expansion is the printf on the same line.
    # shellcheck disable=SC2088
    case "$v" in
        '~')         printf '%s' "$HOME" ;;
        '~/'*)       printf '%s%s' "$HOME" "${v#\~}" ;;
        '$HOME')     printf '%s' "$HOME" ;;
        '$HOME/'*)   printf '%s%s' "$HOME" "${v#\$HOME}" ;;
        '${HOME}')   printf '%s' "$HOME" ;;
        '${HOME}/'*) printf '%s%s' "$HOME" "${v#\$\{HOME\}}" ;;
        *)           printf '%s' "$v" ;;
    esac
}

kb_coord_store_token_file() {
    # A SUBSHELL WITH XTRACE OFF, for the reason the header's mis-paste paragraph gives: in the
    # case this function exists to catch, the pointer's text IS the token, and every line below
    # expands it. A subshell rather than a kb_xtrace_off/restore pair, because the body has a
    # `return` on every refusal and each would otherwise need its own restore (card#11204).
    ( kb_xtrace_off
      local store; store="$(_kb_coord_store_path)"
      # ABSENT IS SILENT, and that is the decision rather than an omission: a box with no coord
      # framework at all must not be told about a store it does not have, and its refusal has to
      # read exactly as it did before this rung existed. PRESENT-BUT-UNREADABLE is NOT absence —
      # it is a fault hiding a credential the operator believes is configured — so it says so.
      if [[ ! -e "$store" ]]; then
          [[ -d "${store%/*}" && ! -x "${store%/*}" ]] || return 1
          echo "$(_kb_prog): the coord credential store $store could not be looked up, because its folder may not be searched, so its [kanban] api_token_file (if any) was not consulted" >&2
          return 2
      fi
      if [[ -d "$store" ]]; then
          echo "$(_kb_prog): the coord credential store $store is a folder, not a file, so no [kanban] api_token_file was read" >&2
          return 2
      fi
      if [[ ! -r "$store" ]]; then
          echo "$(_kb_prog): the coord credential store $store exists but is not readable, so its [kanban] api_token_file (if any) was not consulted" >&2
          return 2
      fi

      local parsed verdict ptr coord="[kanban] api_token_file"
      parsed="$(awk -v sec='kanban' -v want='api_token_file' -v inl='api_token' '
          function trim(s) { sub(/^[ \t\r]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
          {
              l = trim($0)
              if (l == "") next
              if (substr(l, 1, 1) == "#" || substr(l, 1, 1) == ";") next
              if (substr(l, 1, 1) == "[") {
                  p = 0
                  for (i = length(l); i >= 2; i--) if (substr(l, i, 1) == "]") { p = i; break }
                  cur = p ? substr(l, 2, p - 2) : ""
                  next
              }
              if (cur != sec) next
              e = index(l, "="); c = index(l, ":")
              if (e && c) d = (e < c) ? e : c; else d = e ? e : c
              if (!d) next
              k = trim(substr(l, 1, d - 1))
              v = trim(substr(l, d + 1))
              if (k == want) { nexact++; if (nexact == 1) pv = v }
              else if (tolower(k) == want) { if (!nfold) { nfold++; fv = v } }
              else if ((k == inl || tolower(k) == inl) && v != "") ninline++
          }
          END {
              if (nexact > 1) { print "dup"; exit }
              if (ninline) { if (nexact || nfold) print "inline_ptr"; else print "inline"; exit }
              if (nexact) { printf "ok\n%s\n", pv; exit }
              if (nfold)  { printf "ok\n%s\n", fv; exit }
              print "none"
          }
      ' "$store" 2>/dev/null)"
      verdict="${parsed%%$'\n'*}"
      ptr=""
      [[ "$parsed" == *$'\n'* ]] && ptr="${parsed#*$'\n'}"

      case "$verdict" in
          ok) ;;
          dup)
              echo "$(_kb_prog): $coord is declared more than once in $store — refusing to guess which token to send (the framework's own resolver refuses that store outright); remove the duplicate" >&2
              return 2 ;;
          inline|inline_ptr)
              echo "$(_kb_prog): $store holds an INLINE [kanban] api_token — this reads POINTERS only, because that file is also the first surface a transcript captures. Write the token to a file (chmod 600) and declare   api_token_file = <path>   instead (card#7316)" >&2
              [[ "$verdict" == "inline_ptr" ]] && \
                  echo "$(_kb_prog):   an api_token_file is declared too, but the framework's own resolver prefers the INLINE value — honouring the pointer here would send a different credential than the rest of the framework does, so remove the inline value" >&2
              return 2 ;;
          *) return 1 ;;
      esac

      [[ -n "$ptr" ]] || return 1
      if [[ "$ptr" == *'%%'* || "$ptr" == *'%('* ]]; then
          echo "$(_kb_prog): $coord in $store contains \`%%\` or \`%(\`, whose meaning is not the same before and after the framework stopped %-interpolating that file — guessing would resolve a path that differs by one character, so this refuses; spell it literally ($(_kb_pointer_fingerprint "$ptr"))" >&2
          return 2
      fi
      if _kb_looks_like_pasted_secret "$ptr"; then
          echo "$(_kb_prog): $coord in $store holds something with the SHAPE OF A CREDENTIAL, not a path ($(_kb_pointer_fingerprint "$ptr")) — a \`_file\` slot takes the path of a file CONTAINING the token, never the token itself. Its text is deliberately not echoed: if it is live, echoing it is the leak that indirection exists to stop" >&2
          return 2
      fi
      _kb_expand_home "$ptr"
    )
}

# kb_declared_token_file <where> <candidate>…: the FIRST non-empty candidate, on stdout —
# else the coord credential store's pointer, if it has one. Prints nothing and returns 1 when
# every candidate is empty AND the store declares nothing usable — i.e. when no config file,
# no invoking environment and no credential store named a token file for this board. One
# message either way: the store's own when it refused, else the "none is declared" one below.
#
# THE DISCOVERY IS LAST, AND ONLY THE ORDER OF THESE LINES SAYS SO. Every <candidate> is a
# DECLARATION — a line an operator wrote into a board env, the host env, or the invoking
# command — and a declaration must beat something a tool went looking for, or an operator who
# pinned a board to its own token would silently be given another. That is also why the store
# rung lives here, at the one primitive all four resolvers already funnel through, rather than
# at four call sites that could drift apart on it (canon #5).
#
# WHY A REFUSAL AND NOT A DEFAULT (card#7245). The candidates are the declaration tiers of
# whichever resolver called this; what it replaced at all four call sites was a trailing
# `:-$HOME/.kanban-dev-token`, and that trailing default is the whole defect. A default is a
# declaration by NOBODY: it makes one file the credential for every board that forgot to
# name one, so its blast radius is the box rather than the board, and it does that silently
# — a board using a token nobody chose for it looks exactly like a board using its own.
#
# <where> is the config surface the operator must edit — a board env path, or a label for a
# resolver that has no single file. It is the whole value of the message: a refusal that
# named only the missing variable would leave the reader hunting for which of four files to
# put it in. The remediation is spelled as the literal line to add, because that is what the
# reader has to type.
#
# MECHANISM, NOT POLICY — like every other guard in this lib. It answers "was one declared,
# and which", never "what should happen now": kb_resolve_env turns a 1 into its rc 7,
# board-snapshot into a per-board fail-soft notice, board-card-start into a hook skip.
kb_declared_token_file() {
    local where="$1"; shift
    local c
    for c in "$@"; do
        [[ -n "$c" ]] && { printf '%s' "$c"; return 0; }
    done
    # Nothing was DECLARED. Ask the coord credential store whether it points at one. A store
    # that refused has printed the cause, and "no token file is declared" would be a second,
    # false one; an absent store is silent and reaches the refusal below.
    local store_rc=0
    c="$(kb_coord_store_token_file)" || store_rc=$?
    case "$store_rc" in
        0) printf '%s' "$c"; return 0 ;;
        2) return 1 ;;
    esac
    echo "$(_kb_prog): no token file is declared for $where — there is no default (card#7245: one shared default made a single overwrite take out every board at once)" >&2
    echo "$(_kb_prog):   → add   export KBCARD_TOKEN_FILE=\"\$HOME/.kanban-<board>-token\"   to $where, or a host-wide one to ~/.kanban-host.env (docs/INSTALL.md §3)" >&2
    return 1
}

# kb_resolve_env <board_env_path> [--no-token]: source the host env then the board env, and
# publish KB_API / KB_BOARD_ID / KB_TOKEN_FILE / KB_BOARD_ENV. Does NOT read the
# token content and does NOT require KB_BOARD_ID — the caller decides those.
# --no-token is for a board env read only for its IDS, whose credential this process never
# sends (kbcard move-board's TARGET: the move is one request on the source board's token). The
# token file is then located QUIETLY and published if declared, but neither an undeclared (rc 7)
# nor an unreadable (rc 5) one is refused — refusing on a credential that is never sent would
# block a move over a file that plays no part in it. KB_BOARD_ID is
# the BOARD ENV's alone: empty when it sets none, whatever the caller's shell held. Quiet
# (return-code only) apart from the rc-4, rc-6 and rc-7 refusals, which speak for
# themselves, and a ⚠ line when the board env overrides an INHERITED KB_BOARD_ID, so a
# fail-soft caller can craft its own message for the rest. Returns:
#   0 ok   2 env unreadable   3 KBCARD_API unset   4 board env sets KBCARD_API
#   5 token file unreadable   6 API host refused   7 no token file declared
# rc 0 does not say that the token path is a file: a folder passes the -r test. It is the reader that
# refuses a folder (kb_load_config, kb_read_token, next-dl's resolve_board_cfg), not this function,
# because next-dl reads every non-zero rc here as "no board to ask" and takes a number from local logs.
#
# THE THREE LOUD ARMS ARE LOUD FOR ONE REASON: each says the operator believes something
# false about their config, and the fix is a specific line in a specific file. A bare rc
# reaches the operator through a caller that can only say "config incomplete (rc=N)" —
# next-dl's arm, verbatim — which is why rc 4's refusal was already written this way.
#
# UNTRACED, WHOLE (card#11204). The host and board envs it sources, the tier locals and the
# `[[ -r ]]` all expand the token-PATH slot, which is where a pasted secret lands; under
# `bash -x` each of those lines printed it. The body therefore runs with xtrace suspended, and
# this wrapper restores the caller's state on every one of its returns.
kb_resolve_env() {
    local _kre_x _kre_rc=0
    kb_xtrace_off _kre_x
    _kb_resolve_env "$@" || _kre_rc=$?
    kb_xtrace_restore _kre_x
    return "$_kre_rc"
}
_kb_resolve_env() {
    local board_env="$1" no_token=""
    [[ "${2:-}" == --no-token ]] && no_token=1
    # CLEARED FIRST, not on the success path only. These are globals, and five of the seven
    # rcs below return before assigning them — so after a FAILED resolve of board B they
    # would still hold board A's values from an earlier call in the same shell, and a
    # credential path left standing after a refusal is the exact cross-call leak the ambient
    # snapshot further down exists to prevent.
    #
    # ⛔ THE SCOPE OF THAT CLAIM IS THESE TWO, NOT ALL FOUR PUBLISHED GLOBALS. It used to read
    # "Nothing publishes what it did not resolve", which is false as written: KB_API and
    # KB_BOARD_ID are also published by this function and are NOT cleared here, so an rc 2
    # (unreadable board env) returns with board A's KB_API still standing. That is not a live
    # bug — no in-tree caller reads either after a nonzero rc, they all branch on the rc first —
    # and the two are treated differently on purpose rather than by omission:
    #   * KB_TOKEN_FILE / KB_BOARD_ENV name a CREDENTIAL and the file that chose it. A stale one
    #     survives as a path something might later read, which is the leak above.
    #   * KB_BOARD_ID is not cleared HERE because it is unset immediately before the board env is
    #     sourced, below — the board env is its only source (card#10385).
    # If this comment and the line under it ever disagree again, the comment is the thing that
    # drifted.
    KB_TOKEN_FILE=""; KB_BOARD_ENV=""
    [[ -r "$board_env" ]] || return 2
    local host_env="${KANBAN_HOST_ENV:-$HOME/.kanban-host.env}"
    # Snapshot the AMBIENT values, and clear each before the source that may set it (KBCARD_API
    # only before the board file), so that a source reveals only what IT set. The token file is
    # restored before every return: sourcing mutates the caller's shell, so without this a second
    # kb_resolve_env call in one shell would read the FIRST board's values as its ambient tier and
    # hand board B board A's token. Clearing without snapshotting
    # would be worse than the leak — it would silently delete the documented ambient tier.
    local amb_api="${KBCARD_API:-}" amb_tok="${KBCARD_TOKEN_FILE:-}"
    unset KBCARD_TOKEN_FILE
    # HOST first, BOARD second. This restores the pre-v0.8.2 order (v0.8.1:kbcard:440,
    # "so a config-file KBCARD_TOKEN_FILE is honored"): the board env is sourced LAST,
    # so its KBCARD_TOKEN_FILE wins — which is the whole point of a per-board token.
    # The v0.8.2 lib extraction collapsed six divergent copies onto the two that had
    # the order backwards, silently regressing it (#4325).
    # Sourcing the host env is NOT gated on KBCARD_API: that gate conflated "is the API
    # already known" with "should the host's other vars load", so a stray ambient
    # KBCARD_API also dropped the host's KBCARD_TOKEN_FILE. Precedence is preserved
    # explicitly instead — an ambient API still beats the host's.
    # shellcheck disable=SC1090
    [[ -r "$host_env" ]] && source "$host_env"
    local eff_api="${amb_api:-${KBCARD_API:-}}"
    unset KBCARD_API   # so the board source below reveals a BOARD-set value
    # ⛔ KB_BOARD_ID HAS ONE SOURCE: THE BOARD ENV. It is not a tier (card#10385). An inherited
    # value used to survive only when the board env set none, so an exported id either lost
    # silently to the env's, or won while the env still supplied the stage ids and types — a
    # card on one board in another board's stage. The board env carries the id and the stage map
    # together, and --board is how a board is chosen. Same ruling as kb_board_env_for and
    # board-snapshot, which unset it before sourcing for the same reason.
    # The same ruling covers every other per-board key (card#10858): see kb_board_keys_unset.
    kb_board_keys_unset
    # shellcheck disable=SC1090
    source "$board_env"
    KB_BOARD_ID="${KB_BOARD_ID:-}"
    if [[ -n "$_KB_INHERITED_BOARD_ID" && "$_KB_INHERITED_BOARD_ID" != "$KB_BOARD_ID" ]]; then
        echo "$(_kb_prog): ⚠ ignoring the inherited KB_BOARD_ID=$_KB_INHERITED_BOARD_ID — the board is the one $board_env declares (KB_BOARD_ID=${KB_BOARD_ID:-<none>}); choose a board with --board <name>, never by exporting KB_BOARD_ID" >&2
    fi
    local board_api="${KBCARD_API:-}" cfg_tok="${KBCARD_TOKEN_FILE:-}"   # cfg_tok: board's, else host's
    # Before any return: the caller's own token file comes back. KBCARD_API does not — it is left
    # exported at the base in effect, which is the host env's when the caller had set none.
    export KBCARD_API="$eff_api"
    KBCARD_TOKEN_FILE="$amb_tok"
    if [[ -n "$board_api" ]]; then
        # Refuse LOUD rather than ignore: the API base is board-independent, so a board
        # env setting it means the operator believes something false about their config.
        echo "$(_kb_prog): KBCARD_API is board-independent and is not read from a board env — remove it from $board_env and set it once in ~/.kanban-host.env (docs/INSTALL.md §3)" >&2
        return 4
    fi
    KB_API="$eff_api"
    [[ -n "$KB_API" ]] || return 3
    # BEFORE the token file is even located, let alone read: a base nobody vouched for is
    # not a base this process should go looking for credentials to send to (card#7245).
    kb_require_known_api_host "$KB_API" || return 6
    if [[ -n "$no_token" ]]; then
        KB_TOKEN_FILE="$(kb_declared_token_file "$board_env" "$cfg_tok" "$amb_tok" 2>/dev/null)" || KB_TOKEN_FILE=""
        KB_BOARD_ENV="$board_env"
        return 0
    fi
    KB_TOKEN_FILE="$(kb_declared_token_file "$board_env" "$cfg_tok" "$amb_tok")" || return 7   # board > host > ambient > coord store
    KB_BOARD_ENV="$board_env"
    [[ -r "$KB_TOKEN_FILE" ]] || return 5
    return 0
}

# kb_board_keys_unset: unset, in the CALLER's shell, every key a board env owns — KB_BOARD_ID,
# KB_WORKFLOW_ID, KB_TYPING_MODE, KB_MINT_BAR and KB_TITLE_BAR (kbcard's filing-bar and title-rule
# opt-outs), KB_TWIN_BOARDS (the other boards kbcard's twin check reads), and every KB_STAGE_* / KB_TYPE_* / KB_USER_* / KB_SWIMLANE_* / KB_CF_* / KB_A1_* — so the board env sourced next is their ONLY source (card#10385 for the id,
# card#10858 for the rest). Board envs `export` their keys, so without this a shell that sourced
# board A's env carries A's ids into a run against board B, and a B env that does not declare
# one (a column, a type alias, a seat) resolves it to A's id — a card on B written into A's
# stage. The prefixes are matched by glob, never listed name by name, so a key a board env
# gains later is covered without an edit here. Ambient knobs that are not board keys
# (KB_HELD_CREATE_MAX_AGE, KB_DL_CHECKOUT_GLOBS) are deliberately left alone.
kb_board_keys_unset() {
    # shellcheck disable=SC2086  # intentional word-split: each name is a separate unset arg
    unset KB_BOARD_ID KB_WORKFLOW_ID KB_TYPING_MODE KB_MINT_BAR KB_TITLE_BAR KB_TWIN_BOARDS \
          ${!KB_STAGE_@} ${!KB_TYPE_@} ${!KB_USER_@} ${!KB_SWIMLANE_@} ${!KB_CF_@} ${!KB_A1_@}
}

# _kb_discovered_boards: the board NAMEs derived from every ~/.kanban-<name>-board.env present
# on this box (comma-separated, on stdout; empty when none exist). Used only to make the
# board-env-missing error self-describing — showing the operator the boards that DO exist turns
# a bare invocation on a non-`dev` box from "tool broken" into an obvious next step.
_kb_discovered_boards() {
    local envf name out=""
    for envf in "$HOME"/.kanban-*-board.env; do
        [[ -e "$envf" ]] || continue          # literal glob when none match → skip
        name="${envf##*/.kanban-}"; name="${name%-board.env}"
        out+="${out:+, }${name}"
    done
    printf '%s' "$out"
}

# kb_snapshot_boards_file: the roster file's path — $KANBAN_SNAPSHOT_BOARDS, else
# ~/.kanban-snapshot-boards. Read the path here rather than re-defaulting the variable.
kb_snapshot_boards_file() {
    printf '%s' "${KANBAN_SNAPSHOT_BOARDS:-$HOME/.kanban-snapshot-boards}"
}

# kb_board_roster: the boards this box knows about, one `<name><TAB><label>` line per board,
# in roster order. The roster file is kb_snapshot_boards_file's: one `<name>:<label>` per
# line, `#` comments and blank lines skipped, a line with no `:` taking its name as its
# label. Whitespace inside a NAME is stripped (it resolves to a filename); a label is taken
# verbatim after the first `:`.
#
# When the roster file is absent, unreadable, or holds no usable line, it falls back to
# DISCOVERY — every ~/.kanban-<name>-board.env present, label = name — so a box that never
# wrote a roster reports on the boards it actually has rather than on nothing.
#
# board-snapshot IS NOT YET A CALLER, and that is a deliberate open item rather than an
# oversight: its main block carries the original inline copy of this PARSER (this function is
# that block, unchanged in behavior), but its fallback is a different one — two hardcoded
# board names kept for back-compat — so adopting this there changes what a roster-less box
# renders at SessionStart, which is a decision and not a cleanup. Its OUTPUT also differs:
# this function emits `<name><TAB><label>` (a board name, which resolves to an env file),
# while board-snapshot's inline block emits `<envfile><TAB><label>` — so adopting it there is
# a call-site change too, not a drop-in. Until that decision is made, a parser fix landing here
# must be carried across by hand. The open item is recorded in
# docs/CONSOLIDATION-PLAN.md (post-program dispositions), which owns it.
kb_board_roster() {
    local rosterf
    rosterf="$(kb_snapshot_boards_file)"
    local line name label envf n=0
    if [[ -r "$rosterf" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            line="${line#"${line%%[![:space:]]*}"}"   # ltrim
            [[ -z "$line" || "$line" == \#* ]] && continue
            name="${line%%:*}"
            label="${line#*:}"
            [[ "$label" == "$line" ]] && label="$name"   # no colon ⇒ label = name
            name="${name//[[:space:]]/}"
            [[ -z "$name" ]] && continue
            printf '%s\t%s\n' "$name" "$label"
            n=$((n + 1))
        done < "$rosterf"
    fi
    [[ "$n" -gt 0 ]] && return 0
    for envf in "$HOME"/.kanban-*-board.env; do
        [[ -e "$envf" ]] || continue          # literal glob when none match → skip
        name="${envf##*/.kanban-}"; name="${name%-board.env}"
        printf '%s\t%s\n' "$name" "$name"
    done
    return 0
}

# kb_load_config [board_name] [--no-token]: public config entry for the name-driven scripts
# (kbcard, adopt-to-dl, dl-a0, dl-a1). Maps the --board NAME to its board env, resolves
# api/board/token, and reads the token into KB_TOKEN. --no-token (kb_resolve_env's) reads no
# token and leaves KB_TOKEN empty: for a board loaded for its ids only, never sent to. An empty
# NAME means "no --board given" and honors $KBCARD_BOARD_ENV (back-compat); kanban|dev resolves
# the kanban-dev board; any other name → ~/.kanban-<name>-board.env. On failure
# prints the cause and returns 2.
# ⛔ KB_BOARD_ID IS REQUIRED HERE (card#10385), unlike kb_resolve_env, which publishes an empty
# one for a board env that declares none. Every caller of this loader is board-scoped, and an
# empty id does not fail on the wire — it reaches it as `/boards//…`, or as kbcard's
# `board_id= external_id:<ref>` lookup, which the server reads as free text over EVERY board
# the token sees, so a patch landed on another board's card at rc 0. Refused here, before the
# token is read, so no caller can forget it.
kb_load_config() {
    local name="${1:-}" no_token="${2:-}"
    local board_env
    case "$name" in
        "")         board_env="${KBCARD_BOARD_ENV:-$HOME/.kanban-dev-board.env}" ;;
        kanban|dev) board_env="$HOME/.kanban-dev-board.env" ;;
        *)          board_env="$HOME/.kanban-${name}-board.env" ;;
    esac
    local rc
    kb_resolve_env "$board_env" "$no_token"; rc=$?
    # A folder is refused like any other token path that cannot be read. Only a folder: a pipe or
    # /dev/stdin is a working token file.
    [[ "$rc" -ne 0 || "$no_token" == --no-token || ! -d "$KB_TOKEN_FILE" ]] || rc=5
    case "$rc" in
        0) ;;
        2)  # unreadable board env — name the fix like the sibling arms do (roundtable #89)
            echo "$(_kb_prog): board env file not readable: $board_env" >&2
            if [[ -z "$name" ]]; then
                echo "$(_kb_prog):   → no --board given and no default board configured; pass --board <name>, or set KBCARD_BOARD_ENV to your primary board's env file (see agent-board-toolkit docs/INSTALL.md)" >&2
            else
                echo "$(_kb_prog):   → board '$name' has no env file; create $board_env, or pass a --board <name> that exists (see agent-board-toolkit docs/INSTALL.md)" >&2
            fi
            local found; found="$(_kb_discovered_boards)"
            if [[ -n "$found" ]]; then
                echo "$(_kb_prog):   boards found on this box: $found" >&2
            else
                echo "$(_kb_prog):   no ~/.kanban-*-board.env files found on this box" >&2
            fi
            return 2 ;;
        3) echo "$(_kb_prog): KBCARD_API not set — create ~/.kanban-host.env (see agent-board-toolkit docs/INSTALL.md)" >&2; return 2 ;;
        4) return 2 ;;   # kb_resolve_env already named the file and the fix
        5) echo "$(_kb_prog): token file not readable: $(kb_xtrace_off; kb_path_shown "$KB_TOKEN_FILE")" >&2; return 2 ;;
        6|7) return 2 ;; # the guard already named the value, the file and the line to add
        *) echo "$(_kb_prog): config error ($rc) for $board_env" >&2; return 2 ;;
    esac
    if [[ -z "$KB_BOARD_ID" ]]; then
        echo "$(_kb_prog): $board_env declares no KB_BOARD_ID — there is no board to act on; add the line to that file, or choose a board with --board <name> (docs/INSTALL.md §3b)" >&2
        return 2
    fi
    if [[ "$no_token" == --no-token ]]; then
        KB_TOKEN=""
    else
        # A file that passed -r above and still cannot be read sends an empty bearer.
        local _klc_x; kb_xtrace_off _klc_x
        kb_token_file_read KB_TOKEN "$KB_TOKEN_FILE" || KB_TOKEN=""
        kb_xtrace_restore _klc_x
    fi
    return 0
}

# kb_load_host_env: the lighter resolver for scripts whose board id comes from
# somewhere other than a --board name (board-snapshot iterates every board env;
# board-card-start reads the repo's config). Sources ONLY the host env and publishes
# KB_API (may be empty) + KB_HOST_TOKEN_FILE — the host-level token default that the
# caller layers a per-board override over. Reads NO token, so it CANNOT fail and has
# no return-code contract; the caller reads its token with kb_read_token once it knows
# which board it wants.
#
# It replaced kb_load_host_token's gated/unconditional mode flag: the two modes only
# ever differed because the gate conflated "source the host env" with "let the host's
# KBCARD_API win". Separating those makes one behavior serve both callers — and fixes
# the gated bug where a stray ambient KBCARD_API skipped the host env entirely, silently
# dropping the host's KBCARD_TOKEN_FILE (board-snapshot was the only gated caller, and
# so the only tool affected).
kb_load_host_env() {
    # Untraced: the host env's KBCARD_TOKEN_FILE line, and the copy below, would print a secret
    # pasted into that slot under `bash -x` (card#11204).
    local _klh_x; kb_xtrace_off _klh_x
    local amb_api="${KBCARD_API:-}"
    local host_env="${KANBAN_HOST_ENV:-$HOME/.kanban-host.env}"
    # shellcheck disable=SC1090
    [[ -r "$host_env" ]] && source "$host_env"
    KB_API="${amb_api:-${KBCARD_API:-}}"   # an ambient API still beats the host's
    KB_HOST_TOKEN_FILE="${KBCARD_TOKEN_FILE:-}"
    kb_xtrace_restore _klh_x
    return 0
}

# kb_board_env_for <board_id>: the ~/.kanban-*-board.env whose KB_BOARD_ID is
# <board_id>, on stdout; returns 1 when none matches. Each candidate is sourced in a
# SUBSHELL: a board env must never leak vars into the caller — KANBAN_EXPECTED_HOST
# and KBCARD_TOKEN_FILE are read by the caller's own token guards, and a file being
# inspected must not be able to move the guard that bounds it.
kb_board_env_for() {
    local want="$1" match="" n=0 envf
    for envf in "$HOME"/.kanban-*-board.env; do
        [[ -r "$envf" ]] || continue
        # unset KB_BOARD_ID first: a value inherited from the caller would let an env
        # that sets no KB_BOARD_ID at all false-match every lookup. 2>/dev/null so a
        # board env missing the key stays quiet here rather than emitting raw noise.
        # shellcheck disable=SC1090
        # Untraced inside: sourcing traces the env's KBCARD_TOKEN_FILE line (card#11204).
        if ( kb_xtrace_off; unset KB_BOARD_ID; . "$envf" 2>/dev/null; [ "${KB_BOARD_ID:-}" = "$want" ] ); then
            match="$envf"; n=$((n+1))
        fi
    done
    # Which duplicate wins is arbitrary either way; that it is SILENT is the defect.
    [[ "$n" -gt 1 ]] && echo "$(_kb_prog): ⚠ $n board envs set KB_BOARD_ID=$want — using $match; remove the stale one" >&2
    [[ -n "$match" ]] || return 1
    printf '%s' "$match"
}

# kb_board_env_get <board_env_path> <VAR>...: the value THIS board env gives each named
# var, one per line, in the order asked; empty for one it does not set. Takes the env PATH
# rather than a board id so a caller needing several things from one env (board-card-start
# wants the token AND the stage ids) resolves it ONCE via kb_board_env_for — two matchers
# are free to disagree about which file wins on a duplicate KB_BOARD_ID.
#
# Every requested var is UNSET before the source. This is load-bearing, not hygiene: board
# envs `export` their keys (see examples/kanban-board.env.example), so in an operator shell
# that sourced one board's env, that board's values are already in the environment of every
# tool. Without the unset, a board env that omits an OPTIONAL key (KB_STAGE_HELD, or its
# own KBCARD_TOKEN_FILE) silently inherits the *other* board's value and reports it as its
# own — the same false-read kb_board_env_for's `unset KB_BOARD_ID` prevents.
#
# NEWLINE-delimited, one value per line — never a space-separated tuple, where an empty
# optional field silently SHIFTS every later value left. The trailing '.' sentinel exists
# only so a caller's `$(…)` cannot strip a trailing empty value; it is never read.
kb_board_env_get() {
    local envf="$1"; shift
    (
        # Untraced: the source and the printf below expand a KBCARD_TOKEN_FILE when one is asked
        # for (card#11204). The subshell ends the suspension.
        kb_xtrace_off
        local v
        for v in "$@"; do unset "$v"; done
        # shellcheck disable=SC1090
        . "$envf" 2>/dev/null
        for v in "$@"; do printf '%s\n' "${!v:-}"; done
        printf '.\n'
    )
}

# kb_xtrace_off [<var>] / kb_xtrace_restore <var>: suspend `set -x` AND `set -v` around a line that
# expands a credential, then put the caller's own state of each back (card#11204, card#11224).
#
# `-v` because verbose mode echoes every line the shell READS, so sourcing an env file under
# `bash -v` / `bash -xv` printed its `KBCARD_TOKEN_FILE=…` line verbatim — a secret pasted into
# that slot included — whatever xtrace did. <var> records which of the two were on (`x`, `v`,
# `xv` or empty); the bare form suspends both and records nothing.
#
# WHY. xtrace prints every simple command with its words EXPANDED — an assignment, a `[[ … ]]`,
# a function call's arguments, and every command a `$(…)` runs. kb_auth_header keeps the bearer
# off curl's argv, but under `bash -x <tool>` the token-file read, the `kb_auth_header "$KB_TOKEN"`
# call and its printf were all traced with the value in them, to stderr, and from there into a
# transcript or a CI log (rt#592: a diagnostic `bash -x kbcard list` printed a live board token,
# which then had to be rotated). The herestring feeding curl was worse than visible: under `2>&1`
# the trace of the `$(kb_auth_header …)` it expanded was captured INTO the response, so the tool
# also misparsed every answer when traced.
#
# THE RULE THIS PAIR SERVES: a line that expands a token — `$KB_TOKEN`, a token local, or the
# token argument of fetch_board_cards / kb_mask_token / kb_auth_header (positional, so the CALL is
# where it is traced) — runs with xtrace suspended, by a `kb_xtrace_off` ON THAT SAME LINE (or, inside
# a lib function that owns the token, a region the function opens and closes itself, as
# kb_token_file_read does). tests/xtrace-token-selftest.sh § 4 scans the shipped shell for the
# common ways to get this wrong — a heuristic whose predicate and known false negatives that file
# states; its `bash -x` / `bash -v` runs are the gate, on the verbs they drive. A token-PATH (where a
# pasted secret lands) is suspended the same way wherever it is resolved — kb_resolve_env,
# kb_load_host_env, kb_board_env_for / _get, and the bins' own tier reads (§ 7 drives them).
#
# RE-ENTRANT BY CONSTRUCTION, with no counter: the state lives in <var>, which the CALLER declares
# `local`. A nested pair finds xtrace already off, records that, and its restore leaves it off;
# only the outermost restore turns tracing back on. <var> must be local to the calling function
# (top-level script code has no locals and uses a name of its own) — a shared global would let an
# inner pair overwrite the outer one's record. With no <var> nothing is recorded: that form is for
# the inside of a `$(…)`, whose xtrace state ends with the subshell.
#
# A region must reach kb_xtrace_restore on EVERY path — a `return` between the two leaves the
# caller's trace off for the rest of the run. That leaks nothing, but the trace goes quiet; a body
# with many exits runs in a subshell instead (kb_coord_store_token_file). In a trace, a region
# reads as one `+ kb_xtrace_off <var>` line, after which tracing resumes past the region's end.
# kb_xtrace_restore ends in its `set -x`, so its own rc is 0 on both paths.
kb_xtrace_off() {
    { case $- in
        *x*) set +x; [[ -z "${1:-}" ]] || printf -v "$1" '%s' x ;;
        *)   [[ -z "${1:-}" ]] || printf -v "$1" '%s' '' ;;
      esac
      case $- in
        *v*) set +v; [[ -z "${1:-}" ]] || printf -v "$1" '%sv' "${!1}" ;;
      esac; } 2>/dev/null
    return 0
}
kb_xtrace_restore() { [[ "${!1:-}" != *v* ]] || set -v; [[ "${!1:-}" != *x* ]] || set -x; }

# kb_token_file_read <var> <token_file>: set the CALLER's <var> to the bearer token in
# <token_file>, TRAILING WHITESPACE (space, tab, CR, LF, VT, FF) STRIPPED; rc 1, <var> untouched,
# when the file cannot be read. THE ONE READ OF A TOKEN FILE's bytes in bash here — every site
# that sends or masks a token goes through it (`grep -n kb_token_file_read bin/`), so the value a
# tool holds is the value that goes on the wire. A file with several lines is the exception: the
# value keeps them all and curl sends only some; kb_mask_token says which.
#
# ⛔ WHY TRAILING WHITESPACE AND NOT ONLY NEWLINES (card#9777). `$(cat …)` strips trailing LF and
# nothing else, so a CRLF file (normal on Windows/Git-Bash) read as `tok…\r`. curl drops that CR
# from a `-H @-` header line, so auth still worked — but kb_mask_token masks the LITERAL token, and
# a server echoing the request's Authorization header returned it WITHOUT the CR, so the mask
# missed and the bearer reached stderr and the durable KB_LOG_FILE (measured, a header-echoing
# server behind real curl). A trailing space or tab is sent by curl, and a server trims it as
# header whitespace (RFC 9110 §5.5) before echoing — the same miss. Normalising HERE, once, makes
# the mask's literal equal to the wire value; variant-matching inside the mask would be a second
# spelling of the token for every future mask site to get right. Interior and leading bytes are
# untouched. agent-board-toolkit-runtime-check's _rc_digest normalises to this same identity.
#
# Assigns by name (`printf -v`) like kb_mask_token rather than printing, so no caller captures
# the token through a `$(…)` of its own. Its locals carry names no caller passes. The whole read
# runs with xtrace suspended (kb_xtrace_off): both the read and the assignment expand the token.
kb_token_file_read() {
    local _kbtfr_v _kbtfr_x
    kb_xtrace_off _kbtfr_x
    if ! _kbtfr_v="$(cat -- "$2" 2>/dev/null)"; then kb_xtrace_restore _kbtfr_x; return 1; fi
    printf -v "$1" '%s' "${_kbtfr_v%"${_kbtfr_v##*[!$' \t\n\r\v\f']}"}"
    kb_xtrace_restore _kbtfr_x
}

# kb_read_token <token_file>: read the bearer token into KB_TOKEN (+ KB_TOKEN_FILE), through
# kb_token_file_read. Returns 1 rather than exiting when the file is unreadable — every caller is
# fail-soft and words its own message. A folder counts as unreadable; a pipe does not. A file that
# passes -r and still cannot be read leaves KB_TOKEN empty at rc 0.
kb_read_token() {
    [[ -r "$1" && ! -d "$1" ]] || return 1   # a caller holding a token-PATH suspends xtrace around this call
    kb_token_file_read KB_TOKEN "$1" || KB_TOKEN=""
    KB_TOKEN_FILE="$1"
    return 0
}

# --- kanban API wrappers ----------------------------------------------------
# Both wrappers use globals KB_API + KB_TOKEN and set KB_HTTP to the status of
# the last call. -sS (not -f) so a 4xx/5xx body is captured and the status is
# inspectable. curl's own error text is discarded: _kb_curl_reason says why it failed.
KB_HTTP=""

# kb_debug_request <method> <base> <path> <status> <start>: under KBCARD_DEBUG=1, one stderr line
# per request — `<prog>: debug: GET https://host/api/v3/… -> HTTP 200 (143 ms)` — and nothing
# otherwise. <start> is $EPOCHREALTIME read just before the request (empty drops the timing).
# It exists so that nobody needs `bash -x` to see what a tool sent (card#11204): the request a
# trace would show is printed here WITHOUT the bearer, the base goes through
# kb_redact_url_userinfo, and a whole-board walk, which runs untraced, prints one line per page.
# The base and the path arrive apart because the redactor drops a query: the base's own would
# be a credential, the path's is the tool's own request and is printed whole.
# Status `000` is a request that did not complete.
kb_debug_request() {
    [[ "${KBCARD_DEBUG:-}" == 1 ]] || return 0
    local ms="" now="${EPOCHREALTIME:-}" t0="${5:-}"
    # EPOCHREALTIME's separator follows the locale's decimal point, so digits only: microseconds.
    if [[ -n "$t0" && -n "$now" ]]; then ms=" ($(( (10#${now//[!0-9]/} - 10#${t0//[!0-9]/}) / 1000 )) ms)"; fi
    echo "$(_kb_prog): debug: $1 $(kb_redact_url_userinfo "$2")$3 -> HTTP $4$ms" >&2
}

# kb_auth_header <token>: emit the Authorization header line (no trailing newline)
# for feeding to curl OUT-OF-BAND via a stdin herestring — `kb_xtrace_off x; hdr="$(kb_auth_header
# "$tok")"; kb_xtrace_restore x`, then `curl -H @- … <<<"$hdr"`. The bearer token must never be
# an argv token: curl's argv is world-readable via `ps aux` / /proc/<pid>/cmdline on a multi-user
# host, so a `-H "Authorization: Bearer $tok"` would leak it. The herestring keeps the token off argv AND (unlike a `-H @<(…)` process
# substitution) redirects a regular temp file onto fd 0 rather than a /dev/fd named pipe, so it
# also works on native mingw64/Git-Bash curl where the process-sub fd can't be opened (#34).
# Its argument IS the token, so a call is traced with it expanded: call it into a variable on a
# line that suspends xtrace (kb_xtrace_off), then feed curl `<<<"$var"` — a herestring's text is
# never part of a trace line, while a `$(kb_auth_header …)` inside it runs a traced command.
kb_auth_header() { printf 'Authorization: Bearer %s' "$1"; }

# kb_mask_token <var> <token> <text>: set the CALLER's variable <var> to <text> with
#   1. every occurrence of <token> — the literal bearer that went on the wire, which KB_TOKEN
#      equals because kb_token_file_read normalised it — and of its JSON (`/` as `\/`) and
#      HTML-escaped spellings replaced by `***`. An empty <token> masks nothing here, by an
#      explicit branch rather than by trusting an empty pattern. Of a <token> with several lines
#      curl sends the first as the bearer, and a later line that holds a `:` or ends in a `;` as a
#      header of its own (curl 8.5). Those parts are masked too, each trimmed;
#   2. every `scheme://` address, each slash spelt `/`, `\/`, `\\/` or `\u002f`, re-spelt as
#      kb_redact_url_userinfo spells it and cut after the host and port: `scheme://host:port/…`
#      (userinfo as `***@`), or `scheme://***` where the host cannot be told from a password.
#      Everything after the host and port is dropped up to whitespace, an unescaped `"` or `</`:
#      a JSON string's closing quote and an HTML closing tag survive, while a quote, `<` or `'`
#      inside the address cannot end it early. With `\u002f`, `\/` and `\\/` read as `/` and
#      `\u0040` as `@`, the authority ends at the first `/`, `?`, `#`, `<`, `>` or `'`; any other
#      escape inside it, or an `&` or `%` in its host (`&#64;`, `%40`), prints `scheme://***`,
#      because the escaped byte may be the `@` and what precedes it a password.
#   Text with no address and no token comes back byte-identical.
# NOT MASKED: a credential after whitespace, an unescaped `"` or `</` inside an address; an
# address whose `//` is spelt any other way (an HTML entity, `%2F`); a credential a server echoes
# outside an address.
#
# THE ONE MASK every server body this lib renders or logs goes through (card#9777), and the one
# the lib-sourcing bins use where they quote a body themselves — `grep -n kb_mask_token bin/`
# lists the sites rather than this comment restating them. A server that renders debug output echoes the
# request's own headers into its error page (measured, card#9301), so any body can carry
# `Authorization: Bearer <token>` verbatim, and a server quoting the request URL hands back a
# credential in the api base's path or query. The literal token rather than a pattern scrub, for
# the reason kb_render_refusal gives. promote-released-cards' resp_detail carries its own copy of
# this mask, because it may not source the lib; tests/mirror-pair-parity-selftest.sh § 8 holds
# the two renders byte-equal.
#
# IT ASSIGNS BY NAME (`printf -v`) RATHER THAN PRINTING, and that is the point: `$(…)` strips
# trailing newlines, so a printing helper would change the bytes every log line carries — the
# fetch_board_cards body ends in the newline curl's -w marker is preceded by. Its locals carry a
# `_kbmt_` prefix so no caller variable name is shadowed by one of them. Its <token> argument is
# traced at the call, so a caller suspends xtrace on that line (kb_xtrace_off, card#11204).
kb_mask_token() {
    local _kbmt_t="$3" _kbmt_v _kbmt_c _kbmt_h="" _kbmt_u="" _kbmt_p="" _kbmt_r _kbmt_a _kbmt_i _kbmt_n
    local -a _kbmt_seg=() _kbmt_out=() _kbmt_at=() _kbmt_sch=() _kbmt_dec=() _kbmt_cut=() _kbmt_red=()
    local -a _kbmt_sent=("$2")
    if [[ "$2" == *[$'\r\n']* ]]; then
        # A CR ends a line too: curl sends nothing of a header line after one. The bearer goes before
        # the later lines, so that a short part of one of them cannot break it up.
        mapfile -t _kbmt_seg <<<"${2//$'\r'/$'\n'}"
        _kbmt_sent+=("${_kbmt_seg[0]}")
        for _kbmt_v in "${_kbmt_seg[@]:1}"; do
            [[ "$_kbmt_v" != *[:\;]* ]] || _kbmt_sent+=("${_kbmt_v%%[:;]*}" "${_kbmt_v#*[:;]}")
        done
        for _kbmt_i in "${!_kbmt_sent[@]}"; do
            _kbmt_v="${_kbmt_sent[_kbmt_i]}"; _kbmt_v="${_kbmt_v#"${_kbmt_v%%[!$' \t\v\f']*}"}"
            _kbmt_sent[_kbmt_i]="${_kbmt_v%"${_kbmt_v##*[!$' \t\v\f']}"}"
        done
    fi
    for _kbmt_r in "${_kbmt_sent[@]}"; do
        [[ -n "$_kbmt_r" ]] || continue
        _kbmt_t="${_kbmt_t//"$_kbmt_r"/***}"
        _kbmt_v="${_kbmt_r//\//"\/"}"; [[ "$_kbmt_v" == "$_kbmt_r" ]] || _kbmt_t="${_kbmt_t//"$_kbmt_v"/***}"
        # Every replacement is quoted: since bash 5.2 an unquoted `&` in one stands for the match.
        _kbmt_v="${_kbmt_r//&/"&amp;"}"; _kbmt_v="${_kbmt_v//</"&lt;"}"; _kbmt_v="${_kbmt_v//>/"&gt;"}"
        _kbmt_v="${_kbmt_v//\"/"&quot;"}"; _kbmt_v="${_kbmt_v//\'/"&#039;"}"
        [[ "$_kbmt_v" == "$_kbmt_r" ]] || _kbmt_t="${_kbmt_t//"$_kbmt_v"/***}"
    done
    local LC_ALL=C
    local _kbmt_scheme='(^|[^A-Za-z0-9+.-])[0-9+.-]*([A-Za-z][A-Za-z0-9+.-]*)$'
    if ! [[ "$_kbmt_t" =~ :[/\\] ]]; then printf -v "$1" '%s' "$_kbmt_t"; return 0; fi
    # ONE LINEAR PASS. A regex that starts at the scheme re-reads a run of letters from each of
    # its letters, and a `%%` or `##` glob such as `${a%%[/?#]*}` re-matches the rest of the
    # string from every byte (bash 5.2: 0.7 s on a 200k-byte address), so neither runs over the
    # body or over an address, whose length the server chooses. Each search for where an
    # address, its authority or its host ends, here and in kb_redact_url_userinfo, is an
    # anchored regex; the `#*://` and `%%://*` globs left stop at the scheme's `://`. mapfile
    # splits the body at every ':' in one read, and each segment is then read once: an address
    # starts at a segment opening `/` or `\` whose previous segment ends in a scheme.
    local _kbmt_atom='[^[:space:]"\\<]|<*\\[^[:space:]]|<+[^/[:space:]"\\<]'
    local _kbmt_sep='(/|\\/|\\\\/|\\u002[fF])'
    local _kbmt_auth="^[^/?#<>']*"
    mapfile -t -d : _kbmt_seg <<<"$_kbmt_t"
    _kbmt_n="${#_kbmt_seg[@]}"; _kbmt_seg[_kbmt_n-1]="${_kbmt_seg[_kbmt_n-1]%$'\n'}"
    _kbmt_out=("${_kbmt_seg[0]}")
    for (( _kbmt_i = 1; _kbmt_i < _kbmt_n; _kbmt_i++ )); do
        _kbmt_c=":${_kbmt_seg[_kbmt_i]}"
        if [[ -z "$_kbmt_h" ]]; then
            # A scheme holds no ':', so it lies at the end of the previous element; this regex
            # starts only after a byte that cannot be in one, so each byte is read once.
            if [[ "$_kbmt_c" =~ ^:$_kbmt_sep$_kbmt_sep ]] && _kbmt_v="${BASH_REMATCH[0]}" \
               && [[ "${_kbmt_out[${#_kbmt_out[@]}-1]}" =~ $_kbmt_scheme ]]; then
                _kbmt_h="${BASH_REMATCH[2]}"; _kbmt_u=""; _kbmt_p=""; _kbmt_c="${_kbmt_c:${#_kbmt_v}}"
            else
                _kbmt_out+=("$_kbmt_c"); continue
            fi
        fi
        # Inside an address: it runs on through this segment while every byte is an atom.
        _kbmt_c="$_kbmt_p$_kbmt_c"; _kbmt_p=""
        [[ "$_kbmt_c" =~ ^($_kbmt_atom)* ]]; _kbmt_u+="${BASH_REMATCH[0]}"
        _kbmt_c="${_kbmt_c:${#BASH_REMATCH[0]}}"
        if [[ -z "$_kbmt_c" ]] && (( _kbmt_i < _kbmt_n - 1 )); then continue; fi
        # An atom cut in two by the next segment start (`<` or `\` before a `:`) is completed there.
        if [[ "$_kbmt_c" =~ ^(<+|<*\\)$ ]] && (( _kbmt_i < _kbmt_n - 1 )); then _kbmt_p="$_kbmt_c"; continue; fi
        # The address is read. The slash spellings `\u002f`, `\/` and `\\/` and the `@` spelling
        # `\u0040` are decoded; the authority then ends at the first `/`, `?`, `#`, `<`, `>` or `'`.
        # Any other escape INSIDE the authority is left as it is, so the redactor's backslash rule
        # prints no host: an escaped `@` (`\@`, `\\u0040`) would otherwise end the authority before
        # the `@` and print the userinfo as the host. After the authority any escape, and a `<`,
        # `>` or `'`, is read as a `/`. These replacements cost one address's length times its
        # escape count, not the body's.
        _kbmt_u="${_kbmt_u//\\u002[fF]/\/}"; _kbmt_u="${_kbmt_u//\\u0040/@}"
        _kbmt_u="${_kbmt_u//'\\/'/\/}"; _kbmt_u="${_kbmt_u//'\/'/\/}"
        [[ "$_kbmt_u" =~ $_kbmt_auth ]]; _kbmt_a="${BASH_REMATCH[0]}"; _kbmt_r="${_kbmt_u:${#_kbmt_a}}"
        _kbmt_r="${_kbmt_r//\\?/\/}"; _kbmt_u="$_kbmt_a${_kbmt_r//[<>\']/\/}"
        _kbmt_at+=("${#_kbmt_out[@]}"); _kbmt_sch+=("$_kbmt_h"); _kbmt_dec+=("$_kbmt_h://$_kbmt_u")
        if [[ "$_kbmt_u" =~ [/?#] ]]; then _kbmt_cut+=(1); else _kbmt_cut+=(""); fi
        _kbmt_out+=("" "$_kbmt_c"); _kbmt_h=""
    done
    if (( ${#_kbmt_dec[@]} )); then
        # Every address through the redactor in ONE subshell. Its output never holds a newline,
        # because an address holds no whitespace.
        mapfile -t _kbmt_red < <(for _kbmt_r in "${_kbmt_dec[@]}"; do kb_redact_url_userinfo "$_kbmt_r"; printf '\n'; done)
        for _kbmt_i in "${!_kbmt_dec[@]}"; do
            _kbmt_r="${_kbmt_red[_kbmt_i]}"; _kbmt_a="${_kbmt_r#*://}"
            [[ "$_kbmt_a" == "$KB_URL_USERINFO_MASK" || -z "${_kbmt_cut[_kbmt_i]}" ]] \
                || { [[ "$_kbmt_a" =~ ^[^/?#]* ]]; _kbmt_r="${_kbmt_r%%://*}://${BASH_REMATCH[0]}/…"; }
            # The scheme is still at the end of the text before it.
            _kbmt_out[_kbmt_at[_kbmt_i]]="${_kbmt_r:${#_kbmt_sch[_kbmt_i]}}"
        done
    fi
    printf -v "$1" '%s' "${_kbmt_out[@]}"
}

# kb_print_header <file>: print the comment block that opens a script, without its shebang: the
# help text of a tool whose header is its manual. A tool that does not source this lib
# carries the awk line itself.
kb_print_header() { awk 'NR>1 { if (substr($0,1,1) == "#") print; else exit }' "$1"; }

# kb_require_value <flag> <value>: returns 1 (with a diagnostic) unless a value-taking
# option was given a non-empty value. Callers pass `"$1" "${2:-}"` from the arg loop.
#
# WHY THIS EXISTS. An option that consumes "$2" and is later dispatched with `[[ -n "$var" ]]`
# treats an explicitly-EMPTY value as an ABSENT flag, so `--flag ""` silently selects the
# default path instead of doing what was asked. The unexpanded shell variable is the common
# way in: `--dl "$DL"` with DL unset stamps nothing and still exits 0, so a card that should
# carry a correlation ref silently doesn't — and never promotes at release. In
# promote-released-cards the same shape disabled the anti-resurrection guard while printing a
# summary identical to a guarded run (card#5144, its own mirrored copy). None of these flags
# has a meaningful empty value: an intentional clear is a SPELLED sentinel, as `--swimlane
# none` already is. Dispatching on the FLAG being seen rather than on its VALUE being
# non-empty is what the guard restores.
#
# It also converts a trailing flag with no argument at all — `kbcard patch --task 5 --dl` —
# from a bare `set -u` unbound-variable error naming nothing into a diagnostic naming the flag.
#
# (promote-released-cards carries an inline mirror of this, as do release-pr-body,
# release-artifacts-check and release-tag-check — each is vendored standalone and must not source
# this lib. As with kb_require_https_host the agreement is CHECKED rather than asked for:
# tests/mirror-pair-parity-selftest.sh derives the copy set from the tree and drives every copy
# against this one over one corpus, so a fifth is compared on the day it lands.)
kb_require_value() {
    [[ -n "${2:-}" ]] && return 0
    echo "$(_kb_prog): $1 requires a non-empty value" >&2
    return 1
}

# kb_require_positional <slot> <arg> <name> [suffix]: the POSITIONAL-axis twin of
# kb_require_value. Returns 1 with a diagnostic when <arg> is empty, or when <slot> — the
# destination variable's CURRENT value — is already set, i.e. <arg> is a SECOND positional.
# <name> is the placeholder as the usage line spells it (`<card-id>`); [suffix] is appended to
# every diagnostic, for a caller whose refusals carry a standing qualifier.
#
# THE CALLER OWNS THE EXIT STATUS, and its own usage line. board-card-start refuses at 0 — it
# runs from a git hook and must never block a checkout (docs/HOOKS.md) — while adopt-to-dl,
# install-board-hooks and kbcard are ordinary CLIs and refuse at 2. An owner that also owned the exit
# would have to pick one and break the other, so it answers the QUESTION and leaves the POLICY
# at the call site, the same split promote-released-cards documents for its own guards.
#
# WHY <slot> IS THE DESTINATION VARIABLE and not a seen-flag: rejecting an EMPTY positional
# outright rather than storing it is exactly what makes `-n "$slot"` a sound "have I seen
# one?". While an empty was invisible to that test, `adopt-to-dl "" 4242` silently adopted
# 4242 though the caller had written two positionals. install-board-hooks tried a separate
# seen-flag and removed it: with empties refused here nothing could reach it, and a mutation
# of it could not be made to fail.
#
# NOT MERGEABLE WITH kb_require_value despite the twin naming. Inside a function `$#` is the
# FUNCTION's arity, and kb_require_value's 1-arg shape is contracted with the OPPOSITE answer
# (`kb_require_value --dl` → rc 1, asserted in tests/kb-board-lib-selftest.sh). The flag-value
# axis and the positional axis need opposite verdicts on the same input shape.
#
# EMPTY IS TESTED FIRST, deliberately: all three call sites tested it first before this hoist,
# so "slot already full AND arg empty" still reports the EMPTY. Reordering would be a silent
# user-visible change on a case nobody would have thought to test.
#
# (install-board-hooks carries an inline mirror of this — it is vendored standalone and does
# not source this lib; keep the two in sync, as with kb_require_https_host.
# tests/kb-positional-guard-selftest.sh runs one assertion matrix against BOTH copies.)
kb_require_positional() {
    local slot="$1" arg="$2" name="$3" suffix="${4:-}"
    if [[ -z "$arg" ]]; then
        echo "$(_kb_prog): $name is empty (an unexpanded variable?)$suffix" >&2
        return 1
    fi
    if [[ -n "$slot" ]]; then
        echo "$(_kb_prog): unexpected extra argument: $arg$suffix" >&2
        return 1
    fi
    return 0
}

# kb_url_host <url>: the AUTHORITY HOST of a URL, per RFC 3986 — with no opinion about
# scheme, port or path. Empty when the string has no authority. A bracketed IPv6 literal
# comes back WITH its brackets ("[::1]"), which is the RFC 3986 host and the spelling an
# operator declares; a single trailing dot (the absolute/FQDN form) is stripped, because
# it names the same host to DNS and to curl.
#
# IT DOES NOT CASE-FOLD, and the callers that compare its result do so literally. DNS names are
# case-insensitive, so `https://Kanban.Example/` against KANBAN_EXPECTED_HOST=kanban.example
# is a FALSE REFUSAL. That is deliberate rather than overlooked, and the constraint is the
# VENDORED MIRROR, not the two host guards in this lib — those both read their host from this one
# function, so they cannot disagree about a string whatever it does. `host_ok` in
# bin/promote-released-cards is the copy that must not source this lib, so a fold here that
# is not also made there splits one guard into two policies, and the case matrix in
# tests/kb-host-guard-selftest.sh asserts the two copies AGREE on every row. Fold in BOTH
# copies or in neither. Meanwhile the refusal prints both spellings side by side, so an
# operator hitting the false refusal sees the cause.
#
# ⛔ THIS PARSER MUST AGREE WITH CURL ABOUT WHERE THE AUTHORITY ENDS, and the reason is in
# tests/kb-host-guard-selftest.sh's header: it once terminated the authority at '/' ALONE,
# so `https://evil.example#@good.host` left the fragment in the string, the userinfo strip
# took everything after the LAST '@', and the guard read `good.host` and ACCEPTED while curl
# discarded the fragment and sent the bearer token to evil.example. A guard that parses a
# URL differently from the client that fetches it is an exfiltration primitive, not a guard.
#
# IT IS ONE FUNCTION BECAUSE IT HAS SEVERAL CALLERS AND THE MATRIX ABOVE IS THE COST OF
# GETTING IT WRONG (canon #5). kb_require_https_host guards a PR-editable committed
# api_base; kb_require_known_api_host guards the operator's own resolved KBCARD_API. Two
# policies, two schemes admitted — but exactly ONE answer to "what host is this".
# kb_redact_url_userinfo below reads that boundary too and takes it from the same
# prose, for the same reason — see its own ⛔ note.
#
# ⛔ THE RESULT IS FOR COMPARING, NOT FOR PRINTING. A login that holds a raw '/', '?' or '#' ends
# the authority early, and the "host" is then a piece of the username or password. A message
# passes the base through kb_redact_url_userinfo first and prints the host of that.
#
# The scheme is stripped only when the string actually starts with one: `${u#*://}` alone
# would match the FIRST `://` anywhere, so a schemeless `host/p?x://y` would parse as `y`.
kb_url_host() {
    local u="$1"
    kb_ere_match "$u" '^[A-Za-z][A-Za-z0-9+.-]*://' && u="${u#*://}"
    u="${u%%[/?#]*}"   # authority ends at the FIRST of / ? # (RFC 3986) — not '/' alone
    u="${u##*@}"       # strip userinfo — host is after the last '@' (RFC 3986)
    # THE PORT STRIP CANNOT START AT THE FIRST ':' — an IPv6 IP-literal is nothing but
    # colons, so `[::1]:8080` cut there yields `[`, and `[fe80::1]` yields `[fe80`. RFC 3986
    # ends the IP-literal at ']' and curl agrees (measured: `https://[::1]:8080/api`
    # connects to `::1` port 8080), so the host is everything through the FIRST ']'. An
    # unclosed '[' has no host to find: it keeps the plain strip, and curl rejects such a
    # URL outright (exit 3, "bad range specification"), so nothing is ever sent with it.
    case "$u" in
        \[*\]*) u="${u%%\]*}]" ;;
        *)      u="${u%%:*}" ;;
    esac
    # ONE trailing dot, not a run: `kanban.example.com.` is the absolute spelling of the same
    # name and resolves identically, while `kanban.example.com..` is not a name at all and
    # must keep failing the comparison rather than be normalised into one.
    printf '%s' "${u%.}"
}

# KB_URL_USERINFO_MASK — what a redacted userinfo component reads as. A constant so the two
# copies of the redactor (here and the promote-released-cards mirror) cannot disagree about
# the spelling, and so an assertion can name it once. Same plain-assignment reasoning as
# KB_API_RC_TRANSPORT below: the lib is sourced more than once in some shells, where a
# `readonly` re-assignment is fatal.
KB_URL_USERINFO_MASK='***'
# What an operator does about a base whose host is not printed.
KB_URL_HOST_HIDDEN_FIX="correct KBCARD_API (remove any space or Windows line end; in a login, write '/' as %2F, '?' as %3F and '#' as %23; write '@' as %40 in a login or a path)"

# kb_redact_url_userinfo <url>: the url with any RFC 3986 USERINFO component replaced by
# $KB_URL_USERINFO_MASK, its query and fragment dropped, and scheme, host, port and path
# byte-identical. An api_base needs no query or fragment and either can carry a token. A url with
# no userinfo, query or fragment comes back unchanged, so a message about an ordinary api_base
# prints it as configured.
#
# ⛔ WHEN THE HOST CANNOT BE TOLD APART FROM A PASSWORD, ONLY `<scheme>$KB_URL_USERINFO_MASK`
# COMES BACK. A password holding a raw '/', '?' or '#' ends the authority cut early, so its
# '@' lands after the cut and the cut alone would return the password verbatim. The cases:
# an '@' anywhere after the authority; a backslash, whitespace or control character anywhere;
# an '&' in the host part, which no host name holds and which an HTML entity spelling the '@'
# (`&#64;`, `&#x40;`) leaves there; a '%' in the host part, which a percent-encoded '@' (`%40`)
# leaves there; a ':' in the host part followed by anything but digits. An IPv6 literal `[...]`
# is excepted from the last two, so a zone id (`[fe80::1%25eth0]`) keeps its host.
#
# WHY IT EXISTS (card#7500). `https://user:password@host/api/v3` is a SUPPORTED api_base and
# the host guards ACCEPT it — correctly: they judge the HOST and nothing else, and
# tests/kb-host-guard-selftest.sh pins that acceptance as a row. The defect was never the
# guard, it was the RENDER. Ten error paths printed the resolved base verbatim, four of them
# into a durable on-disk log ($KB_LOG_FILE here, $KB_BCS_LOG in board-card-start), so a
# password reached stderr — hence any CI log — and outlived the run on disk. Canon #20: a
# resolved secret must never reach an output stream, and "already emitted" means leaked.
#
# ⛔ IT REDACTS A URL, NEVER A FINISHED MESSAGE. A caller redacts at the point the base is
# RESOLVED — once, into a `*_shown` / `*_SHOWN` variable that every message in that scope
# then prints — so a message added later inherits the redaction instead of having to
# remember a regex. tests/url-userinfo-render-selftest.sh is the gate that keeps that true:
# it re-derives the renderable-URL population from the shipped tree every run and reds on a
# render of a raw one.
#
# ⛔ IT USES kb_url_host's AUTHORITY BOUNDARY, AND IT MUST. `https://evil.example#@good.host`
# has no userinfo at all: the '@' is in the FRAGMENT, curl discards the fragment, and the
# authority is evil.example — which is why the guard refuses it (the #4346 row). A redactor
# that cut at the last '@' anywhere in the string would rewrite that exact hostile input into
# `***@good.host`, printing a refusal that names the host the guard was protecting as though
# it were the one being contacted. The authority ends at the FIRST of / ? # and the userinfo
# is what precedes the LAST '@' INSIDE it. That row prints no host at all (the case above),
# which still never names good.host.
#
# THE WHOLE USERINFO GOES, not just the password half. A username is a credential component
# in its own right (and is routinely an email address), and splitting at ':' to preserve it
# is a second parse bought for nothing. The '@' SURVIVES the mask, so `***@host` still tells
# an operator that the base carried userinfo — a fact they may need and cannot recover from
# the host alone.
kb_redact_url_userinfo() {
    local u="$1" scheme="" auth rest host
    # Scheme stripped only when the string actually STARTS with one — the same reasoning as
    # kb_url_host: a bare `${u#*://}` matches the FIRST `://` anywhere, so a schemeless
    # `host/p?x://y` would lose everything up to it.
    if kb_ere_match "$u" '^[A-Za-z][A-Za-z0-9+.-]*://'; then
        scheme="${u%%://*}://"; u="${u#*://}"
    fi
    # The authority ends at the FIRST of / ? # (RFC 3986). Each cut is a regex rather than a
    # `%%` / `##` glob: those re-match the rest of the string from every byte, so a
    # server-supplied address 100k bytes long took seconds.
    kb_ere_match "$u" '^[^/?#]*'; auth="${BASH_REMATCH[0]}"
    rest="${u:${#auth}}"       # …the path is returned untouched, the query and fragment dropped
    # When the host cannot be told apart from a password, print no host at all.
    case "$rest" in *@*) printf '%s%s' "$scheme" "$KB_URL_USERINFO_MASK"; return 0 ;; esac
    case "$1" in *\\*|*[[:space:][:cntrl:]]*) printf '%s%s' "$scheme" "$KB_URL_USERINFO_MASK"; return 0 ;; esac
    kb_ere_match "$auth" '^(.*@)?([^@]*)$'; host="${BASH_REMATCH[2]}"
    case "$host" in
        *\&*) printf '%s%s' "$scheme" "$KB_URL_USERINFO_MASK"; return 0 ;;
        \[*) ;;
        *%*|*:*[!0123456789]*) printf '%s%s' "$scheme" "$KB_URL_USERINFO_MASK"; return 0 ;;
    esac
    case "$auth" in
        *@*) auth="$KB_URL_USERINFO_MASK@$host" ;;
    esac
    kb_ere_match "$rest" '^[^?#]*'
    printf '%s' "$scheme$auth${BASH_REMATCH[0]}"
}

# kb_require_known_api_host <api_base>: the PREFLIGHT (card#7245). Returns 0 only when the
# resolved API base names a host somebody DECLARED in $KANBAN_EXPECTED_HOST — that host, or
# a subdomain of it. Anything else, INCLUDING an unset/empty KANBAN_EXPECTED_HOST, is a
# refusal at rc 1 with the remediation on stderr.
#
# ⛔ ITS PREDICATE IS THE HOST AND ONLY THE HOST — deliberately narrower than
# kb_require_https_host's, which also requires https:// because the value it judges is
# PR-editable and its caller is about to send a release-CI writeback token. This one judges
# the operator's own ~/.kanban-host.env, where an http://127.0.0.1 board is a legitimate
# install; adding a scheme rule here would refuse those with a message about a host.
#
# WHY IT REFUSES WHEN NOTHING IS DECLARED, rather than waving an undeclared host through.
# With no expected host on record, EVERY host is unrecognised — "no opinion" and "any host
# is fine" are the same behaviour, and the second is what took the reference host down: an
# E2E harness replaced ~/.kanban-host.env wholesale, which both re-pointed KBCARD_API at a
# name that does not resolve on that box AND deleted the KANBAN_EXPECTED_HOST line, so a
# guard keyed on "set and mismatched" would have stayed silent through the one write it
# existed to catch. The operator learned instead from `Could not resolve host` and then, for
# twenty minutes, HTTP 401. That is the same fail-closed regime kb_require_https_host has
# had since v0.9.0, on the same variable, so a host that already satisfies one satisfies
# both and no second thing has to be configured.
kb_require_known_api_host() {
    local api="$1"
    # The same one-trailing-dot normalisation kb_url_host applies to the parsed host, applied
    # to the DECLARED one — an operator who copied the FQDN spelling out of their own
    # KBCARD_API would otherwise be refused with `'h' is not 'h.'`. It runs BEFORE the
    # empty test, so a declaration of "." alone normalises to empty and fails CLOSED rather
    # than becoming a wildcard.
    local expect="${KANBAN_EXPECTED_HOST:-}"; expect="${expect%.}"
    # THE ONLY SPELLING OF THE BASE THAT MAY BE RENDERED, resolved once here so every message
    # below — including one added later — prints it rather than $api (card#7500). An api_base
    # is allowed to carry userinfo and this function's messages are stderr.
    local api_shown; api_shown="$(kb_redact_url_userinfo "$api")"
    if [[ -z "$expect" ]]; then
        echo "$(_kb_prog): KANBAN_EXPECTED_HOST is not set, so no api host is recognised — refusing to use '$api_shown'" >&2
        echo "$(_kb_prog):   → add   export KANBAN_EXPECTED_HOST=\"<the host part of KBCARD_API>\"   to ~/.kanban-host.env (docs/INSTALL.md §3)" >&2
        return 1
    fi
    local host; host="$(kb_url_host "$api")"
    if [[ -n "$host" && ( "$host" == "$expect" || "$host" == *".$expect" ) ]]; then
        return 0
    fi
    # The parsed host can be a piece of a password, so a message takes the host of the masked base.
    local host_shown; host_shown="$(kb_url_host "$(kb_redact_url_userinfo "$api")")"
    echo "$(_kb_prog): api base host '$host_shown' is not '$expect' (or a subdomain of it) — refusing to use '$api_shown'" >&2
    if [[ "$host_shown" == "$KB_URL_USERINFO_MASK" ]]; then
        echo "$(_kb_prog):   → the host is not printed, because it cannot be told apart from a password: $KB_URL_HOST_HIDDEN_FIX in ~/.kanban-host.env (or \$KANBAN_HOST_ENV)" >&2
        return 1
    fi
    echo "$(_kb_prog):   → if '$host_shown' IS your board host, set KANBAN_EXPECTED_HOST=\"$host_shown\" in ~/.kanban-host.env; otherwise KBCARD_API in ~/.kanban-host.env (or \$KANBAN_HOST_ENV) is pointing somewhere you did not intend — check whether something rewrote it" >&2
    return 1
}

# kb_require_https_host <api_base>: fail-closed guard for a CONFIG-supplied API base
# (the .release-pr.json .promote.api_base, which a PR can edit). Asserts the base is
# https:// AND its host is the expected host or a subdomain of it — so a malicious
# api_base pointed at an attacker host cannot exfiltrate the bearer token (#3570). The
# expected host is $KANBAN_EXPECTED_HOST — REQUIRED, no baked default: this toolkit is
# vendored by operators on their own kanban hosts, so there is no host to safely assume.
# If it is unset/empty the guard fails CLOSED (returns 1) and the caller MUST NOT send the
# token. The host comes from kb_url_host above — ONE parser, which owns the RFC 3986
# reasoning and the hostile-URL history; it is not restated here. So none of
# `https://good.host@evil/` (→ evil), `https://good.host.evil/`, or the delimiter splits
# slip through. Prints a diagnostic and returns 1 on violation.
# (promote-released-cards carries an inline mirror of this — it is vendored standalone
# and must not source this lib; keep the two in sync, INCLUDING this required-var check.)
# Any future edit here or to kb_url_host must keep the hostile-URL matrix in
# tests/kb-host-guard-selftest.sh green — that file asserts every case against BOTH copies.
kb_require_https_host() {
    local api="$1"
    local expect="${KANBAN_EXPECTED_HOST:-}"; expect="${expect%.}"   # see kb_require_known_api_host
    if [[ -z "$expect" ]]; then
        echo "$(_kb_prog): KANBAN_EXPECTED_HOST must be set to the expected api host before sending the writeback token; refusing to send" >&2
        return 1
    fi
    # See kb_require_known_api_host — one resolution of the renderable spelling per guard.
    local api_shown; api_shown="$(kb_redact_url_userinfo "$api")"
    case "$api" in
        https://*) ;;
        *) echo "$(_kb_prog): refusing to send token — api_base is not https:// ($api_shown)" >&2; return 1 ;;
    esac
    local host; host="$(kb_url_host "$api")"
    if [[ -n "$host" && ( "$host" == "$expect" || "$host" == *".$expect" ) ]]; then
        return 0
    fi
    # The host of the masked base, as in kb_require_known_api_host.
    echo "$(_kb_prog): refusing to send token — api_base host '$(kb_url_host "$(kb_redact_url_userinfo "$api")")' is not '$expect' (or a subdomain of it); KANBAN_EXPECTED_HOST is the expected host" >&2
    return 1
}

# KB_API_RC_TRANSPORT — the rc kb_api returns when the request DID NOT COMPLETE, as
# distinct from rc 1, which means the server ANSWERED and the answer was not a 2xx
# (card#6680). Callers branch on the NAME; the number itself is arbitrary and pinned here.
# It is deliberately NOT 1 (the answered-non-2xx state — every existing caller's `|| …`
# reading of that must not change), NOT 2 (every CLI in this repo exits 2 for a usage error,
# so an rc propagated onward by a future `|| return $?` would read as one), and NOT 3–5
# (fetch_board_cards' own rc vocabulary, which this must not be mistaken for — the two
# fetchers have separate contracts). It is also NOT curl's exit status: curl's rc is LOGGED,
# never returned.
#
# A plain assignment, not `readonly` and not `${…:=}`: the lib is sourced more than once in
# some shells (a selftest sources it, then sources a bin that sources it again), where a
# readonly re-assignment is fatal — and a `:=` default would let an ambient environment
# variable redefine what "the request never completed" means, up to and including 0.
KB_API_RC_TRANSPORT=7

# _kb_curl_reason <curl exit status>: why curl failed, on stdout, in this lib's own words.
# ⛔ NOT CURL'S STDERR, masked or not. curl quotes its configuration there: with
# http_proxy='user:PW/x@host' it prints the whole setting ("Unsupported proxy syntax in '…'"), and
# with 'http://PW/x@host' it takes the password for a host name ("Could not resolve proxy: PW"),
# where no mask can know it. A `verbose` in ~/.curlrc adds the request's Authorization header.
_kb_curl_reason() {
    local why
    case "$1" in
        2)  why="curl refused an option, possibly one in ~/.curlrc" ;;
        3)  why="the URL is malformed" ;;
        5)  why="the proxy setting could not be parsed, or the proxy's host name could not be resolved" ;;
        6)  why="the host name could not be resolved" ;;
        7)  why="no connection to the host or its proxy, or an unsupported proxy type" ;;
        18) why="the answer ended before it was complete" ;;
        28) why="the request timed out" ;;
        35) why="the TLS handshake failed" ;;
        52) why="the server sent no answer" ;;
        55) why="sending the request failed" ;;
        56) why="receiving the answer failed, or the proxy refused the connection" ;;
        60) why="the server's TLS certificate could not be verified" ;;
        77) why="the CA certificate file could not be read" ;;
        97) why="the proxy handshake failed" ;;
        126|127) why="curl could not be run" ;;
        *)  why="see EXIT CODES in the curl manual" ;;
    esac
    printf 'curl: (%s) %s' "$1" "$why"
}

# kb_api <method> <path> [body]: fail-closed. Prints the response body on a 2xx and
# returns 0; on any failure prints a diagnostic to stderr and returns non-zero with NO
# body on stdout.
#
# Returns — THE rc contract. THE TWO NON-ZERO rcs ARE TWO DIFFERENT STATES, and a caller
# that reports the outcome of a WRITE must not merge them (card#6680):
#   rc 0                     2xx. The response body is on stdout.
#   rc 1                     THE SERVER ANSWERED and the answer was not a 2xx (403 / 404 /
#                            422 / 500 …). KB_HTTP carries that status. For a write, a 4xx
#                            is a refusal: it did not land. A 5xx leaves the outcome UNKNOWN,
#                            because the server may have saved it before it failed.
#   rc $KB_API_RC_TRANSPORT  THE REQUEST DID NOT COMPLETE — curl exited non-zero, so this
#                            call read no answer at all and KB_HTTP is "000". For a write
#                            the outcome is UNKNOWN, NOT "nothing was written": a
#                            --max-time 28 or a connection reset mid-response answers a
#                            transaction the server may already have COMMITTED exactly as
#                            one that never arrived does.
# (The `rc N` spelling is deliberate. `^#   [0-4]  ` is fetch_board_cards' contract shape and
# tests/fetch-board-cards-caller-claims-selftest.sh asserts that exactly five lines in this
# file take it — one per rc — so that a second copy of THAT list cannot grow beside it. A
# second function's contract wearing the same shape is what that assertion cannot tell from
# the copy it exists to catch, so this one wears a different one.)
#
# WHY THE rc CARRIES IT, when KB_HTTP already holds the status. KB_HTTP is a global set
# INSIDE this function, and the caller shape that dominates this tree is
# `resp="$(kb_api …)" || …` — a command substitution, i.e. a subshell, whose assignment to
# KB_HTTP the parent never sees. The rc is the only channel that crosses that boundary,
# which is also why kb_api_status exists (see below for why the two spell one distinction
# two ways). KB_HTTP is still set on both paths and is the right read for a caller that
# does NOT capture stdout through `$(…)` — board-card-start's `_bcs_patch` is one.
#
# EXISTING CALLERS ARE UNAFFECTED: both failure rcs are non-zero, so every `|| …`, `if !`
# and `if` bucket behaves exactly as it did, and rc 1 still means what it meant on the
# non-2xx path it was reached by most. A caller that wants the distinction tests
# `[[ $rc -eq $KB_API_RC_TRANSPORT ]]`.
#
# Knobs (set by the caller):
#   KB_LOG_FILE   append a failure line to this file (kbcard's failure log).
#   KB_API_ERRBODY=1  also echo the error response body to stderr (kbcard).
#   KB_API_QUIET=1    suppress the non-2xx stderr line (dl-a1, which lets its
#                     callers print their own FATAL message); transport failures
#                     are still reported.
#   KB_CURL_MAX_TIME  cap EACH request at N seconds (curl --max-time). Unset = no
#                     cap, so every existing caller is byte-for-byte unaffected
#                     (nothing in this repo sets it but board-snapshot, and it is
#                     never exported).
#                     This is the SAME knob fetch_board_cards honors, and it must
#                     stay that way: a caller has no way to tell which lib function
#                     it reached. When only one of the two honored it, a bounded
#                     paginated read sat beside an unbounded single read under one
#                     knob that looked global — the cap silently did not apply, and
#                     the hang it exists to prevent came back via the sibling.
#                     ⚠ It caps WRITES too, and the parity argument does NOT carry
#                     there: a timed-out POST/PATCH is AMBIGUOUS (the server may
#                     have committed it) and the most kb_api can say is that the
#                     request did not complete ($KB_API_RC_TRANSPORT — which is
#                     exactly that ambiguity, not a claim that nothing was
#                     written), so a non-idempotent retry can duplicate a card or
#                     burn a DL number. Set it around a read; do NOT export it
#                     process-wide over the bins that WRITE through this lib —
#                     enumerated, not recalled:
#                       kbcard                 POST + PATCH
#                       dl-a0-backfill-triaged PATCH
#                       dl-a1-register-field   POST + PATCH
#                       board-card-start       PATCH + POST
#                     (next-dl and adopt-to-dl are not themselves on that list:
#                     next-dl's dl-sequence claim is a raw curl outside this lib, so
#                     the knob never reaches it. adopt-to-dl stamps via a `kbcard`
#                     SUBPROCESS, so an EXPORTED cap DOES reach that write — through
#                     kbcard above, which is why exporting is the thing warned
#                     against. It does not burn a DL there: adopt-to-dl surfaces the
#                     minted DL BEFORE the write for exactly this reason, and the
#                     documented retry `--dl N` re-stamps idempotently. What you get
#                     is an ambiguous stamp to resolve by hand — bad, not corrupting.)
#                     ⚠ It bounds a REQUEST, not a caller's total runtime. N
#                     requests can still take N×cap — board-snapshot's cap does not
#                     by itself keep it inside the SessionStart hook timeout.
#
# KB_API_ERR_RESP — the RAW body of this call's non-2xx answer, set on that path only and emptied
# at the top of every call, so it never carries an earlier call's body. It is a global for the
# reason KB_HTTP is one, and it has the same subshell limit: it is readable by code that runs in
# the SAME shell as kb_api — kb_stage_write reads it that way — and never by a caller that
# captured kb_api through `$(…)`. It is RAW: kb_render_refusal_var, handed its NAME, is the only
# thing that may put it in front of an operator.
#
# ⛔ THE BEARER TOKEN IS MASKED OUT OF EVERY BODY THIS FUNCTION RENDERS (card#9777) — the
# KB_API_ERRBODY echo and both KB_LOG_FILE lines. A server that renders debug output echoes the
# request's own headers into its error page (measured, card#9301 — see kb_render_refusal), so a
# refused write's body can carry `Authorization: Bearer <KB_TOKEN>` verbatim, and the log line is
# DURABLE. The FAILED-CURL line is included because a transfer cut off mid-body (a --max-time
# expiry) leaves the part of the body already read in $out. The mask is kb_mask_token; an empty
# token masks nothing. curl's own stderr is rendered nowhere: see _kb_curl_reason. With
# `stderr = "-"` in ~/.curlrc curl writes it to stdout instead, so $out is no body at all for the
# statuses that quote a setting (2, 5, 7), where no server ever answered: it is dropped there.
#
# ⛔ AND NO NON-2xx BODY IS EVER IN A TRACED WORD (card#12177). xtrace prints an assignment with
# its value, so `out=…`, `resp=…` and `KB_API_ERR_RESP=…` each printed that echoed token under
# `bash -x`. xtrace is suspended from the capture until the answer is classified and restored on
# every path. A 2xx body is NOT covered: it is traced by this function's own closing printf and
# again at the caller's `x="$(kb_api …)"`.
kb_api() {
    local method="$1" path="$2" body="${3:-}"
    KB_API_ERR_RESP=""
    # -g (globoff) on every curl here: with globbing on, a '[' or '{' in the path makes curl
    # print the whole URL, userinfo included, in its "bad range" error.
    local args=(-sS -g -X "$method" -H "Accept: application/json")
    [[ -n "${KB_CURL_MAX_TIME:-}" ]] && args+=(--max-time "$KB_CURL_MAX_TIME")
    [[ -n "$body" ]] && args+=(-H "Content-Type: application/json" --data "$body")
    local out hdr _kbx
    # Auth fed via stdin herestring (-H @- <<<) so the token never enters argv (#3569) AND
    # the call is portable: a herestring redirects a regular temp file onto fd 0, avoiding the
    # /dev/fd process-substitution path that native mingw64/Git-Bash curl can't open (#34).
    # The header is built untraced and fed as a variable (kb_xtrace_off, card#11204).
    kb_xtrace_off _kbx; hdr="$(kb_auth_header "$KB_TOKEN")"; kb_xtrace_restore _kbx
    local t0="${EPOCHREALTIME:-}" _kbb
    kb_xtrace_off _kbb
    out="$(curl "${args[@]}" -H @- -w $'\n__HTTP__%{http_code}' "$KB_API$path" 2>/dev/null <<<"$hdr")" || {
        local crc=$? out_shown reason
        kb_debug_request "$method" "$KB_API" "$path" 000 "$t0"
        reason="$(_kb_curl_reason "$crc")"
        case "$crc" in 2|5|7) out="" ;; esac
        kb_mask_token out_shown "${KB_TOKEN:-}" "${out%$'\n__HTTP__'*}"
        [[ -n "${KB_LOG_FILE:-}" ]] && echo "$(date -u +%FT%TZ) $method $path FAILED-CURL $reason${out_shown:+ — partial body: $out_shown}" >> "$KB_LOG_FILE"
        kb_xtrace_restore _kbb
        echo "$(_kb_prog): curl failed on $method $path: $reason" >&2
        # NOT rc 1 — nothing was read here, while rc 1 below means the server answered.
        KB_HTTP="000"; return "$KB_API_RC_TRANSPORT"
    }
    KB_HTTP="${out##*__HTTP__}"
    kb_debug_request "$method" "$KB_API" "$path" "$KB_HTTP" "$t0"
    local resp="${out%__HTTP__*}"
    if [[ ! "$KB_HTTP" =~ ^2 ]]; then
        # shellcheck disable=SC2034  # read by name: kb_stage_write hands it to kb_render_refusal_var
        KB_API_ERR_RESP="$resp"
        local resp_shown; kb_xtrace_off _kbx; kb_mask_token resp_shown "${KB_TOKEN:-}" "$resp"; kb_xtrace_restore _kbx
        kb_xtrace_restore _kbb
        [[ -n "${KB_LOG_FILE:-}" ]] && echo "$(date -u +%FT%TZ) $method $path HTTP-$KB_HTTP $resp_shown" >> "$KB_LOG_FILE"
        [[ "${KB_API_QUIET:-}" == 1 ]] || echo "$(_kb_prog): HTTP $KB_HTTP on $method $path" >&2
        [[ "${KB_API_ERRBODY:-}" == 1 ]] && echo "$resp_shown" >&2
        # The server ANSWERED: rc 1, and KB_HTTP names the status.
        return 1
    fi
    kb_xtrace_restore _kbb
    printf '%s' "$resp"
}

# kb_api_status <method> <path> [body]: status-exposing variant. Emits
# "<http>\n<body>" to stdout and ALWAYS returns 0, so a caller capturing the
# output via $() can branch on the EXACT status (e.g. dl-a1's idempotent
# 409/422 = already-registered) — a status the kb_api global can't carry across
# a command substitution. A transport failure yields http "000", and the body is then
# _kb_curl_reason's text, never curl's own and never the part of an answer already read.
#
# ITS DISCRIMINATOR IS THE STATUS LINE, NOT AN rc — deliberately, and this is the sibling
# half of card#6680. "000" is the ONE sentinel both functions use for "the request did not
# complete" (kb_api puts it on KB_HTTP and answers $KB_API_RC_TRANSPORT; this one puts it
# on the status line), so a caller here can already tell a transport failure from a 500 the
# server answered without parsing any message — board-card-start's card read does exactly
# that, and dl-a1's register call falls through to its FATAL arm on it.
#
# GIVING THIS FUNCTION A NON-ZERO rc TOO WOULD BREAK ITS CALLERS, which is why the one
# distinction is spelled two ways here rather than one: they capture it with a BARE
# assignment under `set -e` (`x="$(kb_api_status …)"`, as kb_api_status_var does), where
# any non-zero rc kills the script before the status line is ever read. "ALWAYS returns 0"
# is load-bearing, not incidental.
#
# ⛔ `x="$(kb_api_status …)"` TRACES THE BODY under `bash -x`: the capture and the print here run
# with xtrace suspended, but that assignment is the caller's own line. A server can echo the bearer
# token into any body (see kb_api), so a caller that keeps the body uses kb_api_status_var.
kb_api_status() {
    local method="$1" path="$2" body="${3:-}"
    local args=(-sS -g -X "$method" -H "Accept: application/json")
    # Honors KB_CURL_MAX_TIME for the same reason kb_api and fetch_board_cards do:
    # the knob means one thing across every fetcher in this lib, because a caller
    # cannot tell which one it reached. This is the THIRD — a parity claim that
    # covers two of three is just a wrong claim.
    [[ -n "${KB_CURL_MAX_TIME:-}" ]] && args+=(--max-time "$KB_CURL_MAX_TIME")
    [[ -n "$body" ]] && args+=(-H "Content-Type: application/json" --data "$body")
    local out hdr _kbx _kbb
    # Auth via stdin herestring (-H @- <<<) — token stays out of argv (#3569) + portable
    # (no /dev/fd process-sub dependency that breaks native mingw64 curl, #34). The header is
    # built untraced, as kb_api builds it (card#11204).
    # KB_HTTP is set on THIS path too, so the global agrees with the status line the caller
    # reads. Leaving it alone here left the PREVIOUS request's status standing while the
    # status line said 000 — two answers to one question, from one call (card#6680).
    kb_xtrace_off _kbx; hdr="$(kb_auth_header "$KB_TOKEN")"; kb_xtrace_restore _kbx
    local t0="${EPOCHREALTIME:-}"
    kb_xtrace_off _kbb
    out="$(curl "${args[@]}" -H @- -w $'\n__HTTP__%{http_code}' "$KB_API$path" 2>/dev/null <<<"$hdr")" || {
        local crc=$?
        KB_HTTP="000"; kb_debug_request "$method" "$KB_API" "$path" 000 "$t0"
        printf '000\n%s' "$(_kb_curl_reason "$crc")"; kb_xtrace_restore _kbb; return 0
    }
    KB_HTTP="${out##*__HTTP__}"
    kb_debug_request "$method" "$KB_API" "$path" "$KB_HTTP" "$t0"
    printf '%s\n%s' "$KB_HTTP" "${out%__HTTP__*}"
    kb_xtrace_restore _kbb
}

# kb_api_status_var <http-var> <body-var> <method> <path> [body]: kb_api_status, with the status and
# the body set in the CALLER's two named variables, and the body in no traced word. <body-var> is ""
# when the answer carried no body; trailing newlines are dropped, as `$(…)` drops them. Returns 0,
# with the caller's trace state as it was. KB_HTTP is NOT set in the caller, because the request
# still runs in a `$(…)`: <http-var> is the status.
#
# The body is RAW. A caller that passes it on as an ARGUMENT, or assigns a whole object cut out of
# it, suspends xtrace on that line (`$(kb_xtrace_off; kb_parse_resp "$body" …)`); one that shows it
# goes through kb_render_refusal_var or kb_mask_token.
kb_api_status_var() {
    local _kbas_x _kbas_r _kbas_b=""
    kb_xtrace_off _kbas_x
    _kbas_r="$(kb_api_status "${@:3}")"
    if [[ "$_kbas_r" == *$'\n'* ]]; then _kbas_b="${_kbas_r#*$'\n'}"; fi
    printf -v "$1" '%s' "${_kbas_r%%$'\n'*}"
    printf -v "$2" '%s' "$_kbas_b"
    kb_xtrace_restore _kbas_x
}

# KB_API_ERR_EXCERPT_MAX — the bound, in BYTES, on the server body kb_render_refusal quotes. The
# SAME number as promote-released-cards' API_ERR_EXCERPT_MAX, whose comment owns why it is this
# size; tests/mirror-pair-parity-selftest.sh § 8 reads both out of the shipped files and reds when
# they differ. A plain assignment for the reason KB_API_RC_TRANSPORT is one.
KB_API_ERR_EXCERPT_MAX=400

# kb_render_refusal <status> <body>: ONE LINE saying what the server answered — `HTTP <status>,
# server said: <excerpt>`, or `HTTP <status>, and the server sent no body` — where the excerpt is
# the body with this call's bearer token masked, flattened to one line, stripped of every byte a
# terminal would ACT on, and cut at $KB_API_ERR_EXCERPT_MAX bytes (saying so when it cuts).
#
# ⛔ IT IS A MIRROR, NOT A NEW RULE (card#9777). promote-released-cards' `resp_detail` is the
# original (card#9301) and owns the reasoning for every stage below; it is not restated here:
#   - the MASK is the literal token that went on the wire ($KB_TOKEN), because the bearer is the
#     one secret a response body can actually come to contain — a debug-rendering server echoes
#     request headers into its own error page, measured there. A pattern scrub is deliberately
#     not added: it would be one key name behind the next server while reading like a guarantee.
#   - the mask runs BEFORE the cut, because cutting first can split the token and leave a prefix
#     the literal match no longer finds.
#   - the scrub is C0 and DEL, not C1, because 0x80-0x9F overlaps UTF-8 continuation bytes.
#   - LC_ALL=C makes the cut a BYTE count on every runner locale.
# promote-released-cards may not source this lib (docs/CONSOLIDATION-PLAN.md § Stage D), so the
# two texts stay two; tests/mirror-pair-parity-selftest.sh § 8 drives both over one corpus and
# reds on any row where their output differs, envelope included.
#
# ⛔ PASS THE BODY BY NAME — kb_render_refusal_var <status> <varname> (card#12177). A body passed
# as an ARGUMENT is in the words xtrace prints, at the caller's call line and at this function's
# own `local`, so under `bash -x` an echoed token is traced before the mask ever runs. The by-name
# form reads the variable with xtrace suspended until the mask has run. kb_render_refusal
# <status> <body> is kept for vendored callers (this lib's symbols are consumer surface,
# VERSIONING.md) and delegates; its argument is traced as before.
kb_render_refusal() {
    local _kbrr_body="${2-}"
    kb_render_refusal_var "$1" _kbrr_body
}
kb_render_refusal_var() {
    local _kbrr_x _kbrr_ok=""
    # A BODY passed where the name goes would make `${!2}` print that body in bash's own
    # "invalid variable name" error and end the shell, so the name is checked first, untraced.
    local LC_ALL=C
    kb_xtrace_off _kbrr_x; [[ ! "${2-}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || _kbrr_ok=1; kb_xtrace_restore _kbrr_x
    [[ -n "$_kbrr_ok" ]] || {
        printf '%s: kb_render_refusal_var: argument 2 must be the NAME of the variable holding the body\n' "$(_kb_prog)" >&2
        return 2
    }
    # `local body=` expands its value before it declares the local, so a caller whose own variable
    # is named `body` is read rather than shadowed.
    kb_xtrace_off _kbrr_x; local body="${!2-}"; kb_mask_token body "${KB_TOKEN:-}" "$body"; kb_xtrace_restore _kbrr_x
    local status="$1"
    body="$(printf '%s' "$body" | tr '\n\r\t' '   ' | tr -d '\000-\010\013\014\016-\037\177' | tr -s ' ')"
    body="${body# }"; body="${body% }"
    if [[ -z "$body" ]]; then printf 'HTTP %s, and the server sent no body' "$status"; return 0; fi
    if [[ "${#body}" -gt "$KB_API_ERR_EXCERPT_MAX" ]]; then
        printf 'HTTP %s, server said: %s… [truncated at %s bytes]' \
            "$status" "${body:0:$KB_API_ERR_EXCERPT_MAX}" "$KB_API_ERR_EXCERPT_MAX"
        return 0
    fi
    printf 'HTTP %s, server said: %s' "$status" "$body"
}

# kb_stage_write <method> <path> <body>: THE ONE WRITE EVERY KANBAN STAGE CHANGE IN THIS TOOLKIT
# GOES THROUGH (card#9777) — a move (`PATCH /tasks/<id>.json`), a create that births a card in a
# stage (`POST /tasks.json`), and a cross-board move (`POST /tasks/<id>/move-board.json`). It is
# kb_api with ONE thing added: when the board answers non-2xx, stderr gets
#     <prog>: <METHOD> <path> answered HTTP <status>, server said: <redacted excerpt>
# — the method, the path, the status and the server's own explanation, rendered by
# kb_render_refusal. Everything else is kb_api's: the response body on stdout on a 2xx, the rc
# contract unchanged (0 / 1 the server answered non-2xx / $KB_API_RC_TRANSPORT the request did not
# complete — and kb_api's own `curl failed` line on that one), KB_HTTP set, KB_LOG_FILE appended,
# the token fed on stdin and never in argv. So a caller's `||` / `if !` arms are untouched by
# routing through it.
#
# WHY IT EXISTS. A stage write the board refuses has to say WHY, and the reason is in the body:
# a 403 (the token's role), a 422 (a stage id that is not this board's), and the kanban server's
# 422 refusing a terminal move on a parent card whose legs are still open.
# Before this, each mover rendered its refusal its own way or not at all: kbcard echoed the RAW
# body (bearer token included, if the server echoed it), board-card-start logged a bare status,
# dl-a1-register-field said "non-2xx or curl error". One primitive means a server-side refusal
# reaches every mover in one shape with nothing more to build at the call sites.
#
# IT OWNS THE RENDER, SO IT SILENCES kb_api's. KB_API_QUIET and KB_API_ERRBODY are shadowed for the
# one call: otherwise a caller that set KB_API_ERRBODY=1 (kbcard) would print the body twice, and a
# caller that set KB_API_QUIET=1 (dl-a1-register-field) would lose the render this exists to give.
#
# A body carrying NO workflow_stage_id is not refused: kbcard's `patch` shares one task PATCH with
# `move` (_kbc_stage_patch) whether or not it names a column, and splitting that write in two to
# keep a name literal would be the second divergent copy this function exists to end.
#
# promote-released-cards is the one stage writer that cannot call this — it may not source the
# lib — and its `resp_detail` renders the same excerpt; tests/mirror-pair-parity-selftest.sh § 8
# holds the two renderers equal.
kb_stage_write() {
    local method="$1" path="$2" body="$3" rc=0
    local KB_API_QUIET=1 KB_API_ERRBODY=""
    kb_api "$method" "$path" "$body" || rc=$?
    if [[ "$rc" -eq 1 ]]; then
        echo "$(_kb_prog): $method $path answered $(kb_render_refusal_var "${KB_HTTP:-}" KB_API_ERR_RESP)" >&2
    fi
    return "$rc"
}

# kb_parse_resp <response> [jq-opt…] <jq-filter>: the filter applied to a response body,
# printing NOTHING when that body is not JSON at all instead of dying on jq's parse error.
#
# kb_api decides success on the HTTP STATUS CLASS alone, so a 2xx carrying a proxy's HTML error
# page or a truncated read arrives at every projection in every one of these tools as a success.
# An unguarded `jq` there exits 5 under `set -e`, with jq's raw parse error as the caller's whole
# diagnostic — a status these tools document nowhere, from a program the caller never ran.
# Swallowing the parse failure hands the refusal back to the caller's OWN empty-value arm, which
# says it in that tool's words at that tool's rc. Empty is the only thing this can print on a
# parse failure, so it can never turn an unreadable body into a plausible value.
#
# Suppressing jq's stderr means ANY jq fault lands in that same arm — a filter the caller got
# wrong, or a jq that is missing/unrunnable — and so does a body that parsed PERFECTLY WELL but
# holds no such value (a 200 `[]` is valid JSON that `.data` cannot index). So a caller's
# diagnostic states only what is true in EVERY one of those arms — "no <thing> could be read out
# of the body" — never "the body is not JSON" and never "the body could not be parsed": both are
# specific claims about the server that are wrong in the other arms.
#
# IT LIVES HERE, not in one bin, because the shape it fixes is not one bin's. Every tool that
# reads through kb_api / kb_api_status meets the same 2xx, and the alternative to one owner is
# what the tree already grew: several inline near-copies of `jq … 2>/dev/null`, agreeing by
# habit, one of them (dl-a1's) silencing the MESSAGE while still letting the rc kill the script
# — which is the failure the suppression was written to prevent (card#6426, canon #5).
#
# THE CALLER STILL OWNS THE POLICY. This decides only what the value is; whether an empty value
# is fatal, fail-soft, or a fall-back default stays at each call site (the same mechanism/policy
# split kb_ere_match documents above). A caller with no empty-value arm must add one — an empty
# value silently accepted is the silent-empty trap, not a fix for it.
kb_parse_resp() {
    local resp="$1"; shift
    jq "$@" <<<"$resp" 2>/dev/null || true
}

# kb_jq_one <input> [jq-opt…] <jq-filter>: the filter applied to <input> ONLY when <input> is
# exactly one JSON text. rc 0 with the filter's output when it is and the filter ran clean;
# otherwise NOTHING on stdout and rc 1 — for a parse error, an empty input, a SECOND JSON text,
# non-JSON bytes after a complete one, a filter fault, and a jq that is missing or unrunnable —
# or rc 2 for a jq option this refuses (below), which is the caller's fault, not the input's.
#
# ⛔ WHY NOT PLAIN `jq`: jq STREAMS. Given `{"data":[]}<html>502</html>` it runs the filter over
# the first text, PRINTS that result, and only then faults on the bytes after it — so a caller
# that reads stdout and suppresses the fault holds a verdict about a body that is not JSON. A
# second text is the same hazard in another form (one result per text). `-s` parses the whole
# input before the filter runs, so a parse fault anywhere yields no output at all, and the
# length check refuses zero or several texts.
#
# The filter is the LAST argument; everything before it is passed to jq and must be drawn from
# `-r`, `-c`, `--arg <name> <value>`, `--argjson <name> <value>`. Any other option is REFUSED —
# a diagnostic and rc 2, the usage-error rc (see KB_API_RC_TRANSPORT) — rather than passed
# through, because the rest are not safe here: `-n`, `-s` and `--stream` change what `.` is;
# `-e` turns a clean `false`/`null` answer into rc 1 with no output; `-R` and `--seq` fail on
# valid input. Each either misreads a legitimate answer or reports it as "not one JSON text".
kb_jq_one() {
    local input="$1"; shift
    local filter="${*: -1}" one i=0
    local -a opts=("${@:1:$#-1}")
    while (( i < ${#opts[@]} )); do
        case "${opts[i]}" in
            -r|-c)           i=$((i + 1)) ;;
            --arg|--argjson) i=$((i + 3)) ;;
            *) echo "$(_kb_prog): kb_jq_one: jq option '${opts[i]}' is not one of -r -c --arg --argjson" >&2
               return 2 ;;
        esac
    done
    one="$(jq -s "${@:1:$#-1}" "if length == 1 then .[0] | (
$filter
) else error(\"not exactly one JSON text\") end" <<<"$input" 2>/dev/null)" || return 1
    [[ -z "$one" ]] || printf '%s\n' "$one"
}

# --- the write-outcome read-back: APPLIED / NOT APPLIED / UNVERIFIED -----------------------
# A write's 2xx is the server ACCEPTING a request, never the board HOLDING the result. The
# contract for the three outcomes (and what each exit code means to a CLI caller) is owned by
# bin/kbcard's `WHAT A WRITE VERB'S EXIT CODE MEANS` block; this section owns the card read-back
# every tool sourcing this lib rules on, so kbcard's verbs and board-card-start's writes cannot
# disagree about what "confirmed" means (hoisted out of kbcard at its second caller, card#10029).
#
# KB_RC_UNVERIFIED — the THIRD outcome's rc: the write was SENT and nothing could be read back.
# kbcard's KBC_RC_UNVERIFIED is this value (its exit code), not a second spelling of it. It is 3
# for that published exit code, and it is unrelated to fetch_board_cards' own rc 3-5 vocabulary —
# the two functions' contracts are separate. A plain assignment for the reason KB_API_RC_TRANSPORT
# gives (the lib may be sourced twice).
KB_RC_UNVERIFIED=3

# kb_card_witness <task-id>: the card's post-write state as ONE object on stdout, the exact
# sibling of bin/kbcard's _kbc_link_witness and for the same reason — one owner for a question
# several verbs ask and one refusal for the end that cannot be read.
#   {"state":"present","http":"<2xx>","card":{…}}   the server returned a readable card
#   {"state":"absent","http":"404"}                 the server does not know this id
# rc 1, with the diagnostic, when the read is NOT A MEASUREMENT: a transport failure (000, so
# no answer was read at all), a policy refusal (401/403 — the card may be perfectly fine and
# unreadable by this token), any other status, or a 2xx no card can be read out of. A caller
# may conclude NOTHING from rc 1; that is the UNVERIFIED arm, not the absent one.
#
# ⚠ `?trashed=1` IS LOAD-BEARING AND IS NOT AN OPTIMIZATION. `GET /tasks/{task}.json` binds
# `->withTrashed()`, but the controller then 404s a trashed card unless the caller opts in with
# that query parameter (read out of the server's own routes/api.php and TasksController::show
# guard, not inferred from a response). Without it a SOFT-deleted card answers 404 exactly as a
# HARD-deleted one does — so a `--hard` read-back would report "permanently deleted, DL ref
# released" for a card that is merely in the trash with its DL ref still pinning the board's
# allocation floor (docs/DL-COUNTER-RECOVERY.md § Why it strands). The whole point of reading
# back a hard delete is to tell those two boards apart, and the bare read cannot.
#
# kb_api_status_var, not kb_api, for the reason unlink's DELETE gives: the statuses here are
# DIFFERENT OUTCOMES — a 404 is this function's answer, a 403 is its refusal — and kb_api
# collapses both to rc 1 with KB_HTTP stranded in a subshell.
#
# The object is a WHOLE card, so it is printed untraced, and a caller that captures it, from here or
# from kb_confirm_card, suspends xtrace around that assignment (kb_api_status_var says why).
kb_card_witness() {
    local task="$1" http body data _kcw_x
    kb_api_status_var http body GET "/tasks/$task.json?trashed=1"
    case "$http" in
        404) printf '{"state":"absent","http":"404"}\n'; return 0 ;;
        2*)  : ;;
        000) echo "$(_kb_prog): the re-read of card $task DID NOT COMPLETE — no HTTP status came back at all, so its state is UNMEASURED" >&2
             return 1 ;;
        401|403) echo "$(_kb_prog): the re-read of card $task was REFUSED (HTTP $http — POLICY, not an address problem): this token cannot read that card, so its state is UNMEASURED. That is not evidence the card is gone." >&2
             return 1 ;;
        *)   echo "$(_kb_prog): the re-read of card $task failed (HTTP $http) — its state is UNMEASURED" >&2
             return 1 ;;
    esac
    # The card is wrapped in the SAME stdin read that selects it, never handed back to jq as an
    # argument: one argv string is capped at MAX_ARG_STRLEN (131072 B on Linux) whatever ARG_MAX
    # is, a card crosses that by accreting comments, and exec failing there would report a
    # perfectly readable card as UNMEASURED — rc 3 for a write that landed. A body carrying more
    # than one JSON text yields one line per text, which is not ONE card, so it stays refused.
    kb_xtrace_off _kcw_x
    data="$(kb_parse_resp "$body" -c --arg h "$http" '.data | select(type == "object") | {state: "present", http: $h, card: .}')"
    [[ -n "$data" && "$data" != *$'\n'* ]] || {
        kb_xtrace_restore _kcw_x
        echo "$(_kb_prog): the re-read of card $task returned success but no card could be read out of its body — its state is UNMEASURED (nothing was read)" >&2
        return 1
    }
    printf '%s\n' "$data"
    kb_xtrace_restore _kcw_x
}

# kb_confirm_card <task> <predicate>: re-read card <task> and RULE on <predicate>, a jq
# filter over the witness object above that must answer exactly `true`. It reads and rules;
# it says nothing — the verb's own words are the caller's, exactly as kbcard's _kbc_link_witness leaves
# them to unlink, because a shared owner cannot know which mutation was asked for.
#   rc 0  CONFIRMED — the read is a measurement and the predicate holds. The witness object is
#                     on stdout, so the caller can quote the state it just measured.
#   rc 1  DENIED    — the read is a measurement and the predicate is FALSE. The witness object
#                     is STILL on stdout: this is the arm that names what the board actually
#                     holds, and a caller with nothing to quote would be back to describing a
#                     board it never read.
#   rc $KB_RC_UNVERIFIED  the read is not a measurement (the witness already said which way).
# ⛔ JQ'S OWN rc IS SPLIT, because under the write-outcome contract rc 1 IS AN ASSERTION. `jq -e`
# answers 1 for "the filter RAN and its result was false or null" and 4/5 for "the filter did
# not run at all" (a parse error, a runtime fault). Only the first is a measurement. Collapsing
# them read as "a filter typo is a false DENIED rather than a false CONFIRMED — the direction
# that refuses rather than asserts", and that was wrong twice over: rc 1 here is printed by
# every caller as HARD FAILURE quoting the board, i.e. the definite claim NOT APPLIED AND
# KNOWN, and it would have been built out of a predicate that never evaluated. An unrunnable
# predicate measured nothing, and nothing measured is rc 3's territory, not rc 1's. The fault
# is the calling tool's own — a caller interpolating a server-supplied value into its filter is how
# one gets minted (kbcard `comment`'s does, which is why its id is kb_is_uint-guarded BEFORE it is
# spliced; board-card-start passes its expected values through the environment instead)
# — so the diagnostic says whose fault it is rather than describing the board.
kb_confirm_card() {
    local task="$1" pred="$2" w jrc=0 _kcc_x
    kb_xtrace_off _kcc_x
    w="$(kb_card_witness "$task")" || { kb_xtrace_restore _kcc_x; return "$KB_RC_UNVERIFIED"; }
    printf '%s\n' "$w"
    kb_xtrace_restore _kcc_x
    jq -e "$pred" <<<"$w" >/dev/null 2>&1 || jrc=$?
    case "$jrc" in
        0) return 0 ;;
        1) return 1 ;;
        *) echo "$(_kb_prog): the confirming predicate for card $task DID NOT RUN (jq rc $jrc) — card $task was read back fine; it is $(_kb_prog)'s own filter that is at fault, so NOTHING was measured about the write and this run makes no claim in either direction." >&2
           return "$KB_RC_UNVERIFIED" ;;
    esac
}

# kb_card_tags <response>: the tag list of the card a `GET /tasks/<id>.json` body carries, as one
# compact JSON array, or NOTHING when no tag list can be read out of that body.
#
# THE READ IS PART OF A WRITE wherever this is called: the API replaces `tags` WHOLESALE, so a
# caller re-sends the whole list, and a read that came back as "no tags" when it was really
# "unreadable" would write only what the caller adds and destroy every other tag. Hence the shape
# tests below, each closing a way a wipe got through before:
#   * `.data` must be an OBJECT — `{"ok":true}` / `{"data":null}` parse cleanly, and a bare
#     `.data.tags // []` answers `[]` for them;
#   * absent-or-null is decided with `has("tags") and .tags != null` on the NEAR side of the
#     default, because jq's `//` also substitutes for `false`, which would hand the container test
#     the default instead of the value;
#   * the value must be an ARRAY — jq's `map` iterates an object's values, so a `tags` object
#     degrades into a plausible list rather than faulting.
# A card genuinely carrying no tags (key absent, null, or []) answers `[]`: that is a reading.
kb_card_tags() {
    kb_parse_resp "$1" -c '.data | select(type == "object") | (if has("tags") and .tags != null then .tags else [] end) | select(type == "array")'
}

# KB_PARTIAL_TAG — the tag that says a card reached a finished column with declared work still
# outstanding (README.md § The terminal:partial marker). `kbcard move/patch --partial` write it;
# `bin/promote-released-cards` holds a card carrying it. That bin is vendored standalone and may
# not source this lib, so it carries its own PARTIAL_TAG literal, and
# tests/mirror-pair-parity-selftest.sh § 9 holds the two equal. The board stores tags verbatim, so
# the match on both sides is exact and case-sensitive.
# shellcheck disable=SC2034  # read by bin/kbcard, which sources this lib
KB_PARTIAL_TAG='terminal:partial'

# --- the card-start invariants: ONE owner for both starters -----------------
#
# `bin/board-card-start` (post-checkout) and `hooks/agent-dispatch-card-start` (through
# `kbcard move --card-start`) are two implementations of ONE behaviour — start a card — and the
# two rules below are that behaviour's invariants. They lived in board-card-start alone, so the
# dispatch hook moved a card to In Progress FROM ANY STAGE — Shipped / Released / Won't-Do
# included — and over a human's pin: finished work then read as in flight and nothing announced
# it (card#9556). The PREDICATES live here so the two starters cannot disagree about them; each
# caller still WORDS its own refusal, because the surfaces differ (a durable log, a hook's
# stderr, a CLI's stderr) and one shared sentence would fit none of them.
#
# The dispatch hook cannot call these directly — it is installed standalone and must not source
# this lib — so it reaches them through `kbcard`, which can.

# kb_card_pinned <response>: has a human parked this card — a non-empty `block_reason` OR a
# `no-automove` tag? The framework contract's opt-out (agent-board-framework PR #113): a pinned
# card is NEVER auto-moved, whatever its stage.
#   rc 0  pinned
#   rc 1  not pinned
#   rc 2  no card could be read out of <response> — NO VERDICT, which is NOT "not pinned". An
#         unreadable body and an unpinned card are opposite answers here, and a guard that folded
#         them would move a card it never read. ⛔ THE TWO CALLERS ANSWER IT DIFFERENTLY, so this
#         is not "a caller fails closed on it": `kbcard move --card-start` refuses on it, while
#         `bin/board-card-start` groups rc 2 with "not pinned" and proceeds. That is safe THERE,
#         and only there, because it has already exited when no workflow stage could be read out
#         of the same body — so by that line `.data` is a readable object and rc 2 cannot arise. A
#         new caller without that upstream exit must refuse on 2 rather than copy that grouping.
# BOTH invariants' callers test EVERY rc rather than `if`-ing the call: an rc outside the declared
# set is no answer (127 is a lib older than the caller, lacking the function), and each refuses
# before any write on it (card#9756).
# The tag test iterates `.tags` exactly as the call site it was lifted from did, values and all,
# so a `tags` OBJECT is read the way it has always been read: widening or narrowing that is a
# change to what the guard ACCEPTS, and this extraction is not the place to make one.
kb_card_pinned() {
    local data
    data="$(kb_parse_resp "$1" -c '.data | select(type == "object")')"
    [[ -n "$data" ]] || return 2
    jq -e '((.block_reason // "") | tostring | length > 0) or any((.tags // [])[]; . == "no-automove")' \
        <<<"$data" >/dev/null 2>&1 && return 0
    return 1
}

# kb_card_start_stage_verdict <current-stage-id> <backlog-id> <prioritized-id> <held-id>: the
# promote-from policy (framework contract PR #113), as the ONE spelling of the partition.
#   rc 0  PROMOTE — the card has never been worked (Backlog / Prioritized).
#   rc 2  HELD — promotable only on a genuine work-start signal this function cannot see, because
#         it is the CALLER's: bin/board-card-start reads the branch's own reflog for a real branch
#         CREATION, and a dispatch has no branch at all, so `kbcard move --card-start` refuses.
#         Its own rc rather than a boolean argument, so the caller that HAS the signal pays for
#         reading it only when the answer turns on it.
#   rc 1  ANYTHING ELSE is left alone — In Progress / In Review / Shipped / Released / Won't-Do,
#         and any stage this board maps that is none of the three. That arm is the whole of
#         card#9556: a finished card moved back to In Progress reads as work in flight, and no
#         writer announces the regression.
# An empty <current> matches no id and is left alone; an empty <held-id> (a board need not have
# the column) is a pattern no non-empty stage id matches.
kb_card_start_stage_verdict() {
    local cur="$1" backlog="$2" prioritized="$3" held="$4"
    [[ -n "$cur" ]] || return 1
    case "$cur" in
        "$backlog"|"$prioritized") return 0 ;;
        "$held") return 2 ;;
    esac
    return 1
}

# --- the card owner: the kanban assignee ------------------------------------
#
# The seat working a card is the card's kanban ASSIGNEE (`assigned_user_id`): the seat's own kanban
# user, looked up in the coord roster. What it is, who writes it, when a claim takes a card over
# from another holder, why a finished card keeps it, and where the seat → user mapping lives are
# stated ONCE, in README.md § The card owner; the comments below say only how this code carries
# that out.

# kb_coord_config_path: the coord config this process reads — $COORD_CONFIG, else the coord
# install's default location. The ONE spelling of that fallback, for every reader of the file.
kb_coord_config_path() { printf '%s' "${COORD_CONFIG:-$HOME/.config/coord/coordination.config.json}"; }

# KB_JQ_ROSTER — the ONE reading of the roster's seat → kanban user mapping, shared by the claim
# (kb_owner_resolve), the holder render (_kb_owner_render) and `kbcard owner-migrate`, so the three
# cannot disagree about which entry is a seat or what counts as a usable id.
#   roster_seats         every roster[] entry that is an object with a string `name`.
#   seat_uid_verdict($h) over ONE entry: {uid: N} when its `kanban_user_id` is an object whose
#                        member for board instance $h is a positive integer that jq writes as
#                        plain digits; otherwise
#                        {why: "nofield" | "nohost" | "bad", v: <the value found>}.
#   seat_uid($h)         the uid, or null.
#   project_name         over the WHOLE config: `project` when it is a string, `project.name` when
#                        it is an object — the two spellings the framework writes, read as its
#                        _ownertag.py project_name() reads them — and null when neither is a
#                        non-blank string or it carries `/`, the <project>/<seat> separator of the
#                        legacy tag. Used only to spell and recognise that tag.
# ⛔ A STRING "7" IS REFUSED, NOT COERCED: the framework writes this field, and a value it wrote in
# a shape nobody declared is a question for the framework, not a guess for this reader.
# ⛔ SO IS A NUMBER jq DOES NOT WRITE AS PLAIN DIGITS (`7.0`, `1e2`): the uid leaves here as TEXT —
# `jq -r .uid`, string-compared with the board's assignee, spliced into a jq predicate — and jq 1.7
# keeps a literal's spelling (`7.0` prints `7.0`, `1e2` prints `1E+2`), so an equal-valued id would
# not equal the board's `7`. The test is on jq's own rendering (tojson), the text every reader of
# the uid sees, so it holds whatever that jq does to a literal: jq 1.6 prints `7.0` as `7`, and
# there the id reads as `7` everywhere and is accepted.
KB_JQ_ROSTER='def roster_seats: (.roster | if type == "array" then .[] else empty end) | select(type == "object" and (.name | type) == "string");
def seat_uid_verdict($h): .kanban_user_id as $m
  | if ($m | type) != "object" then {why: "nofield", v: $m}
    elif ($m | has($h)) | not then {why: "nohost", v: null}
    elif ($m[$h] | type) == "number" and ($m[$h] | tojson | test("^[1-9][0-9]*$")) then {uid: $m[$h]}
    else {why: "bad", v: $m[$h]} end;
def seat_uid($h): seat_uid_verdict($h).uid // null;
def project_name: (.project | if type == "object" then .name else . end)
  | if type == "string" and (gsub("[ \\t\\r\\n\\f\\u000b]"; "") != "") and (contains("/") | not) then . else null end;'

# The ONE spelling of "is this tag a legacy owner tag". Nothing writes the tag any more; it is read
# only as the migration fallback (README.md § The card owner, *Migrating off the owner tag*).
KB_JQ_OWNER='def is_owner: type == "string" and startswith("owner:");'

# kb_owner_resolve: resolve THIS process's seat to its kanban user on THIS board instance. Call it
# directly, not in a `$(…)`: the answer is carried in globals.
#   rc 0  KB_OWNER_SEAT, KB_OWNER_USER_ID, KB_OWNER_HOST set; KB_OWNER_TAG is the legacy tag's
#         spelling for this seat (`owner:<project>/<seat>`) when KB_JQ_ROSTER's project_name reads a
#         project, else "" — it is used only to tell this seat's own legacy tag from another's, and
#         kb_owner_claim skips the tag fallback entirely when it is "".
#   rc 1  KB_OWNER_WHY names the missing piece. Nothing is defaulted: a seat with no mapping for
#         this instance is a gap the framework's install/upgrade must fill, never a guessed id.
# The board instance is the kanban HOST — kb_url_host over $KB_API, the same parser the host guards
# use — so a seat on two kanban tenants carries one id per tenant.
kb_owner_resolve() {
    KB_OWNER_SEAT=""; KB_OWNER_USER_ID=""; KB_OWNER_HOST=""; KB_OWNER_TAG=""; KB_OWNER_WHY=""
    local cfg seat="${COORD_AGENT:-}" host verdict why v project
    cfg="$(kb_coord_config_path)"
    if [[ ! -f "$cfg" || ! -r "$cfg" ]]; then
        if [[ -z "${COORD_CONFIG:-}" ]]; then
            KB_OWNER_WHY="COORD_CONFIG is unset and there is no readable coord config at the default path ($cfg)"
        else
            KB_OWNER_WHY="COORD_CONFIG ($cfg) is not a readable file"
        fi
        return 1
    fi
    if ! jq -e 'type == "object"' "$cfg" >/dev/null 2>&1; then
        KB_OWNER_WHY="the coord config ($cfg) is not a JSON object"; return 1
    fi
    if kb_is_blank "$seat"; then
        KB_OWNER_WHY="COORD_AGENT is unset, so this process names no seat"; return 1
    fi
    host="$(kb_url_host "${KB_API:-}")"
    if [[ -z "$host" ]]; then
        KB_OWNER_WHY="no kanban API base is resolved for this process, so there is no board instance to look seat '$seat''s kanban user up for"; return 1
    fi
    # The FIRST roster entry with this name decides, as it does for every other roster reader.
    verdict="$(jq -c --arg s "$seat" --arg h "$host" "$KB_JQ_ROSTER"'[roster_seats | select(.name == $s)] | if length == 0 then {why: "absent"} else (.[0] | seat_uid_verdict($h)) end' "$cfg" 2>/dev/null)"
    why="$(jq -r '.why // empty' <<<"$verdict" 2>/dev/null)"
    v="$(jq -c '.v' <<<"$verdict" 2>/dev/null)"
    case "$why" in
        "")
            # No reason and no verdict is a roster jq could not evaluate — not a resolved seat.
            if [[ -z "$(jq -r '.uid // empty' <<<"$verdict" 2>/dev/null)" ]]; then
                KB_OWNER_WHY="the roster in the coord config ($cfg) could not be evaluated for seat '$seat', so no kanban user is named and none is guessed"; return 1
            fi ;;
        absent)
            KB_OWNER_WHY="COORD_AGENT '$seat' is not a roster[].name in the coord config ($cfg)"; return 1 ;;
        nofield)
            KB_OWNER_WHY="the roster entry '$seat' in the coord config ($cfg) has no \`kanban_user_id\` object, so the seat → kanban user mapping is MISSING and no user is guessed — the framework's install/upgrade writes it, as \"kanban_user_id\": {\"$host\": <kanban user id>}"; return 1 ;;
        nohost)
            KB_OWNER_WHY="the roster entry '$seat' in the coord config ($cfg) has no \`kanban_user_id\` entry for this board instance ('$host'), so the seat → kanban user mapping is MISSING here and no user is guessed — add \"$host\": <kanban user id> to it"; return 1 ;;
        *)
            KB_OWNER_WHY="in the roster entry '$seat' of the coord config ($cfg), kanban_user_id[\"$host\"] is $v, not a positive integer kanban user id written as plain digits — nothing is coerced or guessed"; return 1 ;;
    esac
    KB_OWNER_SEAT="$seat"
    KB_OWNER_USER_ID="$(jq -r '.uid' <<<"$verdict")"
    KB_OWNER_HOST="$host"
    project="$(jq -r "$KB_JQ_ROSTER"'project_name // empty' "$cfg" 2>/dev/null)"
    [[ -n "$project" ]] && KB_OWNER_TAG="owner:$project/$seat"
    return 0
}

# _kb_owner_render <user-id>: how a kanban user is NAMED in a message or a card comment — the roster
# seat that maps to it on this board instance (`seat 'x' (kanban user N)`), else `kanban user N`: a
# person, or a seat whose mapping this roster does not carry. Needs kb_owner_resolve to have set
# KB_OWNER_HOST.
_kb_owner_render() {
    local uid="$1" seat
    seat="$(jq -r --argjson u "$uid" --arg h "$KB_OWNER_HOST" "$KB_JQ_ROSTER"'[roster_seats | select(seat_uid($h) == $u) | .name][0] // empty' "$(kb_coord_config_path)" 2>/dev/null)"
    if [[ -n "$seat" ]]; then printf "seat '%s' (kanban user %s)" "$seat" "$uid"; else printf 'kanban user %s' "$uid"; fi
}

# kb_owner_claim <task-id> <label>: make this seat the card's owner — assign it to the seat's kanban
# user — AFTER a confirmed work-start move. Its own `PATCH {assigned_user_id}`, never a key on the
# move: a PATCH carrying only `workflow_stage_id` is authorized as a MOVE, one carrying anything
# else as an UPDATE, so riding the move would let a refused assignment refuse the move with it.
# <label> names the card in every line.
#   same user already assigned  → nothing written, nothing said.
#   another holder              → a warning FIRST, then the card is TAKEN, then a card comment
#                                 records whom it replaced (README § The card owner has the rule).
#                                 The holder is the assignee; with no assignee, another seat's
#                                 legacy owner tag counts as the holder (the migration fallback) —
#                                 only when this seat's own tag can be spelled (KB_OWNER_TAG), since
#                                 otherwise this seat's own tag would read as someone else's.
# ⛔ THE WARNING IS SAID BEFORE THE ASSIGNMENT PATCH, NOT BUFFERED WITH THE OUTCOME. A caller under a
# wall-clock bound (the dispatch hook's `timeout`) can be killed after the PATCH lands and before
# anything buffered is printed; the card would then be taken with no word, and a retry no-ops
# (the card already names this seat), so the replaced holder would be lost. It goes to the function
# $KB_OWNER_WARN names (board-card-start passes its durable-log writer), else to stderr, and it is
# NOT repeated in KB_OWNER_NOTE.
# Reported from a READ-BACK of the card (kb_confirm_card), never from the PATCH's status. The
# comment is posted only once the takeover is CONFIRMED — a comment naming a replacement that did
# not happen would be the one false record here.
# Reads KB_API / KB_TOKEN like every kb_api caller. Always rc 0: the move has already happened.
# Sets KB_OWNER_NOTE — the lines the caller must print where an operator will see them, each
# starting `<prog>: owner ` (hooks/agent-dispatch-card-start relays kbcard's by that prefix), or ""
# when there was nothing to say.
# _kb_owner_warn <line>: kb_owner_claim's default warning emitter — stderr, at once.
_kb_owner_warn() { printf '%s\n' "$1" >&2; }

kb_owner_claim() {
    local task="$1" label="$2" got http body card cur prev="" me who crc=0 cid content _kbx
    local -a notes=()
    KB_OWNER_NOTE=""
    if ! kb_owner_resolve; then
        KB_OWNER_NOTE="$(_kb_prog): owner NOT assigned on $label — $KB_OWNER_WHY. The card was moved; no user was guessed."
        return 0
    fi
    me="$KB_OWNER_USER_ID"; who="$(_kb_owner_render "$me")"
    # kb_api_status_var, not kb_api: the status is the report, and kb_api strands it in a subshell.
    kb_api_status_var http body GET "/tasks/$task.json"
    card=""
    [[ "$http" == 2* ]] && card="$(kb_xtrace_off; kb_parse_resp "$body" -c '.data | select(type == "object") | {a: (.assigned_user_id // null), tags: (if (.tags | type) == "array" then .tags else [] end)}')"
    if [[ -z "$card" || "$card" == *$'\n'* ]]; then
        KB_OWNER_NOTE="$(_kb_prog): owner NOT assigned on $label — the card could not be read (HTTP $http), so nothing here can say whose claim this would replace; no assignment was written. The card was moved."
        return 0
    fi
    cur="$(jq -r '.a // empty' <<<"$card")"
    [[ "$cur" == "$me" ]] && return 0
    if [[ -n "$cur" ]]; then
        prev="$(_kb_owner_render "$cur")"
    elif [[ -n "$KB_OWNER_TAG" ]]; then
        prev="$(jq -r --arg mine "$KB_OWNER_TAG" "$KB_JQ_OWNER"'[.tags[] | select(is_owner and . != $mine)] | join(", ")' <<<"$card")"
        [[ -n "$prev" ]] && prev="the legacy owner tag $prev"
    fi
    if [[ -n "$prev" ]]; then
        "${KB_OWNER_WARN:-_kb_owner_warn}" "$(_kb_prog): owner TAKING $label from $prev for $who — a card already held is warned about, then taken, and the holder it replaced is recorded in a card comment"
    fi
    kb_api_status_var http body PATCH "/tasks/$task.json" "$(jq -cn --argjson u "$me" '{assigned_user_id: $u}')"
    case "$http" in
        2*) ;;
        000)
            notes+=("$(_kb_prog): owner NOT assigned on $label — the write DID NOT COMPLETE (no HTTP status came back), so whether it landed is UNKNOWN. The card was moved.")
            KB_OWNER_NOTE="$(printf '%s\n' "${notes[@]}")"; return 0 ;;
        *)
            notes+=("$(_kb_prog): owner NOT assigned on $label — $(kb_render_refusal_var "$http" body). The card was moved; its assignee is unchanged.")
            KB_OWNER_NOTE="$(printf '%s\n' "${notes[@]}")"; return 0 ;;
    esac
    # `me` is a jq-validated positive integer, so splicing it into the predicate is safe. stderr is
    # captured WITH stdout: on rc 0 / 1 kb_confirm_card says nothing on stderr (but for the
    # request line of KBCARD_DEBUG=1) and its stdout is the witness; on rc 3 what it said is the
    # only account of why nothing was measured.
    kb_xtrace_off _kbx; got="$(kb_confirm_card "$task" ".card.assigned_user_id == $me" 2>&1)" || crc=$?; kb_xtrace_restore _kbx
    case "$crc" in
        0) notes+=("$(_kb_prog): owner assigned: $label → $who — read back") ;;
        1)
            cur="$(jq -r '.card.assigned_user_id // empty' <<<"$got" 2>/dev/null)"
            notes+=("$(_kb_prog): owner NOT assigned on $label — the write answered success and a re-read shows the card assigned to $(if [[ -n "$cur" ]]; then _kb_owner_render "$cur"; else printf 'nobody'; fi). The status is not the write; the read-back is.")
            KB_OWNER_NOTE="$(printf '%s\n' "${notes[@]}")"; return 0 ;;
        *)
            notes+=("$(_kb_prog): owner assignment UNVERIFIED on $label — the write was SENT and answered success, but the re-read measured nothing ($(tr '\n' ' ' <<<"$got" | sed 's/ *$//')), so nothing here says the card names $who${prev:+, and the replaced holder $prev is NOT recorded on the card})")
            KB_OWNER_NOTE="$(printf '%s\n' "${notes[@]}")"; return 0 ;;
    esac
    if [[ -n "$prev" ]]; then
        content="Claimed by $who through $(_kb_prog); this replaced the previous holder, $prev."
        kb_api_status_var http body POST "/tasks/$task/comments.json" "$(jq -cn --arg c "$content" '{content: $c}')"
        cid=""
        [[ "$http" == 2* ]] && cid="$(kb_xtrace_off; kb_parse_resp "$body" -r '.data.id // empty')"
        if [[ "$http" == 000 ]]; then
            notes+=("$(_kb_prog): owner comment UNVERIFIED on $label — the POST DID NOT COMPLETE (no HTTP status came back), so whether the record of the replaced holder, $prev, is on the card is UNKNOWN. The card IS assigned to $who")
        elif [[ "$http" != 2* ]]; then
            notes+=("$(_kb_prog): owner comment NOT posted on $label — $(kb_render_refusal_var "$http" body). The card IS assigned to $who; the holder it replaced, $prev, is recorded only in this line")
        elif ! kb_is_uint "$cid"; then
            notes+=("$(_kb_prog): owner comment UNVERIFIED on $label — the POST answered success with no comment id to look for, so the record of the replaced holder, $prev, is UNMEASURED")
        else
            crc=0
            kb_confirm_card "$task" "([.card.comments[]? | select((.id | tostring) == \"$cid\")] | length) > 0" >/dev/null 2>&1 || crc=$?
            case "$crc" in
                0) notes+=("$(_kb_prog): owner comment $cid on $label records the replaced holder, $prev — read back") ;;
                1) notes+=("$(_kb_prog): owner comment NOT posted on $label — the POST answered success and comment $cid is not on the card on a re-read. The card IS assigned to $who; the holder it replaced, $prev, is recorded only in this line") ;;
                *) notes+=("$(_kb_prog): owner comment UNVERIFIED on $label — comment $cid was POSTed and the re-read measured nothing, so whether the record of $prev is on the card is UNMEASURED") ;;
            esac
        fi
    fi
    KB_OWNER_NOTE="$(printf '%s\n' "${notes[@]}")"
    return 0
}

# --- whole-board pagination -------------------------------------------------
# _kb_walk_unkeyable <page> <board> <http> <url-shown> <why>: fetch_board_cards' one voice for
# a page whose rows cannot key the walk's next request (see THE WALK IS KEYED ON ID). The same
# channels as its other rc-2 refusals: stderr under KB_FETCH_LOUD, the durable log when set.
_kb_walk_unkeyable() {
    [[ -n "${KB_FETCH_LOUD:-}" ]] && \
        echo "fetch_board_cards: page $1 for board $2 $5 — refusing rather than report a board read it could not continue" >&2
    [[ -n "${KB_LOG_FILE:-}" ]] && \
        echo "$(date -u +%FT%TZ) GET $4 HTTP-$3 UNKEYABLE-PAGE page $1: $5" >> "$KB_LOG_FILE"
    return 0
}

# _kb_page_facts [cursor]: everything the walk needs from one response body on stdin, in one parse.
# With a card array: one line of four facts with `|` between them, then the array itself (compact).
# The facts, in order:
#   * the array's length;
#   * "true" when every row's id is a number below [cursor], or there is no cursor;
#   * the last row's id when the ids are numbers in strictly descending order, else empty;
#   * meta.total when there is no cursor, else empty; may hold a `|`, never spans lines.
# With no card array in it there is NO output, the one value a caller cannot mistake for data. When
# jq fails the status is not 0 and the output may be cut short: the caller must drop it.
#
# `(inputs)?` keeps the JSON texts read before a parse error, so a complete object with other bytes
# after it still counts. Several card arrays give several numbers as the length, which the
# caller's arithmetic refuses.
# An id is judged in its printed form (`tojson | fromjson`), the form the caller keeps: jq reads
# `nan` as a number that is below everything, and prints it as null.
_kb_page_facts() {
    jq -n -r -c --argjson c "${1:-null}" '
        def chomp: if endswith("\n") then .[:-1] | chomp else . end;
        [(inputs)?] as $texts
        | [$texts[] | .data? | arrays] as $arrays
        | if ($arrays | length) == 0 then empty else
            (try [$arrays[-1][].id | tojson | fromjson] catch null) as $ids
            | ($ids != null and all($ids[]; type == "number")) as $numeric
            | ([ ([$arrays[] | length | tostring] | join(" ")),
                 ($c == null or ($numeric and all($ids[]; . < $c)) | tostring),
                 (if $numeric and all(range(1; $ids | length); $ids[. - 1] > $ids[.])
                  then $ids[-1] | tostring else "" end),
                 (if $c == null
                  then [$texts[] | (.meta.total // empty)? | tostring]
                       | join("\n") | chomp | split("\n") | join(" ")
                  else "" end)
               ] | join("|")),
              $arrays[]
          end' 2>/dev/null
}

# _kb_cut_line <line-var> <text-var>: move the first line of <text-var> into <line-var>.
# In the C locale, because bash is several times slower at this on a large string in a UTF-8 one; a
# newline byte is never part of another character there, so the cut is the same.
_kb_cut_line() {
    local LC_ALL=C
    local -n _kb_cut_to="$1" _kb_cut_from="$2"
    _kb_cut_to="${_kb_cut_from%%$'\n'*}"
    _kb_cut_from="${_kb_cut_from#*$'\n'}"
}

# _kb_dedup_pages [filter]: the card arrays on stdin as ONE array, each id's first row, in first-seen
# order, passed through [filter] when one is given.
# unique_by, not an object keyed by `tojson`: it compares ids as `==` does, so 5 and 5.0 are one id
# and 5 and "5" are two. Below two rows no id is read, so a lone row passes whatever its type.
# Every page on stdin must be an array. That is not checked here: a lone `{}` or `0` is not
# deduplicated, it comes back as it is at rc 0.
_kb_dedup_pages() {
    jq -c -s '(add // []) | if length < 2 then . else
        to_entries | unique_by(.value.id) | sort_by(.key) | map(.value) end | '"${1:-.}" 2>/dev/null
}

# fetch_board_cards <api> <token> <board_id> [page_cap] [query]: read the WHOLE board via
# search.json (limit=200), accumulate VIA STDIN (printf | jq -s, never argv, so a
# page over MAX_ARG_STRLEN can't trip "Argument list too long" — the #3091 /
# #3362 class), dedup by id (order-preserving), and emit ONE JSON array on
# stdout. Stops ONLY on a short or empty page (n<200) — never on a declared meta.last_page
# (card#10626 review round 1): the server answers with a COUNT and a separate SELECT, not one
# atomic query (TasksController::search runs Laravel's paginate(), no transaction around it),
# so a window that holds exactly 200 rows at COUNT time can gain a row before the SELECT runs
# (a restore or a move-in below the cursor) — the SELECT then still returns 200 (LIMIT 200
# hides the extra row), last_page says 1, and the dropped row's id is the LOWEST of the lot, so
# trusting last_page would end the walk one card short at an rc 0 the census cannot catch either
# (the census's own total is a page-1-only snapshot with the same race). Ending on n<200 instead
# means a full page always issues one more request — keyed below the last id just read — and
# that request either comes back short (done) or surfaces the row the race had hidden, because
# the dropped row's id is lower than every id just delivered and so is still inside the next
# window. Costs one extra, empty request only when the true remaining count is an exact
# multiple of 200.
# Honors KB_CURL_MAX_TIME (seconds) when set (board-snapshot's 5s startup cap).
#
# THE WALK IS KEYED ON ID, NOT ON PAGE NUMBER (card#10626). Page 1 is the historic request.
# Every later request is page 1 of `id<C`, C being the LOWEST id the previous page delivered.
# The server answers in id-DESCENDING order (TasksController::search, `orderByDesc('id')`) and
# applies an `id<N` q-token as a structured filter (QueryParser::applyStructuredFilter), so each
# request asks for "the next 200 ids below the last one read". It used to ask for `page=N` —
# "rows 201-400 of the set as it stands NOW" — and a row leaving the set between two requests
# (an archive, a delete, a move to another board) moved every later row back across the
# boundary, so one card was never delivered. The census below is a COUNT and could not see it
# once a restored card or a duplicate (a create lands at the head and pushes a read row forward)
# made the number up again: the walk answered rc 0 without the card. Keyed on id, a write
# mid-walk cannot move an unread row past the cursor, so every card live for the WHOLE walk is
# delivered exactly once. A card created mid-walk takes an id above the cursor and is not read;
# it did not exist when the walk started, which is the answer a walk begun a moment earlier gives.
# BOTH SERVER PROPERTIES ARE CHECKED where each is load-bearing, not assumed: a page the walk
# continues FROM must be in strictly descending id order (its last row is the next cursor), and
# every row of a keyed page must lie below the cursor it was asked for (the filter was applied).
# A page breaking either is rc 2 — the walk cannot be continued correctly. Residual, named: a
# server that free-texted the `id<N` token instead of applying it would answer few or no rows,
# and those pass the window check; the census catches the short read at rc 4 where meta.total
# is declared, and nothing here can where it is not.
#
# [query] IS THE OPTIONAL SEARCH TERM (card#6771) — the same `q=` token stream this endpoint
# already takes, appended after the `board_id=<id>` term this function has always sent, so the
# read is over the board's MATCHING cards rather than all of them. Nothing else changes: same
# paging, same dedup, same rcs, same census. The term goes AFTER the walk's own `id<C` token, so
# an unbalanced quote in it cannot swallow that token. Omitted or empty rebuilds the historic
# page-1 URL byte for byte, which is what leaves the whole-board calls in bin/ untouched.
#   * The term is percent-encoded as ONE value (jq's @uri), so a space, `&` or `#` in it adds no
#     query parameter and retargets nothing. A caller's own `board_id=` token does not REPLACE
#     this function's: each structured token adds its own constraint, so the two are ANDed (read
#     at the server's QueryParser::applyStructuredFilter, 2026-08-18).
#   * WHAT THE TERM MEANS IS THE SERVER'S RULE, not this function's — it neither parses nor
#     validates it, and does not know which tokens were understood.
#   * AN EMPTY OR WHITESPACE-ONLY TERM IS THE CALLER'S TO REFUSE. It is not narrowing: the
#     server trims, finds no token, and answers the WHOLE BOARD — at rc 0, indistinguishable
#     here from a search that legitimately matched everything.
#
# Returns — THE rc contract, stated once. A compact second copy used to sit two lines
# above this block and had already drifted (it was the only one naming rc 4), so it is
# deleted rather than re-synced: one list, here.
#   0  full read (array on stdout) — INCLUDING a genuinely empty board, which is a
#      legitimate state and answers `[]` at rc 0 like any other complete read
#   1  page 1 failed, nothing emitted — a fail-soft caller skips the board, and a
#      correctness-sensitive one refuses here as it does on 2/3/4 (the DL minter does,
#      as of card#6631: nothing of the board was read, so the undercount is total).
#      Three causes, one rc: curl could not complete the request, the status was not
#      2xx, or the 2xx body carried no readable card array (see the parse site below)
#   2  incomplete: the walk failed after page 1, nothing emitted — a
#      correctness-sensitive caller (the DL minter) MUST refuse rather than risk a
#      truncated scan. The SAME three causes as rc 1, on a later page (card#6630); the
#      page is what selects between the two rcs, not the cause. Plus one of its own: a
#      page's rows could not key the next request (card#10626 — see THE WALK IS KEYED ON
#      ID above), which can be page 1's rows, since it is the NEXT request that fails.
#      Not a closed cause enumeration a caller may quote: rc 1's is closed because
#      next-dl's rc-1-only arm quotes it, and nothing has asked that of rc 2
#   3  page cap hit: the partial array is still emitted (so a display caller can
#      show what it has) but the read is flagged INCOMPLETE on stderr
#   4  SHORT READ: page 1's meta.total exceeds the DISTINCT rows the walk delivered.
#      The partial array is still emitted and flagged INCOMPLETE on stderr; a
#      refuse-policy caller must treat 4 like 2/3
#   5  the [query] could not be encoded: NO request was issued and nothing was read.
#      Reachable ONLY when a query was passed — it is decided above the loop, before the
#      first page — so a whole-board caller cannot see it. Fail-closed on purpose: an
#      unencodable term dropped silently would send the bare board_id read, i.e. answer the
#      WHOLE BOARD as though it were the match set
#
# HOW A CALLER WORDS ITS FAILURE MESSAGE — a rule about the MESSAGE, not about policy.
# What a caller DOES with each rc stays entirely its own (fail-soft skip, refuse,
# render the partial); what it may CLAIM is fixed here, because only this function
# knows why the read failed:
#   - an arm reached by EXACTLY ONE rc may name that rc's causes — the contract above
#     closes them (rc 1's three are the only closed cause set in it);
#   - an arm reached by MORE THAN ONE rc names the rc — `(fetch rc=$rc)` — and names NO
#     cause, because no cause set is true across the rcs it catches. A bare `|| …`
#     catches 1, 2, 3 AND 4, which share nothing but "not a whole read".
#   - THE SAME CONSTRAINT BINDS A CALLER-SIDE COMMENT that states which rcs reach an arm,
#     or what an operator will see when it fires. Such a comment is a claim about this
#     contract and goes stale exactly as a message does — and it is the half no test
#     covers: the selftest below derives arms from EMITTING LINES, so prose beside them is
#     checked only by reading. The rule is what makes that reading cheap. The first
#     instance was minted by the commit that wrote this rule: board-card-start's arm
#     comment said "nothing else is on stderr", which the unconditional rc 3 / rc 4 lines
#     below falsify for two of the four rcs that arm catches.
# A shared OUTCOME word is not a cause and is allowed on a multi-rc arm: "did not
# return a complete card list" / "INCOMPLETE" holds for every non-zero rc, while
# "unreachable", "a non-2xx status" or "over the page cap" each hold for only some.
#
# This is not style. Giving rc 1 a third cause (card#6594) falsified five caller
# messages that had enumerated the old two, and they were then corrected one site per
# round, for three rounds, each round finding another — because a cause enumeration at
# a multi-rc arm is stale the day the contract gains an rc, and the rc never is.
# tests/fetch-board-cards-caller-claims-selftest.sh pins this: it RE-DERIVES both the
# call sites and the ARMS from the tree rather than listing them, so a new consumer (in
# any call spelling), a new call in an existing consumer, a new or deleted arm within the
# derived window after a call, or a reworded arm reds until it is ruled on. Its bounds are
# stated there and are real: an arm further than that window from its call, or one that
# emits through a helper outside the derived emitter vocabulary, is not seen. Its registry
# is the per-consumer table (which rcs reach which arm, and what each arm may say); this
# header owns the rule, that test owns the dispositions, and neither restates the other.
#
# An operator who needs the CAUSE reads this function's own stderr line, the only one
# that knows it — printed unconditionally for rc 3 and rc 4, and only under
# KB_FETCH_LOUD for rc 1 and rc 2 (two of the six consumer bins set it). A caller that
# wants the cause visible sets that knob; it does not guess at the cause itself.
#
# <token> IS THE BEARER, BY VALUE, so the CALL is where xtrace would print it: every caller
# suspends xtrace on the line that calls this (`x="$(kb_xtrace_off; fetch_board_cards …)"`), and
# the walk inside then runs untraced too (card#11204). A per-request view of a walk without
# `-x` is KBCARD_DEBUG=1 (kb_debug_request).
fetch_board_cards() {
    local api="$1" token="$2" board="$3" page_cap="${4:-50}" query="${5:-}"
    local pages="" page=1 resp data n total="" read_n out sum_n=0 qextra="" cursor="" idq=""
    local fact in_window next_cursor page_total
    # The optional search term, encoded ONCE (it is the same on every page). Refused rather
    # than dropped when the encode yields nothing: an empty qextra is not a narrower read,
    # it is the whole board answered as the match set — the widest wrong answer available
    # here. `%20` is the token separator the q stream already uses between its terms.
    if [[ -n "$query" ]]; then
        qextra="$(jq -rn --arg q "$query" '$q | @uri' 2>/dev/null)"
        [[ -n "$qextra" ]] || {
            echo "fetch_board_cards: the search term for board $board could not be encoded — no request was issued, nothing was read" >&2
            return 5
        }
        qextra="%20$qextra"
    fi
    # -sS WITHOUT -f (card #4337): -f discards the 4xx/5xx body and collapses every
    # HTTP failure to curl rc 22, making a 403 token-scope failure and a 422
    # validation failure indistinguishable in the failure log. Status is captured
    # via the same -w marker kb_api uses; the body is logged/surfaced on non-2xx.
    local curl_opts=(-sS -g)
    [[ -n "${KB_CURL_MAX_TIME:-}" ]] && curl_opts+=(--max-time "$KB_CURL_MAX_TIME")
    # KB_FETCH_LOUD=1 makes a page-fetch failure observable (kbcard's list contract):
    # a line on stderr says which page failed and why, and when KB_LOG_FILE is set a
    # failure line is appended to it. Default = silent (return-code only), which backs
    # board-snapshot's fail-soft SessionStart display.
    # THE RENDERABLE BASE, resolved ONCE for the whole scan (card#7500). Every failure line
    # below goes to $KB_LOG_FILE, which is DURABLE — a password in it outlives the run — and
    # an api_base is allowed to carry userinfo. The two prefixes differ only in that mask;
    # the varying half is built once as $qs and shared, so the logged url and the fetched one
    # cannot drift into describing different requests.
    # The userinfo is a render-side secret ONLY: it never goes on the wire, so no server can echo
    # it back into a body. curl builds Basic auth from userinfo only when no Authorization header
    # was supplied, and this request always supplies the bearer one (measured, curl 8.18.0,
    # against a header-echoing server — an empty token included). The one credential a body can
    # carry is therefore $token, which the failure arms below mask (card#9777).
    local api_shown; api_shown="$(kb_redact_url_userinfo "$api")"
    # The header is built ONCE, untraced, and fed to every page as a variable (card#11204).
    local hdr _kbx
    kb_xtrace_off _kbx; hdr="$(kb_auth_header "$token")"; kb_xtrace_restore _kbx
    while :; do
        idq=""
        [[ -n "$cursor" ]] && idq="%20id%3C${cursor}"
        local qs="/tasks/search.json?q=board_id=${board}${idq}${qextra}&limit=200&page=1"
        local url="$api$qs" url_shown="$api_shown$qs"
        local rc t0="${EPOCHREALTIME:-}"
        # Auth via stdin herestring (-H @- <<<) so the token never enters argv (#3569) +
        # portable (no /dev/fd process-sub dependency that breaks native mingw64 curl, #34).
        resp="$(curl "${curl_opts[@]}" -H @- -H "Accept: application/json" \
                -w $'\n__HTTP__%{http_code}' \
                "$url" 2>/dev/null <<<"$hdr")" || {
            rc=$?
            kb_debug_request GET "$api" "$qs" 000 "$t0"
            if [[ -n "${KB_FETCH_LOUD:-}" ]]; then
                local reason; reason="$(_kb_curl_reason "$rc")"
                echo "fetch_board_cards: page $page read failed for board $board (curl rc=$rc) — $reason" >&2
                [[ -n "${KB_LOG_FILE:-}" ]] && \
                    echo "$(date -u +%FT%TZ) GET $url_shown FAILED-FETCH curl-rc=$rc — $reason" >> "$KB_LOG_FILE"
            fi
            [[ "$page" -eq 1 ]] && return 1
            return 2
        }
        local http="${resp##*__HTTP__}"
        kb_debug_request GET "$api" "$qs" "$http" "$t0"
        resp="${resp%__HTTP__*}"
        # THE RENDERABLE BODY, on the two failure arms only (card#9777): the same request sent
        # $token in its Authorization header, and a server that echoes request headers into its
        # error page (card#9301) hands it back here — to stderr and to the DURABLE log. Masked with
        # kb_mask_token, the one mask kb_api uses; computed inside each arm, never per page, so a
        # successful walk does not pay a substitution over every 200-card body.
        local resp_shown
        if [[ ! "$http" =~ ^2 ]]; then
            kb_xtrace_off _kbx; kb_mask_token resp_shown "$token" "$resp"; kb_xtrace_restore _kbx
            if [[ -n "${KB_FETCH_LOUD:-}" ]]; then
                echo "fetch_board_cards: page $page read failed for board $board (HTTP $http): $resp_shown" >&2
            fi
            [[ -n "${KB_LOG_FILE:-}" ]] && \
                echo "$(date -u +%FT%TZ) GET $url_shown HTTP-$http $resp_shown" >> "$KB_LOG_FILE"
            [[ "$page" -eq 1 ]] && return 1
            return 2
        fi
        # A 2xx whose body carries no card ARRAY is a page that FAILED to read, not a
        # page that was empty — and `.data // []` could not tell the two apart. An HTML
        # 502 interstitial from a proxy, a truncated body, or a JSON error object all
        # became `[]`: byte-identical (rc 0, `[]`, silent) to the answer a genuinely
        # empty board gives, so no caller could refuse it. next-dl then read no
        # dl_number out of that `[]`, dropped the board's DL floor and minted from the
        # local header scan alone — how a DL gets re-minted on a shared board, which is the
        # failure board_dl_max's own exit-code comment in bin/next-dl names ("an undercount
        # could re-mint a used DL"). card#6594. This refusal made that re-mint AUDIBLE rather
        # than impossible, because next-dl's rc-1 policy was fail-soft and it still minted
        # from the local scan; card#6631 has since closed that half at the CALLER — next-dl
        # now refuses on rc 1 as it already did on rc 2/3/4. Policy is still the caller's:
        # the other consumers' rc-1 dispositions are unchanged and are recorded in
        # tests/fetch-board-cards-caller-claims-selftest.sh.
        #
        # The tell is the ENVELOPE, not the row count. Measured against the live API: an
        # empty result is `{"data":[],"links":{…},"meta":{…,"total":0}}` at HTTP 200 —
        # `.data` is present and an array. So "`.data` exists AND is an array" separates
        # a read that returned nothing from a read that returned no answer, and keeps the
        # empty board a rc-0 success. On any jq fault the answer is nothing, not `[]`
        # (the kb_parse_resp rule above, applied to the whole-board read).
        #
        # The predicate applies to EVERY page; only the rc differs, because only the rc
        # the contract above already assigns differs. Page 1 unreadable = nothing of the
        # board was read = rc 1; a later page unreadable = a page > 1 failed
        # mid-pagination = rc 2, the same rc the curl and non-2xx arms above return for
        # that page, and for the same reason — the difference is which layer noticed.
        # card#6630. Until it, the refusal was page-1 only and a later page's unreadable
        # body fell back to `[]`, which is a SHORT page, which ENDS the scan: the caller
        # got rc 0 and a truncated board. The meta.total census below caught that at rc 4
        # on any server that DECLARES meta.total — observed on every probe taken for
        # card#6594, which was an observation and not a guarantee, so the silent case was
        # a server that omits it. The census is unchanged and still runs; it is now a
        # backstop for a different failure (rows missing from readable pages) rather than
        # the only thing standing between an unreadable page 2 and a truncated answer.
        #
        # This is the fail-closed posture the co-vendored port in
        # bin/promote-released-cards (fetch_whole_board) carries — cited by FUNCTION, not by
        # line: the `:302-304` this comment used to name was correct until card#6630 edited
        # that function, which is the whole life expectancy of a line citation across a file
        # nobody edits in lockstep with this one. On a page > 1 the two now agree in effect
        # (both refuse an unreadable envelope, at each tool's own policy — an rc here, a die
        # there); on PAGE 1 it is deliberately NOT the same predicate: that tool dies
        # on zero CARDS, which it can afford because a board with nothing to promote is
        # never a working state for it. A board read verb cannot — `kbcard list` on an
        # empty board must still succeed — so the lib refuses on an unreadable ENVELOPE
        # instead. Residual, accepted: this API answers a board the token cannot see with
        # the same well-formed empty envelope as a board with no cards, so that case still
        # reads as an empty board HERE. The API behaviour is shared with the mirror; the
        # residual is not — the mirror's zero-CARDS die catches it, and this function must
        # not adopt that predicate, for the reason just given. Closing it needs a membership
        # signal the envelope does not carry, not a stricter row count.
        data="$(printf '%s' "$resp" | _kb_page_facts "$cursor")" || data=""
        _kb_cut_line page_total data
        for fact in n in_window next_cursor; do
            printf -v "$fact" '%s' "${page_total%%|*}"
            page_total="${page_total#*|}"
        done
        if [[ -z "$data" ]]; then
            kb_xtrace_off _kbx; kb_mask_token resp_shown "$token" "$resp"; kb_xtrace_restore _kbx
            if [[ -n "${KB_FETCH_LOUD:-}" ]]; then
                # What the refusal SAVED the caller from differs by page, and saying the
                # wrong one is a false claim about the board: an unreadable page 1 would
                # have read as an EMPTY board, an unreadable later page as a SHORT page,
                # which ends the scan and reads as a complete but truncated one.
                # … and by WHAT THE READ IS OF: under a [query] the same body would have
                # read as a search that matched nothing / a truncated MATCH SET, and calling
                # either one "the board" is a claim about a population this read never had.
                local empty_claim="an empty board" trunc_claim="a TRUNCATED board"
                [[ -z "$query" ]] || { empty_claim="a search that matched nothing"; trunc_claim="a TRUNCATED result set"; }
                local refused="report it as $empty_claim"
                [[ "$page" -eq 1 ]] || refused="end the scan on a short page and report $trunc_claim as a complete read"
                echo "fetch_board_cards: page $page for board $board returned HTTP $http with no readable card array — refusing rather than $refused: $resp_shown" >&2
            fi
            [[ -n "${KB_LOG_FILE:-}" ]] && \
                echo "$(date -u +%FT%TZ) GET $url_shown HTTP-$http UNREADABLE-BODY $resp_shown" >> "$KB_LOG_FILE"
            [[ "$page" -eq 1 ]] && return 1
            return 2
        fi
        # The window check: a keyed page answered with a row at or above its cursor was not
        # narrowed by the `id<C` token, so it cannot be joined to the pages before it.
        if [[ "$in_window" != true ]]; then
            _kb_walk_unkeyable "$page" "$board" "$http" "$url_shown" \
                "returned rows outside the requested id window (id<$cursor) — the server did not apply the walk's key"
            return 2
        fi
        # meta.total from PAGE 1 only: it is the census's denominator, the whole board (or
        # match set) as the walk began. A keyed page's total counts only what is below its
        # cursor.
        [[ "$page" -eq 1 ]] && total="$page_total"
        if [[ "$page" -gt "$page_cap" ]]; then
            # CAP CONFIRMATION (card#10626 review round 2): this page was fetched ONE PAST
            # the cap on purpose. A board of EXACTLY page_cap*200 cards ends on a FULL page
            # at the cap boundary, and a full page cannot say by itself whether the board
            # ends there or keeps going — stopping on that ambiguity alone narrowed what a
            # board this tool could read (an exact-boundary board used to pass at rc 0 and
            # started failing at rc 3). This one extra request answers the question directly:
            # an EMPTY page means the walk was already complete, so the cap was never really
            # hit. ANY row here — even fewer than 200 — proves the board holds more than the
            # cap allows; it is not appended, because the board is already refused as
            # INCOMPLETE below, and counting a row from past the cap would misstate the
            # partial read's own size.
            if [[ "${n:-0}" -eq 0 ]]; then
                break
            fi
            echo "fetch_board_cards: ⚠ stopped paging at page cap=$page_cap — list may be INCOMPLETE" >&2
            printf '%s\n' "$pages" | _kb_dedup_pages
            return 3
        fi
        pages+="$data"$'\n'
        sum_n=$((sum_n + ${n:-0}))
        [[ "${n:-0}" -lt 200 ]] && break
        # The next cursor: this page's last id, usable only if the page is in strictly
        # descending id order — otherwise its last row is not its lowest and `id<` it would
        # skip rows.
        cursor="$next_cursor"
        if ! kb_is_uint "$cursor"; then
            _kb_walk_unkeyable "$page" "$board" "$http" "$url_shown" \
                "is not in strictly descending id order, so its last row cannot key the next request"
            return 2
        fi
        page=$((page + 1))
    done
    out="$(printf '%s\n' "$pages" | _kb_dedup_pages 'length, .')"
    _kb_cut_line read_n out
    # The census compares DISTINCT rows against page 1's meta.total, and any shortfall is rc 4.
    # It used to excuse a shortfall whose pre-dedup row sum reached the total as "duplicates
    # collapsed (page-boundary shift); read complete" — but the shift that delivers a row twice
    # is the same shift that skips one, so that verdict was rc 0 over a missing card
    # (card#10626). The keyed walk cannot deliver a row twice across pages (each page lies
    # wholly below the last), so a duplicate now means a single page repeated a row, and a
    # count still cannot say which card it stood in for.
    if kb_is_uint "${total:-}" && kb_is_uint "${read_n:-}" && [[ "$total" -gt "$read_n" ]]; then
        # rc 4, DISTINCT from 2/3, so refuse-policy callers (next-dl: an undercount could
        # re-mint a used DL; kbcard list: never print a truncated list) can reach it, with the
        # partial data still emitted for a display caller (card #4338).
        # meta.total is the total of what was ASKED FOR, so under a [query] it is the match
        # count and "board has $total cards" would be a false claim about the board.
        local census_subject="board has $total cards" delivered
        [[ -z "$query" ]] || census_subject="the search over board $board matched $total cards"
        delivered="pages delivered only $sum_n ($read_n after dedup)"
        [[ "$sum_n" -lt "$total" ]] || delivered="pages delivered $sum_n rows, only $read_n of them distinct"
        echo "fetch_board_cards: ⚠ $census_subject but $delivered — list INCOMPLETE" >&2
        printf '%s' "$out"
        return 4
    fi
    printf '%s' "$out"
}

# --- DL canonicalization ----------------------------------------------------
# kb_dl_num <token>: the bare positive integer of a DL token, strict (the kbcard
# form). Accepts an optional DL-/dl- prefix + leading zeros + 1..6 digits,
# anchored — so a pr_url / version / hex fat-fingered in FAILS loudly instead of
# silently becoming a plausible-but-wrong DL. The {1,6} bound keeps base-10
# arithmetic in int range. Prints the integer; returns 2 on a non-DL / zero.
kb_dl_num() {
    kb_ere_match "$1" '^([Dd][Ll]-?)?0*([0-9]{1,6})$' \
        || { echo "$(_kb_prog): '$1' is not a DL number (expect e.g. DL-093 or 93)" >&2; return 2; }
    local n="$((10#${BASH_REMATCH[2]}))"   # 10# forces base-10 so a zero-padded value isn't read as octal
    [[ "$n" -ge 1 ]] || { echo "$(_kb_prog): '$1' resolves to 0 — not a valid DL number" >&2; return 2; }
    printf '%s' "$n"
}

# kb_dl_canon <token>: the ONE canonical stored form DL-NNNN, zero-padded to >=4 — the single
# source of the mint/stamp format (next-dl and adopt-to-dl both render through here). Width is
# cosmetic — every reader extracts digits and compares numerically — so pre-existing 3-padded
# cards stay valid. Returns 2 on a non-DL input.
kb_dl_canon() {
    local n
    n="$(kb_dl_num "$1")" || return 2
    printf 'DL-%04d' "$n"
}

# kb_dl_int_lenient <stored-form>: the bare integer of a dl_number in ANY stored form
# ("DL-088", "DL-0192", bare 88), or "" (rc 0) for a value holding no digits — the client
# mirror of the server's canonicalize('dl') (strip EVERY non-digit, then collapse leading
# zeros; roundtable #14 / DL-SOURCE-CORRELATION.md §2b). Deliberately LENIENT and distinct
# from the strict kb_dl_num: this COERCES a server-echoed stored value to match the server's
# correlation key, where kb_dl_num anchors + bounds + REJECTS non-DL user input loudly. Keep
# both — a raw kb_dl_num on the canonical "DL-NNNN" form is fine, but it throws on a mixed /
# leaked stored value this must tolerate.
#
# ⚠ THE MIRROR IS EXACT ONLY FOR A VALUE CARRYING ONE DIGIT RUN. kanban DL-251 narrowed the
# server's rule to exactly one run — a stored value with several ("1.5", "2026-08-23") now
# derives NO ref there, while this still concatenates them (15, 20260823). So "mirror of the
# server's canonicalize", which is what a future caller would rely on, is NOT unconditional.
#
# The two live callers are NOT alike on provenance, and saying so is the point:
#   * adopt-to-dl's MINT leg passes next-dl's output — this repo's own "DL-NNNN", one run, exact.
#   * adopt-to-dl's ALREADY-ADOPTED guard passes a card's STORED payload.dl_number, whose
#     provenance is whatever wrote the card (board UI, another tool, a human). The divergence is
#     LIVE there. It does not mis-stamp, and the direction is why: a multi-run stored value
#     yields a non-empty int here, which that guard reads as "already adopted" and REFUSES on —
#     fail-closed, no write — where the server would have derived no ref at all. What it does
#     cost is a diagnostic naming a DL that does not exist ("already adopted as DL-20042").
# Do not adopt this for a value of unknown provenance without ruling on that difference.
kb_dl_int_lenient() {
    local d; d="$(printf '%s' "${1:-}" | tr -cd '0-9')"
    [[ -n "$d" ]] || return 0
    printf '%s' "$((10#$d))"   # 10# forces base-10 so a zero-padded value isn't read as octal
}

# KB_JQ_C0_DEFS: the sanitizer for untrusted text from the board, as a jq prelude. An embedded ESC
# is a terminal command: `ESC[2K ESC[1A` erases the line above, and with it the name of the card or
# comment the text belongs to. `display` in `_kbc-archive-lib.py` is c0_header for the Python reports.
# A control character is a C0 control, DEL, or U+0080–U+009F: a terminal can read U+009B as `ESC [`.
#   c0_safe   — every control but LF and TAB becomes `?`. For CONTENT that is printed INDENTED: the
#               newline is what the renderer splits on, and a tab only moves the cursor forward, while
#               replacing it would damage every pasted diff or log.
#   c0_header — every control becomes `?`, LF and TAB included. For a HEADER line made of response
#               fields: a newline there would start a second, FORGED header. Apply it to the ASSEMBLED
#               line, because ids arrive as numbers and `explode` on a number is a jq error.
#   c0_json   — any value as JSON text that decodes to the same value and holds no control. `tojson`
#               alone leaves U+0080–U+009F as they are.
# By CODEPOINT and not by a `gsub` character class: jq's regex engine does not read `\uXXXX`, so
# `gsub("[\\u0000-\\u001f]"; …)` replaces ordinary characters and leaves the ESC alone.
KB_JQ_C0_DEFS='
      def c0_ctl: . < 32 or (. >= 127 and . < 160);
      def c0_safe: explode | map(if c0_ctl and . != 10 and . != 9 then 63 else . end) | implode;
      def c0_header: explode | map(if c0_ctl then 63 else . end) | implode;
      def c0_json: ("0123456789abcdef" | explode) as $hex
        | tojson | explode
        | map(if c0_ctl then 92, 117, 48, 48, $hex[. / 16 | floor], $hex[. % 16] else . end) | implode;'

# KB_JQ_REF_CANON — the ONE-DECORATED-INTEGER rule as a jq program fragment, for every
# lib-sourcing reader of a STORED correlation stamp. It defines `def norm:`, which answers the
# bare zero-stripped integer of a value that is exactly one digit run with optional non-digit
# decoration, and "" for anything else — the rule the board itself applies (kanban DL-251,
# `^\D*(\d+)\D*$`). A stamp that answers "" correlates to NO card.
#
# ⛔ WHY IT EXISTS, and why it is a READ-side rule. Stripping every non-digit CONCATENATES the
# runs of a multi-run value; taking the FIRST run TRUNCATES it. `1.5` becomes 15 one way and 1
# the other, and both name a real, unrelated ref. Measured, both directions, on live tools:
# promote-released-cards PATCHed a card onto an unrelated pull request (card#7587), and
# board-card-start MOVED the wrong card on an ordinary branch checkout (card#7592). The stamp
# provenance is whatever wrote the card — the board UI, another tool, an API caller, a human —
# so refusing at the MINT site alone cannot close it; the reader is where it has to be answered.
# Refusing is the recoverable direction: a card left alone is moved by hand, a card moved onto
# somebody else's ref is a durable board event that looks legitimate afterwards.
#
# ⚠ THE SECOND COPY, AND WHY IT IS NOT AN UNPINNED THIRD. `bin/promote-released-cards` carries
# this exact jq text inline: it is a vendored standalone that must not source this lib, so it
# cannot read this constant. `tests/reader-ref-canon-selftest.sh` asserts the two texts are
# BYTE-IDENTICAL, and `tests/promote-ref-canon-selftest.sh` drives that one text through the shared
# table in `tests/_ref-canon-cases.sh`, so neither can move alone. The bash half of the
# same rule lives at the MINT site (`_kbc_require_ref_int` in bin/kbcard) and is held by that same
# table to CONTAINMENT, not equality — it is deliberately narrower (card#7536).
#
# ⚑ NOT the same thing as kb_dl_int_lenient above, which CONCATENATES on purpose for its one
# fail-closed caller. Reading a stamp of unknown provenance for a value a tool then ACTS on is
# what this constant is for.
#
# USAGE — prepend as a separate shell word; never interpolate into a double-quoted program:
#     jq -r "$KB_JQ_REF_CANON"'.payload.dl_number | norm'
# The caller filter stays SINGLE-quoted so its own jq variables survive the shell.
#
# ⛔ NO APOSTROPHE ANYWHERE IN THE VALUE BELOW. It is a single-quoted shell string; an
# apostrophe ends it and everything after is re-parsed as shell — which fails at RUNTIME, not
# at shellcheck time.
#
# `\A`/`\z`, NOT `^`/`$`: jq regexes are Oniguruma, where `^`/`$` are LINE anchors unless the
# syntax in force sets SINGLELINE, so a stored "1\n5" could satisfy an `^…$` test on its first
# line alone and normalize to 15 — the defect, straight through the guard. ⚠ HONEST SCOPE:
# measured on jq 1.7 the two spellings answer identically and no jq separating them has been
# exercised here, so the selftest pins the embedded-newline VALUE and CANNOT discriminate the
# two spellings. `[^0-9]` is a NEGATED set of ASCII bytes, so no locale collation widens it.
KB_JQ_REF_CANON='def norm: (. // "")|tostring|if test("\\A[^0-9]*[0-9]+[^0-9]*\\z") then gsub("[^0-9]";"")|sub("^0+(?=.)";"") else "" end;'

# kb_ref_pairs_alone <payload-json>: the correlation pairs a payload PATCH writes ONE half of,
# one `<ref>\t<side>` line each (<ref> pr|issue, <side> number|url), nothing when there are none.
# A pair is <ref>_number + <ref>_url. It is written by half when one key is set and the other is
# NOT a key of the same payload at all — a key present as null (a --clear, or a wont_do decline's
# null) replaces the stored half, so there is nothing left to diverge from.
kb_ref_pairs_alone() {
    jq -r '["pr", "issue"][] as $r | ($r + "_number") as $nk | ($r + "_url") as $uk
        | if .[$nk] != null and (has($uk) | not) then [$r, "number"]
          elif (.[$uk] | type) == "string" and (has($nk) | not) then [$r, "url"]
          else empty end | @tsv' <<<"$1"
}

# KB_JQ_REPO_FROM_GH_URL — THE RULE BY WHICH A GITHUB URL NAMES A REPO, which is the card's by-ref
# `source` only where no `payload.repo` that is a string containing `/` outranks it
# (`docs/INSTALL.md` §4 and `bin/promote-released-cards`'s `derive_source` header both state the
# whole derivation; `kb_ref_pair_verdicts`' header says why every consequence drawn from the
# URL's repo is the URL case and not a universal).
# A jq program fragment defining `def repo_from_gh_url:`: the `<owner>/<repo>` after
# `github.com/` when a /pull|issues|commit|tree|blob/ segment follows it (case-insensitive,
# unanchored, first match, a trailing `.git` trimmed), and null for anything else — a bare
# `github.com/<owner>/<repo>`, a non-GitHub URL, a non-string.
#
# ⚠ THE SECOND COPY, AND WHY IT IS NOT AN UNPINNED THIRD. `bin/promote-released-cards` carries this
# def inline, and its header there owns the reasoning for each clause (the server's
# repoFromGitHubUrl is the source of truth; the non-string arm is its `is_string`). It is a vendored
# standalone that must not source this lib, so it cannot read this constant; the text here is its
# text, and `tests/mirror-pair-parity-selftest.sh` § 5 holds the two identical line for line and
# drives both over one corpus, so neither can move alone. Edit the standalone's def and this
# constant together.
#
# USAGE — prepend as a separate shell word, like KB_JQ_REF_CANON:
#     jq -r "$KB_JQ_REPO_FROM_GH_URL"'.payload.pr_url | repo_from_gh_url'
# ⛔ NO APOSTROPHE ANYWHERE IN THE VALUE BELOW (it is a single-quoted shell string).
KB_JQ_REPO_FROM_GH_URL='def repo_from_gh_url:
    if type != "string" then null
    else (capture("github[.]com/(?<r>[^/]+/[^/]+?)([.]git)?/(pull|issues|commit|tree|blob)/"; "i")).r // null
    end;'

# KB_JQ_PR_URL_REF — THE RULE BY WHICH A pr_url NAMES A PULL REQUEST (agent-webhook-bridge DL-429,
# whose PrUrlRef this reads as the bridge does). A jq program fragment defining `def pr_url_ref:`: for a
# string, `{repo, n}` read from ONE match — the value's first `github.com/<owner>/<repo>(.git)?/
# <segment>/<digits>`, matched case-insensitively, which is agent-webhook-bridge DL-431's PrUrlRef
# pattern and KB_JQ_REPO_FROM_GH_URL's match (so the repo is the one that derives; returned as
# derived, a caller that compares it canonicalizes it) — with the number as KB_JQ_REF_CANON's
# `norm` prints it. That match names a pull request only when its segment is exactly `pull`
# (compared case-SENSITIVELY) and its digit run is non-empty; null when there is no match, the
# segment is anything else or carries no digits, or the number is 0 (the `.../pull/0` placeholder
# names a repo and no pull request). So `.../PULL/179` names no pull request: promote and the
# bridge both read it that way, and a third reading here is how a card promote treats as bare used
# to be accepted as named. Nor does a `/pull/<N>` anywhere
# past that segment — under `/tree/`, `/blob/` or `/issues/<M>/`, or in a later URL (card#10736,
# released as a pair with the bridge PrUrlRef fix, bridge card#10735): the number used to be the
# first `/pull/<N>` anywhere, so `…/a/x/issues/5 …/b/y/pull/179` read as `a/x#179`, a pull request
# neither URL names. There is no second search: a `/pull/<N>` that is not in the first match is
# never read. The pattern is repo_from_gh_url's with the segment named and the digit run appended,
# so its first match IS repo_from_gh_url's; mirror-pair-parity § 5b guards that, and its corpus
# marks each row the change reclassified (DL-431 states the reclassified set as a predicate).
# § 5b also drives both copies over every vector of the bridge's published corpus, vendored
# byte-identical at tests/vendored/agent-webhook-bridge/pr-url-ref-parity-corpus.json — this repo
# cannot see the bridge's copy, so a bridge-side change arrives only by re-vendoring.
#
# ⚠ THE SECOND COPY, AND WHY IT IS NOT AN UNPINNED THIRD. `bin/promote-released-cards` carries this
# def inline (a vendored standalone that must not source this lib); the text here is its text, and
# `tests/mirror-pair-parity-selftest.sh` § 5b holds the two identical line for line and drives both
# over one corpus. Edit the standalone's def and this constant together.
#
# USAGE — needs `norm` defined before it (callers prepend repo_from_gh_url too, for their own use):
#     jq -r "$KB_JQ_REF_CANON$KB_JQ_REPO_FROM_GH_URL$KB_JQ_PR_URL_REF"'.payload.pr_url | pr_url_ref'
# ⛔ NO APOSTROPHE ANYWHERE IN THE VALUE BELOW (it is a single-quoted shell string).
KB_JQ_PR_URL_REF='def pr_url_ref:
    if type != "string" then null
    else (capture("github[.]com/(?<r>[^/]+/[^/]+?)([.]git)?/(?<s>pull|issues|commit|tree|blob)/(?<n>[0-9]*)"; "i")
          // null) as $m
      | if $m == null or $m.s != "pull" or $m.n == "" then null
        else ($m.n | norm) as $n | if $n == "0" then null else {repo: $m.r, n: $n} end end
    end;'

# kb_ref_pair_verdicts <card-data-json> <payload-json> <pairs>: THE ONE DEFINITION of whether
# writing one half of a pair (the <pairs> kb_ref_pairs_alone printed for <payload-json>) over the
# card's stored other half would leave the card naming one ref by NUMBER and a different one by
# URL. <card-data-json> is the card object (`.data` of a card read). Prints one TSV line per pair:
#     <ref> <side> <disposition> <kind> [<url-number> <url-repo> <number>]
# <disposition> is what a WRITER does with it — ok (write), notice (write, saying no check was
# possible), refuse (write nothing); <kind> is why, for the message. <url-number> is `-` where the
# URL names none (a TSV field is never empty: `read` collapses adjacent tabs); <number> is the
# pair's NUMBER half as `norm` prints it — the given one for a <side> of `number`, the stored one
# for `url`. Both callers act on the disposition and neither restates it: `kbcard patch`
# (_kbc_ref_pair_guard) and `adopt-to-dl`, which must refuse BEFORE it mints a DL rather than have
# kbcard refuse the stamp after it. Whether the card is LEFT holding a pr_number that no pr_url
# names is a different question, about the resulting state rather than one half against the
# other, and kb_pr_named_verdict below owns it; an `ok` here says nothing about it.
#
# THE URL — stored or given — NAMES the repo KB_JQ_REPO_FROM_GH_URL derives, which is the promote
# side's own def (the constant's header says how the two are held together), and <url-repo> is
# always that repo. That repo is what ATTRIBUTES the card only where no `payload.repo` outranks
# it: a `payload.repo` that is a string containing `/` wins over every URL (`docs/INSTALL.md` §4
# states the whole derivation), so the ATTRIBUTION this header draws from <url-repo> below is the
# URL case and not a universal. What a release promotes is not drawn from it at all: the PR side
# of promote matches on the number the pr_url names (payload.repo and a bare pr_number no longer
# promote). The verdicts do not turn on it (the pair diverges either way), which is why nothing
# here asks the question and why a caller's MESSAGE states the divergence and not the consequence
# (card#9918). Its NUMBER is read from a `pull` or `issues` segment — the only two of promote's
# segments that carry one; GitHub numbers issues and pull requests in ONE
# sequence, so BOTH are read for BOTH pairs — and compared with the pair's number through
# KB_JQ_REF_CANON's `norm`, so `#178`, `PR-178` and `0178` all name 178. The number is the whole
# digit run and NOTHING after it is looked at, because promote's reading needs nothing after the
# segment: any suffix it still derives a source through (trailing whitespace, `?query`,
# `#fragment`, `/files`) yields the number here too. The repo and the number are two separate
# matches, so a value holding more than one GitHub URL can take its repo from one and its number
# from another; a number whose own repo is not <url-repo> is therefore NOT the URL's number — the
# URL is read as naming none, because a number from a URL that attributes nothing says nothing
# about the card's attribution. The two are compared as spelled: for one URL both matches start at
# the same `github.com/`, so they are byte-identical, and a value spelling one repo two ways is
# read as two URLs (refused over a real number: pass both halves) rather than folded here, which
# would be one more copy of the server's lowercasing of a by-ref source
# (tests/canonicalize-source-copies-selftest.sh names the copies there are).
#
# THE KINDS. ok: `none` — no stored other half (absent, null, blank); `same` — the URL names the
# same number; `placeholder` — the STORED URL is the pre-PR placeholder `.../pull/0` or
# `.../issues/0` (any zero spelling), which stands for "no ref yet", so a number written over it
# diverges from nothing; `stored-zero` — the STORED number normalises to 0, which names no ref
# either, so no URL written over it — a real one, the placeholder, one naming no number — diverges
# from anything. notice: `unparsed-url` — a URL, stored or given, that attributes the card to NO
# repo (a non-GitHub URL, a bare repo URL, a non-string); `unparsed-number` — a stored number
# `norm` reads no number from. There is no second number to disagree with, so refusing would
# refuse on a divergence nobody can show, and silence would claim a check that did not happen.
# refuse: `diff` — two different numbers; `placeholder-given` — a GIVEN placeholder URL over a
# stored real number; `unnumbered-given` / `unnumbered-stored` — a URL, given or STORED, that
# names no number but still attributes the card to a repo (commit/tree/blob, a pull/issues segment
# with no digits, or a number read out of a different repo's URL), under a real number on the
# other side: the card would name that number while its URL names none (operator ruling "a",
# card#9846, for both sides). The mis-promotion that ruling was argued from is NARROWER than the
# verdict — promote correlates a PR by the (repo, number) its `pr_url` names, never through
# `payload.repo` (agent-webhook-bridge DL-429), and reads no issue key at all (card#9935) — which
# is why the verdict, not the consequence, is what this function answers. The `-given` kinds are why the placeholder is exempt only where it
# is STORED: given, it says "no ref yet" about a card whose number names one, and moves the
# card's by-ref source, where the URL is what sets it, while that number stays (operator ruling,
# card#9846).
#
# ⚠ For the pr pair this number reading differs from KB_JQ_PR_URL_REF: it reads `issues` and
# any-case segments too, and takes the first pull/issues match naming <url-repo>, which may sit in a
# later URL. Where pr_url_ref names a pull request both read the same number (no pull/issues match
# can precede repo_from_gh_url's first match, which is then that `pull/<N>`), so the difference
# is only ever an `ok` here that pr_url_ref does not share — and kb_pr_named_verdict holds every pr
# write to pr_url_ref, so the pair check only over-refuses. Re-checked when card#10736 anchored it.
#
# ⛔ NOTHING HERE PRINTS A URL. <url-repo> and <url-number> are what the parse DERIVED from the path
# after `github.com/`, which cannot hold a userinfo; a caller's message must print only those.
kb_ref_pair_verdicts() {
    jq -r --argjson req "$2" --arg pairs "$3" "$KB_JQ_REF_CANON$KB_JQ_REPO_FROM_GH_URL"'
        ((.payload // {}) | if type == "object" then . else {} end) as $p
        | $pairs | split("\n")[] | select(. != "") | split("\t") as [$r, $side]
        | ($r + "_number") as $nk | ($r + "_url") as $uk
        | (if $side == "number" then {n: $req[$nk], u: $p[$uk], s: $p[$uk]}
           else {n: $p[$nk], u: $req[$uk], s: $p[$nk]} end) as $x
        | ($x.u | repo_from_gh_url) as $repo
        | [$r, $side] + (
            if $x.s == null or ($x.s | type) == "string" and ($x.s | test("\\A\\s*\\z")) then ["ok", "none"]
            elif $side == "url" and ($x.n | norm) == "0" then ["ok", "stored-zero"]
            elif $repo == null then ["notice", "unparsed-url"]
            else [$x.u | capture("github[.]com/(?<r>[^/]+/[^/]+?)([.]git)?/(pull|issues)/(?<n>[0-9]+)"; "i")][0]
              | (if . != null and .r != $repo then null else . end) as $c
              | if $c != null and $side == "number" and ($c.n | test("\\A0+\\z")) then ["ok", "placeholder"]
                elif ($x.n | norm) == "" then ["notice", "unparsed-number"]
                elif $c == null then ["refuse", (if $side == "number" then "unnumbered-stored" else "unnumbered-given" end), "-", $repo, ($x.n | norm)]
                elif ($c.n | norm) == ($x.n | norm) then ["ok", "same"]
                elif ($c.n | test("\\A0+\\z")) then ["refuse", "placeholder-given", "0", $repo, ($x.n | norm)]
                else ["refuse", "diff", ($c.n | norm), $repo, ($x.n | norm)] end
            end) | @tsv' <<<"$1"
}

# kb_pr_named_verdict <stored-payload-json> <write-payload-json>: THE ONE DEFINITION of whether a
# payload write leaves the card naming a pull request by a NUMBER that no pr_url names
# (agent-webhook-bridge DL-429). A PR number is a per-repo counter, and a repo moved to a new
# GitHub org restarts at #1, so a card names a pull request only through a pr_url naming its repo
# AND that number; the bridge neither reconciles nor promotes a card holding a bare pr_number.
# The question is asked of the card's RESULTING state, before any request is sent — never of which
# flags carried the write: each key the write carries replaces the stored one (the board's per-key
# payload merge, where a JSON null DELETES the key) and each key it omits keeps the stored value.
# <stored-payload-json> is the card's stored `payload` (`{}` for a card the write creates), or the
# JSON `null` when the caller has not read the card; a write whose result then depends on the
# stored payload answers `need-card`, and the caller reads the card and asks again.
#
# A write carrying NEITHER pr_number NOR pr_url answers `ok untouched` without looking at the
# stored payload: a card that is already bare stays writable by every edit that does not touch
# the pair, and a write that touches either key must leave the card valid.
#
# Prints ONE TSV line; a field with no value is `-` (`read` collapses adjacent tabs):
#     <disposition> <kind> <number> <number-src> <url-number> <url-repo> <url-src>
# <disposition>: ok (write), need-card (ask again with the stored payload), refuse (write
# nothing). <number> is the resulting pr_number as KB_JQ_REF_CANON's `norm` prints it;
# <number-src> / <url-src> say where each resulting half comes from: `given` (this write sets it),
# `cleared` (this write nulls it), `stored` (the write leaves it). <url-number> / <url-repo> are
# what the parse DERIVED — KB_JQ_REPO_FROM_GH_URL's repo, and the number KB_JQ_PR_URL_REF reads (or,
# where it reads none, the number of a pull/issues segment, in any case, in the match that
# KB_JQ_REPO_FROM_GH_URL takes its repo from, for the message only).
#
# WHETHER THE URL NAMES THE NUMBER IS KB_JQ_PR_URL_REF's ANSWER AND NOTHING ELSE: `named` exactly
# when pr_url_ref yields the resulting number. The other kinds only say WHY it does not, for the
# message, and never turn a refusal into a write.
#
# THE KINDS. ok: `untouched` (above); `no-number` — the resulting pr_number is absent, null,
# blank, or names no positive number (`norm` reads none, or 0), so there is no pull request for a
# URL to name — any mismatch with such a value is kb_ref_pair_verdicts' question, not this one;
# `named` — pr_url_ref reads that same number from the resulting pr_url. refuse: `none` — no
# resulting pr_url (absent, null, blank); `other-pr` — pr_url_ref reads a DIFFERENT number;
# `unparsed` — a value yielding no repo at all (not a GitHub URL, not a string); `placeholder` — the
# pre-PR placeholder `…/pull/0` / `…/issues/0` (any zero spelling), which says "no PR yet";
# `issue-url` — an `…/issues/<M>` URL, which names an issue, since only a `pull` segment names a
# pull request; `pull-case` — a `…/PULL/<M>` (any spelling but lower-case), which pr_url_ref, like
# promote and the bridge, does not read as a pull request; `unnumbered` — a GitHub URL yielding a
# repo whose first match carries no pull/issues number (commit/tree/blob, a segment with no digits;
# a `/pull/<N>` past that segment, under its path or in a later URL, is not its number).
#
# ⛔ NOTHING HERE PRINTS A URL (kb_ref_pair_verdicts' rule, for its reason): only derived fields.
kb_pr_named_verdict() {
    jq -rn --argjson s "$1" --argjson w "$2" "$KB_JQ_REF_CANON$KB_JQ_REPO_FROM_GH_URL$KB_JQ_PR_URL_REF"'
        def blank: . == null or (type == "string" and test("\\A\\s*\\z"));
        def num: if blank then "" else norm end;
        ($w | if type == "object" then . else {} end) as $w
        | def src($k): if ($w | has($k)) | not then "stored" elif $w[$k] == null then "cleared" else "given" end;
        if ($w | has("pr_number") or has("pr_url")) | not then ["ok", "untouched", "-", "-", "-", "-", "-"]
        elif $s == null and ((($w | has("pr_number"))
                              and (($w | has("pr_url")) or ($w.pr_number | num | . == "" or . == "0"))) | not)
          then ["need-card", "-", "-", "-", "-", "-", "-"]
        else
          (($s // {}) | if type == "object" then . else {} end) + $w
          | (.pr_number | num) as $n
          | if $n == "" or $n == "0" then ["ok", "no-number", ($n | if . == "" then "-" else . end), src("pr_number"), "-", "-", src("pr_url")]
            else
              (.pr_url | if blank then null else . end) as $u
              | ($u | repo_from_gh_url) as $repo
              | ($u | pr_url_ref) as $ref
              | (if $ref != null or $repo == null then null
                 else [$u | capture("github[.]com/[^/]+/[^/]+?([.]git)?/(?<seg>pull|issues|commit|tree|blob)/(?<n>[0-9]*)"; "i")][0]
                   | if .n == "" or (.seg | test("\\A(pull|issues)\\z"; "i") | not) then null else . end
                 end) as $m
              | (if $ref != null then $ref.n elif $m == null then "-" else $m.n | norm end) as $un
              | (if $u == null then "none"
                 elif $ref != null then (if $ref.n == $n then "named" else "other-pr" end)
                 elif $repo == null then "unparsed"
                 elif $m == null then "unnumbered"
                 elif $un == "0" then "placeholder"
                 elif ($m.seg | test("\\Aissues\\z"; "i")) then "issue-url"
                 else "pull-case" end) as $k
              | [(if $k == "named" then "ok" else "refuse" end), $k, $n, src("pr_number"),
                 $un, ($repo // "-"), src("pr_url")]
            end
        end | @tsv'
}

# KB_RC_BYREF_UNREADABLE — the rc kb_by_ref_hit returns when the response could not be read as
# a by-ref RESULT at all, as distinct from rc 1, which means it WAS read and holds no such row.
# Callers branch on the NAME; the number itself is arbitrary and pinned here. It is deliberately
# NOT 0 and NOT 1 (the two answers it exists to be distinguishable from) and NOT
# $KB_API_RC_TRANSPORT, which is a DIFFERENT function's "the request did not complete" — a caller
# that propagates one rc onward must not make the two read as one state. A plain assignment, not
# `readonly` and not `${…:=}`, for the reason KB_API_RC_TRANSPORT states at its own pin: this lib
# is sourced more than once in some shells, and an ambient variable must not get to redefine what
# "nothing was read" means.
KB_RC_BYREF_UNREADABLE=5

# kb_by_ref_hit <by-ref-json> <card-id>: does this by-ref response carry a row whose id ==
# <card-id>? Tolerates BOTH shapes the endpoint can return — a {"data":[…]} envelope OR a bare
# top-level array — so every caller (adoption verify, field registration) shares one predicate
# instead of forking it.
#
#   rc 0                        HIT — the response was READ and it carries that row.
#   rc 1                        ABSENT — the response was READ and it carries no such row. This
#                               is a MEASURED negative: an empty `{"data":[]}` or an array of
#                               other cards' rows.
#   rc $KB_RC_BYREF_UNREADABLE  NOTHING WAS READ. The argument is not a by-ref result at all —
#                               a gateway's HTML, a truncated body, an empty body, a JSON error
#                               envelope, a `.data` that is not an array, a row this predicate
#                               cannot identify, or a <card-id> that is not JSON. NOT a miss.
#
# THE CALLER STILL OWNS THE POLICY — the same mechanism/policy split kb_parse_resp documents
# above. This function decides what the RESPONSE SAYS; whether "nothing was read" is fatal,
# fail-soft or a retry stays at each call site. This header used to assert the disposition for
# everyone — *"any jq/parse error is a non-hit (fail-closed)"* — and that is a policy claim a
# primitive may not make on its callers' behalf: it was FALSE at two of the three dispositions in
# bin/dl-a1-register-field, where a miss is the PASS condition ("after clear … empty", "zero
# residue"), so an undecodable 2xx printed a clean bill of health at exit 0 (card#10241). Fail-
# closed is a property of a caller's use, not of a predicate.
#
# ⛔ THE TELL IS THE ENVELOPE, NOT jq's OWN EXIT STATUS — measured, and it is why this classifies
# the shape rather than plumbing `jq -e`'s rc outward. `jq -e` separates a parse failure (rc 5)
# and an empty input (rc 4) from a false result (rc 1), but a body that PARSES PERFECTLY and is
# not a by-ref result does not fault at all: on jq 1.7, `{"message":"…"}` — a gateway's or the
# API's own JSON error envelope — scored rc 1 through the old `.data // []`, byte-identical to a
# genuinely empty `{"data":[]}`. So does a bare `null` and a bare string. `.data` present AND an
# array is the separator fetch_board_cards measured against the live API (an empty result is
# `{"data":[],"links":{…},"meta":{…,"total":0}}` at HTTP 200), and it is the one used here.
#
# The verdict is a printed TOKEN rather than jq's status for the same reason kb_parse_resp prints
# nothing on a fault, and it is read through kb_jq_one so that "no token" covers every way the
# read can fail — a parse error, an empty input, a complete JSON text FOLLOWED by other bytes or
# by a second text, a jq that is missing or unrunnable, a <card-id> `--argjson` will not take.
# No token is the one value that cannot be mistaken for an answer.
#
# KB_BY_REF_ROW_IDS — set on EVERY call: the ids of ALL rows a READ result carries, space-
# separated in response order, whoever they name; empty on an empty result AND on an unreadable
# one (the rc tells those apart). rc 1 answers "is <card-id> in it", which is not "is it empty":
# a caller whose PASS condition is that the ref resolves NOTHING — bin/dl-a1-register-field's
# after-clear and residue reads — must read this, because an rc-1 answer carrying a different
# card's row is residue, not absence (card#10426). A global rather than stdout because the rc is
# the contract every caller already branches on, and its callers invoke it directly, not in `$(…)`.
# Initialised here, at source time, so a caller that reads it under `set -u` beside a lib that
# predates it dies loudly instead of reading the old "any non-hit is empty" answer.
KB_BY_REF_ROW_IDS=""
kb_by_ref_hit() {
    local out verdict
    KB_BY_REF_ROW_IDS=""
    out="$(kb_jq_one "${1:-}" -r --argjson id "${2:-0}" '
        (if type == "object" then .data else . end) as $rows
        | if ($rows | type) != "array" then "unreadable"
          # A row this predicate cannot identify makes the WHOLE answer unclassifiable: "absent"
          # over it would be a claim about a population that was never read.
          elif any($rows[]; (type != "object") or ((.id | type) != "number")) then "unreadable"
          else (if any($rows[]; .id == $id) then "hit" else "absent" end)
               + ($rows | map(" " + (.id | tostring)) | add // "") end')"
    verdict="${out%% *}"
    case "$verdict" in
        hit|absent) [[ "$out" == *" "* ]] && KB_BY_REF_ROW_IDS="${out#* }" ;;
    esac
    case "$verdict" in
        hit)    return 0 ;;
        absent) return 1 ;;
        *)      return "$KB_RC_BYREF_UNREADABLE" ;;
    esac
}
